import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import Foundation
import ZincCore

extension Notification.Name {
    static let zincMonitoringStateDidChange = Notification.Name("ZincMonitoringStateDidChange")
}

/// Detects a clean double-tap of a modifier key via NSEvent monitors.
final class ShiftShiftMonitor: ObservableObject {
    static let shared = ShiftShiftMonitor()

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var accessibilityPollTimer: Timer?
    private var accessibilityObservers: [NSObjectProtocol] = []
    private var isStarted = false

    private var previousModifierDown = false
    private var armedUntil: Date?
    private var secondPressStarted = false
    private var contaminated = false
    private var isCapturing = false
    private var modifierPressStartedAt: Date?

    /// Fast poll while waiting for a grant; backs off to this ceiling when still denied.
    private let accessibilityFastPollInterval: TimeInterval = 1.0
    private let accessibilitySlowPollInterval: TimeInterval = 30.0
    private var accessibilityBackoffInterval: TimeInterval = 1.0

    var onDoubleShift: (() -> Void)?
    var onMonitoringBecameActive: (() -> Void)?

    /// True when global/local flag monitors are installed and receiving events.
    @Published private(set) var isMonitoring = false
    /// True when double-tap capture is enabled but Accessibility permission is missing.
    @Published private(set) var isBlockedByAccessibility = false

    private var wasWaitingForPermission = false

    private var settings: ShiftFilterSettings { .shared }

    private init() {}

    func start() {
        wasWaitingForPermission = !Permissions.isAccessibilityTrusted
        isStarted = true
        installMonitorsIfPossible()
        beginAccessibilityObservation()
        refreshAccessibilityState(resetBackoff: true)
        publishState()
    }

    func stop() {
        isStarted = false
        endAccessibilityObservation()
        stopAccessibilityPolling()
        removeMonitors()
        publishState()
    }

    /// Re-check Accessibility (public entry for Settings / menu actions).
    func refreshAccessibilityState() {
        refreshAccessibilityState(resetBackoff: true)
    }

    private func installMonitorsIfPossible() {
        guard globalMonitor == nil else {
            publishState()
            return
        }
        guard settings.doubleShiftEnabled else {
            publishState()
            return
        }
        guard Permissions.isAccessibilityTrusted else {
            ZincLogger.info("Accessibility not trusted — modifier monitor deferred")
            publishState()
            return
        }

        previousModifierDown = NSEvent.modifierFlags.contains(settings.triggerKey.modifierFlag)

        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            self?.handle(event)
        }

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            self?.handle(event)
            return event
        }

        // Permission granted and monitors live — no repeating timer needed.
        stopAccessibilityPolling()

        if wasWaitingForPermission {
            wasWaitingForPermission = false
            DispatchQueue.main.async { [weak self] in
                self?.onMonitoringBecameActive?()
            }
        }

        publishState()
    }

    private func removeMonitors() {
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
        }
        globalMonitor = nil
        localMonitor = nil
        publishState()
    }

    /// Re-check trust on the events that can correlate with a permission change.
    private func beginAccessibilityObservation() {
        guard accessibilityObservers.isEmpty else { return }

        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()

        // Returning to Zinc / opening Settings / wake → re-check and briefly poll fast.
        let handleFocusOrWake: (Notification) -> Void = { [weak self] _ in
            self?.refreshAccessibilityState(resetBackoff: true)
        }
        // App switches are cheap one-shots; do not reset backoff (avoids 1 Hz forever while denied).
        let handleAppActivate: (Notification) -> Void = { [weak self] _ in
            self?.refreshAccessibilityState(resetBackoff: false)
        }
        // Trust DB can lag the distributed notification by a beat.
        let handleDistributed: (Notification) -> Void = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self?.refreshAccessibilityState(resetBackoff: true)
            }
        }

        accessibilityObservers = [
            center.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main,
                using: handleFocusOrWake
            ),
            center.addObserver(
                forName: .zincAccessibilitySettingsOpened,
                object: nil,
                queue: .main,
                using: handleFocusOrWake
            ),
            workspace.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main,
                using: handleFocusOrWake
            ),
            workspace.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main,
                using: handleAppActivate
            ),
            distributed.addObserver(
                forName: Notification.Name("com.apple.accessibility.api"),
                object: nil,
                queue: .main,
                using: handleDistributed
            ),
        ]
    }

    private func endAccessibilityObservation() {
        let center = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        for observer in accessibilityObservers {
            center.removeObserver(observer)
            workspace.removeObserver(observer)
            distributed.removeObserver(observer)
        }
        accessibilityObservers.removeAll()
    }

    private func refreshAccessibilityState(resetBackoff: Bool) {
        guard isStarted else { return }

        if Permissions.isAccessibilityTrusted {
            accessibilityBackoffInterval = accessibilityFastPollInterval
            stopAccessibilityPolling()
            if globalMonitor == nil, settings.doubleShiftEnabled {
                wasWaitingForPermission = true
                installMonitorsIfPossible()
            } else {
                publishState()
            }
            return
        }

        if globalMonitor != nil {
            removeMonitors()
            wasWaitingForPermission = true
        } else {
            publishState()
        }

        if resetBackoff {
            accessibilityBackoffInterval = accessibilityFastPollInterval
            stopAccessibilityPolling()
        }
        scheduleAccessibilityBackoffPoll()
    }

    /// While denied, one-shot poll with exponential backoff (1s → 30s). No timer once trusted.
    private func scheduleAccessibilityBackoffPoll() {
        guard isStarted else { return }
        guard !Permissions.isAccessibilityTrusted else {
            stopAccessibilityPolling()
            return
        }
        guard accessibilityPollTimer == nil else { return }

        let interval = min(max(accessibilityBackoffInterval, accessibilityFastPollInterval), accessibilitySlowPollInterval)
        accessibilityPollTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.accessibilityPollTimer = nil
            if Permissions.isAccessibilityTrusted {
                self.refreshAccessibilityState(resetBackoff: false)
                return
            }
            self.accessibilityBackoffInterval = min(
                self.accessibilityBackoffInterval * 2,
                self.accessibilitySlowPollInterval
            )
            self.scheduleAccessibilityBackoffPoll()
        }
    }

    private func stopAccessibilityPolling() {
        accessibilityPollTimer?.invalidate()
        accessibilityPollTimer = nil
    }

    private func publishState() {
        let monitoring = globalMonitor != nil
        let blocked = settings.doubleShiftEnabled && !Permissions.isAccessibilityTrusted
        let changed = monitoring != isMonitoring || blocked != isBlockedByAccessibility

        isMonitoring = monitoring
        isBlockedByAccessibility = blocked

        guard changed else { return }
        NotificationCenter.default.post(name: .zincMonitoringStateDidChange, object: self)
    }

    private func handle(_ event: NSEvent) {
        guard settings.doubleShiftEnabled else { return }

        switch event.type {
        case .keyDown:
            if previousModifierDown || armedUntil != nil {
                cancelArm()
                contaminated = true
            }
        case .flagsChanged:
            handleFlagsChanged(event)
        default:
            break
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        let trigger = settings.triggerKey
        let keyCode = Int(event.keyCode)
        let isTriggerKey = trigger.virtualKeyCodes.contains(keyCode)

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let modifierDown = flags.contains(trigger.modifierFlag)
        let otherModifiers = trigger.otherModifierFlags(from: flags)

        let isModifierEdge = isTriggerKey || (modifierDown != previousModifierDown)

        if !isModifierEdge {
            if otherModifiers && (previousModifierDown || armedUntil != nil) {
                cancelArm()
                contaminated = true
            }
            previousModifierDown = modifierDown
            return
        }

        if modifierDown && !previousModifierDown {
            modifierPressStartedAt = Date()
            contaminated = otherModifiers || shouldIgnoreForMouse() || settings.shouldSuppressDoubleShiftTrigger()
            if contaminated {
                cancelArm()
            } else if let until = armedUntil, Date() <= until {
                secondPressStarted = true
            } else {
                secondPressStarted = false
                armedUntil = nil
            }
        } else if !modifierDown && previousModifierDown {
            let holdDuration = modifierPressStartedAt.map { Date().timeIntervalSince($0) } ?? 0
            modifierPressStartedAt = nil

            if contaminated || otherModifiers {
                cancelArm()
                contaminated = false
            } else if shouldIgnoreForMouse() {
                cancelArm()
            } else if settings.shouldSuppressDoubleShiftTrigger() {
                cancelArm()
            } else if secondPressStarted {
                if isHoldTooLong(holdDuration) {
                    cancelArm()
                } else {
                    secondPressStarted = false
                    armedUntil = nil
                    triggerCapture()
                }
            } else if isHoldTooLong(holdDuration) {
                cancelArm()
            } else {
                armedUntil = Date().addingTimeInterval(settings.doubleTapWindow)
                secondPressStarted = false
            }
        }

        previousModifierDown = modifierDown
    }

    private func shouldIgnoreForMouse() -> Bool {
        settings.ignoreMouseDown && NSEvent.pressedMouseButtons != 0
    }

    private func isHoldTooLong(_ duration: TimeInterval) -> Bool {
        settings.requireShortTaps && duration > settings.maxHoldDuration
    }

    private func cancelArm() {
        armedUntil = nil
        secondPressStarted = false
    }

    private func triggerCapture() {
        guard !isCapturing else { return }

        if settings.shouldSuppressDoubleShiftTrigger() {
            return
        }

        isCapturing = true

        Task { [weak self] in
            guard let self else { return }

            try? await Task.sleep(nanoseconds: 120_000_000)

            async let selectionTask = SelectionCapture.captureSelection()
            async let contextTask = ContextResolver.resolve()
            let selection = await selectionTask
            let context = await contextTask

            await MainActor.run {
                defer { self.isCapturing = false }

                guard let selection else {
                    ZincLogger.info("capture returned nil")
                    SaveHUD.showFailure()
                    return
                }

                if CaptureExclusions.shouldRefuseCapture(bundleID: context.bundleID)
                    || self.settings.isExcluded(bundleID: context.bundleID) {
                    ZincLogger.info("capture skipped — source app excluded (\(context.bundleID))")
                    SaveHUD.showFailure()
                    return
                }

                ZincLogger.info("captured \(selection.plainText.count) chars")
                let clip = Clip(
                    text: selection.clipText,
                    appName: context.appName,
                    bundleID: context.bundleID,
                    pageURL: context.pageURL,
                    pageTitle: context.pageTitle
                )

                switch ClipStore.shared.add(clip) {
                case .added(let indexSaved):
                    MarkdownExporter.shared.export(selection: selection, clip: clip) { result in
                        switch result {
                        case .success:
                            guard indexSaved else { return }
                            SaveHUD.show(text: clip.preview, source: clip.contextLabel, clipID: clip.id)
                        case .failure(let error):
                            ErrorReporter.report(error)
                        }
                    }
                case .deduplicated(let existingID):
                    SaveHUD.showAlreadySaved(text: clip.preview, source: clip.contextLabel, clipID: existingID)
                }
                self.onDoubleShift?()
            }
        }
    }
}

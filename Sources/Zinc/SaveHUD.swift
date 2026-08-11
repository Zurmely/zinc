import AppKit

enum SaveHUD {
    private static var chrome: HUDChrome?
    private static var dismissWorkItem: DispatchWorkItem?
    private static var clickMonitor: Any?

    static func show(text: String, clipID: UUID? = nil) {
        present(
            title: "Saved to Zinc",
            preview: collapsedPreview(text),
            playSound: true,
            expands: true,
            clipID: clipID,
            showOpenHint: clipID != nil,
            recoveryAction: nil
        )
    }

    static func showAlreadySaved(text: String, clipID: UUID? = nil) {
        present(
            title: "Already saved",
            preview: collapsedPreview(text),
            playSound: false,
            expands: true,
            clipID: clipID,
            showOpenHint: clipID != nil,
            recoveryAction: nil
        )
    }

    static func showFailure() {
        present(
            title: "Nothing to save",
            preview: nil,
            playSound: false,
            expands: false,
            clipID: nil,
            showOpenHint: false,
            recoveryAction: nil
        )
    }

    static func showError(_ error: ZincError) {
        present(
            title: error.hudTitle,
            preview: error.hudHint,
            playSound: false,
            expands: error.hudHint != nil,
            clipID: nil,
            showOpenHint: error.recoveryAction != nil,
            recoveryAction: error.recoveryAction
        )
    }

    static func showMonitorActive() {
        present(
            title: "Shift monitor active",
            preview: nil,
            playSound: true,
            expands: false,
            clipID: nil,
            showOpenHint: false,
            recoveryAction: nil
        )
    }

    private static func present(
        title: String,
        preview: String?,
        playSound: Bool,
        expands: Bool,
        clipID: UUID?,
        showOpenHint: Bool,
        recoveryAction: ZincError.RecoveryAction?
    ) {
        DispatchQueue.main.async {
            let settings = HUDSettings.shared
            let shouldPlaySound = playSound && settings.soundEnabled

            dismissWorkItem?.cancel()
            dismissWorkItem = nil
            removeClickMonitor()

            guard settings.hudEnabled else {
                if shouldPlaySound {
                    NSSound(named: "Tink")?.play()
                }
                return
            }

            let hud = chrome ?? HUDChrome()
            chrome = hud
            hud.show(
                title: title,
                preview: preview,
                playSound: shouldPlaySound,
                expands: expands,
                showOpenHint: showOpenHint,
                corner: settings.corner,
                durationSeconds: settings.durationSeconds,
                onScheduleDismiss: { work in
                    dismissWorkItem = work
                },
                onInstallClickMonitor: {
                    installClickMonitor(clipID: clipID, recoveryAction: recoveryAction)
                }
            )
        }
    }

    private static func dismiss() {
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        removeClickMonitor()
        chrome?.hide()
    }

    /// Pill stays click-through (`ignoresMouseEvents`); Cmd+Click is detected globally.
    private static func installClickMonitor(clipID: UUID?, recoveryAction: ZincError.RecoveryAction?) {
        removeClickMonitor()
        guard clipID != nil || recoveryAction != nil else { return }

        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { event in
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard mods.contains(.command) else { return }
            guard let window = chrome?.window, window.isVisible,
                  window.frame.contains(NSEvent.mouseLocation) else { return }

            DispatchQueue.main.async {
                dismiss()
                if let clipID {
                    ClipPanelController.shared.openPanel(selecting: clipID)
                } else if let recoveryAction {
                    performRecovery(recoveryAction)
                }
            }
        }
    }

    private static func performRecovery(_ action: ZincError.RecoveryAction) {
        switch action {
        case .chooseVaultFolder:
            NotificationCenter.default.post(name: .zincChooseVaultFolder, object: nil)
        case .openSettings:
            NotificationCenter.default.post(name: .zincOpenSettings, object: nil)
        }
    }

    private static func removeClickMonitor() {
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
        }
        clickMonitor = nil
    }

    private static func collapsedPreview(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Reusable HUD chrome

private final class HUDChrome {
    let window: NSPanel
    private let titleLabel: NSTextField
    private let separator: NSTextField
    private let previewLabel: NSTextField
    private let hintLabel: NSTextField
    private let stack: NSStackView
    private let contentWidthConstraint: NSLayoutConstraint
    private let previewWidthConstraint: NSLayoutConstraint
    private let separatorWidthConstraint: NSLayoutConstraint
    private let hintWidthConstraint: NSLayoutConstraint

    private let height: CGFloat = 36
    private let horizontalPadding: CGFloat = 14
    private let stackSpacing: CGFloat = 8
    private let maxPreviewWidth: CGFloat = 280

    init() {
        titleLabel = HUDChrome.makeLabel("", weight: .semibold, size: 12, color: .labelColor)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        separator = NSTextField(labelWithString: "·")
        separator.font = .systemFont(ofSize: 12, weight: .semibold)
        separator.textColor = .tertiaryLabelColor
        separator.setContentHuggingPriority(.required, for: .horizontal)
        separator.setContentCompressionResistancePriority(.required, for: .horizontal)
        separator.isHidden = true
        separator.alphaValue = 0

        previewLabel = HUDChrome.makeLabel("", weight: .regular, size: 12, color: .secondaryLabelColor)
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.cell?.truncatesLastVisibleLine = true
        previewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        previewLabel.isHidden = true
        previewLabel.alphaValue = 0

        hintLabel = HUDChrome.makeLabel("⌘-click to open", weight: .medium, size: 11, color: .tertiaryLabelColor)
        hintLabel.setContentHuggingPriority(.required, for: .horizontal)
        hintLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        hintLabel.isHidden = true
        hintLabel.alphaValue = 0

        previewWidthConstraint = previewLabel.widthAnchor.constraint(equalToConstant: 0)
        previewWidthConstraint.isActive = true
        separatorWidthConstraint = separator.widthAnchor.constraint(equalToConstant: 0)
        separatorWidthConstraint.isActive = true
        hintWidthConstraint = hintLabel.widthAnchor.constraint(equalToConstant: 0)
        hintWidthConstraint.isActive = true

        stack = NSStackView(views: [titleLabel, separator, previewLabel, hintLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        contentWidthConstraint = content.widthAnchor.constraint(equalToConstant: 100)
        contentWidthConstraint.priority = .required
        contentWidthConstraint.isActive = true

        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: horizontalPadding),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            content.heightAnchor.constraint(equalToConstant: height),
        ])

        let pill = HUDChrome.makePillView(cornerRadius: height / 2)
        pill.translatesAutoresizingMaskIntoConstraints = false
        HUDChrome.installContent(content, in: pill)

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: height))
        root.addSubview(pill)
        pill.frame = root.bounds
        pill.autoresizingMask = [.width, .height]

        window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.hasShadow = true
        window.isFloatingPanel = true
        window.ignoresMouseEvents = true
        window.contentView = root
    }

    func show(
        title: String,
        preview: String?,
        playSound: Bool,
        expands: Bool,
        showOpenHint: Bool,
        corner: HUDCorner,
        durationSeconds: Double,
        onScheduleDismiss: (DispatchWorkItem) -> Void,
        onInstallClickMonitor: () -> Void
    ) {
        titleLabel.stringValue = title

        let shouldExpand = expands && !(preview ?? "").isEmpty
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let titleWidth = HUDChrome.measuredWidth(titleLabel)

        var previewWidth: CGFloat = 0
        var separatorWidth: CGFloat = 0
        var hintWidth: CGFloat = 0

        if shouldExpand, let preview {
            previewLabel.stringValue = preview
            previewWidth = min(max(HUDChrome.measuredWidth(previewLabel), 1), maxPreviewWidth)
            separatorWidth = max(HUDChrome.measuredWidth(separator), 6)
        } else {
            previewLabel.stringValue = ""
        }

        if showOpenHint {
            hintWidth = max(HUDChrome.measuredWidth(hintLabel), 1)
        }

        let compactWidth = horizontalPadding * 2 + titleWidth
        var expandedWidth = compactWidth
        if shouldExpand {
            expandedWidth += stackSpacing + separatorWidth + stackSpacing + previewWidth
        }
        if showOpenHint {
            expandedWidth += stackSpacing + hintWidth
        }

        let screen = PanelGeometry.screenContainingMouse()
        let screenFrame = screen.visibleFrame

        func framed(_ width: CGFloat) -> NSRect {
            HUDChrome.frame(for: corner, width: width, height: height, in: screenFrame)
        }

        let startExpanded = shouldExpand && reduceMotion
        let initialWidth = startExpanded ? expandedWidth : compactWidth
        contentWidthConstraint.constant = initialWidth

        if startExpanded {
            applyExpandedLayout(
                separatorWidth: separatorWidth,
                previewWidth: previewWidth,
                hintWidth: hintWidth,
                showPreview: shouldExpand,
                showHint: showOpenHint,
                animated: false
            )
        } else {
            applyCollapsedLayout(showHint: false)
        }

        window.setFrame(framed(initialWidth), display: true)
        window.alphaValue = 0
        window.orderFrontRegardless()

        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.28
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1
            }
        }

        if playSound {
            NSSound(named: "Tink")?.play()
        }

        onInstallClickMonitor()

        if shouldExpand, !reduceMotion {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
                guard let self, self.window.isVisible else { return }

                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.48
                    context.allowsImplicitAnimation = true
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    self.applyExpandedLayout(
                        separatorWidth: separatorWidth,
                        previewWidth: previewWidth,
                        hintWidth: hintWidth,
                        showPreview: true,
                        showHint: showOpenHint,
                        animated: true
                    )
                    self.contentWidthConstraint.animator().constant = expandedWidth
                    self.window.animator().setFrame(framed(expandedWidth), display: true)
                }
            }
        } else if showOpenHint, !shouldExpand {
            // Compact HUD with hint only — reveal after fade-in.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.window.isVisible else { return }
                let withHint = compactWidth + stackSpacing + hintWidth
                if reduceMotion {
                    self.applyExpandedLayout(
                        separatorWidth: 0,
                        previewWidth: 0,
                        hintWidth: hintWidth,
                        showPreview: false,
                        showHint: true,
                        animated: false
                    )
                    self.contentWidthConstraint.constant = withHint
                    self.window.setFrame(framed(withHint), display: true)
                } else {
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.35
                        context.allowsImplicitAnimation = true
                        self.applyExpandedLayout(
                            separatorWidth: 0,
                            previewWidth: 0,
                            hintWidth: hintWidth,
                            showPreview: false,
                            showHint: true,
                            animated: true
                        )
                        self.contentWidthConstraint.animator().constant = withHint
                        self.window.animator().setFrame(framed(withHint), display: true)
                    }
                }
            }
        }

        let hold: TimeInterval
        if shouldExpand {
            hold = durationSeconds
        } else {
            hold = min(durationSeconds, 1.5)
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.window.isVisible else { return }
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                self.window.orderOut(nil)
                return
            }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.28
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                self.window.animator().alphaValue = 0
            }, completionHandler: {
                self.window.orderOut(nil)
            })
        }
        onScheduleDismiss(work)
        DispatchQueue.main.asyncAfter(deadline: .now() + hold, execute: work)
    }

    func hide() {
        window.orderOut(nil)
    }

    private func applyCollapsedLayout(showHint: Bool) {
        separator.isHidden = true
        previewLabel.isHidden = true
        hintLabel.isHidden = !showHint
        separator.alphaValue = 0
        previewLabel.alphaValue = 0
        hintLabel.alphaValue = showHint ? 1 : 0
        previewWidthConstraint.constant = 0
        separatorWidthConstraint.constant = 0
        hintWidthConstraint.constant = showHint ? max(HUDChrome.measuredWidth(hintLabel), 1) : 0
        stack.spacing = showHint ? stackSpacing : 0
    }

    private func applyExpandedLayout(
        separatorWidth: CGFloat,
        previewWidth: CGFloat,
        hintWidth: CGFloat,
        showPreview: Bool,
        showHint: Bool,
        animated: Bool
    ) {
        separator.isHidden = !showPreview
        previewLabel.isHidden = !showPreview
        hintLabel.isHidden = !showHint

        let setAlpha = { (view: NSView, value: CGFloat) in
            if animated {
                view.animator().alphaValue = value
            } else {
                view.alphaValue = value
            }
        }
        let setConstant = { (constraint: NSLayoutConstraint, value: CGFloat) in
            if animated {
                constraint.animator().constant = value
            } else {
                constraint.constant = value
            }
        }

        setAlpha(separator, showPreview ? 1 : 0)
        setAlpha(previewLabel, showPreview ? 1 : 0)
        setAlpha(hintLabel, showHint ? 1 : 0)
        setConstant(separatorWidthConstraint, showPreview ? separatorWidth : 0)
        setConstant(previewWidthConstraint, showPreview ? previewWidth : 0)
        setConstant(hintWidthConstraint, showHint ? hintWidth : 0)

        let spacing: CGFloat = (showPreview || showHint) ? stackSpacing : 0
        if animated {
            stack.animator().spacing = spacing
        } else {
            stack.spacing = spacing
        }
    }

    private static func frame(for corner: HUDCorner, width: CGFloat, height: CGFloat, in screenFrame: NSRect) -> NSRect {
        let margin: CGFloat = 52
        let sideMargin: CGFloat = 24
        let x: CGFloat
        let y: CGFloat

        switch corner {
        case .bottomCenter:
            x = screenFrame.midX - width / 2
            y = screenFrame.minY + margin
        case .bottomLeft:
            x = screenFrame.minX + sideMargin
            y = screenFrame.minY + margin
        case .bottomRight:
            x = screenFrame.maxX - width - sideMargin
            y = screenFrame.minY + margin
        case .topCenter:
            x = screenFrame.midX - width / 2
            y = screenFrame.maxY - height - margin
        case .topLeft:
            x = screenFrame.minX + sideMargin
            y = screenFrame.maxY - height - margin
        case .topRight:
            x = screenFrame.maxX - width - sideMargin
            y = screenFrame.maxY - height - margin
        }

        return NSRect(x: x, y: y, width: width, height: height)
    }

    private static func measuredWidth(_ label: NSTextField) -> CGFloat {
        let font = label.font ?? .systemFont(ofSize: 12)
        let string = label.stringValue as NSString
        let size = string.size(withAttributes: [.font: font])
        return ceil(size.width)
    }

    private static func makeLabel(
        _ string: String,
        weight: NSFont.Weight,
        size: CGFloat,
        color: NSColor
    ) -> NSTextField {
        let label = NSTextField(labelWithString: string)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.textColor = color
        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        label.setContentHuggingPriority(.required, for: .vertical)
        return label
    }

    private static func makePillView(cornerRadius: CGFloat) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.style = .regular
            return glass
        }

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = cornerRadius
        effect.layer?.masksToBounds = true
        return effect
    }

    private static func installContent(_ content: NSView, in pill: NSView) {
        if #available(macOS 26.0, *), let glass = pill as? NSGlassEffectView {
            glass.contentView = content
            return
        }

        pill.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: pill.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: pill.trailingAnchor),
            content.topAnchor.constraint(equalTo: pill.topAnchor),
            content.bottomAnchor.constraint(equalTo: pill.bottomAnchor),
        ])
    }
}

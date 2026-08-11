import AppKit
import SwiftUI
import ZincCore

struct ClipListView: View {
    @ObservedObject var viewModel: ClipPanelViewModel
    @ObservedObject private var store = ClipStore.shared
    @ObservedObject private var previewStore = MarkdownPreviewStore.shared
    @FocusState private var searchFocused: Bool
    @AccessibilityFocusState private var voFocusedClipID: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("zinc.shortcutsHelpExpanded") private var shortcutsHelpExpanded = false

    private var filteredClips: [Clip] {
        viewModel.filteredClips(from: store.clips)
    }

    private var focusedClip: Clip? {
        viewModel.clipAtFocusedIndex(in: filteredClips)
    }

    private var isFiltering: Bool {
        !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !viewModel.selectedAppFilters.isEmpty
            || !viewModel.selectedContentTypeFilters.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            if !availableAppFilters.isEmpty || !availableContentTypeFilters.isEmpty {
                filterChipBar
            }
            Divider()
            if filteredClips.isEmpty {
                emptyState
            } else if viewModel.isDetailExpanded, let focusedClip {
                ClipDetailView(clip: focusedClip)
            } else {
                splitContent
            }
            Divider()
            footer
        }
        .background(VisualEffectBackground())
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zinc clips")
        .onChange(of: viewModel.focusSearchToken) { _, _ in
            searchFocused = true
        }
        .onChange(of: viewModel.searchText) { _, _ in
            viewModel.focusedIndex = 0
            announceFilteredResultCount()
        }
        .onChange(of: viewModel.focusedIndex) { _, newIndex in
            syncVoiceOverFocus(to: newIndex)
            if let clip = focusedClip {
                previewStore.loadIfNeeded(for: clip)
            }
        }
        .onChange(of: voFocusedClipID) { _, clipID in
            guard let clipID,
                  let index = filteredClips.firstIndex(where: { $0.id == clipID }),
                  index != viewModel.focusedIndex
            else { return }
            viewModel.selectOnly(index: index, in: filteredClips)
        }
        .onAppear {
            searchFocused = true
            syncVoiceOverFocus(to: viewModel.focusedIndex)
            if let clip = focusedClip {
                previewStore.loadIfNeeded(for: clip)
            }
        }
    }

    private var availableAppFilters: [String] {
        Array(Set(store.clips.map(\.appName))).sorted()
    }

    private var availableContentTypeFilters: [String] {
        let labels = store.clips.map { previewStore.document(for: $0).contentTypeLabel }
        return Array(Set(labels)).sorted()
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search saved clips...", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($searchFocused)
                .accessibilityLabel("Search saved clips")
                .accessibilityValue(searchAccessibilityValue)
                .onSubmit {
                    viewModel.copySelectedAndClose(from: store, clips: filteredClips)
                }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }

    private var filterChipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(availableAppFilters, id: \.self) { app in
                    FilterChip(
                        title: app,
                        isSelected: viewModel.selectedAppFilters.contains(app)
                    ) {
                        viewModel.toggleAppFilter(app)
                        announceFilteredResultCount()
                    }
                }

                if !availableAppFilters.isEmpty && !availableContentTypeFilters.isEmpty {
                    Rectangle()
                        .fill(Color.primary.opacity(0.12))
                        .frame(width: 1, height: 16)
                        .padding(.horizontal, 2)
                        .accessibilityHidden(true)
                }

                ForEach(availableContentTypeFilters, id: \.self) { type in
                    FilterChip(
                        title: type,
                        isSelected: viewModel.selectedContentTypeFilters.contains(type)
                    ) {
                        viewModel.toggleContentTypeFilter(type)
                        announceFilteredResultCount()
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .accessibilityLabel("Filters")
    }

    private var searchAccessibilityValue: String {
        let query = viewModel.searchText
        guard isFiltering else { return query }
        let count = filteredClips.count
        let countPhrase: String
        if count == 0 {
            countPhrase = "no matching clips"
        } else {
            countPhrase = "\(count) \(count == 1 ? "clip" : "clips")"
        }
        if query.isEmpty {
            return countPhrase
        }
        return "\(query), \(countPhrase)"
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.title)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(store.clips.isEmpty ? "No clips saved yet" : "No matching clips")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("Double-tap Shift to save a selection")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(emptyStateAccessibilityLabel)
        .onTapGesture {
            searchFocused = true
        }
    }

    private var emptyStateAccessibilityLabel: String {
        if store.clips.isEmpty {
            return "No clips saved yet. Double-tap Shift to save a selection."
        }
        return "No matching clips for the current search."
    }

    private var splitContent: some View {
        HStack(spacing: 0) {
            clipList
                .frame(width: 320)
            Divider()
            if let focusedClip {
                ClipDetailView(clip: focusedClip)
            } else {
                Text("Select a clip")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var clipList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(filteredClips.enumerated()), id: \.element.id) { index, clip in
                        ClipRowView(
                            clip: clip,
                            document: previewStore.document(for: clip),
                            isFocused: index == viewModel.focusedIndex,
                            isSelected: viewModel.selectedIDs.contains(clip.id),
                            onTogglePin: {
                                store.setPinned(!clip.isPinned, for: clip.id)
                            },
                            onActivate: {
                                handleRowTap(clip: clip, index: index)
                            },
                            onCopy: {
                                viewModel.selectOnly(index: index, in: filteredClips)
                                viewModel.copySelectedAndClose(from: store, clips: filteredClips)
                            },
                            onDelete: {
                                viewModel.selectOnly(index: index, in: filteredClips)
                                viewModel.deleteSelected(from: store, clips: filteredClips)
                            }
                        )
                        .id(clip.id)
                        .accessibilityFocused($voFocusedClipID, equals: clip.id)
                        .task(id: clip.id) {
                            previewStore.loadIfNeeded(for: clip)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            viewModel.selectOnly(index: index, in: filteredClips)
                            viewModel.copySelectedAndClose(from: store, clips: filteredClips)
                        }
                        .onTapGesture(count: 1) {
                            handleRowTap(clip: clip, index: index)
                        }
                    }
                }
            }
            .accessibilityLabel("Clip list")
            .onChange(of: viewModel.focusedIndex) { _, newIndex in
                guard filteredClips.indices.contains(newIndex) else { return }
                scrollToFocusedClip(proxy: proxy, clipID: filteredClips[newIndex].id)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                animateOptional(.easeInOut(duration: 0.15)) {
                    shortcutsHelpExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text("Shortcuts")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(shortcutsHelpExpanded ? 90 : 0))
                        .accessibilityHidden(true)

                    if !shortcutsHelpExpanded {
                        compactKeyPreview
                    }

                    Spacer(minLength: 0)

                    if viewModel.selectedIDs.count > 1 {
                        Text("\(viewModel.selectedIDs.count) selected")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Shortcuts")
            .accessibilityValue(shortcutsHelpExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(
                shortcutsHelpExpanded
                    ? "Collapse keyboard shortcut help"
                    : "Expand keyboard shortcut help"
            )

            if shortcutsHelpExpanded {
                HStack(spacing: 10) {
                    ForEach(shortcutHints) { hint in
                        HStack(spacing: 3) {
                            ForEach(Array(hint.keys.enumerated()), id: \.offset) { _, key in
                                KeyCap(key)
                            }
                            Text(hint.label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(hint.accessibilityLabel)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
                .transition(reduceMotion ? .identity : .opacity)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Keyboard shortcuts")
            }
        }
    }

    private var compactKeyPreview: some View {
        HStack(spacing: 3) {
            ForEach(Array(shortcutHints.prefix(4).enumerated()), id: \.offset) { _, hint in
                ForEach(Array(hint.keys.enumerated()), id: \.offset) { _, key in
                    KeyCap(key)
                }
            }
        }
        .opacity(0.7)
        .accessibilityHidden(true)
    }

    private var shortcutHints: [ShortcutHint] {
        if viewModel.isDetailExpanded {
            return [
                ShortcutHint(keys: ["esc"], label: "collapse"),
                ShortcutHint(keys: ["↵"], label: "copy"),
                ShortcutHint(keys: ["⌘", "⌫"], label: "delete"),
            ]
        }
        return [
            ShortcutHint(keys: ["↑", "↓"], label: "move"),
            ShortcutHint(keys: ["tab"], label: "expand"),
            ShortcutHint(keys: ["↵"], label: "copy"),
            ShortcutHint(keys: ["⌘", "⌫"], label: "delete"),
            ShortcutHint(keys: ["esc"], label: "close"),
        ]
    }

    private func handleRowTap(clip: Clip, index: Int) {
        let modifiers = NSEvent.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers.contains(.shift) {
            viewModel.shiftClick(index: index, in: filteredClips)
        } else if modifiers.contains(.command) {
            viewModel.cmdClick(index: index, in: filteredClips)
        } else {
            viewModel.selectOnly(index: index, in: filteredClips)
        }
    }

    private func syncVoiceOverFocus(to index: Int) {
        guard filteredClips.indices.contains(index) else { return }
        let clipID = filteredClips[index].id
        if voFocusedClipID != clipID {
            voFocusedClipID = clipID
        }
    }

    private func scrollToFocusedClip(proxy: ScrollViewProxy, clipID: UUID) {
        if reduceMotion {
            proxy.scrollTo(clipID, anchor: .center)
        } else {
            withAnimation(.easeInOut(duration: 0.1)) {
                proxy.scrollTo(clipID, anchor: .center)
            }
        }
    }

    private func animateOptional(_ animation: Animation, _ body: () -> Void) {
        if reduceMotion {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction, body)
        } else {
            withAnimation(animation, body)
        }
    }

    private func announceFilteredResultCount() {
        guard isFiltering else { return }
        let count = filteredClips.count
        let message: String
        if count == 0 {
            message = "No matching clips"
        } else if count == 1 {
            message = "1 clip"
        } else {
            message = "\(count) clips"
        }
        AccessibilityNotification.Announcement(message).post()
    }
}

private struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.06))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.1),
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ShortcutHint: Identifiable {
    let id: String
    let keys: [String]
    let label: String

    init(keys: [String], label: String) {
        self.id = keys.joined(separator: "+") + "|" + label
        self.keys = keys
        self.label = label
    }

    var accessibilityLabel: String {
        let spokenKeys = keys.map(KeyCap.spokenName(for:)).joined(separator: " ")
        return "\(spokenKeys), \(label)"
    }
}

private struct KeyCap: View {
    let key: String

    init(_ key: String) {
        self.key = key
    }

    var body: some View {
        Text(key)
            .font(.system(.caption, design: .monospaced).weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .frame(minWidth: 18, minHeight: 18)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            )
            .accessibilityLabel(Self.spokenName(for: key))
    }

    static func spokenName(for key: String) -> String {
        switch key {
        case "⌘": return "Command"
        case "⌫": return "Delete"
        case "↵": return "Return"
        case "esc": return "Escape"
        case "↑": return "Up Arrow"
        case "↓": return "Down Arrow"
        case "tab": return "Tab"
        default: return key
        }
    }
}

private struct ClipRowView: View {
    let clip: Clip
    let document: MarkdownDocument
    let isFocused: Bool
    let isSelected: Bool
    let onTogglePin: () -> Void
    let onActivate: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            thumbnail
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(document.contentTypeLabel)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button(action: onTogglePin) {
                        Image(systemName: clip.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(clip.isPinned ? Color.accentColor : Color.secondary.opacity(0.55))
                    }
                    .buttonStyle(.plain)
                    .help(clip.isPinned ? "Unpin clip" : "Pin clip")
                    .accessibilityLabel(clip.isPinned ? "Unpin" : "Pin")
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                    }
                }

                Text(rowPreviewText)
                    .font(.callout)
                    .lineLimit(3)
                    .foregroundStyle(.primary)

                HStack(spacing: 6) {
                    Image(nsImage: AppIconCache.icon(forBundleID: clip.bundleID))
                        .resizable()
                        .frame(width: 12, height: 12)
                        .accessibilityHidden(true)
                    Text(clip.contextLabel)
                        .lineLimit(1)
                    Text("·")
                        .accessibilityHidden(true)
                    SavedAtText(date: clip.savedAt)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(rowBackground)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(composedAccessibilityLabel)
        .accessibilityAddTraits(rowTraits)
        .accessibilityAction(named: Text(clip.isPinned ? "Unpin" : "Pin"), onTogglePin)
        .accessibilityAction(named: Text("Copy"), onCopy)
        .accessibilityAction(named: Text("Delete"), onDelete)
        .accessibilityAction {
            onActivate()
        }
    }

    private var rowTraits: AccessibilityTraits {
        if isSelected {
            return [.isButton, .isSelected]
        }
        return .isButton
    }

    private var composedAccessibilityLabel: String {
        let preview = plainPreviewText
        let savedAt = SavedAtFormat.string(for: clip.savedAt)
        let pinned = clip.isPinned ? "Pinned, " : ""
        return "\(pinned)\(preview), \(clip.contextLabel), \(savedAt)"
    }

    private var plainPreviewText: String {
        String(rowPreviewText.characters)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let imagePath = document.firstImagePath,
           let path = clip.markdownPath,
           let image = loadThumbnail(relativePath: imagePath, markdownPath: path) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Image(nsImage: AppIconCache.icon(forBundleID: clip.bundleID))
                .resizable()
                .scaledToFit()
                .padding(6)
                .background(Color.primary.opacity(0.06))
        }
    }

    private var rowPreviewText: AttributedString {
        for block in document.blocks {
            switch block {
            case .heading(_, let text):
                return attributedInline(text)
            case .paragraph(let text):
                return attributedInline(text)
            case .bullet(let items):
                if let first = items.first {
                    return attributedInline(first)
                }
            case .numbered(let items):
                if let first = items.first {
                    return attributedInline(first)
                }
            case .quote(let text):
                return attributedInline(text)
            case .code(let text):
                return AttributedString(String(text.prefix(120)))
            case .image(_, let alt):
                return AttributedString(alt.isEmpty ? "[Image]" : alt)
            default:
                continue
            }
        }
        return AttributedString(clip.preview)
    }

    private func attributedInline(_ text: String) -> AttributedString {
        if let attributed = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return attributed
        }
        return AttributedString(text)
    }

    private var rowBackground: some View {
        Group {
            if isSelected {
                Color.accentColor.opacity(0.15)
            } else if isFocused {
                Color.primary.opacity(0.08)
            } else {
                Color.clear
            }
        }
    }

    private func loadThumbnail(relativePath: String, markdownPath: String) -> NSImage? {
        let baseURL = VaultSettings.resolveMarkdownURL(markdownPath).deletingLastPathComponent()
        let imageURL = baseURL.appendingPathComponent(relativePath)
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        return ImageThumbnailCache.thumbnail(at: imageURL, maxPixelSize: 72 * scale)
    }
}

private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

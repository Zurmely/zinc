import AppKit
import SwiftUI
import ZincCore

struct ClipListView: View {
    @ObservedObject var viewModel: ClipPanelViewModel
    @ObservedObject private var store = ClipStore.shared
    @ObservedObject private var previewStore = MarkdownPreviewStore.shared
    @ObservedObject private var shiftMonitor = ShiftShiftMonitor.shared
    @FocusState private var searchFocused: Bool
    @AppStorage("zinc.shortcutsHelpExpanded") private var shortcutsHelpExpanded = false
    @AppStorage(PanelGeometry.listWidthDefaultsKey) private var listWidth = Double(PanelGeometry.defaultListWidth)

    private var filteredClips: [Clip] {
        viewModel.filteredClips
    }

    private var focusedClip: Clip? {
        viewModel.clipAtFocusedIndex(in: filteredClips)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            if filteredClips.isEmpty {
                emptyState
            } else if viewModel.isDetailExpanded, let focusedClip {
                ClipDetailView(clip: focusedClip)
            } else {
                splitContent
            }
            if viewModel.showDeleteUndoAffordance, let message = viewModel.deleteUndoMessage {
                deleteUndoBanner(message)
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
        .onChange(of: viewModel.focusSearchToken) { _, _ in
            searchFocused = true
        }
        .onChange(of: viewModel.searchText) { _, _ in
            viewModel.focusedIndex = 0
        }
        .onChange(of: viewModel.focusedIndex) { _, _ in
            if let clip = focusedClip {
                previewStore.loadIfNeeded(for: clip)
            }
        }
        .onAppear {
            searchFocused = true
            clampListWidth()
            if let clip = focusedClip {
                previewStore.loadIfNeeded(for: clip)
            }
        }
    }

    private func deleteUndoBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Text(message.replacingOccurrences(of: " — Undo", with: ""))
                .font(.caption.weight(.medium))
            Spacer(minLength: 0)
            Button("Undo") {
                _ = viewModel.undoDelete()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.06))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search saved clips...", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .focused($searchFocused)
                .onSubmit {
                    viewModel.copySelectedAndClose(clips: filteredClips)
                }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
    }

    private var emptyState: some View {
        Group {
            if store.clips.isEmpty && shiftMonitor.isBlockedByAccessibility {
                accessibilityEmptyState
            } else {
                defaultEmptyState
            }
        }
    }

    private var accessibilityEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            Text("Accessibility permission needed")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("Zinc can’t detect double-Shift until Accessibility is granted.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            Button("Open Accessibility Settings") {
                Permissions.openAccessibilitySettings()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var defaultEmptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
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
        .onTapGesture {
            searchFocused = true
        }
    }

    private var splitContent: some View {
        HStack(spacing: 0) {
            clipList
                .frame(width: CGFloat(listWidth))
            PanelSplitDivider(listWidth: $listWidth)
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
                            isSelected: viewModel.selectedIDs.contains(clip.id)
                        )
                        .id(clip.id)
                        .task(id: clip.id) {
                            previewStore.loadIfNeeded(for: clip)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            viewModel.selectOnly(index: index, in: filteredClips)
                            viewModel.copySelectedAndClose(clips: filteredClips)
                        }
                        .onTapGesture(count: 1) {
                            handleRowTap(clip: clip, index: index)
                        }
                    }
                }
            }
            .onChange(of: viewModel.focusedIndex) { _, newIndex in
                guard filteredClips.indices.contains(newIndex) else { return }
                withAnimation(.easeInOut(duration: 0.1)) {
                    proxy.scrollTo(filteredClips[newIndex].id, anchor: .center)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    shortcutsHelpExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text("Shortcuts")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(shortcutsHelpExpanded ? 90 : 0))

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
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
                .transition(.opacity)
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
    }

    private var shortcutHints: [ShortcutHint] {
        if viewModel.isDetailExpanded {
            return [
                ShortcutHint(keys: ["esc"], label: "collapse"),
                ShortcutHint(keys: ["↵"], label: "markdown"),
                ShortcutHint(keys: ["⇧", "↵"], label: "plain"),
                ShortcutHint(keys: ["⌘", "⌫"], label: "delete"),
            ]
        }
        return [
            ShortcutHint(keys: ["↑", "↓"], label: "move"),
            ShortcutHint(keys: ["tab"], label: "expand"),
            ShortcutHint(keys: ["↵"], label: "markdown"),
            ShortcutHint(keys: ["⇧", "↵"], label: "plain"),
            ShortcutHint(keys: ["⌘", "⌫"], label: "delete"),
            ShortcutHint(keys: ["⌘", "Z"], label: "undo"),
            ShortcutHint(keys: ["esc"], label: "close"),
        ]
    }

    private func clampListWidth() {
        let clamped = min(
            Double(PanelGeometry.maxListWidth),
            max(Double(PanelGeometry.minListWidth), listWidth)
        )
        if clamped != listWidth {
            listWidth = clamped
        }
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
}

private struct PanelSplitDivider: View {
    @Binding var listWidth: Double
    @State private var dragStartWidth: Double?

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 1)
            .frame(width: 8)
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStartWidth == nil {
                            dragStartWidth = listWidth
                        }
                        let next = (dragStartWidth ?? listWidth) + value.translation.width
                        listWidth = min(
                            Double(PanelGeometry.maxListWidth),
                            max(Double(PanelGeometry.minListWidth), next)
                        )
                    }
                    .onEnded { _ in
                        dragStartWidth = nil
                    }
            )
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
}

private struct KeyCap: View {
    let key: String

    init(_ key: String) {
        self.key = key
    }

    var body: some View {
        Text(key)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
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
    }
}

private struct ClipRowView: View {
    let clip: Clip
    let document: MarkdownDocument
    let isFocused: Bool
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            thumbnail
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(document.contentTypeLabel)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                }

                Text(rowPreviewText)
                    .font(.system(size: 13))
                    .lineLimit(3)
                    .foregroundStyle(.primary)

                HStack(spacing: 6) {
                    Image(nsImage: AppIconCache.icon(forBundleID: clip.bundleID))
                        .resizable()
                        .frame(width: 12, height: 12)
                    Text(clip.contextLabel)
                        .lineLimit(1)
                    Text("·")
                    SavedAtText(date: clip.savedAt)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(rowBackground)
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let imagePath = document.firstImagePath,
           let path = clip.markdownPath {
            AsyncThumbnailView(
                url: thumbnailURL(relativePath: imagePath, markdownPath: path),
                maxPixelSize: 72 * (NSScreen.main?.backingScaleFactor ?? 2.0)
            )
        } else {
            Image(nsImage: AppIconCache.icon(forBundleID: clip.bundleID))
                .resizable()
                .scaledToFit()
                .padding(6)
                .background(Color.primary.opacity(0.06))
        }
    }

    private func thumbnailURL(relativePath: String, markdownPath: String) -> URL {
        let baseURL = VaultSettings.resolveMarkdownURL(markdownPath).deletingLastPathComponent()
        return baseURL.appendingPathComponent(relativePath)
    }

    private var rowPreviewText: AttributedString {
        for block in document.blocks {
            switch block {
            case .heading(_, let text):
                return MarkdownInline.attributed(text)
            case .paragraph(let text):
                return MarkdownInline.attributed(text)
            case .bullet(let items):
                if let first = items.first {
                    return MarkdownInline.attributed(first)
                }
            case .numbered(let items):
                if let first = items.first {
                    return MarkdownInline.attributed(first)
                }
            case .quote(let text):
                return MarkdownInline.attributed(text)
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
}

private struct AsyncThumbnailView: View {
    let url: URL
    let maxPixelSize: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.primary.opacity(0.06)
            }
        }
        .task(id: "\(url.path)|\(Int(maxPixelSize))") {
            if let cached = ImageThumbnailCache.cachedThumbnail(at: url, maxPixelSize: maxPixelSize) {
                image = cached
                return
            }
            image = await ImageThumbnailCache.thumbnail(at: url, maxPixelSize: maxPixelSize)
        }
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

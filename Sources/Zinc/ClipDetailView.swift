import AppKit
import SwiftUI
import ZincCore

struct ClipDetailView: View {
    let clip: Clip
    @ObservedObject private var previewStore = MarkdownPreviewStore.shared

    private var document: MarkdownDocument {
        previewStore.document(for: clip)
    }

    private var markdownBaseURL: URL? {
        guard let path = clip.markdownPath else { return nil }
        return VaultSettings.resolveMarkdownURL(path)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                MarkdownPreviewView(document: document, markdownBaseURL: markdownBaseURL)
                    .padding(16)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            previewStore.loadIfNeeded(for: clip)
        }
        .onChange(of: clip.id) { _, _ in
            previewStore.loadIfNeeded(for: clip)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(nsImage: AppIconCache.icon(forBundleID: clip.bundleID))
                .resizable()
                .frame(width: 24, height: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(clip.contextLabel)
                    .font(.headline)
                    .lineLimit(2)

                if let pageURL = clip.pageURL, let url = URL(string: pageURL) {
                    Link(pageURL, destination: url)
                        .font(.caption)
                        .lineLimit(1)
                        .accessibilityLabel("Source URL")
                        .accessibilityValue(pageURL)
                }

                Text(clip.savedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                ClipStore.shared.setPinned(!clip.isPinned, for: clip.id)
            } label: {
                Image(systemName: clip.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(clip.isPinned ? Color.accentColor : .secondary)
                    .padding(6)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help(clip.isPinned ? "Unpin clip" : "Pin clip")
            .accessibilityLabel(clip.isPinned ? "Unpin clip" : "Pin clip")

            if previewStore.isExportPending(clip.id) {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Exporting")
                    Text("Exporting…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }

            Text(document.contentTypeLabel)
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.12))
                .clipShape(Capsule())
                .accessibilityLabel("Content type \(document.contentTypeLabel)")
        }
        .padding(16)
        .accessibilityElement(children: .contain)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let path = clip.markdownPath {
                Button("Reveal in Finder") {
                    let fileURL = VaultSettings.resolveMarkdownURL(path)
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                }
                .buttonStyle(.borderless)
                .accessibilityHint("Shows the markdown file in Finder")
            }

            Spacer()

            Button("Copy Plain") {
                ClipCopy.writeToPasteboard([clip], format: .plainText)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("c", modifiers: [.command, .shift])

            Button("Copy Markdown") {
                ClipCopy.writeToPasteboard([clip], format: .markdown)
            }
            .buttonStyle(.borderless)
            .keyboardShortcut("c", modifiers: .command)
            .accessibilityHint("Copies this clip to the clipboard")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

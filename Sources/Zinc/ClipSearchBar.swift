import SwiftUI

struct ClipSearchBar: View {
    @ObservedObject var viewModel: ClipPanelViewModel
    @ObservedObject private var store = ClipStore.shared
    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search saved clips...", text: $viewModel.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 16))
                .focused($searchFocused)
                .onSubmit {
                    let clips = viewModel.filteredClips(from: store.clips)
                    viewModel.copySelectedAndClose(from: store, clips: clips)
                }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .onChange(of: viewModel.focusSearchToken) { _, _ in
            searchFocused = true
        }
    }
}

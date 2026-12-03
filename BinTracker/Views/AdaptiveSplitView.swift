import SwiftUI

/// A list with a detail pane, used by every tab so the app fits any screen width:
///
/// - Narrow screens (a regular iPhone, iPhone Duo's closed cover screen, iPhone Split View):
///   collapses into the usual tap-to-push stack.
/// - Wide screens (iPhone Duo unfolded, iPad): shows the list and the selected bin / list /
///   category side by side.
///
/// SwiftUI switches between the two live as the phone is folded or unfolded, and keeps the
/// selection, so whatever you had open stays open.
///
/// The sidebar must be a `List(selection: $selection)` whose rows are
/// `NavigationLink(value:)` of the `Selection` type. Further pushes from the detail
/// (e.g. a spot inside an area) need `.navigationDestination` on the view `detail` returns.
struct AdaptiveSplitView<Selection: Hashable, Sidebar: View, Detail: View>: View {
    @Binding var selection: Selection?
    /// Shown in the detail pane on wide screens when nothing is selected.
    let placeholderTitle: String
    let placeholderSymbol: String
    @ViewBuilder var sidebar: () -> Sidebar
    @ViewBuilder var detail: (Selection) -> Detail

    @State private var detailPath = NavigationPath()

    var body: some View {
        NavigationSplitView {
            sidebar()
                .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 440)
        } detail: {
            NavigationStack(path: $detailPath) {
                if let selection {
                    detail(selection)
                        // Fresh view state (typed text, "viewed" logging) for each selection.
                        .id(selection)
                } else {
                    ContentUnavailableView(placeholderTitle, systemImage: placeholderSymbol)
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        // Picking something else in the list starts the detail pane from its top level.
        .onChange(of: selection) { detailPath = NavigationPath() }
    }
}

/// Lays children out in a row when they fit the width, otherwise stacks them.
/// Keeps rows readable on iPhone Duo's small cover screen and in narrow side columns.
struct RowOrColumn<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: spacing) { content() }
            VStack(alignment: .leading, spacing: 2) { content() }
        }
    }
}

import SwiftUI
import X2VEKit

/// Wide windows show the sidebar, a list and the open page side by side; narrow ones work like a phone.
@MainActor @Observable
final class Layout {
    static let shared = Layout()
    var isWide = false
    /// The width of text on a topic page, so that texts can be laid out before the page appears.
    @ObservationIgnored var textWidth = UIScreen.main.bounds.width - 40
    /// Lines longer than this are tiring to read.
    nonisolated static let readable: CGFloat = 740
}

private struct OpenRouteKey: EnvironmentKey {
    static let defaultValue: @MainActor (Route) -> Void = { _ in }
}
extension EnvironmentValues {
    /// Opens a page where it belongs: on top of the current one, or beside the list it was chosen from.
    var openRoute: @MainActor (Route) -> Void {
        get { self[OpenRouteKey.self] }
        set { self[OpenRouteKey.self] = newValue }
    }
}

struct RouteLink<Label: View>: View {
    let route: Route
    @ViewBuilder let label: Label
    @Environment(\.openRoute) private var openRoute

    var body: some View { Button { openRoute(route) } label: { label } }
}

extension View {
    /// Keeps lines short and the page centred in wide windows.
    func readableWidth() -> some View { frame(maxWidth: Layout.readable).frame(maxWidth: .infinity) }

    /// Sends links and rows inside this view to `open`.
    func routes(open: @escaping @MainActor (Route) -> Void) -> some View {
        environment(\.openRoute, open).contentLinks(open: open)
    }

    /// Scrolling sheets have no height of their own, which makes the Mac pick a very small one.
    @ViewBuilder
    func macSheet(height: CGFloat) -> some View {
        if Platform.isMac { frame(width: 480, height: height) } else { self }
    }

    /// A sheet exactly as high as its content: at the bottom of a phone, a small card in the middle of a wide window.
    func sheetHeight(_ height: CGFloat) -> some View { modifier(SheetHeight(height: height)) }
}

private struct SheetHeight: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        if Layout.shared.isWide, #available(iOS 18, *) {
            content.frame(width: 420, height: height).presentationSizing(.fitted)
        } else {
            content.presentationDetents([.height(height)])
        }
    }
}

struct RouteView: View {
    let route: Route

    var body: some View {
        switch route {
        case .topic(let id): TopicView(id: id)
        case .node(let node): FeedView(feed: .node(node))
        case .favorites: FeedView(feed: .favorites)
        case .notifications: NotificationsView()
        case .member(let name): MemberView(name: name)
        }
    }
}

/// Sidebar, list and page side by side.
struct SplitRoot: View {
    @Environment(AppModel.self) private var app
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var width: CGFloat = 0

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar().background(Color.grouped).navigationSplitViewColumnWidth(264)
                .navigationTitle("x2ve").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { app.showsNodes = true } label: { Image(systemName: "magnifyingglass").foregroundStyle(Color.ink) }
                            .accessibilityLabel(tr("Find a node"))
                    }
                }
        } content: {
            Group {
                if let list = app.list { RouteView(route: list).id(list) } else { FeedView(feed: app.feed).id(app.feed) }
            }
            .routes { app.path = [$0] }
            .navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 460)
        } detail: {
            if let first = app.path.first {
                NavigationStack(path: above(first)) {
                    RouteView(route: first).navigationDestination(for: Route.self) { RouteView(route: $0) }
                }
                .id(first)
                .routes { app.path.append($0) }
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "text.bubble").font(.system(size: 34, weight: .light))
                    Text(tr("Choose a topic")).font(.app(16))
                }
                .foregroundStyle(Color.soft).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.canvas)
            }
        }
        .navigationSplitViewStyle(.balanced)
        #if targetEnvironment(macCatalyst)
        // The window's title stands over the list.
        .onChange(of: app.listTitle, initial: true) { _, title in
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes { scene.title = title }
        }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
            // Only when crossing the line, so that hiding the sidebar by hand lasts.
            if width == 0 || (new < 1000) != (width < 1000) { columns = new < 1000 ? .doubleColumn : .all }
            width = new
        }
        // Without room for all three, the sidebar lies over the list, so put it away after a choice.
        .onChange(of: app.selections) { if width < 1000 { withAnimation { columns = .doubleColumn } } }
        .task {
            try? await Task.sleep(for: .seconds(2))
            SignInModel.prepare()
        }
    }

    /// The first page is the root of its stack, so it has no way back to an empty column.
    private func above(_ first: Route) -> Binding<[Route]> {
        Binding { Array(app.path.dropFirst()) } set: { app.path = [first] + $0 }
    }
}

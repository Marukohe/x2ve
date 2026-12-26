import SwiftUI
import X2VEKit
#if targetEnvironment(macCatalyst)
import AppKit
#endif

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

private struct IsPopoverKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Popovers have no header and no card, since a tap outside closes them.
    var isPopover: Bool {
        get { self[IsPopoverKey.self] }
        set { self[IsPopoverKey.self] = newValue }
    }
}

@MainActor
private extension Binding<Bool> {
    func when(_ condition: Bool) -> Binding<Bool> { Binding { condition && wrappedValue } set: { if condition { wrappedValue = $0 } } }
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

    /// Actions open beside what was tapped in wide windows. Narrow ones show the same content in `narrowSheet`.
    /// Both stay attached at all times, since switching between them would rebuild the page.
    func widePopover(isPresented: Binding<Bool>, anchor: CGRect? = nil, width: CGFloat = 270, @ViewBuilder content: @escaping () -> some View) -> some View {
        popover(isPresented: isPresented.when(Layout.shared.isWide), attachmentAnchor: .rect(anchor.map { .rect($0) } ?? .bounds)) {
            content().environment(\.isPopover, true).frame(width: width).fixedSize(horizontal: false, vertical: true)
                .presentationCompactAdaptation(.popover)
        }
    }

    func narrowSheet(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
        sheet(isPresented: isPresented.when(!Layout.shared.isWide), content: content)
    }

    /// Scrolling sheets have no height of their own, which makes the Mac pick a very small one.
    @ViewBuilder
    func macSheet(height: CGFloat) -> some View {
        if Platform.isMac {
            if #available(iOS 18, *) { frame(width: 480, height: height).presentationSizing(.fitted) } else { frame(width: 480, height: height) }
        } else { self }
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
            content.background(SheetGuard(height: height)).presentationDetents([.height(height)])
        }
    }
}

/// On phones the system has shown a sheet of fixed height as a full one, mostly empty. Puts it back when that happens.
private struct SheetGuard: UIViewControllerRepresentable {
    let height: CGFloat

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) { controller.height = height }

    final class Controller: UIViewController {
        var height: CGFloat = 0
        private var attempts = 0

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        #if DEBUG
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            // For tests, since the simulator never does it by itself.
            guard ProcessInfo.processInfo.environment["X2VE_TALL_SHEET"] != nil else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                sheet?.animateChanges { sheet?.detents = [.large()] }
            }
        }
        #endif

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            // Dragging stretches a sheet a little, which is fine.
            guard view.bounds.height > height + 100, attempts < 3 else { return }
            attempts += 1
            DispatchQueue.main.async { [self] in
                guard let sheet, view.bounds.height > height + 100 else { return }
                let height = height
                sheet.animateChanges { sheet.detents = [.custom { _ in height }] }
            }
        }

        private var sheet: UISheetPresentationController? {
            var top: UIViewController = self
            while let next = top.parent { top = next }
            return top.isBeingDismissed ? nil : top.sheetPresentationController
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
    @AppStorage(SidebarSize.key) private var sidebarWidth = SidebarSize.standard

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar(isCompact: isCompact).background(Color.grouped)
                .overlay(alignment: .trailing) { SidebarHandle(width: $sidebarWidth) }
                .background(SidebarWidth(width: sidebarWidth))
                // Beside a Mac's window buttons there is no room for it, and it would end up in the page's overflow menu.
                .toolbar(removing: Platform.isMac && isCompact && columns == .all ? .sidebarToggle : nil)
                .navigationTitle(isCompact ? "" : "x2ve").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if !isCompact {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { app.showsNodes = true } label: { Image(systemName: "magnifyingglass").foregroundStyle(Color.ink) }
                                .accessibilityLabel(tr("Find a node"))
                        }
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

    private var isCompact: Bool { sidebarWidth == SidebarSize.compact }

    /// The first page is the root of its stack, so it has no way back to an empty column.
    private func above(_ first: Route) -> Binding<[Route]> {
        Binding { Array(app.path.dropFirst()) } set: { app.path = [first] + $0 }
    }
}

/// The sidebar is either a strip of icons or has names of any width in `named`.
enum SidebarSize {
    static let key = "sidebarWidth"
    static let compact = 76.0
    static let standard = Platform.isMac ? 200.0 : 220.0
    static let named = 170.0...320.0

    static func nearest(_ width: Double) -> Double {
        width < (compact + named.lowerBound) / 2 ? compact : min(max(width, named.lowerBound), named.upperBound)
    }
}

/// Sets the width on the split view itself, because `navigationSplitViewColumnWidth` now and then ignores a change.
private struct SidebarWidth: UIViewControllerRepresentable {
    let width: Double

    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.width = width
        controller.apply(animated: true)
    }

    final class Controller: UIViewController {
        var width = SidebarSize.standard

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply(animated: false)
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            apply(animated: false)
        }

        func apply(animated: Bool) {
            guard let split = splitViewController else { return }
            let old = split.preferredPrimaryColumnWidth
            guard old != width || split.minimumPrimaryColumnWidth != width || split.maximumPrimaryColumnWidth != width else { return }
            // The limits must never cross while they change.
            split.minimumPrimaryColumnWidth = min(width, split.maximumPrimaryColumnWidth)
            split.maximumPrimaryColumnWidth = width
            split.minimumPrimaryColumnWidth = width
            split.preferredPrimaryColumnWidth = width
            // Steps while dragging are small; only the jump between icons and names needs an animation.
            if animated, split.view.window != nil, abs(old - width) > 40 {
                UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) { split.view.layoutIfNeeded() }
            }
        }
    }
}

/// The grip on the sidebar's edge: drag to resize, tap to switch between icons and names.
private struct SidebarHandle: View {
    @Binding var width: Double
    @State private var start: Double?
    @AppStorage("sidebarNamedWidth") private var named = SidebarSize.standard

    var body: some View {
        grip
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { drag in
                    let from = start ?? width
                    start = from
                    let new = SidebarSize.nearest(from + drag.translation.width)
                    // Only the jump between icons and names needs an animation; the rest follows the finger.
                    if (new == SidebarSize.compact) != (width == SidebarSize.compact) { withAnimation(.snappy) { width = new } } else { width = new }
                }
                .onEnded { _ in
                    start = nil
                    if width != SidebarSize.compact { named = width }
                })
            .accessibilityElement()
            .accessibilityLabel(tr("Resize sidebar"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle() }
    }

    #if targetEnvironment(macCatalyst)
    /// As in other Mac apps, the edge itself can be dragged; only the pointer shows it.
    private var grip: some View {
        Color.clear.frame(width: 10).frame(maxHeight: .infinity).contentShape(Rectangle())
            .onHover { isOver in if isOver { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .onTapGesture(count: 2) { withAnimation(.snappy) { toggle() } }
    }
    #else
    private var grip: some View {
        Capsule().fill(Color.soft.opacity(start == nil ? 0.35 : 0.8)).frame(width: 4, height: 36)
            .frame(width: 20).frame(maxHeight: 120).contentShape(Rectangle())
            .hoverEffect()
            .onTapGesture { withAnimation(.snappy) { toggle() } }
    }
    #endif

    private func toggle() { width = width == SidebarSize.compact ? named : SidebarSize.compact }
}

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
    /// `arrowEdge` is the side of the popover that faces the button, for example `.bottom` to open above it; otherwise the system picks one.
    func widePopover(isPresented: Binding<Bool>, anchor: CGRect? = nil, arrowEdge: Edge? = nil, width: CGFloat = 270, @ViewBuilder content: @escaping () -> some View) -> some View {
        popover(isPresented: isPresented.when(Layout.shared.isWide), attachmentAnchor: .rect(anchor.map { .rect($0) } ?? .bounds), arrowEdge: arrowEdge) {
            content().environment(\.isPopover, true).frame(width: width).fixedSize(horizontal: false, vertical: true)
                .background(KeyboardIgnorer())
                .presentationCompactAdaptation(.popover)
                .background(PopoverWatch())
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

/// Popovers stay clear of the keyboard by themselves. Their content also keeps room for it, and after the device was turned
/// with the keyboard up it does so even without a keyboard, which makes the popover change its size over and over.
private struct KeyboardIgnorer: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            let responders = sequence(first: self as UIResponder, next: \.next)
            responders.lazy.compactMap { $0 as? UIHostingController<AnyView> }.first?.safeAreaRegions = .container
        }
    }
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

/// The open popover of `widePopover`. Whatever is presented while it is still closing never appears, although SwiftUI takes it for open.
@MainActor
enum OpenPopover {
    fileprivate static weak var controller: UIViewController?
    fileprivate static var waiting: [() -> Void] = []

    /// For sheets and alerts that something in a popover leads to: opens them once it is gone, or right away if there is none.
    static func afterClosing(_ present: @escaping () -> Void) {
        guard controller?.viewIfLoaded?.window == nil else { waiting.append(present); return }
        waiting = []
        present()
    }

    /// Whether any sheet, alert or popover really is on the screen, whatever SwiftUI believes.
    static var isAnythingPresented: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).contains { $0.rootViewController?.presentedViewController != nil }
    }
}

private struct PopoverWatch: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            OpenPopover.controller = self
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            if OpenPopover.controller === self { OpenPopover.controller = nil }
            let waiting = OpenPopover.waiting
            OpenPopover.waiting = []
            for present in waiting { present() }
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
        case .search(let query): SearchView(query: query).id(query)
        }
    }
}

/// Sidebar, list and page side by side.
struct SplitRoot: View {
    @Environment(AppModel.self) private var app
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var size = CGSize.zero
    @AppStorage(SidebarSize.key) private var sidebarWidth = SidebarSize.standard

    var body: some View {
        ZStack {
            // Measured inside, so that the keyboard does not make an upright screen look wide.
            Color.canvas.onGeometryChange(for: CGSize.self) { $0.size } action: { new in
                // Only when that changes, so that hiding the sidebar by hand lasts.
                if size == .zero || hasRoom(new) != hasRoom(size) { columns = hasRoom(new) ? .all : .doubleColumn }
                size = new
            }
            .ignoresSafeArea()
            // Not before the columns are known: the system does not take another choice while it opens the first.
            if size != .zero { split }
        }
    }

    private var split: some View {
        NavigationSplitView(columnVisibility: $columns) {
            Sidebar(isSmall: isCompact).background(Color.grouped)
                .overlay(alignment: .trailing) { SidebarHandle() }
                .background(SidebarWidth(width: sidebarWidth))
                // Beside a Mac's window buttons there is no room for it, and it would end up in the page's overflow menu.
                .toolbar(removing: Platform.isMac && isCompact && columns == .all ? .sidebarToggle : nil)
                .navigationTitle(Platform.isMac && !isCompact ? "x2ve" : "").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if !isCompact {
                        // The system would centre a title in the room the buttons leave.
                        if !Platform.isMac, SidebarName.fits(sidebarWidth) { SidebarName() }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { app.showsNodes = true } label: { Image(systemName: "magnifyingglass").foregroundStyle(Color.ink) }
                                .accessibilityLabel(tr("Search"))
                        }
                    }
                }
        } content: {
            Group {
                if let list = app.list { RouteView(route: list).id(list) } else { FeedView(feed: app.feed).id(app.feed) }
            }
            .modifier(HeldWidth())
            .routes { app.path = [$0] }
            .navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 460)
        } detail: {
            if let first = app.path.first {
                NavigationStack(path: above(first)) {
                    page(first).navigationDestination(for: Route.self) { page($0) }
                }
                .id(first)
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
        // Without room for all three, the sidebar lies over the list, so put it away after a choice.
        .onChange(of: app.selections) { if size.width < 1000 || SidebarResize.shared.isOverPages { withAnimation { columns = .doubleColumn } } }
        .task {
            try? await Task.sleep(for: .seconds(2))
            SignInModel.prepare()
        }
    }

    /// Whether the sidebar gets room of its own. An upright iPad lays it over the list, however large it is.
    /// The split view tells how it shows the sidebar only while that is open, which is too late to decide on opening it.
    private func hasRoom(_ size: CGSize) -> Bool { size.width >= 1000 && (Platform.isMac || size.width > size.height) }

    /// Each page gets the routes itself: beside a list, those around the stack do not reach the pages pushed onto it.
    private func page(_ route: Route) -> some View {
        RouteView(route: route).modifier(HeldWidth()).routes { app.path.append($0) }
    }

    /// Changes only once a drag has ended, because rebuilding the title bar takes long enough to notice.
    private var isCompact: Bool { sidebarWidth == SidebarSize.compact }

    /// The first page is the root of its stack, so it has no way back to an empty column.
    private func above(_ first: Route) -> Binding<[Route]> {
        Binding { Array(app.path.dropFirst()) } set: { app.path = [first] + $0 }
    }
}

/// The app's name, in line with the rows below it.
private struct SidebarName: ToolbarContent {
    /// Beside the two buttons. If something does not fit, the system hides it in a menu of its own, buttons included.
    static func fits(_ width: Double) -> Bool {
        let size = UIFontMetrics.default.scaledValue(for: 20) * Settings.shared.textScale * Platform.textScale
        let name = "x2ve".size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: .semibold)]).width
        return width >= name + 142
    }

    var body: some ToolbarContent {
        if #available(iOS 26, *) {
            ToolbarItem(placement: .topBarLeading) { name }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { name }
        }
    }

    private var name: some View {
        Text("x2ve").font(.app(20, .semibold)).foregroundStyle(Color.ink).fixedSize().accessibilityAddTraits(.isHeader)
    }
}

/// The sidebar is either a strip of icons or has names of any width in `named`.
enum SidebarSize {
    static let key = "sidebarWidth"
    /// The last width with names, to return to from the icons.
    static let namedKey = "sidebarNamedWidth"
    static let compact = 76.0
    static let standard = Platform.isMac ? 200.0 : 220.0
    /// Any less on a Mac, and the search button would disappear beside the window buttons.
    static let named = (Platform.isMac ? 200.0 : 170.0)...320.0

    static func nearest(_ width: Double) -> Double {
        width < (compact + named.lowerBound) / 2 ? compact : min(max(width, named.lowerBound), named.upperBound)
    }
}

/// Resizes the sidebar while its edge is dragged. Nothing but the sidebar is laid out again until the drag ends:
/// new widths go straight to the split view, and `HeldWidth` keeps the texts beside it as they are.
@MainActor @Observable
final class SidebarResize {
    static let shared = SidebarResize()
    /// From the start of a drag until the edge has come to rest.
    private(set) var isActive = false
    /// What the sidebar shows meanwhile; the stored width says it otherwise.
    private(set) var isCompact = false
    @ObservationIgnored fileprivate weak var controller: SidebarWidth.Controller?
    @ObservationIgnored private var width = 0.0
    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var glide: (from: Double, to: Double, start: CFTimeInterval, done: () -> Void)?

    func begin(at width: Double) {
        stop()
        self.width = width
        if !isActive {
            isCompact = width == SidebarSize.compact
            isActive = true
        }
    }

    func move(to new: Double) {
        width = min(max(new, SidebarSize.compact), SidebarSize.named.upperBound)
        controller?.set(width)
        let compact = width < 145  // Less room would cut names off
        if compact != isCompact { withAnimation(.easeOut(duration: 0.15)) { isCompact = compact } }
    }

    /// Glides to `target` and then lets the pages take their new width. `store` has to save it.
    func settle(at target: Double, store: @escaping () -> Void) {
        stop()
        let done = { [self] in
            store()
            isActive = false
        }
        guard abs(target - width) > 0.5 else { move(to: target); done(); return }
        glide = (width, target, CACurrentMediaTime(), done)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Lets go of the edge.
    func finish() {
        let target = SidebarSize.nearest(width)
        settle(at: target) { [self] in
            store(target)
            if target != SidebarSize.compact { UserDefaults.standard.set(target, forKey: SidebarSize.namedKey) }
        }
    }

    func toggle() {
        let stored = Self.stored(SidebarSize.key)
        let target = stored == SidebarSize.compact ? Self.stored(SidebarSize.namedKey) : SidebarSize.compact
        begin(at: current ?? stored)
        settle(at: target) { [self] in store(target) }
    }

    static func stored(_ key: String) -> Double { UserDefaults.standard.object(forKey: key) as? Double ?? SidebarSize.standard }

    private func store(_ width: Double) {
        controller?.width = width
        UserDefaults.standard.set(width, forKey: SidebarSize.key)
    }

    /// Whether the sidebar covers part of the list instead of having its own room. The system decides that by the size and turn of the screen.
    var isOverPages: Bool { controller?.splitViewController?.displayMode == .twoOverSecondary }

    /// Where the edge is now, also in the middle of a glide.
    var current: Double? { isActive ? width : nil }

    @objc private func tick(_ link: CADisplayLink) {
        guard let glide else { return stop() }
        let part = min(1, max(0, (link.targetTimestamp - glide.start) / 0.25))
        move(to: glide.from + (glide.to - glide.from) * (1 - pow(1 - part, 3)))
        if part == 1 {
            stop()
            glide.done()
        }
    }

    private func stop() {
        link?.invalidate()
        link = nil
        glide = nil
    }
}

/// Keeps a page at its width while the sidebar is resized, so that it only moves, and laying out its text can wait.
private struct HeldWidth: ViewModifier {
    @State private var last = Last()

    /// Not observed, since it changes with every resize of the window.
    private final class Last { var width: CGFloat? }

    func body(content: Content) -> some View {
        let isHeld = SidebarResize.shared.isActive
        content
            .frame(width: isHeld ? last.width : nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if !SidebarResize.shared.isActive { last.width = $0 } }
            .background(Color.canvas)
    }
}

/// Sets the width on the split view itself, because `navigationSplitViewColumnWidth` now and then ignores a change.
private struct SidebarWidth: UIViewControllerRepresentable {
    let width: Double

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        SidebarResize.shared.controller = controller
        return controller
    }
    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.width = width
        controller.apply()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var width = SidebarSize.standard
        private var start = 0.0
        private lazy var pan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            return pan
        }()

        /// On the whole split view, because a finger lands on either side of the edge, and what lies there would take the drag.
        private func attach() {
            guard let view = splitViewController?.view, pan.view !== view else { return }
            view.addGestureRecognizer(pan)
        }

        @objc private func dragged(_ pan: UIPanGestureRecognizer) {
            let resize = SidebarResize.shared
            switch pan.state {
            case .began:
                start = resize.current ?? width
                resize.begin(at: start)
                pan.setTranslation(.zero, in: pan.view)
            case .changed: resize.move(to: start + pan.translation(in: pan.view).x)
            case .ended, .cancelled, .failed: resize.finish()
            default: break
            }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard view.window != nil, let split = gesture.view else { return false }
            let edge = view.convert(view.bounds, to: split).maxX
            let beyond = touch.location(in: split).x - edge
            return edge > 40 && beyond > -Platform.size(24, mac: 10) && beyond < Platform.size(24, mac: 5)
        }

        /// Up and down still scrolls, and taps still choose a row.
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }

        /// Scrolling and the split view's own swipe wait until it is clear that this is not a drag of the edge.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }
        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            pan.view?.removeGestureRecognizer(pan)
        }

        func apply() {
            attach()
            set(SidebarResize.shared.current ?? width)
        }

        func set(_ width: Double) {
            guard let split = splitViewController else { return }
            guard split.preferredPrimaryColumnWidth != width || split.minimumPrimaryColumnWidth != width
                    || split.maximumPrimaryColumnWidth != width else { return }
            // The limits must never cross while they change.
            split.minimumPrimaryColumnWidth = min(width, split.maximumPrimaryColumnWidth)
            split.maximumPrimaryColumnWidth = width
            split.minimumPrimaryColumnWidth = width
            split.preferredPrimaryColumnWidth = width
        }
    }
}

/// The sidebar's edge: double-tap to switch between icons and names. `SidebarWidth.Controller` handles dragging.
private struct SidebarHandle: View {
    var body: some View {
        // As in other Mac apps, nothing is drawn on it.
        Color.clear.frame(width: Platform.size(16, mac: 10)).frame(maxHeight: .infinity).contentShape(Rectangle())
            #if targetEnvironment(macCatalyst)
            .onHover { isOver in if isOver { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            #endif
            .onTapGesture(count: 2) { SidebarResize.shared.toggle() }
            .accessibilityElement()
            .accessibilityLabel(tr("Resize sidebar"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { SidebarResize.shared.toggle() }
    }
}

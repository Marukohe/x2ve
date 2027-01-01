import SwiftUI
import X2VEKit

@main
struct X2VEApp: App {
    @State private var app: AppModel

    init() {
        #if DEBUG && targetEnvironment(simulator)
        IdleCount.correct()
        #endif
        _ = Settings.shared  // Tells a new installation by its lack of data, so it has to come first
        _app = State(initialValue: AppModel())
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(app)
                .background(WindowAppearance(style: Settings.shared.appearance.style))
                // A Mac fills tinted toolbar buttons with the color. Its own accent color is the same blue anyway.
                .tint(Platform.isMac ? nil : .brand)
        }
        .defaultSize(windowSize)
        .commands { menus }
    }

    private var windowSize: CGSize {
        #if DEBUG && targetEnvironment(macCatalyst)
        MacTour.size
        #else
        CGSize(width: 1240, height: 820)
        #endif
    }

    @CommandsBuilder
    private var menus: some Commands {
        #if targetEnvironment(macCatalyst)
        CommandGroup(after: .appInfo) {
            Button(tr("Check for updates")) {
                app.showsSettings = false
                Updates.shared.isShown = true
                Task { await Updates.shared.check() }
            }
        }
        #endif
        CommandGroup(replacing: .appSettings) {
            Button(tr("Settings")) { app.showsSettings = true }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button(tr("New topic")) { app.compose() }.keyboardShortcut("n")
            Button(tr("Search")) { app.showsNodes = true }.keyboardShortcut("f")
            Button(tr("Refresh")) { app.refreshes += 1 }.keyboardShortcut("r")
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var isWide: Bool { sizeClass == .regular && UIDevice.current.userInterfaceIdiom != .phone }

    var body: some View {
        @Bindable var app = app
        Group {
            if isWide {
                SplitRoot()
            } else {
                Drawer(isOpen: $app.drawerOpen, panEnabled: app.path.isEmpty) {
                    Sidebar().environment(app).tint(.brand)
                } content: {
                    MainStack().environment(app).tint(.brand)
                }
                .ignoresSafeArea()
            }
        }
        .onChange(of: isWide, initial: true) { Layout.shared.isWide = isWide; app.layoutChanged(isWide: isWide) }
        .sheet(isPresented: $app.showsNodes) { NodesSheet().environment(app).sheetStyle().macSheet(height: 560) }
        .sheet(isPresented: $app.showsSettings) { SettingsSheet().sheetStyle().macSheet(height: 377) }
        .onChange(of: app.drawerOpen) { _, open in
            guard open else { return }
            Task { await app.syncNodes() }
            Task {
                // Starting a web view takes a while, so let the sidebar finish moving first.
                try? await Task.sleep(for: .milliseconds(600))
                if app.drawerOpen { SignInModel.prepare() }
            }
        }
        .task {
            await WarmUp.run(app)
        }
        #if targetEnvironment(macCatalyst)
        .sheet(isPresented: Binding { Updates.shared.isShown } set: { Updates.shared.isShown = $0 }) { UpdateSheet().sheetStyle().macSheet(height: 340) }
        .task {
            #if DEBUG
            if MacTour.isOn { return }
            #endif
            await Updates.shared.checkDaily()
        }
        #endif
        .task(id: AccountModel.shared.account?.username) { await app.syncNodes(force: true) }
        .alert(tr("That did not work"), isPresented: Binding { app.nodeProblem != nil && !app.showsNodes } set: { if !$0 { app.nodeProblem = nil } }) {
            Button(tr("OK")) {}
        } message: { Text(app.nodeProblem ?? "") }
        .sheet(item: $app.composing) { ComposeSheet(request: $0).environment(app).sheetStyle().macSheet(height: 560) }
        .background {
            Color.clear.sheet(isPresented: $app.showsSignIn) { SignInSheet().sheetStyle() }.id(app.signInHost)
        }
        .narrowSheet(isPresented: $app.showsAccount) {
            AccountSheet { app.show($0) }.sheetStyle().sheetHeight(480)
        }
        #if DEBUG
        #if targetEnvironment(macCatalyst)
        .task { if MacTour.isOn { await MacTour(app: app).run() } }
        #endif
        .task { if Perf.name != nil { await Perf(app: app).run() } else { openDebugRoute() } }
        #endif
    }

    #if DEBUG
    /// For screenshots: X2VE_ROUTE=t/123, member/name, search/words, drawer, nodes, settings.
    private func openDebugRoute() {
        guard let route = ProcessInfo.processInfo.environment["X2VE_ROUTE"] else { return }
        switch route {
        case "drawer": app.drawerOpen = true
        case "nodes": app.showsNodes = true
        case "settings": app.showsSettings = true
        default:
            if route.hasPrefix("t/"), let id = Int(route.dropFirst(2)) { app.path = [.topic(id)] }
            if route.hasPrefix("search/") { app.show(.search(String(route.dropFirst(7)))) }
            if route.hasPrefix("member/") { app.path = [.member(String(route.dropFirst(7)))] }
        }
    }
    #endif
}

private struct MainStack: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        NavigationStack(path: $app.path) {
            FeedView(feed: app.feed)
                .id(app.feed)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { app.drawerOpen = true } label: {
                            MenuGlyph().overlay(alignment: .topTrailing) {
                                if AccountModel.shared.unread > 0 { Circle().fill(Color.brand).frame(width: 8, height: 8).offset(x: 7, y: -6) }
                            }
                        }
                        .accessibilityLabel(tr("Open sidebar"))
                    }
                }
                .navigationDestination(for: Route.self) { RouteView(route: $0) }
        }
        .routes { app.path.append($0) }
    }
}

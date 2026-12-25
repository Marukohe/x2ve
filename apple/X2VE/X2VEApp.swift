import SwiftUI
import X2VEKit

@main
struct X2VEApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView().environment(app)
                .background(WindowAppearance(style: Settings.shared.appearance.style))
                .tint(.brand)
        }
        .commands { menus }
    }

    @CommandsBuilder
    private var menus: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(tr("Settings")) { app.showsSettings = true }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button(tr("Find a node")) { app.showsNodes = true }.keyboardShortcut("f")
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
        .sheet(isPresented: $app.showsNodes) { NodesSheet().environment(app).sheetStyle() }
        .sheet(isPresented: $app.showsSettings) { SettingsSheet().sheetStyle() }
        .onChange(of: app.drawerOpen) { _, open in
            guard open else { return }
            Task {
                // Starting a web view takes a while, so let the sidebar finish moving first.
                try? await Task.sleep(for: .milliseconds(600))
                if app.drawerOpen { SignInModel.prepare() }
            }
        }
        .task {
            await WarmUp.run(app)
        }
        .sheet(isPresented: $app.showsSignIn) { SignInSheet().sheetStyle() }
        .sheet(isPresented: $app.showsAccount) {
            AccountSheet { app.show($0) }.sheetStyle().sheetHeight(400)
        }
        #if DEBUG
        .task { if Perf.name != nil { await Perf(app: app).run() } else { openDebugRoute() } }
        #endif
    }

    #if DEBUG
    /// For screenshots: X2VE_ROUTE=t/123, member/name, drawer, nodes, settings.
    private func openDebugRoute() {
        guard let route = ProcessInfo.processInfo.environment["X2VE_ROUTE"] else { return }
        switch route {
        case "drawer": app.drawerOpen = true
        case "nodes": app.showsNodes = true
        case "settings": app.showsSettings = true
        default:
            if route.hasPrefix("t/"), let id = Int(route.dropFirst(2)) { app.path = [.topic(id)] }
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

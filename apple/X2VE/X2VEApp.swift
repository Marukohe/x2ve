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
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        Drawer(isOpen: $app.drawerOpen, panEnabled: app.path.isEmpty) {
            Sidebar().environment(app).tint(.brand)
        } content: {
            MainStack().environment(app).tint(.brand)
        }
        .ignoresSafeArea()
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
            AccountSheet { app.drawerOpen = false; app.path = [$0] }.sheetStyle().presentationDetents([.height(400)])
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
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .topic(let id): TopicView(id: id)
                    case .node(let node): FeedView(feed: .node(node))
                    case .favorites: FeedView(feed: .favorites)
                    case .notifications: NotificationsView()
                    case .member(let name): MemberView(name: name)
                    }
                }
        }
        .contentLinks { app.path.append($0) }
    }
}

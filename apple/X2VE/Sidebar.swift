import SwiftUI
import X2VEKit

struct Sidebar: View {
    var isSmall = false
    /// Icons without names, to leave more room for reading.
    private var isCompact: Bool { SidebarResize.shared.isActive ? SidebarResize.shared.isCompact : isSmall }
    /// In its own column it is always in view, so it is quieter and smaller than the phone's drawer.
    private var isColumn: Bool { Layout.shared.isWide }
    @Environment(AppModel.self) private var app

    /// Icons stay where they are when the names go, so that resizing moves nothing but the edge.
    private var inset: CGFloat { isColumn ? (SidebarSize.compact - 20 - size(drawer: 26, column: 24, mac: 22)) / 2 : 12 }

    private func size(drawer: CGFloat, column: CGFloat, mac: CGFloat) -> CGFloat { Platform.isMac ? mac : isColumn ? column : drawer }

    var body: some View {
        VStack(spacing: 0) {
            // In its own column the name and the button are in the title bar.
            if !Layout.shared.isWide {
                HStack {
                    Text("x2ve").font(.app(24, .semibold)).foregroundStyle(Color.ink)
                    Spacer()
                    RoundButton(icon: "magnifyingglass", label: tr("Search")) { app.showsNodes = true }
                }
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 10)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(HomeTab.allCases) { tab in
                        row(.tab(tab)) {
                            Image(systemName: tab.icon).font(.system(size: size(drawer: 17, column: 16, mac: 14))).foregroundStyle(Color.ink)
                        }
                    }
                    Rectangle().fill(Color.hairline).frame(height: 1).padding(.horizontal, 12).padding(.vertical, size(drawer: 10, column: 8, mac: 7))
                    ForEach(app.pinned) { node in
                        row(.node(node)) { NodeIcon(node: node) }
                    }
                    Button { app.showsNodes = true } label: {
                        Group {
                            if isCompact {
                                Image(systemName: "ellipsis").font(.system(size: 17)).frame(height: 22)
                            } else {
                                HStack(spacing: 6) {
                                    Text(tr("All nodes")).lineLimit(1)
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium))
                                }
                            }
                        }
                        .font(.app(15)).foregroundStyle(Color.soft)
                        .frame(width: isCompact ? SidebarSize.compact - 20 : nil)
                        .padding(.horizontal, isCompact ? 0 : inset).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("All nodes"))
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.hidden)

            if isCompact {
                VStack(spacing: 10) {
                    accountButton
                    RoundButton(icon: "gearshape", label: tr("Settings"), isPlain: isColumn) { app.showsSettings = true }
                }
                .padding(.vertical, 8).frame(width: SidebarSize.compact).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack {
                    RoundButton(icon: "gearshape", label: tr("Settings"), isPlain: isColumn) { app.showsSettings = true }
                    Spacer()
                    accountButton
                }
                .padding(.horizontal, size(drawer: 20, column: 12, mac: 12)).padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder
    private var accountButton: some View {
        let model = AccountModel.shared
        if let account = model.account {
            Button { app.showsAccount = true } label: {
                Avatar(url: account.avatar, size: size(drawer: 44, column: 32, mac: 26))
                    .overlay(alignment: .topTrailing) {
                        if model.unread > 0 {
                            Text(model.unread > 99 ? "99+" : "\(model.unread)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(.white).padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                                .background(Color(red: 0.18, green: 0.44, blue: 0.85), in: Capsule()).offset(x: 6, y: -6)
                        }
                    }
                    .frame(minWidth: Platform.size(44, mac: 30), minHeight: Platform.size(44, mac: 30)).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .widePopover(isPresented: Bindable(app).showsAccount, width: 300) { AccountSheet { app.show($0) } }
            .accessibilityLabel(tr("Account")).accessibilityValue(model.unread > 0 ? tr("\(model.unread) unread") : "")
        } else {
            RoundButton(icon: "person", label: tr("Sign in"), isPlain: isColumn) { app.showsSignIn = true }
        }
    }

    private func row(_ feed: Feed, @ViewBuilder icon: () -> some View) -> some View {
        // Search results, favorites and notifications take the feed's place beside the sidebar.
        let isSelected = app.list == nil && app.feed == feed
        return Button { app.select(feed) } label: {
            HStack(spacing: size(drawer: 12, column: 10, mac: 8)) {
                icon().frame(width: size(drawer: 26, column: 24, mac: 22), height: size(drawer: 26, column: 24, mac: 22))
                // Takes no room of its own, so it can stay while only icons fit.
                Color.clear.overlay(alignment: .leading) {
                    Text(feed.title).font(.app(size(drawer: 17, column: 16, mac: 16))).foregroundStyle(Color.ink).lineLimit(1)
                        .opacity(isCompact ? 0 : 1)
                }
            }
            .padding(.leading, inset).padding(.trailing, isCompact ? 0 : 12).frame(maxWidth: .infinity, alignment: .leading).frame(height: size(drawer: 46, column: 40, mac: 32))
            .background(isSelected ? Color.selected : .clear, in: RoundedRectangle(cornerRadius: size(drawer: 14, column: 10, mac: 8), style: .continuous))
            .hoverFill(radius: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isCompact ? feed.title : "")
        .accessibilityLabel(feed.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension HomeTab {
    var icon: String {
        switch self {
        case .hot: "flame"
        case .all: "square.stack"
        case .tech: "chevron.left.forwardslash.chevron.right"
        case .creative: "lightbulb"
        case .play: "gamecontroller"
        case .apple: "apple.logo"
        case .jobs: "briefcase"
        case .deals: "tag"
        case .city: "building.2"
        case .qna: "questionmark.bubble"
        case .r2: "circle.grid.2x2"
        }
    }
}

import SwiftUI
import X2VEKit

struct Sidebar: View {
    /// Icons without names, to leave more room for reading.
    var isCompact = false
    /// In its own column it is always in view, so it is quieter and smaller than the phone's drawer.
    private var isColumn: Bool { Layout.shared.isWide }
    @Environment(AppModel.self) private var app

    private func size(drawer: CGFloat, column: CGFloat, mac: CGFloat) -> CGFloat { Platform.isMac ? mac : isColumn ? column : drawer }

    var body: some View {
        VStack(spacing: 0) {
            // In its own column the name and the button are in the title bar.
            if !Layout.shared.isWide {
                HStack {
                    Text("x2ve").font(.app(24, .semibold)).foregroundStyle(Color.ink)
                    Spacer()
                    RoundButton(icon: "magnifyingglass", label: tr("Find a node")) { app.showsNodes = true }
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
                        .padding(.horizontal, isCompact ? 0 : 12).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: isCompact ? .center : .leading)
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
                .padding(.vertical, 8)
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
        let isSelected = app.feed == feed
        return Button { app.select(feed) } label: {
            HStack(spacing: size(drawer: 12, column: 10, mac: 8)) {
                icon().frame(width: size(drawer: 26, column: 24, mac: 22), height: size(drawer: 26, column: 24, mac: 22))
                if !isCompact {
                    Text(feed.title).font(.app(size(drawer: 17, column: 16, mac: 16))).foregroundStyle(Color.ink).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, isCompact ? 0 : 12).frame(maxWidth: .infinity, minHeight: size(drawer: 46, column: 40, mac: 32))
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

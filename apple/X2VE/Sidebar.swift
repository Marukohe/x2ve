import SwiftUI
import X2VEKit

struct Sidebar: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("x2ve").font(.app(24, .semibold)).foregroundStyle(Color.ink)
                Spacer()
                RoundButton(icon: "magnifyingglass", label: tr("Find a node")) { app.showsNodes = true }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(HomeTab.allCases) { tab in
                        row(.tab(tab)) {
                            Image(systemName: tab.icon).font(.system(size: 17)).foregroundStyle(Color.ink)
                        }
                    }
                    Rectangle().fill(Color.hairline).frame(height: 1).padding(.horizontal, 12).padding(.vertical, 10)
                    ForEach(app.pinned) { node in
                        row(.node(node)) { NodeTile(title: node.title) }
                    }
                    Button { app.showsNodes = true } label: {
                        HStack(spacing: 6) {
                            Text(tr("All nodes"))
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium))
                        }
                        .font(.app(15)).foregroundStyle(Color.soft)
                        .padding(.horizontal, 12).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.hidden)

            HStack {
                RoundButton(icon: "gearshape", label: tr("Settings")) { app.showsSettings = true }
                Spacer()
                accountButton
            }
            .padding(.horizontal, 20).padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var accountButton: some View {
        let model = AccountModel.shared
        if let account = model.account {
            Button { app.showsAccount = true } label: {
                Avatar(url: account.avatar, size: 44)
                    .overlay(alignment: .topTrailing) {
                        if model.unread > 0 {
                            Text(model.unread > 99 ? "99+" : "\(model.unread)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(.white).padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                                .background(Color(red: 0.18, green: 0.44, blue: 0.85), in: Capsule()).offset(x: 6, y: -6)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("Account")).accessibilityValue(model.unread > 0 ? tr("\(model.unread) unread") : "")
        } else {
            RoundButton(icon: "person", label: tr("Sign in")) { app.showsSignIn = true }
        }
    }

    private func row(_ feed: Feed, @ViewBuilder icon: () -> some View) -> some View {
        let isSelected = app.feed == feed
        return Button { app.select(feed) } label: {
            HStack(spacing: 12) {
                icon().frame(width: 26, height: 26)
                Text(feed.title).font(.app(17)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(minHeight: 46)
            .background(isSelected ? Color.selected : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Nodes have no common icons, so use the first character of the name and a fixed color.
struct NodeTile: View {
    let title: String

    private var hue: Double {
        Double(title.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % 360) / 360
    }

    var body: some View {
        Text(String(title.prefix(1)).uppercased())
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(Color(hue: hue, saturation: 0.55, brightness: 0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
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

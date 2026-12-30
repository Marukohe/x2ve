import SwiftUI
import X2VEKit

/// Topics that contain the words, in their text or in a reply.
struct SearchView: View {
    let query: String
    @Environment(AppModel.self) private var app
    @State private var results: SearchResults
    @State private var order = SearchOrder.relevance
    private let account = AccountModel.shared

    init(query: String) {
        self.query = query
        _results = State(initialValue: SearchResults(query))
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                Pills(options: [(tr("Best match"), SearchOrder.relevance), (tr("Newest"), .newest)], selection: $order)
                    .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 8)
                Text(tr("Results from sov2ex.com")).font(.app(13)).foregroundStyle(Color.soft)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 4)
                if let error = results.error, !results.hits.isEmpty {
                    Text(tr("\(error.searchText). Showing earlier content.")).font(.app(13)).foregroundStyle(Color.soft)
                        .multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 10)
                }
                ForEach(shown) { SearchRow(hit: $0).equatable() }
                end
            }
            .padding(.bottom, 24).readableWidth()
        }
        .background(Color.canvas)
        .refreshable { await Task { await results.search(order) }.value }
        .task(id: order) { await results.open(order) }
        .onChange(of: app.refreshes) { Task { await results.search(order) } }
        .onChange(of: results.hits) { for hit in results.hits { TopicHeading.remember(hit.id, title: hit.title.map(\.text).joined()) } }
        .navigationTitle(query).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if Platform.isMac {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await results.search(order) } } label: { Image(systemName: "arrow.clockwise").foregroundStyle(Color.ink) }
                        .accessibilityLabel(tr("Refresh"))
                }
            }
        }
    }

    private var shown: [SearchHit] { results.hits.filter { !account.isBlocked($0.author) } }

    /// What follows the results, or stands in for them.
    @ViewBuilder
    private var end: some View {
        if let more = results.more {
            if let error = results.moreError {
                VStack(spacing: 6) {
                    Text(error.searchText).font(.app(14)).foregroundStyle(Color.soft).multilineTextAlignment(.center)
                    Button(tr("Retry")) { Task { await results.loadMore() } }
                        .font(.app(15, .medium)).foregroundStyle(Color.ink).buttonStyle(.plain)
                        .frame(minWidth: 88, minHeight: Platform.size(44, mac: 28)).contentShape(Rectangle())
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
            } else {
                // In a task of its own, since scrolling away would cancel this one.
                ProgressView().padding(.vertical, 24).task(id: more) { await Task { await results.loadMore() }.value }
            }
        } else if shown.isEmpty {
            if let error = results.error { StatusView(title: error.searchText) { Task { await results.search(order) } } }
            else if results.loaded { StatusView(title: tr("No matching topic")) }
            else { ProgressView().padding(.vertical, 160) }
        }
    }
}

/// Looks up on its own whether the topic was read, so opening one does not rebuild the list.
private struct SearchRow: View, Equatable {
    let hit: SearchHit
    @Environment(AppModel.self) private var app

    nonisolated static func == (a: Self, b: Self) -> Bool { a.hit == b.hit }

    var body: some View {
        let isOpen = Layout.shared.isWide && app.path.first == .topic(hit.id)
        VStack(spacing: 0) {
            RouteLink(route: .topic(hit.id)) {
                VStack(alignment: .leading, spacing: 6) {
                    marked(hit.title, app.isRead(hit.id) && !isOpen ? .soft : .ink).font(.app(17)).lineSpacing(3)
                    if !hit.excerpt.isEmpty {
                        (Text(verbatim: hit.isReply ? tr("Reply") + " · " : "").foregroundStyle(Color.soft) + marked(hit.excerpt, .soft))
                            .font(.app(14)).lineSpacing(2).lineLimit(3)
                    }
                    Text([hit.author, hit.date?.ago, hit.replies > 0 ? tr("\(hit.replies) replies") : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(.app(13)).foregroundStyle(Color.soft).lineLimit(1)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, Platform.size(14, mac: 11)).contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle())
            .background { if isOpen { RoundedRectangle(cornerRadius: Platform.size(14, mac: 10), style: .continuous).fill(Color.selected).padding(.horizontal, 8) } }
            .hoverFill(radius: 10, inset: 8)
            Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.horizontal, 20)
        }
    }

    private func marked(_ pieces: [SearchHit.Piece], _ color: Color) -> Text {
        pieces.reduce(Text(verbatim: "")) { $0 + Text(verbatim: $1.text).foregroundStyle($1.isMatch ? Color.brand : color) }
    }
}

private extension V2EXError {
    /// The usual texts speak of V2EX, which has no part in a search.
    @MainActor var searchText: String {
        switch self {
        case .offline: tr("Cannot reach sov2ex.com. Check your network")
        case .rateLimited: errorDescription ?? ""
        default: tr("Search is not available right now. Try again later")
        }
    }
}

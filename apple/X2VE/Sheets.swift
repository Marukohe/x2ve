import SwiftUI
import X2VEKit

struct NodesSheet: View {
    /// Set when a node is wanted for something other than showing its topics.
    var choose: ((NodeRef) -> Void)?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// Kept between visits, so the list is there from the first frame.
    private static var known: [NodeInfo] = []
    @State private var nodes = NodesSheet.known
    @State private var results = NodesSheet.known
    @State private var error: String?
    @State private var query = ""

    private static func search(_ nodes: [NodeInfo], _ query: String) async -> [NodeInfo] {
        let word = query.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return nodes }
        return await Task.detached(priority: .userInitiated) {
            nodes.filter { node in
                ([node.title, node.name] + (node.aliases ?? [])).contains { $0.localizedCaseInsensitiveContains(word) }
            }
        }.value
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: choose == nil ? tr("All nodes") : tr("Choose a node"))
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.soft)
                TextField(choose == nil ? tr("Search nodes and topics") : tr("Search nodes"), text: $query).font(.app(16))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(choose == nil ? .search : .done).onSubmit(searchTopics)
            }
            .padding(.horizontal, 14).frame(minHeight: Platform.size(44, mac: 32)).background(Color.card, in: Capsule())
            .padding(.horizontal, 18).padding(.bottom, 12)

            if let problem = app.nodeProblem {
                Text(problem).font(.app(14)).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24).padding(.bottom, 10)
            }

            ScrollView {
                if !words.isEmpty { topicSearch }
                if nodes.isEmpty {
                    if let error { StatusView(title: error) { Task { await load() } } }
                    else { ProgressView().padding(.vertical, 120) }
                } else if results.isEmpty {
                    // The row above still leads somewhere.
                    if words.isEmpty { StatusView(title: tr("No matching node")) }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { node in NodeRow(node: node, choose: choose) }
                    }
                    .cardSurface().padding(.horizontal, 18).padding(.bottom, 30)
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .task { await load() }
        .onChange(of: app.pinned) { app.nodeProblem = nil }
        .onDisappear { app.nodeProblem = nil }
        .task(id: query) {
            let found = await Self.search(nodes, query)
            if !Task.isCancelled, results != found { results = found }
        }
    }

    /// What to look for in topics; empty while only a node is wanted.
    private var words: String { choose == nil ? query.trimmingCharacters(in: .whitespacesAndNewlines) : "" }

    /// Only when asked: the words go to another service.
    private func searchTopics() {
        guard !words.isEmpty else { return }
        dismiss()
        app.show(.search(words))
    }

    private var topicSearch: some View {
        Button(action: searchTopics) {
            HStack(spacing: 12) {
                Image(systemName: "text.magnifyingglass").font(.system(size: Platform.size(17, mac: 14))).foregroundStyle(Color.brand).frame(width: 22)
                Text(tr("Search topics for “\(words)”")).font(.app(16)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.soft)
            }
            .padding(.horizontal, 16).frame(minHeight: Platform.size(50, mac: 36)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).cardSurface().padding(.horizontal, 18).padding(.bottom, 12)
        .accessibilityIdentifier("search-topics")
    }

    private func load() async {
        error = nil
        do {
            let all = try await V2EXClient.shared.nodes()
            guard all != nodes else { return }
            let found = await Self.search(all, query)
            Self.known = all
            nodes = all
            results = found
        }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }
}

private struct NodeRow: View {
    let node: NodeInfo
    let choose: ((NodeRef) -> Void)?
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 0) {
            Button { dismiss(); if let choose { choose(node.ref) } else { app.select(.node(node.ref)) } } label: {
                HStack(spacing: 12) {
                    NodeIcon(node: node.ref)
                    Text(node.title).font(.app(16)).foregroundStyle(Color.ink).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(node.topics.formatted()).font(.app(13)).monospacedDigit().foregroundStyle(Color.soft)
                }
                .padding(.leading, 16).padding(.trailing, choose == nil ? 0 : 16).frame(minHeight: Platform.size(50, mac: 36)).contentShape(Rectangle())
            }
            if choose == nil { star }
        }
        .buttonStyle(.plain)
    }

    private var star: some View {
        Button { app.togglePin(node.ref) } label: {
            Image(systemName: app.isPinned(node.ref) ? "star.fill" : "star")
                .font(.system(size: 15)).foregroundStyle(app.isPinned(node.ref) ? Color.brand : Color.soft)
                .frame(width: 48, height: Platform.size(50, mac: 36)).contentShape(Rectangle())
        }
        .accessibilityLabel(app.isPinned(node.ref) ? tr("Remove \(node.title) from sidebar") : tr("Pin \(node.title) to sidebar"))
    }
}

struct SettingsSheet: View {
    private let account = AccountModel.shared
    @State private var cleared = false
    @State private var choosesReplyStyle = false
    @State private var showsUpdate = false

    var body: some View {
        @Bindable var settings = Settings.shared
        @Bindable var localization = Localization.shared
        VStack(spacing: 0) {
            SheetHeader(title: tr("Settings"))
            ScrollView {
                VStack(spacing: Platform.size(22, mac: 14)) {
                    choices {
                        choice(tr("Appearance")) {
                            Pills(options: Appearance.allCases.map { ($0.title, $0) }, selection: $settings.appearance)
                        }
                        choice(tr("Language")) {
                            Pills(options: Language.allCases.map { ($0.title, $0) }, selection: $localization.choice)
                        }
                        choice(tr("Text size")) {
                            Pills(options: Settings.textScales.map { ($0.title, $0.value) }, selection: $settings.textScale)
                        }
                    }

                    VStack(spacing: 0) {
                        Button { choosesReplyStyle = true } label: {
                            HStack(spacing: 8) {
                                Text(tr("Reply layout"))
                                Spacer()
                                Text(settings.replyStyle.title).foregroundStyle(Color.soft)
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.soft)
                            }
                            .padding(.horizontal, 16).frame(minHeight: Platform.size(54, mac: 42)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 16)
                        if !Platform.isMac {
                            Toggle(tr("Haptics"), isOn: $settings.haptics).tint(.brand)
                                .padding(.horizontal, 16).frame(minHeight: 54)
                            Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 16)
                        }
                        Button {
                            V2EXClient.shared.clearCache()
                            Haptics.light()
                            cleared = true
                        } label: {
                            HStack {
                                Text(tr("Clear offline content"))
                                Spacer()
                                if cleared { Text(tr("Cleared")).foregroundStyle(Color.soft) }
                            }
                            .padding(.horizontal, 16).frame(minHeight: Platform.size(54, mac: 42)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .cardSurface()

                    #if targetEnvironment(macCatalyst)
                    Button {
                        showsUpdate = true
                        Task { await Updates.shared.check() }
                    } label: {
                        HStack(spacing: 8) {
                            Text(tr("Check for updates"))
                            Spacer()
                            if case .available(let release) = Updates.shared.state { Text(tr("x2ve \(release.version) is available")).foregroundStyle(Color.brand) }
                            else { Text(Updates.shared.current).foregroundStyle(Color.soft) }
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.soft)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 42).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).cardSurface()
                    .sheet(isPresented: $showsUpdate) { UpdateSheet().sheetStyle().macSheet(height: 340) }
                    #endif

                    if !account.blocked.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(tr("Blocked users")).frame(minHeight: 50)
                            ForEach(account.blocked, id: \.self) { name in
                                HStack {
                                    Text(name).foregroundStyle(Color.soft).lineLimit(1)
                                    Spacer()
                                    Button(tr("Unblock")) { Haptics.selection(); account.unblock(name) }
                                        .buttonStyle(.plain).foregroundStyle(Color.brand).frame(minHeight: 44)
                                }
                            }
                        }
                        .padding(.horizontal, 16).padding(.bottom, 6).cardSurface()
                    }

                }
                .font(.app(16)).foregroundStyle(Color.ink)
                .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 30)
            }
        }
        .sheet(isPresented: $choosesReplyStyle) { ReplyStyleSheet().sheetStyle().macSheet(height: 560) }
    }

    /// One card with a line for each choice on a Mac, a card for each elsewhere.
    @ViewBuilder
    private func choices(@ViewBuilder _ content: () -> some View) -> some View {
        if Platform.isMac { VStack(spacing: 12, content: content).padding(14).cardSurface() } else { content() }
    }

    @ViewBuilder
    private func choice(_ title: String, @ViewBuilder _ pills: () -> some View) -> some View {
        if Platform.isMac {
            HStack(spacing: 12) {
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                pills().frame(width: 330)
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                pills()
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16).cardSurface()
        }
    }
}

struct Pills<Value: Equatable>: View {
    let options: [(title: String, value: Value)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = option.value == selection
                Button { Haptics.selection(); selection = option.value } label: {
                    Text(option.title).font(.app(Platform.size(14, mac: 13), isSelected ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: Platform.size(36, mac: 24))
                        .background {
                            if isSelected { Capsule().fill(Color.thumb).shadow(color: .black.opacity(0.12), radius: 3, y: 1) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(Platform.size(4, mac: 2)).background(Color.track, in: Capsule())
    }
}

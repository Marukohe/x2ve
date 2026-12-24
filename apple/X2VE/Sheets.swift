import SwiftUI
import X2VEKit

struct NodesSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var nodes: [NodeInfo] = []
    @State private var error: String?
    @State private var query = ""

    private var results: [NodeInfo] {
        let word = query.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return nodes }
        return nodes.filter { node in
            ([node.title, node.name] + (node.aliases ?? [])).contains { $0.localizedCaseInsensitiveContains(word) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "全部节点")
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.soft)
                TextField("搜索节点", text: $query).font(.app(16))
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .padding(.horizontal, 14).frame(minHeight: 44).background(Color.card, in: Capsule())
            .padding(.horizontal, 18).padding(.bottom, 12)

            ScrollView {
                if nodes.isEmpty {
                    if let error { StatusView(title: error) { Task { await load() } } }
                    else { ProgressView().padding(.vertical, 120) }
                } else if results.isEmpty {
                    StatusView(title: "没有找到这个节点")
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(results) { node in row(node) }
                    }
                    .cardSurface().padding(.horizontal, 18).padding(.bottom, 30)
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .task { await load() }
    }

    private func row(_ node: NodeInfo) -> some View {
        HStack(spacing: 0) {
            Button { dismiss(); app.select(.node(node.ref)) } label: {
                HStack(spacing: 12) {
                    NodeTile(title: node.title)
                    Text(node.title).font(.app(16)).foregroundStyle(Color.ink).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(node.topics.formatted()).font(.app(13)).monospacedDigit().foregroundStyle(Color.soft)
                }
                .padding(.leading, 16).frame(minHeight: 50).contentShape(Rectangle())
            }
            Button { app.togglePin(node.ref) } label: {
                Image(systemName: app.isPinned(node.ref) ? "star.fill" : "star")
                    .font(.system(size: 15)).foregroundStyle(app.isPinned(node.ref) ? Color.brand : Color.soft)
                    .frame(width: 48, height: 50).contentShape(Rectangle())
            }
            .accessibilityLabel(app.isPinned(node.ref) ? "从侧栏移除\(node.title)" : "把\(node.title)固定到侧栏")
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        error = nil
        do { nodes = try await V2EXClient.shared.nodes() }
        catch is CancellationError {}
        catch { self.error = error.localizedDescription }
    }
}

struct SettingsSheet: View {
    @State private var cleared = false

    var body: some View {
        @Bindable var settings = Settings.shared
        VStack(spacing: 0) {
            SheetHeader(title: "设置")
            ScrollView {
                VStack(spacing: 22) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("外观")
                        Pills(options: Appearance.allCases.map { ($0.title, $0) }, selection: $settings.appearance)
                    }
                    .padding(16).cardSurface()

                    VStack(alignment: .leading, spacing: 14) {
                        Text("字号")
                        Pills(options: Settings.textScales.map { ($0.title, $0.value) }, selection: $settings.textScale)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16).cardSurface()

                    VStack(spacing: 0) {
                        Toggle("触感反馈", isOn: $settings.haptics).tint(.brand)
                            .padding(.horizontal, 16).frame(minHeight: 54)
                        Rectangle().fill(Color.hairline).frame(height: 0.5).padding(.leading, 16)
                        Button {
                            V2EXClient.shared.clearCache()
                            Haptics.light()
                            cleared = true
                        } label: {
                            HStack {
                                Text("清除离线内容")
                                Spacer()
                                if cleared { Text("已清除").foregroundStyle(Color.soft) }
                            }
                            .padding(.horizontal, 16).frame(minHeight: 54).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .cardSurface()

                }
                .font(.app(16)).foregroundStyle(Color.ink)
                .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 30)
            }
        }
    }
}

private struct Pills<Value: Equatable>: View {
    let options: [(title: String, value: Value)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = option.value == selection
                Button { Haptics.selection(); selection = option.value } label: {
                    Text(option.title).font(.app(14, isSelected ? .semibold : .regular))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(isSelected ? Color.selected : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4).background(Color.subtle, in: Capsule())
    }
}

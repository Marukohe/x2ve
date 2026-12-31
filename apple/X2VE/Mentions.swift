import SwiftUI
import X2VEKit

/// The people offered while an @ is being written. Picking one only changes the text.
@MainActor @Observable
final class MentionModel {
    private(set) var people: [Mention.Person] = []
    private(set) var index = 0
    /// Whether to show which one the Return key takes. On a touch screen nobody is chosen before the tap.
    var hasKeys = Platform.isMac
    @ObservationIgnored private(set) var query: Mention.Query?
    @ObservationIgnored var find: (() -> [Mention.Person])?
    /// Found once for each @, so that typing stays quick in a long topic.
    @ObservationIgnored private var everyone: [Mention.Person]?
    /// Put away by hand; stays so until another @ is written.
    @ObservationIgnored private var isDismissed = false

    var isShown: Bool { !people.isEmpty }
    var current: Mention.Person? { people.indices.contains(index) ? people[index] : nil }

    func update(_ new: Mention.Query?) {
        guard new != query else { return }
        if new?.range.location != query?.range.location {
            everyone = nil
            isDismissed = false
        }
        query = new
        guard let new, !isDismissed else { return show([]) }
        let everyone = everyone ?? find?() ?? []
        self.everyone = everyone
        show(Mention.matches(new.name, in: everyone))
    }

    func close() { update(nil) }

    func dismiss() {
        isDismissed = true
        show([])
    }

    func move(_ step: Int) {
        let next = min(max(index + step, 0), people.count - 1)
        guard next != index, people.indices.contains(next) else { return }
        index = next
        announce(tr("Mention \(people[next].name)"))
    }

    private func show(_ new: [Mention.Person]) {
        guard new != people else { return }
        if people.isEmpty { announce(tr("People to mention: \(new.count)")) }
        people = new
        index = 0
    }

    /// The focus stays in the text, so VoiceOver has to be told. It finishes reading the typed letter first.
    private func announce(_ text: String) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .announcement, argument: NSAttributedString(string: text, attributes: [.accessibilitySpeechQueueAnnouncement: true]))
    }
}

/// Lies over the reply bar and shows the people above it, without taking room from the topic.
struct MentionPopup: View {
    let state: ReplyState
    /// How far the bar is from the top of the window.
    @State private var top: CGFloat = 0

    var body: some View {
        let mentions = state.mentions
        Color.clear.allowsHitTesting(false)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top = $0 }
            .overlay(alignment: .topLeading) {
                Group {
                    if mentions.isShown, state.isActive {
                        MentionList(people: mentions.people, marked: mentions.hasKeys ? mentions.current?.id : nil, room: top - 80) { state.editor.insert($0) }
                            .transition(.opacity.combined(with: .offset(y: 8)))
                    }
                }
                // Without a height of its own, it reaches up from the top of the bar.
                .frame(height: 0, alignment: .bottom).offset(y: -6)
            }
            .animation(.snappy(duration: 0.2), value: mentions.isShown)
    }
}

/// One row to swipe through on a phone, a list in a wide window. Opaque, as the topic lies right behind it.
private struct MentionList: View {
    let people: [Mention.Person]
    let marked: String?
    /// How high the list can be.
    let room: CGFloat
    let pick: (Mention.Person) -> Void

    private static var rowHeight: CGFloat {
        let size = Platform.size(44, mac: 32)
        return max(size, UIFontMetrics.default.scaledValue(for: size) * Settings.shared.textScale)
    }

    var body: some View {
        let isWide = Layout.shared.isWide, shape = RoundedRectangle(cornerRadius: isWide ? 14 : 22, style: .continuous)
        ScrollViewReader { proxy in
            Group { if isWide { list } else { strip } }
                .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical]).scrollDismissesKeyboard(.never)
                .onChange(of: marked) { if let marked { withAnimation(.snappy(duration: 0.15)) { proxy.scrollTo(marked) } } }
                .onChange(of: people) { if let first = people.first { proxy.scrollTo(first.id, anchor: isWide ? .top : .leading) } }
        }
        .background(Color.card, in: shape).clipShape(shape)
        .overlay { shape.strokeBorder(Color.hairline, lineWidth: 0.75).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .accessibilityElement(children: .contain).accessibilityIdentifier("mentions")
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) { ForEach(people) { row($0, avatar: 26) } }.padding(.horizontal, 5)
        }
        .scrollIndicators(.hidden).frame(height: Self.rowHeight)
    }

    private var list: some View {
        // Half a row more says that there are others below.
        let rows = people.count > 6 ? 6.5 : CGFloat(people.count)
        return ScrollView {
            LazyVStack(spacing: 0) { ForEach(people) { row($0, avatar: Platform.size(28, mac: 22)) } }.padding(5)
        }
        .frame(width: Platform.size(280, mac: 240), height: min(rows * Self.rowHeight + 10, max(room, Self.rowHeight + 10)))
    }

    private func row(_ person: Mention.Person, avatar: CGFloat) -> some View {
        let isWide = Layout.shared.isWide, isMarked = person.id == marked
        return Button { pick(person) } label: {
            HStack(spacing: 8) {
                Avatar(url: person.avatar, size: avatar)
                Text(person.name).font(.app(15, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                if isWide { Spacer(minLength: 0) }
            }
            .padding(.horizontal, 8).frame(height: Self.rowHeight)
            .background {
                if isMarked { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.selected).padding(.vertical, isWide ? 0 : 5) }
            }
            .contentShape(Rectangle()).hoverFill(radius: 10)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("Mention \(person.name)")).accessibilityAddTraits(isMarked ? .isSelected : [])
    }
}

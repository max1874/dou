import SwiftUI

/// What the search page opens on: what Dou last wrote down, and the last pictures Max sent.
struct RecentView: View {
    @Environment(Conversation.self) private var conversation
    @State private var width: CGFloat = 0

    #if os(macOS)
    private static let gap: CGFloat = 16
    private static let card: CGFloat = 158
    #else
    private static let gap: CGFloat = 11
    private static let card: CGFloat = 166
    #endif

    var body: some View {
        let recent = conversation.recent
        VStack(alignment: .leading, spacing: Self.gap * 2.5) {
            if let notes = recent?.notes, !notes.isEmpty {
                LazyVGrid(columns: columns, spacing: Self.gap) {
                    ForEach(notes, id: \.path) { NoteCard(note: $0).frame(height: Self.card) }
                }
            }
            if let images = recent?.images, !images.isEmpty { pictures(images) }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        // Asked again whenever Dou is reached: the page may be open before he is.
        .task(id: conversation.connection == .online) { await conversation.refreshRecent() }
        .motion(.presence, value: recent)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(spacing: Self.gap), count: width < 820 ? 2 : 3)
    }

    @ViewBuilder private func pictures(_ names: [String]) -> some View {
        #if os(macOS)
        HStack(spacing: 12) {
            // As many as leave each its width, at the height of a screenshot.
            ForEach(names.prefix(max(2, Int(width / 210))), id: \.self) { Picture(name: $0).frame(height: 330) }
        }
        #else
        ScrollView(.horizontal) {
            HStack(spacing: 10) { ForEach(names, id: \.self) { Picture(name: $0).frame(width: 103, height: 150) } }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        #endif
    }
}

private struct NoteCard: View {
    @Environment(\.conversationActions) private var actions
    let note: Recent.Written

    var body: some View {
        Button { actions.open(.note(NoteReference(path: note.path, line: note.line))) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(note.title).text(.headline).lineLimit(2).layoutPriority(1)
                Text(Markdown.plainSummary(note.text)).text(.callout).lineSpacing(3).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Text(note.at.shortName).text(.footnote).monospacedDigit().foregroundStyle(.tertiary).layoutPriority(1)
            }
            .multilineTextAlignment(.leading)
            #if os(macOS)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            #else
            .padding(16)
            #endif
            .background(Tokens.field, in: .rect(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}

/// A picture filling its place, opened by a press.
private struct Picture: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.conversationActions) private var actions
    let name: String
    @State private var photo: ConversationPhoto?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button { if let photo { actions.viewPhoto(photo) } } label: {
            shape.fill(Tokens.field)
                .overlay { if let photo { Image(platformImage: photo.thumbnail).resizable().scaledToFill() } }
                .clipShape(shape)
                .overlay(shape.strokeBorder(Tokens.line))
                .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("看大图")
        .motion(.presence, value: photo != nil)
        .task(id: conversation.connection == .online) {
            guard photo == nil, let data = await conversation.imageData(name) else { return }
            photo = await Task.detached { ConversationPhoto(name: name, data: data) }.value
        }
    }
}

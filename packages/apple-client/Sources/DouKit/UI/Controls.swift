import SwiftUI

// What Dou's pages are made of: a title, rows over hairlines, and three buttons. No boxes, no cards, no system groups.

#if os(macOS)
private let rowPadding: CGFloat = 13
private let pillHeight: CGFloat = 46
#else
private let rowPadding: CGFloat = 16
private let pillHeight: CGFloat = 52
#endif

/// The name at the head of a page: 32 points where it has the page to itself, 24 in the Mac's side panel.
public struct PageTitle: View {
    private let text: String
    private let size: CGFloat

    /// `large` where the Mac gives the title a page of its own too.
    public init(_ text: String, large: Bool = false) {
        self.text = text
        #if os(macOS)
        size = large ? 32 : 24
        #else
        size = 32
        #endif
    }

    public var body: some View {
        Text(text)
            .sized(size, .semibold)
            .tracking(-size * 0.01)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The hairline between rows.
public struct Rule: View {
    public init() {}

    public var body: some View { Rectangle().fill(Tokens.line).frame(height: 1).accessibilityHidden(true) }
}

/// One row of a page, under a hairline unless it is the first.
public struct Line<Content: View>: View {
    private let first: Bool
    private let alignment: VerticalAlignment
    private let content: Content

    public init(first: Bool = false, alignment: VerticalAlignment = .center, @ViewBuilder content: () -> Content) {
        self.first = first
        self.alignment = alignment
        self.content = content()
    }

    public var body: some View {
        VStack(spacing: 0) {
            if !first { Rule() }
            HStack(alignment: alignment, spacing: 14) { content }
                .text(.body)
                .frame(maxWidth: .infinity, minHeight: 25, alignment: .leading)
                .padding(.vertical, rowPadding)
        }
        .contentShape(.rect)
    }
}

/// A row's own icon, in the width the services' marks take, so the names after them line up.
public struct LineIcon: View {
    private let kind: Icon.Kind

    public init(_ kind: Icon.Kind) { self.kind = kind }

    public var body: some View { Icon(kind, size: 21).frame(width: 26, height: 26) }
}

/// A row or a word that is pressed: it dims under the finger, and lights under the pointer when it stood back.
public struct PressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.5 : enabled ? 1 : 0.4)
            .contentShape(.rect)
            .motion(.press, value: configuration.isPressed)
    }
}

/// The one filled button of a page: the reverse of the page, as Max's own words are.
public struct PillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .text(.body, weight: .medium)
            .foregroundStyle(Tokens.onMine)
            .frame(maxWidth: .infinity, minHeight: pillHeight)
            .background(Tokens.mine, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : enabled ? 1 : 0.3)
            .contentShape(.capsule)
            .motion(.press, value: configuration.isPressed)
    }
}

/// The same shape, quiet: one of two answers to a question.
public struct QuietPillStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .text(.body, weight: .medium)
            .frame(maxWidth: .infinity, minHeight: pillHeight)
            .background(Tokens.field, in: .capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.capsule)
            .motion(.press, value: configuration.isPressed)
    }
}

/// A small button inside a line: a hairline around its words.
public struct OutlineStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .text(.callout)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Tokens.ink.opacity(configuration.isPressed ? 0.07 : 0), in: .rect(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Tokens.ink.opacity(0.13)))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(.rect)
            .motion(.press, value: configuration.isPressed)
    }
}

/// On and off, in Dou's blue.
public struct SwitchStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Tokens.accent : Tokens.ink.opacity(0.16))
                .frame(width: 50, height: 30)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().fill(.white).padding(2) }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .motion(.swap, value: configuration.isOn)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Something that went wrong, and at most one thing to do about it, in an outline at Dou's side of the conversation.
public struct Trouble<Action: View>: View {
    private let text: String
    private let action: Action

    public init(_ text: String, @ViewBuilder action: () -> Action = { EmptyView() }) {
        self.text = text
        self.action = action()
    }

    public var body: some View {
        let hasAction = Action.self != EmptyView.self
        HStack(spacing: 14) {
            Text(text).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            action.buttonStyle(OutlineStyle())
        }
        .text(.callout)
        .padding(.leading, 16)
        .padding(.trailing, hasAction ? 8 : 16)
        .padding(.vertical, hasAction ? 7 : 9)
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Tokens.line))
    }
}

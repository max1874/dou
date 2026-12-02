import SwiftUI

/// Dou himself at the head of a page about him: his face, his name, and the one thing to know about him now.
public struct DouHeader: View {
    @Environment(Conversation.self) private var conversation
    /// Where he runs, said when he is there: "在这台 Mac 上", "在主 Mac 上".
    private let place: String

    public init(place: String) { self.place = place }

    public var body: some View {
        VStack(spacing: 0) {
            Face(size: 76)
            Text("Dou").font(.title2.weight(.semibold)).padding(.top, 14)
            HStack(spacing: 6) {
                Circle().fill(dot).frame(width: 7, height: 7)
                Text(state).multilineTextAlignment(.center)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.top, 5)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity)
    }

    private var state: String {
        switch conversation.connection {
        case .online: "在线 · " + place
        case .connecting: "正在连接…"
        case .offline(let reason): "连不上：" + reason
        case .unpaired: "配对失效了"
        }
    }

    private var dot: AnyShapeStyle {
        switch conversation.connection {
        case .online: AnyShapeStyle(Tokens.ok)
        case .connecting: AnyShapeStyle(.tertiary)
        case .offline, .unpaired: AnyShapeStyle(Tokens.danger)
        }
    }
}

/// The one filled button of a page: ink on the page, the page's colour for its words.
public struct InkButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.background)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(.primary.opacity(configuration.isPressed ? 0.7 : enabled ? 1 : 0.3), in: .capsule)
            .motion(.press, value: configuration.isPressed)
    }
}

/// The button beside it: the same shape, quiet.
public struct QuietCapsuleButtonStyle: ButtonStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Tokens.bubble.opacity(configuration.isPressed ? 0.6 : 1), in: .capsule)
            .motion(.press, value: configuration.isPressed)
    }
}

/// A group of a page: its name, a rule, and its rows, each closed by a rule. No boxes.
public struct Part<Content: View>: View {
    private let title: String
    private let content: Content

    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 8)
                .accessibilityAddTraits(.isHeader)
            Divider()
            content
        }
    }
}

/// A row of a part: what it is, a quieter line about it, and its control or value at the trailing edge.
public struct Row<Control: View>: View {
    private let title: String
    private let detail: String?
    private let control: Control

    public init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control = { EmptyView() }) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    public var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }
        .frame(minHeight: 30)
        .padding(.vertical, 11)
        Divider()
    }
}

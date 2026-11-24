import SwiftUI

/// Native SwiftUI port of the `coss.com/ui` component library:
/// crisp translucent borders, subtle bottom shadows (`shadow-xs`), `Frame` double-bezel containers,
/// tactile `Button` variants, `Badge`, `Kbd`, `SegmentedControl`, `SearchField`, and `Empty`.

// MARK: - Button (`coss.com/ui/docs/components/button`)

enum CossButtonVariant {
    case primary
    case outline
    case secondary
    case ghost
    case destructive
    case destructiveOutline
}

enum CossButtonSize {
    case xs
    case sm
    case md
    case icon

    var fontSize: CGFloat {
        switch self {
        case .xs: 11.5
        case .sm: 12.5
        case .md: 13
        case .icon: 12.5
        }
    }

    var horizontalPadding: CGFloat {
        switch self {
        case .xs: 9
        case .sm: 11
        case .md: 14
        case .icon: 0
        }
    }

    var verticalPadding: CGFloat {
        switch self {
        case .xs: 4.5
        case .sm: 6
        case .md: 7.5
        case .icon: 0
        }
    }

    var radius: CGFloat {
        switch self {
        case .xs: 7
        case .sm, .md, .icon: 8
        }
    }
}

struct CossButtonStyle: ButtonStyle {
    var variant: CossButtonVariant = .outline
    var size: CossButtonSize = .sm

    func makeBody(configuration: Configuration) -> some View {
        BodyView(label: configuration.label, variant: variant, size: size, pressed: configuration.isPressed)
    }

    private struct BodyView<Label: View>: View {
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorScheme) private var scheme
        @State private var hovered = false

        let label: Label
        let variant: CossButtonVariant
        let size: CossButtonSize
        let pressed: Bool

        private var fg: Color {
            switch variant {
            case .primary: .onInk
            case .outline, .secondary, .ghost: .ink
            case .destructive: .white
            case .destructiveOutline: .dangerFg
            }
        }

        private var bg: Color {
            switch variant {
            case .primary:
                pressed ? .ink.opacity(0.84) : (hovered ? .ink.opacity(0.92) : .ink)
            case .outline, .destructiveOutline:
                pressed ? .selected : (hovered ? .frameBg : .card)
            case .secondary:
                pressed ? .selected : (hovered ? .selected : .frameBg)
            case .ghost:
                pressed ? .selected : (hovered ? .frameBg : .clear)
            case .destructive:
                pressed ? .danger.opacity(0.82) : (hovered ? .danger.opacity(0.9) : .danger)
            }
        }

        private var borderColor: Color {
            switch variant {
            case .primary: .ink
            case .outline, .destructiveOutline: .inputLine
            case .secondary, .ghost: .clear
            case .destructive: .danger
            }
        }

        private var hasDepthShadow: Bool {
            switch variant {
            case .primary, .outline, .destructive, .destructiveOutline: true
            case .secondary, .ghost: false
            }
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
            Group {
                if size == .icon {
                    label.frame(width: 28, height: 28)
                } else {
                    label
                        .padding(.horizontal, size.horizontalPadding)
                        .padding(.vertical, size.verticalPadding)
                }
            }
            .font(.system(size: size.fontSize, weight: .medium))
            .foregroundStyle(fg)
            .background(bg, in: shape)
            .overlay {
                if borderColor != .clear {
                    shape.strokeBorder(borderColor, lineWidth: 1)
                }
            }
            .overlay(alignment: .top) {
                if hasDepthShadow {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(variant == .primary ? (scheme == .dark ? 0.0 : 0.16) : (scheme == .dark ? 0.08 : 0.7)),
                                    .clear
                                ],
                                startPoint: .top,
                                endPoint: .center
                            ),
                            lineWidth: 1
                        )
                        .padding(0.5)
                }
            }
            .shadow(
                color: hasDepthShadow ? .black.opacity(scheme == .dark ? 0.25 : 0.05) : .clear,
                radius: 1.5,
                y: 1
            )
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovered = $0 }
        }
    }
}

extension ButtonStyle where Self == CossButtonStyle {
    static func coss(_ variant: CossButtonVariant = .outline, size: CossButtonSize = .sm) -> Self {
        CossButtonStyle(variant: variant, size: size)
    }

    static var pill: Self { CossButtonStyle(variant: .outline, size: .sm) }
    static var primaryPill: Self { CossButtonStyle(variant: .primary, size: .sm) }
}

// MARK: - Frame (`coss.com/ui/docs/components/frame`)

/// Signature `coss.com/ui` double-bezel container: a quiet muted outer frame holding elevated crisp panels.
struct CossFrame<Content: View>: View {
    var spacing: CGFloat = 6
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .padding(5)
        .background(.frameBg, in: .rect(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(.line.opacity(0.65), lineWidth: 0.75))
    }
}

struct CossFrameHeader<Trailing: View>: View {
    let title: String
    var description: String? = nil
    @ViewBuilder var trailing: Trailing

    init(_ title: String, description: String? = nil, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.description = description
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.ink)
                if let description, !description.isEmpty {
                    Text(description)
                        .font(.system(size: 12))
                        .foregroundStyle(.sub)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
    }
}

struct CossFramePanel<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    var padding: EdgeInsets = EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.card, in: shape)
        .overlay(shape.strokeBorder(.line, lineWidth: 1))
        .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.04), radius: 2, y: 1)
    }
}

// MARK: - Badge (`coss.com/ui/docs/components/badge`)

enum CossBadgeVariant {
    case `default`
    case secondary
    case outline
    case success
    case warning
    case destructive
    case info
}

struct CossBadge: View {
    let text: String
    var icon: String? = nil
    var dot: Color? = nil
    var variant: CossBadgeVariant = .secondary
    var monospaced = false

    private var fg: Color {
        switch variant {
        case .default: .onInk
        case .secondary, .outline: .sub
        case .success: .okFg
        case .warning: .warningFg
        case .destructive: .dangerFg
        case .info: .info
        }
    }

    private var bg: Color {
        switch variant {
        case .default: .ink
        case .secondary: .frameBg
        case .outline: .card
        case .success: .ok.opacity(0.12)
        case .warning: .warning.opacity(0.12)
        case .destructive: .danger.opacity(0.12)
        case .info: .info.opacity(0.12)
        }
    }

    private var border: Color {
        switch variant {
        case .outline: .inputLine
        case .secondary: .line.opacity(0.6)
        default: .clear
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 4) {
            if let dot {
                Circle().fill(dot).frame(width: 6, height: 6)
            }
            if let icon {
                Image(systemName: icon).font(.system(size: 10, weight: .medium))
            }
            Text(text)
                .font(.system(size: 11, weight: .medium, design: monospaced ? .monospaced : .default))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(bg, in: shape)
        .overlay {
            if border != .clear {
                shape.strokeBorder(border, lineWidth: 0.75)
            }
        }
    }
}

// MARK: - Kbd (`coss.com/ui/docs/components/kbd`)

struct CossKbd: View {
    let keys: String

    var body: some View {
        Text(keys)
            .font(.system(size: 10.5, weight: .medium, design: .rounded))
            .foregroundStyle(.sub)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.card, in: .rect(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.inputLine, lineWidth: 0.75))
            .shadow(color: .black.opacity(0.04), radius: 0.5, y: 0.5)
    }
}

// MARK: - SearchField & Input (`coss.com/ui/docs/components/input`)

struct CossSearchField: View {
    @Environment(\.colorScheme) private var scheme
    let placeholder: String
    @Binding var text: String
    var shortcutHint: String? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.faint)
            TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(.faint))
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.faint)
                }
                .buttonStyle(.plain)
            } else if let shortcutHint {
                CossKbd(keys: shortcutHint)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(.field, in: shape)
        .overlay(shape.strokeBorder(.inputLine, lineWidth: 1))
        .shadow(color: .black.opacity(scheme == .dark ? 0.18 : 0.03), radius: 1, y: 1)
    }
}

/// Modifier applying `coss.com/ui`'s crisp `Input` surface (white/charcoal card + translucent input border + subtle bottom shadow).
struct CossInputChrome: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var radius: CGFloat = 8

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(.field, in: shape)
            .overlay(shape.strokeBorder(.inputLine, lineWidth: 1))
            .shadow(color: .black.opacity(scheme == .dark ? 0.2 : 0.03), radius: 1, y: 1)
    }
}

extension View {
    func cossInputChrome(radius: CGFloat = 8) -> some View {
        modifier(CossInputChrome(radius: radius))
    }
}

// MARK: - Segmented Control (`coss.com/ui/docs/components/tabs`)

struct CossSegmentedControl<Option: Hashable>: View {
    @Environment(\.colorScheme) private var scheme
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                Button {
                    withAnimation(.snappy(duration: 0.18)) { selection = option }
                } label: {
                    let thumb = RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    Text(label(option))
                        .font(.system(size: 12, weight: selected ? .medium : .regular))
                        .foregroundStyle(selected ? .ink : .sub)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(selected ? .card : .clear, in: thumb)
                        .overlay {
                            if selected {
                                thumb.strokeBorder(.line, lineWidth: 0.75)
                            }
                        }
                        .shadow(
                            color: selected ? .black.opacity(scheme == .dark ? 0.25 : 0.05) : .clear,
                            radius: 1.5,
                            y: 1
                        )
                        .contentShape(thumb)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(.frameBg, in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.line.opacity(0.6), lineWidth: 0.75))
    }
}

// MARK: - Empty State (`coss.com/ui/docs/components/empty`)

struct CossEmpty: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let icon: String
    var description: String? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.sub)
                .frame(width: 42, height: 42)
                .background(.card, in: .rect(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.inputLine, lineWidth: 1))
                .shadow(color: .black.opacity(scheme == .dark ? 0.25 : 0.05), radius: 2, y: 1)

            VStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.ink)
                if let description, !description.isEmpty {
                    Text(description)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.sub)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Separator (`coss.com/ui/docs/components/separator`)

struct CossSeparator: View {
    var axis: Axis = .horizontal

    var body: some View {
        switch axis {
        case .horizontal:
            Rectangle().fill(.line).frame(height: 1)
        case .vertical:
            Rectangle().fill(.line).frame(width: 1)
        }
    }
}

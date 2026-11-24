import SwiftUI

/// Restrained native SwiftUI port of `coss.com/ui`:
/// crisp tactile buttons, borderless muted search/filter inputs, clean segmented tabs,
/// minimal badges, and calm empty states — zero nested-box clutter.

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
            case .outline, .secondary: .ink
            case .ghost: hovered ? .ink : .sub
            case .destructive: .white
            case .destructiveOutline: .dangerFg
            }
        }

        private var bg: Color {
            switch variant {
            case .primary:
                pressed ? .ink.opacity(0.84) : (hovered ? .ink.opacity(0.92) : .ink)
            case .outline, .destructiveOutline:
                pressed ? .selected : (hovered ? .frameBg : .surface)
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
                    shape.strokeBorder(borderColor, lineWidth: 0.75)
                }
            }
            .shadow(
                color: hasDepthShadow ? .black.opacity(scheme == .dark ? 0.2 : 0.04) : .clear,
                radius: 1,
                y: 0.5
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

// MARK: - Badge (`coss.com/ui/docs/components/badge`)

enum CossBadgeVariant {
    case `default`
    case secondary
    case outline
    case success
    case warning
    case destructive
}

struct CossBadge: View {
    let text: String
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
        }
    }

    private var bg: Color {
        switch variant {
        case .default: .ink
        case .secondary: .frameBg
        case .outline: .clear
        case .success: .ok.opacity(0.11)
        case .warning: .warning.opacity(0.11)
        case .destructive: .danger.opacity(0.11)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 4) {
            if let dot {
                Circle().fill(dot).frame(width: 5.5, height: 5.5)
            }
            Text(text)
                .font(.system(size: 11, weight: .medium, design: monospaced ? .monospaced : .default))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(bg, in: shape)
        .overlay {
            if variant == .outline {
                shape.strokeBorder(.line, lineWidth: 0.75)
            }
        }
    }
}

// MARK: - SearchField & Input (`coss.com/ui/docs/components/input`)

/// Borderless muted search input (matching coss.com/ui's quiet sidebar & toolbar feel).
struct CossSearchField: View {
    let placeholder: String
    @Binding var text: String
    var shortcutHint: String? = nil
    var bordered = false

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
                Text(shortcutHint)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.faint)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(bordered ? .surface : .frameBg, in: shape)
        .overlay {
            if bordered {
                shape.strokeBorder(.inputLine, lineWidth: 0.75)
            }
        }
    }
}

/// Clean single-layer input border for forms in inspectors & modals.
struct CossInputChrome: ViewModifier {
    var radius: CGFloat = 8

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(.surface, in: shape)
            .overlay(shape.strokeBorder(.inputLine, lineWidth: 0.75))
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
                        .background(selected ? .surface : .clear, in: thumb)
                        .shadow(
                            color: selected ? .black.opacity(scheme == .dark ? 0.25 : 0.06) : .clear,
                            radius: 1.5,
                            y: 0.5
                        )
                        .contentShape(thumb)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(.frameBg, in: .rect(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - Empty State (`coss.com/ui/docs/components/empty`)

struct CossEmpty: View {
    let title: String
    let icon: String
    var description: String? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.faint)
                .frame(width: 40, height: 40)
                .background(.frameBg, in: .rect(cornerRadius: 10, style: .continuous))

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

// MARK: - Separator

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

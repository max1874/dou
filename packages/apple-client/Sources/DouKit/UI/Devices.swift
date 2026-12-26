import CoreImage.CIFilterBuiltins
import SwiftUI

/// Every device Dou is reached from, drawn as itself: the one in Max's hands filled, the others connected in outline and
/// joined by a line, one that is not connected grey and apart. On the Mac they stand in a row, on the iPhone they run down
/// the page with their names beside them.
public struct DevicesView: View {
    @Environment(Conversation.self) private var conversation
    private let disconnect: () -> Void
    @State private var chosen: Device?
    #if os(macOS)
    @State private var adding = false
    #endif

    /// `disconnect` lets go of Dou on this device.
    public init(disconnect: @escaping () -> Void) { self.disconnect = disconnect }

    public var body: some View {
        let devices = arranged
        Group {
            #if os(macOS)
            GeometryReader { page in
                let scale = Self.scale(devices, in: page.size.width - 56)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 0) { row(devices, scale) }
                        .padding(.horizontal, 28)
                        .frame(minWidth: page.size.width, minHeight: page.size.height)
                        // The names under them weigh less than the devices, which are what should look centred.
                        .offset(y: 20)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            .overlay(alignment: .topTrailing) {
                if !devices.isEmpty {
                    Button { adding = true } label: { Icon(.plus, size: 18).frame(width: 44, height: 44) }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("连接其他设备")
                        .padding(12)
                }
            }
            .overlayPreferenceValue(Chosen.self) { place in GeometryReader { page in card(place.map { page[$0] }, page.size) } }
            #else
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { column(devices, 6.4) }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                    .readingColumn()
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
            .sheet(item: $chosen) { device in
                details(device).padding(.horizontal, 24).padding(.top, 20).hugged()
            }
            #endif
        }
        .overlay { if devices.isEmpty, let trouble { Trouble(trouble) } }
        .motion(.presence, value: devices)
        #if os(macOS)
        .motion(.presence, value: chosen)
        .motion(.presence, value: adding)
        #endif
        // Larger, a name no longer fits beside its device.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onAppear { conversation.hold(true) }
    }

    /// Why there is no device to show.
    private var trouble: String? {
        switch conversation.connection {
        case .unpaired: "配对失效了"
        case .offline: "连不上 Dou"
        case .connecting, .online: nil
        }
    }

    /// Laptops, the Mac Dou runs on, then the rest; those not connected at either end, so the line runs unbroken between
    /// those that are. Nobody is known to be connected while Dou cannot be reached.
    private var arranged: [Device] {
        let online = conversation.connection == .online
        let devices = conversation.devices.map { device in
            var device = device
            device.connected = device.connected && online
            device.inUse = device.inUse && online
            return device
        }
        let place = { (device: Device) in
            if device.id == Device.home { return 2 }
            return device.kind == .laptop ? (device.connected ? 1 : 0) : (device.connected ? 3 : 4)
        }
        return devices.enumerated().sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }.map(\.element)
    }

    #if os(macOS)
    private static let gap: CGFloat = 7.1

    /// Points to a centimetre: as drawn for three devices, less for more, until they scroll.
    private static func scale(_ devices: [Device], in width: CGFloat) -> CGFloat {
        let across = devices.reduce(0) { $0 + $1.kind.size.width } + gap * CGFloat(max(devices.count - 1, 0))
        return max(4.6, min(7.3, width / max(across, 1)))
    }

    @ViewBuilder private func row(_ devices: [Device], _ scale: CGFloat) -> some View {
        let tall = pixel(Device.Kind.laptop.size.height * scale)
        ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
            if index > 0 {
                let before = devices[index - 1]
                Rectangle().fill(Tokens.ink)
                    .frame(width: Self.gap * scale + before.kind.inset(scale) + device.kind.inset(scale), height: DeviceDrawing.line)
                    .padding(.leading, -before.kind.inset(scale))
                    .padding(.trailing, -device.kind.inset(scale))
                    .padding(.top, tall - Device.Kind.lineHeight * scale - DeviceDrawing.line / 2)
                    .opacity(before.connected && device.connected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            Button { chosen = device } label: {
                VStack(spacing: 20) {
                    DeviceDrawing(device, scale: scale).frame(height: tall, alignment: .bottom)
                    words(device).multilineTextAlignment(.center).fixedSize().frame(width: device.kind.size.width * scale)
                }
            }
            .buttonStyle(PressStyle())
            .accessibilityValue(DeviceDrawing.state(device))
            .anchorPreference(key: Chosen.self, value: .bounds) { chosen?.id == device.id ? $0 : nil }
        }
    }

    /// What was opened, over the page: a device's details under it, or the code at the corner. A click anywhere else, or
    /// Escape, puts it away.
    @ViewBuilder private func card(_ under: CGRect?, _ page: CGSize) -> some View {
        if adding || under != nil {
            Button {
                chosen = nil
                adding = false
            } label: { (adding ? Tokens.paper.opacity(0.6) : .clear).contentShape(.rect) }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("关闭")
        }
        if adding {
            PairingCode().padding(20).modifier(Card())
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(20)
        } else if let under, let chosen {
            let width: CGFloat = 200
            details(chosen).padding(.horizontal, 16).frame(width: width).modifier(Card())
                .offset(x: min(max(under.midX - width / 2, 16), page.width - width - 16), y: under.maxY + 14)
        }
    }
    #else
    @ViewBuilder private func column(_ devices: [Device], _ scale: CGFloat) -> some View {
        let wide = Device.Kind.laptop.size.width * scale
        ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
            if index > 0 {
                Rectangle().fill(Tokens.ink)
                    .frame(width: DeviceDrawing.line, height: 102)
                    .frame(width: wide)
                    .opacity(devices[index - 1].connected && device.connected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            Button { chosen = device } label: {
                HStack(spacing: 28) {
                    DeviceDrawing(device, scale: scale).frame(width: wide)
                    words(device).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(PressStyle())
            .accessibilityValue(DeviceDrawing.state(device))
        }
    }
    #endif

    private func words(_ device: Device) -> some View {
        VStack(alignment: words, spacing: 1) {
            Text(device.name).text(.body, weight: .medium).foregroundStyle(device.connected ? Tokens.ink : Tokens.soft)
            if let state = state(device) { Text(state).text(.callout).monospacedDigit().foregroundStyle(.secondary) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    #if os(macOS)
    private let words = HorizontalAlignment.center
    #else
    private let words = HorizontalAlignment.leading
    #endif

    private func state(_ device: Device) -> String? {
        if device.id == conversation.device { return "这台" }
        if device.connected { return device.relayed ? "在外面" : nil }
        return device.id == Device.home ? nil : device.seenAt.lastSeen
    }

    private func details(_ device: Device) -> some View {
        DeviceDetails(device: device, own: device.id == conversation.device) {
            if device.id == conversation.device { disconnect() } else { try await conversation.remove(device) }
            chosen = nil
        }
    }
}

/// A device's version, and the way to let it go; the Mac Dou runs on stays.
private struct DeviceDetails: View {
    let device: Device
    let own: Bool
    let remove: () async throws -> Void
    @State private var asking = false
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Line(first: true) {
                Text("版本")
                Spacer(minLength: 12)
                Text(device.version).monospacedDigit().foregroundStyle(.secondary)
            }
            if device.id != Device.home {
                Button { asking = true } label: { Line { Text(own ? "断开连接" : "移除") } }
                    .buttonStyle(PressStyle())
                    .foregroundStyle(Tokens.danger)
                    .confirmationDialog(own ? "断开后要重新配对才能连上" : "移除后，\(device.name) 要重新配对才能连上", isPresented: $asking, titleVisibility: .visible) {
                        Button(own ? "断开" : "移除", role: .destructive) {
                            Task {
                                do { try await remove() } catch { failure = error.localizedDescription }
                            }
                        }
                    }
            }
            if let failure { Trouble(failure.trimmingCharacters(in: ["。"])).padding(.bottom, 14) }
        }
    }
}

/// The code the next device scans. It opens Dou to whoever has it, so it is fetched to be looked at and kept nowhere.
public struct PairingCode: View {
    @Environment(Conversation.self) private var conversation
    @State private var link: String?
    @State private var failure: String?
    @State private var copied = false
    #if os(macOS)
    private let side: CGFloat = 224
    #else
    private let side: CGFloat = 280
    #endif

    public init() {}

    public var body: some View {
        VStack(spacing: 14) {
            if let link, let code = Self.code(link) {
                Image(decorative: code, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .padding(14)
                    .frame(width: side, height: side)
                    .background(.white, in: .rect(cornerRadius: 16, style: .continuous))
                    .accessibilityElement()
                    .accessibilityLabel("配对码")
                Button(copied ? "已拷贝" : "拷贝链接") {
                    Pasteboard.copy(link)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                }
                .buttonStyle(PressStyle())
                .text(.body)
            } else if let failure {
                Trouble(failure).frame(maxWidth: side)
            } else {
                ProgressView().frame(width: side, height: side)
            }
        }
        // Removing a device changes the link.
        .task(id: conversation.devices.map(\.id)) {
            do {
                link = try await conversation.pairingLink()
                if link == nil { failure = "Dou 还没打开远程连接" }
            } catch {
                failure = error.localizedDescription.trimmingCharacters(in: ["。"])
            }
        }
    }

    private static func code(_ link: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}

#if os(macOS)
/// Where the chosen device stands.
private struct Chosen: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

private struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(light: 0xFFFFFF, dark: 0x1A1D24))
                    .strokeBorder(Tokens.line, lineWidth: 0.5)
                    .shadow(color: .black.opacity(0.16), radius: 20, y: 14)
            }
            .transition(.opacity)
    }
}
#else
public extension View {
    /// A sheet as tall as what it holds.
    func hugged() -> some View { modifier(Hugged()) }
}

private struct Hugged: ViewModifier {
    @State private var height: CGFloat = 200

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
            .presentationDetents([.height(height)])
            .presentationBackground(Tokens.paper)
            .inked()
    }
}
#endif

private func pixel(_ value: CGFloat) -> CGFloat { (value * 2).rounded() / 2 }

private extension Device.Kind {
    /// In centimetres, near life: the laptop a little smaller than it is, the other two a little larger.
    var size: CGSize {
        switch self {
        case .laptop: CGSize(width: 30, height: 18.25)
        case .desktop: CGSize(width: 14, height: 5.6)
        case .phone: CGSize(width: 8.4, height: 17.4)
        }
    }

    /// How high above the ground the line between them runs: through the middle of a laptop's base.
    static let lineHeight: CGFloat = 0.525

    var corner: CGFloat {
        switch self {
        case .laptop: 1.1
        case .desktop: 1.5
        case .phone: 1.6
        }
    }

    /// How far in from its side the rounded corner is where the line meets it.
    func inset(_ scale: CGFloat) -> CGFloat {
        guard self != .laptop else { return 0 }
        let radius = corner * scale + DeviceDrawing.line / 2, rise = radius - Self.lineHeight * scale
        return radius - (radius * radius - rise * rise).squareRoot() + DeviceDrawing.line / 2
    }
}

/// A device in a few plain lines, standing on the ground.
private struct DeviceDrawing: View {
    nonisolated static let line: CGFloat = 1.5
    let kind: Device.Kind
    let scale: CGFloat
    private let fill: Color, stroke: Color, mark: Color

    static func state(_ device: Device) -> String { device.inUse ? "正在用" : device.connected ? "已连接" : "没连接" }

    init(_ device: Device, scale: CGFloat) {
        (kind, self.scale) = (device.kind, scale)
        let ink = device.connected ? Tokens.ink : Tokens.ink.opacity(0.22)
        (fill, stroke, mark) = device.inUse ? (Tokens.mine, Tokens.mine, Tokens.paper) : (.clear, ink, ink)
    }

    var body: some View {
        Group {
            switch kind {
            case .laptop:
                VStack(spacing: -Self.line) {
                    box(26, 17.4, kind.corner).overlay(alignment: .top) { dash(3.2, 0.62).padding(.top, 0.99 * scale) }
                    box(30, 1.05, 0.525)
                }
            case .desktop:
                box(kind.size.width, kind.size.height, kind.corner).overlay {
                    ForEach([-4.2, -2.7], id: \.self) { dash(0.5, 1.25).offset(x: $0 * scale) }
                    dash(0.5, 0.5).offset(x: 4.4 * scale)
                }
            case .phone:
                box(kind.size.width, kind.size.height, kind.corner).overlay(alignment: .top) { dash(2.5, 0.72).padding(.top, 1.09 * scale) }
            }
        }
        .accessibilityHidden(true)
    }

    private func box(_ width: CGFloat, _ height: CGFloat, _ corner: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner * scale + Self.line / 2, style: .circular)
        return shape.fill(fill).overlay { shape.strokeBorder(stroke, lineWidth: Self.line) }
            .frame(width: pixel(width * scale), height: pixel(height * scale))
    }

    private func dash(_ width: CGFloat, _ height: CGFloat) -> some View {
        Capsule().fill(mark).frame(width: width * scale, height: height * scale)
    }
}

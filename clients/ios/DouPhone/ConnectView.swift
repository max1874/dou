import DouKit
import SwiftUI
import Vision
import VisionKit

/// How this iPhone reaches Dou: the first screen before it is paired, and afterwards the compact Dou Profile sheet
/// behind his face (`已连接` + `此设备`, matching Mac's 480pt modal language).
struct ConnectView: View {
    var current: Account?
    var forget: (() -> Void)?
    var connected: (Account) -> Void

    @Environment(Conversation.self) private var conversation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var scanning = ProcessInfo.processInfo.environment["DOU_SHOW"] == "scan"
    @State private var typing = ProcessInfo.processInfo.environment["DOU_SHOW"] == "typed"
    @State private var forgetting = false
    @State private var checking = false
    @State private var error: String?

    private let scans = DataScannerViewController.isSupported

    var body: some View {
        ScrollView {
            if current != nil {
                pairedBody
            } else {
                onboardingBody
            }
        }
        .clearOfFold()
        .background(Tokens.canvas, ignoresSafeAreaEdges: .all)
        .scrollBounceBehavior(.basedOnSize)
        .toolbar { if current != nil { CloseItem() } }
        .task {
            if current != nil { await conversation.refreshPlugins() }
        }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                Group {
                    // No camera in the simulator: black stands in for it, so the page around it can be looked at.
                    if scans {
                        Scanner { found in
                            scanning = false
                            pair(found, scanned: true)
                        }
                    } else {
                        Color.black
                    }
                }
                .ignoresSafeArea()
                .overlay(alignment: .bottom) {
                    Text("对准主 Mac 上「连接其他设备…」里的码")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.55), in: .capsule)
                        .padding(.bottom, 28)
                }
                .navigationTitle("扫配对码")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { CloseItem() }
            }
            // Over the camera the page is dark whatever the phone is set to, or its title is black on black.
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $typing) {
            Typed(current: current?.relay == nil ? current : nil) { account in
                typing = false
                Task { await check(account) }
            }
            .presentationDetents([.medium])
            .presentationBackground(.background)
        }
    }

    private var pairedBody: some View {
        VStack(alignment: .leading, spacing: 20) {
            DouHeader(place: "主 Mac")
                .padding(.top, 4)

            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("已连接")
                groupedCard {
                    NavigationLink {
                        PhoneGmailAccountsView()
                    } label: {
                        sheetRow(first: true, inset: 52) {
                            ServiceIcon(.gmail, size: 26)
                            Text("Gmail")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            Text(gmailSummary)
                                .font(.system(size: 13.5))
                                .foregroundStyle(gmailNeedsAttention ? AnyShapeStyle(Tokens.danger) : AnyShapeStyle(.secondary))
                            Icon(.forward, size: 12)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)

                    sheetRow(inset: 52) {
                        ServiceIcon(.feishu, size: 26)
                        Text("飞书")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        Text(conversation.feishu ? "在线" : "未启用")
                            .font(.system(size: 13.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("此设备")
                groupedCard {
                    if scans {
                        Button { scanning = true } label: {
                            sheetRow(first: true, inset: 14) {
                                Text("重新扫码配对")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 8)
                                Icon(.forward, size: 12)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(checking)
                    }

                    Button { pair(UIPasteboard.general.string ?? "") } label: {
                        sheetRow(first: !scans, inset: 14) {
                            Text("粘贴配对链接")
                                .font(.system(size: 15))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            Icon(.forward, size: 12)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(checking)

                    Button { typing = true } label: {
                        sheetRow(inset: 14) {
                            Text("手动输入地址")
                                .font(.system(size: 15))
                                .foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            Icon(.forward, size: 12)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(checking)
                }
            }

            if checking || error != nil {
                HStack {
                    Spacer(minLength: 0)
                    if checking {
                        ProgressView()
                    } else if let error {
                        Label(error, icon: .error, size: 15)
                            .font(.subheadline)
                            .foregroundStyle(Tokens.danger)
                    }
                    Spacer(minLength: 0)
                }
            }

            if let forget {
                Button("断开与主 Mac 的连接", role: .destructive) { forgetting = true }
                    .font(.system(size: 15))
                    .foregroundStyle(Tokens.danger)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .confirmationDialog("断开与主 Mac 的连接？", isPresented: $forgetting, titleVisibility: .visible) {
                        Button("断开", role: .destructive) {
                            forget()
                            dismiss()
                        }
                    } message: {
                        Text("之后要在主 Mac 上重新扫配对码才能再连上。")
                    }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 28)
        .motion(.presence, value: error)
    }

    private var onboardingBody: some View {
        VStack(spacing: 0) {
            Face(size: 76)
            Text("连接你的 Dou").font(.title2.weight(.semibold)).padding(.top, 14)
            Text("在主 Mac 的 Dou 菜单里选「连接其他设备…」，扫出现的码。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            VStack(spacing: 10) {
                if scans {
                    Button { scanning = true } label: { Label("扫码配对", icon: .scan, size: 17) }
                        .buttonStyle(InkButtonStyle())
                }
                Button { pair(UIPasteboard.general.string ?? "") } label: { Label("粘贴配对链接", icon: .paste, size: 17) }
                    .buttonStyle(style(primary: !scans))
            }
            .disabled(checking)
            .padding(.top, 36)
            Group {
                if checking {
                    ProgressView()
                } else if let error {
                    Label(error, icon: .error, size: 17).foregroundStyle(Tokens.danger)
                }
            }
            .font(.subheadline)
            .padding(.top, 16)
            Button("手动输入地址") { typing = true }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
                .padding(.top, 8)
        }
        .padding(.horizontal, 28)
        .padding(.top, 96)
        .padding(.bottom, 24)
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity)
        .motion(.presence, value: error)
    }

    private var gmailNeedsAttention: Bool {
        conversation.mailAccounts.contains { !$0.authorized }
    }

    private var gmailSummary: String {
        let accounts = conversation.mailAccounts
        if accounts.isEmpty { return "未连接" }
        let expired = accounts.filter { !$0.authorized }.count
        if expired > 0 { return "\(expired) 个需授权" }
        return "\(accounts.count) 个邮箱"
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }

    private func groupedCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(Color(light: 0xFFFFFF, dark: 0x202024), in: .rect(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.primary.opacity(scheme == .dark ? 0.08 : 0.065), lineWidth: 0.5)
        )
    }

    private func sheetRow<Content: View>(first: Bool = false, inset: CGFloat = 14, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            if !first {
                Rectangle()
                    .fill(.primary.opacity(0.065))
                    .frame(height: 0.5)
                    .padding(.leading, inset)
            }
            HStack(spacing: 12) {
                content()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
    }

    /// The way to pair is inked only while there is no pairing: on a paired iPhone nothing needs doing.
    private func style(primary: Bool) -> AnyButtonStyle {
        primary && current == nil ? AnyButtonStyle(InkButtonStyle()) : AnyButtonStyle(QuietCapsuleButtonStyle())
    }

    private func pair(_ text: String, scanned: Bool = false) {
        guard let account = Account(link: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            error = scanned ? "这不是 Dou 的配对码。" : "剪贴板里不是 Dou 的配对链接。"
            return
        }
        Task { await check(account) }
    }

    /// Saves the account only once the service answers with it, so a typo is caught here rather than in the conversation.
    private func check(_ account: Account) async {
        checking = true
        defer { checking = false }
        do {
            try await DouClient.verify(account)
            try account.save()
            error = nil
            connected(account)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Gmail mailbox list drilled into from the iPhone Dou sheet: same quiet dark-framed icon & split email hierarchy.
private struct PhoneGmailAccountsView: View {
    @Environment(Conversation.self) private var conversation
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                let accounts = conversation.mailAccounts
                if accounts.isEmpty {
                    HStack {
                        Text("尚未连接邮箱")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                } else {
                    ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                        VStack(spacing: 0) {
                            if index > 0 {
                                Rectangle()
                                    .fill(.primary.opacity(0.065))
                                    .frame(height: 0.5)
                                    .padding(.leading, 52)
                            }
                            HStack(spacing: 12) {
                                ServiceIcon(.gmail, size: 26)
                                SplitEmailText(account.email, size: 15)
                                Spacer(minLength: 8)
                                if !account.authorized {
                                    Text("需重新授权")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Tokens.danger)
                                }
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 48)
                        }
                    }
                }
            }
            .background(Color(light: 0xFFFFFF, dark: 0x202024), in: .rect(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.primary.opacity(scheme == .dark ? 0.08 : 0.065), lineWidth: 0.5)
            )
            .padding(.horizontal, 20)
            .padding(.top, 16)
        }
        .background(Tokens.canvas, ignoresSafeAreaEdges: .all)
        .navigationTitle("Gmail")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Type-erases the two capsule styles, which a ternary cannot mix.
private struct AnyButtonStyle: ButtonStyle {
    private let body: (Configuration) -> AnyView

    init(_ style: some ButtonStyle) { body = { AnyView(style.makeBody(configuration: $0)) } }

    func makeBody(configuration: Configuration) -> some View { body(configuration) }
}

/// An address and token typed by hand: for a Dou reached without the relay, such as a development one.
private struct Typed: View {
    let connect: (Account) -> Void
    @State private var address: String
    @State private var token: String
    @State private var error: String?

    init(current: Account?, connect: @escaping (Account) -> Void) {
        self.connect = connect
        _address = State(initialValue: current?.address?.absoluteString ?? "")
        _token = State(initialValue: current?.token ?? "")
    }

    var body: some View {
        // Scrolls where the keyboard leaves less than its height.
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("手动输入地址").font(.title3.weight(.semibold)).padding(.bottom, 4)
                Group {
                    field("地址") {
                        TextField("地址", text: $address, prompt: Text(verbatim: "http://10.0.0.2:8686"))
                            .keyboardType(.URL)
                            .textContentType(.URL)
                    }
                    field("口令") { SecureField("口令", text: $token, prompt: Text("主 Mac 上 Dou 给的口令")) }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                if let error { Text(error).font(.subheadline).foregroundStyle(Tokens.danger) }
                Button("连接", action: submit)
                    .buttonStyle(InkButtonStyle())
                    .disabled(address.isEmpty || token.isEmpty)
                    .padding(.top, 8)
            }
            .padding(24)
            .padding(.top, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Typed on the page itself, over a rule, as the Mac's first run does.
    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            content().padding(.vertical, 12)
            Divider()
        }
        .padding(.top, 6)
    }

    private func submit() {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "http://" + text }
        guard let url = URL(string: text), url.host() != nil else {
            error = "地址要像 http://10.0.0.2:8686 这样。"
            return
        }
        connect(Account(address: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
}

/// The camera, looking for a pairing link's QR code. The simulator has none, so the button is not shown there.
private struct Scanner: UIViewControllerRepresentable {
    var found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        if !scanner.isScanning, !context.coordinator.reported { try? scanner.startScanning() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        /// Seen once is enough: the sheet closes as soon as a code is reported, Dou's or not, so a wrong one is said.
        var reported = false
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in added {
                guard !reported, let payload = code.payloadStringValue else { continue }
                reported = true
                scanner.stopScanning()
                return found(payload)
            }
        }
    }
}

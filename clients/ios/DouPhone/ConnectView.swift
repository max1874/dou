import DouKit
import SwiftUI
import Vision
import VisionKit

/// How this iPhone reaches Dou: the first screen before it is paired, and afterwards the page behind his face. One thing
/// to do, scanning the code on the primary Mac; a copied link and a typed address are the quieter ways.
struct ConnectView: View {
    var current: Account?
    var forget: (() -> Void)?
    var connected: (Account) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var scanning = ProcessInfo.processInfo.environment["DOU_SHOW"] == "scan"
    @State private var typing = ProcessInfo.processInfo.environment["DOU_SHOW"] == "typed"
    @State private var forgetting = false
    @State private var checking = false
    @State private var error: String?

    private let scans = DataScannerViewController.isSupported

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if current != nil {
                    DouHeader(place: "在主 Mac 上")
                } else {
                    Face(size: 76)
                    Text("连接你的 Dou").font(.title2.weight(.semibold)).padding(.top, 14)
                    Text("在主 Mac 的 Dou 菜单里选「连接其他设备…」，扫出现的码。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 6)
                }
                VStack(spacing: 10) {
                    if scans {
                        Button(current == nil ? "扫码配对" : "重新扫码配对", systemImage: "qrcode.viewfinder") { scanning = true }
                            .buttonStyle(style(primary: true))
                    }
                    Button("粘贴配对链接", systemImage: "doc.on.clipboard") { pair(UIPasteboard.general.string ?? "") }
                        .buttonStyle(style(primary: !scans))
                }
                .disabled(checking)
                .padding(.top, 36)
                Group {
                    if checking {
                        ProgressView()
                    } else if let error {
                        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Tokens.danger)
                    }
                }
                .font(.subheadline)
                .padding(.top, 16)
                Button("手动输入地址") { typing = true }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .padding(.top, 8)
                if let forget {
                    Button("断开与主 Mac 的连接", role: .destructive) { forgetting = true }
                        .font(.subheadline)
                        .frame(minHeight: 44)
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
            .padding(.horizontal, 28)
            .padding(.top, current == nil ? 96 : 28)
            .padding(.bottom, 24)
            .motion(.presence, value: error)
        }
        .scrollBounceBehavior(.basedOnSize)
        .toolbar { if current != nil { CloseItem() } }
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
            Spacer(minLength: 0)
        }
        .padding(24)
        .padding(.top, 8)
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

import DouKit
import SwiftUI
import Vision
import VisionKit

/// Where to find Max's Dou: asked once on first run, and again from the conversation to change or forget it. The pairing
/// link from the Mac mini's 连接手机… is the usual way; an address and token typed in still work, under 手动连接.
struct ConnectView: View {
    var current: Account?
    var forget: (() -> Void)?
    var connected: (Account) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var manual: Bool
    @State private var forgetting = false
    @State private var address = ""
    @State private var token = ""
    @State private var scanning = false
    @State private var checking = false
    @State private var error: String?

    init(current: Account? = nil, forget: (() -> Void)? = nil, connected: @escaping (Account) -> Void) {
        self.current = current
        self.forget = forget
        self.connected = connected
        // Only an account typed in by hand is shown again; a paired one carries its token in the link.
        let typed = current?.relay == nil ? current : nil
        _manual = State(initialValue: typed != nil)
        _address = State(initialValue: typed?.address?.absoluteString ?? "")
        _token = State(initialValue: typed?.token ?? "")
    }

    var body: some View {
        Form {
            Section {
                if DataScannerViewController.isSupported {
                    Button("扫码", systemImage: "qrcode.viewfinder") { scanning = true }
                }
                HStack {
                    TextField("粘贴连接链接", text: $link)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { pair(link) }
                    PasteButton(payloadType: String.self) { strings in
                        if let pasted = strings.first { pair(pasted) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                }
            } header: {
                Text("主 Mac 上的 Dou")
            } footer: {
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                } else {
                    Text("在主 Mac 的 Dou 菜单里选「连接手机…」，扫出现的码，或者粘贴拷贝的链接。它只存进这台 iPhone 的钥匙串。")
                }
            }
            Section {
                DisclosureGroup("手动连接", isExpanded: $manual) {
                    TextField("地址", text: $address, prompt: Text(verbatim: "http://10.0.0.2:8686"))
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("口令", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("连接") { connectManually() }
                        .disabled(address.isEmpty || token.isEmpty || checking)
                }
            } footer: {
                if manual { Text("扫码最省事：在主 Mac 的 Dou 菜单里选「连接手机…」。") }
            }
            if let forget {
                Section {
                    Button("忘记 Dou", role: .destructive) { forgetting = true }
                        .confirmationDialog("忘记 Dou？", isPresented: $forgetting, titleVisibility: .visible) {
                            Button("忘记", role: .destructive) {
                                forget()
                                dismiss()
                            }
                        } message: {
                            Text("之后要在主 Mac 上重新扫码才能再连上。")
                        }
                }
            }
        }
        .navigationTitle("连接 Dou")
        .navigationBarTitleDisplayMode(current == nil ? .large : .inline)
        .toolbar {
            if current != nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                }
            }
            if checking {
                ToolbarItem(placement: .confirmationAction) { ProgressView() }
            }
        }
        .sheet(isPresented: $scanning) {
            NavigationStack {
                Scanner { found in
                    scanning = false
                    pair(found)
                }
                .ignoresSafeArea()
                .navigationTitle("扫连接码")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { CloseItem() }
            }
        }
    }

    private func pair(_ text: String) {
        guard let account = Account(link: text) else {
            error = "这不是 Dou 的连接链接。"
            return
        }
        link = ""
        Task { await check(account) }
    }

    private func connectManually() {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "http://" + text }
        guard let url = URL(string: text), url.host() != nil else {
            error = "地址要像 http://10.0.0.2:8686 这样。"
            return
        }
        Task { await check(Account(address: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines))) }
    }

    /// Saves the account only once the service answers with it, so a typo is caught here rather than in the conversation.
    private func check(_ account: Account) async {
        checking = true
        defer { checking = false }
        do {
            let (client, events) = try await DouClient.connect(account)
            _ = try await client.snapshot()
            // Ending the event stream ends the connection, so it lives until the snapshot is in.
            withExtendedLifetime(events) {}
            try account.save()
            error = nil
            connected(account)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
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
        /// Seen once is enough: the sheet closes as soon as the link is reported.
        var reported = false
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in added {
                guard !reported, let payload = code.payloadStringValue, payload.hasPrefix("dou://") else { continue }
                reported = true
                scanner.stopScanning()
                return found(payload)
            }
        }
    }
}

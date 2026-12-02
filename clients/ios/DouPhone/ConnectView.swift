import DouKit
import SwiftUI
import Vision
import VisionKit

/// Where to find Max's Dou: asked once on first run, and again from the conversation to pair again or disconnect. The
/// pairing link from the primary Mac's 连接其他设备… is the usual way; an address and token typed in still work, under 手动连接.
struct ConnectView: View {
    var current: Account?
    var forget: (() -> Void)?
    var connected: (Account) -> Void

    @Environment(Conversation.self) private var conversation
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
            if current != nil {
                Section { connectionState }
            }
            Section {
                if DataScannerViewController.isSupported {
                    Button("扫码", systemImage: "qrcode.viewfinder") { scanning = true }
                }
                HStack {
                    TextField("粘贴配对链接", text: $link)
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
                Text(current == nil ? "主 Mac 上的 Dou" : "重新配对")
            } footer: {
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Tokens.danger)
                } else {
                    Text("在主 Mac 的 Dou 菜单里选「连接其他设备…」，扫出现的码，或者粘贴拷贝的链接。只保存在这台 iPhone 上。")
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
                if manual { Text("扫码最省事：在主 Mac 的 Dou 菜单里选「连接其他设备…」。") }
            }
            if let forget {
                Section {
                    Button("断开与主 Mac 的连接", role: .destructive) { forgetting = true }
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
                    pair(found, scanned: true)
                }
                .ignoresSafeArea()
                .navigationTitle("扫配对码")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { CloseItem() }
            }
        }
    }

    /// Said first, so a working pairing is not mistaken for one that needs redoing.
    @ViewBuilder private var connectionState: some View {
        switch conversation.connection {
        case .online: Label("已连上主 Mac 上的 Dou", systemImage: "checkmark.circle.fill").foregroundStyle(Tokens.ok)
        case .connecting: Label("正在连接主 Mac 上的 Dou…", systemImage: "ellipsis.circle").foregroundStyle(.orange)
        case .offline(let reason): Label("连不上主 Mac 上的 Dou：\(reason)", systemImage: "exclamationmark.circle").foregroundStyle(Tokens.danger)
        case .unpaired: Label("这台设备的配对失效了，在下面重新配对。", systemImage: "exclamationmark.circle").foregroundStyle(Tokens.danger)
        }
    }

    private func pair(_ text: String, scanned: Bool = false) {
        guard let account = Account(link: text) else {
            error = scanned ? "这不是 Dou 的配对码。" : "这不是 Dou 的配对链接。"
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

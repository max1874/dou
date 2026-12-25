import DouKit
import SwiftUI
import UIKit
import Vision
import VisionKit

/// Pairing this iPhone with Dou, by a scanned code, a pasted link or an address typed by hand.
@Observable @MainActor
final class Pairing {
    var scanning = false
    private(set) var checking = false
    private var attempt: Task<Void, Never>?
    var error: String?
    let scans = DataScannerViewController.isSupported
    /// Takes the account once Dou has answered with it.
    var connected: (Account) -> Void = { _ in }

    func paste() { pair(UIPasteboard.general.string ?? "", scanned: false) }

    func pair(_ text: String, scanned: Bool) {
        guard let account = Account(link: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            error = scanned ? "这不是 Dou 的配对码" : "剪贴板里不是 Dou 的配对链接"
            return
        }
        check(account)
    }

    /// Saves the account only once the service answers with it, so a typo is caught here rather than in the conversation.
    /// The last one asked for is the one that counts, however late an earlier one answers, and a pairing link opened meanwhile
    /// counts over them all.
    func check(_ account: Account) {
        attempt?.cancel()
        checking = true
        let before = Account.saved()
        attempt = Task {
            var failure: String?
            do { try await DouClient.verify(account) } catch { failure = error.localizedDescription }
            guard !Task.isCancelled else { return }
            checking = false
            guard Account.saved() == before else { return }
            if failure == nil {
                do { try account.save() } catch { failure = error.localizedDescription }
            }
            error = failure
            if failure == nil { connected(account) }
        }
    }

    /// Whatever is still being asked no longer counts: Max disconnected.
    func cancel() {
        attempt?.cancel()
        checking = false
    }
}

/// Before this iPhone is paired: Dou, where to find the code, and the ways to take it.
struct FirstRun: View {
    let connected: (Account) -> Void
    @State private var pairing = Pairing()
    @State private var path: [Opened] = []

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Spacer(minLength: 24)
                Face(size: 168)
                Text("在 Mac 上打开 Dou，\n点「连接其他设备」")
                    .text(.body)
                    .lineSpacing(6)
                    .multilineTextAlignment(.center)
                    .padding(.top, 44)
                Spacer(minLength: 24)
                PairingTrouble(pairing: pairing).padding(.bottom, 20)
                if pairing.scans {
                    Button("扫码") { pairing.scanning = true }.buttonStyle(PillStyle())
                } else {
                    Button("粘贴链接", action: pairing.paste).buttonStyle(PillStyle())
                }
                HStack(spacing: 36) {
                    if pairing.scans { Button("粘贴链接", action: pairing.paste).frame(minHeight: 44) }
                    Button("输入地址") { path = [.address] }.frame(minHeight: 44)
                }
                .buttonStyle(PressStyle())
                .text(.body)
                .foregroundStyle(.secondary)
                .padding(.top, 14)
            }
            .disabled(pairing.checking)
            .padding(.horizontal, 28)
            .padding(.bottom, 12)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
            .page()
            .navigationDestination(for: Opened.self) { _ in AddressPage(pairing: pairing, current: nil).page().barBack() }
        }
        .modifier(Scanning(pairing: pairing))
        .onAppear { pairing.connected = connected }
        .motion(.presence, value: pairing.error)
    }
}

/// How this iPhone reaches Dou, once it does.
struct PhonePage: View {
    @Environment(\.conversationActions) private var actions
    let pairing: Pairing
    let forget: () -> Void
    @State private var forgetting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle("这台 iPhone").padding(.bottom, 18)
                if pairing.scans { row(.scan, "重新扫码", first: true) { pairing.scanning = true } }
                row(.paste, "粘贴链接", first: !pairing.scans, action: pairing.paste)
                row(.pencil, "输入地址") { actions.open(.address) }
                PairingTrouble(pairing: pairing).padding(.top, 24)
            }
            .disabled(pairing.checking)
            .pageMargins()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button("断开连接") { forgetting = true }
                .buttonStyle(FootStyle())
                .foregroundStyle(Tokens.danger)
                .confirmationDialog("断开后要重新扫码才能连上", isPresented: $forgetting, titleVisibility: .visible) {
                    Button("断开", role: .destructive) {
                        pairing.cancel()
                        forget()
                    }
                }
        }
        .motion(.presence, value: pairing.error)
        .onAppear { pairing.error = nil }
    }

    private func row(_ icon: Icon.Kind, _ title: String, first: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Line(first: first) {
                LineIcon(icon)
                Text(title)
            }
        }
        .buttonStyle(PressStyle())
    }
}

/// An address and token typed by hand: for a Dou reached without the relay, such as a development one.
struct AddressPage: View {
    let pairing: Pairing
    @State private var address: String
    @State private var token: String
    @FocusState private var focused: Bool

    init(pairing: Pairing, current: Account?) {
        self.pairing = pairing
        _address = State(initialValue: current?.address?.absoluteString ?? "")
        _token = State(initialValue: current?.token ?? "")
    }

    var body: some View {
        // Scrolls where the keyboard leaves less than its height.
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle("输入地址").padding(.bottom, 18)
                Group {
                    field("地址") {
                        TextField("地址", text: $address, prompt: Text(verbatim: "http://10.0.0.2:8686").foregroundStyle(Tokens.faint))
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .focused($focused)
                    }
                    field("口令") { SecureField("口令", text: $token, prompt: Text(verbatim: "")).onSubmit(submit) }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                PairingTrouble(pairing: pairing).padding(.top, 20)
                Button("连接", action: submit)
                    .buttonStyle(PillStyle())
                    .disabled(address.isEmpty || token.isEmpty || pairing.checking)
                    .padding(.top, 36)
            }
            .pageMargins()
        }
        .scrollBounceBehavior(.basedOnSize)
        .motion(.presence, value: pairing.error)
        .onAppear {
            pairing.error = nil
            focused = address.isEmpty
        }
    }

    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text(label).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
                content().tint(Tokens.accent)
            }
            .text(.body)
            .frame(minHeight: 56)
            Rule()
        }
    }

    private func submit() {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "http://" + text }
        guard let url = URL(string: text), url.host() != nil else {
            pairing.error = "地址要像 http://10.0.0.2:8686 这样"
            return
        }
        pairing.check(Account(address: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines)))
    }
}

/// How the last attempt is going, or why it came to nothing.
private struct PairingTrouble: View {
    let pairing: Pairing

    var body: some View {
        if pairing.checking {
            ProgressView().tint(Tokens.accent).frame(maxWidth: .infinity)
        } else if let error = pairing.error {
            Trouble(error.trimmingCharacters(in: ["。"])).frame(maxWidth: .infinity)
        }
    }
}

/// The scanner over whatever asked for it: the camera, a frame for the code, and the way out.
struct Scanning: ViewModifier {
    @Bindable var pairing: Pairing

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $pairing.scanning) {
            ZStack {
                Color.black
                // No camera in the simulator: black stands in for it, so the page around it can be looked at.
                if pairing.scans {
                    Scanner { found in
                        pairing.scanning = false
                        pairing.pair(found, scanned: true)
                    }
                }
                RoundedRectangle(cornerRadius: 34, style: .continuous).strokeBorder(.white, lineWidth: 2).frame(width: 280, height: 280)
            }
            .ignoresSafeArea()
            .overlay(alignment: .topTrailing) {
                Button { pairing.scanning = false } label: {
                    Icon(.close, size: 20).foregroundStyle(.white).frame(width: 48, height: 48).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .padding(.trailing, 10)
                .accessibilityLabel("关掉")
            }
            .environment(\.colorScheme, .dark)
            .statusBarHidden()
        }
    }
}

/// The camera, looking for a pairing link's QR code. The simulator has none, so its page is only black there.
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

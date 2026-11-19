import DouKit
import SwiftUI

/// Where to find Max's Dou: asked once on first run, and again from the conversation to change or forget it.
struct ConnectView: View {
    var current: Account?
    var forget: (() -> Void)?
    var connected: (Account) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var token = ""
    @State private var checking = false
    @State private var error: String?

    init(current: Account? = nil, forget: (() -> Void)? = nil, connected: @escaping (Account) -> Void) {
        self.current = current
        self.forget = forget
        self.connected = connected
        _address = State(initialValue: current?.address.absoluteString ?? "")
        _token = State(initialValue: current?.token ?? "")
    }

    var body: some View {
        Form {
            Section {
                TextField("地址", text: $address, prompt: Text(verbatim: "http://10.0.0.2:8686"))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                HStack {
                    SecureField("口令", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    PasteButton(payloadType: String.self) { strings in
                        if let pasted = strings.first { token = pasted.trimmingCharacters(in: .whitespacesAndNewlines) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                }
            } header: {
                Text("Mac mini 上的 Dou")
            } footer: {
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                } else {
                    Text("地址和口令在 Mac mini 上 Dou 状态目录的 app.json 里。口令只存进这台 iPhone 的钥匙串。")
                }
            }
            if let forget {
                Section {
                    Button("忘记这个 Dou", role: .destructive) {
                        forget()
                        dismiss()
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
            ToolbarItem(placement: .confirmationAction) {
                if checking {
                    ProgressView()
                } else {
                    Button("连接") { Task { await check() } }
                        .disabled(address.isEmpty || token.isEmpty)
                }
            }
        }
    }

    /// Saves the account only once the service answers with it, so a typo is caught here rather than in the conversation.
    private func check() async {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "http://" + text }
        guard let url = URL(string: text), url.host() != nil else {
            error = "地址要像 http://10.0.0.2:8686 这样。"
            return
        }
        let account = Account(address: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        checking = true
        defer { checking = false }
        do {
            _ = try await DouClient(account).snapshot()
            try account.save()
            error = nil
            connected(account)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

import DouKit
import SwiftUI

@main
struct DouApp: App {
    @State private var conversation = Conversation()
    @State private var account = Account.initial
    /// A pairing link opened from outside, once it has been tried: a working one waiting for a yes, or why it failed.
    @State private var opened: OpenedLink?

    var body: some Scene {
        WindowGroup {
            Group {
                if account != nil {
                    ConversationView(account: $account)
                } else {
                    NavigationStack {
                        ConnectView { account = $0 }
                    }
                }
            }
            .environment(conversation)
            // Mockup v2 is monochrome: the one accent is ink, black in light and white in dark.
            .tint(Color.ink)
            .onChange(of: account, initial: true) { _, account in
                if let account { conversation.connect(account) } else { conversation.disconnect() }
            }
            // A pairing link from the system camera, or any app, is the whole account.
            .onOpenURL { url in Task { await open(url) } }
            .alert(opened?.title ?? "", isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } }),
                   presenting: opened) { opened in
                if case .replace(let paired) = opened {
                    Button("换成新的") { adopt(paired) }
                    Button("取消", role: .cancel) {}
                }
            } message: { Text($0.message) }
        }
    }

    /// Tries the link as manual pairing does, and asks once before it replaces a pairing that is already there.
    private func open(_ url: URL) async {
        guard let paired = Account(link: url.absoluteString) else {
            opened = .failed("这不是 Dou 的配对链接。")
            return
        }
        guard paired != account else { return }
        do {
            try await DouClient.verify(paired)
            if account == nil { adopt(paired) } else { opened = .replace(paired) }
        } catch {
            opened = .failed(error.localizedDescription)
        }
    }

    private func adopt(_ paired: Account) {
        do {
            try paired.save()
            account = paired
        } catch {
            opened = .failed(error.localizedDescription)
        }
    }
}

private enum OpenedLink {
    case replace(Account)
    case failed(String)

    var title: String {
        switch self {
        case .replace: "换成这个新的配对？"
        case .failed: "没能配对"
        }
    }

    var message: String {
        switch self {
        case .replace: "这台 iPhone 之后用这个链接连主 Mac 上的 Dou，原来的配对不再用。"
        case .failed(let reason): reason
        }
    }
}

extension Account {
    /// The account kept in the keychain. In Debug, `DOU_ADDRESS` and `DOU_TOKEN` stand in for it, so a simulator can be
    /// pointed at a development service without going through the connect screen.
    static var initial: Account? {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if let address = environment["DOU_ADDRESS"].flatMap(URL.init(string:)), let token = environment["DOU_TOKEN"] {
            return Account(address: address, token: token)
        }
        #endif
        return saved()
    }
}

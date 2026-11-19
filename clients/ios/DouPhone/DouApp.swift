import DouKit
import SwiftUI

@main
struct DouApp: App {
    @State private var conversation = Conversation()
    @State private var account = Account.initial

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
            .onOpenURL { url in
                guard let paired = Account(link: url.absoluteString) else { return }
                try? paired.save()
                account = paired
            }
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

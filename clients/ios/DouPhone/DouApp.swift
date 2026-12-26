import DouKit
import SwiftUI
import UIKit
import UserNotifications

@main
struct DouApp: App {
    @UIApplicationDelegateAdaptor(PushDelegate.self) private var pushDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var conversation = Conversation()
    @State private var account = Account.initial
    /// A pairing link opened from outside, once it has been tried: a working one waiting for a yes, or why it failed.
    @State private var opened: OpenedLink?
    /// The moment asked of iOS on leaving the screen.
    @State private var leaving = UIBackgroundTaskIdentifier.invalid

    var body: some Scene {
        WindowGroup {
            ZStack {
                Tokens.paper.ignoresSafeArea(.all)
                if account != nil {
                    MainView(account: $account)
                } else {
                    FirstRun { account = $0 }
                }
            }
            .environment(conversation)
            .inked()
            .onChange(of: account, initial: true) { _, account in
                conversation.enrolled = {
                    try $0.save()
                    self.account = $0
                }
                if let account {
                    conversation.connect(account)
                    PushDelegate.register(onToken: { token, env in conversation.registerPush(token: token, env: env) })
                } else {
                    conversation.disconnect()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    UNUserNotificationCenter.current().removeAllDeliveredNotifications()
                    conversation.hold(true)
                } else if phase == .background {
                    putAway()
                }
            }
            .onChange(of: conversation.unread?.count) { showUnread() }
            // A push may have set the icon while the app slept, and what is seen at once on opening never changes the count here.
            .onChange(of: conversation.connection) {
                guard conversation.connection == .online else { return }
                showUnread()
                conversation.hold(scenePhase == .active)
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

    private func showUnread() {
        UNUserNotificationCenter.current().setBadgeCount(conversation.unread?.count ?? 0) { _ in }
    }

    /// iOS stops the app soon after it leaves the screen, so it asks for the moment it takes to say so.
    private func putAway() {
        left()
        leaving = UIApplication.shared.beginBackgroundTask { left() }
        let (telling, asked) = (conversation.hold(false), leaving)
        Task {
            await telling.value
            if leaving == asked { left() }
        }
    }

    private func left() {
        UIApplication.shared.endBackgroundTask(leaving)
        leaving = .invalid
    }

    /// Tries the link as manual pairing does, and asks once before it replaces a pairing that is already there.
    private func open(_ url: URL) async {
        guard let paired = Account(link: url.absoluteString) else {
            opened = .failed("这不是 Dou 的配对链接。")
            return
        }
        // Dou's own link again, on a device that reaches him.
        if let account, account.relay?.id == paired.relay?.id, [.online, .connecting].contains(conversation.connection) { return }
        let before = account
        do {
            try await DouClient.verify(paired)
            // Paired or disconnected by hand meanwhile: that was the later word.
            guard account == before else { return }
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

private final class PushDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    nonisolated(unsafe) private static var handler: (@MainActor (String, String) -> Void)?
    nonisolated(unsafe) private static var lastToken: String?

    static func register(onToken: @escaping @MainActor (String, String) -> Void) {
        handler = onToken
        #if DEBUG
        let env = "sandbox"
        #else
        let env = "production"
        #endif
        if let token = lastToken { onToken(token, env) }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        Self.lastToken = token
        #if DEBUG
        let env = "sandbox"
        #else
        let env = "production"
        #endif
        let callback = Self.handler
        Task { @MainActor in callback?(token, env) }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Never pop a banner while Max is already looking at Dou.
        completionHandler([])
    }
}

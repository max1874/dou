import DouKit
import SwiftUI

/// 设置 (⌘,): how large the words are, and how this Mac reaches Dou. The primary Mac pairs the others; another Mac can let
/// go of it.
struct SettingsView: View {
    private enum KeyChange: Equatable { case idle, saved, failed(String) }

    @Environment(Model.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var newKey = ""
    @State private var keyChange = KeyChange.idle

    var body: some View {
        Form {
            SwiftUI.Section {
                LabeledContent("字号") {
                    HStack(spacing: 8) {
                        Button("缩小", systemImage: "minus", action: model.zoomOut)
                            .disabled(model.textScale <= 0.85)
                        Text("\(Int((model.textScale * 100).rounded()))%").monospacedDigit().frame(width: 44)
                        Button("放大", systemImage: "plus", action: model.zoomIn)
                            .disabled(model.textScale >= 1.35)
                        Button("默认", action: model.resetZoom).disabled(model.textScale == 1)
                    }
                    .labelStyle(.iconOnly)
                }
            }
            SwiftUI.Section {
                if model.isLocalAccount {
                    LabeledContent("Dou 在这台 Mac 上") {
                        Button("连接其他设备…") { openWindow(id: "pair") }
                    }
                    if let notice = model.loginNotice {
                        Text(notice).foregroundStyle(.secondary)
                    }
                } else if model.account != nil {
                    LabeledContent("这台 Mac 连着主 Mac 上的 Dou") {
                        DisconnectButton(disconnect: model.disconnectRemote)
                    }
                } else {
                    Text("这台 Mac 还没连上 Dou").foregroundStyle(.sub)
                }
            }
            if model.canReplaceModelKey {
                SwiftUI.Section {
                    LabeledContent("模型 API 密钥") {
                        HStack {
                            SecureField("新的模型 API 密钥", text: Binding(
                                get: { newKey },
                                set: { newKey = $0; keyChange = .idle }
                            ), prompt: Text("输入新密钥"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 170)
                                .onSubmit(replaceKey)
                            Button("更换", action: replaceKey)
                                .disabled(newKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                    switch keyChange {
                    case .saved: Text("新密钥已保存，Dou 重新启动后就用它。").foregroundStyle(.secondary)
                    case .failed(let message): Text(message).foregroundStyle(.dangerFg)
                    case .idle: EmptyView()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onDisappear {
            newKey = ""
            keyChange = .idle
        }
        .capture(.settings)
    }

    private func replaceKey() {
        do {
            try model.replaceModelKey(newKey)
            newKey = ""
            keyChange = .saved
        } catch {
            keyChange = .failed(error.localizedDescription)
        }
    }
}

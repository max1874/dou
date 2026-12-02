import CoreImage.CIFilterBuiltins
import DouKit
import SwiftUI

/// 连接其他设备…: the code a phone or another Mac pairs with, so the link never passes through a chat.
struct PairView: View {
    @Environment(Model.self) private var model
    @State private var link: String?
    @State private var copied = false

    var body: some View {
        Group {
            if let link, let code = Self.code(link) {
                VStack(spacing: 16) {
                    Image(decorative: code, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 224, height: 224)
                        .padding(14)
                        .background(.white, in: .rect(cornerRadius: 12))
                    VStack(spacing: 4) {
                        Text("用手机或另一台 Mac 扫码配对").font(.headline)
                        Text("这个码等于口令，只给自己的设备使用。").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Button(copied ? "已拷贝配对链接" : "拷贝配对链接", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        Pasteboard.copy(link)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    }
                    .contentTransition(.symbolEffect(.replace))
                    .buttonStyle(QuietCapsuleButtonStyle())
                    .frame(width: 252)
                    .padding(.top, 6)
                }
                .padding(28)
            } else {
                VStack(spacing: 4) {
                    Image(systemName: "qrcode").font(.system(size: 34, weight: .light)).foregroundStyle(.tertiary).padding(.bottom, 14)
                    Text("还不能连接其他设备").font(.headline)
                    Text("这台 Mac 上的 Dou 还没打开远程连接。\n打开后这里会自动出现二维码。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(width: 308, height: 300)
            }
        }
        .task(id: model.account) {
            repeat {
                link = model.pairingLink
                #if DEBUG
                link = link ?? Capture.environment["DOU_CAPTURE_PAIR_LINK"]
                #endif
                if link != nil { break }
                try? await Task.sleep(for: .seconds(3))
            } while !Task.isCancelled
        }
    }

    private static func code(_ link: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}

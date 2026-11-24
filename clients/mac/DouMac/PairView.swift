import AppKit
import CoreImage.CIFilterBuiltins
import DouKit
import SwiftUI

/// 连接手机…: pairing link from `app.json` (or saved remote account) as a QR code, styled with `coss.com/ui`.
struct PairView: View {
    @State private var link = Account.localPairing() ?? Account.savedRemote()?.pairingLink
    @State private var copied = false

    var body: some View {
        Group {
            if let link, let code = Self.code(link) {
                VStack(spacing: 16) {
                    CossFrame {
                        CossFramePanel(padding: EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)) {
                            Image(decorative: code, scale: 1)
                                .interpolation(.none)
                                .resizable()
                                .frame(width: 224, height: 224)
                                .padding(10)
                                .background(.white, in: .rect(cornerRadius: 8, style: .continuous))
                        }
                    }
                    VStack(spacing: 4) {
                        Text("用手机或另一台 Mac 扫码配对")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.ink)
                        Text("这个码等于口令，只给自己的设备使用。")
                            .font(.system(size: 12))
                            .foregroundStyle(.sub)
                    }
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link, forType: .string)
                        copied = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            copied = false
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11))
                            Text(copied ? "已拷贝配对链接" : "拷贝配对链接")
                        }
                    }
                    .buttonStyle(.coss(.outline, size: .sm))
                }
                .padding(24)
            } else {
                VStack(spacing: 12) {
                    CossEmpty(
                        title: "还不能连接其他设备",
                        icon: "qrcode",
                        description: "Dou 的 app.json 里没有配对链接：服务未配置中转（DOU_RELAY）。"
                    )
                    Button("再找一次") { link = Account.localPairing() ?? Account.savedRemote()?.pairingLink }
                        .buttonStyle(.coss(.outline, size: .sm))
                }
                .padding(.bottom, 20)
                .frame(width: 360, height: 300)
            }
        }
        .background(.surface)
    }

    private static func code(_ link: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

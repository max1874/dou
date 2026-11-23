import AppKit
import CoreImage.CIFilterBuiltins
import DouKit
import SwiftUI

/// 连接手机…: the pairing link from `app.json` as a QR code for the phone to scan (docs/relay.md). It is read when the window
/// opens, so a relay set after the app started shows.
struct PairView: View {
    @State private var link = Account.localPairing() ?? Account.savedRemote()?.pairingLink

    var body: some View {
        Group {
            if let link, let code = Self.code(link) {
                VStack(spacing: 16) {
                    Image(decorative: code, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 240, height: 240)
                        .padding(12)
                        .background(.white, in: .rect(cornerRadius: 12))
                    Text("用手机的相机或 Dou 里的扫码扫一下。")
                        .font(.system(size: 13))
                        .foregroundStyle(.ink)
                    Text("这个码等于口令，只给自己的手机扫。")
                        .font(.system(size: 12))
                        .foregroundStyle(.sub)
                    Button("拷贝链接") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link, forType: .string)
                    }
                }
                .padding(28)
            } else {
                ContentUnavailableView {
                    Label("还不能连接手机", systemImage: "qrcode")
                } description: {
                    Text("Dou 的 app.json 里没有连接链接：服务没有设中转（DOU_RELAY）。")
                } actions: {
                    Button("再找一次") { link = Account.localPairing() }
                }
                .frame(width: 360, height: 300)
            }
        }
        .background(.surface)
    }

    /// A QR code with one point per module; the view scales it up without smoothing.
    private static func code(_ link: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

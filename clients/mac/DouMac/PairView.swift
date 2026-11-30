import AppKit
import CoreImage.CIFilterBuiltins
import DouKit
import SwiftUI

/// 连接其他设备…: the QR code a phone or another Mac pairs with.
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
                        .background(.white, in: .rect(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.line, lineWidth: 0.75))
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
                                .contentTransition(.symbolEffect(.replace))
                            Text(copied ? "已拷贝配对链接" : "拷贝配对链接").contentTransition(.opacity)
                        }
                        .motion(.swap, value: copied)
                    }
                    .buttonStyle(.coss(.outline, size: .sm))
                }
                .padding(28)
            } else {
                VStack(spacing: 12) {
                    CossEmpty(
                        title: "还不能连接其他设备",
                        icon: "qrcode",
                        description: "这台 Mac 上的 Dou 还没打开远程连接，暂时配不了别的设备。打开后这里会自动出现二维码。"
                    )
                }
                .padding(.bottom, 20)
                .frame(width: 360, height: 300)
            }
        }
        .background(.surface)
        .task(id: model.account) {
            repeat {
                link = model.pairingLink
                if link != nil { break }
                try? await Task.sleep(for: .seconds(3))
            } while !Task.isCancelled
        }
    }

    private static func code(_ link: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: output.extent)
    }
}

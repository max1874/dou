import CoreImage.CIFilterBuiltins
import DouKit
import SwiftUI

/// The code a phone or another Mac pairs with, here in the settings so the link never passes through a chat.
struct PairingPage: View {
    @Environment(Model.self) private var model
    @State private var link: String?
    @State private var copied = false

    var body: some View {
        Group {
            VStack(alignment: .leading, spacing: 0) {
                Text("连接其他设备").text(.headline).accessibilityAddTraits(.isHeader).padding(.bottom, 20)
                if let link, let code = Self.code(link) {
                    Image(decorative: code, scale: 1)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(1, contentMode: .fit)
                        .padding(20)
                        .background(.white, in: .rect(cornerRadius: 22, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Tokens.line))
                        .frame(width: 304)
                    HStack(spacing: 12) {
                        Text("这个码等于口令，别给别人").text(.body)
                        Spacer(minLength: 0)
                        Button(copied ? "已拷贝" : "拷贝链接") {
                            Pasteboard.copy(link)
                            copied = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copied = false
                            }
                        }
                        .buttonStyle(OutlineStyle())
                    }
                    .frame(maxWidth: 304)
                    .padding(.top, 24)
                } else {
                    Trouble("Dou 还没打开远程连接，打开后码会出现在这里")
                }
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

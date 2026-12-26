import DouKit
import SwiftUI
import UniformTypeIdentifiers

/// The first window on a Mac without a Dou: it either runs the one Dou that keeps the notes, or connects to it. On the
/// primary Mac it is also where Dou says he is starting, why he did not, and asks where the notes went.
struct SetupView: View {
    private enum Step { case choose, primary, secondary }
    @Environment(Model.self) private var model
    @State private var step: Step = {
        #if DEBUG
        switch Capture.environment["DOU_CAPTURE_SETUP"] {
        case "primary": return .primary
        case "secondary": return .secondary
        default: break
        }
        #endif
        return .choose
    }()
    @State private var folder = ""
    @State private var apiKey = ""
    @State private var authorName = ""
    @State private var authorEmail = ""
    @State private var link = ""
    @State private var choosingFolder = false
    @State private var choice: URL?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            Group {
                if model.requiresPairing {
                    secondary
                } else if model.isPrimary {
                    recovery
                } else {
                    switch step {
                    case .choose: roles
                    case .primary: primary
                    case .secondary: secondary
                    }
                }
            }
            .padding(40)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical, alignment: .center)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 620, minHeight: 460)
        // The same bar as the conversation's, so the traffic lights stay where they are when it comes.
        .toolbar(removing: .title)
        .toolbar { ToolbarItem(placement: .primaryAction) { Color.clear.frame(width: 1, height: 1) }.sharedBackgroundVisibility(.hidden) }
        .background(Tokens.paper, ignoresSafeAreaEdges: .all)
        .inked()
        .textFieldStyle(.plain)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): selectedFolder(url)
            case .failure(let cause):
                if (cause as NSError).code != NSUserCancelledError { error = cause.localizedDescription }
            }
        }
    }

    /// The first thing a Mac without a Dou shows: him, and the two things this Mac can be.
    private var roles: some View {
        VStack(spacing: 0) {
            Face(size: 170)
            Button("让 Dou 住在这台 Mac") { step = .primary }.buttonStyle(PillStyle()).padding(.top, 60)
            Button { step = .secondary } label: { Text("连接已有的 Dou").text(.body).frame(minHeight: 44) }
                .buttonStyle(PressStyle()).padding(.top, 10)
        }
        .frame(width: 300)
    }

    private var primary: some View {
        form("让 Dou 住在这台 Mac") {
            field("笔记文件夹") {
                TextField("笔记文件夹", text: $folder, prompt: Text(verbatim: ""))
                Button("选择") { choosingFolder = true }.buttonStyle(OutlineStyle())
            }
            field("DeepSeek 密钥") {
                SecureField("DeepSeek 密钥", text: $apiKey, prompt: Text(verbatim: "")).onSubmit(startPrimary)
                Link("获取", destination: URL(string: "https://platform.deepseek.com/api_keys")!).buttonStyle(OutlineStyle())
            }
            if model.needsNoteAuthor { authorFields(submit: startPrimary) }
            Text("对话和用到的笔记会发给 DeepSeek，费用记在你的账号上。").text(.body).fixedSize(horizontal: false, vertical: true).padding(.top, 22)
            actions("开始", enabled: !folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: startPrimary)
        }
    }

    private var secondary: some View {
        form("连接已有的 Dou") {
            Text("在那台 Mac 上打开 Dou，点「设置 › 设备」右上角的 ＋，拷贝链接。").text(.body).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
            field("链接") { SecureField("链接", text: $link, prompt: Text(verbatim: "")).onSubmit(connect) }
            actions("连接", enabled: !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: connect)
        }
    }

    private func form(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title, large: true).padding(.bottom, 20)
            content()
        }
        .frame(maxWidth: 460)
    }

    /// A thing to fill in: its name, the words typed on the page itself, a hairline under them.
    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text(label).foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
                content().tint(Tokens.accent)
            }
            .text(.body)
            .frame(minHeight: 62)
            Rule()
        }
        .disabled(busy)
    }

    /// Who the note folder's versions are signed by, asked only when git has no one to name.
    @ViewBuilder private func authorFields(submit: @escaping () -> Void) -> some View {
        field("版本署名") {
            TextField("姓名", text: $authorName, prompt: Text("姓名").foregroundStyle(Tokens.faint))
            TextField("邮箱", text: $authorEmail, prompt: Text("邮箱").foregroundStyle(Tokens.faint)).onSubmit(submit)
        }
    }

    private func actions(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if let error { Trouble(error.trimmingCharacters(in: ["。"])) }
            HStack(spacing: 28) {
                Button(action: action) {
                    if busy { ProgressView().controlSize(.small).tint(Tokens.onMine).accessibilityLabel("请稍等") } else { Text(title) }
                }
                .buttonStyle(PillStyle())
                .frame(width: 150)
                .keyboardShortcut(.defaultAction)
                .disabled(busy || !enabled)
                if !model.requiresPairing {
                    Button("返回") { (apiKey, link, error, step) = ("", "", nil, .choose) }
                        .buttonStyle(PressStyle())
                        .text(.body)
                        .foregroundStyle(.secondary)
                        .disabled(busy)
                }
            }
        }
        .padding(.top, 28)
    }

    /// Dou on the primary Mac when he is not up: starting, why he did not, or asking where the notes went.
    private var recovery: some View {
        VStack(spacing: 0) {
            Face(size: 170).padding(.bottom, 44)
            if let missing = model.notesMissing {
                head("笔记文件夹不在原来的位置了")
                path(missing.path)
                if let choice {
                    Icon(.down, size: 17).foregroundStyle(.tertiary).padding(.top, 14).accessibilityLabel("换成")
                    path(choice.path)
                    if model.needsNoteAuthor { authorFields(submit: confirmFolder).padding(.top, 14) }
                }
                if let error { Trouble(error.trimmingCharacters(in: ["。"])).padding(.top, 20) }
                VStack(spacing: 0) {
                    if choice == nil {
                        Button("选择它现在的位置", action: chooseRecoveryFolder).buttonStyle(PillStyle())
                    } else {
                        Button(busy ? "正在接回…" : "用这个文件夹", action: confirmFolder).buttonStyle(PillStyle())
                        Button { chooseRecoveryFolder() } label: { Text("重新选").text(.body).frame(minHeight: 44) }
                            .buttonStyle(PressStyle()).padding(.top, 8)
                    }
                }
                .frame(width: 300)
                .disabled(busy)
                .padding(.top, 34)
            } else if let reason = model.primaryError {
                head(reason.trimmingCharacters(in: ["。"]))
                Button("再试一次") { model.retryPrimary() }.buttonStyle(PillStyle()).keyboardShortcut(.defaultAction).frame(width: 300).padding(.top, 34)
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("正在启动 Dou")
            }
        }
        .frame(maxWidth: 460)
    }

    private func head(_ title: String) -> some View {
        Text(title).text(.title, weight: .medium).multilineTextAlignment(.center).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private func path(_ path: String) -> some View {
        Text(verbatim: (path as NSString).abbreviatingWithTildeInPath).text(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.top, 14)
    }

    private func chooseRecoveryFolder() {
        #if DEBUG
        if Capture.mode != nil, Capture.environment["DOU_CONFIG_DIR"] != nil, Capture.environment["DOU_STATE_DIR"] != nil,
           let path = Capture.environment["DOU_CAPTURE_NOTEBOOK"] {
            selectedFolder(URL(filePath: path))
            return
        }
        #endif
        choosingFolder = true
    }

    private func selectedFolder(_ url: URL) {
        error = nil
        do {
            let picked = try PrimaryMac.selectFolder(url)
            if model.isPrimary { choice = picked } else { folder = picked.path }
        } catch {
            if model.isPrimary { choice = nil } else { folder = "" }
            self.error = error.localizedDescription
        }
    }

    private func confirmFolder() {
        guard let choice, !busy else { return }
        busy = true
        error = nil
        Task {
            error = await model.recoverNotes(choice, authorName: authorName, authorEmail: authorEmail)
            busy = false
        }
    }

    private func startPrimary() {
        let path = (folder.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        guard !busy, !path.isEmpty else { return }
        guard path.hasPrefix("/") else { error = "请选择笔记文件夹，或输入完整路径。"; return }
        busy = true
        error = nil
        Task {
            error = await model.startPrimary(workspace: URL(fileURLWithPath: path, isDirectory: true),
                                            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                                            authorName: model.needsNoteAuthor ? authorName : "",
                                            authorEmail: model.needsNoteAuthor ? authorEmail : "")
            busy = false
        }
    }

    private func connect() {
        let pairing = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !pairing.isEmpty else { return }
        busy = true
        error = nil
        Task {
            error = await model.pair(with: pairing)
            busy = false
        }
    }
}

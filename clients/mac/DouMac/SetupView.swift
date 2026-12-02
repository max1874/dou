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
            VStack(alignment: .leading, spacing: 22) {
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
            .frame(maxWidth: 360)
            .padding(32)
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical, alignment: .center)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 480, minHeight: 420)
        .textFieldStyle(.plain)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): selectedFolder(url)
            case .failure(let cause):
                if (cause as NSError).code != NSUserCancelledError { error = cause.localizedDescription }
            }
        }
    }

    private func header(_ title: String, _ detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    /// A thing to fill in: its name, the words typed on the page itself, a rule under them.
    private func field(_ label: String, @ViewBuilder content: () -> some View, @ViewBuilder note: () -> some View = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            content().font(.body).padding(.vertical, 10)
            Divider()
            note().font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
        .disabled(busy)
    }

    /// The first thing a Mac without a Dou shows: who he is, and the two things this Mac can be.
    private var roles: some View {
        VStack(spacing: 0) {
            Face(size: 76)
            Text("设置你的 Dou").font(.title2.weight(.semibold)).padding(.top, 14).accessibilityAddTraits(.isHeader)
            Text("Dou 在一台 Mac 上运行，用那里的笔记；\n你的其他设备都连到它。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            Button("在这台 Mac 上运行 Dou") { step = .primary }.buttonStyle(InkButtonStyle()).padding(.top, 30)
            Button("连接另一台 Mac 上的 Dou") { step = .secondary }.buttonStyle(QuietCapsuleButtonStyle()).padding(.top, 10)
        }
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var primary: some View {
        header("在这台 Mac 上运行 Dou", "选择一个笔记文件夹，Dou 会在里面查找和保存笔记。")
        field("笔记文件夹") {
            HStack {
                TextField("笔记文件夹路径", text: $folder, prompt: Text("选择或输入文件夹路径")).labelsHidden()
                Button("选择…") { choosingFolder = true }.buttonStyle(.plain).fontWeight(.medium)
            }
        }
        field("DeepSeek API 密钥") {
            SecureField("DeepSeek API 密钥", text: $apiKey, prompt: Text("输入 API 密钥")).labelsHidden().onSubmit(startPrimary)
        } note: {
            Text("对话和用到的笔记内容会发给 DeepSeek，费用由你的 API 账号承担。[获取密钥](https://platform.deepseek.com/api_keys)").tint(.primary)
        }
        if model.needsNoteAuthor { authorFields(submit: startPrimary) }
        actions("启动 Dou", waiting: "正在启动…", enabled: !folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: startPrimary)
    }

    private func authorFields(submit: @escaping () -> Void) -> some View {
        field("笔记版本署名") {
            HStack {
                TextField("署名姓名", text: $authorName, prompt: Text("姓名")).labelsHidden()
                TextField("署名邮箱", text: $authorEmail, prompt: Text("邮箱")).labelsHidden().onSubmit(submit)
            }
        } note: {
            Text("仅用于这个文件夹的笔记版本记录。")
        }
    }

    @ViewBuilder private var secondary: some View {
        header("连接已有的 Dou", "在主 Mac 的 Dou 菜单里选「连接其他设备…」，拷贝配对链接。")
        field("配对链接") {
            SecureField("配对链接", text: $link, prompt: Text("粘贴配对链接")).labelsHidden().onSubmit(connect)
        }
        actions("连接", waiting: "正在连接…", enabled: !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: connect)
    }

    private func actions(_ title: String, waiting: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error { Text(error).foregroundStyle(Tokens.danger).fixedSize(horizontal: false, vertical: true) }
            Button(busy ? waiting : title, action: action)
                .buttonStyle(InkButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(busy || !enabled)
            if !model.requiresPairing {
                Button("返回") {
                    (apiKey, link, error, step) = ("", "", nil, .choose)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .disabled(busy)
            }
        }
        .padding(.top, 6)
    }

    /// Dou on the primary Mac when he is not up: starting, why he did not, or asking where the notes went. Set as first
    /// run is: his face, what is the matter, the one thing to do.
    private var recovery: some View {
        VStack(spacing: 0) {
            Face(size: 76)
            if let missing = model.notesMissing {
                head("接回你的笔记", "笔记文件夹不在原来的位置了。\n请选择它现在的位置。")
                folderPath("原来的位置", missing.path)
                if let choice {
                    folderPath("即将使用的位置", choice.path)
                    Text("确认后，Dou 会在这里读写笔记，沿用已有的对话、任务和设备配对。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 18)
                    if model.needsNoteAuthor { authorFields(submit: confirmFolder).padding(.top, 22) }
                }
                if let error { Text(error).font(.subheadline).foregroundStyle(Tokens.danger).multilineTextAlignment(.center).padding(.top, 14) }
                VStack(spacing: 10) {
                    if choice == nil {
                        Button("选择笔记文件夹…", action: chooseRecoveryFolder).buttonStyle(InkButtonStyle())
                    } else {
                        Button(busy ? "正在接回…" : "使用这份笔记", action: confirmFolder).buttonStyle(InkButtonStyle())
                        Button("重新选择…", action: chooseRecoveryFolder).buttonStyle(QuietCapsuleButtonStyle())
                    }
                }
                .disabled(busy)
                .padding(.top, choice == nil ? 30 : 26)
            } else if let reason = model.primaryError {
                head("Dou 没有启动", reason)
                if let path = model.primaryWorkspace?.path { folderPath("笔记文件夹", path) }
                Button("重新启动") { model.retryPrimary() }.buttonStyle(InkButtonStyle()).keyboardShortcut(.defaultAction).padding(.top, 30)
            } else {
                head("正在启动 Dou…", nil)
                ProgressView().controlSize(.small).padding(.top, 18).accessibilityLabel("正在启动 Dou")
            }
        }
        .frame(maxWidth: 300)
        .frame(maxWidth: .infinity)
    }

    private func head(_ title: String, _ detail: String?) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 14)
    }

    private func folderPath(_ label: String, _ path: String) -> some View {
        VStack(spacing: 3) {
            Text(label).font(.footnote).foregroundStyle(.secondary)
            Text(verbatim: path).font(.subheadline).multilineTextAlignment(.center).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 20)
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

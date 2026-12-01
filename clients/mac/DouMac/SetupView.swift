import DouKit
import SwiftUI
import UniformTypeIdentifiers

/// A Mac can run the one Dou that keeps the notes, or connect to it.
struct SetupView: View {
    private enum Step { case choose, primary, secondary }

    @Environment(Model.self) private var model
    @State private var step = Step.choose
    @State private var folder = ""
    @State private var selected: PrimaryMac.SelectedFolder?
    @State private var apiKey = ""
    @State private var authorName = ""
    @State private var authorEmail = ""
    @State private var link = ""
    @State private var choosingFolder = false
    @State private var choice: PrimaryMac.FolderChoice?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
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
                .frame(maxWidth: 416)
                .padding(32)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .frame(minWidth: 480, minHeight: 360)
        .background(.surface)
        .foregroundStyle(.ink)
        .environment(\.douScale, model.textScale)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): selectedFolder(url)
            case .failure(let cause):
                if (cause as NSError).code != NSUserCancelledError { error = cause.localizedDescription }
            }
        }
    }

    private func header(_ title: String, _ detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).douFont(24, weight: .semibold).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).douFont(14).foregroundStyle(.sub).fixedSize(horizontal: false, vertical: true) }
        }
    }

    @ViewBuilder private var roles: some View {
        Logo(size: 64).accessibilityHidden(true)
        header("设置你的 Dou")
        VStack(spacing: 0) {
            role(.primary, "desktopcomputer", "在这台 Mac 上运行 Dou", "用这里的笔记，供你的其他设备连接。")
            Divider().padding(.leading, 58)
            role(.secondary, "link", "连接已有的 Dou", "使用另一台 Mac 上的 Dou 和笔记。")
        }
        .cossInputChrome(radius: 12)
    }

    private func role(_ next: Step, _ icon: String, _ title: String, _ detail: String) -> some View {
        Button { step = next } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 20)).foregroundStyle(.ink)
                    .frame(width: 30).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).douFont(15, weight: .medium).foregroundStyle(.ink)
                    Text(detail).douFont(13).foregroundStyle(.sub)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.sub).accessibilityHidden(true)
            }
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.coss(.ghost, size: .md))
    }

    @ViewBuilder private var primary: some View {
        header("在这台 Mac 上运行 Dou", "选择一个笔记文件夹，Dou 会在里面查找和保存笔记。")
        VStack(alignment: .leading, spacing: 8) {
            Text("笔记文件夹").douFont(13, weight: .medium)
            HStack(spacing: 8) {
                TextField("选择或输入文件夹路径", text: $folder)
                    .accessibilityLabel("笔记文件夹路径")
                    .textFieldStyle(.roundedBorder)
                Button("选择…") { choosingFolder = true }
            }
            .controlSize(.large)
            .disabled(busy)
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("DeepSeek API 密钥").douFont(13, weight: .medium)
                Spacer()
                Link("获取密钥", destination: URL(string: "https://platform.deepseek.com/api_keys")!)
                    .douFont(12)
            }
            SecureField("输入 API 密钥", text: $apiKey)
                .accessibilityLabel("DeepSeek API 密钥")
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .onSubmit(startPrimary)
            Text("对话和用到的笔记内容会发给 DeepSeek，费用由你的 API 账号承担。")
                .douFont(12).foregroundStyle(.sub).fixedSize(horizontal: false, vertical: true)
        }
        .disabled(busy)
        if model.needsNoteAuthor { authorFields(submit: startPrimary) }
        actions("启动 Dou", waiting: "正在启动…", enabled: !folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: startPrimary)
    }

    private func authorFields(submit: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("笔记版本署名").douFont(13, weight: .medium)
            HStack(spacing: 8) {
                TextField("姓名", text: $authorName).accessibilityLabel("署名姓名")
                TextField("邮箱", text: $authorEmail).accessibilityLabel("署名邮箱").onSubmit(submit)
            }
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            Text("仅用于这个文件夹的笔记版本记录。").douFont(12).foregroundStyle(.sub)
        }
        .disabled(busy)
    }

    @ViewBuilder private var secondary: some View {
        header("连接已有的 Dou", "在主 Mac 的 Dou 菜单里选「连接其他设备…」，拷贝配对链接。")
        VStack(alignment: .leading, spacing: 8) {
            Text("配对链接").douFont(13, weight: .medium)
            SecureField("粘贴配对链接", text: $link)
                .accessibilityLabel("配对链接")
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .disabled(busy)
                .onSubmit(connect)
        }
        actions("连接", waiting: "正在连接…", enabled: !link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, action: connect)
    }

    private func actions(_ title: String, waiting: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error { Text(error).douFont(13).foregroundStyle(.dangerFg) }
            HStack {
                if !model.requiresPairing {
                    Button("返回") {
                        apiKey = ""
                        link = ""
                        error = nil
                        step = .choose
                    }
                    .buttonStyle(.coss(.ghost, size: .md)).disabled(busy)
                }
                Spacer()
                Button(busy ? waiting : title, action: action)
                    .buttonStyle(.coss(.primary, size: .md))
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || !enabled)
            }
        }
    }

    @ViewBuilder private var recovery: some View {
        Logo(size: 52).accessibilityHidden(true)
        if let issue = model.notebookIssue {
            header("接回你的笔记", issue.hasBinding
                   ? "原来的笔记文件夹现在无法确认。放回原文件夹，Dou 会自动连接；也可以选择搬移后的笔记或备份。"
                   : "请确认这份 Dou 一直使用的笔记文件夹。若笔记已经搬家或从备份还原，请选择现在的位置。")
            if let path = model.primaryWorkspace?.path { folderPath("原来的位置", path) }
            if let choice {
                folderPath("即将使用的位置", choice.selected.folder.path)
                Text("确认后，Dou 会在这里读写笔记，沿用已有的对话、任务和设备配对。")
                    .douFont(14).foregroundStyle(.sub).fixedSize(horizontal: false, vertical: true)
                if model.needsNoteAuthor { authorFields(submit: confirmFolder) }
            }
            if let error { Text(error).douFont(13).foregroundStyle(.dangerFg) }
            HStack(spacing: 12) {
                Button(choice == nil ? "选择笔记文件夹…" : "重新选择…", action: chooseRecoveryFolder)
                    .buttonStyle(.coss(choice == nil ? .primary : .ghost, size: .md))
                if choice != nil {
                    Button(busy ? "正在接回…" : "使用这份笔记", action: confirmFolder)
                        .buttonStyle(.coss(.primary, size: .md))
                }
            }
            .disabled(busy)
        } else {
            header(model.primaryError == nil ? "正在启动 Dou…" : "Dou 没有启动", model.primaryWorkspace?.path)
            if let reason = model.primaryError {
                Text(reason).douFont(14).foregroundStyle(.dangerFg)
                Button("重新启动") { model.retryPrimary() }
                    .buttonStyle(.coss(.primary, size: .md))
                    .keyboardShortcut(.defaultAction)
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("正在启动 Dou")
            }
        }
    }

    private func folderPath(_ label: String, _ path: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).douFont(13, weight: .medium).foregroundStyle(.sub)
            Text(verbatim: path).douFont(15).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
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
        if model.isPrimary {
            do { choice = try PrimaryMac.chooseFolder(url) }
            catch { choice = nil; self.error = error.localizedDescription }
        } else {
            do { let pick = try PrimaryMac.selectFolder(url); selected = pick; folder = pick.folder.path }
            catch { selected = nil; folder = ""; self.error = error.localizedDescription }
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
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !path.isEmpty else { return }
        guard path.hasPrefix("/") else { error = "请选择笔记文件夹，或输入完整路径。"; return }
        busy = true
        error = nil
        Task {
            error = await model.startPrimary(workspace: URL(fileURLWithPath: path, isDirectory: true), apiKey: key,
                                            authorName: model.needsNoteAuthor ? authorName : "",
                                            authorEmail: model.needsNoteAuthor ? authorEmail : "",
                                            selected: selected?.folder.path == path ? selected : nil)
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

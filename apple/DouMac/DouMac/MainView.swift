import DouKit
import SwiftUI

/// The three panes: what Dou is doing beside the conversation, and an inspector for whatever was clicked.
struct MainView: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 340)
        } detail: {
            ConversationView()
                .navigationTitle("对话")
                .inspector(isPresented: $model.showsInspector) {
                    Inspector()
                        .inspectorColumnWidth(min: 280, ideal: 340, max: 520)
                }
                .toolbar {
                    ToolbarItem {
                        Button { model.showsInspector.toggle() } label: {
                            Label(model.showsInspector ? "隐藏检查器" : "显示检查器", systemImage: "sidebar.trailing")
                        }
                    }
                }
        }
        .frame(minWidth: 760, minHeight: 480)
        // The schedule has no events: read it when connected, then every minute.
        .task(id: model.conversation.connection == .online) {
            guard model.conversation.connection == .online else { return }
            while !Task.isCancelled {
                await model.refreshSchedule()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

import DouKit
import SwiftUI

/// Three columns, flat and edge to edge: a rail of faces (Dou, Topics, utilities), the active center view, and an inspector for
/// whatever was clicked. Built from stacks rather than `NavigationSplitView`, whose floating glass sidebar the mockup does not have.
struct MainView: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 76)
            Rectangle().fill(.sidebarLine).frame(width: 1)
            switch model.section {
            case .dou, .topic:
                ConversationView()
            case .history:
                HistoryView()
            case .schedule:
                ScheduleView()
            case .plugins:
                PluginsView()
            }
            if model.showsInspector {
                CossSeparator(axis: .vertical)
                Inspector()
                    .frame(width: 372)
            }
        }
        .environment(\.douScale, model.textScale)
        .foregroundStyle(.ink)
        .douFont(14)
        .background(.surface)
        .ignoresSafeArea()
        .frame(minWidth: 1000, minHeight: 560)
        .sheet(isPresented: $model.showingNewTopic) {
            NewTopicSheet()
        }
    }
}

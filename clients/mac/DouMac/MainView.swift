import DouKit
import SwiftUI

/// Three columns, flat and edge to edge: Dou/Topics + bottom utilities, the active center view, and an inspector for whatever
/// was clicked. Built from stacks rather than `NavigationSplitView`, whose floating glass sidebar the mockup does not have.
struct MainView: View {
    @Environment(Model.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 272)
            Rectangle().fill(.line).frame(width: 1)
            switch model.section {
            case .dou, .topic:
                ConversationView()
            case .schedule:
                ScheduleView()
            case .plugins:
                PluginsView()
            }
            if model.showsInspector {
                Rectangle().fill(.line).frame(width: 1)
                Inspector()
                    .frame(width: 360)
            }
        }
        .foregroundStyle(.ink)
        .font(.system(size: 13))
        .background(.surface)
        .ignoresSafeArea()
        .frame(minWidth: 1000, minHeight: 560)
        .sheet(isPresented: $model.showingNewTopic) {
            NewTopicSheet()
        }
    }
}

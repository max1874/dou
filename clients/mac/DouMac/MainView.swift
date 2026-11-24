import DouKit
import SwiftUI

/// Three columns, flat and edge to edge: a rail of faces (Dou, Topics, utilities), the active center view, and an inspector for
/// whatever was clicked. Built from stacks rather than `NavigationSplitView`, whose floating glass sidebar the mockup does not have.
struct MainView: View {
    @Environment(Model.self) private var model
    private static let inspectorWidth: CGFloat = 372

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 76)
            Rectangle().fill(.sidebarLine).frame(width: 1)
            Group {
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
            }
            // The pane narrows or widens at once, so a long conversation is laid out once rather than on every frame, and its
            // centred column glides to where it now sits as a transform, beside the inspector sliding in.
            .keyframeAnimator(initialValue: 0, trigger: model.showsInspector) { pane, shift in
                pane.offset(x: shift)
            } keyframes: { _ in
                MoveKeyframe(Motion.reduced ? 0 : (model.showsInspector ? 1 : -1) * (Self.inspectorWidth + 1) / 2)
                SpringKeyframe(0, duration: Motion.panel.duration, spring: Spring(duration: Motion.panel.duration, bounce: 0))
            }
            // The animation sits on a stack that is always there, so the pane's arrival is animated and nothing beside it is.
            HStack(spacing: 0) {
                if model.showsInspector {
                    HStack(spacing: 0) {
                        CossSeparator(axis: .vertical)
                        Inspector().frame(width: Self.inspectorWidth)
                    }
                    .transition(.panel(from: .trailing))
                }
            }
            .motion(.panel, value: model.showsInspector)
        }
        .onChange(of: model.conversation.connection) { model.connectionChanged() }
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

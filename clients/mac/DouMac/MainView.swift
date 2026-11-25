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
            // centred column glides to where it now sits as a transform, beside the inspector sliding in. Only the glide is
            // animated, never the pane's own content. The schedule fills the pane from its left edge, which stays put.
            .animation(Motion.reduced ? nil : Motion.panel.animation) { pane in
                pane.modifier(Glide(open: model.showsInspector, distance: model.section == .schedule ? 0 : (Self.inspectorWidth + 1) / 2))
            }
            // A narrow window leaves the column little margin, and the glide never draws over the rail.
            .clipped()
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

/// Keeps the centre pane where the inspector's slide has it. `progress` runs from 0 (closed) to 1 (open) and is what animates;
/// the layout has already moved to `open`, so the offset is the gap between the two. Turned back midway, the spring carries
/// on from where it is.
private struct Glide: ViewModifier, Animatable {
    var progress: Double
    let open: Bool
    let distance: CGFloat

    init(open: Bool, distance: CGFloat) {
        progress = open ? 1 : 0
        self.open = open
        self.distance = distance
    }

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.offset(x: ((open ? 1 : 0) - progress) * distance)
    }
}

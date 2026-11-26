import DouKit
import SwiftUI

/// The bar of words over the active view (the conversation, or one of the three pages), and beside them an inspector for
/// whatever was clicked, the full height of the window.
struct MainView: View {
    @Environment(Model.self) private var model
    static let inspectorWidth: CGFloat = 372

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TopBar()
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
                // The pane narrows or widens at once, so a long conversation is laid out once rather than on every frame, and
                // its centred column glides to where it now sits as a transform, beside the inspector sliding in. Only the
                // glide is animated, never the pane's own content.
                .glide(open: model.showsInspector, distance: (Self.inspectorWidth + 1) / 2)
                // A narrow window leaves the column little margin, and the glide never draws outside the pane.
                .clipped()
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

extension View {
    /// Keeps a view where the inspector's slide has it: the layout has already moved to `open`, and the view travels the
    /// `distance` between the two beside the inspector. Turned back midway, the spring carries on from where it is.
    func glide(open: Bool, distance: CGFloat) -> some View {
        animation(Motion.reduced ? nil : Motion.panel.animation) { $0.modifier(Glide(open: open, distance: distance)) }
    }
}

/// `progress` runs from 0 (closed) to 1 (open) and is what animates; the offset is the gap between it and the layout.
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

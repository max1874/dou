import DouKit
import SwiftUI

/// The conversation (or a page, or search results, in its place) and beside it Dou himself; whatever Max opens from either,
/// a note or a job, takes Dou's column until it is closed (`DESIGN.md`, "大刀阔斧").
struct MainView: View {
    @Environment(Model.self) private var model
    static let sideWidth: CGFloat = 340

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if !model.search.isEmpty {
                    SearchView()
                } else {
                    switch model.section {
                    case .dou: ConversationView()
                    case .schedule: ScheduleView()
                    case .plugins: PluginsView()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            CossSeparator(axis: .vertical)
            ZStack {
                if model.showsInspector {
                    Inspector().transition(.opacity)
                } else {
                    DouPanel().transition(.opacity)
                }
            }
            .frame(width: Self.sideWidth)
            .background(.sidePanel)
            .motion(.swap, value: model.showsInspector)
        }
        .onChange(of: model.conversation.connection) { model.connectionChanged() }
        .environment(\.douScale, model.textScale)
        .foregroundStyle(.ink)
        .douFont(14)
        .background(.surface)
        .frame(minWidth: 860, minHeight: 560)
        .toolbar { DouToolbar() }
    }
}

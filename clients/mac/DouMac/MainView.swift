import DouKit
import SwiftUI

/// Grok Bot's window (`DESIGN.md`, 2026-11-30): the sidebar, the conversation (or a page, or search results, in its place),
/// and on the right Dou himself, or whatever Max opened from either, a note or a job, until it is closed.
struct MainView: View {
    @Environment(Model.self) private var model
    static let sidebarWidth: CGFloat = 280
    static let sideWidth: CGFloat = 320

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: Self.sidebarWidth)
                .background(.sidebar)
            Rectangle().fill(.line).frame(width: 1)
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
            if model.showsPanel {
                Rectangle().fill(.inputLine).frame(width: 1)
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
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .motion(.panel, value: model.showsPanel)
        .ignoresSafeArea()
        .onChange(of: model.conversation.connection) { model.connectionChanged() }
        .environment(\.douScale, model.textScale)
        .foregroundStyle(.ink)
        .douFont(14)
        .background(.surface)
        .frame(minWidth: 860, minHeight: 560)
    }
}

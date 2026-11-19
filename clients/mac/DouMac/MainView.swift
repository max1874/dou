import DouKit
import SwiftUI

/// Mockup v2's three columns, flat and edge to edge: Dou and its jobs, the conversation, and an inspector for whatever was
/// clicked. Built from stacks rather than `NavigationSplitView`, whose floating glass sidebar the mockup does not have.
struct MainView: View {
    @Environment(Model.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: 272)
            Rectangle().fill(.line).frame(width: 1)
            ConversationView()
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
    }
}

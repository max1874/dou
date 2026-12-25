import SwiftUI

// How the iPhone's pages follow a window that changes size while they are open: iPhone Duo opening, closing, folding and
// sharing its display. The Mac's pages have their own widths, so there these do nothing.

public extension View {
    /// A page's content at a width that reads well, in the middle of whatever is wider.
    @ViewBuilder func readingColumn() -> some View {
        #if os(iOS)
        frame(maxWidth: Tokens.column).frame(maxWidth: .infinity)
        #else
        self
        #endif
    }

    /// Keeps a page to the wider side of the fold while iPhone Duo is held half open like a book.
    @ViewBuilder func clearOfFold() -> some View {
        #if os(iOS)
        modifier(ClearOfFold())
        #else
        self
        #endif
    }

    /// Keeps what is at the middle of a scrolling page there when its width changes: the words wrap anew, so the same offset
    /// would show something else. Its rows say where they are with `placed`.
    @ViewBuilder func keepsPlace(_ enabled: Bool = true) -> some View {
        #if os(iOS)
        modifier(KeepsPlace(enabled: enabled))
        #else
        self
        #endif
    }

    /// A row of a page that `keepsPlace`, under the id it is scrolled to by.
    @ViewBuilder func placed(_ id: some Hashable) -> some View {
        #if os(iOS)
        modifier(Placed(id: AnyHashable(id)))
        #else
        self
        #endif
    }
}

#if os(iOS)
public extension ToolbarContent {
    /// Dou's icons stand on the page itself, without the system's glass under them, and go with the system's own controls where
    /// iPhone Duo stands those at the side: being views, they would otherwise hold a bar of their own across the top.
    func bare() -> BareToolbar<Self> { BareToolbar(content: self) }
}

/// A type of its own rather than `some ToolbarContent`: a Release build of the app sees through that to SwiftUI's
/// `buildLimitedAvailability`, which it cannot link (Xcode 27.3).
public struct BareToolbar<Content: ToolbarContent>: ToolbarContent {
    let content: Content

    public var body: some ToolbarContent {
        if #available(iOS 27.1, *) {
            content.sharedBackgroundVisibility(.hidden).axisBehavior(.verticalPreferred)
        } else {
            content.sharedBackgroundVisibility(.hidden)
        }
    }
}

public extension EnvironmentValues {
    /// Whether the bars stand at the side, where an icon fits and words do not.
    var barsAtSide: Bool {
        if #available(iOS 27.1, *) { toolbarVerticalEdge != nil } else { false }
    }
}

private struct ClearOfFold: ViewModifier {
    @State private var inset = EdgeInsets()

    func body(content: Content) -> some View {
        content
            .padding(inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: EdgeInsets.self) { page in
                var inset = EdgeInsets()
                // Lying across the page, as on a desk, the fold is something the words scroll past.
                guard #available(iOS 27.1, *), let fold = page.reservedRegions(kind: .division).first?.frame, fold.height > fold.width else { return inset }
                if fold.minX >= page.size.width - fold.maxX { inset.trailing = page.size.width - fold.minX } else { inset.leading = fold.maxX }
                return inset
            } action: { inset = $0 }
    }
}

/// The row across the middle of a page, and how far down that row the middle is.
@MainActor private final class Place {
    var middle: CGFloat = 0
    private var row: AnyHashable?
    private var depth: CGFloat = 0
    /// The rows' width when `row` was seen. Rows of another width have already wrapped anew, and say nothing until the page is back.
    private var width: CGFloat?
    private var settle: Task<Void, Never>?

    func see(_ id: AnyHashable, at frame: CGRect) {
        guard frame.minY <= middle, frame.maxY > middle, width == nil || width == frame.width else { return }
        (row, depth, width) = (id, (middle - frame.minY) / frame.height, frame.width)
    }

    func forget() { width = nil }

    /// Twice, as the conversation goes to its end: rows not yet measured change height while the first lands.
    func restore(_ proxy: ScrollViewProxy) {
        guard let row else { return }
        let anchor = UnitPoint(x: 0.5, y: depth)
        proxy.scrollTo(row, anchor: anchor)
        settle?.cancel()
        settle = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            proxy.scrollTo(row, anchor: anchor)
            forget()
        }
    }
}

private extension EnvironmentValues {
    @Entry var place: Place?
}

private struct KeepsPlace: ViewModifier {
    let enabled: Bool
    @State private var place = Place()

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .environment(\.place, place)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { old, new in
                    place.middle = new.midY
                    guard old.width != new.width else { return }
                    // Past the column and its margins, a wider page wraps nothing anew.
                    let widest = Tokens.column + 40
                    if enabled, min(old.width, widest) != min(new.width, widest) { place.restore(proxy) } else { place.forget() }
                }
        }
    }
}

private struct Placed: ViewModifier {
    @Environment(\.place) private var place
    let id: AnyHashable

    func body(content: Content) -> some View {
        content
            // Every row as wide as the page, so a row's width says whether the page has changed.
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place?.see(id, at: $0) }
    }
}
#endif

#if os(macOS)
import AppKit
#if SWIFT_PACKAGE
import PaperRssCore
#endif

/// The standard timeline is a flat, one-item-per-row List. Read the native
/// table's variable heights after layout instead of tracking every SwiftUI row.
struct EntryListViewport: Equatable {
    let visible: Range<Int>
    let prefetched: Range<Int>

    static let headerHeight: CGFloat = 52

    @MainActor
    static func contentFrame(of row: Int, in table: NSTableView) -> CGRect {
        var frame = table.rect(ofRow: row)
        let insets = EntryRow.listInsets
        frame.origin.y += insets.top
        frame.size.height -= insets.top + insets.bottom
        return frame
    }

    @MainActor
    static func measure(in table: NSTableView, bounds: CGRect, lookAhead: CGFloat) -> Self {
        // rows(in:) includes the row padding. Match the old content frames,
        // including at the header edge and in the gap between two articles.
        func rows(through bottom: CGFloat) -> Range<Int> {
            var rect = bounds
            rect.size.height = bottom - rect.minY
            let range = table.rows(in: rect)
            guard range.length > 0, range.location != NSNotFound else { return 0..<0 }
            var first = range.location
            var end = NSMaxRange(range)
            if contentFrame(of: first, in: table).maxY <= rect.minY { first += 1 }
            if first < end, contentFrame(of: end - 1, in: table).minY >= bottom { end -= 1 }
            return first..<end
        }
        return Self(visible: rows(through: bounds.maxY), prefetched: rows(through: bounds.maxY + lookAhead))
    }
}

extension TimelinePresentationMemory {
    /// Keep the current offset for keyboard centering, but only report new rows
    /// to the application on a boundary crossing or a layout/data change.
    func updateListViewport(
        in table: NSTableView, entries: [EntryListItem], lookAhead: CGFloat, layoutChanged: Bool
    ) -> EntryListViewport? {
        guard !isSwitching, table.numberOfRows == entries.count else { return nil }
        if entries.isEmpty {
            // A filter can lose its last article without a full scope switch.
            guard lastListViewport != nil else { return nil }
            lastListViewport = nil
            visibleRowFrames = [:]
            visibleAnchor = nil
            viewportFrame = .zero
            return EntryListViewport(visible: 0..<0, prefetched: 0..<0)
        }
        var bounds = table.visibleRect
        guard bounds.height > EntryListViewport.headerHeight, bounds.width > 0 else { return nil }
        bounds.origin.y += EntryListViewport.headerHeight
        bounds.size.height -= EntryListViewport.headerHeight
        viewportFrame = bounds
        let rows = EntryListViewport.measure(in: table, bounds: bounds, lookAhead: lookAhead)
        guard layoutChanged || rows != lastListViewport else { return nil }
        lastListViewport = rows
        visibleRowFrames = Dictionary(uniqueKeysWithValues: rows.visible.map { index in
            (entries[index].id, EntryListViewport.contentFrame(of: index, in: table))
        })
        if !isRestoring, let first = rows.visible.first { visibleAnchor = entries[first].id }
        return rows
    }
}
#endif

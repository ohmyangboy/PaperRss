import AppKit
import Combine
import PaperRssCore
import XCTest
@testable import PaperRssDesktop

@MainActor
private final class ArticleTableSource: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let items = (0..<32).map { EntryListItem(id: "entry-\($0)", feedID: UUID(), title: "Item \($0)", sourceTitle: "Fixture") }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }
    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        items[row].title
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        row.isMultiple(of: 2) ? 60 : 104
    }

    func makeTable() -> NSTableView {
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 360, height: 3000))
        table.addTableColumn(NSTableColumn(identifier: .init("entry")))
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.dataSource = self
        table.delegate = self
        table.reloadData()
        return table
    }
}

@MainActor
final class EntryListViewportTests: XCTestCase {
    func testNativeRowsExcludePaddingAndPreserveLookAheadForVariableHeights() {
        let source = ArticleTableSource()
        let table = source.makeTable()
        let second = table.rect(ofRow: 1)
        let fifth = table.rect(ofRow: 4)
        let top = second.maxY - 4
        let bottom = fifth.minY + 4
        let rect = CGRect(x: 0, y: top, width: 360, height: bottom - top)
        let rows = EntryListViewport.measure(in: table, bounds: rect, lookAhead: 260)
        XCTAssertEqual(rows.visible, 2..<4)
        // 260pt covers the following 60 + 104 + 60pt rows and part of row 7.
        XCTAssertEqual(rows.prefetched, 2..<8)
        let wider = EntryListViewport.measure(in: table, bounds: rect.insetBy(dx: 0, dy: -1), lookAhead: 0)
        XCTAssertEqual(wider.visible, 1..<5)
        XCTAssertEqual(wider.prefetched, wider.visible)
        let last = table.rect(ofRow: source.items.count - 1)
        let end = EntryListViewport.measure(in: table, bounds: last, lookAhead: 260)
        XCTAssertEqual(end.prefetched, 31..<32)
        let empty = EntryListViewport.measure(in: table, bounds: last.offsetBy(dx: 0, dy: 200), lookAhead: 260)
        XCTAssertTrue(empty.visible.isEmpty)
        XCTAssertTrue(empty.prefetched.isEmpty)
    }

    func testScrollWithinSameRowsOnlyMovesCenteringBoundsAndSwitchDiscardsOldWork() throws {
        let source = ArticleTableSource()
        let table = source.makeTable()
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 500))
        scroll.documentView = table
        let memory = TimelinePresentationMemory()
        func observe(_ layoutChanged: Bool = false) -> EntryListViewport? {
            memory.updateListViewport(in: table, entries: source.items, lookAhead: 260, layoutChanged: layoutChanged)
        }
        let first = try XCTUnwrap(observe())
        XCTAssertEqual(memory.visibleAnchor, source.items[first.visible.lowerBound].id)
        XCTAssertEqual(memory.viewportFrame.minY, table.visibleRect.minY + 52)
        XCTAssertEqual(memory.viewportFrame.maxY, table.visibleRect.maxY)
        let initialY = memory.viewportFrame.minY
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 1))
        XCTAssertNil(observe(), "One pixel within a row must not restart prefetch")
        XCTAssertEqual(memory.viewportFrame.minY, initialY + 1)
        XCTAssertEqual(observe(true), first, "Rows may change content without moving")
        XCTAssertNil(memory.updateListViewport(in: table, entries: [], lookAhead: 260, layoutChanged: true))
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 340))
        let later = try XCTUnwrap(observe())
        XCTAssertGreaterThan(later.visible.lowerBound, first.visible.lowerBound)
        XCTAssertEqual(memory.visibleAnchor, source.items[later.visible.lowerBound].id)
        XCTAssertTrue(memory.shouldCenterSelection("entry-0"))
        XCTAssertFalse(memory.shouldCenterSelection(source.items[later.visible.lowerBound + 2].id))
        memory.requestSwitch()
        XCTAssertNil(observe(true))
        memory.resetScope()
        XCTAssertNil(memory.lastListViewport)
        XCTAssertTrue(memory.visibleRowFrames.isEmpty)
    }

    func testThumbnailDemandDoesNotInvalidateWindowAndResetClearsIt() {
        let memory = TimelinePresentationMemory()
        var invalidations = 0
        var received = [Set<String>]()
        let global = memory.objectWillChange.sink { invalidations += 1 }
        let slots = memory.listImages.ids.sink { received.append($0) }
        defer { withExtendedLifetime((global, slots)) {} }
        memory.listImages.update(["a", "b"])
        memory.listImages.update(["b", "a"])
        memory.listImages.update(["b", "c"])
        XCTAssertEqual(invalidations, 0)
        XCTAssertEqual(received, [[], ["a", "b"], ["b", "c"]])
        memory.resetScope()
        XCTAssertEqual(received.last, [])
    }

    func testFilterLosingItsLastArticleClearsThePreviousViewportOnce() throws {
        let source = ArticleTableSource()
        let table = source.makeTable()
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 500))
        scroll.documentView = table
        let memory = TimelinePresentationMemory()
        XCTAssertNotNil(memory.updateListViewport(in: table, entries: source.items, lookAhead: 260, layoutChanged: true))
        table.dataSource = nil
        table.reloadData()
        let empty = try XCTUnwrap(memory.updateListViewport(in: table, entries: [], lookAhead: 260, layoutChanged: true))
        XCTAssertTrue(empty.prefetched.isEmpty)
        XCTAssertTrue(memory.visibleRowFrames.isEmpty)
        XCTAssertNil(memory.visibleAnchor)
        XCTAssertEqual(memory.viewportFrame, .zero)
        XCTAssertNil(memory.updateListViewport(in: table, entries: [], lookAhead: 260, layoutChanged: true))
    }
}

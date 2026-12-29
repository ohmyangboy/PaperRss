import AppKit
import PaperRssCore
import SwiftUI
import WebKit
import XCTest
@testable import PaperRssDesktop

@MainActor
private final class ListSelectionFixture: ObservableObject {
    @Published var selectedID: String?
    @Published var scrollRequest = UUID()
}

private struct ArticleListFixture: View {
    let store: AppStore
    let feed: Feed
    @ObservedObject var selection: ListSelectionFixture
    // Match RootView's local selection. List can write this binding while it
    // reconciles native rows. Notify the separate fixture reader afterwards.
    @State private var selectedID: String?
    @State private var scrollRequest = UUID()
    @State private var retained: Set<String> = []
    @StateObject private var focus = PaperColumnFocusState()
    @StateObject private var memory = TimelinePresentationMemory()

    var body: some View {
        EntryListView(store: store, appearanceMode: .light, selection: .feed(feed.id),
                      selectedEntryID: $selectedID, retainedUnreadIDs: $retained,
                      columnFocusState: focus, titleTranslator: store.titleTranslator,
                      autoScrollTrigger: scrollRequest, presentation: memory)
            .environmentObject(store.iconStore)
            .onChange(of: selection.scrollRequest, initial: true) { _, request in
                selectedID = selection.selectedID
                scrollRequest = request
            }
            .onChange(of: selectedID) { _, id in
                if selection.selectedID != id { selection.selectedID = id }
            }
    }
}

private struct ArticleDetailFixture: View {
    @ObservedObject var store: AppStore
    @ObservedObject var selection: ListSelectionFixture

    var body: some View {
        if let id = selection.selectedID, let entry = store.entry(id: id) {
            ArticleReaderView(store: store, aiWorkspace: store.aiWorkspace, entry: entry, appearanceMode: .light)
                .environmentObject(store.iconStore)
        }
    }
}

@MainActor
final class EntryListScrollingTests: XCTestCase {
    private func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    func testStationaryViewportRefreshesAfterImageBackfillAndEqualSizeFeedSwitch() async throws {
        try VisibleWindowTestSupport.requireGUI()
        _ = NSApplication.shared
        let feeds = ["a", "b"].map { Feed(title: $0, feedURL: URL(string: "urn:paperrss:\($0)")!) }
        let entries = feeds.flatMap { feed in
            (0..<30).map { index in
                Entry(id: "\(feed.title)-\(index)", feedID: feed.id, title: String(repeating: "Title ", count: 25),
                      publishedAt: Date(timeIntervalSince1970: 1_770_000_000 - Double(index)),
                      summary: String(repeating: "Summary ", count: 40),
                      contentHTML: "<img src=\"https://scroll.example/\(feed.title)/\(index).png\">")
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let thumbnails = ArticleThumbnailStore(directory: directory) { _ in throw ArticleThumbnailError.undecodable }
        let store = AppStore(testDatabase: AppDatabase(feeds: feeds, entries: entries, articleCaches: [:],
            readingStates: [:], artifacts: [], llmConfiguration: .default), thumbnailStore: thumbnails)
        let memory = TimelinePresentationMemory()
        let focus = PaperColumnFocusState()
        let trigger = UUID()
        func list(_ feed: Feed, images: Bool) -> some View {
            EntryListView(store: store, appearanceMode: .light, selection: .feed(feed.id),
                selectedEntryID: .constant(nil), retainedUnreadIDs: .constant([]), columnFocusState: focus,
                titleTranslator: store.titleTranslator, autoScrollTrigger: trigger, showsImages: images,
                presentation: memory).environmentObject(store.iconStore).ignoresSafeArea()
        }
        let column = PaperColumnContainerController(rootView: list(feeds[0], images: false),
                                                   suppressSystemSelectionHighlight: true)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 360, height: 620),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = column
        window.setContentSize(NSSize(width: 360, height: 620))
        try VisibleWindowTestSupport.show(window: window)
        defer { window.close() }
        func waitUntil(_ condition: () -> Bool, line: UInt = #line) async throws {
            for _ in 0..<150 {
                if condition() { return }
                column.view.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTFail("anchor=\(memory.visibleAnchor ?? "-"), demand=\(memory.listImages.ids.value.sorted())", line: line)
        }
        try await waitUntil { memory.visibleAnchor == "a-0" }
        XCTAssertTrue(memory.listImages.ids.value.isEmpty)
        column.rootView = list(feeds[0], images: true)
        try await waitUntil { memory.listImages.ids.value.contains("a-0") }
        let firstScope = memory.listImages.ids.value
        XCTAssertGreaterThan(firstScope.count, memory.visibleRowFrames.count)
        XCTAssertLessThan(firstScope.count, 30)
        column.rootView = list(feeds[0], images: false)
        try await waitUntil { memory.listImages.ids.value.isEmpty }
        column.rootView = list(feeds[0], images: true)
        try await waitUntil { memory.listImages.ids.value == firstScope }
        memory.requestSwitch()
        column.rootView = list(feeds[1], images: true)
        try await waitUntil { memory.visibleAnchor == "b-0" && memory.listImages.ids.value.contains("b-0") }
        XCTAssertTrue(memory.listImages.ids.value.allSatisfy { $0.hasPrefix("b-") })
        XCTAssertTrue(memory.visibleRowFrames.keys.allSatisfy { $0.hasPrefix("b-") })
        XCTAssertEqual(table(in: column.view)?.numberOfRows, 30)
    }

    func testContextMenuTargetsUnselectedArticleWithoutMovingSelection() async throws {
        try VisibleWindowTestSupport.requireGUI()
        _ = NSApplication.shared
        let feed = Feed(title: "Context", feedURL: URL(string: "urn:paperrss:context")!)
        let time = Date()
        let entries = [
            Entry(id: "0", feedID: feed.id, title: "Selected", publishedAt: time, isRead: true),
            Entry(id: "1", feedID: feed.id, title: "Right-click target", url: URL(string: "https://scroll.example/1"),
                  publishedAt: time.addingTimeInterval(-1), isStarred: true)
        ]
        let store = AppStore(testDatabase: AppDatabase(feeds: [feed], entries: entries,
            articleCaches: [:], readingStates: [:], artifacts: [], llmConfiguration: .default))
        let selection = ListSelectionFixture()
        selection.selectedID = "0"
        let column = PaperColumnContainerController(
            rootView: ArticleListFixture(store: store, feed: feed, selection: selection).ignoresSafeArea(),
            suppressSystemSelectionHighlight: true)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 360, height: 650),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = column
        window.setContentSize(NSSize(width: 360, height: 650))
        try VisibleWindowTestSupport.show(window: window)
        defer { window.close() }
        for _ in 0..<100 where table(in: column.view)?.selectedRow != 0 {
            try await Task.sleep(for: .milliseconds(20))
            column.view.layoutSubtreeIfNeeded()
        }
        let table = try XCTUnwrap(table(in: column.view))
        XCTAssertEqual(table.selectedRow, 0)
        let rect = table.rect(ofRow: 1)
        let point = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1))
        let menu: NSMenu = try XCTUnwrap(table.menu(for: click))
        menu.update()
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains(I18N.shared.localized("标为已读")))
        XCTAssertTrue(titles.contains(I18N.shared.localized("拷贝链接", "Copy Link")))
        let target = try XCTUnwrap(titles.firstIndex(of: I18N.shared.localized("取消收藏")))
        menu.performActionForItem(at: target)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(selection.selectedID, "0")
        XCTAssertEqual(store.entry(id: "0")?.isStarred, false)
        XCTAssertEqual(store.entry(id: "1")?.isStarred, false)
        XCTAssertEqual(store.entry(id: "1")?.isRead, false)
    }

    func testNativeSelectionAtViewportEdgeAndAcrossPages() async throws {
        try await checkScrolling(reduceMotion: false)
    }

    func testReducedMotionSelectionAtViewportEdgeAndAcrossPages() async throws {
        try await checkScrolling(reduceMotion: true)
    }

    func testEdgeSelectionWhileSwitchingLocalReaderDocuments() async throws {
        try await checkScrolling(reduceMotion: false, withReader: true)
    }

    func testReducedMotionEdgeSelectionWhileSwitchingLocalReaderDocuments() async throws {
        try await checkScrolling(reduceMotion: true, withReader: true)
    }

    private func checkScrolling(reduceMotion: Bool, withReader: Bool = false) async throws {
        try VisibleWindowTestSupport.requireGUI()
        _ = NSApplication.shared
        let feed = Feed(title: "Fixture", feedURL: URL(string: "https://example.invalid")!)
        let now = Date()
        let entries = (0..<120).map { index in
            Entry(id: String(index), feedID: feed.id, title: index.isMultiple(of: 2) ? "Article \(index)" : String(repeating: "Long title ", count: 12),
                  publishedAt: now.addingTimeInterval(-Double(index)),
                  summary: index.isMultiple(of: 3) ? String(repeating: "Article summary ", count: 18) : "",
                  contentHTML: withReader ? "<p>fixture-body-\(index)-end</p>" +
                    String(repeating: "<p>A paragraph of local article content.</p>", count: index.isMultiple(of: 2) ? 80 : 3) : nil)
        }
        let store = AppStore(testDatabase: AppDatabase(feeds: [feed], entries: entries,
            articleCaches: [:], readingStates: [:], artifacts: [], llmConfiguration: .default))
        let selection = ListSelectionFixture()
        let column = PaperColumnContainerController(
            rootView: ArticleListFixture(store: store, feed: feed, selection: selection).ignoresSafeArea(),
            suppressSystemSelectionHighlight: true)
        let split = NSSplitViewController()
        split.view.frame = NSRect(x: 0, y: 0, width: 1280, height: 820)
        let detail: NSViewController
        if withReader {
            detail = NSHostingController(rootView: ArticleDetailFixture(store: store, selection: selection)
                .frame(minWidth: 320, minHeight: 500))
        } else {
            detail = NSHostingController(rootView: Color.clear.frame(minWidth: 320, minHeight: 500))
        }
        split.splitViewItems = [
            NSSplitViewItem(sidebarWithViewController: NSHostingController(rootView: Color.clear.frame(minWidth: 240, minHeight: 500))),
            NSSplitViewItem(contentListWithViewController: column),
            NSSplitViewItem(viewController: detail)
        ]
        split.splitViewItems[1].minimumThickness = 280
        let host = column.view
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 1280, height: 820),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.toolbar = NSToolbar(identifier: "TimelineScrollTest")
        window.toolbarStyle = .unified
        window.contentViewController = split
        window.setContentSize(NSSize(width: 1280, height: 820))
        split.splitView.setPosition(240, ofDividerAt: 0)
        split.splitView.setPosition(530, ofDividerAt: 1)
        try VisibleWindowTestSupport.show(window: window, makeKey: true)
        defer { window.close() }
        for _ in 0..<100 where table(in: host)?.numberOfRows ?? 0 < 100 {
            try await Task.sleep(for: .milliseconds(30))
        }
        let table = try XCTUnwrap(table(in: host))
        XCTAssertEqual(table.numberOfRows, 100)
        func fullyVisible(_ row: Int) -> Bool {
            let rect = table.rect(ofRow: row)
            let inWindow = table.convert(rect, to: nil)
            return table.visibleRect.contains(rect) && inWindow.minY >= 0
        }
        func waitForArticle(_ index: Int) async throws {
            func webView(in view: NSView) -> WKWebView? {
                if let web = view as? WKWebView { return web }
                return view.subviews.lazy.compactMap { webView(in: $0) }.first
            }
            for _ in 0..<100 {
                if let web = webView(in: detail.view), let rendered = try? await web.evaluateJavaScript(
                    "document.body?.innerText.includes('fixture-body-\(index)-end') === true"
                ) as? Bool, rendered { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            XCTFail("Reader did not render local fixture article \(index)")
        }
        let visible = table.rows(in: table.visibleRect)
        XCTAssertGreaterThan(visible.length, 2, "table viewport: \(table.visibleRect), window: \(window.frame)")
        guard visible.length > 2 else { return }
        if withReader {
            // Let the production visibility callback do the work, without a manual prefetch.
            for _ in 0..<100 where !entries.contains(where: { store.preparedArticleMemoryCache.contains($0.id) }) {
                try await Task.sleep(for: .milliseconds(50))
            }
            let warmed = entries.indices.filter { store.preparedArticleMemoryCache.contains(entries[$0].id) }
            XCTAssertFalse(warmed.isEmpty, "The list should prepare local articles before the first selection")
            XCTAssertLessThanOrEqual(warmed.count, AppStore.readerPrefetchLimit)
            for index in warmed {
                XCTAssertTrue(NSLocationInRange(index, visible))
                XCTAssertFalse(try XCTUnwrap(store.entry(id: entries[index].id)).isRead)
                XCTAssertNil(try store.localProvider.fetchCache(entryID: entries[index].id))
            }
        }
        var edge = NSMaxRange(visible) - 1
        if table.rect(ofRow: edge).maxY > table.visibleRect.maxY { edge -= 1 }
        XCTAssertGreaterThan(edge, 1)
        let offset = table.visibleRect.minY
        _ = window.makeFirstResponder(table)
        table.selectRowIndexes(IndexSet(integer: edge), byExtendingSelection: false)
        try await Task.sleep(for: .milliseconds(350))
        if withReader { try await waitForArticle(edge) }
        XCTAssertEqual(selection.selectedID, String(edge))
        XCTAssertEqual(table.visibleRect.minY, offset, accuracy: 1)

        let coordinator = ThreeColumnSplitViewCoordinator(
            actions: ToolbarActions(onRefresh: {}, onAddFeed: {}, onAddFolder: {}, onImport: {}, onExport: {},
                                    isRefreshing: false, selectionTitle: "Feed", hasUnread: true, onMarkAllRead: {}),
            appearance: .default, appearanceMode: .light, appTheme: .system, columnFocusState: PaperColumnFocusState())
        coordinator.splitViewController = split
        defer { withExtendedLifetime(coordinator) {} }
        func arrow(down: Bool, repeating: Bool = false) throws {
            let characters = down ? "\u{F701}" : "\u{F700}"
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [.function, .numericPad], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: repeating, keyCode: down ? 125 : 126))
            if reduceMotion {
                XCTAssertTrue(coordinator.moveArticleSelection(in: table, keyCode: event.keyCode, isRepeat: repeating, reduceMotion: true))
            } else {
                NSApp.sendEvent(event)
            }
        }
        // Sample the visible offset from before dispatch so a jump within the key handler is included.
        let start = ProcessInfo.processInfo.systemUptime
        var positions: [(time: Double, y: CGFloat)] = [(0, table.visibleRect.minY)]
        try arrow(down: true)
        repeat {
            positions.append((ProcessInfo.processInfo.systemUptime - start, table.visibleRect.minY))
            try await Task.sleep(for: .milliseconds(5))
        } while ProcessInfo.processInfo.systemUptime - start < 0.65
        let initial = positions[0].y
        let distance = table.visibleRect.minY - initial
        XCTAssertGreaterThan(distance, 1)
        if distance > 1 {
            let nearest = positions.min { abs($0.time - 0.1) < abs($1.time - 0.1) }!
            let steps = zip(positions, positions.dropFirst()).map { before, after in
                (delta: abs(after.y - before.y), interval: after.time - before.time)
            }
            let first = steps.first { $0.delta > 0 }
            let largest = steps.max { $0.delta < $1.delta }
            print(String(format: "CENTER_MOTION reader=%d reduced=%d distance=%.1f firstStep=%.1f progressAt100ms=%.1f%% sampleTimeMs=%.1f maxStep=%.1f maxStepIntervalMs=%.1f",
                         withReader ? 1 : 0, reduceMotion ? 1 : 0, distance, first?.delta ?? 0, 100 * (nearest.y - initial) / distance,
                         nearest.time * 1000, largest?.delta ?? 0, (largest?.interval ?? 0) * 1000))
            if !reduceMotion && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                XCTAssertTrue(positions.contains { $0.y > initial + 1 && $0.y < initial + distance - 1 },
                              "A normal edge key press should animate through an intermediate visible offset")
            }
        }
        XCTAssertEqual(table.selectedRow, edge + 1)
        XCTAssertTrue(fullyVisible(edge + 1))
        XCTAssertEqual(table.rect(ofRow: edge + 2).midY, table.visibleRect.midY, accuracy: 2)
        if withReader {
            try await waitForArticle(edge + 1)
            return
        }
        var misses = 0
        for index in (edge + 2)...104 {
            try arrow(down: true, repeating: true)
            try await Task.sleep(for: .milliseconds(35))
            if !fullyVisible(index) { misses += 1 }
        }
        try await Task.sleep(for: .milliseconds(650))
        print("CENTER_REPEAT missed=\(misses) samples=\(104 - edge - 1) reduced=\(reduceMotion)")
        XCTAssertEqual(table.selectedRow, 104)
        XCTAssertTrue(fullyVisible(104))
        try arrow(down: false)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(selection.selectedID, "103")
        XCTAssertTrue(table.visibleRect.contains(table.rect(ofRow: table.selectedRow)))
        // Reverse while the upward scroll is still moving, without waiting for it to settle.
        for _ in 90...102 {
            try arrow(down: false, repeating: true)
            try await Task.sleep(for: .milliseconds(35))
        }
        try arrow(down: true)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(selection.selectedID, "91")
        XCTAssertTrue(fullyVisible(91))
        // Reader navigation changes the selection and issues its own scroll request.
        selection.selectedID = "4"
        selection.scrollRequest = UUID()
        for _ in 0..<60 {
            if table.selectedRow == 4 && fullyVisible(4) { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(table.selectedRow, 4)
        XCTAssertTrue(table.visibleRect.intersects(table.rect(ofRow: 4)))
    }
}

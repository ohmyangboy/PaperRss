import AppKit
import Darwin
import PaperRssCore
import QuartzCore
import SwiftUI
import XCTest
@testable import PaperRssDesktop

/// Compare the same native scroll/layout work, including a page boundary and
/// reverse scrolling. These durations are not compositor frame intervals.
@MainActor
final class EntryListPerformanceTests: XCTestCase {
    private func table(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    private func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    func testScrollingText() async throws { try await measureList(images: false) }
    func testScrollingThumbnails() async throws { try await measureList(images: true) }

    private func measureList(images: Bool) async throws {
        try VisibleWindowTestSupport.requireGUI()
        _ = NSApplication.shared
        // No host means no fallback favicon lookup on an external service.
        let feed = Feed(title: "PaperRss · 测试订阅", feedURL: URL(string: "urn:paperrss:scroll")!)
        let entries = (0..<250).map { index in
            Entry(id: String(index), feedID: feed.id,
                  title: index.isMultiple(of: 3) ? "短标题 \(index)" : "Article \(index) · 中英文混排测试，包含长标题、摘要和来源信息的文章列表",
                  publishedAt: Date(timeIntervalSince1970: 1_770_000_000 - Double(index) * 3600),
                  summary: index.isMultiple(of: 4) ? "" : String(repeating: "测试文章摘要和换行。Sample article text. ", count: 6),
                  contentHTML: "<img src=\"https://scroll.example/photo/\(index).png\">",
                  isRead: index.isMultiple(of: 5), isStarred: index.isMultiple(of: 7))
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 200,
            bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        memset(try XCTUnwrap(bitmap.bitmapData), 128, bitmap.bytesPerPlane)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let thumbnails = ArticleThumbnailStore(directory: directory) { _ in
            try await Task.sleep(for: .milliseconds(12))
            return data
        }
        let store = AppStore(testDatabase: AppDatabase(feeds: [feed], entries: entries, articleCaches: [:],
            readingStates: [:], artifacts: [], llmConfiguration: .default), thumbnailStore: thumbnails)
        XCTAssertNil(store.entryListItems.first?.feedIconURL)
        if images {
            await store.prepareTimelinePreviews(entryIDs: entries.map(\.id))
            XCTAssertEqual(store.fetchTimelinePage(scope: .all).compactMap(\.previewImageURL).count, 100)
        }
        let memory = TimelinePresentationMemory()
        let view = EntryListView(store: store, appearanceMode: .light, selection: .feed(feed.id),
            selectedEntryID: .constant(nil), retainedUnreadIDs: .constant([]),
            columnFocusState: PaperColumnFocusState(), titleTranslator: store.titleTranslator,
            autoScrollTrigger: UUID(), showsImages: images, presentation: memory)
            .environmentObject(store.iconStore).ignoresSafeArea()
        let column = PaperColumnContainerController(rootView: view, suppressSystemSelectionHighlight: true)
        let window = NSWindow(contentRect: NSRect(x: 30, y: 50, width: 360, height: 700),
            styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "PaperRss 文章滚动验证"
        window.contentViewController = column
        window.setContentSize(NSSize(width: 360, height: 700))
        try VisibleWindowTestSupport.show(window: window)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(800))
        let table = try XCTUnwrap(table(in: column.view))
        XCTAssertEqual(table.numberOfRows, 100)
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let clip = scroll.contentView
        let watched = ArticleThumbnailRequest(accountID: "local-default",
            url: try XCTUnwrap(URL(string: "https://scroll.example/photo/100.png")), pixelSize: 136)
        var decodedWhileVisible = false
        let halfTrip = 240
        var durations: [Double] = []
        var maxOffset: CGFloat = 0
        let cpuStart = cpuSeconds()
        let start = CACurrentMediaTime()
        for step in 1...(2 * halfTrip) {
            let index = min(step, 2 * halfTrip - step)
            let y = CGFloat(min(60, index) * 12 + max(0, index - 60) * 80)
            let stepStart = CACurrentMediaTime()
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
            column.view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            let elapsed = CACurrentMediaTime() - stepStart
            durations.append(elapsed * 1_000)
            maxOffset = max(maxOffset, clip.bounds.minY)
            // Give page queries, image loading and deferred layout callbacks
            // a main-loop turn even on machines without display-link ticks.
            try await Task.sleep(for: .seconds(max(0.001, 1.0 / 60 - elapsed)))
            if images, !decodedWhileVisible, memory.visibleRowFrames["100"] != nil {
                decodedWhileVisible = thumbnails.cachedImage(for: watched) != nil
            }
            if step == halfTrip {
                let current = try XCTUnwrap(memory.visibleAnchor)
                XCTAssertGreaterThan(try XCTUnwrap(Int(current)), 100, "Cross the first page with a real viewport update")
                if images { XCTAssertTrue(memory.listImages.ids.value.contains(current)) }
            }
        }
        let cpu = cpuSeconds() - cpuStart
        let intervals = durations.sorted()
        XCTAssertGreaterThan(maxOffset, 15_000)
        XCTAssertGreaterThanOrEqual(table.numberOfRows, 200)
        XCTAssertEqual(table.selectedRow, -1)
        print("ENTRY_WINDOW visible=\(window.occlusionState.contains(.visible))")
        func p(_ quantile: Double) -> Double { intervals[Int(Double(intervals.count - 1) * quantile)] }
        print(String(format: "ENTRY_SCROLL images=%d steps=%d rows=%d maxY=%.0f wall=%.3f cpu=%.3f median=%.2f p95=%.2f p99=%.2f max=%.2f over8ms=%d over16ms=%d",
            images ? 1 : 0, intervals.count, table.numberOfRows, maxOffset, CACurrentMediaTime() - start,
            cpu, p(0.5), p(0.95), p(0.99), p(1), intervals.filter { $0 > 8.33 }.count, intervals.filter { $0 > 16.67 }.count))
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(memory.visibleAnchor, "0")
        if images {
            // NSCache can evict offscreen images before the trip ends. Check
            // readiness while visible, then independently verify persistence.
            XCTAssertTrue(decodedWhileVisible, "The first thumbnail of page two should load while visible")
            let reopened = ArticleThumbnailStore(directory: directory) { _ in throw URLError(.cannotLoadFromNetwork) }
            _ = try await reopened.image(for: watched)
        }
    }
}

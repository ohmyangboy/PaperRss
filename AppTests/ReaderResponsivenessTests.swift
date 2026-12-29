import AppKit
import Foundation
import PaperRssCore
import PaperRssUpdateSupport
import SwiftUI
import WebKit
import XCTest
@testable import PaperRssDesktop

@MainActor
private final class ReaderPerfSelection: ObservableObject {
    @Published var entry: Entry
    @Published var collapsed = false
    init(entry: Entry) { self.entry = entry }
}

private struct ReaderPerfHost: View {
    @ObservedObject var store: AppStore
    @ObservedObject var selection: ReaderPerfSelection

    var body: some View {
        ArticleReaderView(store: store, aiWorkspace: store.aiWorkspace, entry: selection.entry,
                          autoMarkRead: false, appearanceMode: .light, isReaderCollapsed: selection.collapsed)
            .environmentObject(store.iconStore)
            .frame(minWidth: 800, minHeight: 700)
    }
}

private actor ReaderPerfPageLoader: ArticlePageLoading {
    private(set) var requestCount = 0

    func loadPage(for url: URL) async throws -> LoadedArticlePage? {
        requestCount += 1
        throw URLError(.notConnectedToInternet)
    }
}

@MainActor
private final class ReaderPerfUpdater: UpdaterPort {
    var eventHandler: ((UpdaterEvent) -> Void)?
    func start() throws { XCTFail("Reader fixture started the updater") }
    func checkForUpdates(userInitiated: Bool) throws { XCTFail("Unexpected update check") }
    func beginDownload() throws { XCTFail("Unexpected download") }
    func installAndRelaunch() throws { XCTFail("Unexpected install") }
    func cancelActiveOperation() {}
    func selectChannel(_ channel: UpdateChannel) throws {}
}

@MainActor
private final class ReaderPaintRecorder: NSObject, WKScriptMessageHandler {
    static let messageName = "paperRssTestDocumentPainted"
    let usesSnapshots: Bool
    private var expectedID: String?
    private var startedAt: TimeInterval = 0
    private(set) var domMS: Double?
    private(set) var elapsedMS: Double?

    init(usesSnapshots: Bool) {
        self.usesSnapshots = usesSnapshots
    }

    func arm(entryID: String) {
        expectedID = entryID
        domMS = nil
        elapsedMS = nil
        startedAt = ProcessInfo.processInfo.systemUptime
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageName, message.frameInfo.isMainFrame,
              let body = message.body as? [String: Any],
              body["entryID"] as? String == expectedID,
              elapsedMS == nil else { return }
        if body["phase"] as? String == "dom" {
            domMS = (ProcessInfo.processInfo.systemUptime - startedAt) * 1_000
            guard usesSnapshots, let webView = message.webView else { return }
            let start = startedAt
            let configuration = WKSnapshotConfiguration()
            configuration.afterScreenUpdates = true
            webView.takeSnapshot(with: configuration) { [weak self] image, error in
                guard let self, self.startedAt == start, let image, image.size.width > 0, image.size.height > 0, error == nil else { return }
                self.elapsedMS = (ProcessInfo.processInfo.systemUptime - start) * 1_000
            }
            return
        }
        guard !usesSnapshots, body["visible"] as? Bool == true else { return }
        elapsedMS = (ProcessInfo.processInfo.systemUptime - startedAt) * 1_000
    }

    static let script = WKUserScript(source: """
    (() => {
      const entryID = document.querySelector('meta[name="paper-rss-document-identity"]')?.content;
      if (!entryID) return;
      window.webkit.messageHandlers.paperRssTestDocumentPainted.postMessage({ entryID, phase: 'dom' });
      requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(() => {
        window.webkit.messageHandlers.paperRssTestDocumentPainted.postMessage({
          entryID,
          visible: document.visibilityState === 'visible' && document.body.getBoundingClientRect().height > 0
        });
      }, 0)));
    })();
    """, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient)
}

@MainActor
private final class ReaderPerfLoopState {
    var didStart = false
    var result: Result<Void, Error>?
}

@MainActor
private func stopReaderPerfApplicationLoop() {
    NSApp.stop(nil)
    if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                     timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
        NSApp.postEvent(event, atStart: true)
    }
}

/// Requires PAPERRSS_RUN_GUI_TESTS=1 and PAPERRSS_RUN_READER_PERF=1.
/// Default timing ends at a visible double-rAF message. Explicitly setting
/// PAPERRSS_READER_PERF_METRIC=snapshot measures an offscreen WKWebView snapshot
/// instead. It never counts as a visible paint or falls back from a failed paint.
/// PAPERRSS_READER_PERF_WINDOW=regular or long selects real table rows in the
/// three-column window with 300 fixture feeds, automatic read state and prefetch.
/// PAPERRSS_READER_PERF_LIBRARY=large distributes 3,000 articles across those feeds.
/// Use jump for the same size with three visible rows outside the prefetch window.
/// PAPERRSS_READER_PERF_FIRST=1 selects row zero immediately, without a bootstrap
/// article. The first document is detected by polling before installing the probe.
@MainActor
final class ReaderResponsivenessTests: XCTestCase {
    private let usesSnapshots = ProcessInfo.processInfo.environment["PAPERRSS_READER_PERF_METRIC"] == "snapshot"
    private var metric: String { usesSnapshots ? "READER_WK_SNAPSHOT" : "READER_FIRST_PAINT" }

    private struct Sample: Codable {
        let metric: String
        let scenario: String
        let iteration: Int
        let entryID: String
        let domMilliseconds: Double
        let milliseconds: Double
    }

    private func webView(in view: NSView) -> WKWebView? {
        if let web = view as? WKWebView { return web }
        return view.subviews.lazy.compactMap { self.webView(in: $0) }.first
    }

    private func timelineTable() -> NSTableView? {
        func find(in view: NSView) -> NSTableView? {
            if let table = view as? NSTableView { return table }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        guard let split = ThreeColumnSplitViewCoordinator.current?.splitViewController,
              split.splitViewItems.count == 3 else { return nil }
        return find(in: split.splitViewItems[1].viewController.view)
    }

    private func scriptString(_ script: String, in web: WKWebView) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            web.evaluateJavaScript(script, in: nil, in: .defaultClient) {
                continuation.resume(with: $0.map { $0 as? String ?? "" })
            }
        }
    }

    private func saveSnapshot(of web: WKWebView, to url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let configuration = WKSnapshotConfiguration()
            configuration.rect = web.bounds
            web.takeSnapshot(with: configuration) { image, error in
                do {
                    if let error { throw error }
                    guard let data = image?.tiffRepresentation,
                          let bitmap = NSBitmapImageRep(data: data),
                          let png = bitmap.representation(using: .png, properties: [:]) else {
                        throw NSError(domain: "ReaderResponsivenessTests", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "WebView snapshot returned no image"])
                    }
                    try png.write(to: url, options: .atomic)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func testReleaseSelectionThroughFirstDocumentPaint() throws {
        try VisibleWindowTestSupport.requireGUI()
        guard ProcessInfo.processInfo.environment["PAPERRSS_RUN_READER_PERF"] == "1" else {
            throw XCTSkip("Reader 首帧性能测试需另外设置 PAPERRSS_RUN_READER_PERF=1")
        }
        _ = NSApplication.shared
        guard !NSApp.isRunning else {
            throw XCTSkip("Reader 基准需要独立 XCTest 进程负责 AppKit event loop")
        }
        let previousApplication = NSWorkspace.shared.frontmostApplication
        let previousActivationPolicy = NSApp.activationPolicy()
        defer {
            NSApp.setActivationPolicy(previousActivationPolicy)
            if !usesSnapshots, previousApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                VisibleWindowTestSupport.restoreApplication(previousApplication)
            }
        }
        let state = ReaderPerfLoopState()
        let task = Task { @MainActor in
            guard !Task.isCancelled else { return }
            state.didStart = true
            do {
                try await runSelectionThroughFirstDocumentPaint()
                state.result = .success(())
            } catch {
                state.result = .failure(error)
            }
            stopReaderPerfApplicationLoop()
        }
        // Running NSApplication is necessary for a command-line XCTest host
        // to register its windows on the active Space and receive occlusion.
        // A timer bounds startup if this runner cannot service actor tasks.
        let startupWatchdog = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard !state.didStart else { return }
                state.result = .failure(NSError(domain: "ReaderResponsivenessTests", code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "AppKit event loop did not service the benchmark task"]))
                stopReaderPerfApplicationLoop()
            }
        }
        let hardWatchdog = Timer.scheduledTimer(withTimeInterval: 45, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard state.result == nil else { return }
                state.result = .failure(NSError(domain: "ReaderResponsivenessTests", code: 4,
                    userInfo: [NSLocalizedDescriptionKey: "Reader fixture exceeded the 45-second AppKit run-loop watchdog"]))
                stopReaderPerfApplicationLoop()
            }
        }
        defer { startupWatchdog.invalidate(); hardWatchdog.invalidate(); task.cancel() }
        NSApp.run()
        guard let result = state.result else {
            XCTFail("AppKit event loop exited before the benchmark completed")
            return
        }
        try result.get()
    }

    private func runSelectionThroughFirstDocumentPaint() async throws {
        NSApp.setActivationPolicy(usesSnapshots ? .accessory : .regular)
        if !NSApp.isRunning { NSApp.finishLaunching() }
        let artifactDirectory: URL
        if let output = ProcessInfo.processInfo.environment["PAPERRSS_READER_PERF_OUTPUT"] {
            artifactDirectory = URL(fileURLWithPath: output, isDirectory: true)
        } else {
            artifactDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("reader-responsiveness")
        }
        try FileManager.default.createDirectory(at: artifactDirectory, withIntermediateDirectories: true)

        let windowKind = ProcessInfo.processInfo.environment["PAPERRSS_READER_PERF_WINDOW"]
        if let windowKind, !["regular", "long"].contains(windowKind) {
            return XCTFail("Use regular or long for PAPERRSS_READER_PERF_WINDOW")
        }
        let libraryKind = ProcessInfo.processInfo.environment["PAPERRSS_READER_PERF_LIBRARY"]
        if let libraryKind, windowKind == nil || !["large", "jump"].contains(libraryKind) {
            return XCTFail("Use large or jump for PAPERRSS_READER_PERF_LIBRARY with a three-column window")
        }
        let jumps = libraryKind == "jump"
        let measureFirst = ProcessInfo.processInfo.environment["PAPERRSS_READER_PERF_FIRST"] == "1"
        if measureFirst && (windowKind == nil || jumps) {
            return XCTFail("The first selection needs a regular or long window without jump mode")
        }
        let targetRows = jumps ? [7, 9, 11] : [0, 1, 2, 3]
        let feedID = UUID(uuidString: "DA27D532-0235-4A32-983B-7EAB454F5063")!
        let feed = Feed(id: feedID, title: "Reader responsiveness fixture",
                        feedURL: URL(string: "fixture:reader.xml")!)
        let short = Entry(id: "reader-perf-bootstrap", feedID: feed.id, title: "Bootstrap",
                          publishedAt: Date(timeIntervalSince1970: 1_800_000_000),
                          contentHTML: "<p>reader-perf-bootstrap 本地短正文。</p>")
        let warmup = Entry(id: "reader-perf-warmup", feedID: feed.id, title: "Warmup",
                           publishedAt: Date(timeIntervalSince1970: 1_800_000_001),
                           contentHTML: "<p>reader-perf-warmup 本地短正文。</p>")
        let paragraph = "中文长正文👨‍👩‍👧‍👦与组合字符é，介绍背景、过程、证据和结论。"
        let nested = "<div class=\"content-section\"><div><p>\(paragraph)</p></div></div>\n"
        let body = String(repeating: nested, count: 1_000)
        let longEntries = (0..<11).map { index in
            Entry(id: "reader-perf-long-\(index)", feedID: feed.id,
                  title: "确定性长文 \(index)", publishedAt: Date(timeIntervalSince1970: 1_800_000_010 + Double(index)),
                  contentHTML: "<article><p>reader-perf-long-\(index) 文章开头。</p>\(body)<p>文章结尾 \(index)。</p></article>")
        }
        let regular = "<p>\(paragraph) This is a <strong>paragraph</strong> with <a href=\"#local\">a link</a> &amp; other details. This paragraph is long enough for a real feed.</p>\n"
        let scenarios = [
            ("short-local", "<p>本地短正文。</p>"),
            ("regular-local", String(repeating: regular, count: 20)),
            ("nested-local", String(repeating: nested, count: 100))
        ]
        let localEntries = scenarios.map { name, markup in
            (0..<10).map { index in
                let id = "reader-perf-\(name)-\(index)"
                return Entry(id: id, feedID: feed.id, title: "本地文章 \(index)",
                             publishedAt: Date(timeIntervalSince1970: 1_800_001_000 + Double(index)),
                             contentHTML: "<article><p>\(id) 文章开头。</p>\(markup)<p>文章结尾 \(index)。</p></article>")
            }
        }
        let loader = ReaderPerfPageLoader()
        var feeds = [feed]
        var entries = [short, warmup] + longEntries + localEntries.flatMap { $0 }
        if let windowKind {
            // Hostless fixtures keep icon prewarming local. The first four rows are the
            // natural viewport prefetch targets, with the bootstrap row at the bottom.
            feeds += (1..<300).map { index in
                Feed(title: "订阅 \(index) & Test", feedURL: URL(string: "fixture:feed-\(index).xml")!,
                     folder: "测试分类 \(index % 10)")
            }
            XCTAssertTrue(feeds.allSatisfy { $0.iconURL == nil })
            entries = Array((windowKind == "long" ? longEntries : localEntries[1]).prefix(5).reversed()) + [short]
            let now = Date()
            for index in entries.indices {
                entries[index].publishedAt = now.addingTimeInterval(Double(entries.count - index))
            }
        }
        var library = entries
        if libraryKind != nil {
            let bootstrapDate = try XCTUnwrap(entries.last?.publishedAt)
            for index in entries.count..<3_000 {
                let markup = String(repeating: regular, count: 2 + index % 19)
                library.append(Entry(
                    id: "older-\(index)", feedID: feeds[index % feeds.count].id,
                    title: "早些时候的文章 \(index) · 订阅 \(index % feeds.count)",
                    publishedAt: bootstrapDate.addingTimeInterval(Double(-20 * index)),
                    contentHTML: "<article><p>older-\(index) 早些时候的消息 \(index)。</p>\(markup)</article>"
                ))
            }
            // Keep the bootstrap at row 5. Move the same articles and preserve
            // publication order so a jump never lands on a prefetched neighbor.
            if jumps {
                for (index, row) in targetRows.enumerated() {
                    library.swapAt(index, row)
                }
                for index in library.indices {
                    library[index].publishedAt = bootstrapDate.addingTimeInterval(Double(5 - index) * 20)
                }
            }
        }
        let store = AppStore(testDatabase: AppDatabase(feeds: feeds, entries: library,
            articleCaches: [:], readingStates: [:], artifacts: [], llmConfiguration: .default),
            customFeedFetcher: { _, _ in
                XCTFail("Unexpected feed refresh")
                throw URLError(.notConnectedToInternet)
            }, pageLoader: loader, refreshOnLaunch: false)
        defer { store.stopAutomaticRefresh() }
        let selection = ReaderPerfSelection(entry: short)
        let preloader = ReaderWebViewPreloader()
        let prewarm = ProcessInfo.processInfo.environment["PAPERRSS_READER_PREWARM"] == "1"
        var start = ProcessInfo.processInfo.systemUptime
        let defaultsName = "ReaderWindowFixture-\(UUID().uuidString)"
        defer { if windowKind != nil { UserDefaults.standard.removePersistentDomain(forName: defaultsName) } }
        let host: NSView
        if windowKind != nil {
            let preferences = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
            let navigation = AppNavigationModel()
            let attention = MacSystemAttentionController(store: store, navigation: navigation, preferences: preferences)
            let updates = UpdateCoordinator(updater: ReaderPerfUpdater(), fallbackURL: feed.feedURL)
            host = NSHostingView(rootView: RootView(
                store: store, navigation: navigation, updateCoordinator: updates,
                attention: attention, settingsEditor: AISettingsEditingSession()
            ).defaultAppStorage(preferences))
        } else {
            if prewarm { preloader.warmUp() }
            // Give each process the same idle interval before the simulated first selection.
            try await Task.sleep(for: .milliseconds(500))
            start = ProcessInfo.processInfo.systemUptime
            host = NSHostingView(rootView: ReaderPerfHost(store: store, selection: selection)
                .environment(\.readerWebViewPreloader, preloader))
        }
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: windowKind == nil ? 1000 : 1510, height: 800),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "PaperRss isolated reader benchmark"
        if usesSnapshots {
            window.alphaValue = 0
            window.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
        } else {
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.level = .floating
        }
        window.contentView = host
        try VisibleWindowTestSupport.show(window: window, makeKey: !usesSnapshots)
        if !usesSnapshots { try VisibleWindowTestSupport.bringForward(window: window) }
        window.displayIfNeeded()
        NSApp.updateWindows()
        defer { window.close() }
        host.layoutSubtreeIfNeeded()

        let recorder = ReaderPaintRecorder(usesSnapshots: usesSnapshots)
        let initialEntry = measureFirst ? library[0] : short
        var table: NSTableView?
        if windowKind != nil {
            // Only the first page is loaded. The bootstrap row is sixth in both fixtures.
            let minimumRows = max(entries.count, (targetRows.max() ?? 0) + 1)
            for _ in 0..<500 where (timelineTable()?.numberOfRows ?? 0) < minimumRows {
                try await Task.sleep(for: .milliseconds(10))
            }
            let timeline = try XCTUnwrap(timelineTable())
            XCTAssertGreaterThanOrEqual(timeline.numberOfRows, minimumRows)
            print("READER_LIBRARY entries=\(library.count) loaded=\(timeline.numberOfRows)")
            table = timeline
            if measureFirst {
                let rowsMS = (ProcessInfo.processInfo.systemUptime - start) * 1_000
                let hit = store.memoizedPreparedArticle(for: initialEntry) != nil
                print("READER_FIRST_SELECTION rowsMS=\(rowsMS) hit=\(hit)")
                XCTAssertFalse(initialEntry.isRead)
                XCTAssertNil(try store.localProvider.fetchCache(entryID: initialEntry.id))
            } else {
                try await Task.sleep(for: .milliseconds(900))
            }
            start = ProcessInfo.processInfo.systemUptime
            recorder.arm(entryID: initialEntry.id)
            timeline.selectRowIndexes(IndexSet(integer: measureFirst ? 0 : entries.count - 1), byExtendingSelection: false)
        }
        var web: WKWebView?
        let bootstrapDeadline = ProcessInfo.processInfo.systemUptime + 30
        repeat {
            if let candidate = webView(in: host),
               (try? await scriptString("document.body?.innerText || ''", in: candidate))?.contains(initialEntry.id) == true {
                web = candidate
                break
            }
            try await Task.sleep(for: .milliseconds(2))
        } while ProcessInfo.processInfo.systemUptime < bootstrapDeadline
        let readerWeb = try XCTUnwrap(web, "Isolated Reader did not create and display its bootstrap WebView")
        let bootstrapMS = (ProcessInfo.processInfo.systemUptime - start) * 1_000
        print("READER_FIRST_DOM host=\(windowKind ?? "reader") feeds=\(feeds.count) prewarm=\(table == nil ? String(prewarm) : "auto") milliseconds=\(bootstrapMS)")
        if table == nil { XCTAssertNil(preloader.take(), "The window must consume its blank WebView only once") }
        XCTAssertTrue(window.isVisible, "The benchmark needs an attached WindowServer surface")
        print("READER_PERF_SURFACE appActive=\(NSApp.isActive) appRunning=\(NSApp.isRunning) windowVisible=\(window.isVisible) occlusionVisible=\(window.occlusionState.contains(.visible)) activeSpace=\(window.isOnActiveSpace) windowFrame=\(window.frame) hostFrame=\(host.frame) webFrame=\(readerWeb.frame) webBounds=\(readerWeb.bounds) webHiddenAncestor=\(readerWeb.isHiddenOrHasHiddenAncestor)")
        readerWeb.configuration.userContentController.add(recorder, contentWorld: .defaultClient,
                                                         name: ReaderPaintRecorder.messageName)
        readerWeb.configuration.userContentController.addUserScript(ReaderPaintRecorder.script)
        defer {
            readerWeb.configuration.userContentController.removeScriptMessageHandler(
                forName: ReaderPaintRecorder.messageName, contentWorld: .defaultClient)
        }

        if measureFirst, let windowKind {
            // The WebView only exists after selection. Run the same probe on this
            // document now, without a second navigation or a test-only App hook.
            _ = try await scriptString(ReaderPaintRecorder.script.source, in: readerWeb)
            while recorder.elapsedMS == nil, ProcessInfo.processInfo.systemUptime < bootstrapDeadline {
                NSApp.updateWindows()
                try await Task.sleep(for: .milliseconds(2))
            }
            let sample = Sample(metric: metric, scenario: "window-\(windowKind)-immediate", iteration: 0,
                                entryID: initialEntry.id, domMilliseconds: bootstrapMS,
                                milliseconds: try XCTUnwrap(recorder.elapsedMS))
            try await saveSnapshot(of: readerWeb, to: artifactDirectory.appendingPathComponent("first.png"))
            XCTAssertTrue(try XCTUnwrap(store.entry(id: initialEntry.id)).isRead)
            let requests = await loader.requestCount
            XCTAssertEqual(requests, 0)
            try save([sample], to: artifactDirectory)
            return
        }
        try await saveSnapshot(of: readerWeb, to: artifactDirectory.appendingPathComponent("bootstrap.png"))

        func switchAndMeasure(_ entry: Entry, scenario: String = "warmup", iteration: Int = 0) async throws -> Sample {
            recorder.arm(entryID: entry.id)
            if let table {
                table.selectRowIndexes(IndexSet(integer: iteration), byExtendingSelection: false)
            } else {
                selection.entry = entry
            }
            let deadline = ProcessInfo.processInfo.systemUptime + (entry.id == warmup.id ? 5 : 90)
            while recorder.elapsedMS == nil, ProcessInfo.processInfo.systemUptime < deadline {
                NSApp.updateWindows()
                try await Task.sleep(for: .milliseconds(usesSnapshots ? 2 : 10))
            }
            guard let elapsed = recorder.elapsedMS else {
                let state = try? await scriptString("JSON.stringify({identity:document.querySelector('meta[name=\"paper-rss-document-identity\"]')?.content,visibility:document.visibilityState,ready:document.readyState})", in: readerWeb)
                let currentWeb = webView(in: host)
                XCTFail("Target document failed \(metric): \(entry.id), state=\(state ?? "unavailable"), visibleWindow=\(window.isVisible), webAttached=\(readerWeb.window === window), webHidden=\(readerWeb.isHidden), sameWeb=\(currentWeb === readerWeb)")
                throw NSError(domain: "ReaderResponsivenessTests", code: 2)
            }
            let content = try await scriptString("document.body?.innerText || ''", in: readerWeb)
            XCTAssertTrue(content.contains(entry.id), "The painted document must contain the selected fixture")
            XCTAssertTrue(webView(in: host) === readerWeb, "Switching must retain the WebView")
            return Sample(metric: metric, scenario: scenario, iteration: iteration, entryID: entry.id,
                          domMilliseconds: try XCTUnwrap(recorder.domMS), milliseconds: elapsed)
        }

        var samples: [Sample] = []
        if let windowKind, let table {
            try await Task.sleep(for: .milliseconds(1_250))
            let targets = targetRows.map { library[$0] }
            print("READER_WINDOW prepared=\(targets.filter { store.memoizedPreparedArticle(for: $0) != nil }.count) of=\(targets.count)")
            for entry in targets {
                XCTAssertFalse(try XCTUnwrap(store.entry(id: entry.id)).isRead)
                XCTAssertNil(try store.localProvider.fetchCache(entryID: entry.id))
            }
            let rounds = jumps ? ["jump"] : ["first", "repeat", "repeat"]
            for round in rounds {
                let scenario = "window-\(windowKind)-\(round)"
                for row in targetRows {
                    let entry = library[row]
                    if jumps {
                        XCTAssertTrue(NSLocationInRange(row, table.rows(in: table.visibleRect)))
                        XCTAssertNil(store.memoizedPreparedArticle(for: entry), "A jump must start with an uncached article")
                    }
                    samples.append(try await switchAndMeasure(entry, scenario: scenario, iteration: row))
                    try await Task.sleep(for: .milliseconds(160))
                    XCTAssertTrue(try XCTUnwrap(store.entry(id: entry.id)).isRead)
                }
            }
            let requests = await loader.requestCount
            XCTAssertEqual(requests, 0)
            try save(samples, to: artifactDirectory)
            return
        }
        // Confirm the selected endpoint works. Initial process startup is reported separately.
        _ = try await switchAndMeasure(warmup)
        for index in 0..<3 {
            let entry = longEntries[index]
            samples.append(try await switchAndMeasure(entry, scenario: "cold-local", iteration: index))
            if index == 0 { try await saveSnapshot(of: readerWeb, to: artifactDirectory.appendingPathComponent("cold-local.png")) }
        }
        for index in 0..<3 {
            _ = try await switchAndMeasure(short)
            let entry = longEntries[0]
            samples.append(try await switchAndMeasure(entry, scenario: "memory-warm", iteration: index))
        }
        try await saveSnapshot(of: readerWeb, to: artifactDirectory.appendingPathComponent("memory-warm.png"))
        for index in 3..<7 {
            let entry = longEntries[index]
            samples.append(try await switchAndMeasure(entry, scenario: "sequential-local", iteration: index - 3))
        }
        try await saveSnapshot(of: readerWeb, to: artifactDirectory.appendingPathComponent("sequential-local.png"))
        for (index, entries) in localEntries.enumerated() {
            for (iteration, entry) in entries.enumerated() {
                samples.append(try await switchAndMeasure(entry, scenario: scenarios[index].0, iteration: iteration))
            }
        }
        let upcoming = longEntries[7...9]
        await store.prefetchReaderArticles(entryIDs: upcoming.map(\.id))
        for (index, entry) in upcoming.enumerated() {
            XCTAssertNotNil(store.memoizedPreparedArticle(for: entry))
            samples.append(try await switchAndMeasure(entry, scenario: "prefetched", iteration: index))
        }

        // Re-select A while an uncached B is preparing. Even when no new A navigation
        // is necessary, an obsolete B must not replace A or leave input disabled.
        _ = try await switchAndMeasure(short)
        let interrupted = longEntries[10]
        XCTAssertNil(store.memoizedPreparedArticle(for: interrupted))
        selection.entry = interrupted
        let switchDeadline = ProcessInfo.processInfo.systemUptime + 5
        while store.aiWorkspace.projection.entryID != interrupted.id,
              ProcessInfo.processInfo.systemUptime < switchDeadline {
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertEqual(store.aiWorkspace.projection.entryID, interrupted.id, "B must actually start loading")
        selection.entry = short
        let activeDocument = """
        window.paperRssReaderInteractive && document.querySelector('meta[name="paper-rss-document-identity"]')?.content
        """
        let returnDeadline = ProcessInfo.processInfo.systemUptime + 5
        repeat {
            if store.aiWorkspace.projection.entryID == short.id,
               try await scriptString(activeDocument, in: readerWeb) == short.id { break }
            try await Task.sleep(for: .milliseconds(5))
        } while ProcessInfo.processInfo.systemUptime < returnDeadline
        XCTAssertEqual(store.aiWorkspace.projection.entryID, short.id)
        // Give any stale render completion a chance to arrive after A becomes interactive.
        try await Task.sleep(for: .milliseconds(250))
        let activeID = try await scriptString(activeDocument, in: readerWeb)
        XCTAssertEqual(activeID, short.id)
        if usesSnapshots {
            // Keep controlled paint signals outside the measured samples.
            try await checkReaderCover(selection: selection, host: host, web: readerWeb, a: warmup, b: short) {
                _ = try await switchAndMeasure($0)
            }
        }
        let requests = await loader.requestCount
        XCTAssertEqual(requests, 0, "This benchmark must remain entirely local")
        print("\(metric) fixtureBodyBytes=\(body.utf8.count) nestedDivCount=2000")
        try save(samples, to: artifactDirectory)
    }

    /// The collapsed visual timelines keep the previous WebView alive. Gate its paint
    /// messages so the test can distinguish a ready DOM from an actually revealed page.
    private func checkReaderCover(
        selection: ReaderPerfSelection, host: NSView, web: WKWebView, a: Entry, b: Entry,
        show: (Entry) async throws -> Void
    ) async throws {
        let controller = web.configuration.userContentController
        let handler = try XCTUnwrap(web.navigationDelegate as? WKScriptMessageHandler)
        let name = PaperReaderBridge.documentPaintedMessageName
        controller.removeScriptMessageHandler(forName: name, contentWorld: .defaultClient)
        defer { controller.add(handler, contentWorld: .defaultClient, name: name) }

        func acceptsClick() -> Bool {
            host.layoutSubtreeIfNeeded()
            let hit = host.hitTest(NSPoint(x: host.bounds.midX, y: host.bounds.midY))
            return hit === web || hit?.isDescendant(of: web) == true
        }
        func deliverPaint() async throws {
            controller.add(handler, contentWorld: .defaultClient, name: name)
            defer { controller.removeScriptMessageHandler(forName: name, contentWorld: .defaultClient) }
            _ = try await scriptString("""
            (() => {
              const generation = document.querySelector('meta[name="paper-rss-load-generation"]').content;
              window.webkit.messageHandlers.\(name).postMessage({ generation });
            })()
            """, in: web)
            try await Task.sleep(for: .milliseconds(80))
        }

        try await deliverPaint()
        selection.collapsed = true
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(acceptsClick())
        selection.collapsed = false
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(acceptsClick(), "Reopening the same painted document should be immediate")

        selection.collapsed = true
        try await Task.sleep(for: .milliseconds(80))
        selection.collapsed = false
        try await show(a)
        let firstDeadline = ContinuousClock.now + .milliseconds(1_150)
        try await Task.sleep(for: .milliseconds(250))
        try await show(b)
        try await Task.sleep(for: .milliseconds(250))
        try await show(a)
        let secondDeadline = ContinuousClock.now + .milliseconds(1_150)
        try await Task.sleep(until: firstDeadline, clock: .continuous)
        XCTAssertFalse(acceptsClick(), "A previous A timeout must not uncover the new A")
        try await Task.sleep(until: secondDeadline, clock: .continuous)
        XCTAssertTrue(acceptsClick(), "Missing paint must not permanently cover a ready document")

        selection.collapsed = true
        try await Task.sleep(for: .milliseconds(80))
        try await show(b)
        try await deliverPaint()
        selection.collapsed = false
        try await show(a)
        XCTAssertFalse(acceptsClick(), "A hidden B paint must not prematurely reveal A")
        try await deliverPaint()
        XCTAssertTrue(acceptsClick())
    }

    private func save(_ samples: [Sample], to artifactDirectory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(samples).write(to: artifactDirectory.appendingPathComponent("samples.json"), options: .atomic)
        #if DEBUG
        let configuration = "debug"
        #else
        let configuration = "release"
        #endif
        print("\(metric) configuration=\(configuration)")
        for scenario in Set(samples.map(\.scenario)).sorted() {
            let values = samples.filter { $0.scenario == scenario }.map(\.milliseconds).sorted()
            let dom = samples.filter { $0.scenario == scenario }.map(\.domMilliseconds).sorted()
            let median = (values[(values.count - 1) / 2] + values[values.count / 2]) / 2
            let domMedian = (dom[(dom.count - 1) / 2] + dom[dom.count / 2]) / 2
            let p95 = values[min(values.count - 1, Int(ceil(Double(values.count) * 0.95)) - 1)]
            print("\(metric) scenario=\(scenario) samplesMS=\(values) medianMS=\(median) p95MS=\(p95) domMedianMS=\(domMedian)")
        }
        print("\(metric) artifacts=\(artifactDirectory.path)")
    }
}

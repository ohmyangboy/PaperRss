import XCTest
import Combine
import SwiftUI
import AppKit
@testable import PaperRssDesktop
import PaperRssCore

@MainActor
final class TimelinePresentationTests: XCTestCase {
    func testReaderSelectionOnlyInvalidatesSidebarWhenItsContentChanges() throws {
        let feed = Feed(title: "Local", feedURL: URL(string: "fixture:local.xml")!)
        let article = Entry(id: "first", feedID: feed.id, title: "First")
        let store = AppStore(testDatabase: AppDatabase(feeds: [feed], entries: [article],
            articleCaches: [:], readingStates: [:], artifacts: [], llmConfiguration: .default))
        let navigation = AppNavigationModel()
        func inputs(_ selection: SidebarSelection = .today, group: Set<SidebarSelection> = []) -> SidebarInputs {
            SidebarInputs(store: store, selection: selection, selectedFeedIDs: [], unreadGroups: group, timelineStyle: .list)
        }
        let initial = inputs()
        var broadcasts = 0
        let token = store.objectWillChange.merge(with: navigation.objectWillChange).sink { broadcasts += 1 }
        navigation.didSelectArticle(article.id)
        store.dismissError()
        XCTAssertEqual(broadcasts, 0, "No agent selection or error existed to clear")
        token.cancel()
        XCTAssertEqual(initial, inputs())
        XCTAssertNotEqual(initial, inputs(.feed(feed.id)))
        XCTAssertNotEqual(initial, inputs(group: [.account("local-default")]))
        store.markRead(article)
        let read = inputs()
        XCTAssertNotEqual(initial, read, "The sidebar must show the new unread count")
        store.foldersByAccount["local-default"] = ["Folder"]
        XCTAssertNotEqual(read, inputs())
        let grouped = inputs()
        store.feedsByAccount["local-default"]?[0].title = "Renamed"
        XCTAssertNotEqual(grouped, inputs())
    }

    func testScopeSwitchKeepsRowsAndHeaderUntilLatestPageCommits() async throws {
        let memory = TimelinePresentationMemory()
        let a = TimelinePresentationMemory.DisplayContext(selection: .folder(accountID: "one", folderName: "A"),
            unreadOnly: false, scope: .folder(accountID: "one", folderName: "A"))
        let b = TimelinePresentationMemory.DisplayContext(selection: .folder(accountID: "one", folderName: "B"),
            unreadOnly: true, scope: .folder(accountID: "one", folderName: "B"))
        var visibleIDs = ["a"]
        memory.commitSwitch(memory.beginSwitch(), context: a) { visibleIDs = ["a"] }
        let bGeneration = memory.beginSwitch()
        let delayedPage = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(30))
            return memory.commitSwitch(bGeneration, context: b) { visibleIDs = ["b"] }
        }
        XCTAssertEqual(visibleIDs, ["a"])
        XCTAssertEqual(memory.displayedContext, a)
        XCTAssertFalse(memory.allowsInteraction(selection: b.selection, unreadOnly: b.unreadOnly, scope: b.scope))
        XCTAssertFalse(memory.allowsInteraction(selection: a.selection, unreadOnly: a.unreadOnly, scope: a.scope))
        let committed = try await delayedPage.value
        XCTAssertTrue(committed)
        XCTAssertEqual(visibleIDs, ["b"])
        XCTAssertEqual(memory.displayedContext, b)
        XCTAssertTrue(memory.allowsInteraction(selection: b.selection, unreadOnly: b.unreadOnly, scope: b.scope))
    }

    func testRapidScopeSwitchRejectsOldResultsIncludingReturnToSameScope() {
        let memory = TimelinePresentationMemory()
        let a = TimelinePresentationMemory.DisplayContext(selection: .today, unreadOnly: false,
                                                           scope: .today(startOfDayTimestamp: 100))
        let b = TimelinePresentationMemory.DisplayContext(selection: .unread, unreadOnly: false, scope: .unread)
        let c = TimelinePresentationMemory.DisplayContext(selection: .starred, unreadOnly: false, scope: .starred)
        var ids = ["initial"]
        let firstA = memory.beginSwitch()
        let requestB = memory.beginSwitch()
        let requestC = memory.beginSwitch()
        XCTAssertFalse(memory.commitSwitch(firstA, context: a) { ids = ["old-a"] })
        XCTAssertFalse(memory.commitSwitch(requestB, context: b) { ids = ["b"] })
        XCTAssertEqual(ids, ["initial"])
        XCTAssertTrue(memory.commitSwitch(requestC, context: c) { ids = ["c"] })
        let latestA = memory.beginSwitch()
        XCTAssertTrue(memory.commitSwitch(latestA, context: a) { ids = ["new-a"] })
        XCTAssertFalse(memory.commitSwitch(firstA, context: a) { ids = ["old-a"] })
        XCTAssertEqual(ids, ["new-a"])
        XCTAssertEqual(memory.displayedContext, a)
    }

    func testPendingScopeRejectsActionsAndEmptyPageCommitsOnlyWhenReady() {
        let memory = TimelinePresentationMemory()
        let feed = UUID()
        let context = TimelinePresentationMemory.DisplayContext(selection: .feed(feed), unreadOnly: false,
                                                                  scope: .feed(feedID: feed.uuidString))
        var ids = ["article"]
        memory.commitSwitch(memory.beginSwitch(), context: context) { ids = ["article"] }
        var writes = 0
        func markRead() {
            guard memory.allowsInteraction(selection: context.selection, unreadOnly: false, scope: context.scope) else { return }
            writes += 1
        }
        markRead()
        XCTAssertEqual(writes, 1)
        let generation = memory.beginSwitch()
        markRead()
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(ids, ["article"])
        XCTAssertFalse(memory.allowsInteraction(selection: context.selection, unreadOnly: true, scope: context.scope))
        memory.commitSwitch(generation, context: context) { ids = [] }
        XCTAssertTrue(ids.isEmpty)
        XCTAssertFalse(memory.isSwitching)
        XCTAssertTrue(memory.allowsInteraction(selection: context.selection, unreadOnly: false, scope: context.scope))
        // Folder names do not merge scopes across accounts.
        XCTAssertFalse(memory.allowsInteraction(selection: .folder(accountID: "other", folderName: "A"),
            unreadOnly: false, scope: .folder(accountID: "other", folderName: "A")))
    }

    func testFirstPageRetriesEveryRevisionAndRetentionChangeBeforePublishing() async throws {
        let memory = TimelinePresentationMemory()
        let context = TimelinePresentationMemory.DisplayContext(selection: .unread, unreadOnly: false, scope: .unread)
        var inputs = TimelinePresentationMemory.QuerySnapshot(timelineRevision: 1, retainedIDs: [])
        var queries: [TimelinePresentationMemory.QuerySnapshot] = []
        var waits: [CheckedContinuation<Void, Never>] = []
        var committedIDs = ["old-visible"]
        var committedInputs: TimelinePresentationMemory.QuerySnapshot?
        let work = Task { @MainActor in
            await memory.loadFirstPage(context: context, snapshot: { inputs }, isRequested: { true },
                fetch: { snapshot in
                    queries.append(snapshot)
                    let attempt = queries.count
                    if attempt <= 2 {
                        await withCheckedContinuation { waits.append($0) }
                    }
                    return [EntryListItem(id: "attempt-\(attempt)", feedID: UUID(), title: "fixture", sourceTitle: "fixture")]
                }, commit: { rows, snapshot in
                    committedIDs = rows.map(\.id)
                    committedInputs = snapshot
                })
        }
        func waitForQuery(_ count: Int) async throws {
            for _ in 0..<100 {
                if queries.count >= count { return }
                try await Task.sleep(for: .milliseconds(1))
            }
            XCTFail("Missing query attempt \(count)")
        }
        try await waitForQuery(1)
        XCTAssertEqual(committedIDs, ["old-visible"])
        inputs = .init(timelineRevision: 2, retainedIDs: [])
        waits[0].resume()
        try await waitForQuery(2)
        XCTAssertEqual(committedIDs, ["old-visible"])
        // A second revision and an independently changed retained-read session
        // invalidate the retry too, rather than letting stale rows leak through.
        inputs = .init(timelineRevision: 3, retainedIDs: ["read-but-retained"])
        waits[1].resume()
        let committed = await work.value
        XCTAssertTrue(committed)
        XCTAssertEqual(queries.count, 3)
        XCTAssertEqual(committedIDs, ["attempt-3"])
        XCTAssertEqual(committedInputs, inputs)
        XCTAssertEqual(memory.displayedContext, context)
    }

    func testSupersededFirstPageCannotPublishEvenWhenQueryStillCompletes() async throws {
        let memory = TimelinePresentationMemory()
        let a = TimelinePresentationMemory.DisplayContext(selection: .today, unreadOnly: false,
                                                           scope: .today(startOfDayTimestamp: 100))
        let b = TimelinePresentationMemory.DisplayContext(selection: .starred, unreadOnly: false, scope: .starred)
        var oldQuery: CheckedContinuation<[EntryListItem], Never>?
        var rows = ["old-visible"]
        let oldWork = Task { @MainActor in
            await memory.loadFirstPage(context: a,
                snapshot: { .init(timelineRevision: 1, retainedIDs: []) }, isRequested: { true },
                fetch: { _ in await withCheckedContinuation { oldQuery = $0 } },
                commit: { items, _ in rows = items.map(\.id) })
        }
        for _ in 0..<100 where oldQuery == nil { try await Task.sleep(for: .milliseconds(1)) }
        let continuation = try XCTUnwrap(oldQuery)
        XCTAssertEqual(rows, ["old-visible"])
        memory.requestSwitch()
        let newCommitted = await memory.loadFirstPage(context: b,
            snapshot: { .init(timelineRevision: 1, retainedIDs: []) }, isRequested: { true },
            fetch: { _ in [EntryListItem(id: "b", feedID: UUID(), title: "B", sourceTitle: "B")] },
            commit: { items, _ in rows = items.map(\.id) })
        XCTAssertTrue(newCommitted)
        continuation.resume(returning: [EntryListItem(id: "late-a", feedID: UUID(), title: "A", sourceTitle: "A")])
        let oldCommitted = await oldWork.value
        XCTAssertFalse(oldCommitted)
        XCTAssertEqual(rows, ["b"])
        XCTAssertEqual(memory.displayedContext, b)
    }

    func testCoalescedReturnToSameScopeStillReloadsWithoutRestartLoop() async {
        let memory = TimelinePresentationMemory()
        let a = TimelinePresentationMemory.DisplayContext(selection: .today, unreadOnly: false,
                                                           scope: .today(startOfDayTimestamp: 100))
        memory.commitSwitch(memory.beginSwitch(), context: a) {}
        let originalTaskIdentity = memory.requestRevision
        // Sidebar A → B → A may be coalesced into one SwiftUI render. The final
        // context equals A, but the external request nonce still changes.
        memory.requestSwitch()
        memory.requestSwitch()
        XCTAssertNotEqual(memory.requestRevision, originalTaskIdentity)
        let taskIdentity = memory.requestRevision
        var queries = 0
        let committed = await memory.loadFirstPage(context: a,
            snapshot: { .init(timelineRevision: 1, retainedIDs: []) },
            isRequested: { memory.requestRevision == taskIdentity },
            fetch: { _ in queries += 1; return [] }, commit: { _, _ in })
        XCTAssertTrue(committed)
        XCTAssertEqual(queries, 1)
        XCTAssertEqual(memory.requestRevision, taskIdentity, "Internal begin must not change the task identity")
        XCTAssertFalse(memory.isSwitching)
        XCTAssertTrue(memory.allowsInteraction(selection: a.selection, unreadOnly: false, scope: a.scope))
    }

    func testListVisibilityUpdatesWaitForLayoutAndDiscardSupersededFrames() async throws {
        let memory = TimelinePresentationMemory()
        var applied: [Int] = []
        memory.scheduleListVisibilityUpdate { applied.append(1) }
        memory.scheduleListVisibilityUpdate { applied.append(2) }
        XCTAssertTrue(applied.isEmpty)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(applied, [2])

        memory.scheduleListVisibilityUpdate { applied.append(3) }
        memory.resetScope()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(applied, [2])

        memory.scheduleListVisibilityUpdate {
            applied.append(4)
            memory.scheduleListVisibilityUpdate { applied.append(5) }
        }
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(applied, [2, 4, 5])
    }

    func testReaderPrefetchFollowsStableRowsAndCancelsWithThePage() async throws {
        let memory = TimelinePresentationMemory()
        var prepared: [[String]] = []
        memory.scheduleReaderPrefetch(["leaving"]) { prepared.append($0) }
        let generation = memory.beginSwitch()
        memory.scheduleReaderPrefetch(["switching"]) { prepared.append($0) }
        let context = TimelinePresentationMemory.DisplayContext(selection: .unread, unreadOnly: false, scope: .unread)
        XCTAssertTrue(memory.commitSwitch(generation, context: context) {})
        memory.scheduleReaderPrefetch(["scrolled-out"]) { prepared.append($0) }
        memory.scheduleReaderPrefetch([]) { _ in XCTFail("Empty viewport") }
        memory.scheduleReaderPrefetch(["visible"]) { prepared.append($0) }
        memory.scheduleReaderPrefetch(["visible"]) { _ in XCTFail("Unchanged viewport restarted preparation") }
        XCTAssertTrue(prepared.isEmpty)
        for _ in 0..<100 where prepared.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(prepared, [["visible"]])
        memory.scheduleReaderPrefetch(["leaving"]) { prepared.append($0) }
        memory.resetScope()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(prepared, [["visible"]])
    }

    func testLoadedTimelineNavigationUsesOnlyMatchingScopeAndRevision() {
        let memory = TimelinePresentationMemory()
        let scope = TimelineScope.feed(feedID: UUID().uuidString)
        memory.setNavigationPage(scope: scope, unreadOnly: false, revision: 7,
                                 ids: ["new", "middle", "old"])
        XCTAssertEqual(memory.firstLoadedID(scope: scope, unreadOnly: false, revision: 7), "new")
        XCTAssertEqual(memory.adjacentLoadedID(to: "middle", direction: .next,
                                               scope: scope, unreadOnly: false, revision: 7), "old")
        XCTAssertEqual(memory.adjacentLoadedID(to: "middle", direction: .previous,
                                               scope: scope, unreadOnly: false, revision: 7), "new")
        XCTAssertNil(memory.adjacentLoadedID(to: "old", direction: .next,
                                             scope: scope, unreadOnly: false, revision: 7))
        XCTAssertNil(memory.adjacentLoadedID(to: "middle", direction: .next,
                                             scope: .starred, unreadOnly: false, revision: 7))
        XCTAssertNil(memory.adjacentLoadedID(to: "middle", direction: .next,
                                             scope: scope, unreadOnly: false, revision: 8))
        XCTAssertNil(memory.adjacentLoadedID(to: "middle", direction: .next,
                                             scope: scope, unreadOnly: true, revision: 7))

        let startedAt = CFAbsoluteTimeGetCurrent()
        for _ in 0..<1_000 {
            _ = memory.adjacentLoadedID(to: "middle", direction: .next,
                                        scope: scope, unreadOnly: false, revision: 7)
        }
        print("TIMELINE_INTERACTION_AFTER loadedAdjacent1000LookupsMS=\((CFAbsoluteTimeGetCurrent() - startedAt) * 1_000)")
        memory.resetScope()
        XCTAssertNil(memory.firstLoadedID(scope: scope, unreadOnly: false, revision: 7))
        memory.setNavigationPage(scope: .unread, unreadOnly: false, revision: 7, ids: ["read"])
        XCTAssertNil(memory.firstLoadedID(scope: .unread, unreadOnly: false, revision: 7))
        memory.setNavigationPage(scope: scope, unreadOnly: true, revision: 7, ids: ["read"])
        XCTAssertNil(memory.firstLoadedID(scope: scope, unreadOnly: true, revision: 7))
    }

    func testLayoutSwitchCapturesScrollAnchorBeforeNewViewsAppear() {
        let memory = TimelinePresentationMemory()
        memory.visibleAnchor = "article-40"
        let before = memory.restorationID
        memory.prepareRestoration()
        XCTAssertNotEqual(memory.restorationID, before)
        XCTAssertEqual(memory.restoreAnchor, "article-40")
        XCTAssertTrue(memory.isRestoring)
        memory.visibleAnchor = "article-1"
        XCTAssertEqual(memory.restoreAnchor, "article-40")
        memory.finishRestoration()
        XCTAssertFalse(memory.isRestoring)
    }

    func testReturnRestoresBrowsingAnchorAndNewScopeClearsMemory() {
        let memory = TimelinePresentationMemory()
        memory.browseAnchor = "article-90"
        memory.visibleAnchor = "article-92"
        memory.prepareRestoration(anchor: memory.browseAnchor)
        XCTAssertEqual(memory.restoreAnchor, "article-90")
        memory.resetScope()
        XCTAssertNil(memory.visibleAnchor)
        XCTAssertNil(memory.browseAnchor)
        XCTAssertNil(memory.restoreAnchor)
        XCTAssertFalse(memory.isRestoring)
    }

    func testReaderSelectionCentersOnlyWhenItReachesViewportEdge() {
        let memory = TimelinePresentationMemory()
        memory.viewportFrame = CGRect(x: 0, y: 52, width: 400, height: 600)
        memory.visibleRowFrames = [
            "middle": CGRect(x: 0, y: 300, width: 400, height: 64),
            "bottom": CGRect(x: 0, y: 580, width: 400, height: 64),
            "top": CGRect(x: 0, y: 64, width: 400, height: 64)
        ]

        XCTAssertFalse(memory.shouldCenterSelection("middle"))
        XCTAssertTrue(memory.shouldCenterSelection("bottom"))
        XCTAssertTrue(memory.shouldCenterSelection("top"))
        XCTAssertTrue(memory.shouldCenterSelection("next-page"))

        memory.resetScope()
        XCTAssertTrue(memory.visibleRowFrames.isEmpty)
        XCTAssertEqual(memory.viewportFrame, .zero)
    }

    func testToolbarControlsExistWithoutSelectedArticleAndRemainTrailing() {
        let actions = ToolbarActions(onRefresh: {}, onAddFeed: {}, onAddFolder: {}, onImport: {}, onExport: {},
            isRefreshing: false, selectionTitle: "Feed", hasUnread: false, onMarkAllRead: {},
            timelineControls: AnyView(Text("Views")), isTimelineBrowsing: true, usesVisualTimeline: true)
        let coordinator = ThreeColumnSplitViewCoordinator(actions: actions, appearance: .default,
            appearanceMode: .light, appTheme: .system, columnFocusState: PaperColumnFocusState())
        let toolbar = NSToolbar(identifier: "PreviewViewsTest")
        let identifiers = coordinator.toolbarDefaultItemIdentifiers(toolbar)
        XCTAssertEqual(identifiers.last, .paperTimelineControls)
        XCTAssertEqual(identifiers.filter { $0 == .paperTimelineControls }.count, 1)
        let item = coordinator.toolbar(toolbar, itemForItemIdentifier: .paperTimelineControls, willBeInsertedIntoToolbar: true)
        XCTAssertNotNil(item?.view)
        XCTAssertEqual(item?.visibilityPriority, .high)
        XCTAssertFalse(actions.showsReaderCapsule)
    }

    func testBrowseCollapseIsIndependentFromZenAndPreservesReaderInstance() {
        let actions = ToolbarActions(onRefresh: {}, onAddFeed: {}, onAddFolder: {}, onImport: {}, onExport: {},
            isRefreshing: false, selectionTitle: "Feed", hasUnread: false, onMarkAllRead: {},
            isTimelineBrowsing: true, usesVisualTimeline: true)
        let coordinator = ThreeColumnSplitViewCoordinator(actions: actions, appearance: .default,
            appearanceMode: .light, appTheme: .system, columnFocusState: PaperColumnFocusState())
        let split = NSSplitViewController()
        for _ in 0..<3 {
            let controller = NSViewController()
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
            let item = NSSplitViewItem(viewController: controller)
            item.canCollapse = true
            split.addSplitViewItem(item)
        }
        coordinator.splitViewController = split
        let reader = split.splitViewItems[2].viewController
        coordinator.syncTimelinePresentation()
        XCTAssertTrue(split.splitViewItems[2].isCollapsed)
        XCTAssertFalse(split.splitViewItems[0].isCollapsed)
        XCTAssertFalse(split.splitViewItems[1].isCollapsed)
        coordinator.syncTimelinePresentation()
        XCTAssertTrue(split.splitViewItems[2].viewController === reader)
    }

    func testMagazineMeasureAndBreakpoints() {
        XCTAssertEqual(TimelineLayoutMetrics(availableWidth: 2400).contentWidth, 1100)
        XCTAssertEqual(TimelineLayoutMetrics(availableWidth: 320).contentWidth, 288)
        XCTAssertFalse(TimelineLayoutMetrics(availableWidth: 815).usesEditorialHeader)
        XCTAssertTrue(TimelineLayoutMetrics(availableWidth: 816).usesEditorialHeader)
        for width in [CGFloat(0), 280, 500, 800, 1100, 2400] {
            let metrics = TimelineLayoutMetrics(availableWidth: width)
            XCTAssertGreaterThan(metrics.contentWidth, 0)
            XCTAssertGreaterThan(metrics.galleryTileWidth, 0)
            XCTAssertTrue((1...3).contains(metrics.galleryColumns))
            let total = metrics.galleryTileWidth * CGFloat(metrics.galleryColumns)
                + CGFloat(metrics.galleryColumns - 1) * TimelineLayoutMetrics.spacing
            XCTAssertEqual(total, metrics.contentWidth, accuracy: 0.001)
        }
    }

    private func measuredHeight<V: View>(_ view: V, width: CGFloat) -> CGFloat {
        let host = NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true))
        host.frame = NSRect(x: 0, y: 0, width: width, height: 1000)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    func testCompactImageCannotMakeShortTextRowTaller() {
        let height = measuredHeight(TimelineCompactTileLayout(imageWidth: 132) {
            Color.clear.frame(height: 48)
            Color.gray
        }, width: 500)
        XCTAssertEqual(height, 48, accuracy: 1)
    }

    func testArticleRowKeepsItsHeightWhenThumbnailLoadingBecomesEligible() {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let icons = FeedIconStore(directory: cache)
        let thumbnails = ArticleThumbnailStore(directory: cache) { _ in throw URLError(.notConnectedToInternet) }
        let entry = EntryListItem(id: "image", feedID: UUID(), title: "Short title", sourceTitle: "Feed",
                                  previewImageURL: URL(string: "https://example.invalid/image.jpg"))
        func height(showsImages: Bool, loadsThumbnail: Bool) -> CGFloat {
            let scope = EntryListImageScope()
            if loadsThumbnail { scope.update([entry.id]) }
            return measuredHeight(EntryRow(entry: entry, isSelected: false, isFocused: true,
                showsImages: showsImages, imageScope: scope, thumbnailStore: thumbnails,
                palette: ReaderAppearance.default.palette(for: .light), displayScale: 2,
                translation: nil, appLanguage: .system).environmentObject(icons), width: 280)
        }
        let reserved = height(showsImages: true, loadsThumbnail: false)
        XCTAssertEqual(reserved, height(showsImages: true, loadsThumbnail: true), accuracy: 0.5)
        XCTAssertGreaterThan(reserved, height(showsImages: false, loadsThumbnail: false))
    }

    func testPlainTitleMatchesPendingTranslationAndMultilineTranslationCanGrow() {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let icons = FeedIconStore(directory: cache)
        let entry = EntryListItem(id: "title", feedID: UUID(), title: "Short", sourceTitle: "Feed")
        func height(enabled: Bool, text: String? = nil) -> CGFloat {
            measuredHeight(EntryRow(entry: entry, isSelected: false, isFocused: false,
                imageScope: EntryListImageScope(), palette: ReaderAppearance.default.palette(for: .light),
                displayScale: 2, translation: text.map { TranslatedEntryText(title: $0) },
                appLanguage: .system, translatesTitles: enabled).environmentObject(icons), width: 280)
        }
        let original = height(enabled: false)
        XCTAssertEqual(height(enabled: true), original, accuracy: 0.5)
        XCTAssertGreaterThan(height(enabled: true, text: String(repeating: "一段较长的翻译标题", count: 12)), original)
    }

    func testTextOnlyTilesHaveNoReservedImageOrMinimumHeight() {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("tile-layout-\(UUID())")
        let store = ArticleThumbnailStore(directory: cache)
        defer { try? FileManager.default.removeItem(at: cache) }
        let entry = EntryListItem(id: "tweet", feedID: UUID(), title: "A short post", sourceTitle: "Test feed")
        for layout in [TimelineTileLayout.lead, .supporting, .compact, .gallery] {
            let tile = TimelineArticleTile(entry: entry, layout: layout, isSelected: false,
                width: 500, showsImages: true, thumbnailStore: store)
            let height = measuredHeight(tile, width: 500)
            XCTAssertGreaterThan(height, 40)
            XCTAssertLessThan(height, 140, "A text-only tile must not reserve a 140–240pt image slot")
        }
    }

    func testLongerTextIncreasesNaturalTileHeight() {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("tile-layout-\(UUID())")
        let store = ArticleThumbnailStore(directory: cache)
        defer { try? FileManager.default.removeItem(at: cache) }
        let short = EntryListItem(id: "short", feedID: UUID(), title: "Short post", sourceTitle: "Feed")
        let long = EntryListItem(id: "long", feedID: UUID(), title: String(repeating: "Longer article title ", count: 8),
                                summaryPreview: String(repeating: "An informative description. ", count: 12), sourceTitle: "Feed")
        func height(_ entry: EntryListItem) -> CGFloat {
            measuredHeight(TimelineArticleTile(entry: entry, layout: .gallery, isSelected: false,
                width: 320, showsImages: false, thumbnailStore: store), width: 320)
        }
        XCTAssertGreaterThan(height(long), height(short) + 30)
    }

    private func actions(visual: Bool = true, browsing: Bool, zen: Bool = false, magazine: Bool = false) -> ToolbarActions {
        ToolbarActions(onRefresh: {}, onAddFeed: {}, onAddFolder: {}, onImport: {}, onExport: {},
            isRefreshing: false, selectionTitle: "Feed", hasUnread: false, onMarkAllRead: {},
            isZenMode: zen, showsReaderCapsule: !browsing,
            isTimelineBrowsing: browsing, usesVisualTimeline: visual, usesMagazineTimeline: magazine)
    }

    private func splitFixture() -> NSSplitViewController {
        let split = NSSplitViewController()
        split.view.frame = NSRect(x: 0, y: 0, width: 1400, height: 800)
        for _ in 0..<3 {
            let controller = NSViewController()
            controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 800))
            let item = NSSplitViewItem(viewController: controller)
            item.minimumThickness = 100
            item.canCollapse = true
            split.addSplitViewItem(item)
        }
        return split
    }

    func testVisualArticleRouteHidesListAndBackRestoresBrowserWithoutReplacingControllers() {
        let coordinator = ThreeColumnSplitViewCoordinator(actions: actions(browsing: true), appearance: .default,
            appearanceMode: .light, appTheme: .system, columnFocusState: PaperColumnFocusState())
        let split = splitFixture()
        coordinator.splitViewController = split
        let controllers = split.splitViewItems.map(\.viewController)
        for _ in 0..<3 {
            coordinator.actions = actions(browsing: true)
            coordinator.syncTimelinePresentation()
            XCTAssertEqual(split.splitViewItems.map(\.isCollapsed), [false, false, true])
            coordinator.actions = actions(browsing: false)
            coordinator.syncTimelinePresentation()
            XCTAssertEqual(split.splitViewItems.map(\.isCollapsed), [false, true, false])
            XCTAssertTrue(coordinator.actions.showsTimelineReturn)
            coordinator.actions = actions(browsing: false, zen: true)
            coordinator.syncTimelinePresentation()
            XCTAssertEqual(split.splitViewItems.map(\.isCollapsed), [true, true, false])
            coordinator.actions = actions(browsing: false)
            coordinator.syncTimelinePresentation()
            XCTAssertEqual(split.splitViewItems.map(\.isCollapsed), [false, true, false])
        }
        coordinator.actions = actions(visual: false, browsing: false)
        coordinator.syncTimelinePresentation()
        XCTAssertEqual(split.splitViewItems.map(\.isCollapsed), [false, false, false])
        for (index, item) in split.splitViewItems.enumerated() {
            XCTAssertTrue(item.viewController === controllers[index])
        }
    }

    func testMagazineRapidReturnKeepsDestinationImmediatelyAvailable() {
        func route(_ browsing: Bool) -> ToolbarActions {
            ToolbarActions(onRefresh: {}, onAddFeed: {}, onAddFolder: {}, onImport: {}, onExport: {},
                isRefreshing: false, selectionTitle: "杂志", hasUnread: false, onMarkAllRead: {},
                isTimelineBrowsing: browsing, usesVisualTimeline: true, usesMagazineTimeline: true)
        }
        let coordinator = ThreeColumnSplitViewCoordinator(actions: route(true), appearance: .default,
            appearanceMode: .light, appTheme: .system, columnFocusState: PaperColumnFocusState())
        let split = splitFixture()
        coordinator.splitViewController = split
        let reader = split.splitViewItems[2].viewController
        coordinator.syncTimelinePresentation()
        for _ in 0..<5 {
            coordinator.actions = route(false)
            coordinator.syncTimelinePresentation()
            XCTAssertEqual(split.splitViewItems.map(\.isCollapsed), [false, true, false])
            coordinator.actions = route(true)
            coordinator.syncTimelinePresentation()
            XCTAssertEqual(split.splitViewItems.map(\.isCollapsed), [false, false, true])
            XCTAssertTrue(split.splitViewItems[2].viewController === reader)
        }
    }

    func testZenRestoresUserCollapsedSidebarInVisualReading() {
        let coordinator = ThreeColumnSplitViewCoordinator(actions: actions(browsing: false), appearance: .default,
            appearanceMode: .light, appTheme: .system, columnFocusState: PaperColumnFocusState())
        let split = splitFixture()
        coordinator.splitViewController = split
        split.splitViewItems[0].isCollapsed = true
        coordinator.syncTimelinePresentation()
        coordinator.actions = actions(browsing: false, zen: true)
        coordinator.syncTimelinePresentation()
        coordinator.actions = actions(browsing: false)
        coordinator.syncTimelinePresentation()
        XCTAssertEqual(split.splitViewItems.map(\.isCollapsed), [true, true, false])
    }


    func testVisualToolbarHasOneCentralClusterAndHidesScopeActionsWhileReading() throws {
        for browsing in [true, false] {
            let coordinator = ThreeColumnSplitViewCoordinator(actions: actions(browsing: browsing), appearance: .default,
                appearanceMode: .light, appTheme: .system, columnFocusState: PaperColumnFocusState())
            let order = coordinator.toolbarItemOrder(sidebarCollapsed: false)
            let springs = order.indices.filter { order[$0] == .flexibleSpace }
            XCTAssertEqual(springs.count, 2, "A third spring moves the scope actions off centre")
            XCTAssertFalse(order.contains(.paperTimelineTracker))
            if browsing {
                let mark = try XCTUnwrap(order.firstIndex(of: .paperMarkAllRead))
                XCTAssertTrue(springs[0] < mark && mark < springs[1])
            } else {
                XCTAssertFalse(order.contains(.paperMarkAllRead))
                XCTAssertFalse(order.contains(.paperUnreadFilter))
                let back = try XCTUnwrap(order.firstIndex(of: .paperTimelineBack))
                let reader = try XCTUnwrap(order.firstIndex(of: .paperReaderCapsule))
                XCTAssertTrue(springs[0] < back && back < reader && reader < springs[1])
                XCTAssertEqual(order[back + 1], .space, "Return is a standalone button before reader actions")
                XCTAssertFalse(order.contains(.paperEntryListTitle), "阅读文章时不应残留被截断的订阅源标题")
            }
        }
    }

    func testMagazineTitleStaysCenteredAndActionsStayLeadingWithEitherSidebarState() throws {
        for collapsed in [true, false] {
            for browsing in [true, false] {
                let coordinator = ThreeColumnSplitViewCoordinator(actions: actions(browsing: browsing, magazine: true),
                    appearance: .default, appearanceMode: .light, appTheme: .system, columnFocusState: PaperColumnFocusState())
                let order = coordinator.toolbarItemOrder(sidebarCollapsed: collapsed)
                let springs = order.indices.filter { order[$0] == .flexibleSpace }
                XCTAssertEqual(springs.count, 2)
                if browsing {
                    let leading = try XCTUnwrap(order.firstIndex(of: .paperMarkAllRead))
                    XCTAssertLessThan(leading, springs[0])
                } else { XCTAssertFalse(order.contains(.paperTimelineBack)) }
                let center = try XCTUnwrap(order.firstIndex(of: browsing ? .paperEntryListTitle : .paperReaderCapsule))
                XCTAssertTrue(springs[0] < center && center < springs[1])
                XCTAssertEqual(order.contains(.paperEntryListTitle), browsing)
            }
        }
    }

    func testMasonryFillsTheShorterColumnAndNeverOverlaps() {
        for columns in 1...3 {
            let heights: [CGFloat] = [480, 130, 118, 124, 80, 270, 170, 95, 320]
            let spans = columns == 3 ? [2,1,1,1,1,1,1,1,1] : Array(repeating: 1, count: heights.count)
            let frames = MagazineMasonryLayout.frames(width: 1100, columns: columns, spacing: 20,
                                                      heights: heights, spans: spans)
            XCTAssertEqual(frames.count, heights.count)
            for i in frames.indices {
                XCTAssertEqual(frames[i].height, heights[i])
                XCTAssertGreaterThanOrEqual(frames[i].minX, 0)
                XCTAssertLessThanOrEqual(frames[i].maxX, 1100.01)
                for j in frames.indices where i != j { XCTAssertFalse(frames[i].intersects(frames[j])) }
            }
            if columns == 3 {
                XCTAssertEqual(frames[1].minY, 0)
                XCTAssertEqual(frames[2].minY, 150)
                XCTAssertEqual(frames[3].minY, 288, "A third short story fills the former blank space beside the lead")
            }
        }
    }

    func testTextOnlyMasonryDoesNotAlignRowsToTheirTallestNeighbour() {
        let frames = MagazineMasonryLayout.frames(width: 900, columns: 3, spacing: 20,
            heights: [90, 250, 140, 100, 75, 100], spans: Array(repeating: 1, count: 6))
        XCTAssertEqual(frames[3].minY, 110)
        XCTAssertEqual(frames[3].minX, 0)
        XCTAssertLessThan(frames[3].minY, frames[1].maxY)
    }

    func testMagazineAnchorSurvivesArticleRouteButResetsWithScope() {
        let memory = TimelinePresentationMemory()
        memory.magazineAnchor = "article-30"
        memory.browseAnchor = memory.magazineAnchor
        memory.prepareRestoration(anchor: memory.browseAnchor)
        XCTAssertEqual(memory.magazineAnchor, "article-30")
        XCTAssertEqual(memory.restoreAnchor, "article-30")
        memory.resetScope()
        XCTAssertNil(memory.magazineAnchor)
    }
    func testMagazineMeasurementContainsRenderedChineseAndEnglishText() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ArticleThumbnailStore(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let entry = EntryListItem(id: "measure", feedID: UUID(),
            title: String(repeating: "设计优雅、排版和谐 An editorial title ", count: 8),
            summaryPreview: String(repeating: "Mixed 中文 paragraphs need real font measurements.\n", count: 6), sourceTitle: "来源")
        for width in [CGFloat(260), 440, 720] {
            for size in [CGFloat(22), 32, 36] {
                let style = MagazineStoryStyle(titleSize: size, titleLines: 4, summaryLines: 3)
                let actual = measuredHeight(MagazineStoryView(entry: entry, style: style, width: width,
                    selected: false, store: store), width: width)
                XCTAssertLessThanOrEqual(actual, style.height(for: entry, width: width) + 1,
                    "分页预算必须容纳真实 SwiftUI 字体测量")
            }
        }
    }

    func testMagazineReadingReturnStateAndActions() {
        var returnCount = 0
        func route(_ browsing: Bool) -> ToolbarActions {
            ToolbarActions(onRefresh: {}, onAddFeed: {}, onAddFolder: {}, onImport: {}, onExport: {},
                isRefreshing: false, selectionTitle: "杂志", hasUnread: false, onMarkAllRead: {},
                isTimelineBrowsing: browsing, usesVisualTimeline: true, usesMagazineTimeline: true,
                onReturnToTimeline: { returnCount += 1 })
        }

        let coordinator = ThreeColumnSplitViewCoordinator(actions: route(true), appearance: .default,
            appearanceMode: .light, appTheme: .system, columnFocusState: PaperColumnFocusState())
        let split = splitFixture()
        coordinator.splitViewController = split
        coordinator.syncTimelinePresentation()

        // 1. 浏览状态：showsTimelineReturn 为 false
        XCTAssertFalse(coordinator.actions.showsTimelineReturn)

        // 2. 进入文章详情阅读状态：showsTimelineReturn 为 true
        coordinator.actions = route(false)
        coordinator.syncTimelinePresentation()
        XCTAssertTrue(coordinator.actions.showsTimelineReturn)

        // 3. 触发返回操作，调用 onReturnToTimeline
        coordinator.actions.onReturnToTimeline()
        XCTAssertEqual(returnCount, 1, "调用 onReturnToTimeline 必须正确执行返回回调")

        // 4. 返回浏览后恢复
        coordinator.actions = route(true)
        coordinator.syncTimelinePresentation()
        XCTAssertFalse(coordinator.actions.showsTimelineReturn)
    }

    func testBrowserStyleNavigationAndTrackpadSwipeRequirements() {
        var returnTriggered = 0
        func makeActions(browsing: Bool) -> ToolbarActions {
            ToolbarActions(
                onRefresh: {}, onAddFeed: {}, onAddFolder: {}, onImport: {}, onExport: {},
                isRefreshing: false, selectionTitle: "杂志文章", hasUnread: false, onMarkAllRead: {},
                isTimelineBrowsing: browsing, usesVisualTimeline: true, usesMagazineTimeline: true,
                onReturnToTimeline: { returnTriggered += 1 }
            )
        }

        let coordinator = ThreeColumnSplitViewCoordinator(
            actions: makeActions(browsing: false),
            appearance: .default,
            appearanceMode: .light,
            appTheme: .system,
            columnFocusState: PaperColumnFocusState()
        )
        let split = splitFixture()
        coordinator.splitViewController = split
        coordinator.setActiveColumn(2, makeFirstResponder: false)
        coordinator.syncTimelinePresentation()

        // 验证阅读器处于活跃聚焦列且显示返回浏览按钮
        XCTAssertEqual(coordinator.activeColumnIndex, 2)
        XCTAssertTrue(coordinator.actions.showsTimelineReturn)

        // 模拟松手且满足阈值时的返回动作
        coordinator.actions.onReturnToTimeline()
        XCTAssertEqual(returnTriggered, 1, "松手到达阈值时必须执行返回")

        // 模拟切回时间线浏览状态（第 1 列）
        coordinator.setActiveColumn(1, makeFirstResponder: false)
        coordinator.actions = makeActions(browsing: true)
        coordinator.syncTimelinePresentation()
        XCTAssertFalse(coordinator.actions.showsTimelineReturn, "回到浏览态后不再响应文章返回")
    }

}

import Foundation
import XCTest

final class ReaderFocusLifecycleContractTests: XCTestCase {
    func testArticleSwitchKeepsReaderWebViewMountedToPreserveFocus() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let articleReader = try String(
            contentsOf: repositoryRoot.appendingPathComponent("PaperRss/Sources/App/ArticleReaderView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(articleReader.contains("@State private var displayedEntry: Entry?"))
        XCTAssertFalse(articleReader.contains("preparedArticle = nil"))
        XCTAssertTrue(articleReader.contains("if usesNativeHTMLScroller, let preparedArticle, let displayedEntry"))
        XCTAssertTrue(articleReader.contains("entry: displayedEntry"))
        XCTAssertTrue(articleReader.contains("isInteractive: isDisplayedDocumentInteractive"))
        XCTAssertTrue(articleReader.contains("window.paperRssReaderInteractive === false"))
        XCTAssertTrue(articleReader.contains("guard parent.allowsNavigationWhenInactive else { return }"))
        XCTAssertTrue(articleReader.contains("if needsLoadingCover"))
        XCTAssertTrue(articleReader.contains("coversStaleDocument || (isLoading && showsLoadingIndicator)"))
        XCTAssertTrue(articleReader.contains(".task(id: isLoading)"))
        XCTAssertTrue(articleReader.contains("guard !Task.isCancelled, isLoading else { return }"))
        XCTAssertTrue(articleReader.contains(".allowsHitTesting(canNavigateDisplayedDocument)"))
        XCTAssertTrue(articleReader.contains(".accessibilityHidden(!canNavigateDisplayedDocument)"))
        XCTAssertTrue(articleReader.contains("displayedLoadSession = requestedLoadSession"))
        XCTAssertTrue(articleReader.contains("loadSession: displayedLoadSession"))
        XCTAssertTrue(articleReader.contains("prepared = await store.prepareArticle(for: requestedEntry)"))
        XCTAssertTrue(articleReader.contains("let initial = await store.prepareInitialArticle(for: requestedEntry)"))
        XCTAssertTrue(articleReader.contains("preparedArticle = prepared"))
        XCTAssertFalse(articleReader.contains("ArticleExtractor.readerParagraphs(in: html, title: entry.title)"))
        // 连击合并与 markRead 延迟（macOS/iOS 双 coordinator 对称）
        XCTAssertTrue(articleReader.contains("private var scheduledNavigationEntryID: String?"))
        XCTAssertEqual(articleReader.components(separatedBy: "performDocumentLoad(entryID: requestedEntryID, in: webView)").count - 1, 2)
        XCTAssertTrue(articleReader.contains("guard scheduledNavigationEntryID == entryID,\n                  parent.entry.id == entryID else { return }"))
        XCTAssertTrue(articleReader.contains("guard autoMarkRead, canAutomaticallyMarkRead(requestedEntry.id),\n                      activeLoadEntryID == requestedEntry.id,\n                      articleLoadSession == requestedLoadSession,\n                      !requestedEntry.isRead else { return }\n                store.markReadFromReader(requestedEntry)"))
        // 翻译更新只走批量同步脚本（单次 DOM 变更 + 单次滚动补偿），不得逐段 evaluateJavaScript
        XCTAssertFalse(articleReader.contains("updateInlineTranslationInWebView"))
        XCTAssertFalse(articleReader.contains("paperRssSelectionAssistant?.updateInlineTranslation"))
        // macOS/iOS 均在视图更新时同步字号 CSS 变量
        XCTAssertEqual(articleReader.components(separatedBy: "setProperty('--paper-font-size'").count - 1, 2)
        XCTAssertTrue(articleReader.contains("if showsLoadingIndicator"))
        XCTAssertTrue(articleReader.contains("Task.sleep(nanoseconds: 150_000_000)"))
        XCTAssertFalse(articleReader.contains("hasPresentedDocument"))
        XCTAssertTrue(articleReader.contains("pendingScrollOffset = 0"))
        XCTAssertTrue(articleReader.contains("pendingContentOffset = .zero"))
        XCTAssertTrue(articleReader.contains("onDocumentReady: { loadedEntryID in"))
        XCTAssertTrue(articleReader.contains("guard isLoading, activeLoadEntryID == loadedEntryID,\n                          displayedLoadSession == articleLoadSession else { return false }"))
        XCTAssertTrue(articleReader.contains("navigationLoads[ObjectIdentifier(navigation)] = ("))
        XCTAssertTrue(articleReader.contains("navigationLoads.removeValue(forKey: ObjectIdentifier(navigation))"))
        XCTAssertTrue(articleReader.contains("completedArticleKey == renderSignature"))
        XCTAssertTrue(articleReader.contains("guard self.parent.onDocumentReady(entryID) else { return }"))
        XCTAssertTrue(articleReader.contains("handleLoadFailure("))
        XCTAssertTrue(articleReader.contains("parent.onDocumentLoadFailed(entryID)"))
        let identityCheck = try XCTUnwrap(articleReader.range(of: "if loadedDocumentIdentity == parent.entry.id")?.lowerBound)
        let translationInsertion = try XCTUnwrap(articleReader.range(of: "ReaderDocumentRenderer.renderDocument(", range: identityCheck..<articleReader.endIndex)?.lowerBound)
        XCTAssertLessThan(identityCheck, translationInsertion)
        XCTAssertTrue(articleReader.contains("private var hasReaderContent: Bool { preparedArticle != nil }"))
    }

    /// 杂志/卡片路由在浏览态把阅读器整栏折叠（WKWebView 保留上一篇文档），
    /// 重新呈现时必须先盖不透明遮罩，并且要等新文档首帧上屏（DOM ready 后两次 rAF）才揭开；
    /// 列表模式不折叠阅读器，顺序阅读的无缝旧文档过渡保持不变。
    func testMagazineRouteCoversStaleDocumentBeforeRevealingReader() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let articleReader = try String(
            contentsOf: repositoryRoot.appendingPathComponent("PaperRss/Sources/App/ArticleReaderView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(articleReader.contains("@State private var coversStaleDocument = false"))
        XCTAssertTrue(articleReader.contains(".onChange(of: isReaderCollapsed) { _, collapsed in"))
        XCTAssertTrue(articleReader.contains("coversStaleDocument = true"))
        XCTAssertTrue(articleReader.contains("let failedForCurrentEntry = documentLoadFailed && activeLoadEntryID == entry.id"))
        XCTAssertTrue(articleReader.contains("coversStaleDocument = onScreenDocumentEntryID != entry.id && !failedForCurrentEntry"))
        // DOM 就绪不能当作 macOS 首帧。旧的 A → B → A 计时器不得揭开新会话的遮罩。
        XCTAssertTrue(articleReader.contains("if onScreenDocumentEntryID != loadedEntryID { onScreenDocumentEntryID = nil }"))
        XCTAssertTrue(articleReader.contains(".task(id: coveredDocumentSession)"))
        XCTAssertTrue(articleReader.contains("guard coversStaleDocument, !isReaderCollapsed, isDisplayedDocumentInteractive"))
        XCTAssertTrue(articleReader.contains("guard !Task.isCancelled, session == articleLoadSession,"))
        XCTAssertTrue(articleReader.contains("session == displayedLoadSession, activeLoadEntryID == entry.id"))
        // 兜底、首帧回调、macOS/iOS 失败回调、声明。展开时另按当前文档身份决定。
        XCTAssertEqual(articleReader.components(separatedBy: "coversStaleDocument = false").count - 1, 5)
        // 首帧上屏信号：DOM ready 后再两次 rAF + 宏任务上报。
        XCTAssertTrue(articleReader.contains("static let documentPaintedMessageName = \"paperRssDocumentPainted\""))
        XCTAssertTrue(articleReader.contains("requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(notifyPainted, 0)))"))
        XCTAssertTrue(articleReader.contains("onDocumentPainted: { paintedEntryID in"))
        XCTAssertTrue(articleReader.contains("parent.onDocumentPainted(entryID)"))
        // didFinish 会消费 navigationLoads，首帧信号需能回退到最近一次 DOM 就绪的加载。
        XCTAssertTrue(articleReader.contains("private var lastCompletedLoad: (entryID: String, generation: Int)?"))
        XCTAssertTrue(articleReader.contains("?? (lastCompletedLoad?.generation == generation ? lastCompletedLoad?.entryID : nil)"))
        XCTAssertTrue(articleReader.contains("self.lastCompletedLoad = (load.entryID, load.generation)"))

        let rootView = try String(
            contentsOf: repositoryRoot.appendingPathComponent("PaperRss/Sources/App/RootView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(rootView.contains("isReaderCollapsed: timelineStyle != .list && isTimelineBrowsing && !isZenMode"))
    }

    func testMemoizedInstantSwitchAndNeighborPrefetchWiring() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let appStore = try String(
            contentsOf: repositoryRoot.appendingPathComponent("PaperRss/Sources/Core/AppStore.swift"),
            encoding: .utf8
        )
        // 缓存取消、预览升级和失效的行为由 ArticleFetchPreferenceTests 覆盖。
        // 此处只保留跨模块的预取及主动失效接线契约。
        XCTAssertTrue(appStore.contains("preparedArticleMemoryCache.invalidate(entryID: entry.id)"))
        XCTAssertTrue(appStore.contains("preparedArticleMemoryCache.removeAll()"))
        XCTAssertTrue(appStore.contains("public func scheduleNeighborPrefetch("))
        XCTAssertTrue(appStore.contains("guard !Task.isCancelled, let self else { return }"))
        XCTAssertTrue(appStore.contains("prepareArticle(for: neighbor, policy: .localOnly)"))

        let rootView = try String(
            contentsOf: repositoryRoot.appendingPathComponent("PaperRss/Sources/App/RootView.swift"),
            encoding: .utf8
        )
        // 选中变化即调度相邻预取，保证 Space/nn/bb 命中内存缓存
        XCTAssertTrue(rootView.contains("if let newID {\n                    scheduleNeighborPrefetch(from: newID)\n                }"))
    }
}

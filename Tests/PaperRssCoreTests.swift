import XCTest
@testable import PaperRssCore

private actor RefreshTestGate {
    private var isPaused = false
    private var continuation: CheckedContinuation<Void, Never>?

    func pause() async {
        isPaused = true
        await withCheckedContinuation { continuation = $0 }
    }

    func waitUntilPaused() async {
        while !isPaused {
            await Task.yield()
        }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}

final class PaperRssCoreTests: XCTestCase {
    @MainActor
    func testScheduledRefreshReportsOnlyNewEntriesThatRemainUnread() async throws {
        let updatedFeed = Feed(
            id: UUID(),
            title: "Updated",
            feedURL: URL(string: "https://example.com/updated.xml")!
        )
        let failingFeed = Feed(
            id: UUID(),
            title: "Failing",
            feedURL: URL(string: "https://example.com/failing.xml")!
        )
        let existingID = "\(updatedFeed.id.uuidString)|existing".stableDigest
        let syncedReadID = "\(updatedFeed.id.uuidString)|synced-read".stableDigest
        let database = AppDatabase(
            feeds: [updatedFeed, failingFeed],
            entries: [
                Entry(id: existingID, feedID: updatedFeed.id, title: "Existing", isRead: false),
                Entry(id: syncedReadID, feedID: updatedFeed.id, title: "Already read elsewhere", isRead: true)
            ],
            articleCaches: [:],
            readingStates: [
                syncedReadID: ReadingState(entryID: syncedReadID, isRead: true, isStarred: false)
            ],
            artifacts: [],
            llmConfiguration: .default
        )
        let store = AppStore(testDatabase: database) { feed in
            if feed.id == failingFeed.id {
                throw URLError(.cannotConnectToHost)
            }
            return .updated(
                ParsedFeed(
                    title: "Updated",
                    siteURL: URL(string: "https://example.com"),
                    iconURL: nil,
                    entries: [
                        ParsedFeedEntry(id: "existing", title: "Existing changed", author: nil, url: nil, publishedAt: nil, summary: "", contentHTML: nil),
                        ParsedFeedEntry(id: "new-unread", title: "New unread", author: nil, url: nil, publishedAt: nil, summary: "", contentHTML: nil),
                        ParsedFeedEntry(id: "synced-read", title: "Already read elsewhere", author: nil, url: nil, publishedAt: nil, summary: "", contentHTML: nil)
                    ]
                ),
                etag: "etag-1",
                lastModified: nil
            )
        }

        let outcome = await store.refresh(origin: .scheduled)

        XCTAssertEqual(outcome?.origin, .scheduled)
        XCTAssertEqual(outcome?.updatedFeedCount, 1)
        XCTAssertEqual(outcome?.failedFeedCount, 1)
        XCTAssertEqual(outcome?.newUnreadEntries.map(\.title), ["New unread"])
        XCTAssertEqual(store.latestRefreshOutcome?.id, outcome?.id)
        XCTAssertEqual(store.entry(id: existingID)?.title, "Existing changed")
        XCTAssertTrue(store.entry(id: syncedReadID)?.isRead == true)
    }

    @MainActor
    func testRefreshOutcomeUsesUnreadStateAtEndOfWholeRound() async {
        let firstFeed = Feed(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            title: "First",
            feedURL: URL(string: "https://example.com/first.xml")!
        )
        let secondFeed = Feed(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            title: "Second",
            feedURL: URL(string: "https://example.com/second.xml")!
        )
        let newEntryID = "\(firstFeed.id.uuidString)|new".stableDigest
        let gate = RefreshTestGate()
        let store = AppStore(testDatabase: AppDatabase(
            feeds: [firstFeed, secondFeed],
            entries: [],
            articleCaches: [:],
            readingStates: [:],
            artifacts: [],
            llmConfiguration: .default
        )) { feed in
            if feed.id == secondFeed.id {
                try? await Task.sleep(nanoseconds: 50_000_000)
                await gate.pause()
                return .notModified(etag: nil, lastModified: nil)
            }
            return .updated(
                ParsedFeed(
                    title: "First",
                    siteURL: nil,
                    iconURL: nil,
                    entries: [
                        ParsedFeedEntry(id: "new", title: "New", author: nil, url: nil, publishedAt: nil, summary: "", contentHTML: nil)
                    ]
                ),
                etag: nil,
                lastModified: nil
            )
        }

        let refreshTask = Task { @MainActor in
            await store.refresh(origin: .scheduled)
        }
        await gate.waitUntilPaused()
        store.markRead(entryID: newEntryID)
        await gate.resume()

        let outcome = await refreshTask.value
        XCTAssertTrue(store.entry(id: newEntryID)?.isRead == true)
        XCTAssertEqual(outcome?.newUnreadEntries, [])
    }

    func testRefreshOriginsCoverEveryCallSiteCategory() {
        XCTAssertEqual(Set(FeedRefreshOrigin.allCases), [
            .launch,
            .scheduled,
            .manual,
            .agent,
            .subscriptionManagement,
            .systemBackground
        ])
    }

    func testFeedAttentionPolicyFormatsDockBadgeWithoutRequestingNotificationState() {
        XCTAssertNil(FeedAttentionPolicy.dockBadgeLabel(unreadCount: 12, enabled: false))
        XCTAssertNil(FeedAttentionPolicy.dockBadgeLabel(unreadCount: 0, enabled: true))
        XCTAssertEqual(FeedAttentionPolicy.dockBadgeLabel(unreadCount: 1, enabled: true), "1")
        XCTAssertEqual(FeedAttentionPolicy.dockBadgeLabel(unreadCount: 99, enabled: true), "99")
        XCTAssertEqual(FeedAttentionPolicy.dockBadgeLabel(unreadCount: 100, enabled: true), "99+")
    }

    func testMacIconVisibilityPolicyRequiresMenuBarEntryBeforeHidingDock() {
        XCTAssertFalse(MacIconVisibilityPolicy.resolvesHideDockIcon(true, showMenuBarIcon: false))
        XCTAssertTrue(MacIconVisibilityPolicy.resolvesHideDockIcon(true, showMenuBarIcon: true))
        XCTAssertFalse(MacIconVisibilityPolicy.resolvesHideDockIcon(false, showMenuBarIcon: true))
        XCTAssertFalse(MacIconVisibilityPolicy.resolvesHideDockIcon(false, showMenuBarIcon: false))
    }

    func testMacIconVisibilityPolicyKeepsDockIconWhileAnyWindowIsPresent() {
        // 有窗口就必须留在程序坞与 Cmd+Tab，隐藏只发生在窗口全部关闭之后。
        XCTAssertFalse(MacIconVisibilityPolicy.hidesDockIcon(true, hasPresentedWindow: true))
        XCTAssertTrue(MacIconVisibilityPolicy.hidesDockIcon(true, hasPresentedWindow: false))
        XCTAssertFalse(MacIconVisibilityPolicy.hidesDockIcon(false, hasPresentedWindow: true))
        XCTAssertFalse(MacIconVisibilityPolicy.hidesDockIcon(false, hasPresentedWindow: false))
    }

    func testFeedAttentionPolicyFormatsMenuBarUnreadTitle() {
        XCTAssertNil(FeedAttentionPolicy.menuBarUnreadTitle(unreadCount: 0))
        XCTAssertEqual(FeedAttentionPolicy.menuBarUnreadTitle(unreadCount: 1), "1")
        XCTAssertEqual(FeedAttentionPolicy.menuBarUnreadTitle(unreadCount: 99), "99")
        XCTAssertEqual(FeedAttentionPolicy.menuBarUnreadTitle(unreadCount: 100), "99+")
    }

    func testFeedAttentionPolicyAllowsOneScheduledBackgroundSummary() {
        let primary = UUID()
        let beta = UUID()
        let gamma = UUID()
        let delta = UUID()
        let entries = [
            Entry(id: "1", feedID: primary, title: "One"),
            Entry(id: "2", feedID: primary, title: "Two"),
            Entry(id: "3", feedID: gamma, title: "Three"),
            Entry(id: "4", feedID: beta, title: "Four"),
            Entry(id: "5", feedID: delta, title: "Five")
        ]
        let outcome = FeedRefreshOutcome(
            origin: .scheduled,
            newUnreadEntries: entries,
            updatedFeedCount: 4,
            failedFeedCount: 1,
            finishedAt: Date(timeIntervalSince1970: 100)
        )
        let titles = [primary: "Primary", beta: "Beta", gamma: "Gamma", delta: "Delta"]

        let summary = FeedAttentionPolicy.notificationSummary(
            outcome: outcome,
            feedTitles: titles,
            enabled: true,
            appIsActive: false
        )

        XCTAssertEqual(summary?.newUnreadCount, 5)
        XCTAssertEqual(summary?.visibleSourceNames, ["Primary", "Beta", "Delta"])
        XCTAssertEqual(summary?.remainingSourceCount, 1)
        XCTAssertNil(FeedAttentionPolicy.notificationSummary(outcome: outcome, feedTitles: titles, enabled: false, appIsActive: false))
        XCTAssertNil(FeedAttentionPolicy.notificationSummary(outcome: outcome, feedTitles: titles, enabled: true, appIsActive: true))

        let launchOutcome = FeedRefreshOutcome(
            origin: .launch,
            newUnreadEntries: entries,
            updatedFeedCount: 4,
            failedFeedCount: 0,
            finishedAt: .now
        )
        XCTAssertNil(FeedAttentionPolicy.notificationSummary(outcome: launchOutcome, feedTitles: titles, enabled: true, appIsActive: false))
    }

    func testFeedRefreshIntervalOffersExpectedChoices() {
        let defaults = UserDefaults.standard
        let previousLanguage = defaults.string(forKey: "PaperRss.appLanguage")
        defaults.set(AppLanguage.zhHans.rawValue, forKey: "PaperRss.appLanguage")
        defer {
            if let previousLanguage {
                defaults.set(previousLanguage, forKey: "PaperRss.appLanguage")
            } else {
                defaults.removeObject(forKey: "PaperRss.appLanguage")
            }
        }

        XCTAssertEqual(FeedRefreshInterval.allCases.map(\.title), [
            "仅手动",
            "每 30 分钟",
            "每小时",
            "每 2 小时",
            "每 4 小时",
            "每 8 小时"
        ])
        XCTAssertNil(FeedRefreshInterval.manual.seconds)
        XCTAssertEqual(FeedRefreshInterval.twoHours.seconds, 7_200)
    }

    func testParsesRSSAndUsesGuid() throws {
        let data = Data("""
        <rss version="2.0"><channel><title>Example</title><link>https://example.com</link>
        <item><guid>item-1</guid><title>Hello</title><link>https://example.com/hello</link><description><![CDATA[<p>Short summary</p>]]></description><pubDate>Tue, 28 Jul 2026 10:00:00 GMT</pubDate></item>
        </channel></rss>
        """.utf8)
        let feed = try FeedParser.parse(data: data, baseURL: URL(string: "https://example.com/feed.xml")!)
        XCTAssertEqual(feed.title, "Example")
        XCTAssertEqual(feed.entries.count, 1)
        XCTAssertEqual(feed.entries[0].id, "item-1")
        XCTAssertEqual(feed.entries[0].summary, "Short summary")
    }

    func testParsesContentEncodedFullBodyAndDcCreator() throws {
        // RSS 2.0 publishers put the full article body in the namespaced
        // <content:encoded> element. XMLParser reports the qualified name
        // ("content:encoded"), which used to fail every unqualified case in
        // the parser and silently fell back to the <description> summary.
        let data = Data("""
        <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <channel><title>Example</title><link>https://example.com</link>
        <item>
        <guid>item-1</guid><title>Hello</title><link>https://example.com/hello</link>
        <description><![CDATA[<p>Short summary</p>]]></description>
        <content:encoded><![CDATA[<p>Full article body with real content.</p>]]></content:encoded>
        <dc:creator>张三</dc:creator>
        <media:content url="https://example.com/video.mp4">https://example.com/video.mp4</media:content>
        </item>
        </channel></rss>
        """.utf8)
        let feed = try FeedParser.parse(data: data, baseURL: URL(string: "https://example.com/feed.xml")!)
        XCTAssertEqual(feed.entries.count, 1)
        let entry = feed.entries[0]
        XCTAssertEqual(entry.contentHTML, "<p>Full article body with real content.</p>")
        XCTAssertEqual(entry.author, "张三")
        XCTAssertEqual(entry.summary, "Short summary")
    }

    func testFeedEntitiesAreDecodedForTitleSummaryAndAuthor() throws {
        // CDATA 与二次转义不会经过 XML 实体解码，列表此前会直接显示
        // `&#8212;`、`&#29233;` 这类原始实体（issue 39 截图左列）。
        let data = Data("""
        <rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/">
        <channel><title>葬AI &#8212; 订阅</title><link>https://example.com</link>
        <item>
        <guid>item-1</guid>
        <title>AI Dating都是衡水中学 &#29233;&#20570;&#3903;</title>
        <link>https://example.com/hello</link>
        <description><![CDATA[Good Start Labs trained an AI on a railroad game &#8212; and one version improved.]]></description>
        <dc:creator>Richard &amp;amp; MacManus</dc:creator>
        </item>
        </channel></rss>
        """.utf8)
        let feed = try FeedParser.parse(data: data, baseURL: URL(string: "https://example.com/feed.xml")!)

        XCTAssertEqual(feed.title, "葬AI — 订阅")
        let entry = feed.entries[0]
        XCTAssertEqual(entry.title, "AI Dating都是衡水中学 爱做༿")
        XCTAssertEqual(entry.summary, "Good Start Labs trained an AI on a railroad game — and one version improved.")
        XCTAssertEqual(entry.author, "Richard & MacManus")
    }

    func testEntryListItemDoesNotCarryFullArticleContent() {
        let feedID = UUID()
        let longSummary = String(repeating: "摘要", count: 4_000)
        let entry = Entry(
            id: "full-content",
            feedID: feedID,
            title: "Full article feed",
            summary: longSummary,
            contentHTML: String(repeating: "<p>正文</p>", count: 4_000)
        )

        let item = EntryListItem(entry: entry, sourceTitle: "Feed")

        XCTAssertEqual(item.summaryPreview.count, 240)
        XCTAssertFalse(Mirror(reflecting: item).children.contains { $0.label == "contentHTML" })
    }

    func testParsesAtomAndJSONFeed() throws {
        let atom = Data("""
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Atom</title><entry><id>42</id><title>Entry</title><link href="https://example.com/entry"/><updated>2026-07-28T12:00:00Z</updated><content type="html"><![CDATA[<p>Body</p>]]></content></entry></feed>
        """.utf8)
        let atomFeed = try FeedParser.parse(data: atom, baseURL: URL(string: "https://example.com/feed")!)
        XCTAssertEqual(atomFeed.entries.first?.url?.absoluteString, "https://example.com/entry")
        XCTAssertEqual(atomFeed.entries.first?.contentHTML, "<p>Body</p>")

        let json = Data("""
        {"version":"https://jsonfeed.org/version/1.1","title":"JSON","items":[{"id":"a","url":"https://example.com/a","title":"A","content_text":"Text"}]}
        """.utf8)
        let jsonFeed = try FeedParser.parse(data: json, baseURL: URL(string: "https://example.com/feed")!)
        XCTAssertEqual(jsonFeed.title, "JSON")
        XCTAssertEqual(jsonFeed.entries.first?.summary, "Text")
    }

    func testOPMLRoundTripAndDeduplicatesURLs() {
        let feed = Feed(title: "Example", feedURL: URL(string: "https://example.com/rss")!)
        let data = OPMLService.export(feeds: [feed])
        let urls = OPMLService.importURLs(data: data)
        XCTAssertEqual(urls, [feed.feedURL])
    }

    func testSanitizerRemovesExecutableContent() {
        let html = "<article><h1>Title</h1><script>alert(1)</script><p>Hello <strong>world</strong>.</p><form>Bad</form></article>"
        let text = ArticleExtractor.mainText(from: html)
        XCTAssertEqual(text, "Title\n\nHello world.")
        XCTAssertFalse(text.contains("alert"))
        XCTAssertFalse(text.contains("Bad"))
    }

    func testArticleImageExtractionKeepsRelativeAndSecureURLs() {
        let html = """
        <article><img src="/cover.jpg"><p>Enough text for an article.</p><img data-src="https://cdn.example.com/photo.png"><img src="javascript:alert(1)"></article>
        """
        let urls = ArticleExtractor.imageURLs(from: html, baseURL: URL(string: "https://example.com/posts/one")!)
        XCTAssertEqual(urls.map(\.absoluteString), ["https://example.com/cover.jpg", "https://cdn.example.com/photo.png"])
    }

    func testHTMLReaderSanitizerPreservesDocumentOrderWithoutExecutableContent() {
        let html = """
        <article><h2>封面图</h2><img src="/cover.jpg" onerror="alert(1)"><p>图片说明。</p><script>alert(2)</script><a href="javascript:alert(3)">坏链接</a><p>后续正文。</p></article>
        """
        let output = ArticleExtractor.sanitizedHTML(html, baseURL: URL(string: "https://example.com/post")!)
        XCTAssertTrue(output.contains("<h2>封面图</h2><img src=\"https://example.com/cover.jpg\" loading=\"eager\" decoding=\"async\"><p>图片说明。</p>"))
        XCTAssertTrue(output.contains("<p>后续正文。</p>"))
        XCTAssertFalse(output.localizedCaseInsensitiveContains("script"))
        XCTAssertFalse(output.localizedCaseInsensitiveContains("onerror"))
        XCTAssertFalse(output.localizedCaseInsensitiveContains("javascript:"))
    }

    func testSanitizerPreservesLanguageClassOnCodeBlocks() {
        let html = #"<pre><code class="language-python">import numpy as np</code></pre><pre><code class="lang-ts">const x = 1</code></pre>"#
        let output = ArticleExtractor.sanitizedHTML(html)

        XCTAssertTrue(output.contains(#"<code class="language-python">"#), "code 的 language-* 语言标注必须保留（阅读器代码高亮依赖）")
        XCTAssertTrue(output.contains(#"<code class="lang-ts">"#), "code 的 lang-* 语言标注必须保留")
    }

    func testSanitizerStripsReaderNamespaceClassesFromCode() {
        let html = #"<code class="paper-img-row language-python">x = 1</code><code class="paper-align-right">y = 2</code>"#
        let output = ArticleExtractor.sanitizedHTML(html)

        XCTAssertTrue(output.contains(#"<code class="language-python">"#), "paper-* 之外的语言标注保留")
        XCTAssertFalse(output.contains("paper-img-row"), "code 不得透传阅读器内部样式命名空间 paper-*")
        XCTAssertFalse(output.contains("paper-align-right"), "code 不得透传阅读器内部样式命名空间 paper-*")
        XCTAssertFalse(output.contains(#"<code class="paper"#))
    }

    func testSanitizerCodeClassIsIdempotent() {
        let html = #"<pre><code class="language-python paper-align-left">import numpy as np</code></pre>"#
        let once = ArticleExtractor.sanitizedHTML(html)
        let twice = ArticleExtractor.sanitizedHTML(once)

        XCTAssertEqual(once, twice, "code class 清洗必须幂等（二次清洗结果不变）")
        XCTAssertTrue(once.contains(#"<code class="language-python">"#))
    }

    func testSanitizerStillStripsClassesOnNonCodeTags() {
        let html = #"<pre class="language-python"><code class="language-python">x = 1</code></pre><span class="kn">import</span>"#
        let output = ArticleExtractor.sanitizedHTML(html)

        XCTAssertTrue(output.contains("<pre><code"), "pre 的 class 仍应剥离（语言标注约定在 code 上）")
        XCTAssertTrue(output.contains(#"<code class="language-python">"#))
        XCTAssertTrue(output.contains("<span>import</span>"), "span 的 class 仍应剥离（feed 高亮标记由阅读器统一重着色）")
    }

    func testHTMLReaderSanitizerPercentEncodesSpacesInRemoteImagePaths() {
        let html = """
        <p><img src="https://ohmyangboy.github.io/blog/assets/Pasted image 20260813144954.png"></p>
        <p><img src="https://ohmyangboy.github.io/blog/assets/Pasted image 20260813131935.png"></p>
        <p><img src="https://ohmyangboy.github.io/blog/assets/Pasted image 20260813145240.png"></p>
        <p><img src="https://ohmyangboy.github.io/blog/assets/Pasted image 20260813150658.png"></p>
        """

        let output = ArticleExtractor.sanitizedHTML(html)

        XCTAssertEqual(
            ArticleExtractor.imageURLs(from: output, baseURL: nil).map(\.absoluteString),
            [
                "https://ohmyangboy.github.io/blog/assets/Pasted%20image%2020260813144954.png",
                "https://ohmyangboy.github.io/blog/assets/Pasted%20image%2020260813131935.png",
                "https://ohmyangboy.github.io/blog/assets/Pasted%20image%2020260813145240.png",
                "https://ohmyangboy.github.io/blog/assets/Pasted%20image%2020260813150658.png"
            ]
        )
    }

    @MainActor
    func testArticleHTMLRepairsImagePathsCollapsedByOlderSanitizer() {
        let feedID = UUID()
        let entry = Entry(
            id: "paper-blog-hello",
            feedID: feedID,
            title: "👋你好，世界",
            url: URL(string: "https://ohmyangboy.github.io/blog/posts/你好-世界/"),
            contentHTML: #"<p><img src="https://ohmyangboy.github.io/blog/assets/Pasted image 20260813144954.png"></p>"#
        )
        let cachedHTML = #"<p><img src="https://ohmyangboy.github.io/blog/assets/Pastedimage20260813144954.png" loading="eager" decoding="async"></p>"#
        let database = AppDatabase(
            feeds: [Feed(id: feedID, title: "Paper Blog", feedURL: URL(string: "https://ohmyangboy.github.io/blog/rss.xml")!)],
            entries: [entry],
            articleCaches: [entry.id: ArticleCache(entryID: entry.id, text: "", html: cachedHTML, sourceURL: entry.url, isSanitized: true)],
            readingStates: [:],
            artifacts: [],
            llmConfiguration: .default
        )
        let store = AppStore(testDatabase: database) { _ in fatalError("Unused in test") }

        let output = store.articleHTML(for: entry)

        XCTAssertTrue(
            output?.contains(#"src="https://ohmyangboy.github.io/blog/assets/Pasted%20image%2020260813144954.png""#) == true
        )
    }

    func testSanitizerEagerLoadsOnlyInitialImages() {
        let html = "<p>Lead</p><img src=\"https://example.com/one.jpg\"><img src=\"https://example.com/two.jpg\"><img src=\"https://example.com/three.jpg\">"
        let output = ArticleExtractor.sanitizedHTML(html)

        XCTAssertEqual(output.components(separatedBy: "loading=\"eager\"").count - 1, 2)
        XCTAssertEqual(output.components(separatedBy: "loading=\"lazy\"").count - 1, 1)
    }

    func testSanitizerNormalizesNestedAmpersandsInImageQueryItems() {
        let html = #"<article><p>Enough text for an image.</p><img src="https://pbs.twimg.com/media/HI7xPnWbgAAW4UO?format=webp&amp;amp;name=medium"></article>"#
        let output = ArticleExtractor.sanitizedHTML(html)

        XCTAssertTrue(output.contains("format=jpg&amp;name=medium"))
        XCTAssertFalse(output.contains("amp;amp"))
        XCTAssertEqual(
            ArticleExtractor.imageURLs(from: output, baseURL: nil).map(\.absoluteString),
            ["https://pbs.twimg.com/media/HI7xPnWbgAAW4UO?format=jpg&name=medium"]
        )
    }

    func testRSSHubTwitterFeedBodyStaysCompactAndKeepsTextOrder() {
        let html = """
        Going live today 👀<hr style="border:0"><div class="rsshub-quote">Nohe: @rodydavis @antigravity Heres the link!<br>https://www.youtube.com/watch?v=LcnBRo11mnk<br></div>
        """
        let content = ArticleExtractor.content(
            from: html,
            baseURL: URL(string: "https://x.com/antigravity/status/2082908715200675889")
        )

        // The leading status text is now a real paragraph boundary, so the
        // tweet body and the quoted tweet become independent translation units
        // instead of one undetectable blob.
        XCTAssertEqual(content.text, "Going live today 👀\n\nNohe: @rodydavis @antigravity Heres the link!\nhttps://www.youtube.com/watch?v=LcnBRo11mnk")
        XCTAssertTrue(content.html.contains("Going live today 👀"))
        XCTAssertTrue(content.html.contains("youtube.com/watch?v=LcnBRo11mnk"))
        XCTAssertFalse(content.html.contains("style="))
        XCTAssertFalse(content.html.contains("rsshub-quote"))
        XCTAssertTrue(content.html.contains("paper-quote-card"))
    }

    func testRSSHubQuoteTweetKeepsMainStatusWhenQuoteIsMediaRich() {
        // 真实转推结构：推文主文本在顶层（含段落、引用与配图），被引用推文
        // 包在 <div class="rsshub-quote"> 里。引用侧图片多、评分高（≥35），
        // 旧逻辑会把它选成“正文容器”，导致容器外的推文主内容整体丢失。
        let html = """
        上次我说让 AI 很难跳出既定框架，这次我用数据验证了它。<br><br>上次我在 AI 帮我翻译完视频后，我给它提问：<br><br>&gt; 如果跳出当前架构，让你基于功能重新设计当前的翻译流程，你会采取什么不一样的做法？<br><br>等它验证完，发现并没有预期那么好，但是也不是完全没价值。<br><img width="837" height="1106" src="https://pbs.twimg.com/media/HQs0KNZWYAEWpqj?format=jpg&amp;name=orig"><br><img width="860" height="1214" src="https://pbs.twimg.com/media/HQs0OyIX0AED-Jc?format=jpg&amp;name=orig"><hr style="border:0;border-top:1px solid #80808030;margin:12px 0;"><div class="rsshub-quote">宝玉: 我最近就发现，即使聪明如 Fable 5，它很难跳出既定框架，发现一条完全不同的路线。<br><img width="2048" height="1104" src="https://pbs.twimg.com/media/HPz_kpNWAAAPYTf?format=jpg&amp;name=orig"><br><img width="1580" height="1856" src="https://pbs.twimg.com/media/HP0FG1OXsAAyFZP?format=jpg&amp;name=orig"></div>
        """
        let content = ArticleExtractor.content(
            from: html,
            baseURL: URL(string: "https://x.com/dotey/status/2092826289841299636")
        )

        // 主文本与被引用推文都必须保留，且保持原始先后顺序。
        let mainRange = content.text.range(of: "上次我说让 AI 很难跳出既定框架")
        let quoteRange = content.text.range(of: "我最近就发现，即使聪明如 Fable 5")
        XCTAssertNotNil(mainRange, "推文主内容不得因引用容器富媒体而被丢弃")
        XCTAssertNotNil(quoteRange, "被引用推文内容必须保留")
        if let mainRange, let quoteRange {
            XCTAssertLessThan(mainRange.lowerBound, quoteRange.lowerBound, "主内容应先于引用内容")
        }
        XCTAssertEqual(content.imageURLs.count, 4, "主文本与引用内的图片都应保留")
        XCTAssertFalse(content.html.contains("rsshub-quote"))
        XCTAssertTrue(content.html.contains("paper-quote-card"))
    }


    func testSanitizerWrapsTopLevelTweetTextIntoTranslatableParagraphs() {
        let html = """
        We are making our discount permanent! 🎉<br><br>Enjoy building with DeepSeek-V4-Pro!<br><img width="1632" height="900" src="https://pbs.twimg.com/media/HI7xPnWbgAAW4UO?format=jpg&amp;name=orig"><hr><div>DeepSeek: The V4-Pro discount has been extended!<br><img width="1912" height="1012" src="https://pbs.twimg.com/media/HGwt-7VasAAPM7i?format=jpg&amp;name=orig"></div>
        """
        let sanitized = ArticleExtractor.sanitizedHTML(
            html,
            baseURL: URL(string: "https://x.com/deepseek_ai/status/2049312932014813344")!
        )

        // Both the tweet text and the quoted-tweet div are observable blocks.
        // Top-level <br><br> runs split into sub-paragraphs (p0_0, p0_1) so the
        // viewport observer can translate each sentence independently; the
        // quoted-tweet div stays one block (p1).
        XCTAssertEqual(
            // RSSHub inserts an en-space after some labels; normalize it so the
            // assertion is readable while the paragraph boundaries stay exact.
            ArticleExtractor.readerParagraphs(in: sanitized).map(\.original).map { $0.replacingOccurrences(of: "\u{2002}", with: " ") },
            [
                "We are making our discount permanent! 🎉",
                "Enjoy building with DeepSeek-V4-Pro!",
                "DeepSeek: The V4-Pro discount has been extended!"
            ]
        )
        XCTAssertEqual(
            ArticleExtractor.readerParagraphs(in: sanitized).map(\.id),
            ["p0_0", "p0_1", "p1"]
        )
    }

    func testSanitizerKeepsStandaloneImagesOutsideParagraphs() {
        let html = "<h2>封面图</h2><img src=\"https://example.com/cover.jpg\"><p>图片说明。</p>"
        let sanitized = ArticleExtractor.sanitizedHTML(html)
        XCTAssertTrue(sanitized.contains("<h2>封面图</h2><img src=\"https://example.com/cover.jpg\" loading=\"eager\" decoding=\"async\"><p>图片说明。</p>"))
        XCTAssertFalse(sanitized.contains("<p><img"))
    }

    func testFeedUsesStoredIconForEveryFeedAndFaviconOtherwise() {
        let avatar = URL(string: "https://pbs.twimg.com/profile_images/1717417613775757312/Uk1zNOj4.jpg")
        let twitter = Feed(
            title: "Twitter @DeepSeek",
            feedURL: URL(string: "http://127.0.0.1:1200/twitter/user/deepseek_ai")!,
            storedIconURL: avatar
        )
        XCTAssertEqual(twitter.iconURL, avatar)

        let plain = Feed(
            title: "Site",
            feedURL: URL(string: "https://example.com/rss.xml")!,
            storedIconURL: URL(string: "https://example.com/logo.png")
        )
        XCTAssertEqual(plain.iconURL?.absoluteString, "https://example.com/logo.png")
    }

    func testRSSInfersSiteOriginFromFirstEntryWhenChannelHasNoHomepage() throws {
        let data = Data("""
        <rss version="2.0"><channel><title>Example</title>
        <item><guid>item-1</guid><title>Hello</title><link>https://example.com/blog/hello</link></item>
        </channel></rss>
        """.utf8)

        let feed = try FeedParser.parse(data: data, baseURL: URL(string: "https://feeds.example.net/example.xml")!)

        XCTAssertEqual(feed.siteURL?.absoluteString, "https://example.com")
    }

    func testFeedDecodesLegacyJSONWithoutIconField() throws {
        let data = Data("""
        {"id":"5C0B1B6A-8E6E-4F13-9D1B-3B7F4D2E1A00","title":"Legacy","feedURL":"https://example.com/rss.xml","isDeleted":false}
        """.utf8)
        let feed = try JSONDecoder().decode(Feed.self, from: data)
        XCTAssertEqual(feed.title, "Legacy")
        XCTAssertNil(feed.storedIconURL)
        XCTAssertEqual(feed.iconURL?.absoluteString, "https://www.google.com/s2/favicons?domain=example.com&sz=64")
    }


    func testLegacyArticleCacheRequiresOneTimeSanitization() throws {
        let data = Data("""
        {
          "entryID": "legacy",
          "text": "Body",
          "html": "<p>Body</p>",
          "imageURLs": [],
          "fetchedAt": 0
        }
        """.utf8)

        let cache = try JSONDecoder().decode(ArticleCache.self, from: data)

        XCTAssertFalse(cache.isSanitized)
        XCTAssertEqual(cache.normalizationRevision, 0)
    }

    func testNewArticleCacheUsesCurrentNormalizationRevision() {
        let cache = ArticleCache(entryID: "current", text: "Body")
        XCTAssertEqual(cache.normalizationRevision, ArticleCache.currentNormalizationRevision)
    }

    func testChunkerPreservesParagraphOrder() {
        let text = "First paragraph.\n\nSecond paragraph."
        XCTAssertEqual(ArticleChunker.paragraphs(text), ["First paragraph.", "Second paragraph."])
    }

    func testTranslationSegmentsKeepParagraphBoundaries() {
        let text = "First paragraph.\n\nSecond paragraph.\n\nThird paragraph."
        XCTAssertEqual(
            ArticleChunker.translationSegments(text),
            ["First paragraph.", "Second paragraph.", "Third paragraph."]
        )
    }

    /// Proves the SSE path delivers the summary one delta at a time (the same
    /// path the summary card uses to render text while it is still being
    /// generated), without touching the network.
    func testSummarySSEStreamsIncrementalDeltas() async throws {
        final class DeltaCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            func add(_ delta: String) { lock.lock(); items.append(delta); lock.unlock() }
            var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
        }

        final class MockSSEURLProtocol: URLProtocol {
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "text/event-stream"]
                )!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                // Deliver each SSE event as its own data chunk so the bytes
                // reader yields separate lines and the delta closure fires per
                // chunk rather than once at the end.
                let sse = """
                data: {"choices":[{"delta":{"content":"第一"}}]}

                data: {"choices":[{"delta":{"content":"第二"}}]}

                data: {"choices":[{"delta":{"content":"第三"}}]}

                data: [DONE]

                """
                for chunk in sse.split(separator: "\n\n") {
                    client?.urlProtocol(self, didLoad: Data((String(chunk) + "\n\n").utf8))
                }
                client?.urlProtocolDidFinishLoading(self)
            }

            override func stopLoading() {}
        }

        URLProtocol.registerClass(MockSSEURLProtocol.self)
        defer { URLProtocol.unregisterClass(MockSSEURLProtocol.self) }

        let configuration = LLMConfiguration(
            baseURL: "https://example.com/v1",
            model: "test-model",
            temperature: 0.2,
            targetLanguage: "简体中文",
            allowInsecureLocalEndpoint: false
        )
        let collector = DeltaCollector()
        let result = try await LLMService().summary(
            text: "An article body.",
            configuration: configuration,
            apiKey: "test-key"
        ) { delta in
            collector.add(delta)
        }

        XCTAssertEqual(collector.all, ["第一", "第二", "第三"])
        XCTAssertEqual(result, "第一第二第三")
    }
    func testSummarySystemPromptIncludesLengthLimitAndCustomPrompt() {
        var config = LLMConfiguration(
            baseURL: "https://example.com/v1",
            model: "test-model",
            temperature: 0.2,
            targetLanguage: "简体中文",
            allowInsecureLocalEndpoint: false
        )
        let defaultPrompt = LLMService.summarySystemPrompt(configuration: config)
        XCTAssertTrue(defaultPrompt.contains("300 words"))
        XCTAssertTrue(defaultPrompt.contains("concise"))
        XCTAssertFalse(defaultPrompt.contains("Additional user preference:"))

        config.customPrompt = "语气严肃，重点突出商业影响，150 字以内"
        let customPrompt = LLMService.summarySystemPrompt(configuration: config)
        XCTAssertTrue(customPrompt.contains("300 words"))
        XCTAssertTrue(customPrompt.contains("Additional user preference: 语气严肃，重点突出商业影响，150 字以内"))
    }


    func testBatchTranslationDecoderOnlyAcceptsOrderedJSON() throws {
        XCTAssertEqual(
            try LLMService.decodeBatchTranslations("[\"第一段\", \"第二段\"]"),
            ["第一段", "第二段"]
        )
        XCTAssertEqual(
            try LLMService.decodeBatchTranslations("```json\n{\"translations\":[\"A\",\"B\"]}\n```"),
            ["A", "B"]
        )
        XCTAssertThrowsError(try LLMService.decodeBatchTranslations("翻译：第一段；第二段"))
    }

    func testReaderParagraphsHaveStableDocumentOrderIDs() {
        let html = "<h2>Heading</h2><img src=\"https://example.com/photo.jpg\"><p>First paragraph.</p><p>Second paragraph.</p>"
        XCTAssertEqual(
            ArticleExtractor.readerParagraphs(in: html),
            [
                ReaderParagraph(id: "p0", original: "Heading"),
                ReaderParagraph(id: "p1", original: "First paragraph."),
                ReaderParagraph(id: "p2", original: "Second paragraph.")
            ]
        )
    }

    func testInlineTranslationsKeepOriginalHTMLAndSupportOutOfOrderViewportResults() {
        let html = "<p>First <a href=\"https://example.com\">paragraph</a>.</p><img src=\"https://example.com/photo.jpg\"><p>Second paragraph.</p>"
        let output = ArticleExtractor.insertingInlineTranslations(
            into: html,
            segments: [
                BilingualSegment(id: "p1", original: "Second paragraph.", translation: "第二段。")
            ],
            pendingIDs: ["p0"]
        )

        XCTAssertTrue(output.contains("<a href=\"https://example.com\">paragraph</a>"))
        XCTAssertTrue(output.contains("<img src=\"https://example.com/photo.jpg\">"))
        XCTAssertTrue(output.contains("data-paper-rss-id=\"p0\""))
        XCTAssertTrue(output.contains("data-paper-rss-id=\"p1\""))
        XCTAssertTrue(output.contains("id=\"paper-rss-translation-p0\""))
        XCTAssertTrue(output.contains("data-paper-rss-translation-for=\"p1\""))
        XCTAssertTrue(output.contains("正在翻译…"))
        XCTAssertTrue(output.contains("paper-rss-language-chip"))
        XCTAssertFalse(output.contains(">中文</span>"))
        XCTAssertLessThan(
            try! XCTUnwrap(output.range(of: "Second paragraph.")).lowerBound,
            try! XCTUnwrap(output.range(of: "第二段。")).lowerBound
        )
        XCTAssertFalse(output.contains("paperrss://translate-next"))
    }

    func testLegacyLLMConfigurationMigratesToProviderDefaults() throws {
        let data = Data("""
        {"baseURL":"https://example.com/v1","model":"local-model","temperature":0.4,"targetLanguage":"简体中文","allowInsecureLocalEndpoint":false}
        """.utf8)
        let configuration = try JSONDecoder().decode(LLMConfiguration.self, from: data)
        XCTAssertEqual(configuration.providerName, "OpenAI 兼容接口")
        XCTAssertEqual(configuration.providerDescription, "用于翻译、总结和解读文章")
        XCTAssertEqual(configuration.reasoningMode, "自动")
        XCTAssertEqual(configuration.model, "local-model")
        XCTAssertTrue(configuration.showsAISummary)
        XCTAssertFalse(configuration.automaticallyGenerateSummary)
        XCTAssertEqual(configuration.customPrompt, "")
    }

    func testLLMConfigurationDefaultAndMissingModelFallbackFollowEndpoint() throws {
        XCTAssertEqual(LLMConfiguration.default.model, "gpt-6-luna")
        XCTAssertEqual(LLMConfiguration.default.baseURL, "https://api.openai.com/v1")

        let missingAll = try JSONDecoder().decode(LLMConfiguration.self, from: Data("{}".utf8))
        XCTAssertEqual(missingAll.model, "gpt-6-luna")

        let officialVariant = try JSONDecoder().decode(
            LLMConfiguration.self,
            from: Data(#"{"baseURL":"https://api.openai.com:443/v1/"}"#.utf8)
        )
        XCTAssertEqual(officialVariant.model, "gpt-6-luna")

        let thirdParty = try JSONDecoder().decode(
            LLMConfiguration.self,
            from: Data(#"{"baseURL":"https://gateway.example.test/v1"}"#.utf8)
        )
        XCTAssertEqual(thirdParty.model, "gpt-4o-mini")
    }

    func testLLMConfigurationEncodesAndDecodesCustomPrompt() throws {
        var configuration = LLMConfiguration.default
        configuration.customPrompt = "请用通俗易懂的口语解释"

        let data = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(LLMConfiguration.self, from: data)

        XCTAssertEqual(decoded.customPrompt, "请用通俗易懂的口语解释")
    }

    func testLLMConfigurationCanHideAISummaryModule() throws {
        var configuration = LLMConfiguration.default
        configuration.showsAISummary = false

        let data = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(LLMConfiguration.self, from: data)

        XCTAssertFalse(decoded.showsAISummary)
    }

    func testLLMConfigurationSelectionOptionsEncodingAndDecoding() throws {
        var configuration = LLMConfiguration.default
        XCTAssertTrue(configuration.showsSelectionExplanation)
        XCTAssertTrue(configuration.showsSelectionAsk)
        XCTAssertTrue(configuration.showsSelectionTranslation)

        configuration.showsSelectionExplanation = false
        configuration.showsSelectionAsk = false
        configuration.showsSelectionTranslation = false

        let data = try JSONEncoder().encode(configuration)
        let decoded = try JSONDecoder().decode(LLMConfiguration.self, from: data)

        XCTAssertFalse(decoded.showsSelectionExplanation)
        XCTAssertFalse(decoded.showsSelectionAsk)
        XCTAssertFalse(decoded.showsSelectionTranslation)
    }

    func testDeepSeekPresetUsesOfficialAPIHost() {
        let configuration = LLMConfiguration.deepSeek
        XCTAssertEqual(configuration.baseURL, "https://api.deepseek.com")
        XCTAssertEqual(configuration.model, "deepseek-v4-flash")
        XCTAssertTrue(configuration.usesDeepSeekAPI)
        XCTAssertFalse(LLMConfiguration.default.usesDeepSeekAPI)
    }

    func testDeepSeekRequestMatchesOfficialOpenAICompatibleContract() throws {
        var configuration = LLMConfiguration.deepSeek
        configuration.reasoningMode = "高"
        let request = try LLMService().makeRequest(
            prompt: "Hello",
            system: "You are a helpful assistant.",
            configuration: configuration,
            apiKey: "test-key",
            stream: false
        )

        XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "deepseek-v4-flash")
        XCTAssertEqual(json["stream"] as? Bool, false)
        XCTAssertEqual((json["thinking"] as? [String: String])?["type"], "enabled")
        XCTAssertEqual(json["reasoning_effort"] as? String, "high")
        let messages = try XCTUnwrap(json["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        XCTAssertEqual(messages.last?["content"], "Hello")
    }

    func testTranslationRequestsDisableDeepSeekThinking() throws {
        var configuration = LLMConfiguration.deepSeek
        configuration.reasoningMode = "高"
        let request = try LLMService().makeRequest(
            prompt: "Translate this.",
            system: "You are a translator.",
            configuration: configuration,
            apiKey: "test-key",
            stream: false,
            forceDisableReasoning: true
        )

        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual((json["thinking"] as? [String: String])?["type"], "disabled")
        XCTAssertNil(json["reasoning_effort"])
    }

    func testSelectionExplanationRequestsDisableDeepSeekThinking() throws {
        var configuration = LLMConfiguration.deepSeek
        configuration.reasoningMode = "高"
        let request = try LLMService().makeRequest(
            prompt: "Explain this passage.",
            system: "You explain selected passages.",
            configuration: configuration,
            apiKey: "test-key",
            stream: true,
            forceDisableReasoning: true
        )

        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual((json["thinking"] as? [String: String])?["type"], "disabled")
        XCTAssertNil(json["reasoning_effort"])
        XCTAssertEqual(json["stream"] as? Bool, true)
    }

    func testContextMemoSourceKeepsArticleShapeWithoutRepeatingWholeLongArticle() {
        let opening = String(repeating: "O", count: 9_000)
        let middle = String(repeating: "M", count: 50_000)
        let ending = String(repeating: "E", count: 9_000)
        let article = opening + middle + ending

        let context = ArticleChunker.contextualArticle(
            article,
            around: "",
            maximumCharacters: 30_000
        )

        XCTAssertTrue(context.contains("[Article opening]"))
        XCTAssertTrue(context.contains("[Selection neighborhood]"))
        XCTAssertTrue(context.contains("[Article ending]"))
        XCTAssertTrue(context.contains(String(repeating: "O", count: 100)))
        XCTAssertTrue(context.contains(String(repeating: "M", count: 100)))
        XCTAssertTrue(context.contains(String(repeating: "E", count: 100)))
        XCTAssertLessThan(context.count, article.count)
    }

    func testNewerArtifactTombstoneWinsCloudMerge() throws {
        let id = UUID()
        let entryID = "feed-entry"
        let remoteResult = AIArtifact(
            id: id,
            entryID: entryID,
            kind: .summary,
            contentHash: "hash",
            model: "model",
            targetLanguage: "简体中文",
            content: "旧摘要",
            isComplete: true,
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let localTombstone = AIArtifact(
            id: id,
            entryID: entryID,
            kind: .summary,
            contentHash: "hash",
            model: "model",
            targetLanguage: "简体中文",
            isDeleted: true,
            updatedAt: Date(timeIntervalSince1970: 200)
        )

        let merged = CloudLibrary.merged(
            local: CloudLibrary(feeds: [], readingStates: [:], artifacts: [localTombstone]),
            remote: CloudLibrary(feeds: [], readingStates: [:], artifacts: [remoteResult])
        )
        let artifact = try XCTUnwrap(merged.artifacts.first)
        XCTAssertTrue(artifact.isDeleted)
        XCTAssertTrue(artifact.content.isEmpty)
    }

    @MainActor
    func testSummaryForceRegenerationAndMissingKeyError() async throws {
        let defaults = UserDefaults.standard
        let previousLanguage = defaults.string(forKey: "PaperRss.appLanguage")
        defaults.set(AppLanguage.zhHans.rawValue, forKey: "PaperRss.appLanguage")
        defer {
            if let previousLanguage {
                defaults.set(previousLanguage, forKey: "PaperRss.appLanguage")
            } else {
                defaults.removeObject(forKey: "PaperRss.appLanguage")
            }
        }

        let store = AppStore(testDatabase: .empty) { _ in fatalError("Unused in test") }
        // Legacy configurations migrate to custom providers, which may use a
        // local service without a key. Exercise the built-in missing-key gate
        // with an isolated provider ID instead of depending on a live endpoint.
        let provider = AIProviderProfile(
            id: "missing-key-\(UUID().uuidString)", kind: .deepSeek,
            name: "Missing key fixture", description: "", baseURL: "https://example.test/v1",
            selectedModelID: "fixture-model"
        )
        store.addAIProvider(provider, apiKey: "")
        defer { LocalAPIKeyStore.saveAPIKey("", for: provider.id) }
        store.saveAISettings(store.aiSettings.updatingFeature(
            .summary, configuration: AIFeatureConfiguration(isEnabled: true,
                model: AIModelReference(providerID: provider.id, modelID: provider.selectedModelID))
        ))

        let entry = Entry(id: "test-entry-1", feedID: UUID(), title: "Test Title", summary: "Test Content")
        
        // When API Key is empty, generateSummary reports lastError
        await store.generateSummary(entry: entry, text: "Test Content", force: true)
        XCTAssertNotNil(store.lastError)
        XCTAssertTrue(store.lastError?.contains("API Key") == true)
    }

    func testUnentitledBuildsAreRejectedBeforeAnyCloudKitCall() async {
        // The SPM test runner has no CloudKit iCloud entitlement. The
        // entitlement guard must reject synchronize() before it touches
        // CKContainer.default(), which raises an uncatchable Objective-C
        // exception and aborts the process (SIGABRT) when the entitlement is
        // missing.
        guard !CloudSyncService.isICloudEntitled else { return } // developer-signed environment: skip
        do {
            _ = try await CloudSyncService.shared.synchronize(
                CloudLibrary(feeds: [], readingStates: [:], artifacts: [])
            )
            XCTFail("synchronize() must refuse to run without the CloudKit entitlement")
        } catch let error as CloudSyncError {
            XCTAssertEqual(error, .notEntitled)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testReaderParagraphsIncludesTitleWhenProvided() {
        let html = "<p>正文段落一</p><p>正文段落二</p>"
        let paragraphs = ArticleExtractor.readerParagraphs(in: html, title: "推文标题")
        XCTAssertEqual(paragraphs.count, 3)
        XCTAssertEqual(paragraphs[0].id, "title")
        XCTAssertEqual(paragraphs[0].original, "推文标题")
        XCTAssertEqual(paragraphs[1].id, "p0")
        XCTAssertEqual(paragraphs[1].original, "正文段落一")
        XCTAssertEqual(paragraphs[2].id, "p1")
        XCTAssertEqual(paragraphs[2].original, "正文段落二")
    }

    @MainActor
    func testTwitterStatusEntryUsesFeedContentDirectly() async throws {
        let store = AppStore(testDatabase: .empty) { _ in fatalError("Unused in test") }
        let entry = Entry(
            id: "twitter-item-1",
            feedID: UUID(),
            title: "Test Tweet Title",
            url: URL(string: "https://x.com/testuser/status/1234567890"),
            contentHTML: "Test tweet body from RSS feed"
        )

        let html = store.articleHTML(for: entry)
        XCTAssertNotNil(html)
        XCTAssertTrue(html?.contains("Test tweet body from RSS feed") == true)
        
        let text = try await store.articleText(for: entry)
        XCTAssertEqual(text, "Test tweet body from RSS feed")
    }

    @MainActor
    func testTwitterFeedRouteUsesFeedContentWithoutDependingOnHost() {
        let feedID = UUID()
        let entry = Entry(
            id: "twitter-route-item-1",
            feedID: feedID,
            title: "Test Tweet Title",
            url: URL(string: "https://example.com/posts/1"),
            contentHTML: "<p>Tweet body from RSS feed</p>"
        )
        let database = AppDatabase(
            feeds: [Feed(id: feedID, title: "Twitter Feed", feedURL: URL(string: "https://feeds.example.com/twitter/user/testuser")!)],
            entries: [entry],
            articleCaches: [entry.id: ArticleCache(entryID: entry.id, text: "Cached article", html: "<p>Cached article</p>", isSanitized: true)],
            readingStates: [:],
            artifacts: [],
            llmConfiguration: .default
        )
        let store = AppStore(testDatabase: database) { _ in fatalError("Unused in test") }

        let html = store.articleHTML(for: entry)

        XCTAssertTrue(html?.contains("Tweet body from RSS feed") == true)
        XCTAssertFalse(html?.contains("Cached article") == true)
    }

    @MainActor
    func testArbitraryIPAddressDoesNotOverrideCachedArticleForUnrelatedRoute() {
        let feedID = UUID()
        let entry = Entry(
            id: "arbitrary-ip-item-1",
            feedID: feedID,
            title: "Regular Article",
            url: URL(string: "https://example.com/posts/1"),
            contentHTML: "<p>Feed summary</p>"
        )
        let database = AppDatabase(
            feeds: [Feed(id: feedID, title: "Regular Feed", feedURL: URL(string: "http://192.0.2.1/regular/feed.xml")!)],
            entries: [entry],
            articleCaches: [entry.id: ArticleCache(entryID: entry.id, text: "Cached article", html: "<p>Cached article</p>", isSanitized: true)],
            readingStates: [:],
            artifacts: [],
            llmConfiguration: .default
        )
        let store = AppStore(testDatabase: database) { _ in fatalError("Unused in test") }

        let html = store.articleHTML(for: entry)

        XCTAssertTrue(html?.contains("Cached article") == true)
        XCTAssertFalse(html?.contains("Feed summary") == true)
    }

    @MainActor
    func testArticleFontSizeAdjustmentsAndClamping() {
        let defaults = UserDefaults.standard
        let key = "PaperRss.articleFontSize"
        let appearanceKey = "PaperRss.readerAppearance"
        let previousValue = defaults.object(forKey: key)
        let previousAppearance = defaults.object(forKey: appearanceKey)
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: appearanceKey)
        defer {
            if let previousValue {
                defaults.set(previousValue, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
            if let previousAppearance {
                defaults.set(previousAppearance, forKey: appearanceKey)
            } else {
                defaults.removeObject(forKey: appearanceKey)
            }
        }

        let store = AppStore(testDatabase: .empty) { _ in fatalError("Unused in test") }
        XCTAssertEqual(store.articleFontSize, 17)

        store.increaseArticleFontSize()
        XCTAssertEqual(store.articleFontSize, 18)

        store.decreaseArticleFontSize()
        XCTAssertEqual(store.articleFontSize, 17)

        // Test upper clamp bound (25)
        for _ in 0..<20 {
            store.increaseArticleFontSize()
        }
        XCTAssertEqual(store.articleFontSize, 25)

        // Test lower clamp bound (13)
        for _ in 0..<30 {
            store.decreaseArticleFontSize()
        }
        XCTAssertEqual(store.articleFontSize, 13)

        // Test reset to default 17
        store.resetArticleFontSize()
        XCTAssertEqual(store.articleFontSize, 17)
    }

    @MainActor
    func testBatchFeedOperations() throws {
        let feed1 = Feed(title: "Feed 1", feedURL: URL(string: "https://example.com/1.xml")!, folder: "Tech")
        let feed2 = Feed(title: "Feed 2", feedURL: URL(string: "https://example.com/2.xml")!, folder: "Tech")
        let feed3 = Feed(title: "Feed 3", feedURL: URL(string: "https://example.com/3.xml")!, folder: nil)
        let database = AppDatabase(feeds: [feed1, feed2, feed3], entries: [], articleCaches: [:], readingStates: [:], artifacts: [], llmConfiguration: .default)
        let store = AppStore(testDatabase: database) { _ in fatalError("Unused in test") }

        // 1. 测试批量移动分类
        store.setFeedFolder(feedIDs: [feed1.id, feed3.id], folder: "News")
        XCTAssertEqual(store.feeds.first(where: { $0.id == feed1.id })?.folder, "News")
        XCTAssertEqual(store.feeds.first(where: { $0.id == feed2.id })?.folder, "Tech")
        XCTAssertEqual(store.feeds.first(where: { $0.id == feed3.id })?.folder, "News")

        // 2. 测试批量获取 EntryListItems
        let items = store.entryListItems(feedIDs: [feed1.id, feed2.id])
        // 刚插入无文章，返回空数组
        XCTAssertTrue(items.isEmpty)

        // 3. 测试批量删除
        store.deleteFeeds([feed1.id, feed2.id])
        XCTAssertNil(store.feeds.first(where: { $0.id == feed1.id }))
        XCTAssertNil(store.feeds.first(where: { $0.id == feed2.id }))
        XCTAssertNotNil(store.feeds.first(where: { $0.id == feed3.id }))
    }

    func testAppLanguageResolvesEnglishAndChineseFallbackFromSystemPreference() {
        XCTAssertEqual(
            AppLanguage.system.resolvedLocalization(preferredLanguages: ["en-US", "zh-Hans"]),
            .en
        )
        XCTAssertEqual(
            AppLanguage.system.resolvedLocalization(preferredLanguages: ["zh-Hans", "en-US"]),
            .zhHans
        )
        XCTAssertEqual(
            AppLanguage.system.resolvedLocalization(preferredLanguages: ["ja-JP", "en-US"]),
            .zhHans
        )
        XCTAssertEqual(
            AppLanguage.system.resolvedLocalization(preferredLanguages: []),
            .zhHans
        )
    }

    func testExplicitAppLanguageOverridesSystemPreference() {
        XCTAssertEqual(
            AppLanguage.en.resolvedLocalization(preferredLanguages: ["zh-Hans"]),
            .en
        )
        XCTAssertEqual(
            AppLanguage.zhHans.resolvedLocalization(preferredLanguages: ["en-US"]),
            .zhHans
        )
    }

    func testEnglishCatalogProvidesApplicationOwnedCopy() {
        XCTAssertEqual(I18N.localized("今天", language: .zhHans), "今天")
        XCTAssertEqual(I18N.localized("今天", language: .en), "Today")
        XCTAssertEqual(I18N.localized("添加订阅", language: .en), "Add Feed")
        XCTAssertEqual(I18N.localized("慢读，深思", language: .zhHans), "慢读，深思")
        XCTAssertEqual(I18N.localized("慢读，深思", language: .en), "Read slowly. Think deeply.")
        XCTAssertEqual(
            I18N.localizedFormat("%lld 个订阅", arguments: [3], language: .en),
            "3 Feeds"
        )
    }

    @MainActor
    func testICloudSyncStatusTracksAppLanguageImmediately() {
        let store = AppStore(testDatabase: .empty) { _ in
            throw URLError(.badServerResponse)
        }

        store.appLanguage = .zhHans
        XCTAssertEqual(store.iCloudSyncStatus, "未启用")

        store.appLanguage = .en
        XCTAssertEqual(store.iCloudSyncStatus, "Disabled")
    }

    func testFeedRecordAndFeedCustomTitleAndRename() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("FeedRenameTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let db = try LibraryDatabase(databaseURL: tempDir.appendingPathComponent("library.sqlite"))
        let repo = FeedRepository(database: db)

        let feedID = UUID().uuidString
        let initialRecord = FeedRecord(
            id: feedID,
            accountID: "local-default",
            title: "Original Blog",
            customTitle: nil,
            originalTitle: "Original Blog",
            siteURL: nil,
            feedURL: "https://example.com/feed.xml",
            updatedAt: 100
        )

        try db.write { db in
            try AccountRecord(id: "local-default", type: "local", displayName: "Local", createdAt: 1, updatedAt: 1).save(db)
            try repo.saveFeed(initialRecord, in: db)
        }

        // 1. 查询模型：验证初始状态
        let model = try db.read { db in try repo.fetchFeedModel(id: feedID, in: db) }
        XCTAssertEqual(model?.title, "Original Blog")
        XCTAssertNil(model?.customTitle)
        XCTAssertEqual(model?.originalTitle, "Original Blog")

        // 2. 执行重命名
        try db.write { db in
            try repo.renameFeed(feedID: feedID, newTitle: "My Renamed Feed", in: db)
        }

        let renamedModel = try db.read { db in try repo.fetchFeedModel(id: feedID, in: db) }
        XCTAssertEqual(renamedModel?.title, "My Renamed Feed")
        XCTAssertEqual(renamedModel?.customTitle, "My Renamed Feed")
        XCTAssertEqual(renamedModel?.originalTitle, "Original Blog")

        // 3. 模拟 RSS 抓取刷新元数据：远端博客标题变更为 "Author Changed Title"
        try db.write { db in
            try repo.updateFeedMetadata(feedID: feedID, title: "Author Changed Title", in: db)
        }

        let afterRefreshModel = try db.read { db in try repo.fetchFeedModel(id: feedID, in: db) }
        XCTAssertEqual(afterRefreshModel?.title, "My Renamed Feed", "刷新时绝不能覆盖用户自定义的标题")
        XCTAssertEqual(afterRefreshModel?.customTitle, "My Renamed Feed")
        XCTAssertEqual(afterRefreshModel?.originalTitle, "Author Changed Title", "originalTitle 必须记录远端最新标题")

        // 4. 用户恢复为远端标题
        try db.write { db in
            try repo.renameFeed(feedID: feedID, newTitle: "Author Changed Title", in: db)
        }

        let revertedModel = try db.read { db in try repo.fetchFeedModel(id: feedID, in: db) }
        XCTAssertEqual(revertedModel?.title, "Author Changed Title")
        XCTAssertNil(revertedModel?.customTitle, "恢复后 customTitle 必须为 nil")
    }

    @MainActor
    func testAppStoreFeedRenameIntegration() async throws {
        let store = AppStore(testDatabase: .empty) { _ in
            FeedFetchResult.notModified(etag: nil, lastModified: nil)
        }
        let feed = try store.localProvider.addFeed(
            title: "Tech News",
            feedURL: URL(string: "https://example.com/tech.xml")!
        )
        store.reloadState()
        XCTAssertEqual(store.feeds.first(where: { $0.id == feed.id })?.title, "Tech News")

        // 重命名
        store.renameFeed(feed, to: "My Tech News")
        XCTAssertEqual(store.feeds.first(where: { $0.id == feed.id })?.title, "My Tech News")
    }
}

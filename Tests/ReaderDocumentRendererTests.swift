import XCTest
import Foundation
@testable import PaperRssCore

final class ReaderDocumentRendererTests: XCTestCase {

    func testNavigationIdentityIsEscapedAndIndependentOfRenderSignature() {
        let article = PreparedArticle(text: "hello", html: "<p>hello</p>", imageURLs: [], baseURL: nil, source: .feed)
        let identity = #"feed&"<index>'"#
        let first = ReaderDocumentRenderer.renderDocument(article: article, documentIdentity: identity, loadGeneration: 3)
        let second = ReaderDocumentRenderer.renderDocument(article: article, documentIdentity: identity, loadGeneration: 4)
        let plain = ReaderDocumentRenderer.renderDocument(article: article, documentIdentity: identity)
        XCTAssertTrue(first.html.contains(#"<meta name="paper-rss-load-generation" content="3">"#))
        XCTAssertTrue(first.html.contains(#"<meta name="paper-rss-document-identity" content="feed&amp;&quot;&lt;index&gt;&#39;">"#))
        XCTAssertTrue(second.html.contains(#"<meta name="paper-rss-load-generation" content="4">"#))
        XCTAssertEqual(first.renderSignature, second.renderSignature)
        XCTAssertFalse(plain.html.contains("paper-rss-document-identity"))
        XCTAssertFalse(plain.html.contains("paper-rss-load-generation"))
        let combining = ReaderDocumentRenderer.renderDocument(
            article: article, documentIdentity: "entry\"\u{301}id", loadGeneration: 5
        )
        XCTAssertTrue(combining.html.contains("content=\"entry&quot;\u{301}id\""))
    }

    func testCachedParagraphHTMLIsReusedUntilDynamicTranslationsArePresent() {
        let prepared = PreparedArticle(
            text: "正文", html: "<p>正文</p>", imageURLs: [], baseURL: nil, source: .feed,
            readerParagraphs: [ReaderParagraph(id: "p0", original: "正文")],
            annotatedHTML: "<p data-paper-rss-id=\"p0\" data-cached=\"true\">正文</p>"
        )
        let plain = ReaderDocumentRenderer.renderDocument(article: prepared, documentIdentity: "entry")
        XCTAssertTrue(plain.html.contains("data-cached=\"true\""))
        let translated = ReaderDocumentRenderer.renderDocument(
            article: prepared, documentIdentity: "entry",
            translations: [BilingualSegment(id: "p0", original: "正文", translation: "Body")]
        )
        XCTAssertTrue(translated.html.contains("Body"))
        XCTAssertFalse(translated.html.contains("data-cached"))
        let pending = ReaderDocumentRenderer.renderDocument(
            article: prepared, documentIdentity: "entry", pendingTranslationIDs: ["p0"]
        )
        XCTAssertTrue(pending.html.contains("paper-rss-translation-p0"))
        XCTAssertFalse(pending.html.contains("data-cached"))
    }

    private func article(
        _ html: String,
        baseURL: URL? = nil,
        features: ArticleFeatures = ArticleFeatures()
    ) -> PreparedArticle {
        PreparedArticle(
            text: html.plainText,
            html: html,
            imageURLs: [],
            baseURL: baseURL,
            source: .feed,
            features: features
        )
    }

    // MARK: - 1. Document Structure & CSP Integrity

    func testRenderHTMLDocumentIncludesStrictCSPAndProperDoctype() {
        let body = "<p>正文内容测试</p>"
        let document = ReaderDocumentRenderer.renderDocument(
            article: article(body, baseURL: URL(string: "https://example.com/articles/1")),
            documentIdentity: "entry-1",
            headerHTML: "<header><h1>标题</h1></header>",
            topInset: 24,
            fontSize: 18,
            extraStyleCSS: ".custom-class { color: red; }"
        )
        let doc = document.html

        XCTAssertTrue(doc.hasPrefix("<!doctype html>"))
        XCTAssertTrue(doc.contains("<meta charset=\"utf-8\">"))
        XCTAssertTrue(doc.contains("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"))
        XCTAssertTrue(doc.contains("http-equiv=\"Content-Security-Policy\""))
        XCTAssertTrue(doc.contains("default-src 'none'"))
        XCTAssertTrue(doc.contains("script-src 'none'"), "普通模式下脚本必须严格被 CSP 禁用")
        XCTAssertTrue(doc.contains("<style>:root { --paper-reader-top-inset: 24.0px; --paper-font-size: 18px; }"))
        XCTAssertTrue(doc.contains(".custom-class { color: red; }"))
        XCTAssertTrue(doc.contains("<body><header><h1>标题</h1></header><p data-paper-rss-id=\"p0\">正文内容测试</p></body>"))
        XCTAssertEqual(document.baseURL, URL(string: "https://example.com/articles/1"))
        XCTAssertEqual(document.features, ArticleFeatures(containsMath: false))
        XCTAssertFalse(document.renderSignature.isEmpty)
    }

    // MARK: - 2. Font Size & Inset Boundary Clamping

    func testFontSizeAndTopInsetBoundaries() {
        let docNegative = ReaderDocumentRenderer.renderDocument(
            article: article("<p>负向边距与异常字号测试</p>"),
            documentIdentity: "negative",
            topInset: -10,
            fontSize: 8
        ).html
        XCTAssertTrue(docNegative.contains("--paper-reader-top-inset: 0.0px"), "负数 inset 必须被约束为 0")
        XCTAssertTrue(docNegative.contains("--paper-font-size: 12px"), "过小字号必须被保底约束")

        let docOverlarge = ReaderDocumentRenderer.renderDocument(
            article: article("<p>过大字号测试</p>"),
            documentIdentity: "overlarge",
            topInset: 200,
            fontSize: 100
        ).html
        XCTAssertTrue(docOverlarge.contains("--paper-font-size: 36px"), "过大字号必须被上限约束")
    }

    // MARK: - 3. Math Feature Extension Point Preparation

    func testRenderHTMLDocumentWithMathFeaturePlaceholder() {
        let mathBody = "<p>公式 \\(E = mc^2\\)</p>"
        let docMath = ReaderDocumentRenderer.renderDocument(
            article: article(mathBody, features: ArticleFeatures(containsMath: true)),
            documentIdentity: "math"
        ).html
        XCTAssertTrue(docMath.contains("公式 \\(E = mc^2\\)</p>"))
    }

    // MARK: - 4. Referrer Policy for Hotlink-Protected Image CDNs

    func testRenderHTMLDocumentEmitsReferrerPolicyForSubresources() {
        let doc = ReaderDocumentRenderer.renderDocument(
            article: article("<p>正文</p><img src=\"https://cdn.example.com/a.jpg\">"),
            documentIdentity: "referrer"
        ).html
        XCTAssertTrue(doc.contains("<meta name=\"referrer\" content=\"strict-origin-when-cross-origin\">"),
                      "跨域子资源不得收到文章完整路径或 query")
    }

    func testRenderSignatureTracksOnlyFullReloadInputs() {
        let first = ReaderDocumentRenderer.renderDocument(
            article: article("<p>初始正文和动态摘要 A</p>", baseURL: URL(string: "https://example.com/a")),
            documentIdentity: "entry-a",
            headerHTML: "<header>摘要 A</header>",
            topInset: 84,
            fontSize: 16
        )
        let dynamicUpdate = ReaderDocumentRenderer.renderDocument(
            article: article("<p>初始正文和动态摘要 A</p>", baseURL: URL(string: "https://example.com/a")),
            documentIdentity: "entry-a",
            translations: [BilingualSegment(id: "p0", original: "初始正文和动态摘要 A", translation: "增量译文")],
            headerHTML: "<header>流式摘要 B</header>",
            topInset: 64,
            fontSize: 20
        )
        let newArticle = ReaderDocumentRenderer.renderDocument(
            article: article(
                "<p>另一篇正文</p>",
                baseURL: URL(string: "https://example.com/b"),
                features: ArticleFeatures(containsMath: true)
            ),
            documentIdentity: "entry-b"
        )

        XCTAssertEqual(first.renderSignature, dynamicUpdate.renderSignature, "摘要、inset 和字号使用增量更新，不应触发整页重载")
        XCTAssertNotEqual(first.renderSignature, newArticle.renderSignature)
    }

    func testRendererRejectsUnsafeBaseURLSchemes() {
        let document = ReaderDocumentRenderer.renderDocument(
            article: article("<p>正文</p>", baseURL: URL(string: "file:///private/secret")),
            documentIdentity: "unsafe-base"
        )

        XCTAssertNil(document.baseURL)
    }

    // MARK: - 5. Root Class Marker for Dark-Scheme Figure Inversion

    func testRootClassNameMarkerIsEscapedAndOptional() {
        let dark = ReaderDocumentRenderer.renderDocument(
            article: article("<p>正文</p>"),
            documentIdentity: "dark-scheme",
            rootClassName: "paper-scheme-dark"
        ).html
        XCTAssertTrue(dark.contains("<html class=\"paper-scheme-dark\"><head>"))

        let plain = ReaderDocumentRenderer.renderDocument(
            article: article("<p>正文</p>"),
            documentIdentity: "plain-scheme"
        ).html
        XCTAssertTrue(plain.contains("<html><head>"), "缺省不输出 class 属性")

        let escaped = ReaderDocumentRenderer.renderDocument(
            article: article("<p>正文</p>"),
            documentIdentity: "escaped-scheme",
            rootClassName: "\" onload=alert(1) <x> & '"
        ).html
        XCTAssertTrue(escaped.contains(
            "<html class=\"&quot; onload=alert(1) &lt;x&gt; &amp; &#39;\"><head>"
        ), "属性值必须转义，不能逃出 class 属性")
    }
}

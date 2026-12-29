import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct ReaderDocument: Sendable, Equatable {
    public let html: String
    public let baseURL: URL?
    public let features: ArticleFeatures
    public let renderSignature: String

    public init(html: String, baseURL: URL?, features: ArticleFeatures, renderSignature: String) {
        self.html = html
        self.baseURL = baseURL
        self.features = features
        self.renderSignature = renderSignature
    }
}

/// 负责将准备好的文章内容、头部元数据、排版参数和安全策略组装为完整 Reader HTML 文档的单一权威渲染器。
public enum ReaderDocumentRenderer: Sendable {
    public enum ResourcePolicy: Sendable { case standard, localArchive }

    /// 严格的 CSP 安全策略，默认禁止外链脚本、嵌入对象和跨域连接，保证 WebKit 渲染环境安全沙箱化。
    public static let standardCSP = "default-src 'none'; img-src http: https: data: blob:; style-src 'unsafe-inline'; font-src 'none'; media-src http: https: data: blob:; object-src 'none'; frame-src 'none'; connect-src 'none'; script-src 'none'; base-uri 'none'; form-action 'none'"
    public static let localArchiveCSP = "default-src 'none'; img-src data:; style-src 'unsafe-inline'; font-src 'none'; media-src 'none'; object-src 'none'; frame-src 'none'; connect-src 'none'; script-src 'none'; base-uri 'none'; form-action 'none'"

    public static func renderSignature(for article: PreparedArticle, documentIdentity: String) -> String {
        let safeBaseURL = article.baseURL.flatMap { url -> URL? in
            guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme) else { return nil }
            return url
        }
        return [
            documentIdentity,
            article.html.stableDigest,
            safeBaseURL?.absoluteString ?? "",
            article.features.containsMath ? "math" : "plain"
        ].joined(separator: "|").stableDigest
    }

    /// 组装完整 Reader HTML 文档
    public static func renderDocument(
        article: PreparedArticle,
        documentIdentity: String,
        loadGeneration: Int? = nil,
        translations: [BilingualSegment] = [],
        pendingTranslationIDs: Set<String> = [],
        headerHTML: String = "",
        topInset: Double = 0,
        fontSize: Int = 16,
        extraStyleCSS: String? = nil,
        rootClassName: String = "",
        resourcePolicy: ResourcePolicy = .standard
    ) -> ReaderDocument {
        let safeInset = max(0.0, topInset)
        let clampedFontSize = min(36, max(12, fontSize))
        let customCSS = extraStyleCSS ?? ""
        let safeBaseURL = article.baseURL.flatMap { url -> URL? in
            guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme) else { return nil }
            return url
        }
        let csp = resourcePolicy == .localArchive ? localArchiveCSP : standardCSP
        let signature = renderSignature(for: article, documentIdentity: documentIdentity)
        let renderSignature = resourcePolicy == .localArchive ? [signature, csp].joined(separator: "|").stableDigest : signature
        let renderedBodyHTML: String
        if translations.isEmpty, pendingTranslationIDs.isEmpty, let annotatedHTML = article.annotatedHTML {
            renderedBodyHTML = annotatedHTML
        } else {
            renderedBodyHTML = ArticleExtractor.insertingInlineTranslations(
                into: article.html,
                segments: translations,
                pendingIDs: pendingTranslationIDs
            )
        }

        // 与文档一起组装，避免在主线程为插入导航标识再次扫描和复制整篇 HTML。
        let navigationMetadata = loadGeneration.map { generation in
            "<meta name=\"paper-rss-load-generation\" content=\"\(generation)\"><meta name=\"paper-rss-document-identity\" content=\"\(htmlAttributeEscaped(documentIdentity))\">"
        } ?? ""
        let html = """
        <!doctype html>
        <html\(rootClassName.isEmpty ? "" : " class=\"\(htmlAttributeEscaped(rootClassName))\"")><head>\(navigationMetadata)
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="\(csp)">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>:root { --paper-reader-top-inset: \(safeInset)px; --paper-font-size: \(clampedFontSize)px; }\(customCSS)</style>
        </head><body>\(headerHTML)\(renderedBodyHTML)</body></html>
        """
        return ReaderDocument(
            html: html,
            baseURL: safeBaseURL,
            features: article.features,
            renderSignature: renderSignature
        )
    }

    /// 属性值转义（`&`、`"`、`<`、`>`、`'`）：Core 无现成的属性转义助手。
    private static func htmlAttributeEscaped(_ value: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(value.utf8.count)
        // A quote followed by a combining mark is one Swift Character, but still
        // closes an attribute in HTML. Escape the individual scalar.
        for scalar in value.unicodeScalars {
            switch scalar {
            case "&": escaped += "&amp;"
            case "\"": escaped += "&quot;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            case "'": escaped += "&#39;"
            default: escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
    }
}

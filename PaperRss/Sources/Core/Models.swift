import Foundation

public enum FeedRefreshInterval: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case manual
    case thirtyMinutes
    case oneHour
    case twoHours
    case fourHours
    case eightHours

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .manual: I18N.localized("仅手动")
        case .thirtyMinutes: I18N.localized("每 30 分钟")
        case .oneHour: I18N.localized("每小时")
        case .twoHours: I18N.localized("每 2 小时")
        case .fourHours: I18N.localized("每 4 小时")
        case .eightHours: I18N.localized("每 8 小时")
        }
    }

    public var seconds: TimeInterval? {
        switch self {
        case .manual: nil
        case .thirtyMinutes: 30 * 60
        case .oneHour: 60 * 60
        case .twoHours: 2 * 60 * 60
        case .fourHours: 4 * 60 * 60
        case .eightHours: 8 * 60 * 60
        }
    }

    public var detail: String {
        switch self {
        case .manual: I18N.localized("应用保持打开时不自动刷新；打开应用时仍会按上方开关刷新。")
        default: I18N.localized("应用保持打开时按此频率检查订阅；系统后台刷新时间可能会有所延迟。")
        }
    }
}

public enum FeedRefreshStatus: Equatable, Sendable {
    case idle
    case refreshing
    case completed(updatedFeeds: Int, finishedAt: Date)
    case failed(message: String, finishedAt: Date)
}

public enum FeedRefreshOrigin: String, CaseIterable, Hashable, Sendable {
    case launch
    case scheduled
    case manual
    case agent
    case subscriptionManagement
    case systemBackground
}

public struct FeedRefreshOutcome: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let origin: FeedRefreshOrigin
    public let newUnreadEntries: [Entry]
    public let updatedFeedCount: Int
    public let failedFeedCount: Int
    public let finishedAt: Date

    public init(
        id: UUID = UUID(),
        origin: FeedRefreshOrigin,
        newUnreadEntries: [Entry],
        updatedFeedCount: Int,
        failedFeedCount: Int,
        finishedAt: Date
    ) {
        self.id = id
        self.origin = origin
        self.newUnreadEntries = newUnreadEntries
        self.updatedFeedCount = updatedFeedCount
        self.failedFeedCount = failedFeedCount
        self.finishedAt = finishedAt
    }
}

public struct Feed: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var customTitle: String?
    public var originalTitle: String?
    public var siteURL: URL?
    public var feedURL: URL
    public var folder: String?
    public var etag: String?
    public var lastModified: String?
    public var lastRefreshedAt: Date?
    public var isDeleted: Bool
    public var updatedAt: Date
    /// The icon advertised by the feed itself. For RSSHub Twitter/X routes
    /// this is the account owner's profile image, which the reader prefers
    /// over the generic twitter.com favicon.
    public var storedIconURL: URL?

    public init(id: UUID = UUID(), title: String, customTitle: String? = nil, originalTitle: String? = nil, siteURL: URL? = nil, feedURL: URL, folder: String? = nil, etag: String? = nil, lastModified: String? = nil, lastRefreshedAt: Date? = nil, isDeleted: Bool = false, updatedAt: Date = .now, storedIconURL: URL? = nil) {
        self.id = id
        self.title = title
        self.customTitle = customTitle
        self.originalTitle = originalTitle
        self.siteURL = siteURL
        self.feedURL = feedURL
        self.folder = folder
        self.etag = etag
        self.lastModified = lastModified
        self.lastRefreshedAt = lastRefreshedAt
        self.isDeleted = isDeleted
        self.updatedAt = updatedAt
        self.storedIconURL = storedIconURL
    }

    public var iconURL: URL? {
        // Keep the icon advertised by the feed for every source, not only
        // Twitter/X. Some feeds provide a real logo while the generic
        // favicon service returns a globe or another placeholder.
        if let storedIconURL, !storedIconURL.absoluteString.lowercased().contains("f.php") {
            return storedIconURL
        }

        let candidateHost = siteURL?.host ?? feedURL.host
        guard let host = candidateHost?.lowercased() else { return nil }
        // Special case for Twitter / X via RSSHub
        let path = feedURL.path.lowercased()
        if host.contains("twitter.com") || host.contains("x.com") || path.contains("/twitter/") || path.hasPrefix("/twitter") || path.contains("/x/") {
            // RSSHub publishes the account owner's avatar as the feed image.
            // The bird favicon remains the fallback until refresh.
            return URL(string: "https://abs.twimg.com/favicons/twitter.3.ico")
        }
        return URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=64")
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, customTitle, originalTitle, siteURL, feedURL, folder, etag, lastModified
        case lastRefreshedAt, isDeleted, updatedAt, storedIconURL
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? "未命名订阅"
        siteURL = try container.decodeIfPresent(URL.self, forKey: .siteURL)
        customTitle = try container.decodeIfPresent(String.self, forKey: .customTitle)
        originalTitle = try container.decodeIfPresent(String.self, forKey: .originalTitle)
        feedURL = try container.decode(URL.self, forKey: .feedURL)
        folder = try container.decodeIfPresent(String.self, forKey: .folder)
        etag = try container.decodeIfPresent(String.self, forKey: .etag)
        lastModified = try container.decodeIfPresent(String.self, forKey: .lastModified)
        lastRefreshedAt = try container.decodeIfPresent(Date.self, forKey: .lastRefreshedAt)
        isDeleted = try container.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .now
        storedIconURL = try container.decodeIfPresent(URL.self, forKey: .storedIconURL)
    }
}

public struct Entry: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var feedID: UUID
    public var title: String
    public var author: String?
    public var url: URL?
    public var publishedAt: Date?
    public var summary: String
    public var contentHTML: String?
    public var previewImageURL: URL?
    public var isRead: Bool
    public var isStarred: Bool
    public var updatedAt: Date

    public init(id: String, feedID: UUID, title: String, author: String? = nil, url: URL? = nil, publishedAt: Date? = nil, summary: String = "", contentHTML: String? = nil, isRead: Bool = false, isStarred: Bool = false, updatedAt: Date = .now, previewImageURL: URL? = nil) {
        self.id = id
        self.feedID = feedID
        self.title = title
        self.author = author
        self.url = url
        self.publishedAt = publishedAt
        self.summary = summary
        self.contentHTML = contentHTML
        self.previewImageURL = previewImageURL
        self.isRead = isRead
        self.isStarred = isStarred
        self.updatedAt = updatedAt
    }

    public var sourceText: String {
        let candidate = contentHTML?.plainText ?? summary.plainText
        return candidate.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The small, immutable value used by the middle article list.
public struct EntryListItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let feedID: UUID
    public let title: String
    public let url: URL?
    public let summaryPreview: String
    public let sourceTitle: String
    public let feedIconURL: URL?
    public let previewImageURL: URL?
    public let publishedAt: Date?
    public var isRead: Bool
    public var isStarred: Bool
    public let accountID: String
    public let accountType: String
    public let accountDisplayName: String
    /// 在投影构造时计算一次，避免 SwiftUI 每次重绘行时重复执行正则。
    public let summaryIsVisible: Bool

    public var accountSourceBadge: String {
        if accountType == AccountType.local.rawValue || accountID == "local-default" {
            return I18N.localized("本机")
        }
        if !accountDisplayName.isEmpty {
            return accountDisplayName
        }
        return I18N.localized("FreshRSS")
    }

    public var isSummaryVisible: Bool {
        summaryIsVisible
    }

    public static func shouldShowSummary(title: String, summary: String) -> Bool {
        let normTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        let normSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)

        guard !normSummary.isEmpty else { return false }
        guard !normTitle.isEmpty else { return true }

        // 1. 完全相同
        if normSummary == normTitle {
            return false
        }

        // 2. 合成标题前缀截断 (以 … 或 ... 结尾)
        let strippedTitle: String
        if normTitle.hasSuffix("…") {
            strippedTitle = String(normTitle.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if normTitle.hasSuffix("...") {
            strippedTitle = String(normTitle.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            strippedTitle = ""
        }

        if !strippedTitle.isEmpty && normSummary.hasPrefix(strippedTitle) {
            return false
        }

        return true
    }

    public init(
        id: String,
        feedID: UUID,
        title: String,
        url: URL? = nil,
        summaryPreview: String = "",
        sourceTitle: String,
        feedIconURL: URL? = nil,
        publishedAt: Date? = nil,
        isRead: Bool = false,
        isStarred: Bool = false,
        accountID: String = "local-default",
        accountType: String = AccountType.local.rawValue,
        accountDisplayName: String = "Local",
        summaryIsVisible: Bool? = nil,
        previewImageURL: URL? = nil
    ) {
        self.id = id
        self.feedID = feedID
        self.title = title
        self.url = url
        self.summaryPreview = summaryPreview
        self.sourceTitle = sourceTitle
        self.feedIconURL = feedIconURL
        self.previewImageURL = previewImageURL
        self.publishedAt = publishedAt
        self.isRead = isRead
        self.isStarred = isStarred
        self.accountID = accountID
        self.accountType = accountType
        self.accountDisplayName = accountDisplayName
        self.summaryIsVisible = summaryIsVisible ?? Self.shouldShowSummary(title: title, summary: summaryPreview)
    }

    public init(entry: Entry, sourceTitle: String, feedIconURL: URL? = nil, previewCharacterLimit: Int = 240, accountID: String = "local-default", accountType: String = AccountType.local.rawValue, accountDisplayName: String = "Local") {
        id = entry.id
        feedID = entry.feedID
        title = entry.title
        url = entry.url
        summaryPreview = String(entry.summary.prefix(previewCharacterLimit))
        previewImageURL = entry.previewImageURL
        self.sourceTitle = sourceTitle
        self.feedIconURL = feedIconURL
        publishedAt = entry.publishedAt
        isRead = entry.isRead
        isStarred = entry.isStarred
        self.accountID = accountID
        self.accountType = accountType
        self.accountDisplayName = accountDisplayName
        summaryIsVisible = Self.shouldShowSummary(title: title, summary: summaryPreview)
    }

    /// 保留身份与派生字段，仅替换标题/摘要。用于按译文排版/测量：
    /// `summaryIsVisible` 沿用原判定，摘要显隐不因译文长度跳动。
    public func withTitle(_ title: String, summary: String? = nil) -> EntryListItem {
        EntryListItem(
            id: id,
            feedID: feedID,
            title: title,
            url: url,
            summaryPreview: summary ?? summaryPreview,
            sourceTitle: sourceTitle,
            feedIconURL: feedIconURL,
            publishedAt: publishedAt,
            isRead: isRead,
            isStarred: isStarred,
            accountID: accountID,
            accountType: accountType,
            accountDisplayName: accountDisplayName,
            summaryIsVisible: summaryIsVisible,
            previewImageURL: previewImageURL
        )
    }
}

public struct ArticleCache: Codable, Hashable, Sendable {
    /// Revision 2: sanitizer now preserves language-annotating `class` on `<code>`
    /// (feed 语言标注此前被整体剥离，导致阅读器代码高亮无从消费)，缓存需重清洗。
    /// Revision 3: sanitizer 剔除 Twitter 作者头像（pbs.twimg.com/profile_images/）。
    /// x.com 网页抽取曾把头像壳写进缓存正文首块，需重清洗以自愈。
    /// Revision 4: 特殊自包含 feed（Twitter/RSSHub）的 revision 刷新改走 feed 候选，
    /// 不再网页升级。此前的 x.com 抽取缓存携带作者行/时间戳/Views/互动数等
    /// 页面 chrome，需重清洗换回干净推文正文。
    /// Revision 5: sanitizer 将 Twitter/RSSHub 引用推文容器（rsshub-quote）归一化为受控类 paper-quote-card，
    /// 旧缓存需重清洗以自愈显示方块卡片容器。
    /// Revision 6: 修复 srcset 逗号切分（Substack 型 CDN 图片被截断成 404 地址）
    /// 与「正文容器选到碎片」导致的网页降级（页面 chrome 混入正文）；旧缓存需重清洗以恢复图片与干净正文。
    /// Revision 7: 网页兜底路径新增通用交互式 chrome 裁剪（站点导航、作者行、
    /// 点赞/分享工具栏、订阅 CTA）；付费文章等弱 Feed 场景此前会把页面 chrome 写进缓存，需重清洗。
    public static let currentNormalizationRevision = 7

    public var entryID: String
    public var text: String
    public var html: String?
    public var imageURLs: [URL]
    public var fetchedAt: Date
    public var sourceURL: URL?
    public var isSanitized: Bool
    public var normalizationRevision: Int
    public var languageHints: [ArticleLanguageHint]

    public init(
        entryID: String,
        text: String,
        html: String? = nil,
        imageURLs: [URL] = [],
        fetchedAt: Date = .now,
        sourceURL: URL? = nil,
        isSanitized: Bool = false,
        normalizationRevision: Int = ArticleCache.currentNormalizationRevision,
        languageHints: [ArticleLanguageHint] = []
    ) {
        self.entryID = entryID
        self.text = text
        self.html = html
        self.imageURLs = imageURLs
        self.fetchedAt = fetchedAt
        self.sourceURL = sourceURL
        self.isSanitized = isSanitized
        self.normalizationRevision = normalizationRevision
        self.languageHints = languageHints
    }

    private enum CodingKeys: String, CodingKey {
        case entryID, text, html, imageURLs, fetchedAt, sourceURL, isSanitized, normalizationRevision, languageHints
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entryID = try container.decode(String.self, forKey: .entryID)
        text = try container.decode(String.self, forKey: .text)
        html = try container.decodeIfPresent(String.self, forKey: .html)
        imageURLs = try container.decodeIfPresent([URL].self, forKey: .imageURLs) ?? []
        fetchedAt = try container.decodeIfPresent(Date.self, forKey: .fetchedAt) ?? .distantPast
        sourceURL = try container.decodeIfPresent(URL.self, forKey: .sourceURL)
        isSanitized = try container.decodeIfPresent(Bool.self, forKey: .isSanitized) ?? false
        languageHints = try container.decodeIfPresent([ArticleLanguageHint].self, forKey: .languageHints) ?? []
        normalizationRevision = try container.decodeIfPresent(Int.self, forKey: .normalizationRevision) ?? 0
    }
}

public struct ReadingState: Codable, Hashable, Sendable {
    public var entryID: String
    public var isRead: Bool
    public var isStarred: Bool
    public var updatedAt: Date

    public init(entryID: String, isRead: Bool, isStarred: Bool, updatedAt: Date = .now) {
        self.entryID = entryID
        self.isRead = isRead
        self.isStarred = isStarred
        self.updatedAt = updatedAt
    }
}

public enum AIArtifactKind: String, Codable, CaseIterable, Sendable {
    case translation
    case bilingual
    case summary
    /// A compact, reusable memo of the article. It is generated once per
    /// article/model/language/prompt version and reused by selection questions.
    case articleContext
    case selectionExplanation
    /// Kept only so databases created by older builds continue to decode.
    /// The whole-article interpretation feature is no longer exposed or run.
    case interpretation

    public var title: String {
        switch self {
        case .translation: I18N.localized("全文翻译")
        case .bilingual: I18N.localized("上下对照")
        case .summary: I18N.localized("AI 总结")
        case .articleContext: I18N.localized("文章上下文缓存")
        case .selectionExplanation: I18N.localized("选中文字解释")
        case .interpretation: I18N.localized("旧版 AI 解读")
        }
    }
}

public struct BilingualSegment: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var original: String
    public var translation: String
    public var providerID: String?
    public var modelID: String?
    public var configurationFingerprint: String?

    public init(
        id: String,
        original: String,
        translation: String,
        providerID: String? = nil,
        modelID: String? = nil,
        configurationFingerprint: String? = nil
    ) {
        self.id = id
        self.original = original
        self.translation = translation
        self.providerID = providerID
        self.modelID = modelID
        self.configurationFingerprint = configurationFingerprint
    }
}

/// A stable, reader-visible source block. IDs are derived from document order
/// so WebKit can report exactly which paragraphs are on screen without sending
/// the entire article to the translation service.
public struct ReaderParagraph: Hashable, Identifiable, Sendable {
    public let id: String
    public let original: String

    public init(id: String, original: String) {
        self.id = id
        self.original = original
    }
}

/// A compact DOM anchor for a sentence explained by the reader. Keeping the
/// paragraph ID and UTF-16 offsets lets a newly loaded WebView restore the
/// annotation icon without storing or re-rendering article HTML.
public struct AISelectionAnchor: Codable, Hashable, Sendable {
    public var paragraphID: String
    public var startOffset: Int
    public var endOffset: Int

    public init(paragraphID: String, startOffset: Int, endOffset: Int) {
        self.paragraphID = paragraphID
        self.startOffset = startOffset
        self.endOffset = endOffset
    }
}

public struct AIArtifact: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var entryID: String
    public var kind: AIArtifactKind
    public var contentHash: String
    public var model: String
    public var targetLanguage: String
    public var promptVersion: Int
    public var providerID: String?
    public var configurationFingerprint: String?
    public var content: String
    public var segments: [BilingualSegment]
    public var selectionText: String?
    public var selectionArticleHash: String?
    public var selectionAnchor: AISelectionAnchor?
    public var isComplete: Bool
    public var isDeleted: Bool
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), entryID: String, kind: AIArtifactKind, contentHash: String, model: String, targetLanguage: String, promptVersion: Int = 1, providerID: String? = nil, configurationFingerprint: String? = nil, content: String = "", segments: [BilingualSegment] = [], selectionText: String? = nil, selectionArticleHash: String? = nil, selectionAnchor: AISelectionAnchor? = nil, isComplete: Bool = false, isDeleted: Bool = false, createdAt: Date = .now, updatedAt: Date = .now) {
        self.id = id
        self.entryID = entryID
        self.kind = kind
        self.contentHash = contentHash
        self.model = model
        self.targetLanguage = targetLanguage
        self.promptVersion = promptVersion
        self.providerID = providerID
        self.configurationFingerprint = configurationFingerprint
        self.content = content
        self.segments = segments
        self.selectionText = selectionText
        self.selectionArticleHash = selectionArticleHash
        self.selectionAnchor = selectionAnchor
        self.isComplete = isComplete
        self.isDeleted = isDeleted
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, entryID, kind, contentHash, model, targetLanguage, promptVersion
        case providerID, configurationFingerprint
        case content, segments, selectionText, selectionArticleHash, selectionAnchor
        case isComplete, isDeleted, createdAt, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        entryID = try container.decode(String.self, forKey: .entryID)
        kind = try container.decode(AIArtifactKind.self, forKey: .kind)
        contentHash = try container.decode(String.self, forKey: .contentHash)
        model = try container.decode(String.self, forKey: .model)
        targetLanguage = try container.decode(String.self, forKey: .targetLanguage)
        promptVersion = try container.decodeIfPresent(Int.self, forKey: .promptVersion) ?? 1
        providerID = try container.decodeIfPresent(String.self, forKey: .providerID)
        configurationFingerprint = try container.decodeIfPresent(String.self, forKey: .configurationFingerprint)
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? ""
        segments = try container.decodeIfPresent([BilingualSegment].self, forKey: .segments) ?? []
        selectionText = try container.decodeIfPresent(String.self, forKey: .selectionText)
        selectionArticleHash = try container.decodeIfPresent(String.self, forKey: .selectionArticleHash)
        selectionAnchor = try container.decodeIfPresent(AISelectionAnchor.self, forKey: .selectionAnchor)
        isComplete = try container.decodeIfPresent(Bool.self, forKey: .isComplete) ?? false
        isDeleted = try container.decodeIfPresent(Bool.self, forKey: .isDeleted) ?? false
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }
}

public struct LLMConfiguration: Codable, Hashable, Sendable {
    public var providerName: String
    public var providerDescription: String
    public var baseURL: String
    public var model: String
    public var reasoningMode: String
    public var reasoningProtocol: AIReasoningProtocol = .automatic
    public var reasoningMetadata: AIReasoningMetadata?
    public var temperature: Double
    public var targetLanguage: String
    public var allowInsecureLocalEndpoint: Bool
    public var showsAISummary: Bool
    public var automaticallyGenerateSummary: Bool
    public var showsSelectionExplanation: Bool
    public var showsSelectionAsk: Bool
    public var showsSelectionTranslation: Bool

    public var customPrompt: String
    public var providerKind: AIProviderKind?
    public var adaptation: AIModelAdaptation

    public static let `default` = LLMConfiguration(baseURL: "https://api.openai.com/v1", model: "gpt-6-luna", temperature: 0.2, targetLanguage: "简体中文", allowInsecureLocalEndpoint: false, showsAISummary: true, automaticallyGenerateSummary: false, showsSelectionExplanation: true, showsSelectionAsk: true, showsSelectionTranslation: true, customPrompt: "")

    /// DeepSeek's OpenAI-compatible endpoint expects the API root here.  The
    /// service appends `/chat/completions` itself, so users never need to guess
    /// whether to include `/v1` or the operation path.
    public static let deepSeek = LLMConfiguration(
        providerName: "DeepSeek",
        providerDescription: "DeepSeek OpenAI 兼容接口",
        baseURL: "https://api.deepseek.com",
        model: "deepseek-v4-flash",
        reasoningMode: "自动",
        temperature: 0.2,
        targetLanguage: "简体中文",
        allowInsecureLocalEndpoint: false,
        showsAISummary: true,
        automaticallyGenerateSummary: false,
        showsSelectionExplanation: true,
        showsSelectionAsk: true,
        showsSelectionTranslation: true,
        customPrompt: ""
    )

    public var usesDeepSeekAPI: Bool {
        reasoningCapabilities.wireProtocol == .deepSeek
    }

    public var usesGeminiAPI: Bool { reasoningCapabilities.wireProtocol == .gemini }
    public var supportsDisablingReasoning: Bool { reasoningCapabilities.canDisable }

    /// 官方 OpenAI 端点：https、`api.openai.com`、默认/443 端口、精确 `/v1`（可带尾斜杠）。
    /// scheme/host 大小写无关，但不接受 query、fragment、userinfo 或其他路径，
    /// 不能仅凭模型名把未知网关当作官方端点。
    static func isOfficialOpenAIEndpoint(_ baseURL: String) -> Bool {
        guard let endpoint = URLComponents(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              endpoint.scheme?.lowercased() == "https",
              endpoint.host?.lowercased() == "api.openai.com",
              endpoint.port == nil || endpoint.port == 443,
              endpoint.path == "/v1" || endpoint.path == "/v1/",
              endpoint.query == nil,
              endpoint.fragment == nil,
              endpoint.user == nil else { return false }
        return true
    }

    static func isOfficialOpenAILuna(modelID: String, baseURL: String) -> Bool {
        modelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "gpt-6-luna"
            && isOfficialOpenAIEndpoint(baseURL)
    }

    /// 聊天请求是否省略 `temperature`。默认仍发送配置值（0.2）。
    /// 这里只列传上去会 400，或官方要求不要传该字段的模型：
    /// 官方 Gemini 且 id 以 `gemini-3` 开头（字段已废弃）；
    /// Moonshot 官方 `/v1` 接口上的 `kimi-k2.5`、`kimi-k2.6`、`kimi-k2.7`、`kimi-k2-thinking`、`kimi-k3`
    ///（温度由服务端固定；`kimi-k2.6` 思考开启为 1.0、关闭为 0.6，不能写死 1）；
    /// OpenAI 官方端点上的 `gpt-6-luna` 在推理开启（自动档默认 medium 或显式 effort）时省略，
    /// 显式关闭推理（`reasoning_effort: none`）时才发送配置的采样温度。
    /// 未知网关及自托管同名模型保留配置值，不能仅凭模型名推断端点约束。
    /// 名单随模型 API 变化，改约束时同步更新本函数、architecture.md 的温度说明和对应测试。
    /// https://platform.kimi.ai/docs/api/models-overview
    static func omitsSamplingTemperature(modelID: String, baseURL: String, usesGeminiAPI: Bool, reasoningMode: String = "自动") -> Bool {
        let id = modelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if usesGeminiAPI && id.hasPrefix("gemini-3") { return true }
        if isOfficialOpenAILuna(modelID: id, baseURL: baseURL) {
            return AIReasoningCapabilities.canonical(
                reasoningMode.trimmingCharacters(in: .whitespacesAndNewlines)
            ) != "关闭"
        }
        guard let endpoint = URLComponents(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              endpoint.scheme?.lowercased() == "https",
              ["api.moonshot.cn", "api.moonshot.ai"].contains(endpoint.host?.lowercased() ?? ""),
              endpoint.port == nil || endpoint.port == 443,
              endpoint.path == "/v1" || endpoint.path == "/v1/" else { return false }
        let leaf = id.split(separator: "/").last.map(String.init) ?? id
        let fixedFamilies = ["kimi-k2.5", "kimi-k2.6", "kimi-k2.7", "kimi-k2-thinking", "kimi-k3"]
        return fixedFamilies.contains { leaf == $0 || leaf.hasPrefix($0 + "-") }
    }

    public init(providerName: String = "OpenAI 兼容接口", providerDescription: String = "用于翻译、总结和解读文章", baseURL: String, model: String, reasoningMode: String = "自动", temperature: Double, targetLanguage: String, allowInsecureLocalEndpoint: Bool, showsAISummary: Bool = true, automaticallyGenerateSummary: Bool = false, showsSelectionExplanation: Bool = true, showsSelectionAsk: Bool = true, showsSelectionTranslation: Bool = true, customPrompt: String = "", providerKind: AIProviderKind? = nil, adaptation: AIModelAdaptation = .automatic) {
        self.providerName = providerName
        self.providerDescription = providerDescription
        self.baseURL = baseURL
        self.model = model
        self.reasoningMode = reasoningMode
        self.temperature = temperature
        self.targetLanguage = targetLanguage
        self.allowInsecureLocalEndpoint = allowInsecureLocalEndpoint
        self.showsAISummary = showsAISummary
        self.automaticallyGenerateSummary = automaticallyGenerateSummary
        self.showsSelectionExplanation = showsSelectionExplanation
        self.showsSelectionAsk = showsSelectionAsk
        self.showsSelectionTranslation = showsSelectionTranslation
        self.customPrompt = customPrompt
        self.providerKind = providerKind
        self.adaptation = adaptation
    }

    private enum CodingKeys: String, CodingKey { case providerName, providerDescription, baseURL, model, reasoningMode, temperature, targetLanguage, allowInsecureLocalEndpoint, showsAISummary, automaticallyGenerateSummary, showsSelectionExplanation, showsSelectionAsk, showsSelectionTranslation, customPrompt, providerKind, adaptation, reasoningProtocol, reasoningMetadata }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        providerName = try container.decodeIfPresent(String.self, forKey: .providerName) ?? "OpenAI 兼容接口"
        providerDescription = try container.decodeIfPresent(String.self, forKey: .providerDescription) ?? "用于翻译、总结和解读文章"
        baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? "https://api.openai.com/v1"
        // 缺失模型时仅官方 OpenAI 端点回退到新默认 Luna；第三方端点保留旧回退常量，
        // 与旧持久化数据兼容，之后由共享归一化按原始端点决定是否迁移。
        model = try container.decodeIfPresent(String.self, forKey: .model)
            ?? (Self.isOfficialOpenAIEndpoint(baseURL) ? "gpt-6-luna" : "gpt-4o-mini")
        reasoningMode = try container.decodeIfPresent(String.self, forKey: .reasoningMode) ?? "自动"
        temperature = try container.decodeIfPresent(Double.self, forKey: .temperature) ?? 0.2
        targetLanguage = try container.decodeIfPresent(String.self, forKey: .targetLanguage) ?? "简体中文"
        allowInsecureLocalEndpoint = try container.decodeIfPresent(Bool.self, forKey: .allowInsecureLocalEndpoint) ?? false
        showsAISummary = try container.decodeIfPresent(Bool.self, forKey: .showsAISummary) ?? true
        automaticallyGenerateSummary = try container.decodeIfPresent(Bool.self, forKey: .automaticallyGenerateSummary) ?? false
        showsSelectionExplanation = try container.decodeIfPresent(Bool.self, forKey: .showsSelectionExplanation) ?? true
        showsSelectionAsk = try container.decodeIfPresent(Bool.self, forKey: .showsSelectionAsk) ?? true
        showsSelectionTranslation = try container.decodeIfPresent(Bool.self, forKey: .showsSelectionTranslation) ?? true
        customPrompt = try container.decodeIfPresent(String.self, forKey: .customPrompt) ?? ""
        providerKind = try container.decodeIfPresent(AIProviderKind.self, forKey: .providerKind)
        reasoningProtocol = try container.decodeIfPresent(AIReasoningProtocol.self, forKey: .reasoningProtocol) ?? .automatic
        reasoningMetadata = try container.decodeIfPresent(AIReasoningMetadata.self, forKey: .reasoningMetadata)
        adaptation = try container.decodeIfPresent(AIModelAdaptation.self, forKey: .adaptation) ?? .automatic
    }
}

public struct AppDatabase: Codable, Sendable {
    public var feeds: [Feed]
    public var entries: [Entry]
    public var articleCaches: [String: ArticleCache]
    public var readingStates: [String: ReadingState]
    public var artifacts: [AIArtifact]
    public var llmConfiguration: LLMConfiguration
    public var customFolders: [String]

    public static let empty = AppDatabase(feeds: [], entries: [], articleCaches: [:], readingStates: [:], artifacts: [], llmConfiguration: .default, customFolders: [])

    public init(feeds: [Feed], entries: [Entry], articleCaches: [String: ArticleCache], readingStates: [String: ReadingState], artifacts: [AIArtifact], llmConfiguration: LLMConfiguration, customFolders: [String] = []) {
        self.feeds = feeds
        self.entries = entries
        self.articleCaches = articleCaches
        self.readingStates = readingStates
        self.artifacts = artifacts
        self.llmConfiguration = llmConfiguration
        self.customFolders = customFolders
    }

    private enum CodingKeys: String, CodingKey { case feeds, entries, articleCaches, readingStates, artifacts, llmConfiguration, customFolders }
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        feeds = try container.decodeIfPresent([Feed].self, forKey: .feeds) ?? []
        entries = try container.decodeIfPresent([Entry].self, forKey: .entries) ?? []
        articleCaches = try container.decodeIfPresent([String: ArticleCache].self, forKey: .articleCaches) ?? [:]
        readingStates = try container.decodeIfPresent([String: ReadingState].self, forKey: .readingStates) ?? [:]
        artifacts = try container.decodeIfPresent([AIArtifact].self, forKey: .artifacts) ?? []
        llmConfiguration = try container.decodeIfPresent(LLMConfiguration.self, forKey: .llmConfiguration) ?? .default
        customFolders = try container.decodeIfPresent([String].self, forKey: .customFolders) ?? []
    }
}

public extension String {
    var plainText: String {
        var value = self
        let newline = String(UnicodeScalar(10)!)
        value = value.replacingOccurrences(of: "(?is)<(script|style|iframe|form|object|embed)[^>]*>.*?</\\1>", with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: "(?is)<br\\s*/?>[ \\t]*\\r?\\n?", with: newline, options: .regularExpression)
        // Preserve an actual paragraph boundary for the translation pipeline.
        // A single newline made an entire article look like one translation unit
        // whenever publishers minified their HTML.
        value = value.replacingOccurrences(of: "(?is)</(p|div|h[1-6]|li|blockquote|pre|figcaption|dt|dd)>", with: newline + newline, options: .regularExpression)
        value = value.replacingOccurrences(of: "(?is)<[^>]+>", with: " ", options: .regularExpression)
        return value.normalizingExtractedText
    }

    internal var normalizingExtractedText: String {
        var value = self
        let newline = "\n"
        if value.utf8.contains(UInt8(ascii: "&")) {
            value = value.replacingOccurrences(of: "&nbsp;", with: " ")
            value = value.replacingOccurrences(of: "&amp;", with: "&")
            value = value.replacingOccurrences(of: "&lt;", with: "<")
            value = value.replacingOccurrences(of: "&gt;", with: ">")
            value = value.replacingOccurrences(of: "&quot;", with: "\\\"")
        }
        value = value.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: "\\s+([,.;:!?])", with: "$1", options: .regularExpression)
        value = value.replacingOccurrences(of: "[ \\t]*\\n[ \\t]*", with: newline, options: .regularExpression)
        value = value.replacingOccurrences(of: "\\n{3,}", with: newline + newline, options: .regularExpression)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 规整译文中的换行：当原文没有连续空行（单换行或紧凑排版）时，折叠大模型多余生成的连续空行为单换行，保持与原文行距一致。
    func aligningNewlines(withOriginal original: String) -> String {
        guard !original.contains("\n\n") else { return self }
        return replacingOccurrences(of: "\\n{2,}", with: "\n", options: .regularExpression)
    }

    var stableDigest: String {
        let data = Data(utf8)
        return data.reduce(into: UInt64(0xcbf29ce484222325)) { hash, byte in
            hash ^= UInt64(byte)
            hash &*= 0x100000001b3
        }.description
    }

    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}

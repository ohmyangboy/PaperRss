import SwiftUI
import Combine
#if SWIFT_PACKAGE
import PaperRssCore
#endif

/// Scroll memory belongs to the shared timeline, not to an individual layout.
/// Tracking the visible anchor does not publish an update on every scroll frame.
@MainActor
final class TimelinePresentationMemory: ObservableObject {
    struct DisplayContext: Equatable {
        let selection: SidebarSelection
        let unreadOnly: Bool
        let scope: TimelineScope
    }

    @Published private(set) var displayedContext: DisplayContext?
    @Published private(set) var isSwitching = false
    // Only external selections/filters advance the task identity. Beginning the
    // async task itself must not restart that same task.
    @Published private(set) var requestRevision: UInt64 = 0
    private var switchGeneration: UInt64 = 0
    var pageGeneration: UInt64 { switchGeneration }

    struct QuerySnapshot: Equatable {
        let timelineRevision: UInt64
        let retainedIDs: Set<String>
    }

    func requestSwitch() {
        requestRevision &+= 1
        _ = beginSwitch()
    }

    /// The injected query seam keeps scope, revision and retention validation on
    /// the exact production path used by both UI and deterministic async tests.
    @discardableResult
    func loadFirstPage(
        context: DisplayContext,
        snapshot: () -> QuerySnapshot,
        isRequested: () -> Bool,
        fetch: (QuerySnapshot) async -> [EntryListItem],
        commit: ([EntryListItem], QuerySnapshot) -> Void
    ) async -> Bool {
        let generation = beginSwitch()
        while !Task.isCancelled, isRequested(), isCurrentSwitch(generation) {
            let inputs = snapshot()
            let page = await fetch(inputs)
            guard !Task.isCancelled, isRequested(), isCurrentSwitch(generation) else { return false }
            // Retention may change without a database revision. Revalidate on
            // every attempt, including another revision change during a retry.
            guard snapshot() == inputs else { continue }
            return commitSwitch(generation, context: context) { commit(page, inputs) }
        }
        return false
    }

    /// Keep the committed page visible while a newer scope is being queried.
    /// This token also distinguishes A → B → A from the first A request.
    func beginSwitch() -> UInt64 {
        switchGeneration &+= 1
        isSwitching = true
        cancelListVisibilityUpdate()
        return switchGeneration
    }

    func isCurrentSwitch(_ generation: UInt64) -> Bool {
        switchGeneration == generation
    }

    @discardableResult
    func commitSwitch(_ generation: UInt64, context: DisplayContext, updatePage: () -> Void) -> Bool {
        guard isSwitching, isCurrentSwitch(generation) else { return false }
        // No suspension between page, navigation and header publication.
        updatePage()
        displayedContext = context
        isSwitching = false
        return true
    }

    func allowsInteraction(selection: SidebarSelection, unreadOnly: Bool, scope: TimelineScope) -> Bool {
        !isSwitching && displayedContext == DisplayContext(selection: selection, unreadOnly: unreadOnly, scope: scope)
    }
    var visibleAnchor: String?
    var visibleRowFrames: [String: CGRect] = [:]
    var viewportFrame: CGRect = .zero
    #if os(macOS)
    var lastListViewport: EntryListViewport?
    #endif
    let listImages = EntryListImageScope()
    private var listVisibilityTask: Task<Void, Never>?
    private var listVisibilityGeneration: UInt64 = 0
    #if os(macOS)
    private var readerPrefetchIDs: [String] = []
    private var readerPrefetchTask: Task<Void, Never>?
    #endif
    private var navigationScope: TimelineScope?
    private var navigationUnreadOnly = false
    private var navigationRevision: UInt64 = 0
    private var navigationIDs: [String] = []
    private var navigationIndexes: [String: Int] = [:]
    var browseAnchor: String?
    var openingFrameInWindow: CGRect?
    @Published var magazineIsOpen = false
    @Published private(set) var magazineScopeID = UUID()
    // 页边界只通知杂志本身。共享 memory 被 RootView/EntryListView 订阅，
    // 在这里广播 objectWillChange 会让跨页滚动重新计算整个三栏窗口。
    let magazineAnchorUpdates = CurrentValueSubject<String?, Never>(nil)
    var magazineAnchor: String? {
        get { magazineAnchorUpdates.value }
        set {
            // Geometry notifications fire for every scroll delta, even when
            // the visible page has not changed. Do not invalidate the timeline.
            guard magazineAnchorUpdates.value != newValue else { return }
            magazineAnchorUpdates.send(newValue)
        }
    }
    private(set) var restoreAnchor: String?
    private(set) var isRestoring = false
    @Published private(set) var restorationID = UUID()

    func prepareRestoration(anchor: String? = nil) {
        restoreAnchor = anchor ?? visibleAnchor
        isRestoring = true
        restorationID = UUID()
    }
    func finishRestoration() { isRestoring = false }
    func shouldCenterSelection(_ entryID: String) -> Bool {
        guard viewportFrame.height > 0, let frame = visibleRowFrames[entryID] else { return true }
        let margin = min(120, viewportFrame.height * 0.18)
        return frame.minY < viewportFrame.minY + margin ||
            frame.maxY > viewportFrame.maxY - margin
    }
    /// Geometry preferences arrive during layout. Apply only the latest scroll
    /// snapshot after that layout pass, before changing row images or paging.
    func scheduleListVisibilityUpdate(_ update: @escaping @MainActor () -> Void) {
        listVisibilityTask?.cancel()
        listVisibilityGeneration &+= 1
        let generation = listVisibilityGeneration
        listVisibilityTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, self?.listVisibilityGeneration == generation else { return }
            update()
            if self?.listVisibilityGeneration == generation { self?.listVisibilityTask = nil }
        }
    }
    func cancelListVisibilityUpdate() {
        listVisibilityTask?.cancel()
        listVisibilityGeneration &+= 1
        listVisibilityTask = nil
        #if os(macOS)
        readerPrefetchTask?.cancel()
        readerPrefetchTask = nil
        readerPrefetchIDs = []
        #endif
    }
    #if os(macOS)
    /// 视口变化只更新预取任务，不要求整个列表重新布局。切换范围时随可见性任务一起取消。
    func scheduleReaderPrefetch(_ ids: [String], prepare: @escaping @MainActor ([String]) async -> Void) {
        guard !isSwitching, ids != readerPrefetchIDs else { return }
        readerPrefetchTask?.cancel()
        readerPrefetchIDs = ids
        guard !ids.isEmpty else { return }
        readerPrefetchTask = Task(priority: .utility) {
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            guard !Task.isCancelled else { return }
            await prepare(ids)
        }
    }
    #endif
    func setNavigationPage(scope: TimelineScope, unreadOnly: Bool, revision: UInt64, ids: [String]) {
        // Read/star changes can alter filtered membership without publishing a
        // timeline revision. Keep those scopes on the authoritative SQL path.
        guard !unreadOnly else { clearNavigationPage(); return }
        switch scope {
        case .unread, .starred:
            clearNavigationPage()
            return
        default:
            break
        }
        navigationScope = scope
        navigationUnreadOnly = unreadOnly
        navigationRevision = revision
        navigationIDs = ids
        navigationIndexes = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, $0.offset) })
    }
    func firstLoadedID(scope: TimelineScope, unreadOnly: Bool, revision: UInt64) -> String? {
        guard !isSwitching, navigationScope == scope, navigationUnreadOnly == unreadOnly,
              navigationRevision == revision else { return nil }
        return navigationIDs.first
    }
    func adjacentLoadedID(
        to currentID: String,
        direction: AdjacentTimelineDirection,
        scope: TimelineScope,
        unreadOnly: Bool,
        revision: UInt64
    ) -> String? {
        guard !isSwitching, navigationScope == scope, navigationUnreadOnly == unreadOnly,
              navigationRevision == revision,
              let index = navigationIndexes[currentID] else { return nil }
        let nextIndex: Int
        switch direction {
        case .next: nextIndex = index + 1
        case .previous: nextIndex = index - 1
        }
        guard navigationIDs.indices.contains(nextIndex) else { return nil }
        return navigationIDs[nextIndex]
    }
    func clearNavigationPage() {
        navigationScope = nil
        navigationIDs = []
        navigationIndexes = [:]
    }
    func resetScope() {
        cancelListVisibilityUpdate()
        clearNavigationPage()
        magazineIsOpen = false
        magazineScopeID = UUID()
        visibleAnchor = nil
        visibleRowFrames = [:]
        viewportFrame = .zero
        #if os(macOS)
        lastListViewport = nil
        #endif
        listImages.update([])
        browseAnchor = nil
        magazineAnchor = nil
        restoreAnchor = nil
        isRestoring = false
    }
}

struct TimelineKeyRequest: Equatable {
    let id = UUID()
    let keyCode: UInt16
}

struct TimelineRowFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Changes here must not invalidate the shared timeline or its parent window.
@MainActor
final class EntryListImageScope {
    let ids = CurrentValueSubject<Set<String>, Never>([])

    func update(_ next: Set<String>) {
        if ids.value != next { ids.send(next) }
    }
}

/// Keep the slot in the row's layout at all times. Only its overlay subscribes
/// to demand, so one image entering the prefetch window cannot rebuild List.
struct EntryListThumbnail: View {
    static let width: CGFloat = 68
    static let height: CGFloat = 54

    let entryID: String
    let visibleIDs: CurrentValueSubject<Set<String>, Never>
    let request: ArticleThumbnailRequest
    let store: ArticleThumbnailStore
    @State private var activeID: String?

    var body: some View {
        Color.clear.frame(width: Self.width, height: Self.height)
            .overlay {
                if activeID == entryID {
                    ArticleThumbnailView(request: request, store: store, width: Self.width, height: Self.height)
                }
            }
            .onReceive(visibleIDs) { ids in
                let next = ids.contains(entryID) ? entryID : nil
                if activeID != next { activeID = next }
            }
    }
}

struct ArticleThumbnailView: View {
    let request: ArticleThumbnailRequest
    let store: ArticleThumbnailStore
    let width: CGFloat?
    let height: CGFloat?
    @Environment(\.paperAppearancePalette) private var palette
    @State private var loaded: ArticleThumbnail?
    @State private var loadedRequest: ArticleThumbnailRequest?
    @State private var failedRequest: ArticleThumbnailRequest?

    var body: some View {
        Group {
            if failedRequest != request {
                let activeImage = (loadedRequest == request ? loaded : nil)
                    ?? store.cachedImage(for: request, allowFuzzySize: true)
                Group {
                    if let image = activeImage {
                        Image(decorative: image.image, scale: 1)
                            .resizable().aspectRatio(contentMode: .fill)
                            .transition(.opacity)
                    } else {
                        Color(paperHex: palette.mutedHex).opacity(0.07)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(width: width.map { max(1, $0) }, height: height.map { max(1, $0) })
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .accessibilityHidden(true)
                .animation(.easeOut(duration: 0.15), value: activeImage != nil)
            }
        }
        .task(id: request) {
            failedRequest = nil
            if let cached = store.cachedImage(for: request, allowFuzzySize: true) {
                loadedRequest = request
                loaded = cached
            }
            do {
                let image = try await store.image(for: request)
                try Task.checkCancellation()
                // Keep the fade local to the image/placeholder transition.
                // An explicit animated transaction for every delivery adds
                // significant CPU work while scrolling past uncached images.
                loadedRequest = request
                loaded = image
            } catch {
                guard !Task.isCancelled else { return }
                loaded = nil
                loadedRequest = nil
                failedRequest = request
            }
        }
    }
}

/// Like the reader's centered text column, visual timelines have a readable
/// maximum measure instead of stretching across every available screen pixel.
struct TimelineLayoutMetrics {
    static let maximumWidth: CGFloat = 1100
    static let editorialBreakpoint: CGFloat = 760
    static let spacing: CGFloat = 20
    let contentWidth: CGFloat

    init(availableWidth: CGFloat) {
        let gutter: CGFloat = availableWidth < 600 ? 16 : 28
        contentWidth = min(Self.maximumWidth, max(1, availableWidth - gutter * 2))
    }

    var usesEditorialHeader: Bool { contentWidth >= Self.editorialBreakpoint }
    var featureColumnWidth: CGFloat { (contentWidth - Self.spacing) / 2 }
    var galleryColumns: Int { min(3, max(1, Int((contentWidth + Self.spacing) / 260))) }
    var galleryTileWidth: CGFloat {
        (contentWidth - CGFloat(galleryColumns - 1) * Self.spacing) / CGFloat(galleryColumns)
    }
}

enum TimelineTileLayout {
    case lead, supporting, compact, gallery
}

/// Text is measured first. A thumbnail may use that height, never force a short
/// tweet to occupy a full image-height row. A failed image takes no space.
struct TimelineCompactTileLayout: Layout {
    var imageWidth: CGFloat
    var imageLeading = false
    var spacing: CGFloat = 14

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        guard !subviews.isEmpty else { return [] }
        let width = max(1, width)
        var textWidth = width
        var textSize = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        var imageSize = CGSize.zero
        if subviews.count > 1 {
            let proposedImageWidth = min(imageWidth, width * 0.32)
            textWidth = max(1, width - proposedImageWidth - spacing)
            textSize = subviews[0].sizeThatFits(ProposedViewSize(width: textWidth, height: nil))
            imageSize = subviews[1].sizeThatFits(ProposedViewSize(
                width: proposedImageWidth, height: min(proposedImageWidth, textSize.height)))
            if imageSize.width <= 0 || imageSize.height <= 0 {
                imageSize = .zero
                textWidth = width
                textSize = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
        }
        let textX = imageLeading && imageSize.width > 0 ? imageSize.width + spacing : 0
        let text = CGRect(x: textX, y: 0, width: textWidth, height: textSize.height)
        guard subviews.count > 1 else { return [text] }
        return [text, CGRect(x: imageLeading ? 0 : width - imageSize.width, y: 0,
                             width: imageSize.width, height: imageSize.height)]
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 360
        let rects = frames(width: width, subviews: subviews)
        return CGSize(width: max(1, width), height: rects.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rects = frames(width: bounds.width, subviews: subviews)
        for (index, rect) in rects.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                                  anchor: .topLeading, proposal: ProposedViewSize(rect.size))
        }
    }
}

struct TimelineArticleTile: View {
    let entry: EntryListItem
    let layout: TimelineTileLayout
    let isSelected: Bool
    let width: CGFloat
    let showsImages: Bool
    let thumbnailStore: ArticleThumbnailStore
    @Environment(\.paperAppearancePalette) private var palette
    @Environment(\.displayScale) private var displayScale
    @Environment(\.entryTranslations) private var entryTranslations
    @State private var revealsOriginal = false

    @Environment(\.magazineStoryStyle) private var magazineStyle

    private var translatedTitle: String? {
        guard let translated = entryTranslations[entry.id]?.title,
              !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return translated
    }

    private var translatedSummary: String? {
        guard let translated = entryTranslations[entry.id]?.summary,
              !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return translated
    }

    private var hasTranslation: Bool {
        translatedTitle != nil || translatedSummary != nil
    }

    /// 默认显示译文；鼠标停留标题左侧热区 300ms 后才切回原文。
    /// 选中卡片保持译文，不再固定显示原文。
    private var showsTranslation: Bool {
        hasTranslation && !revealsOriginal
    }

    private var isLead: Bool { layout == .lead }
    private var isCompact: Bool { layout == .compact || layout == .supporting }
    private var contentWidth: CGFloat { max(1, width - 24) }
    private var imageWidth: CGFloat { isCompact ? min(132, contentWidth * 0.32) : contentWidth }
    private var imageHeight: CGFloat { min(isLead ? 260 : 180, imageWidth * 9 / 16) }
    private var isTextNote: Bool { (!showsImages || entry.previewImageURL == nil) && !entry.isSummaryVisible }
    private var titleSize: CGFloat {
        // 用原文与译文中较长者判定字号，悬停切换不改变换行与行高。
        let titleLength = max(entry.title.count, translatedTitle?.count ?? 0)
        if isLead { return titleLength > 110 ? 23 : 27 }
        if isTextNote { return titleLength < 90 ? 22 : 19 }
        return 18
    }

    @ViewBuilder var body: some View {
        if let magazineStyle {
            MagazineStoryView(entry: entry, style: magazineStyle, width: width,
                selected: isSelected, store: thumbnailStore)
        } else { cardBody }
    }

    private var cardBody: some View {
        Group {
            if isCompact {
                TimelineCompactTileLayout(imageWidth: imageWidth, imageLeading: layout == .supporting) {
                    textContent
                    thumbnail(height: nil)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    thumbnail(height: imageHeight)
                    textContent
                }
            }
        }
        // No minimum tile height and no vertical Spacer: text-only articles
        // remain compact, including the lead article and short social posts.
        .padding(12)
        .frame(width: width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(paperHex: isSelected ? palette.accentHex : palette.backgroundHex)
            .opacity(isSelected ? 0.14 : 0.54))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(
                Color(paperHex: isSelected ? palette.accentHex : palette.mutedHex)
                    .opacity(isSelected ? 0.55 : 0.13), lineWidth: 0.7)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityHint(I18N.localized("打开文章"))
    }

    @ViewBuilder private func thumbnail(height: CGFloat?) -> some View {
        if showsImages, let url = entry.previewImageURL {
            ArticleThumbnailView(
                request: .init(accountID: entry.accountID, url: url, pixelSize: Int(imageWidth * displayScale)),
                store: thumbnailStore, width: isCompact ? nil : imageWidth, height: height)
        }
    }

    private var textContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if !entry.isRead {
                    Circle().fill(Color(paperHex: palette.accentHex)).frame(width: 6, height: 6)
                }
                Text(entry.sourceTitle).lineLimit(1)
                Spacer(minLength: 0)
                if entry.isStarred { Image(systemName: "star.fill").foregroundStyle(Color(paperHex: palette.warmHex)) }
            }
            .font(.caption).foregroundStyle(Color(paperHex: palette.mutedHex))
            // 原文与译文叠放：容器高度取两者较大值；两页在 240ms 内从右向左替换，并只保留轻微淡入淡出。
            TranslatedTextPage(showsTranslation: translatedTitle != nil && showsTranslation) {
                Text(entry.title)
            } translation: {
                // 行内标识：首行带图标，换行文字回到行首；原文模式无图标无占位。
                TitleTranslationBadge.inline(fontSize: titleSize * 0.72)
                    + Text("  ")
                    + Text(translatedTitle ?? "")
            }
            .font(.system(size: titleSize, weight: entry.isRead ? .regular : .semibold, design: .serif))
            .foregroundStyle(Color(paperHex: palette.inkHex))
            .lineLimit(isLead || !entry.isSummaryVisible ? 5 : 3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .translationRevealHotArea(
                isEnabled: translatedTitle != nil,
                isRevealingOriginal: $revealsOriginal
            )
            if entry.isSummaryVisible {
                TranslatedTextPage(showsTranslation: translatedSummary != nil && showsTranslation) {
                    Text(entry.summaryPreview)
                } translation: {
                    Text(translatedSummary ?? "")
                }
                .font(.system(size: 13))
                .foregroundStyle(Color(paperHex: palette.mutedHex))
                .lineLimit(isLead ? 4 : 3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                Text(entry.accountSourceBadge).lineLimit(1)
                Spacer(minLength: 0)
                if let date = entry.publishedAt { Text(date, format: .dateTime.month().day()).fixedSize() }
            }
            .font(.caption2).foregroundStyle(Color(paperHex: palette.mutedHex))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#if os(macOS)
/// 标记处于 Beta 阶段的功能，供弹出菜单标题等处复用。
struct BetaBadge: View {
    var text: String = "Beta"

    init(_ text: String = "Beta") {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .tracking(0.4)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.15), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.accentColor.opacity(0.35)) }
            .accessibilityLabel(I18N.localized("Beta 功能", englishFallback: "Beta feature"))
    }
}

struct TimelineViewControls: View {
    let style: TimelineViewStyle
    let showsImages: Bool
    let onSelect: (TimelineViewStyle) -> Void
    let onToggleImages: (Bool) -> Void
    @State private var showsPopover = false
    @AppStorage("magazine_arrangement") private var arrangementRaw = MagazineArrangement.balanced.rawValue
    @AppStorage("magazine_turning") private var turningRaw = MagazineTurning.fold.rawValue
    @AppStorage("magazine_paper_style") private var paperStyleRaw = MagazinePaperStyle.paper.rawValue
    @AppStorage("magazine_page_sound") private var pageSoundEnabled = true
    @AppStorage("reader_audio_wave_enabled") private var audioWaveEnabled = false
    @ObservedObject private var audioMonitor = SystemOutputVolumeMonitor.shared

    var body: some View {
        HStack(spacing: 5) {
            Button { showsPopover.toggle() } label: {
                Image(systemName: style.symbol).frame(width: 18, height: 18)
            }
            .help(I18N.localized("切换文章视图"))
            .accessibilityLabel(I18N.localized("切换文章视图"))
            .accessibilityIdentifier("timeline.viewSwitcher")
            .popover(isPresented: $showsPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Text(I18N.localized("文章视图")).font(.headline)
                        BetaBadge()
                    }
                    HStack(spacing: 8) {
                        ForEach(TimelineViewStyle.allCases, id: \.rawValue) { option in
                            Button {
                                onSelect(option)
                                showsPopover = false
                            } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: option.symbol).font(.system(size: 20))
                                    Text(option.title).font(.caption)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(style == option ? Color.accentColor.opacity(0.14) : .clear,
                                            in: RoundedRectangle(cornerRadius: 8))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8).strokeBorder(
                                        style == option ? Color.accentColor.opacity(0.6) : .clear)
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 8))
                                .opacity(option.isAvailable ? 1 : 0.35)
                            }
                            .buttonStyle(.plain)
                            .disabled(!option.isAvailable)
                            .help(option.isAvailable ? option.title : I18N.localized("该视图暂不可用"))
                            .accessibilityLabel(option.title)
                            .accessibilityAddTraits(style == option ? [.isSelected] : [])
                            .accessibilityIdentifier("timeline.style.\(option.rawValue)")
                        }
                    }
                    if style == .magazine {
                        Divider()
                        settingRow(title: I18N.localized("杂志编排")) {
                            Picker("", selection: $arrangementRaw) {
                                ForEach(MagazineArrangement.allCases, id: \.rawValue) { option in
                                    Text(option.title).tag(option.rawValue)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .labelsHidden()
                        }
                        settingRow(title: I18N.localized("翻页方式")) {
                            Picker("", selection: $turningRaw) {
                                ForEach(MagazineTurning.allCases, id: \.rawValue) { option in
                                    Text(option.title).tag(option.rawValue)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .labelsHidden()
                        }
                        settingRow(title: I18N.localized("纸张质感", englishFallback: "Paper texture")) {
                            Picker("", selection: $paperStyleRaw) {
                                ForEach(MagazinePaperStyle.allCases, id: \.rawValue) { option in
                                    Text(option.title).tag(option.rawValue)
                                }
                            }
                            .pickerStyle(.menu)
                            .controlSize(.small)
                            .labelsHidden()
                            .accessibilityIdentifier("magazine.paperStyle")
                        }
                        settingRow(title: I18N.localized("打开音效")) {
                            Toggle("", isOn: $pageSoundEnabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .disabled(turningRaw == MagazineTurning.scroll.rawValue)
                            .accessibilityLabel(I18N.localized("打开音效"))
                            .accessibilityIdentifier("magazine.pageSound")
                        }
                    }
                    Divider()
                    settingRow(title: I18N.localized("阅读音浪")) {
                        Toggle("", isOn: $audioWaveEnabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .accessibilityLabel(I18N.localized("阅读音浪"))
                            .accessibilityIdentifier("reader.audioWave")
                    }
                    if audioWaveEnabled && audioMonitor.captureFailed {
                        Text(I18N.localized("无法读取系统音频，请允许系统音频录制后重新开启音浪。"))
                            .font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    settingRow(title: I18N.localized("显示文章配图")) {
                        Toggle("", isOn: Binding(get: { showsImages }, set: { value in onToggleImages(value) }))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .accessibilityLabel(I18N.localized("显示文章配图"))
                            .accessibilityIdentifier("timeline.showArticleImages")
                    }
                    Text(I18N.localized("图片按需从原网站加载，不会自动抓取原文网页。"))
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(width: 232)
            }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 14))
        .frame(width: 30, height: 30)
    }

    @ViewBuilder
    private func settingRow<Control: View>(title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.system(size: 13))
            Spacer(minLength: 8)
            control()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif

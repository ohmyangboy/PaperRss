import SwiftUI
import UniformTypeIdentifiers
import os
#if os(macOS)
import AppKit
import WebKit
#elseif os(iOS)
import UIKit
#endif
#if SWIFT_PACKAGE
import PaperRssCore
#endif
#if os(macOS)
#if SWIFT_PACKAGE
import PaperRssUpdateSupport
#endif
#endif

/// Opt-in timing for a list click through the first reader paint.
/// Launch a Debug build with PAPERRSS_TRACE_SWITCH=1 and inspect the ArticleSwitch log category.
@MainActor
enum ArticleSwitchTrace {
    #if DEBUG
    private static let enabled = ProcessInfo.processInfo.environment["PAPERRSS_TRACE_SWITCH"] == "1"
    private static let logger = Logger(subsystem: "com.yangbukun.PaperRss", category: "ArticleSwitch")
    private static var currentEntryID: String?
    private static var startedAt = 0.0
    #endif

    static func begin(_ entryID: String) {
        #if DEBUG
        guard enabled else { return }
        currentEntryID = entryID
        startedAt = ProcessInfo.processInfo.systemUptime
        logger.debug("selection received: 0 ms")
        #endif
    }

    static func mark(_ phase: String, entryID: String? = nil) {
        #if DEBUG
        guard enabled, startedAt > 0,
              entryID == nil || currentEntryID == entryID else { return }
        let elapsedMS = (ProcessInfo.processInfo.systemUptime - startedAt) * 1_000
        logger.debug("\(phase, privacy: .public): \(elapsedMS, privacy: .public) ms")
        #endif
    }
}

/// Debug timing for a sidebar click through the first timeline page.
@MainActor
enum SidebarSwitchTrace {
    #if DEBUG
    private static let enabled = ProcessInfo.processInfo.environment["PAPERRSS_TRACE_SWITCH"] == "1"
    private static let logger = Logger(subsystem: "com.yangbukun.PaperRss", category: "SidebarSwitch")
    private static var startedAt = 0.0
    #endif

    static func begin() {
        #if DEBUG
        guard enabled else { return }
        startedAt = ProcessInfo.processInfo.systemUptime
        logger.debug("selection received: 0 ms")
        #endif
    }

    static func mark(_ phase: String) {
        #if DEBUG
        guard enabled, startedAt > 0 else { return }
        let elapsedMS = (ProcessInfo.processInfo.systemUptime - startedAt) * 1_000
        logger.debug("\(phase, privacy: .public): \(elapsedMS, privacy: .public) ms")
        #endif
    }

    static func finish() {
        #if DEBUG
        mark("first page ready")
        startedAt = 0
        #endif
    }

    static func recordTimelineReload(startedAt: TimeInterval) {
        #if DEBUG
        guard enabled else { return }
        let durationMS = (ProcessInfo.processInfo.systemUptime - startedAt) * 1_000
        logger.debug("timeline revision reload: \(durationMS, privacy: .public) ms")
        #endif
    }
}

enum SidebarSelection: Hashable {
    case today
    case unread
    case starred
    case account(String)
    case folder(accountID: String, folderName: String)
    case feed(UUID)
    case feeds(Set<UUID>)

    /// 未读订阅过滤只作用在账号与文件夹两级行（订阅行无过滤入口）。
    /// 持久化用稳定文本编码，随 UserDefaults 存活，文件夹重命名后旧键自然失效。
    var unreadFilterGroupKey: String? {
        switch self {
        case let .account(id):
            return "account:\(id)"
        case let .folder(accountID, folderName):
            return "folder:\(accountID):\(folderName)"
        default:
            return nil
        }
    }

    static func unreadFilterGroup(from key: String) -> SidebarSelection? {
        if key.hasPrefix("account:") {
            let id = String(key.dropFirst("account:".count))
            return id.isEmpty ? nil : .account(id)
        }
        if key.hasPrefix("folder:") {
            let remainder = key.dropFirst("folder:".count)
            // 文件夹名可能含冒号，只按第一个冒号切分账号与名称。
            guard let separator = remainder.firstIndex(of: ":") else { return nil }
            let accountID = String(remainder[..<separator])
            let folderName = String(remainder[remainder.index(after: separator)...])
            guard !accountID.isEmpty, !folderName.isEmpty else { return nil }
            return .folder(accountID: accountID, folderName: folderName)
        }
        return nil
    }

    /// 文章过滤（列表"仅显示未读"）按侧栏范围独立记忆：单个 Feed、文件夹、
    /// 账号与多选各自持有开关。与订阅过滤分开编码，互不影响。
    var articleFilterScopeKey: String? {
        switch self {
        case let .account(id):
            return "account:\(id)"
        case let .folder(accountID, folderName):
            return "folder:\(accountID):\(folderName)"
        case let .feed(id):
            return "feed:\(id.uuidString)"
        case let .feeds(ids):
            guard !ids.isEmpty else { return nil }
            return "feeds:\(ids.map(\.uuidString).sorted().joined(separator: ","))"
        case .today, .unread, .starred:
            return nil
        }
    }

    static func articleFilterScope(from key: String) -> SidebarSelection? {
        if key.hasPrefix("account:") {
            let id = String(key.dropFirst("account:".count))
            return id.isEmpty ? nil : .account(id)
        }
        if key.hasPrefix("folder:") {
            let remainder = key.dropFirst("folder:".count)
            // 文件夹名可能含冒号，只按第一个冒号切分账号与名称。
            guard let separator = remainder.firstIndex(of: ":") else { return nil }
            let accountID = String(remainder[..<separator])
            let folderName = String(remainder[remainder.index(after: separator)...])
            guard !accountID.isEmpty, !folderName.isEmpty else { return nil }
            return .folder(accountID: accountID, folderName: folderName)
        }
        if key.hasPrefix("feed:") {
            let raw = String(key.dropFirst("feed:".count))
            guard let id = UUID(uuidString: raw) else { return nil }
            return .feed(id)
        }
        if key.hasPrefix("feeds:") {
            let raw = key.dropFirst("feeds:".count)
            let parts = raw.split(separator: ",")
            let ids = parts.compactMap { UUID(uuidString: String($0)) }
            guard !ids.isEmpty, ids.count == parts.count else { return nil }
            return .feeds(Set(ids))
        }
        return nil
    }

    @MainActor
    var title: String {
        switch self {
        case .today: I18N.shared.localized("今天")
        case .unread: I18N.shared.localized("未读")
        case .starred: I18N.shared.localized("收藏")
        case let .account(id): I18N.shared.localized(id == "local-default" ? "我的 Mac" : "账号")
        case let .folder(_, name): name
        case .feed: I18N.shared.localized("订阅")
        case let .feeds(ids): I18N.shared.localizedFormat("%lld 个订阅", ids.count)
        }
    }
}

extension SidebarSelection {
    /// 判断某个过滤状态键 `candidate` 是否落在本行（`self`）的子树内，供右键
    /// "按行清除过滤"使用：账号包含其文件夹、订阅与多选；文件夹包含其订阅与多选；
    /// 订阅行只包含自身，多选行包含选中集合内的订阅。
    /// Feed 归属关系由调用方注入，避免 App 层策略依赖具体 Store，便于独立测试。
    func containsFilterScope(
        _ candidate: SidebarSelection,
        accountFeeds: (String) -> Set<UUID>,
        folderFeeds: (_ accountID: String, _ folderName: String) -> Set<UUID>
    ) -> Bool {
        switch (self, candidate) {
        case let (.account(id), .account(candidateID)):
            return candidateID == id
        case let (.account(id), .folder(accountID, _)):
            return accountID == id
        case let (.account(id), .feed(feedID)):
            return accountFeeds(id).contains(feedID)
        case let (.account(id), .feeds(ids)):
            let accountIDs = accountFeeds(id)
            return !ids.isEmpty && ids.isSubset(of: accountIDs)
        case let (.folder(accountID, folderName), .folder(candidateAccount, candidateFolder)):
            return candidateAccount == accountID && candidateFolder == folderName
        case let (.folder(accountID, folderName), .feed(feedID)):
            return folderFeeds(accountID, folderName).contains(feedID)
        case let (.folder(accountID, folderName), .feeds(ids)):
            let folderIDs = folderFeeds(accountID, folderName)
            return !ids.isEmpty && ids.isSubset(of: folderIDs)
        case let (.feed(id), .feed(candidateID)):
            return candidateID == id
        case let (.feeds(selected), .feed(candidateID)):
            return selected.contains(candidateID)
        case let (.feeds(selected), .feeds(candidate)):
            return !candidate.isEmpty && candidate.isSubset(of: selected)
        default:
            return false
        }
    }
}

/// `SidebarSelection.containsFilterScope` 的 Store 便捷入口。
/// RootView（清除）与侧栏（禁用态）共用同一套"按行子树"判定，避免两处口径漂移。
@MainActor
private func sidebarScopeContains(_ scope: SidebarSelection, _ candidate: SidebarSelection, store: AppStore) -> Bool {
    scope.containsFilterScope(
        candidate,
        accountFeeds: { Set(store.feeds(for: $0).map(\.id)) },
        folderFeeds: { Set(store.feeds(in: $1, for: $0).map(\.id)) }
    )
}

/// 三栏之间共享当前焦点栏，让列表选中态能区分 active / inactive。
/// 这是视觉状态，不改变文章选择本身，也不参与持久化。
final class PaperColumnFocusState: ObservableObject {
    @Published var activeColumnIndex: Int = 1
}

struct RootView: View {
    @ObservedObject var store: AppStore
    @ObservedObject var navigation: AppNavigationModel
    #if os(macOS)
    @ObservedObject var updateCoordinator: UpdateCoordinator
    @ObservedObject var attention: MacSystemAttentionController
    @ObservedObject var settingsEditor: AISettingsEditingSession
    @Environment(\.openWindow) private var openWindow
    #endif
    @State private var selection: SidebarSelection? = .today
    // Keep selection independent from the value-semantic Entry model. Reading an
    // item updates its `isRead` / `updatedAt` fields, which used to invalidate the
    // List's synthesized Hashable selection after the first click. A stable ID
    // makes selection, focus, and the visible detail all describe the same item.
    @State private var selectedEntryID: String?
    #if os(macOS)
    @State private var readerWebViewPreloader = ReaderWebViewPreloader()
    #endif
    // 两类未读过滤状态跨启动保留，且彼此独立、互不联动：
    // - 订阅过滤（侧栏隐藏无未读的订阅）按账号/文件夹分组记忆；
    // - 文章过滤（列表"仅显示未读"）按当前范围（Feed/文件夹/账号/多选）各自记忆。
    @AppStorage("sidebar_unread_filter_groups_raw") private var unreadFilteredGroupsRaw: String = ""
    @AppStorage("timeline_unread_filter_scopes_raw") private var articleFilteredScopesRaw: String = ""
    @State private var retainedEntryListIDs: Set<String> = []
    @State private var selectedFeedIDs: Set<UUID> = []
    @State private var showsAddFeed = false
    @State private var showsAddFolder = false
    @State private var initialFeedDestination: FeedTargetDestination? = nil
    @State private var initialFolderAccountID: String? = nil
    @State private var renamingFolder: FolderIdentifiable? = nil
    @State private var renamingFeed: Feed? = nil
    @State private var showsSettings = false
    @State private var showsImporter = false
    @State private var showsExporter = false
    @State private var isZenMode = false
    @AppStorage("timeline_view_style") private var timelineStyleRaw = TimelineViewStyle.list.rawValue
    @AppStorage("timeline_image_preference") private var timelineImagePreferenceRaw = TimelineImagePreference.enabled.rawValue
    @State private var isTimelineBrowsing = false
    @State private var timelineKeyRequest: TimelineKeyRequest?
    @StateObject private var timelineMemory = TimelinePresentationMemory()
    @State private var autoScrollTrigger = UUID()
    @State private var toastMessage: String?
    @State private var toastIcon: String = "checkmark.circle.fill"
    @State private var toastTask: Task<Void, Never>?
    @State private var navigationConfirmation = ReaderNavigationConfirmation()
    @State private var navigationConfirmationExpiryTask: Task<Void, Never>?
    @State private var readerShortcutInvocation: ReaderShortcutInvocation?
    @StateObject private var columnFocusState = PaperColumnFocusState()
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        windowContent
            .preferredColorScheme(store.appTheme.colorScheme)
            .environmentObject(store.iconStore)
            .task {
                #if os(iOS)
                BackgroundRefresh.schedule(interval: store.refreshInterval)
                #endif
                // 启动定时刷新循环。首刷与 interval 循环都在 AppStore 内
                // 处理，并尊重"启动时刷新"开关——此前 startAutomaticRefresh
                // 从未被调用，设置里的刷新间隔选项完全不生效。
                store.startAutomaticRefresh()
                // 冷启动图标预热：等懒行渲染时已是内存/磁盘命中，首帧即图。
                store.iconStore.warmUp(feeds: store.feeds)
            }
            .onChange(of: store.feeds) { _, feeds in
                // 订阅列表变化（同步、增删源）后重新预热，覆盖新增 feed。
                store.iconStore.warmUp(feeds: feeds)
            }
            .onReceive(navigation.$request.compactMap { $0 }) { request in
                cancelNavigationConfirmation(dismissToast: true)
                showsSettings = false
                switch request.destination {
                case .unread:
                    sidebarSelection.wrappedValue = .unread
                    selectedEntryID = nil
                    retainedEntryListIDs.removeAll()
                case let .agent(_, feedID, articleID):
                    sidebarSelection.wrappedValue = .feed(feedID)
                    selectedFeedIDs = [feedID]
                    selectedEntryID = articleID
                    retainedEntryListIDs = articleID.map { [$0] } ?? []
                    isTimelineBrowsing = articleID == nil && timelineStyle != .list
                }
                autoScrollTrigger = UUID()
            }
            .onChange(of: isZenMode) { _, newZenMode in
                if newZenMode {
                    showToast(I18N.shared.localized("ESC退出，按下 ⌘/ 查看快捷键"))
                }
            }
            .onChange(of: selectedEntryID) { oldID, newID in
                navigation.didSelectArticle(newID)
                if oldID != newID {
                    cancelNavigationConfirmation(dismissToast: true)
                }
                if let newID { ArticleSwitchTrace.mark("root selection updated", entryID: newID) }
                if let newID, timelineStyle != .list && isTimelineBrowsing {
                    openTimelineArticle(anchor: newID)
                }
                if let newID {
                    scheduleNeighborPrefetch(from: newID)
                }
            }
            .sheet(isPresented: $showsAddFeed) {
                AddFeedSheet(
                    store: store,
                    initialDestination: initialFeedDestination,
                    selection: sidebarSelection
                )
                .id(initialFeedDestination)
            }
            .onChange(of: showsAddFeed) { _, isShowing in
                if !isShowing {
                    initialFeedDestination = nil
                }
            }
            .sheet(isPresented: $showsAddFolder) {
                AddFolderSheet(
                    store: store,
                    initialAccountID: initialFolderAccountID
                )
                .id(initialFolderAccountID)
            }
            .onChange(of: showsAddFolder) { _, isShowing in
                if !isShowing {
                    initialFolderAccountID = nil
                }
            }
            .sheet(item: $renamingFolder) { folder in
                RenameFolderSheet(store: store, oldName: folder.name, accountID: folder.accountID) { newName in
                    // 重命名当前选中的文件夹后，侧栏选择与中间栏内容应跟随，
                    // 否则高亮消失、文章列表显示"没有文章"。
                    if case let .folder(acc, current) = selection, acc == folder.accountID && current == folder.name {
                        timelineMemory.requestSwitch()
                        selection = .folder(accountID: folder.accountID, folderName: newName)
                    }
                }
            }
            .sheet(item: $renamingFeed) { feed in
                RenameFeedSheet(store: store, feed: feed)
            }
            #if os(iOS)
            .sheet(isPresented: $showsSettings) { NavigationStack { SettingsView(store: store).navigationTitle(I18N.localized("设置")) } }
            #endif
            .sheet(isPresented: $showsImporter) {
                OPMLImportSheet(store: store)
            }
            // 导出需要读取全账号的订阅、分组并拼装 XML。普通切文不应触发这些同步操作。
            .fileExporter(
                isPresented: $showsExporter,
                document: showsExporter ? OPMLExportDocument(data: store.exportOPML()) : nil,
                contentType: .xml,
                defaultFilename: "PaperRss-Subscriptions"
            ) { _ in }
            .alert("PaperRss", isPresented: Binding(get: { store.lastError != nil }, set: { if !$0 { store.dismissError() } })) {
                Button(I18N.localized("好"), role: .cancel) { store.dismissError() }
            } message: { Text(store.lastError ?? "") }
            // 非阻断式瞬时提示（如翻译失败）：toast 呈现后立即消费，
            // 避免与阻断式 lastError alert 混用。
            .onChange(of: store.transientNotice) { _, notice in
                guard let notice else { return }
                showToast(notice.message, icon: "exclamationmark.triangle.fill")
                store.dismissTransientNotice()
            }
    }

    @ViewBuilder
    private var windowContent: some View {
        #if os(macOS)
        ZStack {
            mainContent
                .opacity(showsSettings ? 0 : 1)
                .disabled(showsSettings)
                .allowsHitTesting(!showsSettings)
                .accessibilityHidden(showsSettings)
            WindowSettingsLayer(store: store, attention: attention, updateCoordinator: updateCoordinator,
                                editor: settingsEditor, isPresented: $showsSettings)
        }
        .focusedSceneValue(\.openPaperSettings, { showsSettings.toggle() })
        .background(SettingsWindowRoute(open: { showsSettings.toggle() }))
        .focusedSceneValue(\.paperReaderActive, !showsSettings)
        .onAppear {
            isTimelineBrowsing = selectedEntryID == nil && timelineStyle != .list
            // 菜单栏模式没有 Dock 图标可点，窗口关闭后由这里重新打开主窗口。
            attention.registerMainWindowOpener { openWindow(id: "main") }
            // 主窗口已上屏，主菜单必然就绪：补一次快捷键保留表扫描（幂等）。
            ReaderShortcutReservedCatalog.shared.scanMenuIfNeeded()
        }
        .onChange(of: timelineShowsImages) { _, enabled in
            if !enabled { Task { await store.thumbnailStore.cancelAll() } }
        }
        .onAppear {
            if navigation.opensSettingsOnNextWindow {
                navigation.opensSettingsOnNextWindow = false
                showsSettings = true
            }
        }
        #else
        mainContent
        #endif
    }

    // MARK: - 平台分支主内容

    @ViewBuilder
    private var mainContent: some View {
        #if os(macOS)
        // macOS: 使用 AppKit NSSplitViewController + NSToolbar（NetNewsWire 方案）
        ThreeColumnSplitView(
            isReaderActive: !showsSettings,
            sidebar: SidebarView(
                store: store,
                inputs: SidebarInputs(
                    store: store, selection: selection, selectedFeedIDs: selectedFeedIDs,
                    unreadGroups: unreadFilteredGroups, timelineStyle: timelineStyle
                ),
                appearanceMode: appearanceMode,
                selection: sidebarSelection,
                agentFeedToReveal: agentFeedToReveal,
                unreadFilteredGroups: unreadFilteredGroupsBinding,
                selectedFeedIDs: $selectedFeedIDs,
                showsAddFeed: $showsAddFeed,
                showsAddFolder: $showsAddFolder,
                initialFeedDestination: $initialFeedDestination,
                initialFolderAccountID: $initialFolderAccountID,
                renamingFolder: $renamingFolder,
                renamingFeed: $renamingFeed,
                showsSettings: $showsSettings,
                showsImporter: $showsImporter,
                showsExporter: $showsExporter,
                articleFilteredScopes: articleFilteredScopes,
                onClearFeedFilters: { clearFeedFilters(in: $0) },
                onClearArticleFilters: { clearArticleFilters(in: $0) },
                onDeleteSelection: { selectedEntryID = nil },
                updateCoordinator: updateCoordinator
            )
            .equatable()
            .ignoresSafeArea(),
            // 注意:内容列不能 .ignoresSafeArea()——否则 safeAreaInset 的 header
            // 会顶到窗口最上方,落在 unified NSToolbar 的不可交互条带内,
            // 「全部已读」按钮点击会被工具栏吞掉。纸张背景已在 EntryListView
            // 内用 .ignoresSafeArea() 单独延伸到工具栏之下,观感保持一致。
            content: EntryListView(
                store: store,
                appearanceMode: appearanceMode,
                selection: selection ?? .today,
                unreadOnly: effectiveUnreadOnly,
                selectedEntryID: $selectedEntryID,
                autoMarkRead: selectedEntryID.map(navigation.shouldAutomaticallyMarkRead) ?? true,
                retainedUnreadIDs: $retainedEntryListIDs,
                columnFocusState: columnFocusState,
                titleTranslator: store.titleTranslator,
                autoScrollTrigger: autoScrollTrigger,
                onFeedback: { showToast($0) },
                viewStyle: timelineStyle,
                showsImages: timelineShowsImages,
                // 设置覆盖主界面时，停用窗口级杂志事件监听，保留现有分页几何。
                isBrowsing: isTimelineBrowsing && !showsSettings,
                keyboardRequest: timelineKeyRequest,
                presentation: timelineMemory,
                onOpenEntry: { openTimelineArticle() }
            )
                .ignoresSafeArea(),
            detail: detailContent
                .ignoresSafeArea(),
            toolbarActions: ToolbarActions(
                onRefresh: { [store] in Task { await store.refresh() } },
                onAddFeed: { initialFeedDestination = nil; showsAddFeed = true },
                onAddFolder: { initialFolderAccountID = nil; showsAddFolder = true },
                onImport: { showsImporter = true },
                onExport: { showsExporter = true },
                isRefreshing: store.isRefreshing,
                selectionTitle: headerTitle,
                hasUnread: currentHasUnread,
                onMarkAllRead: { markCurrentAllRead() },
                showsUnreadFilter: displayedSupportsUnreadFilter,
                unreadOnly: timelineMemory.displayedContext?.unreadOnly ?? effectiveUnreadOnly,
                onToggleUnreadFilter: toggleUnreadFilter,
                onFocusAndScrollArticle: { focusAndScrollArticle() },
                isZenMode: isZenMode,
                onToggleZenMode: { withAnimation { isZenMode.toggle() } },
                showsReaderCapsule: selectedEntryID != nil && (!isTimelineBrowsing || isZenMode),
                readerCapsule: AnyView(readerToolbarCapsule),
                onReaderShortcut: dispatchReaderShortcut,
                onIncreaseFontSize: { store.increaseArticleFontSize() },
                onDecreaseFontSize: { store.decreaseArticleFontSize() },
                onResetFontSize: { store.resetArticleFontSize() },
                onSelectFirstEntryIfNeeded: { if !isTimelineBrowsing { selectFirstEntryIfNeeded() } },
                timelineControls: AnyView(timelineControls),
                isTimelineBrowsing: isTimelineBrowsing,
                usesVisualTimeline: timelineStyle != .list,
                usesMagazineTimeline: timelineStyle == .magazine,
                onReturnToTimeline: returnToTimeline,
                openingFrameInWindow: timelineMemory.openingFrameInWindow,
                onTimelineKey: { timelineKeyRequest = TimelineKeyRequest(keyCode: $0) }
            ),
            appearance: store.readerAppearance,
            appearanceMode: appearanceMode,
            appTheme: store.appTheme,
            columnFocusState: columnFocusState
        )
        .ignoresSafeArea()
        .tint(appearanceAccentColor)
        .accentColor(appearanceAccentColor)
        #else
        // iOS: 保留 NavigationSplitView
        NavigationSplitView {
            SidebarView(
                store: store,
                appearanceMode: appearanceMode,
                selection: sidebarSelection,
                agentFeedToReveal: agentFeedToReveal,
                unreadFilteredGroups: unreadFilteredGroupsBinding,
                selectedFeedIDs: $selectedFeedIDs,
                showsAddFeed: $showsAddFeed,
                showsAddFolder: $showsAddFolder,
                initialFeedDestination: $initialFeedDestination,
                initialFolderAccountID: $initialFolderAccountID,
                renamingFolder: $renamingFolder,
                renamingFeed: $renamingFeed,
                showsSettings: $showsSettings,
                showsImporter: $showsImporter,
                showsExporter: $showsExporter,
                articleFilteredScopes: articleFilteredScopes,
                onClearFeedFilters: { clearFeedFilters(in: $0) },
                onClearArticleFilters: { clearArticleFilters(in: $0) },
                onDeleteSelection: { selectedEntryID = nil }
            )
        } content: {
            EntryListView(
                store: store,
                appearanceMode: appearanceMode,
                selection: selection ?? .today,
                unreadOnly: effectiveUnreadOnly,
                selectedEntryID: $selectedEntryID,
                autoMarkRead: selectedEntryID.map(navigation.shouldAutomaticallyMarkRead) ?? true,
                retainedUnreadIDs: $retainedEntryListIDs,
                columnFocusState: columnFocusState,
                titleTranslator: store.titleTranslator,
                autoScrollTrigger: autoScrollTrigger,
                onFeedback: { showToast($0) },
                presentation: timelineMemory
            )
        } detail: {
            detailContent
        }
        .navigationSplitViewStyle(.balanced)
        .tint(appearanceAccentColor)
        .accentColor(appearanceAccentColor)
        #endif
    }

    private var timelineStyle: TimelineViewStyle {
        // 卡片模式暂时停用：历史设置若停留在卡片视图，回退到列表，避免出现无匹配选项的选中态。
        guard let style = TimelineViewStyle(rawValue: timelineStyleRaw), style.isAvailable else { return .list }
        return style
    }

    private var timelineShowsImages: Bool {
        (TimelineImagePreference(rawValue: timelineImagePreferenceRaw) ?? .enabled).showsImages(in: timelineStyle)
    }

    #if os(macOS)
    private var timelineControls: some View {
        TimelineViewControls(
            style: timelineStyle, showsImages: timelineShowsImages,
            onSelect: { style in
                timelineMemory.prepareRestoration()
                timelineStyleRaw = style.rawValue
                isTimelineBrowsing = style != .list
                isZenMode = false
                // Existing installs do not gain unsolicited list requests.
                // An explicit view choice opts in; an explicit off is retained.
                if timelineImagePreferenceRaw == TimelineImagePreference.automatic.rawValue {
                    timelineImagePreferenceRaw = TimelineImagePreference.enabled.rawValue
                }
            },
            onToggleImages: { enabled in
                timelineImagePreferenceRaw = (enabled ? TimelineImagePreference.enabled : .disabled).rawValue
            }
        )
        .tint(appearanceAccentColor)
        .environment(\.colorScheme, appearanceColorScheme)
    }
    #endif

    private func openTimelineArticle(anchor: String? = nil) {
        guard timelineAllowsInteraction else { return }
        if isTimelineBrowsing {
            timelineMemory.browseAnchor = timelineStyle == .magazine
                ? (timelineMemory.magazineAnchor ?? timelineMemory.visibleAnchor ?? anchor)
                : (timelineMemory.visibleAnchor ?? anchor)
        }
        isTimelineBrowsing = false
    }

    private func returnToTimeline() {
        guard timelineStyle != .list else { return }
        cancelNavigationConfirmation(dismissToast: true)
        if timelineStyle == .magazine { timelineMemory.magazineAnchor = selectedEntryID }
        timelineMemory.prepareRestoration(anchor: timelineStyle == .magazine ? selectedEntryID : timelineMemory.browseAnchor)
        isZenMode = false
        isTimelineBrowsing = true
        focusListView()
    }

    private var currentSelection: SidebarSelection {
        selection ?? .today
    }

    private var appearanceMode: ReaderAppearanceMode {
        switch store.appTheme {
        case .system: ReaderAppearanceMode(colorScheme)
        case .light: .light
        case .dark: .dark
        }
    }

    private var appearancePalette: ReaderAppearancePalette {
        store.readerAppearance.palette(for: appearanceMode)
    }

    private var appearanceColorScheme: ColorScheme {
        appearancePalette.colorScheme == .dark ? .dark : .light
    }

    private var appearanceAccentColor: Color {
        Color(paperHex: appearancePalette.accentHex)
    }

    private var displayedTimelineSelection: SidebarSelection {
        timelineMemory.displayedContext?.selection ?? currentSelection
    }

    private var timelineAllowsInteraction: Bool {
        timelineMemory.allowsInteraction(selection: currentSelection, unreadOnly: effectiveUnreadOnly, scope: currentTimelineScope)
    }

    private var displayedSupportsUnreadFilter: Bool {
        switch displayedTimelineSelection {
        case .account, .folder, .feed, .feeds: return true
        default: return false
        }
    }

    private var headerTitle: String {
        if timelineAllowsInteraction, !isTimelineBrowsing, let selectedEntryID,
           let entry = store.entry(id: selectedEntryID),
           let feed = store.feed(for: entry) {
            return feed.title
        }
        if case let .account(id) = displayedTimelineSelection {
            return store.accounts.first(where: { $0.id == id })?.displayName ?? displayedTimelineSelection.title
        }
        if case let .feed(id) = displayedTimelineSelection {
            return store.feeds.first(where: { $0.id == id })?.title ?? displayedTimelineSelection.title
        }
        return displayedTimelineSelection.title
    }

    private var currentHasUnread: Bool {
        guard timelineAllowsInteraction else { return false }
        switch currentSelection {
        case .today:
            return store.sidebarCounts.todayUnread > 0
        case .unread:
            return store.sidebarCounts.allUnread > 0
        case .starred:
            return false
        case let .feed(id):
            return (store.sidebarCounts.unreadByFeed[id] ?? 0) > 0
        case let .feeds(ids):
            return ids.contains { (store.sidebarCounts.unreadByFeed[$0] ?? 0) > 0 }
        case let .account(id):
            return store.feeds(for: id).contains { store.unreadCount(feedID: $0.id) > 0 }
        case let .folder(acc, folder):
            return store.unreadCount(folder: folder, accountID: acc) > 0
        }
    }

    private func markCurrentAllRead() {
        guard timelineAllowsInteraction else { return }
        retainedEntryListIDs = selectedEntryID.map { [$0] } ?? []
        switch currentSelection {
        case .today:
            let startOfDay = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
            store.markAllRead(scope: .today(startOfDayTimestamp: startOfDay))
        case .unread:
            store.markAllRead()
        case .starred:
            store.markAllRead(scope: .starred)
        case let .account(id):
            store.markAllRead(accountID: id)
        case let .folder(acc, folder):
            store.markAllRead(accountID: acc, folder: folder)
        case let .feed(id):
            store.markAllRead(feedID: id)
        case let .feeds(ids):
            store.markAllRead(feedIDs: ids)
        }
    }

    private func showToast(
        _ message: String,
        icon: String = "checkmark.circle.fill",
        duration: TimeInterval = ReaderNavigationConfirmation.defaultTimeout
    ) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            toastMessage = message
            toastIcon = icon
        }
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, duration) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                toastMessage = nil
            }
        }
    }

    private func dismissToast() {
        toastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            toastMessage = nil
        }
    }

    private func cancelNavigationConfirmation(dismissToast shouldDismissToast: Bool) {
        navigationConfirmationExpiryTask?.cancel()
        navigationConfirmationExpiryTask = nil
        navigationConfirmation.cancel()
        if shouldDismissToast {
            dismissToast()
        }
    }

    private func confirmNavigation(
        _ key: ReaderNavigationConfirmation.Key,
        entryID: String,
        prompt: String
    ) -> Bool {
        let now = Date.timeIntervalSinceReferenceDate
        switch navigationConfirmation.register(key, entryID: entryID, at: now) {
        case .confirmed:
            navigationConfirmationExpiryTask?.cancel()
            navigationConfirmationExpiryTask = nil
            dismissToast()
            return true
        case .armed:
            guard let expectedPending = navigationConfirmation.pending else { return false }
            let remainingDuration = max(0, expectedPending.expiresAt - now)
            showToast(prompt, duration: remainingDuration)
            navigationConfirmationExpiryTask?.cancel()
            navigationConfirmationExpiryTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(remainingDuration * 1_000_000_000))
                guard !Task.isCancelled,
                      navigationConfirmation.pending == expectedPending else { return }
                navigationConfirmation.cancel()
                navigationConfirmationExpiryTask = nil
            }
            return false
        }
    }

    @ViewBuilder
    private var toastOverlay: some View {
        if let toastMessage {
            HStack(spacing: 8) {
                Image(systemName: toastIcon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(appearanceAccentColor)
                Text(toastMessage)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(appearanceColorScheme == .dark ? Color.white.opacity(0.9) : Color.black.opacity(0.85))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
                Capsule()
                    .fill(Color(paperHex: store.readerAppearance.backgroundHex(for: appearanceMode, surface: .reader)))
                    .shadow(color: Color.black.opacity(appearanceColorScheme == .dark ? 0.4 : 0.15), radius: 12, x: 0, y: 6)
                    .overlay {
                        Capsule()
                            .stroke(appearanceAccentColor.opacity(0.3), lineWidth: 1)
                    }
            }
            .padding(.bottom, 28)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .zIndex(100)
        }
    }

    private func selectNextEntry() {
        guard timelineAllowsInteraction else { return }
        guard let selectedEntryID else {
            // 没有选中项时，拉取当前时间线第一篇
            if let firstID = firstTimelineEntryID() {
                ArticleSwitchTrace.begin(firstID)
                self.selectedEntryID = firstID
                if currentTimelineScope == .unread || effectiveUnreadOnly {
                    self.retainedEntryListIDs.insert(firstID)
                } else {
                    self.retainedEntryListIDs.removeAll()
                }
                self.autoScrollTrigger = UUID()
            } else {
                cancelNavigationConfirmation(dismissToast: true)
                showToast(I18N.shared.localized("列表已经阅读完毕"))
            }
            return
        }

        if let nextID = adjacentEntryID(to: selectedEntryID, direction: .next) {
            let unreadCount = max(1, store.unreadCount(scope: currentTimelineScope))
            let prompt = I18N.shared.localizedFormat(
                "再次按下 %@，切换下一篇。未读 %lld 篇",
                readerShortcutKeyLabel(.scrollDown),
                Int64(unreadCount)
            )

            if requiresShortcutConfirmation(.scrollDown) {
                guard confirmNavigation(
                    .spaceNextArticle,
                    entryID: selectedEntryID,
                    prompt: prompt
                ) else { return }
            } else {
                cancelNavigationConfirmation(dismissToast: true)
            }

            ArticleSwitchTrace.begin(nextID)
            self.selectedEntryID = nextID
            if currentTimelineScope == .unread || effectiveUnreadOnly {
                self.retainedEntryListIDs.insert(nextID)
            } else {
                self.retainedEntryListIDs.removeAll()
            }
            self.autoScrollTrigger = UUID()
        } else {
            cancelNavigationConfirmation(dismissToast: true)
            showToast(I18N.shared.localized("列表已经阅读完毕"))
        }
    }

    private enum AdjacentArticleDirection {
        case previous
        case next
    }

    private func firstTimelineEntryID() -> String? {
        guard timelineAllowsInteraction else { return nil }
        return timelineMemory.firstLoadedID(
            scope: currentTimelineScope,
            unreadOnly: effectiveUnreadOnly,
            revision: store.timelineRevision
        ) ?? store.fetchTimelinePage(
            scope: currentTimelineScope,
            unreadOnly: effectiveUnreadOnly,
            limit: 1,
            offset: 0
        ).first?.id
    }

    private func adjacentEntryID(to currentID: String, direction: AdjacentTimelineDirection) -> String? {
        guard timelineAllowsInteraction else { return nil }
        let scope = currentTimelineScope
        let unreadOnly = effectiveUnreadOnly
        return timelineMemory.adjacentLoadedID(
            to: currentID,
            direction: direction,
            scope: scope,
            unreadOnly: unreadOnly,
            revision: store.timelineRevision
        ) ?? store.fetchAdjacentItem(
            scope: scope,
            unreadOnly: unreadOnly,
            currentItemID: currentID,
            direction: direction,
            retainingIDs: retainedEntryListIDs.union([currentID])
        )?.id
    }

    /// 选中稳定后预取相邻文章，提高 Space/nn/bb 切换的内存命中率。
    private func scheduleNeighborPrefetch(from entryID: String) {
        guard timelineAllowsInteraction else { return }
        let scope = currentTimelineScope
        let unreadOnly = effectiveUnreadOnly
        let revision = store.timelineRevision
        store.scheduleNeighborPrefetch(
            scope: scope, unreadOnly: unreadOnly,
            currentItemID: entryID,
            retainingIDs: retainedEntryListIDs.union([entryID]),
            loadedNextID: timelineMemory.adjacentLoadedID(
                to: entryID, direction: .next, scope: scope,
                unreadOnly: unreadOnly, revision: revision
            ),
            loadedPreviousID: timelineMemory.adjacentLoadedID(
                to: entryID, direction: .previous, scope: scope,
                unreadOnly: unreadOnly, revision: revision
            )
        )
    }

    private func requestAdjacentArticle(_ direction: AdjacentArticleDirection) {
        guard timelineAllowsInteraction else { return }
        guard let selectedEntryID else {
            cancelNavigationConfirmation(dismissToast: true)
            return
        }

        let confirmationKey: ReaderNavigationConfirmation.Key
        let prompt: String
        let boundaryMessage: String
        let adjacentDir: AdjacentTimelineDirection
        let action: ReaderShortcutAction

        switch direction {
        case .previous:
            action = .previousArticle
            confirmationKey = .previousArticle
            prompt = I18N.shared.localizedFormat("再次按下 %@ 查看上一篇", readerShortcutKeyLabel(action))
            boundaryMessage = I18N.shared.localized("已经是列表第一篇")
            adjacentDir = .previous
        case .next:
            action = .nextArticle
            confirmationKey = .nextArticle
            prompt = I18N.shared.localizedFormat("再次按下 %@ 查看下一篇", readerShortcutKeyLabel(action))
            boundaryMessage = I18N.shared.localized("列表已经阅读完毕")
            adjacentDir = .next
        }

        guard let nextID = adjacentEntryID(to: selectedEntryID, direction: adjacentDir) else {
            cancelNavigationConfirmation(dismissToast: true)
            showToast(boundaryMessage)
            return
        }

        if requiresShortcutConfirmation(action) {
            guard confirmNavigation(confirmationKey, entryID: selectedEntryID, prompt: prompt) else { return }
        } else {
            cancelNavigationConfirmation(dismissToast: true)
        }
        ArticleSwitchTrace.begin(nextID)
        self.selectedEntryID = nextID
        if currentTimelineScope == .unread || effectiveUnreadOnly {
            self.retainedEntryListIDs.insert(nextID)
        } else {
            self.retainedEntryListIDs.removeAll()
        }
        self.autoScrollTrigger = UUID()
    }

    private func readerShortcutBinding(_ action: ReaderShortcutAction) -> ReaderShortcutBinding {
        ReaderShortcutSettings.shared.bindings[action]
    }

    private func readerShortcutKeyLabel(_ action: ReaderShortcutAction) -> String {
        readerShortcutBinding(action).combo.displayString
    }

    private func requiresShortcutConfirmation(_ action: ReaderShortcutAction) -> Bool {
        readerShortcutBinding(action).requiresConfirmation
    }

    private func confirmationKey(for action: ReaderShortcutAction) -> ReaderNavigationConfirmation.Key {
        switch action {
        case .toggleBilingual: return .toggleBilingual
        case .showSummary: return .showSummary
        case .toggleStar: return .toggleStar
        case .toggleFullScreen: return .toggleFullScreen
        case .openOriginal: return .openOriginal
        case .previousArticle: return .previousArticle
        case .nextArticle: return .nextArticle
        case .scrollDown: return .spaceNextArticle
        }
    }

    /// 返回 true 表示动作可以立即执行；false 表示本次按键已用于弹出「再按一次」提示。
    private func confirmReaderAction(
        _ action: ReaderShortcutAction,
        entryID: String,
        promptFormat: String
    ) -> Bool {
        guard requiresShortcutConfirmation(action) else {
            cancelNavigationConfirmation(dismissToast: true)
            return true
        }
        let prompt = I18N.shared.localizedFormat(promptFormat, readerShortcutKeyLabel(action))
        return confirmNavigation(confirmationKey(for: action), entryID: entryID, prompt: prompt)
    }

    private func dispatchReaderShortcut(_ action: ReaderShortcutAction) {
        guard timelineAllowsInteraction else { return }
        guard let entryID = selectedEntryID else { return }
        switch action {
        case .previousArticle:
            requestAdjacentArticle(.previous)
        case .nextArticle:
            requestAdjacentArticle(.next)
        case .toggleBilingual:
            guard confirmReaderAction(action, entryID: entryID, promptFormat: "再按一次 %@ 切换对照翻译") else { return }
            readerShortcutInvocation = ReaderShortcutInvocation(action: action)
        case .showSummary:
            guard confirmReaderAction(action, entryID: entryID, promptFormat: "再按一次 %@ 查看 AI 摘要") else { return }
            readerShortcutInvocation = ReaderShortcutInvocation(action: action)
        case .toggleStar:
            guard confirmReaderAction(action, entryID: entryID, promptFormat: "再按一次 %@ 切换收藏") else { return }
            readerShortcutInvocation = ReaderShortcutInvocation(action: action)
        case .toggleFullScreen:
            guard confirmReaderAction(action, entryID: entryID, promptFormat: "再按一次 %@ 切换禅模式") else { return }
            withAnimation {
                isZenMode.toggle()
            }
        case .openOriginal:
            guard let entry = selectedEntry else { return }
            guard entry.url != nil else {
                cancelNavigationConfirmation(dismissToast: true)
                showToast(
                    I18N.shared.localized("当前文章没有原文链接"),
                    icon: "exclamationmark.triangle.fill"
                )
                return
            }
            guard confirmReaderAction(action, entryID: entryID, promptFormat: "再按一次 %@ 打开原文") else { return }
            openOriginalArticle(entry)
        case .scrollDown:
            focusAndScrollArticle()
        }
    }

    /// 「打开原文」的唯一动作入口：键盘快捷键（经二次确认后）与工具栏按钮共用。
    /// 工具栏按钮的可用性由调用方按 `entry.url` 置灰，这里保留兜底提示。
    private func openOriginalArticle(_ entry: Entry) {
        guard let url = entry.url else {
            cancelNavigationConfirmation(dismissToast: true)
            showToast(
                I18N.shared.localized("当前文章没有原文链接"),
                icon: "exclamationmark.triangle.fill"
            )
            return
        }
        AppInfo.openURL(url)
    }

    private var supportsUnreadFilter: Bool {
        switch currentSelection {
        case .account, .folder, .feed, .feeds: return true
        default: return false
        }
    }

    /// 文章过滤按范围独立记忆：当前范围是否"仅显示未读"只看该范围自己的键，
    /// 不是全局固定开关，切换 Feed/文件夹/账号/多选互不串状态。
    private var effectiveUnreadOnly: Bool {
        supportsUnreadFilter && articleFilteredScopes.contains(currentSelection)
    }

    private func toggleUnreadFilter() {
        guard timelineAllowsInteraction, supportsUnreadFilter else { return }
        timelineMemory.requestSwitch()
        cancelNavigationConfirmation(dismissToast: true)
        retainedEntryListIDs.removeAll()
        var scopes = articleFilteredScopes
        let enabling: Bool
        if scopes.contains(currentSelection) {
            scopes.remove(currentSelection)
            enabling = false
        } else {
            scopes.insert(currentSelection)
            enabling = true
        }
        setArticleFilteredScopes(scopes)
        if enabling, selectedEntry?.isRead == true {
            selectedEntryID = nil
        }
    }

    /// 文章过滤范围集合：每个 Feed、文件夹、账号与多选各自持有开关。
    /// 与订阅过滤一样，真实存储是 UserDefaults 的稳定文本编码，集合按需解码。
    private var articleFilteredScopes: Set<SidebarSelection> {
        Set(articleFilteredScopesRaw.split(separator: "\n").map(String.init).compactMap(SidebarSelection.articleFilterScope(from:)))
    }

    private func setArticleFilteredScopes(_ scopes: Set<SidebarSelection>) {
        articleFilteredScopesRaw = scopes
            .compactMap(\.articleFilterScopeKey)
            .sorted()
            .joined(separator: "\n")
    }

    /// 按行子树清除文章过滤（各范围自己的"仅显示未读"）。
    /// 账号行清该账号及其文件夹、订阅与多选；文件夹行清该文件夹的订阅与多选；
    /// 订阅行清自身，多选行清选中集合。只动文章过滤，不碰订阅过滤。
    private func clearArticleFilters(in scope: SidebarSelection) {
        let scopes = articleFilteredScopes
        let remaining = scopes.filter { !sidebarScopeContains(scope, $0, store: store) }
        guard remaining.count != scopes.count else { return }
        // 仅当当前可见范围落在被清除的子树内时，才取消待确认导航。
        if sidebarScopeContains(scope, currentSelection, store: store) {
            cancelNavigationConfirmation(dismissToast: true)
        }
        setArticleFilteredScopes(remaining)
    }

    /// 按行子树清除 Feed 源过滤：账号行清该账号及其文件夹；文件夹行清自身。
    /// 订阅行没有 Feed 源过滤入口，不会传入。行显隐过渡由侧栏行上按可见集合
    /// 驱动的 animation 处理，这里只改状态。
    private func clearFeedFilters(in scope: SidebarSelection) {
        let groups = unreadFilteredGroups
        let remaining = groups.filter { !sidebarScopeContains(scope, $0, store: store) }
        guard remaining.count != groups.count else { return }
        setUnreadFilteredGroups(remaining)
    }

    /// 订阅级未读过滤集合。真实存储是 UserDefaults 的稳定文本编码，
    /// 集合按需解码；侧栏通过 Binding 读写，保证侧栏与持久化同步。
    private var unreadFilteredGroups: Set<SidebarSelection> {
        Set(unreadFilteredGroupsRaw.split(separator: "\n").map(String.init).compactMap(SidebarSelection.unreadFilterGroup(from:)))
    }

    private func setUnreadFilteredGroups(_ groups: Set<SidebarSelection>) {
        unreadFilteredGroupsRaw = groups
            .compactMap(\.unreadFilterGroupKey)
            .sorted()
            .joined(separator: "\n")
    }

    private var unreadFilteredGroupsBinding: Binding<Set<SidebarSelection>> {
        Binding(
            get: { unreadFilteredGroups },
            set: { setUnreadFilteredGroups($0) }
        )
    }

    private var currentTimelineScope: TimelineScope {
        switch currentSelection {
        case .today:
            let startOfDay = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
            return .today(startOfDayTimestamp: startOfDay)
        case .unread:
            return .unread
        case .starred:
            return .starred
        case let .account(id):
            return .feeds(feedIDs: Set(store.feeds(for: id).map { $0.id.uuidString }))
        case let .folder(acc, folder):
            return .folder(accountID: acc, folderName: folder)
        case let .feed(id):
            return .feed(feedID: id.uuidString)
        case let .feeds(ids):
            return .feeds(feedIDs: Set(ids.map(\.uuidString)))
        }
    }

    private func focusAndScrollArticle() {
        guard timelineAllowsInteraction else { return }
        openTimelineArticle()
        if selectedEntryID == nil {
            selectedEntryID = firstTimelineEntryID()
        }

        #if os(macOS)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                ThreeColumnSplitViewCoordinator.current?.setActiveColumn(2, makeFirstResponder: false)
            }
            guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else { return }

            @MainActor
            func findWKWebView(in view: NSView) -> WKWebView? {
                if let webView = view as? WKWebView {
                    return webView
                }
                for subview in view.subviews {
                    if let found = findWKWebView(in: subview) {
                        return found
                    }
                }
                return nil
            }

            if let contentView = window.contentView, let webView = findWKWebView(in: contentView) {
                window.makeFirstResponder(webView)
                let js = """
                (() => {
                  const scrollHeight = Math.max(document.documentElement.scrollHeight, document.body.scrollHeight);
                  const clientHeight = window.innerHeight;
                  const scrollTop = window.scrollY || document.documentElement.scrollTop || document.body.scrollTop || 0;
                  const isAtBottom = (scrollTop + clientHeight) >= (scrollHeight - 6);
                  if (isAtBottom) {
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.\(PaperReaderBridge.nextArticleMessageName)) {
                      window.webkit.messageHandlers.\(PaperReaderBridge.nextArticleMessageName).postMessage({});
                    }
                  } else {
                    const pageDistance = Math.max(120, clientHeight * 0.382);
                    window.scrollBy({ top: pageDistance, behavior: 'smooth' });
                  }
                })();
                """
                webView.evaluateJavaScript(js)
            } else {
                selectNextEntry()
            }
        }
        #endif
    }

    private func selectFirstEntryIfNeeded() {
        guard timelineAllowsInteraction else { return }
        if selectedEntryID == nil, let firstID = firstTimelineEntryID() {
            selectedEntryID = firstID
        }
    }

    private func focusListView() {
        #if os(macOS)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard let coordinator = ThreeColumnSplitViewCoordinator.current else { return }
                coordinator.setActiveColumn(1)
            }
        }
        #endif
    }

    @ViewBuilder
    private var detailContent: some View {
        ZStack(alignment: .bottom) {
            if let selectedEntry {
                ArticleReaderView(
                    store: store,
                    aiWorkspace: store.aiWorkspace,
                    entry: selectedEntry,
                    canAutomaticallyMarkRead: navigation.shouldAutomaticallyMarkRead,
                    appearanceMode: appearanceMode,
                    shortcutInvocation: readerShortcutInvocation,
                    onReaderShortcut: dispatchReaderShortcut,
                    onShortcutFeedback: { showToast($0) },
                    onSelectNextEntry: { selectNextEntry() },
                    onFocusListView: {
                        if timelineStyle == .list { focusListView() }
                        else { returnToTimeline() }
                    },
                    showsMagazineReturn: timelineStyle == .magazine,
                    isReaderCollapsed: timelineStyle != .list && isTimelineBrowsing && !isZenMode,
                    isZenMode: isZenMode,
                    onToggleZenMode: { withAnimation { isZenMode.toggle() } }
                )
                #if os(macOS)
                .environment(\.readerWebViewPreloader, readerWebViewPreloader)
                // 用户可能在列表刚出现时就选中第一篇。让 WebKit 与本地正文同时准备。
                .task { readerWebViewPreloader.warmUp() }
                #endif
                .environment(\.colorScheme, appearanceColorScheme)
                .ignoresSafeArea()
            } else {
                emptyDetailPlaceholder
                    #if os(macOS)
                    .task(id: !store.feeds.isEmpty) {
                        // 空白页与首屏列表并行准备，首次选择不必再等 WebKit 启动。
                        guard !Task.isCancelled, !store.feeds.isEmpty, selectedEntryID == nil else { return }
                        readerWebViewPreloader.warmUp()
                    }
                    #endif
            }

            toastOverlay
        }
    }

    private var selectedEntry: Entry? {
        guard let selectedEntryID else { return nil }
        return store.entry(id: selectedEntryID)
    }

    /// Clear the old reader in the same transaction as the sidebar change.
    /// Doing this later from `EntryListView.onChange` forced SwiftUI to update
    /// the split view twice and briefly kept the previous WKWebView alive while
    /// constructing the new feed list.
    private var agentFeedToReveal: UUID? {
        guard case let .agent(_, feedID, _) = navigation.request?.destination,
              selection == .feed(feedID) else { return nil }
        return feedID
    }

    private var sidebarSelection: Binding<SidebarSelection?> {
        Binding(
            get: { selection },
            set: { newSelection in
                guard newSelection != selection else { return }
                SidebarSwitchTrace.begin()
                cancelNavigationConfirmation(dismissToast: true)
                selectedEntryID = nil
                retainedEntryListIDs.removeAll()
                timelineMemory.requestSwitch()
                isTimelineBrowsing = timelineStyle != .list
                selection = newSelection
                SidebarSwitchTrace.mark("selection state updated")
            }
        )
    }

    @ViewBuilder
    private var readerToolbarCapsule: some View {
        if let selectedEntry {
            let current = store.entry(id: selectedEntry.id) ?? selectedEntry
            ReaderCapsuleToolbar(
                isBilingualActive: store.isBilingualActive(for: current.id),
                isRead: current.isRead,
                isStarred: current.isStarred,
                isZenMode: isZenMode,
                disabled: false,
                onToggleBilingual: {
                    store.toggleBilingualMode(for: current.id)
                },
                onToggleRead: {
                    store.markRead(current, read: !current.isRead)
                },
                onToggleStar: {
                    store.toggleStar(current)
                },
                onToggleZenMode: {
                    withAnimation {
                        isZenMode.toggle()
                    }
                },
                canOpenOriginal: current.url != nil,
                openOriginalKeyHint: readerShortcutKeyLabel(.openOriginal),
                onOpenOriginal: {
                    openOriginalArticle(current)
                }
            )
            .environment(\.colorScheme, appearanceColorScheme)
            .environment(\.paperAppearancePalette, store.readerAppearance.palette(for: appearanceMode))
        } else {
            EmptyView()
        }
    }

    private var emptyDetailPlaceholder: some View {
        ZStack {
            AppearanceSurface(role: .reader, appearance: store.readerAppearance, mode: appearanceMode)
                .ignoresSafeArea()
            PaperEmptyState(
                title: I18N.localized("慢读，深思"),
                description: I18N.localized("从列表中打开文章开始阅读。"),
                showsBrandIcon: true
            )
        }
        .environment(\.colorScheme, appearanceColorScheme)
        .environment(\.paperAppearancePalette, store.readerAppearance.palette(for: appearanceMode))
        .ignoresSafeArea()
    }
}

private struct FolderDeleteTarget: Identifiable, Equatable {
    var id: String { "\(accountID)::\(name)" }
    let name: String
    let accountID: String
    let isRemote: Bool
}

// List 在收集行标识时也会求值 contextMenu 的内容。把实际菜单留给 SwiftUI 在需要时展开，
// 避免每次切文都为每一个订阅重建所有文件夹、翻译选项和本地化文案。
private struct DeferredMenuItems<Items: View>: View {
    let items: () -> Items
    var body: some View { items() }
}

private extension View {
    func deferredContextMenu<Items: View>(@ViewBuilder _ items: @escaping () -> Items) -> some View {
        contextMenu { DeferredMenuItems(items: items) }
    }
}

#if os(macOS)
/// 设置页按需挂载一次，返回阅读后保留滚动和编辑状态。把返回动作留在这里，
/// 避免选中文章时 RootView 重新生成闭包，让隐藏的设置页也跟着刷新。
private struct WindowSettingsLayer: View {
    let store: AppStore
    let attention: MacSystemAttentionController
    let updateCoordinator: UpdateCoordinator
    let editor: AISettingsEditingSession
    @Binding var isPresented: Bool
    @State private var hasOpened = false

    var body: some View {
        if isPresented || hasOpened {
            SettingsView(store: store, attention: attention, updateCoordinator: updateCoordinator,
                         editor: editor, isActive: isPresented, onReturn: { isPresented = false })
                .opacity(isPresented ? 1 : 0)
                .disabled(!isPresented)
                .allowsHitTesting(isPresented)
                .accessibilityHidden(!isPresented)
                .onAppear { hasOpened = true }
        }
    }
}

/// RootView 已观察 AppStore。只让侧栏随它使用的数据变化，避免切文时重复计算整个订阅树。
/// 数组和字典保留写时复制的快照，不能用同一可变 store 的当前值与自身比较。
struct SidebarInputs: Equatable {
    let storeID: ObjectIdentifier
    let selection: SidebarSelection?
    let selectedFeedIDs: Set<UUID>
    let unreadGroups: Set<SidebarSelection>
    let timelineStyle: TimelineViewStyle
    let accounts: [AccountRecord]
    let hasFeeds: Bool
    let feeds: [String: [Feed]]
    let folders: [String: [String]]
    let counts: SidebarCounts
    let progress: [String: AccountRefreshProgress]
    let importing: Set<String>
    let reloading: Set<UUID>
    let appearance: ReaderAppearance
    let language: AppLanguage

    @MainActor
    init(store: AppStore, selection: SidebarSelection?, selectedFeedIDs: Set<UUID>,
         unreadGroups: Set<SidebarSelection>, timelineStyle: TimelineViewStyle) {
        storeID = ObjectIdentifier(store)
        self.selection = selection
        self.selectedFeedIDs = selectedFeedIDs
        self.unreadGroups = unreadGroups
        self.timelineStyle = timelineStyle
        accounts = store.accounts
        hasFeeds = !store.feeds.isEmpty
        feeds = store.feedsByAccount
        folders = store.foldersByAccount
        counts = store.sidebarCounts
        progress = store.accountRefreshProgress
        importing = store.importingAccountIDs
        reloading = store.reloadingFeedIDs
        appearance = store.readerAppearance
        language = store.appLanguage
    }
}

extension SidebarView: Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.inputs == rhs.inputs && lhs.appearanceMode == rhs.appearanceMode &&
        lhs.agentFeedToReveal == rhs.agentFeedToReveal && lhs.articleFilteredScopes == rhs.articleFilteredScopes
    }
}
#endif

private struct SidebarView: View {
    #if os(macOS)
    let store: AppStore
    let inputs: SidebarInputs
    #else
    @ObservedObject var store: AppStore
    #endif
    let appearanceMode: ReaderAppearanceMode
    @Binding var selection: SidebarSelection?
    let agentFeedToReveal: UUID?
    @Binding var unreadFilteredGroups: Set<SidebarSelection>
    @Binding var selectedFeedIDs: Set<UUID>
    @Binding var showsAddFeed: Bool
    @Binding var showsAddFolder: Bool
    @Binding var initialFeedDestination: FeedTargetDestination?
    @Binding var initialFolderAccountID: String?
    @Binding var renamingFolder: FolderIdentifiable?
    @Binding var renamingFeed: Feed?
    @Binding var showsSettings: Bool
    @Binding var showsImporter: Bool
    @Binding var showsExporter: Bool
    /// 右键菜单"按行清除过滤"入口：实际副作用由根视图持有，侧栏只负责
    /// 呈现菜单项与按子树计算的禁用态。`articleFilteredScopes` 只读，用于判断
    /// 当前行子树内是否有可清除的文章过滤。
    let articleFilteredScopes: Set<SidebarSelection>
    var onClearFeedFilters: (SidebarSelection) -> Void
    var onClearArticleFilters: (SidebarSelection) -> Void
    /// Invoked after any destructive sidebar action (delete feed/folder).
    /// The parent clears the open reader so a deleted feed's article never
    /// leaves a stale selection behind — the toolbar would otherwise render
    /// an empty capsule placeholder.
    var onDeleteSelection: () -> Void
    #if os(macOS)
    @ObservedObject var updateCoordinator: UpdateCoordinator
    #endif
    @AppStorage("sidebar_collapsed_accounts_raw") private var collapsedAccountsRaw: String = ""
    @AppStorage("sidebar_collapsed_folders_raw") private var collapsedFoldersRaw: String = ""
    @State private var showsEmptyFeedActions = false
    @State private var batchDeleteConfirmFeedIDs: Set<UUID>? = nil
    @State private var folderToDelete: FolderDeleteTarget? = nil
    @State private var deletingFolderKeys: Set<String> = []
    #if os(macOS)
    @State private var showsFeedbackPopover = false
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    #if os(macOS)
    #endif

    private var collapsedAccounts: Set<String> {
        get {
            Set(collapsedAccountsRaw.split(separator: "|||").map(String.init))
        }
        nonmutating set {
            collapsedAccountsRaw = newValue.sorted().joined(separator: "|||")
        }
    }

    private var collapsedFolders: Set<String> {
        get {
            Set(collapsedFoldersRaw.split(separator: "|||").map(String.init))
        }
        nonmutating set {
            collapsedFoldersRaw = newValue.sorted().joined(separator: "|||")
        }
    }

    private func isAccountExpandedBinding(accountID: String) -> Binding<Bool> {
        Binding(
            get: { !collapsedAccounts.contains(accountID) || agentFeedToReveal.map { store.accountID(forFeedID: $0) == accountID } == true },
            set: { isExpanded in
                var current = collapsedAccounts
                if isExpanded {
                    current.remove(accountID)
                } else {
                    current.insert(accountID)
                }
                collapsedAccounts = current
            }
        )
    }

    private func isFolderExpandedBinding(key: String) -> Binding<Bool> {
        Binding(
            get: {
                guard let id = agentFeedToReveal, let feed = store.feed(forFeedID: id), let folder = feed.folder else {
                    return !collapsedFolders.contains(key)
                }
                return !collapsedFolders.contains(key) || key == "\(store.accountID(forFeedID: id))::\(folder)"
            },
            set: { isExpanded in
                var current = collapsedFolders
                if isExpanded {
                    current.remove(key)
                } else {
                    current.insert(key)
                }
                collapsedFolders = current
            }
        )
    }

    private var selectedSidebarSelections: Binding<Set<SidebarSelection>> {
        Binding(
            get: {
                if !selectedFeedIDs.isEmpty {
                    return Set(selectedFeedIDs.map { SidebarSelection.feed($0) })
                }
                if let sel = selection {
                    return [sel]
                }
                return []
            },
            set: { newSet in
                // 原生 List 在由单项向另一项切换过渡时会短暂发射 empty set。
                // 忽略过渡瞬态的空集合，防止 selection 变为 nil 并触发 RootView 回退到 .today 导致界面闪烁
                if newSet.isEmpty {
                    return
                }
                let feeds = newSet.compactMap { sel -> UUID? in
                    if case let .feed(id) = sel { return id }
                    return nil
                }
                if feeds.count > 1 {
                    selectedFeedIDs = Set(feeds)
                    selection = .feeds(Set(feeds))
                } else if feeds.count == 1, newSet.count == 1 {
                    let singleID = feeds[0]
                    selectedFeedIDs = [singleID]
                    selection = .feed(singleID)
                } else if let firstNonFeed = newSet.first(where: {
                    if case .feed = $0 { return false } else { return true }
                }) {
                    selectedFeedIDs = []
                    selection = firstNonFeed
                }
            }
        )
    }

    private var filtersUnreadFeeds: Bool { !unreadFilteredGroups.isEmpty }

    private func visibleFeeds(_ feeds: [Feed], accountID: String, folder: String? = nil) -> [Feed] {
        let filtersAccount = unreadFilteredGroups.contains(.account(accountID))
        let filtersFolder = folder.map { unreadFilteredGroups.contains(.folder(accountID: accountID, folderName: $0)) } ?? false
        guard filtersAccount || filtersFolder else { return feeds }
        return feeds.filter { $0.id == agentFeedToReveal || store.unreadCount(feedID: $0.id) > 0 }
    }

    private func filterAction(for row: SidebarSelection) -> (() -> Void)? {
        guard selection == row || unreadFilteredGroups.contains(row) else { return nil }
        return {
            withAnimation(feedFilterAnimation) {
                let enabling = !unreadFilteredGroups.contains(row)
                if enabling {
                    unreadFilteredGroups.insert(row)
                } else {
                    unreadFilteredGroups.remove(row)
                }
                // 开启 Feed 源过滤时自动展开有未读的账号与文件夹；取消时只恢复订阅可见性，
                // 不改变当前展开状态，避免把用户原本展开的文件夹收起。
                // Feed 源过滤（侧栏订阅显隐）与文章过滤（列表仅显示未读）是两套独立状态，
                // 此处严禁读写 articleFilteredScopes。
                guard enabling else { return }
                switch row {
                case let .account(id):
                    isAccountExpandedBinding(accountID: id).wrappedValue = true
                    for folder in store.folders(for: id) where store.unreadCount(folder: folder, accountID: id) > 0 {
                        isFolderExpandedBinding(key: "\(id)::\(folder)").wrappedValue = true
                    }
                case let .folder(id, name):
                    if store.unreadCount(folder: name, accountID: id) > 0 {
                        isAccountExpandedBinding(accountID: id).wrappedValue = true
                        isFolderExpandedBinding(key: "\(id)::\(name)").wrappedValue = true
                    }
                default: break
                }
            }
        }
    }

    private var feedFilterAnimation: Animation? {
        reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.2)
    }

    /// 右键菜单的"按行清除过滤"组：账号行提供 Feed 源过滤与文章过滤两个清除项；
    /// 文件夹/订阅行只提供文章过滤清除项（其子树内不存在更深层的 Feed 源过滤分组）。
    /// 禁用态按该行子树内是否存在可清除项计算，保持入口可发现。
    @ViewBuilder
    private func unreadFilterClearMenuItems(for scope: SidebarSelection, includesFeedFilters: Bool) -> some View {
        Divider()
        if includesFeedFilters {
            Button {
                onClearFeedFilters(scope)
            } label: {
                Label(I18N.localized("清除所有订阅过滤"), systemImage: "line.3.horizontal.decrease")
            }
            .disabled(!unreadFilteredGroups.contains { sidebarScopeContains(scope, $0, store: store) })
        }

        Button {
            onClearArticleFilters(scope)
        } label: {
            Label(I18N.localized("清除所有文章过滤"), systemImage: "doc.plaintext")
        }
        .disabled(!articleFilteredScopes.contains { sidebarScopeContains(scope, $0, store: store) })
    }

    private func selectAccount(_ id: String) {
        if selection == .account(id) {
            withAnimation(feedFilterAnimation) {
                isAccountExpandedBinding(accountID: id).wrappedValue.toggle()
            }
        } else {
            selectedFeedIDs = []
            selection = .account(id)
        }
    }

    private var remoteAccounts: [AccountRecord] {
        store.accounts.filter { AccountType(rawValue: $0.type)?.isRemote == true && $0.isEnabled }
    }

    var body: some View {
        List(selection: selectedSidebarSelections) {
            readingSection
            if store.isAccountEnabled("local-default") {
                localSubscriptionsSection
            }
            ForEach(remoteAccounts) { account in
                remoteAccountSection(account)
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        #if os(macOS)
        .scrollIndicators(.never, axes: .vertical)
        #endif
        .overlay {
            let hasAnyAccount = store.isAccountEnabled("local-default") || !remoteAccounts.isEmpty
            if !hasAnyAccount {
                PaperEmptyState(
                    title: I18N.localized("未启用任何账号"),
                    description: I18N.localized("请前往“设置 -> 账号”启用本地或远端订阅账号。"),
                    systemImage: "person.crop.circle.badge.xmark"
                )
            } else if (store.isAccountEnabled("local-default") ? store.feeds.isEmpty : true) && remoteAccounts.allSatisfy({ store.rootFeeds(for: $0.id).isEmpty && store.folders(for: $0.id).isEmpty }) {
                ColumnEmptyPrompt(
                    title: I18N.shared.localized("添加或导入 Feed", "Add or import Feed"),
                    isFeed: true,
                    iconAction: { showsEmptyFeedActions = true }
                )
                .foregroundStyle(Color(paperHex: store.readerAppearance.palette(for: appearanceMode).accentHex))
                .fixedSize()
                .popover(isPresented: $showsEmptyFeedActions) {
                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            showsEmptyFeedActions = false
                            initialFeedDestination = nil
                            showsAddFeed = true
                        } label: {
                            Label(I18N.localized("添加订阅"), systemImage: "plus.circle")
                        }
                        Button {
                            showsEmptyFeedActions = false
                            showsImporter = true
                        } label: {
                            Label(I18N.localized("导入 OPML"), systemImage: "square.and.arrow.down")
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(16)
                }
                .accessibilityIdentifier("sidebar.empty.addOrImport")
            }
        }
        .onChange(of: store.accounts) {
            validateSelectionAgainstEnabledAccounts()
        }
        .safeAreaInset(edge: .bottom) {
            settingsFooter
        }
        #if os(macOS)
        .safeAreaInset(edge: .top) {
            Color.clear.frame(height: 44)
        }
        #endif
        .background {
            AppearanceSurface(
                role: .sidebar,
                appearance: store.readerAppearance,
                mode: appearanceMode,
                textureOpacity: 0.52
            )
            .ignoresSafeArea()
        }
        .environment(\.colorScheme, appearanceColorScheme)
        .environment(\.paperAppearancePalette, store.readerAppearance.palette(for: appearanceMode))
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                refreshButton
                addButton
            }
        }
        #endif
        .alert("确认删除订阅", isPresented: Binding(
            get: { batchDeleteConfirmFeedIDs != nil },
            set: { if !$0 { batchDeleteConfirmFeedIDs = nil } }
        )) {
            Button(I18N.localized("取消"), role: .cancel) { batchDeleteConfirmFeedIDs = nil }
            Button(I18N.localized("删除"), role: .destructive) {
                if let ids = batchDeleteConfirmFeedIDs {
                    store.deleteFeeds(ids)
                    selectedFeedIDs = []
                    selection = .today
                    onDeleteSelection()
                }
                batchDeleteConfirmFeedIDs = nil
            }
        } message: {
            if let ids = batchDeleteConfirmFeedIDs {
                Text(I18N.shared.localizedFormat("确定要删除选中的 %lld 个订阅源及其所有文章吗？此操作无法撤销。", ids.count))
            }
        }
        .alert(I18N.localized("确认删除文件夹"), isPresented: Binding(
            get: { folderToDelete != nil },
            set: { if !$0 { folderToDelete = nil } }
        )) {
            Button(I18N.localized("取消"), role: .cancel) { folderToDelete = nil }
            Button(I18N.localized("删除"), role: .destructive) {
                if let target = folderToDelete {
                    let key = "\(target.accountID)::\(target.name)"
                    deletingFolderKeys.insert(key)
                    if case let .folder(acc, f) = selection, acc == target.accountID && f == target.name {
                        selection = .today
                    }
                    onDeleteSelection()
                    Task {
                        await store.deleteFolderAsync(target.name, accountID: target.accountID)
                        await MainActor.run {
                            _ = withAnimation {
                                deletingFolderKeys.remove(key)
                            }
                        }
                    }
                }
                folderToDelete = nil
            }
        } message: {
            if let target = folderToDelete {
                if target.isRemote {
                    Text(I18N.localized("删除文件夹将连带删除该目录下的所有订阅及远程订阅，此操作无法撤销。是否继续？"))
                } else {
                    Text(I18N.localized("确定要删除此文件夹吗？文件夹内的订阅源将移动到未分类。"))
                }
            }
        }
        .onDeleteCommand {
            if !selectedFeedIDs.isEmpty {
                batchDeleteConfirmFeedIDs = selectedFeedIDs
            } else if case let .feed(id) = selection {
                batchDeleteConfirmFeedIDs = [id]
            } else if case let .feeds(ids) = selection {
                batchDeleteConfirmFeedIDs = ids
            }
        }
    }

    @ViewBuilder
    private var settingsFooter: some View {
        VStack(spacing: 0) {
            Divider()
                .opacity(0.15)
            HStack(spacing: 8) {
                Button(action: showSettings) {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(I18N.localized("设置"))
                .help(I18N.localized("设置"))

                #if os(macOS)
                Button {
                    showsFeedbackPopover.toggle()
                } label: {
                    Image(systemName: "exclamationmark.bubble")
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(I18N.shared.localized("反馈与联系", "Feedback & Contact"))
                .help(I18N.shared.localized("反馈与联系", "Feedback & Contact"))
                .popover(isPresented: $showsFeedbackPopover, arrowEdge: .bottom) {
                    FeedbackPopoverView(store: store) {
                        showsFeedbackPopover = false
                    }
                }
                #endif

                Spacer(minLength: 0)

                #if os(macOS)
                UpdateCapsule(coordinator: updateCoordinator)
                #endif
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            // 高度恒定：胶囊的出现/消失与内容变化不得改变侧边栏底部高度
            .frame(height: 44)
        }
        .background(
            AppearanceHeaderSurface(
                role: .sidebar,
                appearance: store.readerAppearance,
                mode: appearanceMode
            )
        )
    }
    @ViewBuilder
    private var readingSection: some View {
        Section(I18N.localized("阅读")) {
            SidebarRow(I18N.shared.localized("今天"), systemImage: "sun.max", count: store.sidebarCounts.todayUnread)
            .equatable()
                .tag(SidebarSelection.today)
            SidebarRow(I18N.shared.localized("未读"), systemImage: "circle", count: store.sidebarCounts.allUnread)
            .equatable()
                .tag(SidebarSelection.unread)
            SidebarRow(I18N.shared.localized("收藏"), systemImage: "star", count: store.sidebarCounts.starred)
            .equatable()
                .tag(SidebarSelection.starred)
        }
    }

    @ViewBuilder
    private var localSubscriptionsSection: some View {
        Section {
            DisclosureGroup(isExpanded: isAccountExpandedBinding(accountID: "local-default")) {
                ForEach(visibleFeeds(store.rootFeeds(for: "local-default"), accountID: "local-default")) { feed in
                    feedRow(feed)
                        .moveDisabled(filtersUnreadFeeds)
                        .transition(.opacity)
                }
                .onMove { fromOffsets, toOffset in
                    guard !filtersUnreadFeeds else { return }
                    store.reorderRootFeeds(fromOffsets: fromOffsets, toOffset: toOffset)
                }
                .animation(feedFilterAnimation, value: visibleFeeds(store.rootFeeds(for: "local-default"), accountID: "local-default").map(\.id))

                ForEach(store.folders(for: "local-default"), id: \.self) { folder in
                    let key = "local-default::\(folder)"
                    DisclosureGroup(
                        isExpanded: isFolderExpandedBinding(key: key),
                        content: {
                            ForEach(visibleFeeds(store.feeds(in: folder, for: "local-default"), accountID: "local-default", folder: folder)) { feed in
                                feedRow(feed, inFolder: true)
                                    .moveDisabled(filtersUnreadFeeds)
                                    .transition(.opacity)
                            }
                            .onMove { fromOffsets, toOffset in
                                guard !filtersUnreadFeeds else { return }
                                store.reorderFeeds(in: folder, fromOffsets: fromOffsets, toOffset: toOffset)
                            }
                            .animation(feedFilterAnimation, value: visibleFeeds(store.feeds(in: folder, for: "local-default"), accountID: "local-default", folder: folder).map(\.id))
                        },
                        label: {
                            folderRow(folder, accountID: "local-default")
                        }
                    )
                }
                .onMove { fromOffsets, toOffset in
                    guard !filtersUnreadFeeds else { return }
                    store.reorderFolders(fromOffsets: fromOffsets, toOffset: toOffset)
                }
            } label: {
                accountRow(I18N.localized("我的 Mac"), accountID: "local-default")
            }
        }
    }

    @ViewBuilder
    private func remoteAccountSection(_ account: AccountRecord) -> some View {
        Section {
            DisclosureGroup(isExpanded: isAccountExpandedBinding(accountID: account.id)) {
                ForEach(visibleFeeds(store.rootFeeds(for: account.id), accountID: account.id)) { feed in
                    remoteFeedRow(feed, accountID: account.id)
                        .moveDisabled(account.type != AccountType.iCloud.rawValue || filtersUnreadFeeds)
                        .transition(.opacity)
                }
                .onMove { fromOffsets, toOffset in
                    guard account.type == AccountType.iCloud.rawValue, !filtersUnreadFeeds else { return }
                    store.reorderRootFeeds(fromOffsets: fromOffsets, toOffset: toOffset, accountID: account.id)
                }
                .animation(feedFilterAnimation, value: visibleFeeds(store.rootFeeds(for: account.id), accountID: account.id).map(\.id))

                ForEach(store.folders(for: account.id), id: \.self) { folder in
                    let key = "\(account.id)::\(folder)"
                    DisclosureGroup(
                        isExpanded: isFolderExpandedBinding(key: key),
                        content: {
                            ForEach(visibleFeeds(store.feeds(in: folder, for: account.id), accountID: account.id, folder: folder)) { feed in
                                remoteFeedRow(feed, accountID: account.id, inFolder: true)
                                    .moveDisabled(account.type != AccountType.iCloud.rawValue || filtersUnreadFeeds)
                                    .transition(.opacity)
                            }
                            .onMove { fromOffsets, toOffset in
                                guard account.type == AccountType.iCloud.rawValue, !filtersUnreadFeeds else { return }
                                store.reorderFeeds(in: folder, fromOffsets: fromOffsets, toOffset: toOffset, accountID: account.id)
                            }
                            .animation(feedFilterAnimation, value: visibleFeeds(store.feeds(in: folder, for: account.id), accountID: account.id, folder: folder).map(\.id))
                        },
                        label: {
                            if account.type == AccountType.iCloud.rawValue { folderRow(folder, accountID: account.id) }
                            else { remoteFolderRow(folder, accountID: account.id) }
                        }
                    )
                }
                .onMove { fromOffsets, toOffset in
                    guard account.type == AccountType.iCloud.rawValue, !filtersUnreadFeeds else { return }
                    store.reorderFolders(fromOffsets: fromOffsets, toOffset: toOffset, accountID: account.id)
                }
            } label: {
                accountRow(account.displayName, accountID: account.id)
            }
        }
    }

    @State private var targetedAccountIDs: Set<String> = []

    private func accountRow(_ title: String, accountID: String) -> some View {
        let isCloud = store.accounts.contains { $0.id == accountID && $0.type == AccountType.iCloud.rawValue }
        var counted = Set<UUID>()
        let count = store.feeds(for: accountID).reduce(0) { total, feed in
            total + (counted.insert(feed.id).inserted ? store.unreadCount(feedID: feed.id) : 0)
        }
        return SidebarRow(title, systemImage: isCloud ? "icloud" : "desktopcomputer",
                   count: count,
                   syncProgress: store.accountRefreshProgress[accountID] ?? (store.importingAccountIDs.contains(accountID) ? AccountRefreshProgress() : nil), pulsesWhileSyncing: true, isSelected: selection == .account(accountID),
                   isFiltered: unreadFilteredGroups.contains(.account(accountID)), onToggleFilter: filterAction(for: .account(accountID)))
            .equatable()
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
            .tag(SidebarSelection.account(accountID))
            .onTapGesture { selectAccount(accountID) }
            .background(RoundedRectangle(cornerRadius: 6).fill(targetedAccountIDs.contains(accountID) ? Color.accentColor.opacity(0.18) : Color.clear))
            .help(I18N.shared.localized("拖入其他账号的订阅以添加副本，来源订阅会保留。", "Drop feeds from another account to add copies and keep the originals."))
            .dropDestination(for: String.self) { items, _ in
                let ids = Set(items.flatMap { $0.split(separator: ",").compactMap { UUID(uuidString: String($0)) } })
                return store.acceptFeedDrop(ids, toFolder: nil, accountID: accountID)
            } isTargeted: { targeted in
                if targeted { targetedAccountIDs.insert(accountID) }
                else { targetedAccountIDs.remove(accountID) }
            }
            .deferredContextMenu {
                Button {
                    initialFeedDestination = FeedTargetDestination(accountID: accountID, folder: nil)
                    showsAddFeed = true
                } label: {
                    Label(I18N.localized("添加订阅..."), systemImage: "plus")
                }

                Button {
                    initialFolderAccountID = accountID
                    showsAddFolder = true
                } label: {
                    Label(I18N.localized("新建文件夹..."), systemImage: "folder.badge.plus")
                }

                unreadFilterClearMenuItems(for: .account(accountID), includesFeedFilters: true)
            }
    }

    @ViewBuilder
    private func remoteFolderRow(_ folder: String, accountID: String) -> some View {
        let count = store.unreadCount(folder: folder, accountID: accountID)
        let key = "\(accountID)::\(folder)"
        let isDeleting = deletingFolderKeys.contains(key)
        FolderRowView(folder: folder, isExpanded: isFolderExpandedBinding(key: key).wrappedValue,
            unreadCount: count, isSyncing: store.accountRefreshProgress[accountID] != nil || isDeleting || store.importingAccountIDs.contains(accountID),
            isFiltered: unreadFilteredGroups.contains(.folder(accountID: accountID, folderName: folder)),
            onToggleFilter: filterAction(for: .folder(accountID: accountID, folderName: folder))) { ids in
                store.acceptFeedDrop(ids, toFolder: folder, accountID: accountID)
            }
            .contentShape(Rectangle())
            .tag(SidebarSelection.folder(accountID: accountID, folderName: folder))
            .onTapGesture {
                if selection == .folder(accountID: accountID, folderName: folder) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isFolderExpandedBinding(key: key).wrappedValue.toggle()
                    }
                } else {
                    selection = .folder(accountID: accountID, folderName: folder)
                }
            }
            .deferredContextMenu {
                Button {
                    initialFeedDestination = FeedTargetDestination(accountID: accountID, folder: folder)
                    showsAddFeed = true
                } label: {
                    Label(I18N.localized("添加订阅..."), systemImage: "plus")
                }

                Divider()

                Button {
                    store.markAllRead(accountID: accountID, folder: folder)
                } label: {
                    Label(I18N.localized("全部已读"), systemImage: "checkmark.circle")
                }

                unreadFilterClearMenuItems(for: .folder(accountID: accountID, folderName: folder), includesFeedFilters: false)

                Divider()

                Button(role: .destructive) {
                    folderToDelete = FolderDeleteTarget(name: folder, accountID: accountID, isRemote: true)
                } label: {
                    Label(I18N.localized("删除文件夹"), systemImage: "trash")
                }
            }
    }

    @ViewBuilder
    private func remoteFeedRow(_ feed: Feed, accountID: String, inFolder: Bool = false) -> some View {
        remoteFeedRowContent(feed, accountID: accountID, inFolder: inFolder)
            .draggable(selectedFeedIDs.contains(feed.id) && selectedFeedIDs.count > 1 ? selectedFeedIDs.map(\.uuidString).joined(separator: ",") : feed.id.uuidString)
    }

    private func remoteFeedRowContent(_ feed: Feed, accountID: String, inFolder: Bool = false) -> some View {
        SidebarRow(
            feed.title,
            systemImage: "dot.radiowaves.left.and.right",
            iconURL: feed.iconURL,
            count: store.unreadCount(feedID: feed.id),
            feedID: feed.id,
            syncProgress: store.isFeedReloading(feed.id) ? AccountRefreshProgress(phase: .preparing) : nil,
            pulsesWhileSyncing: true
        )
            .equatable()
            .padding(.leading, inFolder ? -12 : 0)
            .tag(SidebarSelection.feed(feed.id))
            .deferredContextMenu {
                if selectedFeedIDs.contains(feed.id) && selectedFeedIDs.count > 1 {
                    Button {
                        let unreadIDs = store.entryListItems(feedIDs: selectedFeedIDs).filter { !$0.isRead }.map { $0.id }
                        store.markRead(entryIDs: unreadIDs)
                    } label: {
                        Label(I18N.shared.localizedFormat("标记选中源全部已读 (%lld)", selectedFeedIDs.count), systemImage: "checkmark.circle")
                    }

                    Button {
                        let urls = store.feeds(for: accountID).filter { selectedFeedIDs.contains($0.id) }.map { $0.feedURL.absoluteString }.joined(separator: "\n")
                        copyToClipboard(urls)
                    } label: {
                        Label(I18N.shared.localizedFormat("复制选中订阅链接 (%lld)", selectedFeedIDs.count), systemImage: "doc.on.doc")
                    }

                    if store.accounts.contains(where: { $0.id == accountID && $0.type == AccountType.iCloud.rawValue }) {
                        cloudMoveMenu(feedIDs: selectedFeedIDs, accountID: accountID, multiple: true)
                    }

                    unreadFilterClearMenuItems(for: .feeds(selectedFeedIDs), includesFeedFilters: false)

                    Divider()

                    Button(role: .destructive) {
                        batchDeleteConfirmFeedIDs = selectedFeedIDs
                    } label: {
                        Label(I18N.shared.localizedFormat("删除选中的订阅 (%lld)", selectedFeedIDs.count), systemImage: "trash")
                    }
                } else {
                    Button {
                        Task {
                            await store.reloadFeed(feedID: feed.id)
                        }
                    } label: {
                        Label(I18N.localized("重新获取此订阅", englishFallback: "Reload Feed"), systemImage: "arrow.clockwise")
                    }
                    Divider()
                    TranslationFeedListMenu(store: store, feedID: feed.id, accountID: accountID)
                    Divider()
                    Button {
                        store.markAllRead(feedID: feed.id)
                    } label: {
                        Label(I18N.localized("全部已读"), systemImage: "checkmark.circle")
                    }

                    unreadFilterClearMenuItems(for: .feed(feed.id), includesFeedFilters: false)

                    Button {
                        copyToClipboard(feed.feedURL.absoluteString)
                    } label: {
                        Label(I18N.localized("复制订阅"), systemImage: "doc.on.doc")
                    }

                    if store.accounts.contains(where: { $0.id == accountID && $0.type == AccountType.iCloud.rawValue }) {
                        cloudMoveMenu(feedIDs: [feed.id], accountID: accountID, multiple: false)
                    }

                    Button {
                        renamingFeed = feed
                    } label: {
                        Label(I18N.localized("重命名订阅...", englishFallback: "Rename Feed..."), systemImage: "pencil")
                    }

                    Divider()

                    Button(role: .destructive) {
                        store.deleteFeed(feed)
                        if selection == .feed(feed.id) {
                            selection = .today
                        }
                        onDeleteSelection()
                    } label: {
                        Label(I18N.localized("删除订阅"), systemImage: "trash")
                    }
                }
            }
    }

    private func cloudMoveMenu(feedIDs: Set<UUID>, accountID: String, multiple: Bool) -> some View {
        Menu {
            Button(I18N.localized("无分类")) {
                store.moveFeeds(feedIDs, toFolder: nil, accountID: accountID)
            }
            if !store.folders(for: accountID).isEmpty {
                Divider()
                ForEach(store.folders(for: accountID), id: \.self) { targetFolder in
                    Button(targetFolder) {
                        guard store.moveFeeds(feedIDs, toFolder: targetFolder, accountID: accountID) else { return }
                        var current = collapsedFolders
                        current.remove("\(accountID)::\(targetFolder)")
                        collapsedFolders = current
                    }
                }
            }
            Divider()
            Button {
                initialFolderAccountID = accountID
                showsAddFolder = true
            } label: {
                Label(I18N.localized("新建文件夹..."), systemImage: "folder.badge.plus")
            }
        } label: {
            Label(I18N.localized(multiple ? "移动选中项到文件夹" : "移动到文件夹"), systemImage: "folder")
        }
    }

    @ViewBuilder
    private var refreshButton: some View {
        Button {
            Task {
                await store.refresh()
            }
        } label: {
            refreshIcon
        }
        .disabled(store.isRefreshing)
        .accessibilityLabel(I18N.localized("手动刷新"))
        .help(I18N.localized("刷新所有订阅"))
    }

    @ViewBuilder
    private var refreshIcon: some View {
        if store.isRefreshing {
            ProgressView()
                .controlSize(.small)
        } else {
            Image(systemName: "arrow.clockwise")
        }
    }

    @ViewBuilder
    private var addButton: some View {
        Menu {
            Button {
                initialFeedDestination = nil
                showsAddFeed = true
            } label: { Label(I18N.localized("添加订阅"), systemImage: "plus") }
            Button {
                initialFolderAccountID = nil
                showsAddFolder = true
            } label: { Label(I18N.localized("新建文件夹"), systemImage: "folder.badge.plus") }
            Divider()
            Button { showsImporter = true } label: { Label(I18N.localized("导入 OPML"), systemImage: "square.and.arrow.down") }
            Button { showsExporter = true } label: { Label(I18N.localized("导出 OPML"), systemImage: "square.and.arrow.up") }
        } label: {
            Image(systemName: "plus")
        }
        .accessibilityLabel(I18N.localized("新建与更多"))
        .help(I18N.localized("添加订阅或新建文件夹"))
    }

    @ViewBuilder
    private func folderRow(_ folder: String, accountID: String = "local-default") -> some View {
        let key = "\(accountID)::\(folder)"
        let isDeleting = deletingFolderKeys.contains(key)
        FolderRowView(folder: folder, isExpanded: isFolderExpandedBinding(key: key).wrappedValue, unreadCount: store.unreadCount(folder: folder, accountID: accountID), isSyncing: (store.accountRefreshProgress[accountID] != nil) || isDeleting, isFiltered: unreadFilteredGroups.contains(.folder(accountID: accountID, folderName: folder)), onToggleFilter: filterAction(for: .folder(accountID: accountID, folderName: folder))) { feedIDs in
            guard store.acceptFeedDrop(feedIDs, toFolder: folder, accountID: accountID) else { return false }
            var current = collapsedFolders
            current.remove(key)
            current.remove(folder)
            collapsedFolders = current
            return true
        }
        .contentShape(Rectangle())
        .tag(SidebarSelection.folder(accountID: accountID, folderName: folder))
        .onTapGesture {
            if selection == .folder(accountID: accountID, folderName: folder) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isFolderExpandedBinding(key: key).wrappedValue.toggle()
                }
            } else {
                selection = .folder(accountID: accountID, folderName: folder)
            }
        }
            .deferredContextMenu {
                Button {
                    initialFeedDestination = FeedTargetDestination(accountID: accountID, folder: folder)
                    showsAddFeed = true
                } label: {
                    Label(I18N.localized("添加订阅..."), systemImage: "plus")
                }

                Divider()

                Button {
                    let unreadIDs = store.entryListItems(folder: folder, accountID: accountID).filter { !$0.isRead }.map { $0.id }
                    store.markRead(entryIDs: unreadIDs)
                } label: {
                    Label(I18N.localized("全部已读"), systemImage: "checkmark.circle")
                }

                unreadFilterClearMenuItems(for: .folder(accountID: accountID, folderName: folder), includesFeedFilters: false)

                Button {
                    renamingFolder = FolderIdentifiable(name: folder, accountID: accountID)
                } label: {
                    Label(I18N.localized("重命名文件夹"), systemImage: "pencil")
                }

                Divider()

                Button(role: .destructive) {
                    folderToDelete = FolderDeleteTarget(name: folder, accountID: accountID, isRemote: false)
                } label: {
                    Label(I18N.localized("删除文件夹"), systemImage: "trash")
                }
            }
    }

    @ViewBuilder
    private func feedRow(_ feed: Feed, inFolder: Bool = false) -> some View {
        SidebarRow(
            feed.title,
            systemImage: "dot.radiowaves.left.and.right",
            iconURL: feed.iconURL,
            count: store.unreadCount(feedID: feed.id),
            feedID: feed.id,
            syncProgress: store.isFeedReloading(feed.id) ? AccountRefreshProgress(phase: .preparing) : nil,
            pulsesWhileSyncing: true
        )
            .equatable()
            .padding(.leading, inFolder ? -12 : 0)
            .tag(SidebarSelection.feed(feed.id))
            .draggable(selectedFeedIDs.contains(feed.id) && selectedFeedIDs.count > 1 ? selectedFeedIDs.map(\.uuidString).joined(separator: ",") : feed.id.uuidString) {
                HStack(spacing: 6) {
                    if let iconURL = feed.iconURL {
                        FeedFaviconView(feedID: feed.id, iconURL: iconURL, title: feed.title, size: 14)
                    } else {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(feed.title)
                        .font(.system(size: 13, weight: .medium))
                    if selectedFeedIDs.contains(feed.id) && selectedFeedIDs.count > 1 {
                        Text("\(selectedFeedIDs.count)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.accentColor, in: Capsule())
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Color(paperHex: store.readerAppearance.backgroundHex(for: appearanceMode, surface: .sidebar)),
                    in: Capsule()
                )
                .shadow(color: .black.opacity(0.15), radius: 4, x: 0, y: 2)
            }
            .deferredContextMenu {
                if selectedFeedIDs.contains(feed.id) && selectedFeedIDs.count > 1 {
                    Button {
                        let unreadIDs = store.entryListItems(feedIDs: selectedFeedIDs).filter { !$0.isRead }.map { $0.id }
                        store.markRead(entryIDs: unreadIDs)
                    } label: {
                        Label(I18N.shared.localizedFormat("标记选中源全部已读 (%lld)", selectedFeedIDs.count), systemImage: "checkmark.circle")
                    }

                    Button {
                        let urls = store.feeds.filter { selectedFeedIDs.contains($0.id) }.map { $0.feedURL.absoluteString }.joined(separator: "\n")
                        copyToClipboard(urls)
                    } label: {
                        Label(I18N.shared.localizedFormat("复制选中订阅链接 (%lld)", selectedFeedIDs.count), systemImage: "doc.on.doc")
                    }

                    Menu {
                        Button {
                            store.setFeedFolder(feedIDs: selectedFeedIDs, folder: nil)
                        } label: {
                            Text(I18N.localized("无分类"))
                        }

                        if !store.folders.isEmpty {
                            Divider()
                            ForEach(store.folders, id: \.self) { targetFolder in
                                Button {
                                    store.setFeedFolder(feedIDs: selectedFeedIDs, folder: targetFolder)
                                    var current = collapsedFolders
                                    current.remove("local-default::\(targetFolder)")
                                    current.remove(targetFolder)
                                    collapsedFolders = current
                                } label: {
                                    Text(targetFolder)
                                }
                            }
                        }

                        Divider()

                        Button {
                            showsAddFolder = true
                        } label: {
                            Label(I18N.localized("新建文件夹..."), systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Label(I18N.localized("移动选中项到文件夹"), systemImage: "folder")
                    }

                    unreadFilterClearMenuItems(for: .feeds(selectedFeedIDs), includesFeedFilters: false)

                    Divider()

                    Button(role: .destructive) {
                        batchDeleteConfirmFeedIDs = selectedFeedIDs
                    } label: {
                        Label(I18N.shared.localizedFormat("删除选中的订阅 (%lld)", selectedFeedIDs.count), systemImage: "trash")
                    }
                } else {
                    Button {
                        Task {
                            await store.reloadFeed(feedID: feed.id)
                        }
                    } label: {
                        Label(I18N.localized("重新获取此订阅", englishFallback: "Reload Feed"), systemImage: "arrow.clockwise")
                    }
                    Divider()

                    Button {
                        let unreadIDs = store.entryListItems(feedID: feed.id).filter { !$0.isRead }.map { $0.id }
                        store.markRead(entryIDs: unreadIDs)
                    } label: {
                        Label(I18N.localized("全部已读"), systemImage: "checkmark.circle")
                    }

                    unreadFilterClearMenuItems(for: .feed(feed.id), includesFeedFilters: false)

                    TranslationFeedListMenu(store: store, feedID: feed.id, accountID: "local-default")
                    Divider()

                    Button {
                        copyToClipboard(feed.feedURL.absoluteString)
                    } label: {
                        Label(I18N.localized("复制订阅"), systemImage: "doc.on.doc")
                    }

                    Menu {
                        Button {
                            store.setFeedFolder(feed, folder: nil)
                        } label: {
                            if feed.folder == nil {
                                Label(I18N.localized("无分类"), systemImage: "checkmark")
                            } else {
                                Text(I18N.localized("无分类"))
                            }
                        }

                        if !store.folders.isEmpty {
                            Divider()
                            ForEach(store.folders, id: \.self) { targetFolder in
                                Button {
                                    store.setFeedFolder(feed, folder: targetFolder)
                                    var current = collapsedFolders
                                    current.remove("local-default::\(targetFolder)")
                                    current.remove(targetFolder)
                                    collapsedFolders = current
                                } label: {
                                    if feed.folder == targetFolder {
                                        Label(targetFolder, systemImage: "checkmark")
                                    } else {
                                        Text(targetFolder)
                                    }
                                }
                            }
                        }

                        Divider()

                        Button {
                            showsAddFolder = true
                        } label: {
                            Label(I18N.localized("新建文件夹..."), systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Label(I18N.localized("移动到文件夹"), systemImage: "folder")
                    }

                    Button {
                        renamingFeed = feed
                    } label: {
                        Label(I18N.localized("重命名订阅...", englishFallback: "Rename Feed..."), systemImage: "pencil")
                    }

                    Divider()

                    Button(role: .destructive) {
                        store.deleteFeed(feed)
                        if selection == .feed(feed.id) {
                            selection = .today
                        }
                        onDeleteSelection()
                    } label: {
                        Label(I18N.localized("删除订阅"), systemImage: "trash")
                    }
                }
            }
    }

    private func showSettings() {
        showsSettings = true
    }

    private func copyToClipboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = text
        #endif
    }

    private func validateSelectionAgainstEnabledAccounts() {
        guard let sel = selection else { return }
        switch sel {
        case .account(let accountID), .folder(let accountID, _):
            if !store.isAccountEnabled(accountID) {
                selection = .today
            }
        case .feed(let feedID):
            let feedAccountID = store.accountID(forFeedID: feedID)
            if !store.isAccountEnabled(feedAccountID) {
                selection = .today
                selectedFeedIDs = []
            }
        default:
            break
        }
    }

    private var appearanceColorScheme: ColorScheme {
        store.readerAppearance.palette(for: appearanceMode).colorScheme == .dark ? .dark : .light
    }

    private var appearanceMutedColor: Color {
        Color(paperHex: store.readerAppearance.palette(for: appearanceMode).mutedHex)
    }
}

/// 与侧栏 SF 文件夹共用 18 点占位，展开时显示向前倾斜的封面。
private struct OpenSidebarFolder: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        // 后盖与标签页。
        path.move(to: CGPoint(x: 2.5, y: 14.5))
        path.addQuadCurve(to: CGPoint(x: 1, y: 12.8), control: CGPoint(x: 1, y: 14.5))
        path.addLine(to: CGPoint(x: 1, y: 4))
        path.addQuadCurve(to: CGPoint(x: 2.5, y: 2.5), control: CGPoint(x: 1, y: 2.5))
        path.addLine(to: CGPoint(x: 6, y: 2.5))
        path.addLine(to: CGPoint(x: 8, y: 4.3))
        path.addLine(to: CGPoint(x: 14, y: 4.3))
        path.addQuadCurve(to: CGPoint(x: 15.5, y: 5.8), control: CGPoint(x: 15.5, y: 4.3))
        path.addLine(to: CGPoint(x: 15.5, y: 7.2))
        // 打开的前盖，保留小尺寸下清晰的圆角轮廓。
        path.move(to: CGPoint(x: 2.5, y: 14.5))
        path.addLine(to: CGPoint(x: 5, y: 8.2))
        path.addQuadCurve(to: CGPoint(x: 6.4, y: 7.2), control: CGPoint(x: 5.4, y: 7.2))
        path.addLine(to: CGPoint(x: 16, y: 7.2))
        path.addQuadCurve(to: CGPoint(x: 16.8, y: 8.5), control: CGPoint(x: 17.5, y: 7.2))
        path.addLine(to: CGPoint(x: 14.6, y: 13.6))
        path.addQuadCurve(to: CGPoint(x: 13.2, y: 14.5), control: CGPoint(x: 14.2, y: 14.5))
        path.addLine(to: CGPoint(x: 2.5, y: 14.5))
        return path.applying(CGAffineTransform(scaleX: rect.width / 18, y: rect.height / 18)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

struct SidebarRow: View, Equatable {
    // 带操作闭包的行始终更新，避免复用过期操作；普通 Feed 行可跳过无关批次重绘。
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.canSkipUpdates && rhs.canSkipUpdates && lhs.title == rhs.title
            && lhs.systemImage == rhs.systemImage && lhs.iconURL == rhs.iconURL
            && lhs.count == rhs.count && lhs.feedID == rhs.feedID
            && lhs.isFiltered == rhs.isFiltered && lhs.syncProgress == rhs.syncProgress
            && lhs.isSyncing == rhs.isSyncing && lhs.pulsesWhileSyncing == rhs.pulsesWhileSyncing
            && lhs.isSelected == rhs.isSelected
    }
    let canSkipUpdates: Bool
    let title: String
    let systemImage: String
    let iconURL: URL?
    let count: Int
    let feedID: UUID?
    let isFiltered: Bool
    var onToggleFilter: (() -> Void)?
    let syncProgress: AccountRefreshProgress?
    let pulsesWhileSyncing: Bool
    let isSyncing: Bool
    let isSelected: Bool
    @State private var isVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.paperAppearancePalette) private var appearancePalette

    init(_ title: String, systemImage: String, iconURL: URL? = nil, count: Int = 0, feedID: UUID? = nil, syncProgress: AccountRefreshProgress? = nil, isSyncing: Bool = false, pulsesWhileSyncing: Bool = false, isSelected: Bool = false, isFiltered: Bool = false, onToggleFilter: (() -> Void)? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.iconURL = iconURL
        self.count = count
        self.feedID = feedID
        self.isFiltered = isFiltered
        self.onToggleFilter = onToggleFilter
        self.canSkipUpdates = onToggleFilter == nil
        self.syncProgress = syncProgress
        self.isSyncing = isSyncing || syncProgress != nil
        self.pulsesWhileSyncing = pulsesWhileSyncing
        self.isSelected = isSelected
    }

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let iconURL, let feedID {
                    FeedFaviconView(feedID: feedID, iconURL: iconURL, title: title, size: 16)
                } else if systemImage == "folder.fill" || systemImage == "folder" {
                    // 用 SwiftUI 符号提供行基线；AppKit 图标仅作覆盖层，避免影响展开箭头定位。
                    Image(systemName: "folder")
                        .hidden()
                        .overlay {
                            SidebarFolderIcon(isExpanded: systemImage == "folder.fill", isPulsing: pulsesWhileSyncing && isSyncing && !reduceMotion)
                                .equatable()
                                .frame(width: 16, height: 16)
                        }
                        .transition(.identity)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: systemImage)
                        .symbolEffect(.pulse, isActive: pulsesWhileSyncing && isSyncing && isVisible && !reduceMotion)
                        .symbolRenderingMode(.monochrome)
                        .foregroundStyle(.primary)
                        .transition(.identity)
                }
            }
            .frame(width: 18, height: 18, alignment: .center)
            // 图标即时替换，避免继承文件夹展开动画后新旧轮廓交叉淡化。
            .transaction {
                if !pulsesWhileSyncing || !isSyncing { $0.animation = nil }
            }
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            if let onToggleFilter {
                Button(action: onToggleFilter) {
                    Image(systemName: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                }
                .buttonStyle(.borderless)
                .help(I18N.localized(isFiltered ? "显示全部" : "仅显示未读"))
                .accessibilityLabel(I18N.localized(isFiltered ? "显示全部" : "仅显示未读"))
                .accessibilityValue(isFiltered ? "1" : "0")
            }
            if let syncProgress {
                Group {
                    if let fraction = syncProgress.fraction {
                        ZStack {
                            Circle().stroke((isSelected ? Color.white : Color(paperHex: appearancePalette.accentHex)).opacity(0.2), lineWidth: 2)
                            Circle().trim(from: 0, to: fraction)
                                .stroke((isSelected ? Color.white : Color(paperHex: appearancePalette.accentHex)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 12, height: 12)
                    } else {
                        SidebarWaitingIndicator()
                            .foregroundStyle(isSelected ? Color.white : Color(paperHex: appearancePalette.accentHex))
                            .frame(width: 12, height: 12)
                    }
                }
                .accessibilityLabel(I18N.shared.localized("正在同步", "Syncing"))
                .accessibilityValue(syncProgress.fraction.map { "\(Int($0 * 100))%" } ?? "")
            }
            if count > 0 || (syncProgress != nil && feedID == nil) {
                Text(count, format: .number)
                    .font(.caption.monospacedDigit())
                    .fixedSize()
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { if pulsesWhileSyncing && systemImage != "folder" && systemImage != "folder.fill" { isVisible = true } }
        .onDisappear { if isVisible { isVisible = false } }
    }
}

/// 仅账号在总量未知的阶段显示 loading，不将等待伪装成完成百分比。
private struct SidebarWaitingIndicator: View {
    @State private var rotating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().trim(from: 0, to: 0.7)
            .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(rotating && !reduceMotion ? 360 : 0))
            .animation(reduceMotion ? nil : .linear(duration: 1).repeatForever(autoreverses: false), value: rotating)
            .onAppear { rotating = true }
            .onDisappear { rotating = false }
    }
}

/// 文件夹交给 Core Animation 合成透明度，避免长列表逐帧重算 SwiftUI 视图。
private struct SidebarFolderIcon: NSViewRepresentable, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isExpanded == rhs.isExpanded && lhs.isPulsing == rhs.isPulsing
    }
    let isExpanded: Bool
    let isPulsing: Bool

    func makeNSView(context: Context) -> SidebarFolderImageView {
        let view = SidebarFolderImageView()
        view.wantsLayer = true
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }

    func updateNSView(_ view: SidebarFolderImageView, context: Context) {
        let image = isExpanded ? SidebarFolderImageView.openFolderImage : SidebarFolderImageView.closedFolderImage
        if view.image !== image { view.image = image }
        view.isPulsing = isPulsing
        view.updatePulse()
    }
}

private final class SidebarFolderImageView: NSImageView {
    var isPulsing = false
    static let closedFolderImage = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
    static let openFolderImage: NSImage = {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(OpenSidebarFolder().path(in: rect).cgPath)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(1)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updatePulse()
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        updatePulse()
    }

    func updatePulse() {
        guard let layer else { return }
        if isPulsing && window != nil && !visibleRect.isEmpty {
            guard layer.animation(forKey: "syncPulse") == nil else { return }
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = 1
            animation.toValue = 0.3
            animation.duration = 0.8
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(animation, forKey: "syncPulse")
        } else {
            layer.removeAnimation(forKey: "syncPulse")
        }
    }

}

private struct SubscriptionsHeaderView: View {
    let onDropBatch: (Set<UUID>) -> Void
    @State private var isTargeted = false
    @Environment(\.paperAppearancePalette) private var appearancePalette

    var body: some View {
        HStack(spacing: 6) {
            Text(I18N.localized("订阅源"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(
                    isTargeted
                        ? Color.accentColor
                        : Color(paperHex: appearancePalette.mutedHex)
                )
            if isTargeted {
                Text(I18N.localized("(移出文件夹)"))
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
            }
            Spacer()
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isTargeted ? Color.accentColor.opacity(0.15) : Color.clear)
        )
        .dropDestination(for: String.self) { items, _ -> Bool in
            isTargeted = false
            let feedIDs = Set(items.flatMap { $0.components(separatedBy: ",").compactMap { UUID(uuidString: $0) } })
            guard !feedIDs.isEmpty else { return false }
            onDropBatch(feedIDs)
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
    }
}

private struct FolderRowView: View {
    let folder: String
    var isExpanded: Bool
    let unreadCount: Int
    var isSyncing: Bool = false
    var isFiltered: Bool = false
    var onToggleFilter: (() -> Void)? = nil
    let onDropBatch: (Set<UUID>) -> Bool

    @State private var isTargeted = false

    var body: some View {
        SidebarRow(folder, systemImage: isTargeted || isExpanded ? "folder.fill" : "folder", count: unreadCount, isSyncing: isSyncing, pulsesWhileSyncing: true, isFiltered: isFiltered, onToggleFilter: onToggleFilter)
            .equatable()
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isTargeted ? Color.accentColor.opacity(0.22) : Color.clear)
            )
            .dropDestination(for: String.self) { items, _ -> Bool in
                isTargeted = false
                let feedIDs = Set(items.flatMap { $0.components(separatedBy: ",").compactMap { UUID(uuidString: $0) } })
                guard !feedIDs.isEmpty else { return false }
                return onDropBatch(feedIDs)
            } isTargeted: { targeted in
                isTargeted = targeted
            }
    }
}

struct EntryListView: View {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: AppStore
    let appearanceMode: ReaderAppearanceMode
    let selection: SidebarSelection
    var unreadOnly: Bool = false
    @Binding var selectedEntryID: String?
    var autoMarkRead = true
    @Binding var retainedUnreadIDs: Set<String>
    @ObservedObject var columnFocusState: PaperColumnFocusState
    @ObservedObject var titleTranslator: FeedTitleTranslationCoordinator
    var autoScrollTrigger: UUID
    var onFeedback: (String) -> Void = { _ in }
    var viewStyle: TimelineViewStyle = .list
    var showsImages = false
    var isBrowsing = false
    var keyboardRequest: TimelineKeyRequest?
    @ObservedObject var presentation = TimelinePresentationMemory()
    var onOpenEntry: () -> Void = {}
    @State private var visualSelectionID: String?
    @FocusState private var visualHasFocus: Bool

    @State private var loadedEntries: [EntryListItem] = []
    @State private var loadedEntryIndexes: [String: Int] = [:]
    @State private var hasMore: Bool = true
    @State private var isLoadingPage: Bool = true
    @State private var nextPageTask: Task<Void, Never>?
    @State private var currentPagesReloadTask: Task<Void, Never>?
    // Advance only after a complete preview batch. A cancelled batch is retried.
    @State private var previewPreparedCount = 0
    @State private var previewPreparationID = UUID()
    @State private var lastScrolledPageGeneration: UInt64?
    private let pageSize = 100

    private struct InitialPageRequest: Hashable {
        let selection: SidebarSelection
        let unreadOnly: Bool
        let scope: TimelineScope
        let requestRevision: UInt64
    }

    private struct SelectionScrollRequest: Equatable {
        let trigger: UUID
        let pageGeneration: UInt64
        let allowsInteraction: Bool
    }

    private var selectionScrollRequest: SelectionScrollRequest {
        .init(trigger: autoScrollTrigger, pageGeneration: presentation.pageGeneration,
              allowsInteraction: allowsInteraction)
    }

    private var initialPageRequest: InitialPageRequest {
        InitialPageRequest(selection: selection, unreadOnly: unreadOnly, scope: timelineScope,
                           requestRevision: presentation.requestRevision)
    }

    private var allowsInteraction: Bool {
        presentation.allowsInteraction(selection: selection, unreadOnly: unreadOnly, scope: timelineScope)
    }

    private var displayedSelection: SidebarSelection {
        presentation.displayedContext?.selection ?? selection
    }

    private var appearancePalette: ReaderAppearancePalette {
        store.readerAppearance.palette(for: appearanceMode)
    }

    private var magazineScopeTitle: String {
        if case let .feed(id) = displayedSelection { return store.feeds.first { $0.id == id }?.title ?? displayedSelection.title }
        if case let .account(id) = displayedSelection { return store.accounts.first { $0.id == id }?.displayName ?? displayedSelection.title }
        return displayedSelection.title
    }

    private var isListFocused: Bool {
        columnFocusState.activeColumnIndex == 1
    }

    private var timelineScope: TimelineScope {
        switch selection {
        case .today:
            let startOfDay = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
            return .today(startOfDayTimestamp: startOfDay)
        case .unread:
            return .unread
        case .starred:
            return .starred
        case let .account(id):
            return .feeds(feedIDs: Set(store.feeds(for: id).map { $0.id.uuidString }))
        case let .folder(acc, folder):
            return .folder(accountID: acc, folderName: folder)
        case let .feed(id):
            return .feed(feedID: id.uuidString)
        case let .feeds(ids):
            return .feeds(feedIDs: Set(ids.map(\.uuidString)))
        }
    }

    private var hasUnread: Bool {
        loadedEntries.contains { !$0.isRead }
    }

    private func loadInitialPage(for request: InitialPageRequest) async {
        let isFirstPage = presentation.displayedContext == nil
        nextPageTask?.cancel()
        nextPageTask = nil
        currentPagesReloadTask?.cancel()
        currentPagesReloadTask = nil
        isLoadingPage = true
        if presentation.displayedContext?.selection != request.selection {
            retainedUnreadIDs = selectedEntryID.map { [$0] } ?? []
        }
        SidebarSwitchTrace.mark("first page query started")
        let committed = await presentation.loadFirstPage(
            context: .init(selection: request.selection, unreadOnly: request.unreadOnly, scope: request.scope),
            snapshot: { .init(timelineRevision: store.timelineRevision, retainedIDs: retainedUnreadIDs) },
            isRequested: { initialPageRequest == request },
            fetch: { inputs in
                await store.fetchTimelinePageAsync(scope: request.scope, unreadOnly: request.unreadOnly,
                    retainingIDs: inputs.retainedIDs, limit: pageSize, offset: 0)
            },
            commit: { firstPage, inputs in
                presentation.resetScope()
                visualSelectionID = nil
                titleTranslator.resetScope()
                loadedEntries = firstPage
                loadedEntryIndexes = Dictionary(uniqueKeysWithValues: firstPage.enumerated().map { ($0.element.id, $0.offset) })
                presentation.setNavigationPage(scope: request.scope, unreadOnly: request.unreadOnly,
                                               revision: inputs.timelineRevision, ids: firstPage.map(\.id))
                hasMore = firstPage.count == pageSize
                isLoadingPage = false
                previewPreparedCount = 0
                previewPreparationID = UUID()
                store.iconStore.warmUp(items: firstPage)
            }
        )
        guard committed else { return }
        if let selectedEntryID {
            if request.scope == .unread || request.unreadOnly { retainedUnreadIDs.insert(selectedEntryID) }
            if viewStyle != .magazine { visualSelectionID = selectedEntryID }
            loadPageForSelectedEntryIfNeeded(selectedEntryID)
        }
        SidebarSwitchTrace.finish()
        #if os(macOS)
        // 首次进入列表只提前准备第一行。其他文章仍以实际视口和停留时间为准。
        if isFirstPage, viewStyle == .list, selectedEntryID == nil, let first = loadedEntries.first {
            await store.prefetchReaderArticles(entryIDs: [first.id])
        }
        #endif
    }

    private func loadNextPage() {
        guard allowsInteraction, !isLoadingPage, hasMore else { return }
        isLoadingPage = true
        let request = initialPageRequest
        let generation = presentation.pageGeneration
        let offset = loadedEntries.count
        nextPageTask = Task {
            while !Task.isCancelled, allowsInteraction, presentation.pageGeneration == generation {
                let revision = store.timelineRevision
                let retainingIDs = retainedUnreadIDs
                let page = await store.fetchTimelinePageAsync(
                    scope: request.scope,
                    unreadOnly: request.unreadOnly,
                    retainingIDs: retainingIDs,
                    limit: pageSize,
                    offset: offset
                )
                guard !Task.isCancelled, allowsInteraction, presentation.pageGeneration == generation,
                      initialPageRequest == request, loadedEntries.count == offset else { return }
                guard store.timelineRevision == revision, retainedUnreadIDs == retainingIDs else { continue }
                let freshItems = page.filter { loadedEntryIndexes[$0.id] == nil }
                if freshItems.isEmpty {
                    hasMore = false
                } else {
                    var indexes = loadedEntryIndexes
                    for (index, item) in freshItems.enumerated() { indexes[item.id] = offset + index }
                    loadedEntries.append(contentsOf: freshItems)
                    loadedEntryIndexes = indexes
                    presentation.setNavigationPage(scope: request.scope, unreadOnly: request.unreadOnly,
                                                   revision: revision, ids: loadedEntries.map(\.id))
                    hasMore = page.count == pageSize
                    previewPreparationID = UUID()
                    store.iconStore.warmUp(items: freshItems)
                }
                isLoadingPage = false
                return
            }
        }
    }

    private func reloadCurrentPages() {
        guard allowsInteraction else { return }
        currentPagesReloadTask?.cancel()
        currentPagesReloadTask = nil
        let totalCount = max(pageSize, loadedEntries.count)
        let refreshed = store.fetchTimelinePage(
            scope: timelineScope,
            unreadOnly: unreadOnly,
            retainingIDs: retainedUnreadIDs,
            limit: totalCount,
            offset: 0
        )
        applyRefreshedPages(refreshed, totalCount: totalCount)
    }

    private func scheduleCurrentPagesReload() {
        guard allowsInteraction else { return }
        currentPagesReloadTask?.cancel()
        let request = initialPageRequest
        let scope = timelineScope
        let retainedIDs = retainedUnreadIDs
        let totalCount = max(pageSize, loadedEntries.count)
        let revision = store.timelineRevision
        let generation = presentation.pageGeneration
        currentPagesReloadTask = Task {
            let startedAt = ProcessInfo.processInfo.systemUptime
            let refreshed = await store.fetchTimelinePageAsync(
                scope: scope,
                unreadOnly: request.unreadOnly,
                retainingIDs: retainedIDs,
                limit: totalCount,
                offset: 0
            )
            guard !Task.isCancelled, allowsInteraction, presentation.pageGeneration == generation,
                  initialPageRequest == request else { return }
            // A read-state change can add a retained unread ID without changing
            // the timeline revision. Never commit a page built for older inputs.
            guard store.timelineRevision == revision,
                  retainedUnreadIDs == retainedIDs,
                  max(pageSize, loadedEntries.count) == totalCount else {
                scheduleCurrentPagesReload()
                return
            }
            applyRefreshedPages(refreshed, totalCount: totalCount)
            SidebarSwitchTrace.recordTimelineReload(startedAt: startedAt)
            currentPagesReloadTask = nil
        }
    }

    private func applyRefreshedPages(_ refreshed: [EntryListItem], totalCount: Int) {
        let pageIdentityChanged = refreshed.count != loadedEntries.count ||
            zip(refreshed, loadedEntries).contains { $0.0.id != $0.1.id }
        loadedEntries = refreshed
        loadedEntryIndexes = Dictionary(uniqueKeysWithValues: refreshed.enumerated().map { ($0.element.id, $0.offset) })
        presentation.setNavigationPage(
            scope: timelineScope,
            unreadOnly: unreadOnly,
            revision: store.timelineRevision,
            ids: refreshed.map(\.id)
        )
        hasMore = (refreshed.count >= totalCount)
        if pageIdentityChanged {
            previewPreparedCount = 0
            previewPreparationID = UUID()
        }
        // 刷新后的列表可能引入新 feed，幂等预热（store 内自动去重）。
        store.iconStore.warmUp(items: refreshed)
    }

    /// Keep the next page ready before keyboard navigation reaches the boundary.
    /// Reader shortcuts can also select a row before its page has been mounted.
    private func loadPageForSelectedEntryIfNeeded(_ entryID: String) {
        guard allowsInteraction else { return }
        guard viewStyle == .list else { return }
        if let index = loadedEntryIndexes[entryID] {
            if index >= loadedEntries.count - 20 { loadNextPage() }
        } else if hasMore {
            loadNextPage()
            ArticleSwitchTrace.mark("page appended", entryID: entryID)
        }
    }

    /// 将当前选择范围在数据库中的全部未读文章标记为已读。
    private func markAllRead() {
        guard allowsInteraction else { return }
        switch selection {
        case .today:
            let startOfDay = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
            store.markAllRead(scope: .today(startOfDayTimestamp: startOfDay))
        case .unread:
            store.markAllRead()
        case .starred:
            store.markAllRead(scope: .starred)
        case let .account(id):
            store.markAllRead(accountID: id)
        case let .folder(acc, folder):
            store.markAllRead(accountID: acc, folder: folder)
        case let .feed(id):
            store.markAllRead(feedID: id)
        case let .feeds(ids):
            store.markAllRead(feedIDs: ids)
        }
        retainedUnreadIDs = selectedEntryID.map { [$0] } ?? []
        reloadCurrentPages()
    }

    private func patchEntryState(entryID: String, isRead: Bool? = nil, isStarred: Bool? = nil) {
        guard let index = loadedEntryIndexes[entryID] else { return }
        if let isRead { loadedEntries[index].isRead = isRead }
        if let isStarred { loadedEntries[index].isStarred = isStarred }
    }

    private var entryListSelection: Binding<String?> {
        Binding(
            get: { selectedEntryID },
            set: { newID in
                // 原生 List 在自身结构调和、局部刷新或状态变化时可能会发出瞬态 nil。
                // 严禁让原生 List 决定应用层选择状态，忽略此类瞬态 nil 以免清空 selectedEntryID 或 retainedUnreadIDs。
                guard allowsInteraction, let newID, newID != selectedEntryID,
                      loadedEntryIndexes[newID] != nil else { return }
                ArticleSwitchTrace.begin(newID)
                #if os(macOS)
                store.beginReaderSelection(newID)
                #endif

                // 在未读浏览会话中，累积保留所有在当前会话中被阅读过的条目
                if timelineScope == .unread || unreadOnly {
                    retainedUnreadIDs.insert(newID)
                } else {
                    retainedUnreadIDs.removeAll()
                }
                selectedEntryID = newID
            }
        )
    }

    @ViewBuilder
    private func entryRowView(for entry: EntryListItem) -> some View {
        let isSelected = selectedEntryID == entry.id
        EntryRow(entry: entry, isSelected: isSelected, isFocused: isSelected && isListFocused,
                 showsImages: showsImages, imageScope: presentation.listImages,
                 thumbnailStore: store.thumbnailStore,
                 palette: appearancePalette, displayScale: displayScale,
                 translation: titleTranslator.translations[entry.id], appLanguage: store.appLanguage,
                 translatesTitles: store.aiSettings.features.automaticallyTranslateTitles)
            .equatable()
            .tag(entry.id)
            .contentShape(Rectangle())
            // 让主题选中卡片与列表边缘、相邻条目保持明确的呼吸空间；
            // 整个 list row 仍是可点击区域，不缩小选择热区。
            .listRowInsets(EntryRow.listInsets)
            .listRowBackground(
                EntryRowSelectionSurface(
                    entryID: entry.id,
                    isSelected: isSelected,
                    isFocused: isListFocused,
                    palette: appearancePalette
                )
            )
            #if !os(macOS)
            .background(rowFrame(entry.id))
            .contextMenu { if allowsInteraction { entryContextMenu(entry) } }
            #endif
    }

    @ViewBuilder
    private func entryContextMenu(_ entry: EntryListItem) -> some View {
        Button(I18N.shared.localized(entry.isRead ? "标为未读" : "标为已读")) {
            guard allowsInteraction else { return }
            let nextRead = !entry.isRead
            store.markRead(entryID: entry.id, read: nextRead)
            patchEntryState(entryID: entry.id, isRead: nextRead)
        }
        Button(I18N.shared.localized(entry.isStarred ? "取消收藏" : "收藏")) {
            guard allowsInteraction else { return }
            let nextStarred = !entry.isStarred
            store.toggleStar(entryID: entry.id)
            patchEntryState(entryID: entry.id, isStarred: nextStarred)
        }
        if let url = entry.url {
            Divider()
            ShareLink(item: url, subject: Text(entry.title)) {
                Label(I18N.shared.localized("共享...", "Share..."), systemImage: "square.and.arrow.up")
            }
            Button {
                guard allowsInteraction else { return }
                AppInfo.copyToClipboard(url.absoluteString)
                onFeedback(I18N.shared.localized("已复制文章链接", "Article link copied"))
            } label: {
                Label(I18N.shared.localized("拷贝链接", "Copy Link"), systemImage: "link")
            }
            Button {
                guard allowsInteraction else { return }
                AppInfo.openURL(url)
            } label: {
                Label(I18N.shared.localized("在浏览器中打开", "Open in Browser"), systemImage: "safari")
            }
        }
        Divider()
        Button {
            guard allowsInteraction else { return }
            Task {
                let ok = await store.refetchArticle(entryID: entry.id)
                onFeedback(I18N.shared.localized(ok ? "正文已更新" : "拉取失败，已保留原内容"))
            }
        } label: {
            Label(I18N.shared.localized("重新拉取正文"), systemImage: "arrow.clockwise")
        }
        .disabled(store.activeRefetchEntryIDs.contains(entry.id))
        Divider()
        Button {
            guard allowsInteraction else { return }
            AppInfo.copyToClipboard(entry.id)
            onFeedback(I18N.shared.localized("已复制文章 ID"))
        } label: {
            Label(I18N.shared.localized("复制文章 ID"), systemImage: "doc.on.doc")
        }
    }

    private func rowFrame(_ id: String) -> some View {
        GeometryReader { geometry in
            Color.clear.preference(key: TimelineRowFrames.self,
                value: [id: geometry.frame(in: .named("paper-timeline"))])
        }
    }

    #if os(macOS)
    private func reportListViewport(_ table: NSTableView, layoutChanged: Bool) {
        guard let rows = presentation.updateListViewport(
            in: table, entries: loadedEntries, lookAhead: Self.titleTranslationPrefetchInset,
            layoutChanged: layoutChanged
        ) else { return }
        scheduleVisibleReaderPrefetch(Array(loadedEntries[rows.visible].prefix(AppStore.readerPrefetchLimit).map { $0.id }))
        updatePrefetch(loadedEntries[rows.prefetched])
        if let last = rows.visible.last, last >= loadedEntries.count - 20 { loadNextPage() }
    }
    #endif

    /// Cards and non-AppKit layouts still use SwiftUI frames.
    private func reportVisibleRows(frames: [String: CGRect], viewport: CGRect) -> (String?, Int?) {
        let prefetchViewport = CGRect(
            x: viewport.minX,
            y: viewport.minY,
            width: viewport.width,
            height: viewport.height + Self.titleTranslationPrefetchInset
        )
        var visibleIndexes: [Int] = []
        var firstVisible: (id: String, minY: CGFloat)?
        var lastVisibleIndex: Int?
        for (id, frame) in frames {
            if frame.intersects(viewport) {
                if let index = loadedEntryIndexes[id] {
                    lastVisibleIndex = max(lastVisibleIndex ?? index, index)
                }
                if let currentFirst = firstVisible {
                    if frame.minY < currentFirst.minY { firstVisible = (id, frame.minY) }
                } else {
                    firstVisible = (id, frame.minY)
                }
            }
            if frame.intersects(prefetchViewport), let index = loadedEntryIndexes[id] {
                visibleIndexes.append(index)
            }
        }
        #if os(macOS)
        scheduleVisibleReaderPrefetch(Array(visibleIndexes.sorted().map { loadedEntries[$0].id }.filter { frames[$0]?.intersects(viewport) == true }.prefix(AppStore.readerPrefetchLimit)))
        #endif
        if !visibleIndexes.isEmpty {
            updatePrefetch(visibleIndexes.sorted().map { loadedEntries[$0] })
        }
        return (firstVisible?.id, lastVisibleIndex)
    }

    #if os(macOS)
    private func scheduleVisibleReaderPrefetch(_ ids: [String]) {
        presentation.scheduleReaderPrefetch(ids) { [weak store, selection = $selectedEntryID] ids in
            let currentID = selection.wrappedValue
            await store?.prefetchReaderArticles(entryIDs: ids.filter { $0 != currentID })
        }
    }
    #endif

    private func updatePrefetch(_ entries: some Collection<EntryListItem>) {
        if viewStyle == .list, showsImages {
            let imageIDs = Set(entries.compactMap { entry -> String? in
                return entry.previewImageURL == nil ? nil : entry.id
            })
            presentation.listImages.update(imageIDs)
        }
        let candidates = entries.map {
            TitleTranslationCandidate(
                entryID: $0.id, feedID: $0.feedID, title: $0.title,
                summary: $0.isSummaryVisible ? $0.summaryPreview : nil
            )
        }
        titleTranslator.updateScope(candidates)
    }

    private static let titleTranslationPrefetchInset: CGFloat = 260

    private func visualEntry(_ entry: EntryListItem, width: CGFloat, layout: TimelineTileLayout) -> some View {
        Button {
            guard allowsInteraction else { return }
            onOpenEntry()
            if viewStyle != .magazine { visualSelectionID = entry.id }
            entryListSelection.wrappedValue = entry.id
        } label: {
            TimelineArticleTile(entry: entry, layout: layout,
                isSelected: (viewStyle == .magazine ? visualSelectionID : (visualSelectionID ?? selectedEntryID)) == entry.id,
                width: width, showsImages: showsImages, thumbnailStore: store.thumbnailStore)
        }
        .buttonStyle(.plain)
        .id(entry.id)
        .background {
            // Magazine tracks one frame per bounded page, not every story.
            if viewStyle != .magazine { rowFrame(entry.id) }
        }
        .deferredContextMenu { if allowsInteraction { entryContextMenu(entry) } }
        .onAppear { if viewStyle != .magazine && entry.id == loadedEntries.last?.id { loadNextPage() } }
    }

    private func cardColumnCount(_ width: CGFloat) -> Int {
        TimelineLayoutMetrics(availableWidth: width).galleryColumns
    }

    private func galleryContent(_ entries: [EntryListItem], metrics: TimelineLayoutMetrics) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0),
                                                    spacing: TimelineLayoutMetrics.spacing, alignment: .top),
                                 count: metrics.galleryColumns),
                  alignment: .leading, spacing: TimelineLayoutMetrics.spacing) {
            ForEach(entries) { entry in
                visualEntry(entry, width: metrics.galleryTileWidth, layout: .gallery)
            }
        }
    }

    @ViewBuilder
    private func timelineContent(width: CGFloat, height: CGFloat) -> some View {
        if viewStyle == .list {
            List(selection: entryListSelection) {
                ForEach(loadedEntries) { entry in entryRowView(for: entry) }
            }
            #if os(macOS)
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .scrollIndicators(.never, axes: .vertical)
            // Let List resolve the right-clicked ID on demand. Building a menu
            // per row eagerly localized every action during scroll and layout.
            .contextMenu(forSelectionType: String.self) { ids in
                if allowsInteraction, let id = ids.first, let index = loadedEntryIndexes[id] {
                    entryContextMenu(loadedEntries[index])
                }
            }
            #else
            .listStyle(.inset)
            #endif
            .scrollContentBackground(.hidden)
        } else if viewStyle == .magazine {
            MagazineBrowserView(entries: loadedEntries,
                folders: Dictionary(store.feeds.map { ($0.id, $0.folder ?? "") }, uniquingKeysWith: { first, _ in first }),
                availableSize: CGSize(width: width, height: max(0, height - 52)),
                showsImages: showsImages, isBrowsing: isBrowsing && allowsInteraction, hasMore: hasMore,
                isLoading: isLoadingPage && loadedEntries.isEmpty,
                selectedID: visualSelectionID, keyboardRequest: keyboardRequest,
                memory: presentation, thumbnailStore: store.thumbnailStore,
                onHighlight: { if allowsInteraction { visualSelectionID = $0 } },
                onOpen: { entry in
                    guard allowsInteraction else { return }
                    onOpenEntry(); entryListSelection.wrappedValue = entry.id
                },
                onNeedMore: loadNextPage,
                onFocusSidebar: { ThreeColumnSplitViewCoordinator.current?.setActiveColumn(0) },
                coverTitle: magazineScopeTitle, onClearSelection: { visualSelectionID = nil },
                onVisibleEntriesChange: { titleTranslator.updateScope($0) },
                tile: { entry, width, layout in visualEntry(entry, width: width, layout: layout) })
                .focusable().focused($visualHasFocus).focusEffectDisabled()
                .onAppear { visualHasFocus = isListFocused }
                .onChange(of: isListFocused) { _, focused in visualHasFocus = focused }
                .accessibilityIdentifier("timeline.visual.magazine")
        } else {
            let metrics = TimelineLayoutMetrics(availableWidth: width)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: TimelineLayoutMetrics.spacing) {
                    galleryContent(loadedEntries, metrics: metrics)
                }
                .frame(width: metrics.contentWidth, alignment: .leading)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollIndicators(.never)
            .focusable()
            .focused($visualHasFocus)
            .focusEffectDisabled()
            .onAppear { visualHasFocus = isListFocused }
            .onChange(of: isListFocused) { _, focused in visualHasFocus = focused }
            .accessibilityIdentifier("timeline.visual.\(viewStyle.rawValue)")
        }
    }

    private func handleTimelineKey(_ request: TimelineKeyRequest, proxy: ScrollViewProxy, width: CGFloat) {
        guard allowsInteraction, viewStyle == .cards, !loadedEntries.isEmpty else { return }
        let id = visualSelectionID ?? selectedEntryID
        if request.keyCode == 125 || request.keyCode == 126 {
            let step = viewStyle == .cards ? cardColumnCount(width) : 1
            let current = id.flatMap { id in loadedEntries.firstIndex { $0.id == id } }
            let next = current.map { $0 + (request.keyCode == 125 ? step : -step) } ?? 0
            let index = min(loadedEntries.count - 1, max(0, next))
            visualSelectionID = loadedEntries[index].id
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) {
                proxy.scrollTo(loadedEntries[index].id, anchor: .center)
            }
            if index >= loadedEntries.count - step { loadNextPage() }
        } else if [36, 49, 76].contains(request.keyCode) {
            let target = id.flatMap { id in loadedEntries.first { $0.id == id } } ?? loadedEntries[0]
            onOpenEntry()
            entryListSelection.wrappedValue = target.id
        }
    }

    private func scrollToSelection(using proxy: ScrollViewProxy) async {
        let scrollRequest = selectionScrollRequest
        guard allowsInteraction, !loadedEntries.isEmpty, viewStyle != .magazine else { return }
        let targetID = selectedEntryID
        // Wait one display interval for committed rows to join the List.
        // The generation also survives A → B → A coalescing into one frame.
        do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
        guard !Task.isCancelled, selectionScrollRequest == scrollRequest,
              allowsInteraction, selectedEntryID == targetID else { return }
        let isNewPage = lastScrolledPageGeneration != scrollRequest.pageGeneration
        lastScrolledPageGeneration = scrollRequest.pageGeneration
        if let targetID, loadedEntryIndexes[targetID] != nil {
            // Old viewport geometry cannot decide visibility in a newly
            // committed feed. Center pending programmatic selections once.
            if !isNewPage, viewStyle == .list, !presentation.shouldCenterSelection(targetID) { return }
            ArticleSwitchTrace.mark("scroll requested", entryID: targetID)
            withAnimation(isNewPage || reduceMotion ? nil : .smooth(duration: 0.22)) {
                proxy.scrollTo(targetID, anchor: .center)
            }
        } else if isNewPage, let firstID = loadedEntries.first?.id {
            // Clearing the old page previously reset the native offset.
            // Keep that start-at-top behavior without exposing an empty page.
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { proxy.scrollTo(firstID, anchor: .top) }
        }
    }

    #if os(macOS)
    private var scrollHeader: some View {
        let observesList = viewStyle == .list && allowsInteraction
        let page = presentation.pageGeneration
        return TimelineScrollHeader(appearance: store.readerAppearance, appearanceMode: appearanceMode) { table, changed in
            guard observesList, presentation.isCurrentSwitch(page) else { return }
            reportListViewport(table, layoutChanged: changed)
        }
    }
    #endif

    var body: some View {
        GeometryReader { geometry in
        ScrollViewReader { proxy in
            timelineContent(width: geometry.size.width, height: geometry.size.height)
            .allowsHitTesting(allowsInteraction)
            // 空杂志没有页面子视图，也必须占满正文视口，提示才能居中。
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background {
                AppearanceSurface(
                    role: .articleList,
                    appearance: store.readerAppearance,
                    mode: appearanceMode,
                    textureOpacity: 0.62
                )
                .ignoresSafeArea()
            }
            .environment(\.colorScheme, appearanceColorScheme)
            .environment(\.paperAppearancePalette, store.readerAppearance.palette(for: appearanceMode))
            .environment(\.entryTranslations, titleTranslator.translations)
            #if os(iOS)
            .navigationTitle(displayedSelection.title)
            #endif
            .onPreferenceChange(TimelineRowFrames.self) { frames in
                #if os(macOS)
                guard viewStyle == .cards else { return }
                #endif
                let viewport = CGRect(x: 0, y: 52, width: geometry.size.width, height: max(0, geometry.size.height - 52))
                let request = initialPageRequest
                presentation.scheduleListVisibilityUpdate {
                    guard allowsInteraction, initialPageRequest == request else { return }
                    if viewStyle == .list {
                        presentation.visibleRowFrames = frames
                        presentation.viewportFrame = viewport
                    }
                    let (firstVisibleID, lastVisibleIndex) = reportVisibleRows(frames: frames, viewport: viewport)
                    if viewStyle == .list, let lastVisibleIndex,
                       lastVisibleIndex >= loadedEntries.count - 20 {
                        loadNextPage()
                    }
                    guard viewStyle != .magazine, !presentation.isRestoring, viewStyle == .list || isBrowsing else { return }
                    if let firstVisibleID { presentation.visibleAnchor = firstVisibleID }
                }
            }
            .task(id: presentation.restorationID) {
                guard viewStyle != .magazine else { return }
                let selectionAtStart = selectedEntryID
                let scrollRequestAtStart = autoScrollTrigger
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard selectedEntryID == selectionAtStart,
                      autoScrollTrigger == scrollRequestAtStart else {
                    presentation.finishRestoration()
                    return
                }
                if let anchor = presentation.restoreAnchor, loadedEntryIndexes[anchor] != nil {
                    proxy.scrollTo(anchor, anchor: .top)
                }
                presentation.finishRestoration()
            }
            #if os(macOS)
            .onDisappear { presentation.cancelListVisibilityUpdate() }
            #endif
            .task(id: previewPreparationID) {
                guard allowsInteraction, showsImages, previewPreparedCount < loadedEntries.count else { return }
                let end = loadedEntries.count
                let ids = loadedEntries[previewPreparedCount..<end].map(\.id)
                // AppStore batches its SQL work and publishes one timeline revision
                // for the entire pending range, rather than once per page.
                await store.prepareTimelinePreviews(entryIDs: ids)
                guard !Task.isCancelled else { return }
                previewPreparedCount = end
            }
            .onChange(of: showsImages) { _, enabled in
                if enabled { previewPreparedCount = 0 }
                else { presentation.listImages.update([]) }
                previewPreparationID = UUID()
            }
            .onChange(of: keyboardRequest) { _, request in
                if let request { handleTimelineKey(request, proxy: proxy, width: geometry.size.width) }
            }
            .task(id: initialPageRequest) {
                await loadInitialPage(for: initialPageRequest)
            }
            .onChange(of: selectedEntryID) { _, newID in
                guard allowsInteraction else { return }
                if let newID {
                    if timelineScope == .unread || unreadOnly {
                        retainedUnreadIDs.insert(newID)
                    }
                    if viewStyle != .magazine { visualSelectionID = newID }
                    loadPageForSelectedEntryIfNeeded(newID)
                    if autoMarkRead { patchEntryState(entryID: newID, isRead: true) }
                }
            }
            .onChange(of: store.timelineRevision) { _, _ in
                guard !isLoadingPage else { return }
                scheduleCurrentPagesReload()
                titleTranslator.refresh()
            }
            .onChange(of: store.aiSettings) { _, _ in
                titleTranslator.refresh()
            }
            .onChange(of: store.autoTranslationRevision) { _, _ in
                titleTranslator.refresh()
            }
            .task(id: selectionScrollRequest) {
                await scrollToSelection(using: proxy)
            }
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        markAllRead()
                    } label: {
                        Label(I18N.localized("全部标为已读"), systemImage: "envelope.open")
                    }
                    .help(I18N.localized("将当前列表全部标为已读"))
                    .disabled(!allowsInteraction || !hasUnread)
                }
            }
            #endif
            #if os(macOS)
            .safeAreaInset(edge: .top, spacing: 0) {
                scrollHeader
            }
            #endif
            .overlay {
                if loadedEntries.isEmpty && !isLoadingPage && viewStyle != .magazine {
                    ColumnEmptyPrompt(
                        title: (presentation.displayedContext?.unreadOnly ?? unreadOnly)
                            ? I18N.localized("暂无未读文章")
                            : I18N.shared.localized("暂无文章", "No articles"),
                        isFeed: false
                    )
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("articles.empty")
                }
            }
        }
        .coordinateSpace(name: "paper-timeline")
        }
    }

    private var appearanceColorScheme: ColorScheme {
        store.readerAppearance.palette(for: appearanceMode).colorScheme == .dark ? .dark : .light
    }
}

#if os(macOS)
private struct TimelineScrollHeader: View {
    let appearance: ReaderAppearance
    let appearanceMode: ReaderAppearanceMode
    let onListViewport: (NSTableView, Bool) -> Void
    @State private var showsBlur = false

    var body: some View {
        Color.clear.frame(height: EntryListViewport.headerHeight)
            .background {
                PaperTopBarBlur(appearance: appearance, appearanceMode: appearanceMode, height: EntryListViewport.headerHeight,
                                opacity: showsBlur ? 1 : 0)
                    .animation(.easeInOut(duration: 0.2), value: showsBlur)
            }
            .background {
                ScrollOffsetObserver { offset in
                    let next = offset > 1
                    // Rebinding and programmatic scrolling can report inside
                    // NSViewRepresentable.updateNSView. Update this leaf only
                    // after that pass; FIFO delivery preserves the latest offset.
                    DispatchQueue.main.async {
                        if next != showsBlur { showsBlur = next }
                    }
                } onListViewport: { table, layoutChanged in
                    onListViewport(table, layoutChanged)
                }
            }
    }
}

/// 观察文章列表 NSScrollView 的垂直偏移，用于驱动顶部导航的模糊层。
///
/// SwiftUI 重建宿主视图时，一次性查找滚动视图可能发生在 NSTableView 尚未创建的时刻，
/// 之后便永远失效（顶部导航模糊消失）。这里改为：
/// 1. 只在当前栏目的 NSHostingView 内解析滚动容器：优先由 NSTableView 反查
///    enclosingScrollView，其次才是本栏自己的 SwiftUI ScrollView。严禁向上越出
///    宿主视图遍历兄弟节点——否则会误绑侧边栏/阅读栏滚动视图，切换视图样式
///    （列表 ↔ 杂志）后绑定无法恢复，顶部模糊消失；
/// 2. 每次 update 重新解析目标并按需改绑，样式切换或 List 重建都能自愈；
/// 3. 目标尚未创建时按短间隔重试，确保列表滚动一定被观察到。
struct ScrollOffsetObserver: NSViewRepresentable {
    let onOffsetChange: (CGFloat) -> Void
    var onListViewport: ((NSTableView, Bool) -> Void)? = nil

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.onOffsetChange = onOffsetChange
        context.coordinator.onListViewport = onListViewport
        context.coordinator.scheduleAttachment(for: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onOffsetChange = onOffsetChange
        context.coordinator.onListViewport = onListViewport
        context.coordinator.refreshAttachment(for: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.unbind()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onOffsetChange: onOffsetChange)
    }

    /// 只在最近的 SwiftUI 宿主视图（当前栏目）内解析滚动容器。
    /// 卡片/杂志模式的 ScrollView 没有 NSTableView，回退也仅限该宿主视图内部。
    static func findScrollView(from view: NSView) -> NSScrollView? {
        findTarget(from: view)?.scroll
    }

    // Keep the table found during traversal even if AppKit inserts a
    // container between the table and the clip view.
    private static func findTarget(from view: NSView) -> (scroll: NSScrollView, table: NSTableView?)? {
        guard let host = nearestHostingView(from: view) else { return nil }
        if let table = findTableView(in: host),
           let scrollView = table.enclosingScrollView {
            return (scrollView, table)
        }
        return findScrollViewInSubtree(host).map { ($0, nil) }
    }

    /// 最近的 NSHostingView 祖先：每个 NSSplitViewItem 一栏各自独立宿主，
    /// 用它作为查找边界可避免跨栏误绑。
    static func nearestHostingView(from view: NSView) -> NSView? {
        var ancestor: NSView? = view
        while let candidate = ancestor {
            if String(describing: type(of: candidate)).contains("HostingView") {
                return candidate
            }
            ancestor = candidate.superview
        }
        return nil
    }

    /// 递归查找视图树中的 NSTableView / NSOutlineView（严格排除 WKWebView 子树）。
    private static func findTableView(in view: NSView) -> NSTableView? {
        let className = String(describing: type(of: view))
        if className.contains("WKWebView") || className.contains("WebView") { return nil }
        if let outline = view as? NSOutlineView { return outline }
        if let table = view as? NSTableView { return table }
        for child in view.subviews {
            if let found = findTableView(in: child) { return found }
        }
        return nil
    }

    private static func findScrollViewInSubtree(_ view: NSView) -> NSScrollView? {
        if let sv = view as? NSScrollView { return sv }
        for child in view.subviews {
            if let found = findScrollViewInSubtree(child) { return found }
        }
        return nil
    }

    @MainActor
    final class Coordinator: NSObject {
        var onOffsetChange: (CGFloat) -> Void
        var onListViewport: ((NSTableView, Bool) -> Void)?
        private(set) weak var clipView: NSClipView?
        private weak var tableView: NSTableView?
        private var pendingViewportUpdate = false
        private var layoutChanged = false
        private var attachmentToken = 0
        private var isAttemptingAttachment = false
        private let maximumAttachmentAttempts = 24

        init(onOffsetChange: @escaping (CGFloat) -> Void) {
            self.onOffsetChange = onOffsetChange
        }

        /// 宿主视图每次更新时重新解析目标：
        /// - 解析到目标且与当前绑定不同 → 改绑（列表 ↔ 杂志切换、List 重建）；
        /// - 解析不到（杂志折页、List 尚未建表）→ 解除旧绑定并等待重试。
        func refreshAttachment(for view: NSView) {
            guard let target = ScrollOffsetObserver.findTarget(from: view) else {
                if clipView != nil {
                    unbind()
                    onOffsetChange(0)
                }
                scheduleAttachment(for: view)
                return
            }
            let clip = target.scroll.contentView
            if clipView !== clip || tableView !== target.table {
                bind(to: clip, table: target.table)
            } else {
                checkOffset(clip)
                scheduleViewportUpdate(layoutChanged: true)
            }
        }

        func scheduleAttachment(for view: NSView) {
            guard clipView == nil, !isAttemptingAttachment else { return }
            isAttemptingAttachment = true
            attachmentToken += 1
            attemptAttachment(for: view, token: attachmentToken, remaining: maximumAttachmentAttempts)
        }

        private func attemptAttachment(for view: NSView, token: Int, remaining: Int) {
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view, self.attachmentToken == token, self.clipView == nil else { return }
                if let target = ScrollOffsetObserver.findTarget(from: view) {
                    self.isAttemptingAttachment = false
                    self.bind(to: target.scroll.contentView, table: target.table)
                    return
                }
                guard remaining > 0 else {
                    self.isAttemptingAttachment = false
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak view] in
                    guard let self, let view else { return }
                    self.attemptAttachment(for: view, token: token, remaining: remaining - 1)
                }
            }
        }

        private func bind(to clipView: NSClipView, table: NSTableView?) {
            unbind()
            clipView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(boundsChanged(_:)),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
            self.clipView = clipView
            if let table {
                tableView = table
                table.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(tableLayoutChanged(_:)),
                    name: NSView.frameDidChangeNotification, object: table)
                scheduleViewportUpdate(layoutChanged: true)
            }
            checkOffset(clipView)
        }

        func unbind() {
            // 递增 token 作废在途重试，避免解绑后旧目标又写回绑定。
            attachmentToken += 1
            isAttemptingAttachment = false
            if let clipView {
                NotificationCenter.default.removeObserver(
                    self,
                    name: NSView.boundsDidChangeNotification,
                    object: clipView
                )
            }
            if let tableView {
                NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: tableView)
            }
            pendingViewportUpdate = false
            layoutChanged = false
            tableView = nil
            clipView = nil
        }

        @objc private func tableLayoutChanged(_ notification: Notification) {
            scheduleViewportUpdate(layoutChanged: true)
        }

        // AppKit may send multiple bounds and document-size changes in one
        // layout pass. Read only the final geometry outside that pass.
        private func scheduleViewportUpdate(layoutChanged: Bool) {
            guard tableView != nil, onListViewport != nil else { return }
            self.layoutChanged = self.layoutChanged || layoutChanged
            guard !pendingViewportUpdate else { return }
            pendingViewportUpdate = true
            let token = attachmentToken
            DispatchQueue.main.async { [weak self] in
                guard let self, self.attachmentToken == token else { return }
                self.pendingViewportUpdate = false
                let changed = self.layoutChanged
                self.layoutChanged = false
                guard let table = self.tableView, let clip = self.clipView,
                      table.enclosingScrollView?.contentView === clip else { return }
                self.onListViewport?(table, changed)
            }
        }

        @objc func boundsChanged(_ notification: Notification) {
            if let clipView = notification.object as? NSClipView {
                checkOffset(clipView)
                scheduleViewportUpdate(layoutChanged: false)
            }
        }

        func checkOffset(_ clipView: NSClipView) {
            let y = clipView.bounds.origin.y
            onOffsetChange(y)
        }
    }
}

/// 与顶部 NSToolbar 一致的 AppKit 胶囊按钮（texturedRounded bezel）。
/// 工具栏的刷新/添加按钮用 NSButton + texturedRounded 实现，这里用同一风格
/// 保证列表头与窗口工具栏视觉统一。
private struct PaperCapsuleButton: NSViewRepresentable {
    let title: String
    let systemImage: String
    let isEnabled: Bool
    let action: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(action: action)
    }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton()
        button.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: title)
        button.bezelStyle = .texturedRounded
        button.isBordered = true
        // 与顶部工具栏按钮一致:仅图标、常规尺寸,标题只作 tooltip
        button.target = context.coordinator
        button.action = #selector(Coordinator.performAction)
        // 双保险:禁止横向拉伸(NSButton 默认水平拥抱优先级低,会被 HStack 拉宽)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        apply(to: button)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.action = action
        apply(to: button)
    }

    private func apply(to button: NSButton) {
        button.isEnabled = isEnabled
        button.title = ""
        button.image = NSImage(systemSymbolName: systemImage, accessibilityDescription: title)
        button.toolTip = title
    }

    @MainActor
    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func performAction() { action() }
    }
}
#endif

private struct EntryRowSelectionSurface: View {
    let entryID: String
    let isSelected: Bool
    let isFocused: Bool
    let palette: ReaderAppearancePalette

    var body: some View {
        Group {
            if isSelected {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(selectionFill)
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(
                                selectionBorder,
                                lineWidth: 0.5
                            )
                    }
                    // listRowBackground 会占满原生 row；把留白施加到卡片本身，
                    // 才不会让主题选中态贴住列表边缘。
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
            } else {
                Color.clear
            }
        }
        .onChange(of: isSelected) { _, selected in
            if selected { ArticleSwitchTrace.mark("selected row updated", entryID: entryID) }
        }
        .onAppear {
            if isSelected { ArticleSwitchTrace.mark("selected row mounted", entryID: entryID) }
        }
    }

    private var selectionFill: Color {
        if isFocused {
            return Color(paperHex: palette.accentHex)
                .opacity(palette.colorScheme == .dark ? 0.34 : 0.18)
        }
        return palette.colorScheme == .dark
            ? Color.white.opacity(0.13)
            : Color.black.opacity(0.10)
    }

    private var selectionBorder: Color {
        if isFocused {
            return Color(paperHex: palette.accentHex)
                .opacity(palette.colorScheme == .dark ? 0.50 : 0.30)
        }
        return palette.colorScheme == .dark
            ? Color.white.opacity(0.16)
            : Color.black.opacity(0.08)
    }
}

struct EntryRow: View, Equatable {
    static let listInsets = EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0)

    let entry: EntryListItem
    let isSelected: Bool
    let isFocused: Bool
    var showsImages = false
    let imageScope: EntryListImageScope
    var thumbnailStore: ArticleThumbnailStore?
    let palette: ReaderAppearancePalette
    let displayScale: CGFloat
    let translation: TranslatedEntryText?
    let appLanguage: AppLanguage
    var translatesTitles = false
    @State private var revealsOriginal = false

    private var appearancePalette: ReaderAppearancePalette { palette }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry == rhs.entry && lhs.isSelected == rhs.isSelected &&
            lhs.isFocused == rhs.isFocused && lhs.showsImages == rhs.showsImages &&
            lhs.imageScope === rhs.imageScope && lhs.thumbnailStore === rhs.thumbnailStore && lhs.palette == rhs.palette &&
            lhs.displayScale == rhs.displayScale && lhs.translation == rhs.translation &&
            lhs.appLanguage == rhs.appLanguage && lhs.translatesTitles == rhs.translatesTitles
    }

    private var translatedTitle: String? {
        guard let translated = translation?.title,
              !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return translated
    }

    private var translatedSummary: String? {
        guard let translated = translation?.summary,
              !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return translated
    }

    private var hasTranslation: Bool {
        translatedTitle != nil || translatedSummary != nil
    }

    // Preserve page identity for asynchronous translations. With translation
    // disabled, native row sizing needs only the original Text.
    private var usesTranslationPages: Bool { translatesTitles || translation != nil }

    @ViewBuilder
    private func rowText(_ original: String, translated: String?, title: Bool = false) -> some View {
        if usesTranslationPages {
            TranslatedTextPage(showsTranslation: translated != nil && !revealsOriginal) {
                Text(original)
            } translation: {
                if title, let translated {
                    TitleTranslationBadge.inline(fontSize: 12) + Text("  ") + Text(translated)
                } else {
                    Text(translated ?? "")
                }
            }
        } else {
            Text(original)
        }
    }

    private func formattedDate(_ date: Date) -> String {
        let calendar = Calendar.current
        let now = Date()

        if calendar.isDateInToday(date) {
            // 当天的：只标记时间
            return date.formatted(date: .omitted, time: .shortened)
        } else if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            // 超过当天的：标记具体的日月
            return date.formatted(.dateTime.month(.abbreviated).day())
        } else {
            // 超过今年的：标记具体的年月
            return date.formatted(.dateTime.year().month(.abbreviated))
        }
    }

    @ViewBuilder var body: some View {
        if usesTranslationPages {
            rowContent
                .translationRevealHotArea(isEnabled: hasTranslation, isRevealingOriginal: $revealsOriginal)
                .onChange(of: hasTranslation) { _, active in
                    if !active { revealsOriginal = false }
                }
                .onDisappear { revealsOriginal = false }
        } else {
            rowContent
        }
    }

    private var rowContent: some View {
        HStack(alignment: .top, spacing: 9) {
            Circle()
                .fill(entry.isRead ? .clear : Color(paperHex: appearancePalette.accentHex))
                .frame(width: 7, height: 7)
                .padding(.top, 6)
                .accessibilityLabel(I18N.shared.localized(entry.isRead ? "已读" : "未读"))
            VStack(alignment: .leading, spacing: 5) {
                // 标题/描述区：配图与文字同处一行，不侵占下方的元信息行
                HStack(alignment: .top, spacing: 9) {
                    VStack(alignment: .leading, spacing: 5) {
                        // Title 独占整行（当隐藏 Desc 时扩展显示至 4 行，确保与普通文章高度一致）。
                        rowText(entry.title, translated: translatedTitle, title: true)
                            .font(.system(.headline, design: .serif).weight(entry.isRead ? .regular : .semibold))
                            .tracking(0.1)
                            .foregroundStyle(primaryForegroundColor)
                            .lineLimit(entry.isSummaryVisible ? 2 : 4)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        // Desc 独占整行（仅在非冗余时渲染）；与标题一致，默认显示译文。
                        if entry.isSummaryVisible {
                            rowText(entry.summaryPreview, translated: translatedSummary)
                                .font(.subheadline)
                                .foregroundStyle(secondaryForegroundColor)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    // 占满剩余宽度，把配图推到最右侧（配图默认靠右，不随文字长度左移）
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if showsImages, let thumbnailStore, let url = entry.previewImageURL {
                        EntryListThumbnail(entryID: entry.id, visibleIDs: imageScope.ids,
                            request: .init(accountID: entry.accountID, url: url, pixelSize: Int(EntryListThumbnail.width * displayScale)),
                            store: thumbnailStore)
                            .padding(.top, 2)
                    }
                }

                // 最下行：左侧为 [icon、name] 与 [source]，右侧为 [日期]
                HStack(alignment: .center, spacing: 6) {
                    FeedFaviconView(feedID: entry.feedID, iconURL: entry.feedIconURL, title: entry.sourceTitle, size: 14)
                    Text(entry.sourceTitle)
                        .lineLimit(1)

                    let badge = entry.accountSourceBadge
                    if !badge.isEmpty {
                        Text(badge)
                            .font(.caption2)
                            .foregroundStyle(secondaryForegroundColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule()
                                    .fill(secondaryForegroundColor.opacity(isActiveSelection ? 0.16 : 0.08))
                            )
                            .lineLimit(1)
                    }

                    if entry.isStarred {
                        Image(systemName: "star.fill")
                            .foregroundStyle(Color(paperHex: appearancePalette.warmHex))
                    }

                    Spacer(minLength: 8)

                    if let date = entry.publishedAt {
                        Text(formattedDate(date))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(secondaryForegroundColor)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .font(.caption)
                .foregroundStyle(secondaryForegroundColor)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityHint(I18N.localized("单击以在右侧打开文章"))
    }

    private var appearanceMutedColor: Color {
        Color(paperHex: appearancePalette.mutedHex)
    }

    private var primaryForegroundColor: Color {
        guard isActiveSelection else { return Color(paperHex: appearancePalette.inkHex) }
        return appearancePalette.colorScheme == .dark
            ? Color.white.opacity(0.94)
            : Color(paperHex: appearancePalette.inkHex)
    }

    private var secondaryForegroundColor: Color {
        isActiveSelection ? primaryForegroundColor.opacity(0.76) : appearanceMutedColor
    }

    private var isActiveSelection: Bool {
        isSelected && isFocused
    }
}

private struct FeedTargetDestination: Hashable {
    let accountID: String
    let folder: String?
}

private struct AddFeedSheet: View {
    @ObservedObject var store: AppStore
    var initialDestination: FeedTargetDestination? = nil
    @Binding var selection: SidebarSelection?
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var selectedDestination: FeedTargetDestination
    @State private var isSubmitting = false

    init(
        store: AppStore,
        initialDestination: FeedTargetDestination? = nil,
        selection: Binding<SidebarSelection?>
    ) {
        self.store = store
        self.initialDestination = initialDestination
        self._selection = selection

        let initial: FeedTargetDestination
        if let initialDestination {
            initial = initialDestination
        } else if store.isAccountEnabled("local-default") {
            initial = FeedTargetDestination(accountID: "local-default", folder: nil)
        } else if let firstRemote = store.accounts.first(where: { AccountType(rawValue: $0.type)?.isRemote == true && $0.isEnabled }) {
            initial = FeedTargetDestination(accountID: firstRemote.id, folder: nil)
        } else {
            initial = FeedTargetDestination(accountID: "local-default", folder: nil)
        }
        self._selectedDestination = State(initialValue: initial)
    }

    private var usesInsecureHTTP: Bool {
        let candidate = url.trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.lowercased().hasPrefix("http://")
    }

    private var canSubmit: Bool {
        !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSubmitting
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    feedURLField
                    destinationPickerField

                    Text(I18N.localized("保存后会立即抓取一次 Feed。PaperRss 只保存订阅地址、文章和阅读状态。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle(I18N.localized("添加订阅"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(I18N.localized("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        submit()
                    } label: {
                        if isSubmitting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(I18N.localized("添加"))
                        }
                    }
                    .disabled(!canSubmit)
                }
            }
            .onAppear {
                if let initialDestination {
                    selectedDestination = initialDestination
                }
            }
            .onChange(of: initialDestination) { _, newDestination in
                if let newDestination {
                    selectedDestination = newDestination
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 600, minHeight: 320)
        #else
        .presentationDetents([.medium])
        #endif
    }

    private var feedURLField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(I18N.localized("订阅地址"), systemImage: "link")
                .font(.headline)

            TextField(I18N.localized("https://example.com/feed.xml"), text: $url)
                .textFieldStyle(.roundedBorder)
                .textContentType(.URL)
                #if os(iOS)
                .keyboardType(.URL)
                #endif
                .autocorrectionDisabled()
                .onSubmit(submit)

            if usesInsecureHTTP {
                Label(I18N.localized("这是未加密的 HTTP 地址，内容可能被网络中间人篡改。仅在你信任该来源时使用。"), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var destinationPickerField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(I18N.localized("目标文件夹"), systemImage: "folder")
                .font(.headline)

            Picker(I18N.localized("文件夹"), selection: $selectedDestination) {
                if store.isAccountEnabled("local-default") {
                    Section(header: Text(I18N.localized("本地订阅"))) {
                        Text(I18N.localized("本地订阅 (根目录)")).tag(FeedTargetDestination(accountID: "local-default", folder: nil))
                        ForEach(store.folders, id: \.self) { folder in
                            Text(folder).tag(FeedTargetDestination(accountID: "local-default", folder: folder))
                        }
                    }
                }

                ForEach(store.accounts.filter { AccountType(rawValue: $0.type)?.isRemote == true && $0.isEnabled }) { account in
                    Section(header: Text(account.displayName)) {
                        Text(I18N.shared.localizedFormat("%@ (根目录)", account.displayName)).tag(FeedTargetDestination(accountID: account.id, folder: nil))
                        ForEach(store.folders(for: account.id), id: \.self) { folder in
                            Text(folder).tag(FeedTargetDestination(accountID: account.id, folder: folder))
                        }
                    }
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    private func submit() {
        guard canSubmit else { return }
        isSubmitting = true
        Task {
            let addedFeed = await store.addFeed(
                urlText: url,
                targetAccountID: selectedDestination.accountID,
                folder: selectedDestination.folder
            )
            await MainActor.run {
                if let addedFeed {
                    selection = .feed(addedFeed.id)
                }
                isSubmitting = false
                dismiss()
            }
        }
    }
}

extension UTType {
    static var opml: UTType {
        UTType(importedAs: "public.opml", conformingTo: .xml)
    }
}

struct OPMLExportDocument: FileDocument {
    static var readableContentTypes: [UTType] {
        var types: [UTType] = [.xml, .opml]
        if let extType = UTType(filenameExtension: "opml") { types.append(extType) }
        if let extTypeUpper = UTType(filenameExtension: "OPML") { types.append(extTypeUpper) }
        return types
    }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct FolderIdentifiable: Identifiable {
    var id: String { "\(accountID)::\(name)" }
    let name: String
    var accountID: String = "local-default"
}

private struct AddFolderSheet: View {
    @ObservedObject var store: AppStore
    var initialAccountID: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var folderName = ""
    @State private var selectedAccountID: String

    init(
        store: AppStore,
        initialAccountID: String? = nil
    ) {
        self.store = store
        self.initialAccountID = initialAccountID

        let available = store.accounts.filter { $0.isEnabled }
        let initial: String
        if let initialAccountID, available.contains(where: { $0.id == initialAccountID }) {
            initial = initialAccountID
        } else if let first = available.first {
            initial = first.id
        } else {
            initial = "local-default"
        }
        self._selectedAccountID = State(initialValue: initial)
    }

    private var availableAccounts: [AccountRecord] {
        store.accounts.filter { $0.isEnabled }
    }

    private var selectedAccountType: AccountType? {
        store.accounts.first(where: { $0.id == selectedAccountID }).flatMap { AccountType(rawValue: $0.type) }
    }

    /// Miniflux 无法在不添加订阅的情况下创建空分类。
    private var selectedAccountSupportsFolderCreation: Bool {
        selectedAccountType != .miniflux
    }

    private var canSubmit: Bool {
        !folderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedAccountSupportsFolderCreation
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                if availableAccounts.count > 1 {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(I18N.localized("保存到账号"), systemImage: "person.crop.circle")
                            .font(.headline)

                        Picker(I18N.localized("账号"), selection: $selectedAccountID) {
                            ForEach(availableAccounts) { account in
                                Text(account.displayName).tag(account.id)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Label(I18N.localized("文件夹名称"), systemImage: "folder")
                        .font(.headline)

                    TextField(I18N.localized("例如：科技、新闻、设计"), text: $folderName)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(submit)
                }

                Text(I18N.localized("创建后可以将订阅源归类到此文件夹中。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                if selectedAccountType == .miniflux {
                    Text(I18N.localized(
                        "Miniflux 不支持创建空文件夹。请在添加订阅时填写文件夹名称，服务端会自动创建。",
                        englishFallback: "Miniflux cannot create empty folders. Enter a folder name when adding a feed and the server creates it automatically."
                    ))
                    .font(.footnote)
                    .foregroundStyle(.orange)
                }

                Spacer()
            }
            .padding(24)
            .navigationTitle(I18N.localized("新建文件夹"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(I18N.localized("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(I18N.localized("创建"), action: submit)
                        .disabled(!canSubmit)
                }
            }
            .onAppear {
                if let initialAccountID, availableAccounts.contains(where: { $0.id == initialAccountID }) {
                    selectedAccountID = initialAccountID
                } else if let first = availableAccounts.first {
                    selectedAccountID = first.id
                }
            }
            .onChange(of: initialAccountID) { _, newAccountID in
                if let newAccountID, availableAccounts.contains(where: { $0.id == newAccountID }) {
                    selectedAccountID = newAccountID
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 450, minHeight: 220)
        #else
        .presentationDetents([.height(260)])
        #endif
    }

    private func submit() {
        guard canSubmit else { return }
        store.addFolder(folderName, targetAccountID: selectedAccountID)
        dismiss()
    }
}

private struct RenameFolderSheet: View {
    @ObservedObject var store: AppStore
    let oldName: String
    let accountID: String
    /// Called with the final folder name after a successful rename so the
    /// parent can keep the sidebar selection in sync.
    var onRename: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var newName: String = ""

    init(store: AppStore, oldName: String, accountID: String = "local-default", onRename: ((String) -> Void)? = nil) {
        self.store = store
        self.oldName = oldName
        self.accountID = accountID
        self.onRename = onRename
        _newName = State(initialValue: oldName)
    }

    private var canSubmit: Bool {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty && clean != oldName else { return false }
        // 禁止重名：renameFolder 会把两个文件夹静默合并。
        return !store.folders(for: accountID).contains { $0 == clean }
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Label(I18N.localized("新文件夹名称"), systemImage: "pencil")
                    .font(.headline)

                TextField(I18N.localized("文件夹名称"), text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submit)

                Spacer()
            }
            .padding(24)
            .navigationTitle(I18N.localized("重命名文件夹"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(I18N.localized("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(I18N.localized("保存"), action: submit)
                        .disabled(!canSubmit)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 450, minHeight: 200)
        #else
        .presentationDetents([.height(220)])
        #endif
    }

    private func submit() {
        guard canSubmit else { return }
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        store.renameFolder(from: oldName, to: clean, accountID: accountID)
        onRename?(clean)
        dismiss()
    }
}

private struct RenameFeedSheet: View {
    @ObservedObject var store: AppStore
    let feed: Feed
    var onRename: ((String) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var newName: String = ""

    init(store: AppStore, feed: Feed, onRename: ((String) -> Void)? = nil) {
        self.store = store
        self.feed = feed
        self.onRename = onRename
        _newName = State(initialValue: feed.title)
    }

    private var cleanName: String {
        newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmit: Bool {
        !cleanName.isEmpty && cleanName != feed.title
    }

    private var canRestoreDefault: Bool {
        guard let original = feed.originalTitle, !original.isEmpty else { return false }
        return feed.customTitle != nil && cleanName != original
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Label(I18N.localized("新订阅名称", englishFallback: "New Feed Name"), systemImage: "pencil")
                    .font(.headline)

                TextField(I18N.localized("订阅名称", englishFallback: "Feed Name"), text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(submit)

                HStack {
                    Text(feed.feedURL.absoluteString)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 8)

                    if canRestoreDefault, let original = feed.originalTitle {
                        Button {
                            newName = original
                        } label: {
                            Text(I18N.localized("恢复默认名称", englishFallback: "Restore Default Title"))
                                .font(.caption)
                        }
                        .buttonStyle(.link)
                    }
                }

                Spacer()
            }
            .padding(24)
            .navigationTitle(I18N.localized("重命名订阅", englishFallback: "Rename Feed"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(I18N.localized("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(I18N.localized("保存"), action: submit)
                        .disabled(!canSubmit)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 450, minHeight: 200)
        #else
        .presentationDetents([.height(220)])
        #endif
    }

    private func submit() {
        guard canSubmit else { return }
        store.renameFeed(feed, to: cleanName)
        onRename?(cleanName)
        dismiss()
    }
}

/// 两栏空态共用相同的图标占位与文字基线，避免长短文案改变视觉重心。
private struct ColumnEmptyPrompt: View {
    let title: String
    let isFeed: Bool
    var iconAction: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let iconAction {
                Button(action: iconAction) {
                    icon.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .help(title)
            } else {
                icon.accessibilityHidden(true)
            }

            Text(title)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
        }
        .padding(12)
        .accessibilityElement(children: .contain)
    }

    private var icon: some View {
            Group {
                if isFeed {
                    // 标准 RSS 四分之一圆弧，保持小尺寸下的辨识度。
                    Image(size: CGSize(width: 20, height: 20)) { context in
                        var path = Path()
                        let center = CGPoint(x: 3, y: 17)
                        for radius: CGFloat in [8, 15] {
                            path.move(to: CGPoint(x: center.x, y: center.y - radius))
                            path.addArc(center: center, radius: radius,
                                        startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
                        }
                        context.stroke(path, with: .color(.black),
                                       style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        context.fill(Path(ellipseIn: CGRect(x: 1, y: 15, width: 4, height: 4)), with: .color(.black))
                    }
                    .renderingMode(.template)
                } else {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 20, weight: .medium))
                }
            }
            .frame(width: 20, height: 20)


    }
}

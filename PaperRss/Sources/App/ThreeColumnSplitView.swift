#if os(macOS)
import SwiftUI
import AppKit
import WebKit
#if SWIFT_PACKAGE
import PaperRssCore
#endif

/// macOS 14–25 不会为自定义 NSToolbarItem 提供 Liquid Glass。把视觉效果视图
/// 直接放在 toolbar item 容器，才能以 `withinWindow` 模糊下方阅读内容；SwiftUI
/// hosting view 仅负责按钮，不再把 material 扁平化为一块主题色。
private final class LegacyReaderCapsuleMaterialContainer: NSVisualEffectView {
    private let tintView = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        isEmphasized = false
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = 18
        layer?.masksToBounds = true

        tintView.wantsLayer = true
        tintView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tintView)
        NSLayoutConstraint.activate([
            tintView.leadingAnchor.constraint(equalTo: leadingAnchor),
            tintView.trailingAnchor.constraint(equalTo: trailingAnchor),
            tintView.topAnchor.constraint(equalTo: topAnchor),
            tintView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyThemeTint(_ color: NSColor) {
        tintView.layer?.backgroundColor = color.withAlphaComponent(0.14).cgColor
    }

    /// 禅模式下工具栏透明、下方正文的文本光标会透到胶囊区域；
    /// 胶囊整体固定为箭头光标，指针离开后由系统恢复。
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .arrow)
    }
}

private struct TimelineReturnGlassButton: View {
    let label: String
    let color: Color
    let action: () -> Void

    private var button: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .foregroundStyle(color)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier("timeline.returnToBrowse")
    }

    @ViewBuilder var body: some View {
        if #available(macOS 26.0, *) {
            button.glassEffect(.regular.interactive(), in: .circle)
        } else {
            button.buttonStyle(.plain)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
                .shadow(color: Color.black.opacity(0.10), radius: 5, y: 2)
        }
    }
}

// MARK: - 工具栏动作回调

/// 由 SwiftUI 视图层传入的工具栏动作和状态
struct ToolbarActions {
    let onRefresh: () -> Void
    let onAddFeed: () -> Void
    let onAddFolder: () -> Void
    let onImport: () -> Void
    let onExport: () -> Void
    let isRefreshing: Bool
    let selectionTitle: String
    let hasUnread: Bool
    let showsUnreadFilter: Bool
    let unreadOnly: Bool
    let onToggleUnreadFilter: () -> Void
    let onMarkAllRead: () -> Void
    let onFocusAndScrollArticle: () -> Void
    let isZenMode: Bool
    let onToggleZenMode: () -> Void
    let showsReaderCapsule: Bool
    let readerCapsule: AnyView
    let onReaderShortcut: (ReaderShortcutAction) -> Void

    let onIncreaseFontSize: () -> Void
    let onDecreaseFontSize: () -> Void
    let onResetFontSize: () -> Void
    let onSelectFirstEntryIfNeeded: () -> Void
    let timelineControls: AnyView
    let isTimelineBrowsing: Bool
    let usesVisualTimeline: Bool
    let usesMagazineTimeline: Bool
    let onReturnToTimeline: () -> Void
    let openingFrameInWindow: CGRect?
    var showsTimelineReturn: Bool { usesVisualTimeline && !isTimelineBrowsing && !isZenMode }
    var showsEntryListTitle: Bool { !usesVisualTimeline || isTimelineBrowsing }
    let onTimelineKey: (UInt16) -> Void

    init(
        onRefresh: @escaping () -> Void,
        onAddFeed: @escaping () -> Void,
        onAddFolder: @escaping () -> Void,
        onImport: @escaping () -> Void,
        onExport: @escaping () -> Void,
        isRefreshing: Bool,
        selectionTitle: String,
        hasUnread: Bool,
        onMarkAllRead: @escaping () -> Void,
        showsUnreadFilter: Bool = false,
        unreadOnly: Bool = false,
        onToggleUnreadFilter: @escaping () -> Void = {},
        onFocusAndScrollArticle: @escaping () -> Void = {},
        isZenMode: Bool = false,
        onToggleZenMode: @escaping () -> Void = {},
        showsReaderCapsule: Bool = false,
        readerCapsule: AnyView = AnyView(EmptyView()),
        onReaderShortcut: @escaping (ReaderShortcutAction) -> Void = { _ in },
        onIncreaseFontSize: @escaping () -> Void = {},
        onDecreaseFontSize: @escaping () -> Void = {},
        onResetFontSize: @escaping () -> Void = {},
        onSelectFirstEntryIfNeeded: @escaping () -> Void = {},
        timelineControls: AnyView = AnyView(EmptyView()),
        isTimelineBrowsing: Bool = false,
        usesVisualTimeline: Bool = false,
        usesMagazineTimeline: Bool = false,
        onReturnToTimeline: @escaping () -> Void = {},
        openingFrameInWindow: CGRect? = nil,
        onTimelineKey: @escaping (UInt16) -> Void = { _ in }
    ) {
        self.onRefresh = onRefresh
        self.onAddFeed = onAddFeed
        self.onAddFolder = onAddFolder
        self.onImport = onImport
        self.onExport = onExport
        self.isRefreshing = isRefreshing
        self.selectionTitle = selectionTitle
        self.hasUnread = hasUnread
        self.showsUnreadFilter = showsUnreadFilter
        self.unreadOnly = unreadOnly
        self.onToggleUnreadFilter = onToggleUnreadFilter
        self.onMarkAllRead = onMarkAllRead
        self.onFocusAndScrollArticle = onFocusAndScrollArticle
        self.isZenMode = isZenMode
        self.onToggleZenMode = onToggleZenMode
        self.showsReaderCapsule = showsReaderCapsule
        self.readerCapsule = readerCapsule
        self.onReaderShortcut = onReaderShortcut
        self.onIncreaseFontSize = onIncreaseFontSize
        self.onDecreaseFontSize = onDecreaseFontSize
        self.onResetFontSize = onResetFontSize
        self.onSelectFirstEntryIfNeeded = onSelectFirstEntryIfNeeded
        self.timelineControls = timelineControls
        self.isTimelineBrowsing = isTimelineBrowsing
        self.usesVisualTimeline = usesVisualTimeline
        self.usesMagazineTimeline = usesMagazineTimeline
        self.onReturnToTimeline = onReturnToTimeline
        self.openingFrameInWindow = openingFrameInWindow
        self.onTimelineKey = onTimelineKey
    }
}

// MARK: - 三栏分割视图桥接

/// 使用 AppKit NSSplitViewController 实现的三栏布局，
/// 配合 NSToolbar 和 NSTrackingSeparatorToolbarItem 实现
/// NetNewsWire 风格的工具栏按钮紧贴红绿灯效果。
///
/// 关键原理（参考 NetNewsWire 源码）：
/// 1. fullSizeContentView — 视图延伸到标题栏下方
/// 2. NSSplitViewItem(sidebarWithViewController:) — 声明侧边栏身份
/// 3. NSToolbarItem.Identifier.toggleSidebar 作为首项 — 系统自动贴合红绿灯
/// 4. NSTrackingSeparatorToolbarItem — 工具栏项跟踪分割线位置
struct ThreeColumnSplitView<Sidebar: View, Content: View, Detail: View>: NSViewControllerRepresentable {
    var isReaderActive = true
    let sidebar: Sidebar
    let content: Content
    let detail: Detail
    let toolbarActions: ToolbarActions
    let appearance: ReaderAppearance
    let appearanceMode: ReaderAppearanceMode
    let appTheme: AppTheme
    let columnFocusState: PaperColumnFocusState

    func makeCoordinator() -> Coordinator {
        Coordinator(
            actions: toolbarActions,
            appearance: appearance,
            appearanceMode: appearanceMode,
            appTheme: appTheme,
            columnFocusState: columnFocusState
        )
    }

    func makeNSViewController(context: Context) -> NSSplitViewController {
        let splitVC = PaperSplitViewController()
        splitVC.onLayout = { [weak coordinator = context.coordinator, weak splitVC] in
            MainActor.assumeIsolated {
                guard let window = splitVC?.view.window else { return }
                coordinator?.layoutDidChange(for: window)
            }
        }

        // 侧边栏 — 使用 sidebarWithViewController 声明 sidebar 身份并挂载独立浮层滚动条
        let sidebarContainer = PaperColumnContainerController(rootView: sidebar)
        sidebarContainer.view.wantsLayer = true
        sidebarContainer.view.clipsToBounds = true
        sidebarContainer.view.layer?.masksToBounds = true
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebarContainer)
        sidebarItem.minimumThickness = 240
        sidebarItem.maximumThickness = 340
        sidebarItem.canCollapse = true

        // 文章列表 — 使用 contentListWithViewController 声明 content list 身份并挂载独立浮层滚动条
        let contentContainer = PaperColumnContainerController(
            rootView: content,
            suppressSystemSelectionHighlight: true
        )
        contentContainer.view.wantsLayer = true
        contentContainer.view.clipsToBounds = true
        contentContainer.view.layer?.masksToBounds = true
        let contentItem = NSSplitViewItem(contentListWithViewController: contentContainer)
        contentItem.minimumThickness = 280
        contentItem.canCollapse = true

        // 文章详情 (Reader 隔离：保持原有 NSHostingController，不受浮层滚动条影响)
        let detailHost = NSHostingController(rootView: detail)
        detailHost.view.wantsLayer = true
        detailHost.view.clipsToBounds = true
        detailHost.view.layer?.masksToBounds = true
        let detailItem = NSSplitViewItem(viewController: detailHost)
        detailItem.allowsFullHeightLayout = true
        detailItem.minimumThickness = 400
        detailItem.canCollapse = true

        splitVC.addSplitViewItem(sidebarItem)
        splitVC.addSplitViewItem(contentItem)
        splitVC.addSplitViewItem(detailItem)

        context.coordinator.splitViewController = splitVC
        
        // 核心修复：使用 KVO 监听 NSSplitView 被挂载到 window 的那一瞬间。
        // 这会在窗口准备显示的第 0 帧同步触发，早于任何 SwiftUI 的 update 周期，
        // 从而能在原生窗口呈现的第一秒前就将 Toolbar 与全屏标志位设定好，实现零闪烁 (Zero-flicker) 启动。
        context.coordinator.windowObservation = splitVC.view.observe(\.window, options: [.new]) { [weak coordinator = context.coordinator] view, _ in
            MainActor.assumeIsolated {
                if let window = view.window, let coord = coordinator, !coord.toolbarConfigured {
                    coord.configureToolbar(on: window, splitView: splitVC.splitView)
                    coord.applyReaderPresentation(to: window)
                }
                if let coord = coordinator, view.window != nil, !coord.didInitializeFocus {
                    coord.didInitializeFocus = true
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            coord.setActiveColumn(1, autoSelect: false)
                        }
                    }
                }
            }
        }

        context.coordinator.sidebarObservation = sidebarItem.observe(\.isCollapsed, options: [.new]) { [weak coordinator = context.coordinator] _, _ in
            MainActor.assumeIsolated {
                coordinator?.syncHeaderState()
                coordinator?.reconcileActiveColumnAfterCollapse()
            }
        }

        return splitVC
    }

    func updateNSViewController(_ splitVC: NSSplitViewController, context: Context) {
        ArticleSwitchTrace.mark("split update")
        context.coordinator.setReaderActive(isReaderActive)
        // 更新工具栏动作状态
        context.coordinator.actions = toolbarActions
        context.coordinator.appearance = appearance
        context.coordinator.appearanceMode = appearanceMode
        context.coordinator.appTheme = appTheme

        // 更新三栏的 SwiftUI 内容
        if let host = splitVC.splitViewItems[0].viewController as? PaperColumnContainerController<Sidebar> {
            host.rootView = sidebar
        }
        if let host = splitVC.splitViewItems[1].viewController as? PaperColumnContainerController<Content> {
            host.rootView = content
        }
        if let host = splitVC.splitViewItems[2].viewController as? NSHostingController<Detail> {
            host.rootView = detail
        }

        // Browse and read are distinct visual routes; all three controllers stay mounted.
        context.coordinator.syncTimelinePresentation()
        context.coordinator.timelineControlsHost?.rootView = toolbarActions.timelineControls

        // 同步刷新按钮及 Header 状态
        context.coordinator.syncLocalizedToolbarText()
        context.coordinator.syncHeaderState()
        context.coordinator.syncRefreshState()
        context.coordinator.syncAppearance()

        context.coordinator.reconcileActiveColumnAfterCollapse()

        // 禅模式下隐藏除 Article View 阅读胶囊外的所有工具栏按钮
        context.coordinator.syncZenModeState()
        context.coordinator.syncTimelineToolbarStructure()

        // 更新工具栏中的阅读工具胶囊(SwiftUI 状态变化后刷新图标/可用态与显示隐藏)
        if let host = context.coordinator.readerCapsuleHost {
            let wasVisible = context.coordinator.readerCapsuleVisible
            context.coordinator.readerCapsuleVisible = toolbarActions.showsReaderCapsule
            if toolbarActions.showsReaderCapsule {
                host.isHidden = false
                context.coordinator.readerCapsuleMaterialContainer?.isHidden = false
                if #available(macOS 15.0, *) {
                    context.coordinator.readerCapsuleItem?.isHidden = false
                }
                host.rootView = context.coordinator.readerCapsuleRootView(toolbarActions.readerCapsule)
                // NSHostingView 在 rootView 赋值当帧尚未完成 SwiftUI 布局，此处读到的
                // fittingSize 是旧内容（常见为 0）并会退回粗估宽度，图标数量变化后
                // 胶囊被裁切。先按当下值落位，再在下一帧按真实内容修正宽度。
                context.coordinator.applyReaderCapsuleSize(from: host)
                context.coordinator.scheduleReaderCapsuleSizeSync()
                context.coordinator.readerCapsuleMaterialContainer?.applyThemeTint(
                    context.coordinator.chromeBackgroundColor
                )
                if !wasVisible {
                    // 视觉/杂志时间线：等居中收敛后再显示，避免“先出现在占位处、再跳到对齐位置”。
                    context.coordinator.handleReaderCapsuleBecameVisible(
                        requiresVisualCentering: toolbarActions.usesVisualTimeline && !toolbarActions.isZenMode
                    )
                }
            } else {
                host.isHidden = true
                context.coordinator.readerCapsuleMaterialContainer?.isHidden = true
                context.coordinator.resetReaderCapsuleReveal()
                if #available(macOS 15.0, *) {
                    context.coordinator.readerCapsuleItem?.isHidden = true
                }
                (context.coordinator.readerCapsuleMaterialContainer ?? host).frame = .zero
                context.coordinator.readerCapsuleWidthConstraint?.constant = 0
                context.coordinator.readerCapsuleHeightConstraint?.constant = 0
            }
        }
    }

    // MARK: - Coordinator

    typealias Coordinator = ThreeColumnSplitViewCoordinator
}

@MainActor
final class ThreeColumnSplitViewCoordinator: NSObject, NSToolbarDelegate {
        nonisolated(unsafe) static weak var current: ThreeColumnSplitViewCoordinator?
        var actions: ToolbarActions
        var appearance: ReaderAppearance
        var appearanceMode: ReaderAppearanceMode
        var appTheme: AppTheme
        let columnFocusState: PaperColumnFocusState
        weak var splitViewController: NSSplitViewController?
        var isReaderActive = true
        private var retainedReaderToolbar: NSToolbar?
        private weak var retainedReaderResponder: NSResponder?
        private let settingsToolbar = NSToolbar(identifier: "PaperRssSettingsToolbar")

        func setReaderActive(_ active: Bool) {
            guard isReaderActive != active else { return }
            isReaderActive = active
            guard let window = splitViewController?.view.window else { return }
            applyReaderPresentation(to: window)
        }

        fileprivate func applyReaderPresentation(to window: NSWindow) {
            if isReaderActive {
                guard let retainedReaderToolbar else { return }
                window.toolbar = retainedReaderToolbar
                self.retainedReaderToolbar = nil
                splitViewController?.view.isHidden = false
                if let retainedReaderResponder, window.makeFirstResponder(retainedReaderResponder) {
                    self.retainedReaderResponder = nil
                } else {
                    setActiveColumn(activeColumnIndex, autoSelect: false)
                }
            } else {
                guard window.toolbar !== settingsToolbar else { return }
                retainedReaderToolbar = window.toolbar
                retainedReaderResponder = window.firstResponder
                window.makeFirstResponder(nil)
                splitViewController?.view.isHidden = true
                settingsToolbar.isVisible = false
                window.toolbar = settingsToolbar
            }
        }

        var toolbarConfigured = false
        var windowObservation: NSKeyValueObservation?
        var sidebarObservation: NSKeyValueObservation?
        private weak var refreshItem: NSToolbarItem?
        private weak var refreshButton: NSButton?
        private weak var refreshSpinner: NSProgressIndicator?
        fileprivate weak var timelineControlsHost: NSHostingView<AnyView>?
        private var readingListWidth: CGFloat?
        private var sidebarCollapsedBeforeZen: Bool?
        private weak var timelineBackButton: NSHostingView<AnyView>?
        static let timelineAccessoryWidth: CGFloat = 36
        fileprivate weak var readerCapsuleItem: NSToolbarItem?
        fileprivate weak var readerCapsuleHost: NSHostingView<AnyView>?
        fileprivate weak var readerCapsuleMaterialContainer: LegacyReaderCapsuleMaterialContainer?
        private var visualLeadingWidth: NSLayoutConstraint?
        private var visualTrailingWidth: NSLayoutConstraint?
        private var visualCenterTask: Task<Void, Never>?
        fileprivate weak var readerCapsuleWidthConstraint: NSLayoutConstraint?
        fileprivate weak var readerCapsuleHeightConstraint: NSLayoutConstraint?
        /// 视图切换按钮的宽度约束：禅模式下收起为 0，避免隐藏后仍占位。
        private weak var timelineControlsWidthConstraint: NSLayoutConstraint?
        /// 异步测量代际：内容/可见性变化后作废未执行的旧测量，避免用过期尺寸回写。
        private var readerCapsuleSizeGeneration = 0
        /// 视觉/杂志时间线下胶囊“等待居中收敛后再显示”的待办标记。
        private var pendingCapsuleReveal = false
        /// 同上：工具栏标题（浏览态对齐目标）的待办标记。
        private var pendingTitleReveal = false
        /// 视觉对齐上下文键：浏览/阅读、是否显示标题变化时重新对齐。
        private var lastVisualAlignmentKey = ""
        /// 兜底显示任务：即使居中任务被后续更新频繁打断，也不会让对齐项一直隐形。
        private var revealFallbackTask: Task<Void, Never>?
        /// 上一轮更新时胶囊是否可见，用于识别 隐藏→可见 过渡。
        fileprivate var readerCapsuleVisible = false
        fileprivate weak var entryListTitleItem: NSToolbarItem?
        private weak var titleLabel: NSTextField?
        private weak var titleMaxWidthConstraint: NSLayoutConstraint?
        private weak var visualTitleWidthConstraint: NSLayoutConstraint?
        private weak var unreadFilterButton: NSButton?
        private weak var markAllReadButton: NSButton?
        private var markAllReadPopover: NSPopover?
        nonisolated(unsafe) private var eventMonitor: Any?
        nonisolated(unsafe) private var mouseDownMonitor: Any?
        nonisolated(unsafe) private var fullScreenChromeTimer: DispatchSourceTimer?
        nonisolated(unsafe) private var swipeReturnTracking = false
        nonisolated(unsafe) private var swipeReturnDistance: CGFloat = 0
        nonisolated(unsafe) private var swipeReturnDirectionLocked = false
        nonisolated(unsafe) private var swipeReturnIsVertical = false
        nonisolated(unsafe) private var swipeReturnTotalDeltaX: CGFloat = 0
        nonisolated(unsafe) private var swipeReturnTotalDeltaY: CGFloat = 0
        private(set) var activeColumnIndex: Int = 1
        var didInitializeFocus = false
        init(
            actions: ToolbarActions,
            appearance: ReaderAppearance,
            appearanceMode: ReaderAppearanceMode,
            appTheme: AppTheme,
            columnFocusState: PaperColumnFocusState
        ) {
            self.actions = actions
            self.appearance = appearance
            self.appearanceMode = appearanceMode
            self.appTheme = appTheme
            self.columnFocusState = columnFocusState
            super.init()
            setupLocalKeyMonitor()
            setupMouseDownMonitor()
            ThreeColumnSplitViewCoordinator.current = self
        }

        deinit {
            if ThreeColumnSplitViewCoordinator.current === self {
                ThreeColumnSplitViewCoordinator.current = nil
            }
            if let monitor = eventMonitor {
                NSEvent.removeMonitor(monitor)
            }
            if let monitor = mouseDownMonitor {
                NSEvent.removeMonitor(monitor)
            }
            fullScreenChromeTimer?.cancel()
        }

        private var usesLegacyReaderCapsuleMaterial: Bool {
            if #available(macOS 26.0, *) {
                false
            } else {
                true
            }
        }

        fileprivate func readerCapsuleRootView(_ rootView: AnyView) -> AnyView {
            guard usesLegacyReaderCapsuleMaterial else { return rootView }
            return AnyView(
                rootView.environment(\.readerCapsuleMaterialHostedByAppKit, true)
            )
        }

        /// 胶囊从隐藏变为可见时的过渡处理。
        ///
        /// 杂志/视觉时间线里胶囊位置由 `centerVisualToolbar` 的对齐约束决定，收敛需要几帧；
        /// 若直接显示，会先出现在弹性占位处、再跳到对齐位置（“往右跳动一下”）。
        /// 因此先透明落位、等居中收敛后再一次性显示出来。
        fileprivate func handleReaderCapsuleBecameVisible(requiresVisualCentering: Bool) {
            guard requiresVisualCentering else {
                pendingCapsuleReveal = false
                setReaderCapsuleAlpha(1)
                return
            }
            pendingCapsuleReveal = true
            setReaderCapsuleAlpha(0)
            scheduleRevealFallback()
            scheduleVisualToolbarCenter()
        }

        fileprivate func resetReaderCapsuleReveal() {
            pendingCapsuleReveal = false
            setReaderCapsuleAlpha(1)
        }

        private func setReaderCapsuleAlpha(_ alpha: CGFloat) {
            readerCapsuleHost?.alphaValue = alpha
            readerCapsuleMaterialContainer?.alphaValue = alpha
        }

        private func revealReaderCapsuleIfNeeded() {
            if pendingCapsuleReveal {
                pendingCapsuleReveal = false
                setReaderCapsuleAlpha(1)
            }
            if pendingTitleReveal {
                pendingTitleReveal = false
                titleLabel?.alphaValue = 1
            }
        }

        /// 视觉/杂志时间线的对齐上下文（浏览/阅读、是否显示标题）变化时，先把待对齐的
        /// 标题隐藏，等 `scheduleVisualToolbarCenter` 收敛后再显示，避免“先出现在旧位置、
        /// 再跳到对齐位置”。仅在视觉时间线调用。
        private func hideVisualAlignmentTargetIfNeeded() {
            let key = "\(actions.usesMagazineTimeline)-\(actions.isTimelineBrowsing)-\(actions.showsEntryListTitle)"
            guard key != lastVisualAlignmentKey else { return }
            lastVisualAlignmentKey = key
            guard actions.isTimelineBrowsing || actions.showsEntryListTitle,
                  let titleLabel, titleLabel.alphaValue != 0 else { return }
            pendingTitleReveal = true
            titleLabel.alphaValue = 0
            scheduleRevealFallback()
        }

        /// 兜底：居中收敛任务可能被高频更新反复打断，这里保证对齐项最终一定显示。
        private func scheduleRevealFallback() {
            revealFallbackTask?.cancel()
            revealFallbackTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard let self, !Task.isCancelled else { return }
                self.revealReaderCapsuleIfNeeded()
            }
        }

        fileprivate func readerCapsuleHeight(for contentHeight: CGFloat) -> CGFloat {
            usesLegacyReaderCapsuleMaterial ? max(36, contentHeight + 8) : max(28, contentHeight)
        }

        /// 按宿主视图当前 fittingSize 落位胶囊尺寸。rootView 刚赋值当帧量到的可能是
        /// 旧内容，因此这里允许用粗估宽度先落位，由 `scheduleReaderCapsuleSizeSync`
        /// 在下一帧用真实内容修正。
        fileprivate func applyReaderCapsuleSize(from host: NSHostingView<AnyView>) {
            guard !host.isHidden else { return }
            // 容器被工具栏固定宽度约束，宿主 fittingSize 会被当前宽度钳制；
            // intrinsicContentSize 反映 SwiftUI 内容理想尺寸，不受容器约束影响。
            let intrinsic = host.intrinsicContentSize
            // fittingSize 会同步跑一遍布局。只有宿主还拿不到理想尺寸时才需要它。
            let fitting = intrinsic.width > 0 && intrinsic.height > 0 ? .zero : host.fittingSize
            let width = intrinsic.width > 0 ? intrinsic.width : (fitting.width > 0 ? fitting.width : 140)
            let contentHeight = intrinsic.height > 0 ? intrinsic.height : fitting.height
            let height = readerCapsuleHeight(for: contentHeight)
            let sizingView = readerCapsuleMaterialContainer ?? host
            let frame = NSRect(x: 0, y: 0, width: width, height: height)
            if sizingView.frame != frame { sizingView.frame = frame }
            if abs((readerCapsuleWidthConstraint?.constant ?? 0) - width) > 0.5 {
                readerCapsuleWidthConstraint?.constant = width
            }
            if abs((readerCapsuleHeightConstraint?.constant ?? 0) - height) > 0.5 {
                readerCapsuleHeightConstraint?.constant = height
            }
        }

        /// 下一帧按真实 SwiftUI 内容重新测量并刷新约束，修正“当帧量到旧尺寸”
        /// 导致的胶囊裁切（例如新增工具栏图标后宽度不足）。
        fileprivate func scheduleReaderCapsuleSizeSync() {
            readerCapsuleSizeGeneration &+= 1
            let generation = readerCapsuleSizeGeneration
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self,
                          self.readerCapsuleSizeGeneration == generation,
                          self.actions.showsReaderCapsule,
                          let host = self.readerCapsuleHost,
                          !host.isHidden else { return }
                    self.applyReaderCapsuleSize(from: host)
                    self.scheduleVisualToolbarCenter()
                }
            }
        }

        private func timelineBackRootView() -> AnyView {
            AnyView(TimelineReturnGlassButton(
                label: I18N.localized("返回浏览"),
                color: Color(nsColor: chromeInkColor),
                action: { [weak self] in self?.actions.onReturnToTimeline() }
            ))
        }

        @MainActor
        func currentReaderWebView() -> WKWebView? {
            guard let splitVC = splitViewController, splitVC.splitViewItems.count >= 3 else { return nil }
            let detailView = splitVC.splitViewItems[2].viewController.view
            func findWKWebView(in view: NSView) -> WKWebView? {
                if let webView = view as? WKWebView { return webView }
                for subview in view.subviews {
                    if let found = findWKWebView(in: subview) { return found }
                }
                return nil
            }
            return findWKWebView(in: detailView)
        }

        @MainActor
        private func notifySwipeGestureEnded() {
            guard let webView = currentReaderWebView() else { return }
            webView.evaluateJavaScript("window.paperRssTOCRail?.finishSwipe?.()", completionHandler: nil)
        }

        @MainActor
        private func notifySwipeGestureCancelled() {
            guard let webView = currentReaderWebView() else { return }
            webView.evaluateJavaScript("window.paperRssTOCRail?.resetSwipe?.(true)", completionHandler: nil)
        }

        private func setupLocalKeyMonitor() {
            guard eventMonitor == nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .swipe, .otherMouseUp, .scrollWheel]) { [weak self] event in
                guard let self = self, self.isReaderActive,
                      event.window === self.splitViewController?.view.window else { return event }

                // 系统三指轻扫手势：在阅读界面向右轻扫返回上一级（杂志排版）
                if event.type == .swipe {
                    if event.deltaX > 0 {
                        let handled = MainActor.assumeIsolated { () -> Bool in
                            guard self.activeColumnIndex == 2 && self.actions.showsTimelineReturn else { return false }
                            self.actions.onReturnToTimeline()
                            return true
                        }
                        if handled { return nil }
                    }
                    return event
                }

                // 鼠标后退侧键 (buttonNumber == 3)：如同浏览器返回上一级
                if event.type == .otherMouseUp {
                    if event.buttonNumber == 3 {
                        let handled = MainActor.assumeIsolated { () -> Bool in
                            guard self.activeColumnIndex == 2 && self.actions.showsTimelineReturn else { return false }
                            self.actions.onReturnToTimeline()
                            return true
                        }
                        if handled { return nil }
                    }
                    return event
                }

                // 触控板两指平滑右滑手势（如同浏览器两指右滑返回）：
                // 永远放行滚动事件给 WebKit，让左侧返回箭头 100% 同步跟手平移；
                // 仅在手指物理离开触控板 (event.phase.contains(.ended)) 瞬间，松手即刻返回！
                if event.type == .scrollWheel {
                    let canSwipeReturn = MainActor.assumeIsolated { () -> Bool in
                        self.actions.showsTimelineReturn
                    }

                    if canSwipeReturn && event.hasPreciseScrollingDeltas {
                        let phase = event.phase

                        if phase.contains(.began) {
                            self.swipeReturnTracking = true
                            self.swipeReturnDistance = 0
                            self.swipeReturnDirectionLocked = false
                            self.swipeReturnIsVertical = false
                            self.swipeReturnTotalDeltaX = 0
                            self.swipeReturnTotalDeltaY = 0
                        } else if self.swipeReturnTracking {
                            if phase.contains(.changed) {
                                let dx = event.scrollingDeltaX
                                let dy = event.scrollingDeltaY
                                self.swipeReturnTotalDeltaX += dx
                                self.swipeReturnTotalDeltaY += dy

                                if !self.swipeReturnDirectionLocked {
                                    let absX = abs(self.swipeReturnTotalDeltaX)
                                    let absY = abs(self.swipeReturnTotalDeltaY)
                                    if absX >= 6 || absY >= 6 {
                                        self.swipeReturnDirectionLocked = true
                                        if absY >= absX * 0.8 {
                                            self.swipeReturnIsVertical = true
                                            self.swipeReturnTracking = false
                                        }
                                    }
                                } else if !self.swipeReturnIsVertical {
                                    let step = dx
                                    self.swipeReturnDistance = max(0, self.swipeReturnDistance + step)
                                }
                            } else if phase.contains(.ended) {
                                // 手指物理脱离触控板：松手瞬间立即结算返回！
                                let shouldReturn = self.swipeReturnDirectionLocked && !self.swipeReturnIsVertical && self.swipeReturnDistance >= 54
                                self.swipeReturnTracking = false
                                self.swipeReturnDistance = 0

                                MainActor.assumeIsolated {
                                    if shouldReturn {
                                        self.actions.onReturnToTimeline()
                                        self.notifySwipeGestureCancelled()
                                    } else {
                                        self.notifySwipeGestureCancelled()
                                    }
                                }
                            } else if phase.contains(.cancelled) {
                                self.swipeReturnTracking = false
                                self.swipeReturnDistance = 0
                                MainActor.assumeIsolated {
                                    self.notifySwipeGestureCancelled()
                                }
                            }
                        }
                    }

                    return event
                }

                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

                // 浏览器标准快捷键：Cmd + [ (keyCode 33) 或 Cmd + LeftArrow (keyCode 123) 返回上一级
                if flags.contains(.command) && (event.keyCode == 33 || event.keyCode == 123) {
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        guard self.activeColumnIndex == 2 && self.actions.showsTimelineReturn else { return false }
                        self.actions.onReturnToTimeline()
                        return true
                    }
                    if handled { return nil }
                }


                // ESC 键 (keyCode 53)：处于禅模式时按下 ESC 键退出禅模式
                if event.keyCode == 53 && flags.isEmpty {
                    if MainActor.assumeIsolated({ self.actions.isZenMode }) {
                        MainActor.assumeIsolated {
                            self.actions.onToggleZenMode()
                        }
                        return nil
                    }
                }
                if flags.contains(.command) && !flags.contains(.control) && !flags.contains(.option) {
                    let chars = event.charactersIgnoringModifiers ?? ""
                    if chars == "=" || chars == "+" || event.keyCode == 24 || event.keyCode == 69 {
                        MainActor.assumeIsolated {
                            self.actions.onIncreaseFontSize()
                        }
                        return nil
                    }
                    if chars == "-" || chars == "_" || event.keyCode == 27 || event.keyCode == 78 {
                        MainActor.assumeIsolated {
                            self.actions.onDecreaseFontSize()
                        }
                        return nil
                    }
                    if chars == "0" || event.keyCode == 29 || event.keyCode == 82 {
                        MainActor.assumeIsolated {
                            self.actions.onResetFontSize()
                        }
                        return nil
                    }
                }

                if MainActor.assumeIsolated({ self.consumeTimelineKey(event, flags: flags) }) {
                    return nil
                }
                if MainActor.assumeIsolated({ self.consumeReaderShortcut(event) }) {
                    return nil
                }
                
                // 左/右方向键 (keyCode 123 左, 124 右)。
                // 注意：macOS 方向键事件自带 .numericPad（箭头属小键盘区），可能还带 .function，
                // 不能以 flags.isEmpty 判断"无修饰键"，否则左右键永远进不来。
                let navDisallowed: NSEvent.ModifierFlags = [.shift, .control, .option, .command]
                if (event.keyCode == 123 || event.keyCode == 124)
                    && flags.intersection(navDisallowed).isEmpty {
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        guard let splitVC = self.splitViewController,
                              splitVC.splitViewItems.count >= 3,
                              let window = splitVC.view.window,
                              (event.window ?? NSApp.keyWindow) === window,
                              window.attachedSheet == nil,
                              NSApp.modalWindow == nil else {
                        return false
                    }

                        if let firstResponder = window.firstResponder as? NSView,
                           firstResponder is NSTextView || firstResponder is NSTextField {
                            return false
                        }

                        if event.keyCode == 123 && self.activeColumnIndex == 2 && self.actions.showsTimelineReturn {
                            self.actions.onReturnToTimeline()
                            return true
                        }
                        let direction = event.keyCode == 124 ? 1 : -1
                        guard let next = self.nextVisibleColumnIndex(
                            from: self.activeColumnIndex,
                            direction: direction,
                            in: splitVC
                        ) else { return true } // 边缘或单可见栏：消费为 no-op

                        self.setActiveColumn(next)
                        return true
                    }
                    if handled { return nil }
                    return event
                }

                // 向下阅读键（默认 Space，可自定义）：由绑定表决定，不再硬编码键码。
                guard let scrollCombo = ReaderShortcutCombo(event: event),
                      ReaderShortcutSettings.shared.bindings[.scrollDown].combo == scrollCombo,
                      !event.isARepeat else {
                    return event
                }
                guard let window = event.window ?? NSApp.keyWindow,
                      let firstResponder = window.firstResponder as? NSView else {
                    return event
                }
                guard let splitVC = self.splitViewController, splitVC.splitViewItems.count >= 2 else {
                    return event
                }
                if firstResponder is NSTextView || firstResponder is NSTextField {
                    return event
                }
                let contentVCView = splitVC.splitViewItems[1].viewController.view
                let detailVCView = splitVC.splitViewItems.count >= 3 ? splitVC.splitViewItems[2].viewController.view : nil

                if firstResponder.isDescendant(of: contentVCView) {
                    MainActor.assumeIsolated {
                        self.setActiveColumn(2, makeFirstResponder: false)
                        self.actions.onFocusAndScrollArticle()
                    }
                    return nil
                }

                if let detailVCView, firstResponder.isDescendant(of: detailVCView) {
                    MainActor.assumeIsolated {
                        self.setActiveColumn(2, makeFirstResponder: false)
                    }
                    @MainActor
                    func findWKWebView(in view: NSView) -> WKWebView? {
                        if let webView = view as? WKWebView { return webView }
                        for subview in view.subviews {
                            if let found = findWKWebView(in: subview) { return found }
                        }
                        return nil
                    }
                    if findWKWebView(in: detailVCView) == nil {
                        MainActor.assumeIsolated {
                            self.actions.onFocusAndScrollArticle()
                        }
                        return nil
                    }
                }

                return event
            }
        }

        @MainActor
        func findFocusTarget(in view: NSView) -> NSView {
            @MainActor
            func findPrimary(in v: NSView) -> NSView? {
                if v is NSTableView || v is NSOutlineView || v is WKWebView {
                    return v
                }
                for subview in v.subviews {
                    if let found = findPrimary(in: subview) { return found }
                }
                return nil
            }
            if let primary = findPrimary(in: view) { return primary }

            @MainActor
            func findAnyAccepting(in v: NSView) -> NSView? {
                if v.acceptsFirstResponder { return v }
                for subview in v.subviews {
                    if let found = findAnyAccepting(in: subview) { return found }
                }
                return nil
            }
            return findAnyAccepting(in: view) ?? view
        }

        /// 设置活动栏：更新状态，必要时把 first responder 移到该栏的焦点目标，
        /// 进入文章列表且无选中时自动选中第一篇。
        @MainActor
        func setActiveColumn(_ index: Int, makeFirstResponder: Bool = true, autoSelect: Bool = true) {
            guard isReaderActive else { return }
            guard let splitVC = splitViewController,
                  splitVC.splitViewItems.indices.contains(index),
                  !splitVC.splitViewItems[index].isCollapsed else { return }
            activeColumnIndex = index
            columnFocusState.activeColumnIndex = index

            if makeFirstResponder, let window = splitVC.view.window ?? NSApp.keyWindow {
                let targetContainer = splitVC.splitViewItems[index].viewController.view
                let targetView = findFocusTarget(in: targetContainer)
                if window.firstResponder !== targetView {
                    window.makeFirstResponder(targetView)
                }
            }

            if index == 1 && autoSelect {
                actions.onSelectFirstEntryIfNeeded()
            }
        }

        /// 从 current 沿 direction（±1）找到下一个未折叠的栏；返回 nil 表示边缘或无可移动栏。
        @MainActor
        private func nextVisibleColumnIndex(
            from current: Int,
            direction: Int,
            in splitVC: NSSplitViewController
        ) -> Int? {
            guard splitVC.splitViewItems.indices.contains(current) else { return nil }
            var i = current + direction
            while splitVC.splitViewItems.indices.contains(i) {
                if !splitVC.splitViewItems[i].isCollapsed {
                    return i
                }
                i += direction
            }
            return nil
        }

        /// 活动栏被折叠（如禅模式）时，吸附到最近的可见栏。
        @MainActor
        func reconcileActiveColumnAfterCollapse() {
            guard let splitVC = splitViewController,
                  splitVC.splitViewItems.indices.contains(activeColumnIndex),
                  splitVC.splitViewItems[activeColumnIndex].isCollapsed else { return }
            for i in (activeColumnIndex + 1)..<splitVC.splitViewItems.count
            where !splitVC.splitViewItems[i].isCollapsed {
                activeColumnIndex = i
                columnFocusState.activeColumnIndex = i
                return
            }
            for i in stride(from: activeColumnIndex - 1, through: 0, by: -1)
            where !splitVC.splitViewItems[i].isCollapsed {
                activeColumnIndex = i
                columnFocusState.activeColumnIndex = i
                return
            }
        }

        private enum ColumnClickOutcome {
            case activate(Int)   // 栏 0/1：激活并 makeFirstResponder
            case trackReader     // 栏 2：仅记录状态，WebKit 自管焦点
            case ignore          // 交互控件 / 不在任何可见栏内
        }

        /// 判断一次点击应如何影响活动栏。themeFrame = window.contentView?.superview，
        /// 与 removeTitlebarBlur 使用同一坐标系。
        @MainActor
        private func columnClickOutcome(at locationInWindow: CGPoint) -> ColumnClickOutcome {
            guard let splitVC = splitViewController,
                  let window = splitVC.view.window ?? NSApp.keyWindow,
                  let themeFrame = window.contentView?.superview else { return .ignore }

            let point = themeFrame.convert(locationInWindow, from: nil)
            guard let topView = themeFrame.hitTest(point) else { return .ignore }

            let columns: [(index: Int, view: NSView)] =
                splitVC.splitViewItems.enumerated().compactMap { i, item in
                    guard !item.isCollapsed else { return nil }
                    return (i, item.viewController.view)
                }

            var v: NSView? = topView
            while let view = v {
                if view is WKWebView { return .trackReader }
                if view is NSScroller || view is NSTextView { return .ignore }
                if view is NSTableView || view is NSOutlineView {
                    // 表格即焦点目标，继续上溯到栏容器
                } else if view is NSControl {
                    return .ignore
                }
                if let col = columns.first(where: { $0.view === view }) {
                    return col.index == 2 ? .trackReader : .activate(col.index)
                }
                v = view.superview
            }
            return .ignore
        }

        /// 判断鼠标点击位置是否处于顶部标题栏/工具栏的空白可拖拽区域。
        /// 确保在排除红绿灯、阅读胶囊、刷新按钮等交互控件后，允许用户在三栏顶部任意空白处按住拖动窗口。
        @MainActor
        private func isTitlebarDraggableArea(at locationInWindow: CGPoint, in window: NSWindow) -> Bool {
            guard !window.styleMask.contains(.fullScreen) else { return false }
            guard window.attachedSheet == nil, NSApp.modalWindow == nil else { return false }

            guard let contentView = window.contentView else { return false }
            let windowHeight = contentView.bounds.height
            let titlebarHeight: CGFloat = contentView.safeAreaInsets.top > 0 ? contentView.safeAreaInsets.top : 52

            guard locationInWindow.y >= (windowHeight - titlebarHeight) && locationInWindow.y <= windowHeight else {
                return false
            }

            // 1. 排除系统红绿灯按钮
            let standardButtons: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
            for buttonType in standardButtons {
                if let button = window.standardWindowButton(buttonType), !button.isHidden {
                    let rectInWindow = button.convert(button.bounds, to: nil)
                    if rectInWindow.contains(locationInWindow) {
                        return false
                    }
                }
            }

            // 2. 排除阅读工具胶囊 (ReaderCapsule)
            if let capsuleHost = readerCapsuleHost, !capsuleHost.isHidden, capsuleHost.window === window {
                let capsuleRect = capsuleHost.convert(capsuleHost.bounds, to: nil)
                if capsuleRect.contains(locationInWindow) {
                    return false
                }
            }

            if let controls = timelineControlsHost, !controls.isHidden, controls.window === window,
               controls.convert(controls.bounds, to: nil).contains(locationInWindow) {
                return false
            }

            if let button = timelineBackButton, !button.isHidden, button.window === window,
               button.convert(button.bounds, to: nil).contains(locationInWindow) {
                return false
            }

            // 3. 排除已知交互按钮
            if let refreshButton, !refreshButton.isHidden, refreshButton.window === window {
                let rect = refreshButton.convert(refreshButton.bounds, to: nil)
                if rect.contains(locationInWindow) {
                    return false
                }
            }
            if let unreadFilterButton, !unreadFilterButton.isHidden, unreadFilterButton.window === window,
               unreadFilterButton.convert(unreadFilterButton.bounds, to: nil).contains(locationInWindow) {
                return false
            }
            if let markAllReadButton, !markAllReadButton.isHidden, markAllReadButton.window === window {
                let rect = markAllReadButton.convert(markAllReadButton.bounds, to: nil)
                if rect.contains(locationInWindow) {
                    return false
                }
            }

            // 4. 排除命中的所有 NSControl、NSTextView、NSScroller 交互控件
            if let themeFrame = contentView.superview {
                let point = themeFrame.convert(locationInWindow, from: nil)
                if let hitView = themeFrame.hitTest(point) {
                    var v: NSView? = hitView
                    while let view = v {
                        if view is NSControl || view is NSTextView || view is NSScroller {
                            return false
                        }
                        v = view.superview
                    }
                }
            }

            return true
        }

        /// 处理双击顶部标题栏的 macOS 系统偏好行为（缩放/最大化或最小化窗口）
        @MainActor
        private func handleTitlebarDoubleClick(on window: NSWindow) {
            let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
            switch action {
            case "Minimize":
                window.miniaturize(nil)
            case "None":
                break
            default:
                window.zoom(nil)
            }
        }

        /// 鼠标点击监控：
        /// 1. 激活栏：点击栏内任意位置 → 该栏 first responder，选中行立即变绿。
        /// 2. 顶部空白拖拽：点击在三栏顶部标题栏/工具栏空白区域时，调用 performWindowDrag 拖动窗口，并支持双击缩放。
        private func setupMouseDownMonitor() {
            guard mouseDownMonitor == nil else { return }
            mouseDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                guard let self = self, self.isReaderActive else { return event }
                guard let window = MainActor.assumeIsolated({ self.splitViewController?.view.window ?? NSApp.keyWindow }),
                      (event.window ?? NSApp.keyWindow) === window,
                      window.attachedSheet == nil,
                      NSApp.modalWindow == nil else { return event }

                let outcome = MainActor.assumeIsolated({ self.columnClickOutcome(at: event.locationInWindow) })
                switch outcome {
                case .activate(let col):
                    DispatchQueue.main.async { [weak self] in
                        MainActor.assumeIsolated { self?.setActiveColumn(col, autoSelect: false) }
                    }
                case .trackReader:
                    DispatchQueue.main.async { [weak self] in
                        MainActor.assumeIsolated { self?.setActiveColumn(2, makeFirstResponder: false) }
                    }
                case .ignore:
                    break
                }

                let isDraggable = MainActor.assumeIsolated({
                    self.isTitlebarDraggableArea(at: event.locationInWindow, in: window)
                })

                if isDraggable {
                    if event.clickCount == 1 {
                        window.performDrag(with: event)
                        return nil
                    } else if event.clickCount == 2 {
                        MainActor.assumeIsolated {
                            self.handleTitlebarDoubleClick(on: window)
                        }
                        return nil
                    }
                }

                return event
            }
        }

        /// A visual timeline retains the native three-column focus contract. Only
        /// its own focused view consumes grid navigation; text editing and WebKit
        /// keep their events, and arrow-key numericPad/function flags are allowed.
        private func consumeTimelineKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
            let disallowed: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
            guard activeColumnIndex == 1,
                  flags.intersection(disallowed).isEmpty,
                  ([UInt16(125), 126, 36, 49, 76].contains(event.keyCode)
                    || (actions.usesMagazineTimeline && [UInt16(53), 116, 121, 123, 124].contains(event.keyCode))),
                  let splitVC = splitViewController, splitVC.splitViewItems.count == 3,
                  let window = splitVC.view.window, (event.window ?? NSApp.keyWindow) === window,
                  window.attachedSheet == nil, NSApp.modalWindow == nil,
                  let responder = window.firstResponder as? NSView,
                  !(responder is NSTextView), !(responder is NSTextField),
                  responder.isDescendant(of: splitVC.splitViewItems[1].viewController.view)
            else { return false }
            if !actions.usesVisualTimeline {
                guard let table = responder as? NSTableView else { return false }
                return Self.moveArticleSelection(in: table, keyCode: event.keyCode, isRepeat: event.isARepeat,
                    reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            }
            actions.onTimelineKey(event.keyCode)
            return true
        }

        static func moveArticleSelection(in table: NSTableView, keyCode: UInt16, isRepeat: Bool = false, reduceMotion: Bool) -> Bool {
            guard keyCode == 125 || keyCode == 126, table.selectedRow >= 0,
                  let scroll = table.enclosingScrollView else { return false }
            let step = keyCode == 125 ? 1 : -1
            let row = table.selectedRow + step
            guard (0..<table.numberOfRows).contains(row) else { return true }
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)

            // Look one article ahead, as NetNewsWire does for next/previous navigation.
            let following = min(max(row + step, 0), table.numberOfRows - 1)
            let visible = scroll.documentVisibleRect
            let selected = table.rect(ofRow: row)
            let next = table.rect(ofRow: following)
            guard !visible.contains(selected) || !visible.intersects(next) else { return true }
            let clip = scroll.contentView
            var bounds = clip.bounds
            bounds.origin.y += floor(next.midY - visible.midY)
            let destination = clip.constrainBoundsRect(bounds)
            if reduceMotion {
                clip.scroll(to: destination.origin)
                scroll.reflectScrolledClipView(clip)
            } else if isRepeat {
                // Keep up with key repeat; a new slow ease-in on every repeat would fall behind.
                clip.animator().bounds = destination
            } else {
                // Give a half-viewport move time to accelerate as well as settle.
                let distance = abs(destination.origin.y - clip.bounds.origin.y)
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = min(0.46, max(0.24, 0.20 + distance / 2100))
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    clip.animator().bounds = destination
                }
            }
            return true
        }

        func syncTimelinePresentation() {
            guard let splitVC = splitViewController, splitVC.splitViewItems.count == 3 else { return }
            let sidebar = splitVC.splitViewItems[0]
            let content = splitVC.splitViewItems[1]
            let detail = splitVC.splitViewItems[2]
            let hideList = actions.isZenMode || (actions.usesVisualTimeline && !actions.isTimelineBrowsing)
            let hideReader = actions.usesVisualTimeline && actions.isTimelineBrowsing && !actions.isZenMode
            let wasListHidden = content.isCollapsed
            let wasReaderHidden = detail.isCollapsed
            if !wasListHidden && !wasReaderHidden && (hideList || hideReader) {
                let width = content.viewController.view.frame.width
                if width >= content.minimumThickness { readingListWidth = width }
            }

            let entering = actions.usesMagazineTimeline && hideList && wasReaderHidden
            let returning = actions.usesMagazineTimeline && hideReader && wasListHidden
            if entering || returning {
                // 路由切换不在主线程截取整页；反向操作立即结束上一次淡入。
                for item in [content, detail] {
                    item.viewController.view.layer?.removeAnimation(forKey: "magazine.route")
                }
            }

            // Expand the destination before collapsing the source. This avoids
            // an all-collapsed intermediate split and retains the live WKWebView.
            if !hideList && content.isCollapsed { content.isCollapsed = false }
            if !hideReader && detail.isCollapsed { detail.isCollapsed = false }
            if actions.isZenMode {
                if sidebarCollapsedBeforeZen == nil { sidebarCollapsedBeforeZen = sidebar.isCollapsed }
                if !sidebar.isCollapsed { sidebar.isCollapsed = true }
            } else if let collapsed = sidebarCollapsedBeforeZen {
                sidebarCollapsedBeforeZen = nil
                if sidebar.isCollapsed != collapsed { sidebar.isCollapsed = collapsed }
            }
            if hideList && !content.isCollapsed { content.isCollapsed = true }
            if hideReader && !detail.isCollapsed { detail.isCollapsed = true }

            if !hideList && !hideReader && (wasListHidden || wasReaderHidden), let readingListWidth {
                splitVC.view.layoutSubtreeIfNeeded()
                let leading = sidebar.isCollapsed ? 0 : sidebar.viewController.view.frame.width + splitVC.splitView.dividerThickness
                let available = splitVC.splitView.bounds.width - leading - detail.minimumThickness - splitVC.splitView.dividerThickness
                let width = min(max(280, readingListWidth), max(280, available))
                splitVC.splitView.setPosition(leading + width, ofDividerAt: 1)
            }
            if (entering || returning), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let destination = (entering ? detail : content).viewController.view
                destination.wantsLayer = true
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.85
                fade.toValue = 1
                fade.duration = 0.10
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                destination.layer?.add(fade, forKey: "magazine.route")
            }
            let previousColumn = activeColumnIndex
            reconcileActiveColumnAfterCollapse()
            if previousColumn != activeColumnIndex {
                setActiveColumn(activeColumnIndex, autoSelect: false)
            }
        }

        /// A single order for each route prevents a restored divider from being
        /// inserted between the reader's leading spring and its capsule.
        func toolbarItemOrder(sidebarCollapsed: Bool) -> [NSToolbarItem.Identifier] {
            let readerRegion: [NSToolbarItem.Identifier] = [
                .paperTimelineBack, .flexibleSpace, .paperReaderCapsule, .flexibleSpace, .paperTimelineControls
            ]
            if actions.isZenMode {
                // 禅模式只保留阅读胶囊。macOS 15+ 有中心项 API：胶囊是唯一项，
                // 位置不再受其它控件进出导致的弹性空白重分配影响
                // （否则进入禅模式瞬间胶囊会平移约半个控件宽度）。
                // 旧系统没有中心项 API，仍用对称弹性空白居中。
                if #available(macOS 15.0, *) {
                    return [.paperReaderCapsule]
                }
                return [.flexibleSpace, .paperReaderCapsule, .flexibleSpace]
            }
            var result: [NSToolbarItem.Identifier] = [.toggleSidebar, .paperRefresh, .paperAddMenu]
            if !sidebarCollapsed { result.append(.paperSidebarTracker) }
            if actions.usesMagazineTimeline {
                if actions.isTimelineBrowsing {
                    if actions.showsUnreadFilter { result.append(.paperUnreadFilter) }
                    result.append(.paperMarkAllRead)
                }
                result += [.flexibleSpace, .paperVisualLeadingSpace]
                if actions.isTimelineBrowsing { result.append(.paperEntryListTitle) }
                result += [.paperReaderCapsule, .paperVisualTrailingSpace, .flexibleSpace, .paperTimelineControls]
                return result
            }
            if actions.usesVisualTimeline {
                // One pair of springs surrounds the whole central cluster.
                // Previously the invisible reader capsule added a third spring,
                // pulling unread/mark-all toward the first third of the canvas.
                if !sidebarCollapsed, actions.showsEntryListTitle { result.append(.paperEntryListTitle) }
                result += [.flexibleSpace, .paperVisualLeadingSpace]
                if actions.showsTimelineReturn {
                    result += [.paperTimelineBack, .space]
                } else if actions.isTimelineBrowsing {
                    if actions.showsUnreadFilter { result.append(.paperUnreadFilter) }
                    result.append(.paperMarkAllRead)
                }
                result += [.paperReaderCapsule, .paperVisualTrailingSpace, .flexibleSpace, .paperTimelineControls]
                return result
            }
            if !sidebarCollapsed { result += [.paperEntryListTitle, .flexibleSpace] }
            result += sidebarCollapsed
                ? [actions.showsUnreadFilter ? .paperUnreadFilter : .paperMarkAllRead]
                : (actions.showsUnreadFilter ? [.paperUnreadFilter, .paperMarkAllRead] : [.paperMarkAllRead])
            result.append(.paperTimelineTracker)
            return result + readerRegion
        }

        /// Reconcile only structural items. The reader capsule and the view
        /// switcher (including an open popover) retain their original instances.
        func reconcileToolbarItems(in toolbar: NSToolbar, identifiers: [NSToolbarItem.Identifier]) {
            guard toolbar.items.map(\.itemIdentifier) != identifiers else { return }
            let retained: Set<NSToolbarItem.Identifier> = [.paperReaderCapsule, .paperTimelineControls]
            for index in toolbar.items.indices.reversed() where !retained.contains(toolbar.items[index].itemIdentifier) {
                toolbar.removeItem(at: index)
            }
            for (index, identifier) in identifiers.enumerated() {
                if !retained.contains(identifier) || !toolbar.items.contains(where: { $0.itemIdentifier == identifier }) {
                    toolbar.insertItem(withItemIdentifier: identifier, at: min(index, toolbar.items.count))
                }
            }
        }

        func syncTimelineToolbarStructure() {
            guard isReaderActive, let splitVC = splitViewController,
                  let toolbar = splitVC.view.window?.toolbar else { return }
            reconcileToolbarItems(in: toolbar, identifiers: toolbarItemOrder(
                sidebarCollapsed: splitVC.splitViewItems.first?.isCollapsed ?? false))
            timelineBackButton?.isHidden = !actions.showsTimelineReturn
            scheduleVisualToolbarCenter()
        }

        /// 用窗口坐标对齐阅读区；返回按钮不计入文章工具的视觉中心。
        func scheduleVisualToolbarCenter() {
            visualCenterTask?.cancel()
            guard actions.usesVisualTimeline, !actions.isZenMode else {
                revealReaderCapsuleIfNeeded()
                return
            }
            hideVisualAlignmentTargetIfNeeded()
            visualCenterTask = Task { @MainActor [weak self] in
                for _ in 0..<3 {
                    await Task.yield()
                    guard !Task.isCancelled, let self else { return }
                    self.centerVisualToolbar()
                }
                self?.revealReaderCapsuleIfNeeded()
            }
        }

        private func centerVisualToolbar() {
            guard let split = splitViewController, let window = split.view.window,
                  let toolbar = window.toolbar, split.splitViewItems.count >= 3,
                  let leading = visualLeadingWidth, let trailing = visualTrailingWidth else { return }
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            let region = split.splitViewItems[actions.isTimelineBrowsing ? 1 : 2].viewController.view
            let target = region.convert(region.bounds, to: nil).midX
            let identifiers: Set<NSToolbarItem.Identifier> = actions.isTimelineBrowsing
                ? (actions.usesMagazineTimeline ? [.paperEntryListTitle] : [.paperUnreadFilter, .paperMarkAllRead])
                : [.paperReaderCapsule]
            let frames = toolbar.items.filter { identifiers.contains($0.itemIdentifier) }.compactMap { item -> CGRect? in
                guard let view = item.view, !view.isHidden, view.window != nil else { return nil }
                return view.convert(view.bounds, to: nil)
            }
            guard let first = frames.first else { return }
            let actual = frames.dropFirst().reduce(first) { $0.union($1) }.midX
            let correction = trailing.constant - leading.constant + 2 * (actual - target)
            let bound = max(0, region.bounds.width - (frames.last?.maxX ?? first.maxX) + first.minX - 100)
            let nextLeading = min(max(1, bound), max(1, -correction))
            let nextTrailing = min(max(1, bound), max(1, correction))
            if abs(leading.constant - nextLeading) > 0.5 { leading.constant = nextLeading }
            if abs(trailing.constant - nextTrailing) > 0.5 { trailing.constant = nextTrailing }
        }

        private func consumeReaderShortcut(_ event: NSEvent) -> Bool {
            guard actions.showsReaderCapsule,
                  let splitVC = splitViewController,
                  let mainWindow = splitVC.view.window,
                  (event.window ?? NSApp.keyWindow) === mainWindow,
                  mainWindow.attachedSheet == nil,
                  NSApp.modalWindow == nil,
                  let firstResponder = mainWindow.firstResponder as? NSView else {
                return false
            }

            // 组合键与绑定表精确比对；scrollDown 由下方专用分支处理，
            // 保留「列表/正文焦点不同时滚动还是切篇」的既有语义。
            guard !event.isARepeat,
                  let combo = ReaderShortcutCombo(event: event),
                  let action = ReaderShortcutPolicy.action(
                      for: combo,
                      bindings: ReaderShortcutSettings.shared.bindings
                  ),
                  action != .scrollDown,
                  !ReaderShortcutReservedCatalog.shared.isReserved(combo) else {
                return false
            }

            // WebKit owns its editable descendants, selections and transient
            // selection assistant UI. Its injected key handler performs the
            // synchronous DOM checks and posts the same action only when safe.
            var ancestor: NSView? = firstResponder
            while let view = ancestor {
                if view is WKWebView { return false }
                ancestor = view.superview
            }

            if firstResponder is NSTextView || firstResponder is NSTextField {
                return false
            }

            actions.onReaderShortcut(action)
            return true
        }

        /// 在窗口上配置 NSToolbar，复刻 NetNewsWire 的布局方式
        func configureToolbar(on window: NSWindow, splitView: NSSplitView) {
            window.styleMask.insert(.fullSizeContentView)
            window.toolbarStyle = .unified

            let toolbar = NSToolbar(identifier: "PaperRssMainToolbar")
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            window.toolbar = toolbar
            window.titleVisibility = .hidden
            
            reconcileWindowChrome(for: window)
            DispatchQueue.main.async { [weak self, weak window] in
                if let window {
                    MainActor.assumeIsolated {
                        self?.reconcileWindowChrome(for: window)
                    }
                }
            }

            let center = NotificationCenter.default
            // 事件驱动重同步：全屏进出 + 遮挡状态变化（覆盖切换 Space、睡眠唤醒、
            // 折叠侧边栏时系统重建全屏辅助窗口的场景）。
            // 注意：不要监听 didUpdateNotification 等高频通知并在其中遍历视图树——
            // 全屏期间这些通知每帧触发，会造成滚动卡顿。
            let chromeNotifications: [Notification.Name] = [
                NSWindow.willEnterFullScreenNotification,
                NSWindow.didEnterFullScreenNotification,
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.willExitFullScreenNotification,
                NSWindow.didExitFullScreenNotification
            ]
            for name in chromeNotifications {
                center.addObserver(
                    forName: name,
                    object: window,
                    queue: .main
                ) { [weak self, weak window] note in
                    guard let window = window else { return }
                    let name = note.name
                    MainActor.assumeIsolated {
                        switch name {
                        case NSWindow.willEnterFullScreenNotification:
                            self?.beginFullScreenChromeTracking(for: window)
                        case NSWindow.didExitFullScreenNotification, NSWindow.willExitFullScreenNotification:
                            self?.stopFullScreenChromeTracking()
                            self?.removePaperOverlays(around: window)
                            self?.syncMainWindowTitlebarBackground(for: window)
                        default:
                            self?.scheduleFullScreenChromeSync(for: window)
                        }
                    }
                }
            }
            center.addObserver(
                forName: NSSplitView.didResizeSubviewsNotification,
                object: splitView,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateTitleWidthLimit()
                    self?.scheduleVisualToolbarCenter()
                }
            }

            toolbarConfigured = true
        }

        /// 进入全屏动画一开始就开启高频（8ms）有界监听，抢在辅助窗口首个白色
        /// 绘制帧之前插入背板。背板一旦就位立即停止；最多持续 ~1.2s 兜底。
        private func beginFullScreenChromeTracking(for window: NSWindow) {
            reconcileWindowChrome(for: window)
            fullScreenChromeTimer?.cancel()
            var remaining = 150
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now(), repeating: .milliseconds(8))
            timer.setEventHandler { [weak self, weak window] in
                guard let self, let window else {
                    timer.cancel()
                    return
                }
                if self.companionOverlayInstalled(around: window) {
                    timer.cancel()
                    self.fullScreenChromeTimer = nil
                    return
                }
                MainActor.assumeIsolated {
                    self.reconcileWindowChrome(for: window)
                }
                remaining -= 1
                if remaining <= 0 {
                    timer.cancel()
                    self.fullScreenChromeTimer = nil
                }
            }
            timer.resume()
            fullScreenChromeTimer = timer
        }

        private func stopFullScreenChromeTracking() {
            fullScreenChromeTimer?.cancel()
            fullScreenChromeTimer = nil
        }

        /// 任一辅助窗口的标题栏容器内已插入背板即视为就位。
        private func companionOverlayInstalled(around mainWindow: NSWindow) -> Bool {
            for companion in fullScreenCompanionWindows(of: mainWindow) {
                guard let contentView = companion.contentView else { continue }
                var themeFrame: NSView = contentView
                while let superview = themeFrame.superview { themeFrame = superview }
                guard let container = firstDescendant(of: themeFrame, className: "NSTitlebarContainerView") else { continue }
                if container.subviews.contains(where: { $0 is PaperChromeBackdropView }) { return true }
            }
            return false
        }

        /// 全屏工具栏辅助窗口由 AppKit 异步创建，且会被系统随时重建
        /// （见 Ghostty #9600 分析）。这里用「即时同步 + 进入全屏后有限次延迟补偿」
        /// 覆盖重建时机。退出全屏时清理背板防止残留。
        private func scheduleFullScreenChromeSync(for window: NSWindow) {
            reconcileWindowChrome(for: window)
            if isReaderActive && window.styleMask.contains(.fullScreen) {
                // 密集的早期补偿，配合 viewDidLayout 钩子把背板在首个白条帧前就位
                for delay in [0.05, 0.15, 0.35, 0.6] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak window] in
                        guard let window else { return }
                        MainActor.assumeIsolated {
                            self?.reconcileWindowChrome(for: window)
                        }
                    }
                }
            } else {
                removePaperOverlays(around: window)
                syncMainWindowTitlebarBackground(for: window)
            }
        }

        /// 进入/处于全屏期间的分割视图布局会持续触发，正是辅助窗口被创建并布局的
        /// 第一时间。在这里做“只针对辅助窗口”的轻量同步（不碰主窗口），让背板在
        /// 白条首个绘制帧之前就位，消除闪现。窗口模式下此钩子直接返回，零开销。
        func layoutDidChange(for window: NSWindow) {
            guard window.styleMask.contains(.fullScreen) else { return }
            hideMainWindowTitlebarBackground(window)
            for companion in fullScreenCompanionWindows(of: window) {
                neutralizeFullScreenCompanion(companion)
            }
        }

        /// 主窗口标题栏 chrome（透明、纸张底色）+ 中和全屏辅助窗口的白条背景。
        /// 进入全屏时额外隐藏主窗口自身的 NSTitlebarBackgroundView，消除进入动画
        /// 初始瞬间（辅助窗口尚未覆盖时）露出的白色条带。
        fileprivate func reconcileWindowChrome(for window: NSWindow) {
            applyMainWindowChrome(window)
            // macOS 14 会在进入原生全屏时把 NSToolbar.visible 重置为 false，
            // 但仍保留 AX toolbar item。显式恢复可见性，避免出现“元素还在、
            // 画面却没有工具栏”的状态；仅作用于全屏过渡，不改变窗口态用户设置。
            if window.styleMask.contains(.fullScreen) {
                window.toolbar?.isVisible = true
            }
            syncMainWindowTitlebarBackground(for: window)
            for companion in fullScreenCompanionWindows(of: window) {
                neutralizeFullScreenCompanion(companion)
            }
        }

        /// 主窗口自身的标题栏容器定位：contentView 上溯到 themeFrame，再找标题栏容器。
        private func titlebarContainer(in window: NSWindow) -> NSView? {
            guard let contentView = window.contentView else { return nil }
            var themeFrame: NSView = contentView
            while let superview = themeFrame.superview { themeFrame = superview }
            return firstDescendant(of: themeFrame, className: "NSTitlebarContainerView")
        }

        /// 只切换主窗口标题栏背景这一棵叶子视图的显隐。
        /// NSTitlebarBackgroundView 纯背景、不含任何按钮；隐藏它让纸张色窗口底色透出，
        /// 消除进入全屏瞬间的白色闪现。绝不触碰工具栏按钮宿主或其它视图，
        /// 因此不会造成此前“工具栏消失”的回归。
        private func hideMainWindowTitlebarBackground(_ window: NSWindow) {
            guard let container = titlebarContainer(in: window) else { return }
            firstDescendant(of: container, className: "NSTitlebarBackgroundView")?.isHidden = true
        }

        private func restoreMainWindowTitlebarBackground(_ window: NSWindow) {
            guard let container = titlebarContainer(in: window) else { return }
            firstDescendant(of: container, className: "NSTitlebarBackgroundView")?.isHidden = false
        }

        /// 全屏始终隐藏系统白色背景；窗口态仅在 macOS 14–25 隐藏纯背景叶子，
        /// 让 Paper 窗口底色透出。macOS 26+ 恢复背景叶子，由逐控件玻璃路径处理。
        private func syncMainWindowTitlebarBackground(for window: NSWindow) {
            if window.styleMask.contains(.fullScreen) {
                // 全屏时 AppKit 可能把工具栏按钮和 NSTitlebarBackgroundView
                // 放在同一棵视图树；隐藏该节点会留下 AX toolbar item，却让
                // 实际按钮全部不可见。全屏保留系统标题栏背景，由辅助窗口
                // 的 PaperChromeBackdropView 负责覆盖白色底即可。
                restoreMainWindowTitlebarBackground(window)
            } else if #available(macOS 26.0, *) {
                restoreMainWindowTitlebarBackground(window)
            } else {
                hideMainWindowTitlebarBackground(window)
            }
        }

        private func applyMainWindowChrome(_ window: NSWindow) {
            // 工具栏属于中间栏/阅读区的视觉 chrome。Geek 主题即使在“浅色模式”
            // 下仍然使用深色阅读表面，因此这里必须跟随实际 palette，而不能只看
            // AppTheme，否则 NSToolbar 的 labelColor 会以黑色压在深色背景上。
            // 即使赋相同外观，AppKit 也会通知三栏的所有宿主重算环境和布局。
            if window.appearance?.name != chromeAppearance?.name {
                window.appearance = chromeAppearance
            }
            if #available(macOS 26.0, *) {
                applyLiquidGlassWindowChrome(window)
            } else {
                applyLegacyPaperNavbarChrome(window)
            }

            // 窗口背景不能保持透明:透明会让 NSSplitView 的分割线矩形
            // (约 1pt 宽,位于列表栏与阅读器栏之间)直接透出窗口背后的内容,
            // 在阅读器左缘形成一条可见缝隙。三个栏目的 PaperSurface 已覆盖
            // 全部内容区域,这里用纸张色填满分割线即可;动态颜色跟随明暗外观切换。
            if window.backgroundColor != chromeBackgroundColor {
                window.backgroundColor = chromeBackgroundColor
            }
            if !window.isOpaque { window.isOpaque = true }
        }

        fileprivate func syncAppearance() {
            guard let window = splitViewController?.view.window else { return }
            syncToolbarAppearance()
            readerCapsuleMaterialContainer?.applyThemeTint(chromeBackgroundColor)
            reconcileWindowChrome(for: window)
        }

        private var chromePalette: ReaderAppearancePalette {
            appearance.palette(for: appearanceMode)
        }

        private var chromeAppearance: NSAppearance? {
            switch chromePalette.colorScheme {
            case .light:
                NSAppearance(named: .aqua)
            case .dark:
                NSAppearance(named: .darkAqua)
            }
        }

        private var chromeInkColor: NSColor {
            NSColor(Color(paperHex: chromePalette.inkHex))
        }

        private func syncToolbarAppearance() {
            titleLabel?.textColor = chromeInkColor
            refreshButton?.contentTintColor = chromeInkColor
            markAllReadButton?.contentTintColor = chromeInkColor
        }

        fileprivate var chromeBackgroundColor: NSColor {
            NSColor(
                Color(
                    paperHex: appearance.backgroundHex(
                        for: appearanceMode,
                        surface: .reader
                    )
                )
            )
        }

        /// Tahoe 及后续系统由 AppKit 为工具栏控件提供 Liquid Glass。
        /// 保留标题栏/工具栏的原生材质（NSVisualEffectView）：它是顶部导航
        /// 唯一能随滚动内容实时模糊的原生来源；隐去后内容会直接穿透，nav 失去毛玻璃观感。
        private func applyLiquidGlassWindowChrome(_ window: NSWindow) {
            if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
            if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
        }

        /// macOS 14–25 没有逐控件 Liquid Glass。顶部 navbar 不使用系统整栏
        /// 灰色材质，改为透出窗口的 Paper 页面色，保持三栏纸张背景连续。
        private func applyLegacyPaperNavbarChrome(_ window: NSWindow) {
            if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
            if window.titlebarSeparatorStyle != .none { window.titlebarSeparatorStyle = .none }
        }

        /// 找出主窗口的全屏工具栏辅助窗口。
        /// 判定链（参照 macterm PR #59 / Ghostty TerminalWindow.titlebarContainer 的成熟做法）：
        /// childWindows → titlebarAccessoryViewControllers 所在窗口 → 遍历 NSApp.windows，
        /// 类名精确匹配 NSToolbarFullScreenWindow，并以 parent/child/同屏/frame 相交校验归属，
        /// 保证多显示器、多全屏窗口时不误伤其他空间的辅助窗口。
        private func fullScreenCompanionWindows(of mainWindow: NSWindow) -> [NSWindow] {
            var candidates: [NSWindow] = []
            if let children = mainWindow.childWindows {
                candidates.append(contentsOf: children)
            }
            for accessory in mainWindow.titlebarAccessoryViewControllers {
                if let accessoryWindow = accessory.view.window {
                    candidates.append(accessoryWindow)
                }
            }
            candidates.append(contentsOf: NSApp.windows)

            var seen = Set<ObjectIdentifier>()
            return candidates.filter { candidate in
                guard candidate !== mainWindow else { return false }
                guard Self.isFullScreenToolbarWindow(candidate) else { return false }
                guard seen.insert(ObjectIdentifier(candidate)).inserted else { return false }
                return isFullScreenCompanion(candidate, of: mainWindow)
            }
        }

        /// 类名匹配：精确名为主，特征匹配（Toolbar + Full）兜底 macOS 版本差异；
        /// 误伤由 isFullScreenCompanion 的 parent/child/同屏/frame 归属校验兜底。
        nonisolated private static func isFullScreenToolbarWindow(_ window: NSWindow) -> Bool {
            let name = String(describing: type(of: window))
            if name == "NSToolbarFullScreenWindow" || name == "NSToolbarFullscreenWindow" {
                return true
            }
            return name.contains("Toolbar") && name.contains("Full")
        }

        private func isFullScreenCompanion(_ candidate: NSWindow, of mainWindow: NSWindow) -> Bool {
            if candidate.parent === mainWindow { return true }
            if mainWindow.childWindows?.contains(where: { $0 === candidate }) == true { return true }
            if let screen = mainWindow.screen, let candidateScreen = candidate.screen {
                return screen === candidateScreen
            }
            if let screen = mainWindow.screen {
                return candidate.frame.intersects(screen.frame)
            }
            if let candidateScreen = candidate.screen {
                return mainWindow.frame.intersects(candidateScreen.frame)
            }
            return candidate.frame.intersects(mainWindow.frame)
        }

        /// 全屏白条只改颜色、不做隐藏（实机验证过的安全策略）：
        /// 1. 辅助窗口底色设为纸张色并声明不透明——覆盖窗口级白底；
        /// 2. 在标题栏容器的白色背景视图之上、按钮宿主之下插入纸张色背板——
        ///    覆盖 NSTitlebarBackgroundView 的白色绘制，且不隐藏、不遮挡任何系统视图；
        /// 3. 仅缺失两个锚点之一时安全跳过：最坏情况白条保留，绝不影响按钮。
        private func neutralizeFullScreenCompanion(_ window: NSWindow) {
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = chromeBackgroundColor
            window.isOpaque = true

            guard let contentView = window.contentView else { return }
            var themeFrame: NSView = contentView
            while let superview = themeFrame.superview { themeFrame = superview }
            guard let container = firstDescendant(of: themeFrame, className: "NSTitlebarContainerView") else { return }
            // 不要递归隐藏辅助窗口中的所有 NSVisualEffectView：macOS 14 的
            // NSToolbarFullScreenWindow 可能把按钮宿主包在材质视图下，递归隐藏
            // 会连同工具栏按钮一起消失。背板放在 NSTitlebarView 下方即可覆盖
            // 白色背景，同时完整保留 AppKit 的 toolbar 内容与命中区域。
            installPaperOverlay(in: container)
        }

        private func installPaperOverlay(in container: NSView) {
            let titlebarView = firstDescendant(of: container, className: "NSTitlebarView")
            let backgroundView = firstDescendant(of: container, className: "NSTitlebarBackgroundView")

            // 已存在：仅在下一次同步时强制维持正确层级（AppKit 动画期间可能重排）
            if let existing = container.subviews.first(where: { $0 is PaperChromeBackdropView }) {
                (existing as? PaperChromeBackdropView)?.backdropColor = chromeBackgroundColor
                if let titlebarView {
                    container.addSubview(existing, positioned: .below, relativeTo: titlebarView)
                } else if let backgroundView {
                    container.addSubview(existing, positioned: .above, relativeTo: backgroundView)
                }
                return
            }

            let overlay = PaperChromeBackdropView(
                frame: container.bounds,
                backdropColor: chromeBackgroundColor
            )
            overlay.autoresizingMask = [.width, .height]

            if let titlebarView {
                // 首选：置于按钮宿主之下（背景视图是更早的兄弟，自然被覆盖）
                container.addSubview(overlay, positioned: .below, relativeTo: titlebarView)
            } else if let backgroundView {
                // 兜底：背景视图之上
                container.addSubview(overlay, positioned: .above, relativeTo: backgroundView)
            } else {
                // 两个锚点都找不到：不插入任何视图，保持现状
                return
            }
        }

        /// 退出全屏后清理背板，防止容器迁移到主窗口时残留。
        private func removePaperOverlays(around mainWindow: NSWindow) {
            var roots: [NSView] = []
            if let contentView = mainWindow.contentView {
                var themeFrame: NSView = contentView
                while let superview = themeFrame.superview { themeFrame = superview }
                roots.append(themeFrame)
            }
            for candidate in NSApp.windows {
                guard let contentView = candidate.contentView else { continue }
                var themeFrame: NSView = contentView
                while let superview = themeFrame.superview { themeFrame = superview }
                roots.append(themeFrame)
            }
            for root in roots {
                removePaperOverlaysRecursively(in: root)
            }
        }

        private func removePaperOverlaysRecursively(in view: NSView) {
            for subview in Array(view.subviews) {
                if subview is PaperChromeBackdropView {
                    subview.removeFromSuperview()
                } else {
                    removePaperOverlaysRecursively(in: subview)
                }
            }
        }

        private func firstDescendant(of view: NSView, className: String) -> NSView? {
            if String(describing: type(of: view)) == className { return view }
            for subview in view.subviews {
                if let found = firstDescendant(of: subview, className: className) {
                    return found
                }
            }
            return nil
        }

        /// 同步刷新按钮的可用状态和图标
        func syncRefreshState() {
            guard let item = refreshItem, let button = refreshButton, let spinner = refreshSpinner else { return }
            
            // 永远保持 enabled 避免 AppKit 对整个 NSToolbarItem 强制应用半透明灰色滤镜
            item.isEnabled = true
            item.autovalidates = false
            
            if actions.isRefreshing {
                // 刷新时：隐藏按钮图标（使用透明空图片保持排版不抖动），显示菊花
                let size = button.image?.size ?? NSSize(width: 16, height: 16)
                button.image = NSImage(size: size)
                spinner.isHidden = false
                spinner.startAnimation(nil)
            } else {
                // 停止时：恢复系统原生刷新图标，隐藏菊花
                spinner.stopAnimation(nil)
                spinner.isHidden = true
                button.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: I18N.localized("刷新"))
            }
        }

        /// SwiftUI 更新时重新写入原生工具栏文案，确保应用内切换语言无需重启。
        func syncLocalizedToolbarText() {
            guard let toolbar = splitViewController?.view.window?.toolbar else { return }

            for item in toolbar.items {
                switch item.itemIdentifier {
                case .paperRefresh:
                    item.label = I18N.localized("刷新")
                    item.paletteLabel = I18N.localized("刷新所有订阅")
                    item.toolTip = I18N.localized("刷新所有订阅")
                    if !actions.isRefreshing {
                        refreshButton?.image = NSImage(
                            systemSymbolName: "arrow.clockwise",
                            accessibilityDescription: I18N.localized("刷新")
                        )
                    }
                case .paperAddMenu:
                    item.label = I18N.localized("添加")
                    item.toolTip = I18N.localized("添加订阅或新建文件夹")
                    if let menuItem = item as? NSMenuToolbarItem {
                        menuItem.image = NSImage(
                            systemSymbolName: "plus",
                            accessibilityDescription: I18N.localized("添加")
                        )
                        menuItem.menu.items.first(where: { $0.action == #selector(doAddFeed) })?.title = I18N.localized("添加订阅")
                        menuItem.menu.items.first(where: { $0.action == #selector(doAddFolder) })?.title = I18N.localized("新建文件夹")
                        menuItem.menu.items.first(where: { $0.action == #selector(doImport) })?.title = I18N.localized("导入 OPML")
                        menuItem.menu.items.first(where: { $0.action == #selector(doExport) })?.title = I18N.localized("导出 OPML")
                    }
                case .paperUnreadFilter:
                    item.label = I18N.localized(actions.unreadOnly ? "显示全部" : "仅显示未读")
                    item.paletteLabel = item.label
                    item.toolTip = item.label
                case .paperMarkAllRead:
                    item.label = I18N.localized("全部已读")
                    item.paletteLabel = I18N.localized("全部标为已读")
                    item.toolTip = I18N.localized("将当前列表全部标为已读")
                    markAllReadButton?.image = listToolbarImage(NSImage(
                        systemSymbolName: "envelope.open",
                        accessibilityDescription: I18N.localized("全部已读")
                    ))
                case .paperTimelineBack:
                    item.label = I18N.localized("返回浏览")
                    timelineBackButton?.toolTip = item.label
                    timelineBackButton?.setAccessibilityLabel(item.label)
                    timelineBackButton?.rootView = timelineBackRootView()
                case .paperTimelineControls:
                    item.label = I18N.localized("切换文章视图")
                    item.paletteLabel = item.label
                case .paperReaderCapsule:
                    item.label = I18N.localized("阅读工具")
                    item.paletteLabel = I18N.localized("阅读工具")
                    // 胶囊不再提供视觉提示，item 级 toolTip 保持为空。
                    item.toolTip = nil
                default:
                    break
                }
            }
        }

        // 原生工具栏会二次缩放 SF Symbol；固定绘制边界，与阅读胶囊的视觉尺寸一致。
        private func listToolbarImage(_ image: NSImage?) -> NSImage? {
            guard let image else { return nil }
            let sizeConfig = NSImage.SymbolConfiguration(
                pointSize: ReaderCapsuleToolbar.symbolPointSize, weight: .medium
            )
            let config = image.symbolConfiguration.applying(sizeConfig)
            let symbol = image.withSymbolConfiguration(config) ?? image
            let side: CGFloat = 18
            let size = symbol.size
            let factor = side / max(1, max(size.width, size.height))
            let rect = NSRect(x: (side - size.width * factor) / 2,
                              y: (side - size.height * factor) / 2,
                              width: size.width * factor, height: size.height * factor)
            let result = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
                symbol.draw(in: rect)
                return true
            }
            result.isTemplate = image.isTemplate
            return result
        }

        private func currentContentColumnWidth() -> CGFloat {
            guard let splitVC = splitViewController,
                  splitVC.splitViewItems.count > 1 else {
                return 280
            }
            let width = splitVC.splitViewItems[1].viewController.view.bounds.width
            return width > 0 ? width : 280
        }

        func updateTitleWidthLimit() {
            guard let constraint = titleMaxWidthConstraint else { return }
            let columnWidth = currentContentColumnWidth()
            let reservedWidth: CGFloat = actions.showsUnreadFilter ? 116 : 76
            let visualTitleWidth = min(180, max(96, columnWidth * 0.32))
            let maxTitleWidth = actions.usesVisualTimeline ? visualTitleWidth : max(40, columnWidth - reservedWidth)
            visualTitleWidthConstraint?.constant = visualTitleWidth
            visualTitleWidthConstraint?.isActive = actions.usesVisualTimeline && actions.showsEntryListTitle
            if constraint.constant != maxTitleWidth {
                constraint.constant = maxTitleWidth
            }
        }

        /// 同步中间栏标题及全部已读按钮状态
        func syncHeaderState() {
            let isSidebarCollapsed = splitViewController?.splitViewItems.first?.isCollapsed ?? false
            let hidesTitle = (isSidebarCollapsed && !actions.usesMagazineTimeline) || !actions.showsEntryListTitle

            syncToolbarAppearance()
            
            if let label = titleLabel {
                label.alignment = actions.usesMagazineTimeline ? .center : .left
                label.isHidden = hidesTitle
                if hidesTitle {
                    label.stringValue = ""
                    label.toolTip = nil
                } else {
                    if label.stringValue != actions.selectionTitle {
                        label.stringValue = actions.selectionTitle
                        label.toolTip = actions.selectionTitle
                        label.invalidateIntrinsicContentSize()
                    }
                }
            }
            updateTitleWidthLimit()
            if #available(macOS 15.0, *) {
                entryListTitleItem?.isHidden = hidesTitle
            }
            syncTimelineToolbarStructure()
            if let button = unreadFilterButton {
                let title = I18N.localized(actions.unreadOnly ? "显示全部" : "仅显示未读")
                let baseImage = NSImage(systemSymbolName: actions.unreadOnly
                    ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle",
                    accessibilityDescription: title)
                button.toolTip = title
                button.setAccessibilityLabel(title)
                button.setAccessibilityValue(actions.unreadOnly ? 1 : 0)
                button.state = actions.unreadOnly ? .on : .off
                let tint = actions.unreadOnly
                    ? NSColor(Color(paperHex: chromePalette.accentHex)) : chromeInkColor
                button.contentTintColor = tint
                if actions.unreadOnly {
                    // 原生工具栏会覆盖模板图像的着色，显式保留主题色。
                    let symbolColors = [chromeBackgroundColor, tint]
                    button.image = baseImage?.withSymbolConfiguration(.init(paletteColors: symbolColors))
                    button.image?.isTemplate = false
                } else {
                    button.image = baseImage
                    button.image?.isTemplate = true
                }
                button.image = listToolbarImage(button.image)
            }
            if let button = markAllReadButton {
                button.isEnabled = actions.hasUnread
            }
        }

        /// Structural removal works on macOS 14 as well as newer systems;
        /// hidden tracking separators must not reserve a phantom list column.
        func syncZenModeState() {
            guard isReaderActive, let toolbar = splitViewController?.view.window?.toolbar else { return }
            // 先应用中心项再到重排 item：避免两趟布局各摆一次位置造成可见跳动。
            toolbar.centeredItemIdentifier = actions.isZenMode ? .paperReaderCapsule : nil
            syncTimelineToolbarStructure()
            for item in toolbar.items {
                var hidden = item.itemIdentifier == .paperReaderCapsule && !actions.showsReaderCapsule
                // 禅模式下视图切换按钮必须让位：连同占位宽度一起收起。
                if item.itemIdentifier == .paperTimelineControls {
                    hidden = actions.isZenMode
                }
                if #available(macOS 15.0, *) { item.isHidden = hidden }
                item.view?.isHidden = hidden
            }
            timelineControlsWidthConstraint?.constant = actions.isZenMode ? 0 : Self.timelineAccessoryWidth
            readerCapsuleHost?.isHidden = !actions.showsReaderCapsule
            readerCapsuleMaterialContainer?.isHidden = !actions.showsReaderCapsule
            timelineBackButton?.isHidden = !actions.showsTimelineReturn
        }

        // MARK: NSToolbarDelegate

        func toolbar(
            _ toolbar: NSToolbar,
            itemForItemIdentifier id: NSToolbarItem.Identifier,
            willBeInsertedIntoToolbar flag: Bool
        ) -> NSToolbarItem? {
            switch id {
            // toggleSidebar 由系统自动创建，无需手动处理

            case .paperRefresh:
                let item = NSToolbarItem(itemIdentifier: .paperRefresh)
                item.label = I18N.localized("刷新")
                item.paletteLabel = I18N.localized("刷新所有订阅")
                item.toolTip = I18N.localized("刷新所有订阅")
                item.autovalidates = false // 关闭原生验证以防意外置灰
                
                // 固定按钮样式，永不改变以防止布局抖动
                let button = NSButton()
                button.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: I18N.localized("刷新"))
                button.bezelStyle = .texturedRounded
                button.isBordered = true
                button.contentTintColor = chromeInkColor
                button.target = self
                button.action = #selector(doRefresh)
                
                let spinner = NSProgressIndicator()
                spinner.style = .spinning
                spinner.controlSize = .small
                spinner.isDisplayedWhenStopped = false
                spinner.translatesAutoresizingMaskIntoConstraints = false
                
                button.addSubview(spinner)
                NSLayoutConstraint.activate([
                    spinner.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                    spinner.centerYAnchor.constraint(equalTo: button.centerYAnchor),
                    spinner.widthAnchor.constraint(equalToConstant: 16),
                    spinner.heightAnchor.constraint(equalToConstant: 16)
                ])
                
                item.view = button
                self.refreshButton = button
                self.refreshSpinner = spinner
                self.refreshItem = item
                return item

            case .paperAddMenu:
                let item = NSMenuToolbarItem(itemIdentifier: .paperAddMenu)
                item.label = I18N.localized("添加")
                item.toolTip = I18N.localized("添加订阅或新建文件夹")
                item.image = NSImage(systemSymbolName: "plus", accessibilityDescription: I18N.localized("添加"))
                item.isBordered = true
                let menu = NSMenu()
                let addFeed = NSMenuItem(title: I18N.localized("添加订阅"), action: #selector(doAddFeed), keyEquivalent: "")
                addFeed.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
                addFeed.target = self
                let addFolder = NSMenuItem(title: I18N.localized("新建文件夹"), action: #selector(doAddFolder), keyEquivalent: "")
                addFolder.image = NSImage(systemSymbolName: "folder.badge.plus", accessibilityDescription: nil)
                addFolder.target = self
                let importItem = NSMenuItem(title: I18N.localized("导入 OPML"), action: #selector(doImport), keyEquivalent: "")
                importItem.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: nil)
                importItem.target = self
                let exportItem = NSMenuItem(title: I18N.localized("导出 OPML"), action: #selector(doExport), keyEquivalent: "")
                exportItem.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
                exportItem.target = self
                menu.addItem(addFeed)
                menu.addItem(addFolder)
                menu.addItem(NSMenuItem.separator())
                menu.addItem(importItem)
                menu.addItem(exportItem)
                item.menu = menu
                return item

            case .paperSidebarTracker:
                guard let sv = splitViewController?.splitView else { return nil }
                return NSTrackingSeparatorToolbarItem(
                    identifier: .paperSidebarTracker,
                    splitView: sv,
                    dividerIndex: 0
                )

            case .paperEntryListTitle:
                let item = NSToolbarItem(itemIdentifier: .paperEntryListTitle)
                let isCollapsed = (splitViewController?.splitViewItems.first?.isCollapsed ?? false) && !actions.usesMagazineTimeline
                if #available(macOS 15.0, *) {
                    item.isHidden = isCollapsed
                }
                let label = NSTextField(labelWithString: isCollapsed ? "" : actions.selectionTitle)
                label.alignment = actions.usesMagazineTimeline ? .center : .left
                label.font = .systemFont(ofSize: 13, weight: .semibold)
                label.textColor = chromeInkColor
                label.isEditable = false
                label.isSelectable = false
                label.drawsBackground = false
                label.isBezeled = false
                label.isHidden = isCollapsed
                label.toolTip = isCollapsed ? nil : actions.selectionTitle
                label.lineBreakMode = .byTruncatingTail
                label.cell?.lineBreakMode = .byTruncatingTail
                label.cell?.truncatesLastVisibleLine = true
                label.maximumNumberOfLines = 1
                label.usesSingleLineMode = true
                label.allowsDefaultTighteningForTruncation = true
                label.translatesAutoresizingMaskIntoConstraints = false
                label.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(50), for: .horizontal)
                label.setContentHuggingPriority(.defaultLow, for: .horizontal)

                let columnWidth = currentContentColumnWidth()
                let reservedWidth: CGFloat = actions.showsUnreadFilter ? 116 : 76
                let visualTitleWidth = min(180, max(96, columnWidth * 0.32))
                let maxTitleWidth = actions.usesVisualTimeline ? visualTitleWidth : max(40, columnWidth - reservedWidth)
                let visualWidth = label.widthAnchor.constraint(equalToConstant: visualTitleWidth)
                visualWidth.isActive = actions.usesVisualTimeline && actions.showsEntryListTitle
                self.visualTitleWidthConstraint = visualWidth
                let maxWidthConstraint = label.widthAnchor.constraint(lessThanOrEqualToConstant: maxTitleWidth)
                maxWidthConstraint.priority = .required
                let heightConstraint = label.heightAnchor.constraint(equalToConstant: 22)
                NSLayoutConstraint.activate([maxWidthConstraint, heightConstraint])

                label.frame = NSRect(x: 0, y: 0, width: maxTitleWidth, height: 22)
                item.view = label
                self.titleLabel = label
                self.entryListTitleItem = item
                self.titleMaxWidthConstraint = maxWidthConstraint
                return item

            case .paperUnreadFilter:
                let item = NSToolbarItem(itemIdentifier: .paperUnreadFilter)
                item.label = I18N.localized("仅显示未读")
                item.autovalidates = false
                let button = NSButton()
                button.image = listToolbarImage(NSImage(systemSymbolName: "line.3.horizontal.decrease.circle", accessibilityDescription: item.label))
                button.imageScaling = .scaleNone
                button.bezelStyle = .texturedRounded
                button.isBordered = true
                button.target = self
                button.action = #selector(doToggleUnreadFilter)
                button.setAccessibilityIdentifier("timeline.unreadFilter")
                button.setContentCompressionResistancePriority(.required, for: .horizontal)
                item.view = button
                self.unreadFilterButton = button
                return item

            case .paperMarkAllRead:
                let item = NSToolbarItem(itemIdentifier: .paperMarkAllRead)
                item.label = I18N.localized("全部已读")
                item.paletteLabel = I18N.localized("全部标为已读")
                item.toolTip = I18N.localized("将当前列表全部标为已读")
                item.autovalidates = false
                
                let button = NSButton()
                button.image = listToolbarImage(NSImage(systemSymbolName: "envelope.open", accessibilityDescription: I18N.localized("全部已读")))
                button.imageScaling = .scaleNone
                button.bezelStyle = .texturedRounded
                button.isBordered = true
                button.contentTintColor = chromeInkColor
                button.target = self
                button.action = #selector(doMarkAllRead)
                button.isEnabled = actions.hasUnread
                button.setContentCompressionResistancePriority(.required, for: .horizontal)
                
                item.view = button
                self.markAllReadButton = button
                return item

            case .paperTimelineTracker:
                guard let sv = splitViewController?.splitView else { return nil }
                return NSTrackingSeparatorToolbarItem(
                    identifier: .paperTimelineTracker,
                    splitView: sv,
                    dividerIndex: 1
                )

            case .paperTimelineBack:
                let item = NSToolbarItem(itemIdentifier: .paperTimelineBack)
                item.label = I18N.localized("返回浏览")
                item.autovalidates = false
                item.isBordered = false
                item.visibilityPriority = .high
                let host = NSHostingView(rootView: timelineBackRootView())
                host.wantsLayer = true
                host.layer?.backgroundColor = NSColor.clear.cgColor
                host.toolTip = item.label
                host.setAccessibilityLabel(item.label)
                host.translatesAutoresizingMaskIntoConstraints = false
                host.isHidden = !actions.showsTimelineReturn
                NSLayoutConstraint.activate([
                    host.widthAnchor.constraint(equalToConstant: Self.timelineAccessoryWidth),
                    host.heightAnchor.constraint(equalToConstant: 32)
                ])
                host.frame = NSRect(x: 0, y: 0, width: Self.timelineAccessoryWidth, height: 32)
                item.view = host
                timelineBackButton = host
                return item

            case .paperTimelineControls:
                let item = NSToolbarItem(itemIdentifier: .paperTimelineControls)
                item.label = I18N.localized("切换文章视图")
                item.paletteLabel = item.label
                item.visibilityPriority = .high
                item.autovalidates = false
                let host = NSHostingView(rootView: actions.timelineControls)
                host.translatesAutoresizingMaskIntoConstraints = false
                host.frame = NSRect(x: 0, y: 0, width: Self.timelineAccessoryWidth, height: 32)
                let widthConstraint = host.widthAnchor.constraint(equalToConstant: Self.timelineAccessoryWidth)
                NSLayoutConstraint.activate([
                    widthConstraint,
                    host.heightAnchor.constraint(equalToConstant: 32)
                ])
                item.view = host
                timelineControlsHost = host
                timelineControlsWidthConstraint = widthConstraint
                return item

            case .paperVisualLeadingSpace, .paperVisualTrailingSpace:
                let item = NSToolbarItem(itemIdentifier: id)
                item.isBordered = false
                let view = NSView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
                view.translatesAutoresizingMaskIntoConstraints = false
                let width = view.widthAnchor.constraint(equalToConstant: 1)
                NSLayoutConstraint.activate([width, view.heightAnchor.constraint(equalToConstant: 1)])
                item.view = view
                if id == .paperVisualLeadingSpace { visualLeadingWidth = width }
                else { visualTrailingWidth = width }
                return item

            case .paperReaderCapsule:
                let item = NSToolbarItem(itemIdentifier: .paperReaderCapsule)
                item.label = I18N.localized("阅读工具")
                item.paletteLabel = I18N.localized("阅读工具")
                // 胶囊不提供视觉提示；item 级 toolTip 会横跨整条胶囊且延迟约 1s，这里保持为空。
                item.toolTip = nil
                item.autovalidates = false
                item.isEnabled = true
                if #available(macOS 15.0, *) {
                    item.isHidden = !actions.showsReaderCapsule
                }

                let host = NSHostingView(rootView: readerCapsuleRootView(actions.readerCapsule))
                host.wantsLayer = true
                host.layer?.backgroundColor = NSColor.clear.cgColor
                host.translatesAutoresizingMaskIntoConstraints = false
                host.isHidden = !actions.showsReaderCapsule

                let size = host.fittingSize
                let width: CGFloat = actions.showsReaderCapsule ? (size.width > 0 ? size.width : 108) : 0
                let height: CGFloat = actions.showsReaderCapsule
                    ? readerCapsuleHeight(for: size.height)
                    : 0

                let itemView: NSView
                if usesLegacyReaderCapsuleMaterial {
                    let materialContainer = LegacyReaderCapsuleMaterialContainer()
                    materialContainer.applyThemeTint(chromeBackgroundColor)
                    materialContainer.translatesAutoresizingMaskIntoConstraints = false
                    materialContainer.isHidden = !actions.showsReaderCapsule
                    materialContainer.addSubview(host)
                    NSLayoutConstraint.activate([
                        host.leadingAnchor.constraint(equalTo: materialContainer.leadingAnchor),
                        host.trailingAnchor.constraint(equalTo: materialContainer.trailingAnchor),
                        host.topAnchor.constraint(equalTo: materialContainer.topAnchor, constant: 4),
                        host.bottomAnchor.constraint(equalTo: materialContainer.bottomAnchor, constant: -4)
                    ])
                    materialContainer.frame = NSRect(x: 0, y: 0, width: width, height: height)
                    itemView = materialContainer
                    self.readerCapsuleMaterialContainer = materialContainer
                } else {
                    host.frame = NSRect(x: 0, y: 0, width: width, height: height)
                    itemView = host
                    self.readerCapsuleMaterialContainer = nil
                }
                
                let widthConstraint = itemView.widthAnchor.constraint(equalToConstant: width)
                let heightConstraint = itemView.heightAnchor.constraint(equalToConstant: height)
                NSLayoutConstraint.activate([widthConstraint, heightConstraint])

                item.view = itemView
                self.readerCapsuleItem = item
                self.readerCapsuleHost = host
                self.readerCapsuleWidthConstraint = widthConstraint
                self.readerCapsuleHeightConstraint = heightConstraint
                // 首次落位同样可能量到未完成布局的尺寸，下一帧校正一次。
                scheduleReaderCapsuleSizeSync()
                return item

            default:
                return nil
            }
        }

        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            toolbarItemOrder(sidebarCollapsed: splitViewController?.splitViewItems.first?.isCollapsed ?? false)
        }

        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            Array(Set(toolbarDefaultItemIdentifiers(toolbar) + [
                .paperUnreadFilter, .paperTimelineTracker, .paperTimelineBack, .paperEntryListTitle,
                .paperMarkAllRead, .paperSidebarTracker
            ]))
        }

        // MARK: 动作方法

        @objc private func doReturnToTimeline() { actions.onReturnToTimeline() }
        @objc private func doRefresh() { 
            // 阻断重复点击
            if actions.isRefreshing { return }
            actions.onRefresh() 
        }
        @objc private func doAddFeed() { actions.onAddFeed() }
        @objc private func doAddFolder() { actions.onAddFolder() }
        @objc private func doImport() { actions.onImport() }
        @objc private func doExport() { actions.onExport() }
        @objc private func doToggleUnreadFilter() { actions.onToggleUnreadFilter() }
        @objc private func doMarkAllRead() {
            guard let button = markAllReadButton, button.window != nil else {
                actions.onMarkAllRead()
                return
            }
            if let popover = markAllReadPopover, popover.isShown {
                popover.close()
                return
            }
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = true

            let contentView = MarkAllReadConfirmationPopoverView(
                onConfirm: { [weak self, weak popover] in
                    popover?.close()
                    self?.actions.onMarkAllRead()
                },
                onCancel: { [weak popover] in
                    popover?.close()
                }
            )

            let controller = NSHostingController(rootView: contentView)
            let fittingSize = controller.view.fittingSize
            controller.preferredContentSize = fittingSize
            popover.contentSize = fittingSize
            popover.contentViewController = controller
            self.markAllReadPopover = popover
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        }
    }

    struct MarkAllReadConfirmationPopoverView: View {
        let onConfirm: () -> Void
        let onCancel: () -> Void

        var body: some View {
            VStack(spacing: 12) {
                Text(I18N.localized("标记所有文章已读？", englishFallback: "Mark all articles as read?"))
                    .font(.headline)
                    .multilineTextAlignment(.center)

                HStack(spacing: 8) {
                    Button(I18N.localized("取消", englishFallback: "Cancel")) {
                        onCancel()
                    }
                    .keyboardShortcut(.cancelAction)

                    Button(I18N.localized("全部已读", englishFallback: "Mark All as Read")) {
                        onConfirm()
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(12)
            .fixedSize()
        }
    }

// MARK: - 自定义工具栏项标识

extension NSToolbarItem.Identifier {
    static let paperRefresh = NSToolbarItem.Identifier("com.paperrss.toolbar.refresh")
    static let paperAddMenu = NSToolbarItem.Identifier("com.paperrss.toolbar.addMenu")
    static let paperSidebarTracker = NSToolbarItem.Identifier("com.paperrss.toolbar.sidebarTracker")
    static let paperTimelineTracker = NSToolbarItem.Identifier("com.paperrss.toolbar.timelineTracker")
    static let paperVisualLeadingSpace = NSToolbarItem.Identifier("com.paperrss.toolbar.visualLeadingSpace")
    static let paperVisualTrailingSpace = NSToolbarItem.Identifier("com.paperrss.toolbar.visualTrailingSpace")
    static let paperEntryListTitle = NSToolbarItem.Identifier("com.paperrss.toolbar.entryListTitle")
    static let paperUnreadFilter = NSToolbarItem.Identifier("com.paperrss.toolbar.unreadFilter")
    static let paperMarkAllRead = NSToolbarItem.Identifier("com.paperrss.toolbar.markAllRead")
    static let paperTimelineBack = NSToolbarItem.Identifier("com.paperrss.toolbar.timelineBack")
    static let paperTimelineControls = NSToolbarItem.Identifier("com.paperrss.toolbar.timelineControls")
    static let paperReaderCapsule = NSToolbarItem.Identifier("com.paperrss.toolbar.readerCapsule")
}

/// 全屏工具栏辅助窗口内的纸张色背板。
/// 只做两件事：以页面背景色填充、跟随明暗外观刷新；不参与命中测试，绝不遮挡按钮。
@MainActor
final class PaperChromeBackdropView: NSView {
    var backdropColor: NSColor {
        didSet { updateBackdropColor() }
    }

    init(frame frameRect: NSRect, backdropColor: NSColor) {
        self.backdropColor = backdropColor
        super.init(frame: frameRect)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        updateBackdropColor()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackdropColor()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func updateBackdropColor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = backdropColor.cgColor
        CATransaction.commit()
    }
}

@MainActor
final class PaperSplitViewController: NSSplitViewController {
    var onLayout: (() -> Void)?
    override func viewDidLayout() {
        super.viewDidLayout()
        onLayout?()
    }
}
#endif

# PaperRss 技术架构

> 文档状态：当前实现说明
> 核对日期：2026-09-01
> 适用范围：PaperRss macOS 主产品、共享 Core、仓库内网站与发布链路

本文描述当前仓库已经实现的结构和运行边界。`documents/drafts/` 与 `documents/research/` 中的方案不是实现证据；代码、配置、脚本和运行结果与本文冲突时，以可执行事实为准并同步修正文档。

## 1. 架构概览

PaperRss 是本地优先的原生 RSS 阅读器。SwiftUI 负责界面组合，macOS 主窗口通过 AppKit 提供三栏与工具栏，文章正文由受控的 WKWebView 渲染；Core 层负责模型、抓取、解析、持久化、正文提取、AI 调用和可选 CloudKit 同步。

```mermaid
flowchart LR
    User["用户"] --> UI["App 层<br/>SwiftUI + AppKit"]
    UI --> Store["AppStore<br/>主状态与业务编排"]
    UI <--> Reader["WKWebView<br/>文章与交互 Bridge"]
    Reader <--> Store

    Store --> Feed["FeedService + FeedParser"]
    Store --> Extractor["ArticleExtractor"]
    Store --> LLM["LLMService"]
    Store --> Cloud["CloudSyncService"]

    Feed --> FeedWeb["RSS / Atom / JSON Feed"]
    Extractor --> ArticleWeb["文章网页"]
    LLM --> ModelAPI["OpenAI 兼容 API"]
    Cloud --> CloudKit["CloudKit 私有数据库"]

    Store --> SQLite["GRDB / library.sqlite"]
    Store -. legacy migration .-> JSON["library.json"]
    Store --> Defaults["UserDefaults"]
```

核心约束：

- 依赖方向固定为 App → Core；Core 不依赖 SwiftUI、AppKit 或 UIKit。
- `AppStore` 是运行期单一业务状态入口，View 不直接读写持久化文件或调用外部服务。
- 阅读正文进入 WebKit 前先经过白名单清洗，并由 Content Security Policy 阻止页面脚本执行。
- 网络正文、AI 请求和 CloudKit 是彼此独立的外部边界；本地阅读库不依赖它们持续在线。
- macOS 是当前产品、验证和发布主目标。仓库保留 iOS 目标与条件编译代码，但不代表 iOS 已进入当前功能范围。

## 2. 构建目标与模块

[`Package.swift`](../../Package.swift) 定义三个 Swift Package 目标：

| 目标 | 位置 | 职责 |
| --- | --- | --- |
| `PaperRssCore` | [`PaperRss/Sources/Core`](../../PaperRss/Sources/Core/) | 模型、状态、网络、解析、持久化、AI、同步和纯策略 |
| `PaperRssDesktop` | [`PaperRss/Sources/App`](../../PaperRss/Sources/App/) | macOS SwiftUI 应用及系统桥接，依赖 `PaperRssCore` |
| `PaperRssCoreTests` | [`Tests`](../../Tests/) | Core 单元测试；Node 测试由独立命令运行 |

Swift Package 的部署目标是 macOS 14。Xcode 工程另有 macOS 14 与 iOS 17 App target，共用 `Sources/Core` 和大部分 `Sources/App`；平台差异通过条件编译隔离。

### Core 层

- [`Models.swift`](../../PaperRss/Sources/Core/Models.swift)：可持久化领域模型和向后兼容解码。
- [`AIProviderModels.swift`](../../PaperRss/Sources/Core/AIProviderModels.swift)：多供应商连接、启用状态、手动确认的模型目录、五类功能路由、功能级思考深度与旧配置迁移。
- [`ArticleAIWorkspace.swift`](../../PaperRss/Sources/Core/ArticleAIWorkspace.swift)：应用级 AI 作业身份、独立的摘要与双语翻译并发额度、当前文章翻译优先、文档代次取消和文章投影。
- [`AppStore.swift`](../../PaperRss/Sources/Core/AppStore.swift)：`@MainActor ObservableObject`，拥有数据库、派生索引、刷新、阅读状态、正文缓存和同步编排，并向 AI Workspace 转发功能请求。
- [`FeedService.swift`](../../PaperRss/Sources/Core/FeedService.swift) 与 [`FeedParser.swift`](../../PaperRss/Sources/Core/FeedParser.swift)：条件请求和 RSS、Atom、RDF、JSON Feed 解析。
- [`ArticleExtractor.swift`](../../PaperRss/Sources/Core/ArticleExtractor.swift)：正文提取、HTML 白名单清洗、图片 URL 归一化和段落稳定标识。
- [`LLMService.swift`](../../PaperRss/Sources/Core/LLMService.swift)：OpenAI 兼容 Chat Completions、SSE、摘要、翻译和划词问答。
- [`CloudSyncService.swift`](../../PaperRss/Sources/Core/CloudSyncService.swift)：CloudKit entitlement 检查、单记录载荷同步和按 `updatedAt` 合并。
- `OPMLService`、`I18N`、`UpdateCheckService`、`ReaderShortcutPolicy` 与 `FeedAttentionPolicy` 提供边界清晰的辅助能力。

### App 层

- [`PaperRssApp.swift`](../../PaperRss/Sources/App/PaperRssApp.swift) 创建 `AppStore`、导航模型与 macOS 系统注意力控制器，并注入应用语言环境。
- [`RootView.swift`](../../PaperRss/Sources/App/RootView.swift) 管理侧栏选择、文章选择、OPML、快捷键导航和平台分支。
- macOS 使用 [`ThreeColumnSplitView.swift`](../../PaperRss/Sources/App/ThreeColumnSplitView.swift) 将 SwiftUI 内容嵌入 `NSSplitViewController` 和原生 `NSToolbar`；iOS 分支使用 `NavigationSplitView`。
- [`ArticleReaderView.swift`](../../PaperRss/Sources/App/ArticleReaderView.swift) 组合阅读器状态、WKWebView、摘要卡片、逐段翻译和划词交互。
- [`SettingsView.swift`](../../PaperRss/Sources/App/SettingsView.swift) 编辑刷新、外观、语言、AI、同步和 macOS 提醒配置。

## 3. 状态与数据模型

正常运行期的主存储是 GRDB/SQLite。`AppDatabase` 继续作为测试、兼容解码和历史 JSON 迁移使用的可编码快照，而不是运行期主数据库：

| 数据 | 作用 | 关键稳定性 |
| --- | --- | --- |
| `Feed` | 订阅、目录、条件请求缓存与软删除标记 | UUID 长期稳定；删除通过 `isDeleted` 和 `updatedAt` 表达 |
| `Entry` | 文章元数据、Feed 正文、已读与收藏投影 | ID 为 `feed UUID + 源条目 ID` 的稳定摘要 |
| `ReadingState` | 独立保存已读/收藏状态 | 刷新重建 Entry 时保留用户状态；按更新时间合并 |
| `ArticleCache` | 清洗后的正文文本、HTML、图片和来源 URL | 与 Entry ID 关联；旧缓存加载时惰性迁移与重新清洗 |
| `AIArtifact` | 摘要、双语段落、划词结果、文章上下文和翻译记忆 | 用户可见产物按文章语义稳定；内部缓存按完整执行指纹隔离 |
| `AIProviderProfile` | 单个供应商的启用状态、名称、协议地址和已确认模型目录 | 以稳定 `providerID` 保存，不表达活动模型；停用后不可用于新请求 |
| `AIFeatureConfiguration` | 单项能力的开关与 `providerID/modelID` 引用 | 五项能力分别路由，入队后冻结执行上下文 |
| `AISettings` | 供应商、模型、功能路由和个性化偏好的 v5 文档 | 首次启动从旧配置迁移；摘要路由提供旧字段兼容投影 |
| `LLMConfiguration` | 现有调用方使用的当前供应商运行时快照 | 新字段使用兼容默认值解码旧数据库；v2 保存时同步写回旧投影 |

`EntryLibraryIndex` 是不持久化的派生读模型。每次数据库发生结构性变化时统一重建，预先生成今天、未读、收藏、按 Feed/文件夹分组的数组和计数，避免 SwiftUI 重绘时重复排序和过滤完整文章库。文章列表使用精简的 `EntryListItem`，不携带大段正文 HTML。

## 4. 本地持久化与隐私边界

### 阅读库

- `AppStore` 在用户 Application Support 下使用 `PaperRss/library.sqlite` 作为运行期主库，通过 GRDB repository 读写 Feed、Entry、阅读状态、正文缓存、账号和 AI 产物。
- 历史 `library.json` 只作为旧版本迁移来源；迁移路径保留兼容解码和备份，不继续承担正常运行期写入。
- Feed 刷新和合并在数据库 transaction 内更新文章、条件请求元数据和阅读状态投影。
- Feed 删除会同步清理本地 Entry、正文缓存和阅读状态，并把需要跨设备传播的 AI 结果压缩为 tombstone。

### 偏好与凭据

- 刷新频率、启动刷新、主题、字号、忽略版本、语言和部分 macOS 设置保存在 `UserDefaults`。
- API Key 通过 [`KeychainStore.swift`](../../PaperRss/Sources/Core/KeychainStore.swift) 中的 `LocalAPIKeyStore` 按 `providerID` 保存，但当前底层也是 `UserDefaults`：它不会进入 `AppDatabase` 或 CloudKit，也不会触发系统密码提示，但不具备 Keychain 的静态加密强度。旧的 `PaperRss.localAPIKey` 首次迁移到当前供应商后仍保留；清空新键不会在后续启动时被旧键重新填回。
- `AISettings` v5 与兼容用的 `LLMConfiguration` 保存在本地应用偏好；AI 输出语言独立于应用界面语言。旧投影始终成对跟随摘要功能的模型与密钥。

## 5. 主要运行链路

### 5.1 订阅与刷新

1. 用户添加 Feed 或导入 OPML，`AppStore` 先写入订阅，再只刷新新增 Feed。
2. `FeedService` 发送 `If-None-Match` 和 `If-Modified-Since`；304 只更新刷新元数据。
3. `AppStore.refresh` 最多并发六个 Feed，并在应用层为单 Feed 设置 10 秒超时。
4. `FeedParser` 根据首个非空字节选择 JSON 或 XML 解析，统一输出 `ParsedFeed`。
5. 合并阶段用稳定 Entry ID 去重，以 `ReadingState` 覆盖服务端刷新得到的状态，并重建 `EntryLibraryIndex`。
6. 刷新结果记录来源、成功/失败数和最终仍为未读的新文章，供界面状态和 macOS 注意力逻辑消费。

自动刷新由 `AppStore` 内部 Task 驱动，支持启动刷新与固定间隔；iOS 源码另有 `BGAppRefreshTask` 调度分支。

### 5.2 Reader Engine：正文获取、规范化与安全渲染

1. **统一格式规范化（Markup Normalization）**：
   - 由 `ArticleMarkupNormalizer` 统一处理原生 HTML、XML/JSON 转义 HTML、Markdown、Markdown+HTML 混合内容。
   - 使用基于 quote-aware 的线性扫描器与标签栈保护已有 HTML 块，普通内联文本支持 `swift-markdown` AST 规范化，不破坏外层容器结构。
2. **异步准备引擎（`ArticlePreparationEngine`）**：
   - 统一评估 Feed、本地 `ArticleCache` 与网页抓取候选质量。
   - 强 Feed（不少于 600 字或 200 字带图）直接采用，0 网页请求；弱 Feed 最多抓取 1 次并在明显改善时替换。
   - 统一输出严格同源的 `PreparedArticle`（包含 `text`、`html`、`imageURLs`、`baseURL`、`source`、`features` 与同源 `languageHints`），杜绝各字段分散决策。
3. **通用容器评分与媒体管线**：
   - `ArticleExtractor` 通过标签栈扫描平衡容器，结合语义标签与词元打分，零站点硬编码。
   - 提取 `data-original`、`data-src`、`srcset` 恢复高清图片；前 2 张图片使用 `loading="eager"`，其余使用 `loading="lazy"`，并注入 `decoding="async"`。
4. **权威文档渲染与严格 CSP**：
   - 由 `ReaderDocumentRenderer` 统一组装 HTML 文档，内置严格 CSP (`script-src 'none'`) 并注入 `--paper-reader-top-inset` 与 `--paper-font-size` 排版变量。
5. **条件公式运行时（MathJax 4.1.2）**：
   - `ArticleMathDetector` 精准识别 TeX (`\(...\)`, `\[...\]`, `$$...$$`, `$ ... $`) 与 MathML，排除价格数字与代码块变量。
   - 仅当 `features.containsMath == true` 时注入特权本地 MathJax 运行时，普通文章零读取、零解析、零执行。


### 5.3 阅读器 Bridge

`PaperReaderBridge` 定义原生与 WebKit 的消息协议。主要消息包括滚动位置、可见段落、划词解释/提问、下一篇、列表聚焦、字号和阅读快捷键。

- Core 为正文块分配按文档顺序稳定的 `title`、`p0`、`p1` 等标识。
- 注入脚本只上报当前视口及预加载区内的有限段落，驱动懒加载翻译。
- SwiftUI 状态变化通过 `evaluateJavaScript` 增量同步摘要卡片、选择操作开关和已完成译文，避免每个 AI delta 都重载整篇文章。
- macOS 与 iOS 各有 Coordinator；修改消息名、载荷或 DOM 契约时必须同步两端和 Node 行为测试。

### 5.4 AI 管线

`AppStore` 按功能解析 Provider 与模型，开始执行时冻结不可变运行时快照；`ArticleAIWorkspace` 为摘要保留六个 FIFO 槽，双语翻译使用独立的三个文章任务槽，等待的翻译优先服务当前文章，划词走独立文档代次通道。每篇文章最多并行两个翻译批次（每批最多四段或约 1200 字符，单个超长段落独立成批），先完成的先显示，落盘时按原文顺序合并。相同原文在一次段落请求中只发送一次，已完成结果继续复用文章缓存和翻译记忆。已发起的旧文章翻译继续完成，后续轮次归还额度并重新排队；关闭双语时取消该文章的排队与执行中任务。`LLMService` 将 Base URL 归一化到 `/chat/completions`：

- 摘要支持 SSE 增量输出；若服务接受 `stream: true` 却返回普通 JSON，会只针对空流结果回退到非流式请求。
- 划词解释与提问组合所选文本、附近段落和文章上下文；同一内容、模型、语言和 Prompt 版本命中本地 `AIArtifact` 时直接复用。
- 双语阅读按可见段落触发，最多四段、约 1,200 字符一批；批量响应必须保持有序 JSON，否则退回逐段翻译。
- 翻译记忆按标准化文本、Base URL、模型、目标语言和 Prompt 版本寻址，跨文章复用，并限制为最多 2,000 条。
- 思考深度属于功能配置并实际进入每个请求；Provider adapter 只执行协议能力限制，设置界面不暴露 temperature。
- Google Gemini 通过官方 OpenAI-compatible 根地址（`/v1beta/openai`）复用同一消息与 SSE 解析；Gemini 3.x 映射 `reasoning_effort`。
- 聊天请求的 `temperature` 由 `LLMConfiguration.omitsSamplingTemperature` 统一决定，请求体和缓存指纹共用此判断。默认发送配置值 0.2；官方 Gemini 接口上的 Gemini 3.x（该参数已废弃）省略该字段。Kimi 仅在 Moonshot 官方 `https://api.moonshot.cn/v1`（国内）或 `https://api.moonshot.ai/v1`（国际）的 `kimi-k3`、`kimi-k2.5`、`kimi-k2.6`、`kimi-k2.7`（含 `kimi-k2.7-code` 与高速版）、`kimi-k2-thinking` 省略，由服务端使用固定值；URL 解析后精确匹配 host，接受大小写无关的 scheme/host、默认 HTTPS 端口和 `/v1` 的可选尾斜杠。OpenAI 官方端点（`https://api.openai.com/v1`，接受默认/443 端口与可选尾斜杠）上的 `gpt-6-luna` 推理开启时省略该字段（自动档由服务端使用默认 medium），显式关闭推理时发送 `reasoning_effort: none` 与配置温度。未知网关、自托管及其他路径保留配置值和调用方 override，不能从同名模型推断端点约束。不能改写成写死 `1`，因为 `kimi-k2.6` 关闭思考时的固定值是 0.6。`moonshot-v1` 与仍接受自定义温度的旧模型继续发送配置值。这是一份随模型 API 变化的固定名单，供应商改约束时须同步更新该函数、本段和对应测试。
- 供应商详情支持 `GET /models` 拉取候选目录；只有用户确认添加并保存草稿后模型才进入已配置目录，失败时不覆盖已有目录。
- 切换 Provider 或模型不隐藏已有摘要、译文和划词标注；摘要重生成成功后事务替换，失败时保留旧摘要。
### 打开文章时自动翻译（Beta）

翻译偏好第一项是默认关闭的自动翻译开关。只有当前打开文章完成正文准备后才调用 `LanguageDetectionService`，以设备端 `NLLanguageRecognizer` 分析清理后的原文。刷新和相邻预取不触发检测或模型请求。语言声明是辅助证据，不单独触发翻译；混合、未知及同目标语言文章跳过。

`AIAutomationPolicy` 只读取系统总开关与具体 Feed 名单：总开关开启时，白名单固定翻译、黑名单不自动翻译、其余订阅使用语言检测。单篇文章手动关闭持久化；手动开启移除豁免。规则关闭只停止自动开启的模式，不干预手动开启。界面语言不参与目标语言比较。

Schema v9 使用 `translation_feed_lists` 保存账号及 Feed ID 的互斥黑白名单，`translation_article_exemptions` 保存文章豁免，清理已退役的分组继承及名称规则表；`source_language_hints` 保存 Feed／条目来源的声明。`article_caches.language_hints_json` 随正文缓存保存提示；检测结果仅使用有界内存缓存。这些数据不进入同步出站请求。名单不依赖分组或 Feed 名称。

自动开启复用现有视口分批、翻译记忆和双语产物。Workspace 按文章保留正文版本和目标语言上下文，改变上下文取消旧翻译并清除旧投影；迟到结果不得写入新正文。阈值和覆盖率为 Beta 工程门槛，不代表已验证的语言识别准确率。


### 5.5 CloudKit

CloudKit 同步代码已经存在，但设置页明确标记为“同步功能暂未上线”，应视为受限能力而非正式产品承诺。

- 仅带 CloudKit entitlement 的 macOS 构建允许进入同步路径；纯 SPM、ad-hoc 或无权限构建会在调用框架前被拒绝。
- 同步载荷是私有数据库中的单个 `PaperRssLibrary` 记录及 JSON Asset。
- 同步内容为 Feed、ReadingState 和 AIArtifact；文章正文、ArticleCache、LLM 配置和 API Key 不同步。
- 合并以对象 ID 和 `updatedAt` 执行 last-write-wins；本地合并后重新把阅读状态投影到 Entry。
- 本地持久化后以约两秒 debounce 调度同步。该方案不是增量记录同步，数据规模受单 JSON Asset 和全量合并约束。

## 6. 系统集成与产品表面

- macOS 图标可见性由 `MacSystemAttentionController` 统一管理，两个开关默认关闭、改动即时生效，且「隐藏 Dock 图标」依赖「显示菜单栏图标」（否则应用失去所有入口，规则见 `MacIconVisibilityPolicy`）：「隐藏 Dock 图标」不常驻生效，只要应用还有窗口就保持常规激活策略（程序坞与 Cmd+Tab 都在），最后一个窗口关闭后才切辅助策略并交回前台，重新唤出窗口时随窗口恢复（窗口显隐经 `NSWindow` 通知驱动，判定规则见 `MacIconVisibilityPolicy.hidesDockIcon`）；「显示菜单栏图标」用 `NSStatusItem` 绘制未读数量；Dock 未读角标为自定义 Dock Tile；新文章系统通知路径当前被明确停用。
- `AppNavigationModel` 只承载跨系统入口的导航请求，当前用于打开未读列表。
- OPML 导入只读取 `xmlUrl` 并去重；当前导出是有效 Feed 的扁平 outline，包含 `xmlUrl` 和可选 `htmlUrl`，不保留文件夹层级。
- 更新检查通过 GitHub Releases 获取版本信息；忽略版本状态保存在本机。
- 应用语言支持跟随系统、简体中文和英文；资源来自 String Catalog，AI 目标语言是独立配置。

## 7. 网站、构建与发布

[`website/`](../../website/) 是独立的原生 HTML、CSS 和 ES Modules 静态站点，含根入口及中英文页面。GitHub Actions 在 `website/**` 或 Pages workflow 变化时，直接上传该目录并部署；`documents/` 不参与官网构建。

发布链路由 [`scripts/release.sh`](../../scripts/release.sh) 编排：

1. 更新 Xcode 版本与 build、`CHANGELOG.md`、中英文 README 和官网；确认发布范围并提交，从干净工作树构建。
2. 执行 `scripts/release.sh build --version <版本> --build <构建号> --channel stable|beta`：运行 Core 测试，归档并注入更新源、公钥和源提交信息。
3. Developer ID 导出后检查签名与 Hardened Runtime、启动冒烟、Apple 公证及 Staple；生成并公证 DMG，同时生成 Sparkle ZIP、EdDSA 签名及 manifest。
4. 使用 `scripts/release.sh verify` 复验产物；另行执行 `scripts/verify.sh --web`、受影响功能测试与真实 App 检查。
5. 先运行 `scripts/release.sh publish` 的 dry-run，再在明确授权下执行 `--execute`：绑定远端源提交，创建 draft、上传资产、公开 Release、发布并读回对应通道 appcast。稳定版随后自动同步 Homebrew Cask 并读回复验。
6. beta 在公开前标记为 GitHub prerelease，且不设置为 latest；只更新 `website/appcast/beta.xml`，不覆盖稳定版更新源或触发稳定镜像同步。

官网由独立 Pages workflow 从 `website/` 部署，并同步至镜像站。发布后仍需核对远端资产散列、更新源、工作流状态及中英文页面。正式发布不得跳过公证；`--skip-notarization` 只用于本机演练。

### Homebrew 同步

稳定版通过 [`publish_homebrew.mjs`](../../scripts/sparkle/publish_homebrew.mjs) 更新
`ohmyangboy/homebrew-tap` 的 `main:Casks/paperrss.rb`，仅修改版本号与 DMG SHA-256。
复用发布机器的 `gh` 登录，该账户需要 tap 的 Contents 写权限，无需新增 Actions secret。
普通 `publish` dry-run 仅验证本地产物，不访问 tap；beta 不执行 Homebrew 同步。

执行时先核对公开 Release 不是 draft/prerelease，再下载 DMG 并校验长度与 SHA-256。
写入携带旧文件 SHA，遇到并发冲突直接报错；成功后读回验证。同版本、同散列重试不产生提交，
旧版本回退或同版本散列变化会被拒绝。系统要求或架构改变时需先调整同步校验和 Cask。

Homebrew 失败会让发布命令非零退出，此时 Release 和 appcast 可能已经公开。
保留原始 manifest，沿用该次发布授权，单独重试以下命令，不重新创建或上传 Release：

```bash
PAPERRSS_RELEASE_AUTHORIZED=YES \
PAPERRSS_RELEASE_CONFIRM="PUBLISH vX.Y.Z" \
node scripts/sparkle/publish_homebrew.mjs --execute \
  --repo ohmyangboy/PaperRss --tag vX.Y.Z \
  --manifest dist/release/vX.Y.Z/manifest.json
```

`--resume-appcast` 恢复成功后也会继续同步稳定版 Cask。直接在 GitHub 网页创建 Release
不会调用本机脚本，需要按上述命令补同步。此流程不自动维护 beta Cask。

## 8. 验证结构

- `swift test`：Feed 解析、索引、OPML、HTML 清洗、正文缓存迁移、LLM 请求契约、流式响应、Cloud 合并、兼容解码、快捷键与策略。
- `swift build --product PaperRssDesktop`：验证 Core 与 macOS App 的 Swift Package 编译边界。
- `node --test Tests/*.test.mjs`：验证 WebKit Bridge/快捷键源码契约、网站 i18n/布局及仓库治理。
- 真实 UI、WebKit 媒体、系统通知、CloudKit、签名、公证和线上部署必须在对应运行环境单独验证，不能由单元测试或编译结果替代。

## 9. 已知架构边界

- `AppStore` 同时承担状态、业务用例和副作用编排，是当前最主要的集中点；新增远程账号或不同同步语义时，应先建立独立服务边界，避免继续扩大主状态对象。
- 阅读库已使用 GRDB/SQLite；历史 JSON 仅用于迁移。CloudKit 仍采用单 Asset 全量载荷，因此同步规模仍受全量编码与合并成本限制。
- 正文提取器基于规则和正则白名单，而不是完整浏览器 DOM/Readability 引擎；复杂或依赖客户端渲染的网站可能退化到 Feed 正文或打开原网页。
- OPML 模型当前只往返订阅 URL，导出不会保留 PaperRss 文件夹结构。
- `ArticleReaderView` 同时包含 SwiftUI、HTML/CSS、JavaScript 和双平台 Coordinator，是跨层变更风险最高的模块。
- API Key 当前为本机 UserDefaults 存储；若安全目标提高，应迁移到 Keychain，并提供不丢失现有配置的显式迁移。
- iCloud 同步代码与设置入口存在，但在正式上线、真实签名和多设备冲突验证完成前，不应在产品文档中宣称可用。

## 10. 变更时的事实来源

| 改动类型 | 首要核对位置 |
| --- | --- |
| 模型、迁移、稳定 ID | `Models.swift`、`AppStore.swift`、Core tests |
| Feed 协议与刷新 | `FeedService.swift`、`FeedParser.swift`、`AppStore.refresh` |
| 正文安全与渲染 | `ArticleExtractor.swift`、`ArticleReaderView.swift`、Bridge Node tests |
| AI 行为与缓存 | `LLMService.swift`、`AIArtifact`、AppStore AI methods |
| CloudKit | `CloudSyncService.swift`、AppStore sync methods、entitlement 与真实签名环境 |
| macOS 界面与快捷键 | `RootView.swift`、`ThreeColumnSplitView.swift`、`ReaderShortcutPolicy.swift` |
| 官网与发布 | `website/`、Pages workflow、`scripts/release.sh` |

### 自动翻译匹配与首屏握手

管理弹窗左右并列白名单与黑名单，通过搜索现有 Feed 添加或移除。加入另一侧时直接移动，避免名单冲突；关闭系统总开关同时停止名单触发。旧偏好的模式字段被忽略，运行时不再包含名称匹配或继承逻辑。

语言检测 v2 按正文文字位置取样，保留自然段边界，过滤短元数据块并保持总量上限。分析键包含规范编码的提示与检测版本。原生阅读器在进入可交互状态时请求首屏段落快照；快照携带文档身份及加载代数，两端 Coordinator 均拒绝旧文档消息，避免首屏消息早到后被永久去重。

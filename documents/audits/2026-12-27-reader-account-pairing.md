# PaperRss → Papery 阅读账户扫码验收

本轮基于 Mac main `9a3b69a` 与 Papery main `53073a9` 的本机工作区。Papery 含上轮未提交实现，验收对象为本机源码。没有发布或替换用户的 App。环境为 macOS 27.3（26C62）、Xcode 27.3（27C47），专用 iPhone 15 模拟器 Papery-ReaderPairing-1227，iOS 27.3。

## 使用路径

1. Mac「设置 → 账号 → 发送到 Papery…」直接打开「阅读账户」。也可以从「设置 → 移动端 → 导入到 Papery」切换到「阅读账户」。旧入口默认仍是「导入订阅」。
2. 勾选允许在对端预览的 FreshRSS 或 Miniflux 账户，生成一次性配对码。最多 32 个。停用、归档、本地和 iCloud 账户不参加。与 Papery HTTPS 规则不兼容的账户不能勾选。本地用「导入订阅」，iCloud 沿用相同 Apple ID 的正常同步。不要导出或输入 Apple ID。
3. 在同一局域网，用 Papery 的账户设置「从 Mac 扫码导入阅读账户」扫描。核对名称、类型和完整 HTTPS 地址，取消不需要的项目，提交选择。Mac 核对本次请求列表，只对自己的手机点「确认发送」。不认识的请求点「拒绝」。
4. Mac 显示送达只代表对端已确认收包。以手机逐项验证结果为准。重复项不会覆盖原账户。可在当前页面单独重试失败项。若原凭据已失效，需要先修正服务或登录资料，再重新配对。关闭页面和退到后台会清除待重试的登录信息。
5. 若 Mac 缺少某个钥匙串项目，整批不发。返回选择页单独勾选可用账户，重新生成码。连接中断、拒绝、过期或预览后取消均应换码。

## 协议及数据边界

- 两份 PaperRssAITransfer 的 Sources 与 Tests 逐文件比较。保留 v1，缺省用途仍按 AI，订阅仍有独立前缀。阅读账户用 `readerAccounts`，清单版本 1。配对码只有临时连接能力，120 秒内有效。不要截取、打印或保存二维码。
- TLS-PSK 验证握手用途后，发送预览前关闭该码的监听。只发送本轮随机行 ID、服务、展示名和 HTTPS 地址。Mac 本地 ID 与用户名不在预览里。回传 ID 必须非空、不重复且全属于本次清单。等待 Mac 确认期间断开将撤销请求。
- 确认前不访问账户密码。确认后重新读取当前账户记录，按服务和本地 ID 访问指定 CredentialStore，再次核对绑定，沿原连接发送。Papery 验证通过后写入按实例和端点隔离的本机钥匙串，再发布账户资料。服务响应、口令和令牌不进入验收日志。
- 本次不更改 CloudKit、同步包和账户数据库结构。既有同步包 95 项是上一轮记录，不能证明任何真实云端行为。

## 自动化与本机证据

Mac 命令从 PaperRss 根目录执行，除统一入口自己的报告外，专项日志位于 `build/reports/reader-pairing/`。Papery 命令从相邻项目根目录执行，日志位于 `.local/evidence/reader-pairing/`。这些目录是本机留档，构建报告有保留期限。

- 两仓分别运行 `swift test --package-path Packages/PaperRssAITransfer`，各 25 项通过。见 `mac-package.log`、`ios-package.log`。包含错用途、错误 PSK、旧码、取消、到期、重放、等待 Mac 确认时断开。
- `swift test --package-path build/reports/reader-pairing/cross`，1 项通过。辅助包把两仓源码分别编为 MacWire 和 PhoneWire。Mac 发送两行，Papery 只请求第二行，校验返回 ID 和随机凭据、旧码重放被拒、旧 AI 和订阅回环成功。见 `cross.log`。这一步的两个模块都运行在 Mac 上。
- Papery `./scripts/verify.sh F6CC802E-B921-470C-A572-02B738620D16 --cloud`，App 单测 247 项中 246 通过，1 项需显式开启的外网图标测试跳过。首轮 UI 4 项中 3 项通过，ReaderRenderingUITests.testReaderToolbarActiveStates 等待正文文字超时，见 `cloud.log` 和 `.local/evidence/20261227-214332-35879-tests.xcresult`。

## 仍需在受控设备或服务验收

启动前和收尾时 `xcrun devicectl list devices` 均显示物理 iPhone 15 的网络隧道断开。未执行真机安装、扫码或权限操作。

- [ ] 本机未发现已安装的 FreshRSS、Miniflux、PHP、PostgreSQL 或容器运行时。准备只对测试设备可达、有可信 HTTPS 证书的独立实例和虚构用户。FreshRSS 开启 API，Miniflux 开启 Google Reader 集成。测试密码只在测试实例和隔离版的安全输入框内使用，不通过命令行、日志或截图传递。
- [ ] 在两个测试服务各准备同 ID、不同标题的文章。双账户首次同步后分别核对来源、未读、收藏。各自标记已读和星标，检查两个服务实际状态，再反向取消并刷新。撤销其中一个登录，另一账户应成功；恢复测试登录后只重试失败行，复扫不能重复创建。
- [ ] 物理设备仅允许使用单独签名的测试 Bundle ID、独立钥匙串服务和无生产 iCloud 权限的构建。确认已有 Papery 不会被替换，手机已解锁且用户可现场扫码和授权。使用同一局域网，首次允许后走完选择、Mac 确认和检查验证结果。
- [ ] 在另一全新隔离安装条件下首次拒绝本地网络权限，确认提示，不重用旧码。由用户在系统设置允许，再生成新码重试。另测相机拒绝、锁屏、切网、关闭弹窗、码过期、旧码重放。模拟器结果不计入真机相机、本地网络隐私授权或真机钥匙串验收。

## 回归补充

- Mac `./scripts/verify.sh --build` 通过，仅构建。见 `build.log`。没有运行该正式 Bundle ID 的产物。
- Mac `./scripts/verify.sh --core` 通过 1369 项，见 `core.log`。新用例包括四类服务过滤、临时 ID、无效选择、已更改账户、缺失密码、只读取所选服务。
- Mac `./scripts/verify.sh --filter ReaderTransferSessionTests` 通过 1 项，见 `session.log`。Vision 内存识别实际生成的二维码，客户端从两行中只选 Miniflux。依次拒绝、确认前停用、重新启用并同意，前两次零读取，第三次只读 Miniflux。
- Mac `./scripts/verify.sh --feature` 共 137 项，115 通过，22 项需有窗口的杂志测试按默认矩阵跳过。见 `feature.log`。
- Papery 首轮 UI 结束后停止 Xcode 附加的系统诊断采集，保留失败结果。针对性复测两项均通过，见 `focused.log` 和 `focused.xcresult`。本轮 Cloud 四条均有通过记录，未经同轮全绿。未修改阅读器代码或测试断言。复测命令如下。

```sh
cd ../Papery
xcodebuild -project Papery.xcodeproj -scheme Papery -configuration Debug \
  -destination 'platform=iOS Simulator,id=F6CC802E-B921-470C-A572-02B738620D16' \
  -derivedDataPath .local/builds/simulator -resultBundlePath .local/evidence/reader-pairing/focused.xcresult \
  -parallel-testing-enabled NO -collect-test-diagnostics never -testPlan Full \
  -only-testing:PaperyUITests/ReaderRenderingUITests/testReaderToolbarActiveStates \
  -only-testing:PaperyUITests/CloudAccountUITests/testReaderServiceEntryAndDisabledSubmission \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- test
```

## 隔离 App 联调方法

只在 `build/reports/reader-pairing/` 新建两个 Debug 副本，测试代码不进入正式应用。用 `xcrun simctl create Papery-ReaderPairing-1227 com.apple.CoreSimulator.SimDeviceType.iPhone-15 com.apple.CoreSimulator.SimRuntime.iOS-27-3` 新建空白设备。以下是本轮使用的设备 ID 和路径，复现时创建自己的空白设备并替换 ID，不要将脚本指向日常设备。

- Mac 测试副本 `org.example.rss.qapair` 从真实 SettingsView 开始，AppStore 使用 testDatabase、独立 CFFIXED_USER_HOME 与随机命名空间的系统钥匙串。仅测试副本修改启动代码、钥匙串服务名和界面定位。通过测试窗口内控件的实际坐标投递鼠标事件。测试服务为 `aster.test` 和 `birch.test`，密码运行时随机生成。
- 模拟器副本 `org.example.papery.qapair` 使用独立测试域、独立 Keychain 和普通 Debug 权限。通过 XCUITest 操作侧栏、设置、阅读账户、扫码、勾选和重试。配对包、统一扫码路由、导入页、PaperStore、ReaderAPI 与本轮源码比对一致。
- Mac Vision 直接解码界面生成的 NSImage，测试副本在回环地址以单次内存连接把解码结果交给模拟器的 FeedScannerSheet.receive。先构造同一码的订阅用途变体并断言阅读账户入口拒绝，再传入原始结果。未使用摄像头、剪贴板、磁盘中转或深链。正式 App 不含这个入口。后续预览、选择、确认、收包通过应用自己的 Network.framework TLS-PSK 连接完成。
- 仅服务端响应由测试 URLProtocol 生成。模拟器仍走 ReaderAPI、逐账户验证、系统钥匙串和 PaperStore。模拟响应不覆盖服务端部署差异、实际外部网络和服务器 HTTPS 证书。Mac 原生测试告知的“送达”不能作为服务认证通过的依据。

### 联调排障

1. run-1 的临时签名与 Sparkle 团队不一致，进程未进入入口。改回项目开发签名并保留独立 Bundle ID。run-2 测试进程无法枚举 SwiftUI 辅助功能子节点，改为在测试副本为指定控件添加位置标记。
2. run-3 直接传二维码图片时，模拟器未进入预览。Mac Vision、Core Image 均能在内存识别发送端生成的图片。后续固定使用 Mac Vision 和模拟器扫码回调。没有把该轮超时当作取消成功。
3. run-4 已验证取消、拒绝、401 后单项重试。第四次按名称找开关误命中底层设置页，改用导入页标识。run-5 已验证整条传输和重复账户，附加同步检查按钮在可见区外，改为先滚动。以上调整只涉及测试副本。各轮可查 `run-N/mac.log`、`run-N/phone.log`、`run-N/phone.xcresult`。

### 本轮结果

最终 run-6 两个进程均退出 0，CloudAccountUITests.testPairLab 通过（53.109 秒）。[本机测试截图对照](../../build/reports/reader-pairing/run-6/index.html)以深色衬底呈现 Mac 窗口的透明图层。日志和 8 张模拟器截图在 `run-6/{mac.log,phone.log,phone.xcresult,shots/}`。Mac 仅在不显示配对码时截取测试窗口。

| 检查 | 实际结果 |
| --- | --- |
| 错用途及重连 | 四轮均先拒绝订阅用途，然后以当轮正确阅读账户码预览。取消及拒绝后重建连接。 |
| 第一次预览后在手机关闭 | Mac 无钥匙串读取。 |
| 第二次手机提交后在 Mac 拒绝 | Mac 无钥匙串读取，手机提示重新生成。 |
| 第三次选两项并批准 | 仅各读取一次 FreshRSS 和 Miniflux。Aster 成功，Birch 首次认证收到模拟 401。仅 Birch 出现重试按钮，重试通过。 |
| 第四次预览两项只选 Birch | Mac 只读 Miniflux。手机提示重复，未新增第三项。四轮合计三次密码读取。 |
| 手机首次同步及状态 | 读取两条隔离钥匙串记录并核对身份，检查测试偏好数据不含随机密码。两服务分别返回 ID 为 42、标题不同的文章。只将 Aster 标为已读、只给 Birch 加星，核对请求归属、回读状态和待发队列。服务均为 URLProtocol。 |
| 清理 | Mac 测试进程删除自己的钥匙串项目。手机检查完成后清理测试密钥。关闭并移除本次新建的专用模拟器，连同早期失败轮次的测试域一并清除。保留本机证据和调试副本。 |

### 本机测试副本命令

以下为本轮最终构建和启动的核心命令。独立副本只放在本机报告目录。Mac 测试入口位于 `mac/PaperRss/Sources/App/PaperRssApp.swift`，模拟器注入位于 `ios/Papery/Sources/FeedScannerView.swift`、`PaperyApp.swift` 和 `SettingsView.swift`，断言位于 `ios/UITests/CloudAccountUITests.swift`。保留的副本对应上述基线。本次执行使用独立目录、启动前校验两个 Bundle ID，并在 Mac 测试进程报告 READY 后执行手机测试。复测请用新目录和专用模拟器，避免覆盖证据。

```zsh
set -eu
R="$PWD/build/reports/reader-pairing"
xcodebuild \
  -project "$R/mac/PaperRss.xcodeproj" \
  -scheme PaperRss \
  -configuration Debug \
  -destination "platform=macOS,arch=arm64" \
  -derivedDataPath "$R/macBuild" \
  -disableAutomaticPackageResolution \
  -skipPackageUpdates \
  -jobs 4 CODE_SIGN_ENTITLEMENTS= PRODUCT_BUNDLE_IDENTIFIER=org.example.rss.qapair ONLY_ACTIVE_ARCH=YES build > "$R/fixture-mac-4.log" 2>&1
xcodebuild \
  -project "$R/ios/Papery.xcodeproj" \
  -scheme Papery \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=F6CC802E-B921-470C-A572-02B738620D16" \
  -derivedDataPath "$R/iosBuild" \
  -testPlan Full \
  -only-testing:PaperyUITests/CloudAccountUITests/testPairLab \
  -parallel-testing-enabled NO \
  -jobs 4 CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build-for-testing > "$R/fixture-ios-6.log" 2>&1
DEST="$R/run-6"
mkdir "$DEST"
mkdir "$DEST/home"
APP="$R/macBuild/Build/Products/Debug/PaperRss.app"
test "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" = "org.example.rss.qapair"
test "$(plutil -extract CFBundleIdentifier raw "$R/iosBuild/Build/Products/Debug-iphonesimulator/Papery.app/Info.plist")" = "org.example.papery.qapair"
env NSUnbufferedIO=YES CFFIXED_USER_HOME="$DEST/home" QA_REPORT="$DEST" "$APP/Contents/MacOS/PaperRss" > "$DEST/mac.log" 2>&1 &
sender=$!
for i in {1..35}; do
  if ! kill -0 "$sender" 2>/dev/null; then wait "$sender"; exit 1; fi
  if grep -q READY "$DEST/mac.log"; then break; fi
  sleep 1
done
set +e
xcodebuild test-without-building -xctestrun "$R/iosBuild/Build/Products/Papery_Full_iphonesimulator27.3-arm64.xctestrun" -destination 'platform=iOS Simulator,id=F6CC802E-B921-470C-A572-02B738620D16' -only-testing:PaperyUITests/CloudAccountUITests/testPairLab -collect-test-diagnostics never -parallel-testing-enabled NO -resultBundlePath "$DEST/phone.xcresult" > "$DEST/phone.log" 2>&1
phone=$?
wait "$sender"
mac=$?
set -e
echo "mac=$mac phone=$phone"
test "$mac" = 0
test "$phone" = 0
xcrun xcresulttool export attachments --path "$DEST/phone.xcresult" --output-path "$DEST/shots"
```

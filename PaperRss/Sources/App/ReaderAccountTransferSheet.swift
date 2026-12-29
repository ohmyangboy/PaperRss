#if os(macOS)
import AppKit
import CoreImage.CIFilterBuiltins
import PaperRssAITransfer
import SwiftUI
#if SWIFT_PACKAGE
import PaperRssCore
#endif

@MainActor
final class ReaderTransferSession: ObservableObject {
    enum Phase {
        case choosing, preparing, code(NSImage, Date), previewing, reviewing([AccountRecord]), sending
        case sent, interrupted, credentialsUnavailable
    }

    @Published private(set) var phase: Phase = .choosing
    private let server = PairingServer()
    private var approval: AsyncStream<Void>.Continuation?
    private var preparation: Task<Void, Never>?
    private var expiresAt: Date?

    func stop(_ next: Phase = .choosing) {
        preparation?.cancel()
        preparation = nil
        server.stop()
        approval?.finish()
        approval = nil
        expiresAt = nil
        phase = next
    }

    func begin(store: AppStore, selected: Set<String>) {
        stop(.preparing)
        server.onInvalidated = { [weak self] in self?.stop(.interrupted) }
        server.onConsumed = { [weak self] in self?.stop(.sent) }
        server.onReaderPreview = { [weak self] in self?.phase = .previewing }
        preparation = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                let transfer = try ReaderAccountTransfer(accounts: store.accounts, selected: selected)
                let offer = try await server.start(readers: transfer.manifest) { [weak self] ids in
                    guard let self else { throw CancellationError() }
                    return try await self.review(transfer, ids: ids, store: store)
                }
                try Task.checkCancellation()
                let filter = CIFilter.qrCodeGenerator()
                filter.message = Data(try offer.encodedQRCode().utf8)
                filter.correctionLevel = "M"
                guard let output = filter.outputImage,
                      let image = CIContext().createCGImage(output, from: output.extent) else {
                    throw TransferError.invalidCode
                }
                expiresAt = offer.expiresAt
                phase = .code(NSImage(cgImage: image, size: output.extent.size), offer.expiresAt)
            } catch {
                if !Task.isCancelled { stop(.interrupted) }
            }
        }
    }

    func approve() {
        guard case .reviewing = phase, let approval else { return }
        phase = .sending
        approval.yield()
        approval.finish()
        self.approval = nil
    }

    private func review(_ transfer: ReaderAccountTransfer, ids: [UUID], store: AppStore) async throws -> [ReaderLogin] {
        try Task.checkCancellation()
        let accounts = try transfer.requestedAccounts(ids, current: store.accounts)
        let decision = AsyncStream<Void>.makeStream()
        approval = decision.continuation
        phase = .reviewing(accounts)
        var iterator = decision.stream.makeAsyncIterator()
        guard await iterator.next() != nil else { throw CancellationError() }
        try Task.checkCancellation()
        let current = try await store.accountRepository.fetchAllAccounts()
        guard let expiresAt, expiresAt > Date() else { throw TransferError.expired }
        do {
            let values = try await transfer.logins(for: ids, current: current, credentials: store.credentialStore)
            try Task.checkCancellation()
            _ = try transfer.requestedAccounts(ids, current: await store.accountRepository.fetchAllAccounts())
            return values
        } catch {
            if !Task.isCancelled { stop(.credentialsUnavailable) }
            throw error
        }
    }
}

struct ReaderAccountTransferContent: View {
    @ObservedObject var store: AppStore
    @StateObject private var session = ReaderTransferSession()
    @State private var selected: Set<String> = []
    private let i18n = I18N.shared

    private var candidates: [AccountRecord] { ReaderAccountTransfer.candidates(in: store.accounts) }

    var body: some View {
        VStack(spacing: 12) {
            switch session.phase {
            case .choosing:
                chooser
            case .preparing, .sending:
                ProgressView()
            case .code(let image, let expiresAt):
                IPhoneTransferCode(image: image, expiresAt: expiresAt,
                    instruction: i18n.localized("用 Papery「从 Mac 扫码导入阅读账户」扫描", "Scan in Papery’s reader account settings"),
                    onExpire: { session.stop(.interrupted) })
                cancel
            case .previewing:
                Image(systemName: "iphone").font(.largeTitle)
                Text(i18n.localized("请在 iPhone 上选择要导入的账户", "Choose the accounts on your iPhone"))
                Text(i18n.localized("二维码已使用。确认发送前不会读取密码。", "QR code used. Passwords stay locked until you approve."))
                    .foregroundStyle(.secondary)
                cancel
            case .reviewing(let accounts):
                Text(i18n.localized("核对 iPhone 请求的账户", "Review the accounts requested by iPhone")).font(.headline)
                accountList(accounts, choosing: false)
                Text(i18n.localized("仅当请求来自你的 iPhone 时才发送。将从钥匙串读取以下所选账户的登录信息并加密发送。", "Only approve your own iPhone. The listed logins will be read from Keychain and sent over the encrypted connection."))
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button(i18n.localized("拒绝", "Decline")) { session.stop() }
                        .accessibilityIdentifier("readers.transfer.decline")
                    Spacer()
                    Button(countTitle("确认发送 %lld 个账户", "Send selected (%lld)", accounts.count)) { session.approve() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("readers.transfer.approve")
                }
            case .sent:
                Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                Text(i18n.localized("已送达，请在 iPhone 上查看各账户的验证结果。", "Delivered. Check each account’s verification result on iPhone."))
                    .accessibilityIdentifier("readers.transfer.sent")
                chooseAgain
            case .interrupted:
                Text(i18n.localized("配对未完成或已过期。请检查局域网连接，重新生成二维码。", "Pairing failed or expired. Check the local network and generate a new code."))
                chooseAgain
            case .credentialsUnavailable:
                Text(i18n.localized("无法读取所选登录信息，未发送密码。请检查账户和钥匙串，或单独选择一个账户重试。", "No passwords sent. Check the accounts and Keychain, or try one account at a time."))
                chooseAgain
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: candidates) { _, accounts in
            selected.formIntersection(accounts.filter { ReaderAccountTransfer.preview(for: $0) != nil }.map(\.id))
            switch session.phase {
            case .choosing, .sent: break
            default: session.stop(.interrupted)
            }
        }
        .onDisappear { session.stop() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            session.stop()
        }
    }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(i18n.localized("选择可在 iPhone 上预览的账户", "Choose accounts to preview on iPhone")).font(.headline)
            Text(i18n.localized("本地账户请用「导入订阅」。iCloud 通过同一 Apple ID 同步，不传输 Apple ID。", "Use Subscriptions for local feeds. iCloud syncs with the same Apple ID. No Apple ID is transferred."))
                .font(.callout).foregroundStyle(.secondary)
            if candidates.isEmpty {
                ContentUnavailableView(i18n.localized("没有可发送的账户", "No accounts to send"), systemImage: "person.crop.circle",
                    description: Text(i18n.localized("请先添加并启用 FreshRSS 或 Miniflux。", "Add and enable FreshRSS or Miniflux first.")))
            } else {
                accountList(candidates, choosing: true)
                HStack {
                    Text(i18n.localized("扫码后还需在 Mac 确认发送", "Approve on Mac after scanning"))
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(countTitle("生成配对码 (%lld)", "Create QR (%lld)", selected.count)) {
                        session.begin(store: store, selected: selected)
                    }
                    .disabled(selected.isEmpty)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("readers.transfer.generate")
                }
            }
        }
        .multilineTextAlignment(.leading)
    }

    private func accountList(_ accounts: [AccountRecord], choosing: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(accounts) { account in
                    let preview = ReaderAccountTransfer.preview(for: account)
                    HStack(spacing: 10) {
                        if choosing {
                            Toggle(account.displayName, isOn: Binding(get: { selected.contains(account.id) }, set: { checked in
                                if checked { selected.insert(account.id) } else { selected.remove(account.id) }
                            }))
                            .labelsHidden()
                            .disabled(preview == nil || (selected.count >= 32 && !selected.contains(account.id)))
                            .accessibilityIdentifier("readers.transfer.select." + account.id)
                        }
                        AccountProviderIcon(type: AccountType(rawValue: account.type) ?? .local)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(account.displayName).fontWeight(.medium)
                            if let preview {
                                Text(verbatim: preview.provider.title + " · " + (account.username ?? ""))
                                Text(verbatim: preview.endpoint).font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text(i18n.localized("请检查 HTTPS 地址、名称和用户名", "Check the HTTPS address, name and username"))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    if account.id != accounts.last?.id { Divider().padding(.horizontal, 12) }
                }
            }
        }
        .multilineTextAlignment(.leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private func countTitle(_ zh: String, _ en: String, _ count: Int) -> String {
        String(format: i18n.localized(zh, en), count)
    }

    private var cancel: some View {
        Button(i18n.localized("取消配对", "Cancel pairing")) { session.stop() }
            .accessibilityIdentifier("readers.transfer.cancel")
    }

    private var chooseAgain: some View {
        Button(i18n.localized("重新选择", "Choose again")) { session.stop() }
            .accessibilityIdentifier("readers.transfer.retry")
    }
}
#endif

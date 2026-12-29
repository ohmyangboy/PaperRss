import Foundation
import PaperRssAITransfer

/// Local account IDs and usernames stay on the Mac until the selected logins are released.
public struct ReaderAccountTransfer: Sendable {
    public let manifest: ReaderManifest
    private let sources: [UUID: AccountRecord]

    public static func candidates(in accounts: [AccountRecord]) -> [AccountRecord] {
        accounts.filter { account in
            account.isEnabled && !account.isArchived && AccountType(rawValue: account.type)?.readerVariant != nil
        }
    }

    public static func preview(for account: AccountRecord) -> ReaderAccountPreview? {
        guard account.isEnabled, !account.isArchived, let provider = ReaderProvider(rawValue: account.type),
              let address = account.endpointURL, let endpoint = try? provider.endpoint(address),
              let username = account.username, !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              username.utf8.count <= 1024 else { return nil }
        let row = ReaderAccountPreview(provider: provider, name: account.displayName, endpoint: endpoint.absoluteString)
        guard (try? ReaderManifest(accounts: [row]).validate()) != nil else { return nil }
        return row
    }

    public init(accounts: [AccountRecord], selected: Set<String>) throws {
        let selectedAccounts = accounts.filter { selected.contains($0.id) }
        guard selectedAccounts.count == selected.count, Set(selectedAccounts.map(\.id)) == selected else {
            throw TransferError.invalidSnapshot
        }
        let rows = try selectedAccounts.map { account in
            guard let row = Self.preview(for: account) else { throw TransferError.invalidSnapshot }
            return row
        }
        manifest = ReaderManifest(accounts: rows)
        try manifest.validate()
        sources = Dictionary(uniqueKeysWithValues: zip(rows.map(\.id), selectedAccounts))
    }

    /// Check the complete request and the live account bindings before touching any Keychain item.
    public func requestedAccounts(_ ids: [UUID], current: [AccountRecord]) throws -> [AccountRecord] {
        try manifest.validateSelection(ids)
        return try ids.map { id in
            guard let source = sources[id], current.contains(source) else { throw TransferError.invalidSnapshot }
            return source
        }
    }

    public func logins(for ids: [UUID], current: [AccountRecord], credentials: any CredentialStore) async throws -> [ReaderLogin] {
        let accounts = try requestedAccounts(ids, current: current)
        let values = try zip(ids, accounts).map { id, account in
            try Task.checkCancellation()
            guard let scope = AccountType(rawValue: account.type)?.readerVariant?.credentialScope,
                  let username = account.username,
                  let password = try credentials.password(for: scope, accountID: account.id) else {
                throw TransferError.invalidSnapshot
            }
            return ReaderLogin(id: id, username: username, password: password)
        }
        try Task.checkCancellation()
        try ReaderLogin.validate(values, selected: ids)
        return values
    }
}

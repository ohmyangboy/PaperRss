import Foundation
import PaperRssAITransfer
import XCTest
@testable import PaperRssCore

private final class AuditedCredentials: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var reads: [String] = []
    var requested: [String] { lock.withLock { reads } }

    func password(for scope: CredentialScope, accountID: String) throws -> String? {
        lock.withLock { reads.append(scope.rawValue + "/" + accountID) }
        return accountID == "missing" ? nil : UUID().uuidString
    }
    func savePassword(_ password: String, for scope: CredentialScope, accountID: String) throws { XCTFail() }
    func deleteCredentials(for scope: CredentialScope, accountID: String) throws { XCTFail() }
}

@MainActor
final class ReaderAccountTransferTests: XCTestCase {
    private func account(_ id: String, _ type: AccountType, enabled: Bool = true, archived: Bool = false) -> AccountRecord {
        AccountRecord(id: id, type: type.rawValue, displayName: "Test", endpointURL: "https://rss.example.org/sub/",
                      username: "private-name", isEnabled: enabled, isArchived: archived, createdAt: 1, updatedAt: 1)
    }

    func testOnlyEnabledReadersWithCompatibleEndpointsCanBeOffered() throws {
        let active = account("eligible", .freshRSS)
        let excluded = [account("local", .local), account("cloud", .iCloud), account("archive", .freshRSS, archived: true),
                        account("disabled", .miniflux, enabled: false)]
        XCTAssertEqual(ReaderAccountTransfer.candidates(in: excluded + [active]), [active])
        for entry in excluded {
            XCTAssertThrowsError(try ReaderAccountTransfer(accounts: [entry], selected: [entry.id]))
        }
        for url in ["http://rss.example.org", "https://user@rss.example.org", "https://rss.example.org?query=1"] {
            var invalid = active
            invalid.endpointURL = url
            XCTAssertNil(ReaderAccountTransfer.preview(for: invalid))
        }
        XCTAssertThrowsError(try ReaderAccountTransfer(accounts: [active], selected: []))
        let many = (1...33).map { account(String($0), .freshRSS) }
        XCTAssertThrowsError(try ReaderAccountTransfer(accounts: many, selected: Set(many.map(\.id))))
    }

    func testEphemeralPreviewAndStrictSubsetOnlyReadRequestedScope() async throws {
        let accounts = [account("source-A", .freshRSS), account("source-B", .miniflux), account("excluded", .miniflux)]
        let vault = AuditedCredentials()
        let transfer = try ReaderAccountTransfer(accounts: accounts, selected: ["source-A", "source-B"])
        let rows = transfer.manifest.accounts
        XCTAssertEqual(rows.map(\.endpoint), ["https://rss.example.org/sub/api/greader.php", "https://rss.example.org/sub"])
        let data = String(decoding: try JSONEncoder().encode(transfer.manifest), as: UTF8.self)
        for field in ["source-A", "source-B", "private-name", "excluded", "username", "password"] {
            XCTAssertFalse(data.contains(field))
        }
        let another = try ReaderAccountTransfer(accounts: accounts, selected: ["source-A", "source-B"])
        XCTAssertTrue(Set(another.manifest.accounts.map(\.id)).isDisjoint(with: rows.map(\.id)))
        let request = [rows[1].id]
        XCTAssertEqual(try transfer.requestedAccounts(request, current: accounts), [accounts[1]])
        XCTAssertTrue(vault.requested.isEmpty)
        let values = try await transfer.logins(for: request, current: accounts, credentials: vault)
        XCTAssertEqual(values.map(\.id), request)
        XCTAssertEqual(vault.requested, ["miniflux/source-B"])
    }

    func testValidateEntireSelectionAndAccountBindingBeforeAnyLookup() async throws {
        let first = account("first", .freshRSS)
        let second = account("second", .miniflux)
        let transfer = try ReaderAccountTransfer(accounts: [first, second], selected: ["first", "second"])
        let ids = transfer.manifest.accounts.map(\.id)
        let vault = AuditedCredentials()
        var moved = second
        moved.endpointURL = "https://other.example.org"
        for (request, current) in [(ids, [first, moved]), (ids, [first]), ([], [first, second]),
                                   ([ids[0], ids[0]], [first]), ([ids[0], UUID()], [first])] {
            do { _ = try await transfer.logins(for: request, current: current, credentials: vault); XCTFail() }
            catch { XCTAssertEqual(error as? TransferError, .invalidSnapshot) }
        }
        XCTAssertTrue(vault.requested.isEmpty)
    }

    func testMissingPasswordFailsClosedAndAllowsNewSingleSelection() async throws {
        let accounts = [account("missing", .miniflux), account("working", .freshRSS)]
        let vault = AuditedCredentials()
        let both = try ReaderAccountTransfer(accounts: accounts, selected: ["missing", "working"])
        do {
            _ = try await both.logins(for: both.manifest.accounts.map(\.id), current: accounts, credentials: vault)
            XCTFail()
        } catch { XCTAssertEqual(error as? TransferError, .invalidSnapshot) }
        let one = try ReaderAccountTransfer(accounts: accounts, selected: ["working"])
        let values = try await one.logins(for: one.manifest.accounts.map(\.id), current: accounts, credentials: vault)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(vault.requested, ["miniflux/missing", "freshRSS/working"])
    }
}

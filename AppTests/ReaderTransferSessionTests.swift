#if os(macOS)
import AppKit
import PaperRssAITransfer
import PaperRssCore
import Vision
import XCTest
@testable import PaperRssDesktop

private final class TransferTestVault: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var accesses: [String] = []
    var reads: [String] { lock.withLock { accesses } }
    func password(for scope: CredentialScope, accountID: String) throws -> String? {
        lock.withLock { accesses.append(scope.rawValue + "/" + accountID) }
        return UUID().uuidString
    }
    func savePassword(_ password: String, for scope: CredentialScope, accountID: String) throws { XCTFail() }
    func deleteCredentials(for scope: CredentialScope, accountID: String) throws { XCTFail() }
}

@MainActor
final class ReaderTransferSessionTests: XCTestCase {
    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw TransferError.timedOut
    }

    private func decode(_ code: NSImage) throws -> PairingOffer {
        let canvas = NSImage(size: NSSize(width: 768, height: 768))
        canvas.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: canvas.size).fill()
        NSGraphicsContext.current?.imageInterpolation = .none
        code.draw(in: NSRect(x: 50, y: 50, width: 668, height: 668))
        canvas.unlockFocus()
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(data: XCTUnwrap(canvas.tiffRepresentation)).perform([request])
        return try PairingOffer.parseQRCode(XCTUnwrap(request.results?.first?.payloadStringValue))
    }

    func testScannedSelectionWaitsForMacAndRechecksAccountBeforeReading() async throws {
        let vault = TransferTestVault()
        let database = AppDatabase(feeds: [], entries: [], articleCaches: [:], readingStates: [:],
                                   artifacts: [], llmConfiguration: .default)
        let store = AppStore(testDatabase: database, credentialStore: vault)
        for (index, name) in ["freshRSS", "miniflux"].enumerated() {
            try await store.accountRepository.saveAccount(AccountRecord(
                id: name, type: name, displayName: name, endpointURL: "https://example.org", username: "sample",
                createdAt: Double(index), updatedAt: 1))
        }
        store.reloadState()
        let sender = ReaderTransferSession()
        defer { sender.stop() }
        for attempt in 1...3 {
            sender.begin(store: store, selected: ["freshRSS", "miniflux"])
            try await waitFor { if case .preparing = sender.phase { return false }; return true }
            guard case .code(let image, _) = sender.phase else {
                let check = PairingServer()
                defer { check.stop() }
                do {
                    _ = try await check.start(subscriptions: .init(sourceID: "test", sourceName: "test",
                                                                   accountName: "test", feeds: [], folders: []))
                } catch TransferError.noLocalNetwork { throw XCTSkip("No LAN for TLS test") }
                return XCTFail("No QR")
            }
            let receiver = ReaderPairingSession(offer: try decode(image))
            let list = try await receiver.preview()
            let selected = try XCTUnwrap(list.accounts.first { $0.provider == .miniflux })
            let reply = Task { try await receiver.confirm([selected.id]) }
            try await waitFor { if case .reviewing = sender.phase { return true }; return false }
            guard case .reviewing(let rows) = sender.phase else { return XCTFail() }
            XCTAssertEqual(rows.map(\.id), ["miniflux"])
            XCTAssertTrue(vault.reads.isEmpty)
            if attempt == 1 {
                sender.stop()
            } else {
                if attempt == 2 {
                    try await store.accountRepository.updateAccountEnabled(id: "miniflux", isEnabled: false)
                }
                sender.approve()
            }
            if attempt < 3 {
                do { _ = try await reply.value; XCTFail("Unexpected release") } catch {}
                XCTAssertTrue(vault.reads.isEmpty)
                if attempt == 2 {
                    try await store.accountRepository.updateAccountEnabled(id: "miniflux", isEnabled: true)
                    store.reloadState()
                }
            } else {
                let values = try await reply.value
                XCTAssertEqual(values.map(\.id), [selected.id])
                XCTAssertEqual(vault.reads, ["miniflux/miniflux"])
                try await waitFor { if case .sent = sender.phase { return true }; return false }
            }
        }
    }
}
#endif

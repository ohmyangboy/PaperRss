import XCTest
import CoreGraphics
import ImageIO
@testable import PaperRssCore

private actor ThumbnailLoaderProbe {
    private(set) var calls = 0
    private(set) var active = 0
    private(set) var peak = 0
    let data: Data
    let delay: Duration
    init(data: Data, delay: Duration = .milliseconds(40)) { self.data = data; self.delay = delay }
    func load(_ request: ArticleThumbnailRequest) async throws -> Data {
        calls += 1
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        try await Task.sleep(for: delay)
        return data
    }
}

@MainActor
final class ArticleThumbnailStoreTests: XCTestCase {
    private func png(width: Int = 800, height: Int = 400) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.6, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ArticleThumbnailTests-\(UUID())")
    }
    private func request(_ suffix: String = "image", account: String = "local", size: Int = 120) -> ArticleThumbnailRequest {
        .init(accountID: account, url: URL(string: "https://cdn.example/\(suffix).png")!, pixelSize: size)
    }
    private func waitForCalls(_ count: Int, probe: ThumbnailLoaderProbe) async throws {
        for _ in 0..<200 {
            if await probe.calls >= count { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for the deterministic test loader")
    }

    func testVisibleDuplicateRequestsCoalesceAndMemoryHitsAreSynchronous() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ThumbnailLoaderProbe(data: try png())
        let store = ArticleThumbnailStore(directory: directory, loader: { try await probe.load($0) })
        let request = request()
        async let first = store.image(for: request)
        async let second = store.image(for: request)
        let (a, b) = try await (first, second)
        XCTAssertTrue(a === b)
        XCTAssertLessThanOrEqual(max(a.image.width, a.image.height), 160)
        XCTAssertTrue(store.cachedImage(for: request) === a)
        let calls = await probe.calls
        XCTAssertEqual(calls, 1)
    }

    func testAccountAndSizeKeysAreIsolated() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ThumbnailLoaderProbe(data: try png())
        let store = ArticleThumbnailStore(directory: directory, loader: { try await probe.load($0) })
        _ = try await store.image(for: request(account: "one"))
        XCTAssertNil(store.cachedImage(for: request(account: "two")))
        _ = try await store.image(for: request(account: "two"))
        _ = try await store.image(for: request(account: "one", size: 500))
        let calls = await probe.calls
        XCTAssertEqual(calls, 3)
        XCTAssertNotEqual(request(account: "one").cacheKey, request(account: "two").cacheKey)
    }

    func testDiskHitAfterRestartDoesNotNeedTheNetwork() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ThumbnailLoaderProbe(data: try png())
        let request = request()
        let store = ArticleThumbnailStore(directory: directory, loader: { try await probe.load($0) })
        _ = try await store.image(for: request)
        let restarted = ArticleThumbnailStore(directory: directory, loader: { _ in
            XCTFail("Decoded disk entry should have been used")
            throw URLError(.notConnectedToInternet)
        })
        let image = try await restarted.image(for: request)
        XCTAssertLessThanOrEqual(image.image.width, 160)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(files.count, 1)
        XCTAssertTrue(files[0].hasSuffix(".jpg"))
    }

    func testFullDiskCacheEvictsOldestAcrossSuccessiveWrites() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try png(width: 200, height: 160)
        for index in 0..<1024 {
            let url = directory.appendingPathComponent("old-\(index).jpg")
            try data.write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))],
                                                  ofItemAtPath: url.path)
        }
        let store = ArticleThumbnailStore(directory: directory) { _ in data }
        let start = ProcessInfo.processInfo.systemUptime
        for index in 0..<40 {
            _ = try await store.image(for: request("new-\(index)"))
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        XCTAssertEqual(names.count, 1024)
        XCTAssertFalse(names.contains("old-39.jpg"))
        XCTAssertTrue(names.contains("old-40.jpg"))
        XCTAssertTrue(names.contains(request("new-39").cacheKey + ".jpg"))
        print(String(format: "ENTRY_CACHE files=1024 newImages=40 elapsedMS=%.1f", elapsed * 1000))
    }

    func testDiskByteLimitCountsReplacementsOnceAndDetectsExternalChanges() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let data = try png(width: 200, height: 160)
        let fm = FileManager.default
        func file(_ suffix: String) -> URL {
            directory.appendingPathComponent(request(suffix).cacheKey + ".jpg")
        }
        let initial = ArticleThumbnailStore(directory: directory) { _ in data }
        _ = try await initial.image(for: request("expired"))
        let encoded = try Data(contentsOf: file("expired"))
        let old = Date().addingTimeInterval(-8 * 24 * 3600)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: file("expired").path)
        let store = ArticleThumbnailStore(directory: directory, diskLimit: 2 * encoded.count) { _ in data }
        _ = try await store.image(for: request("second"))
        _ = try await store.image(for: request("expired"))
        XCTAssertTrue(fm.fileExists(atPath: file("second").path), "Replacing an expired key must not double-charge its bytes")
        _ = try await store.image(for: request("third"))
        XCTAssertFalse(fm.fileExists(atPath: file("second").path))
        XCTAssertTrue(fm.fileExists(atPath: file("expired").path))

        // Another store can change the directory while this one is alive.
        try encoded.write(to: file("external"))
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: file("external").path)
        _ = try await store.image(for: request("fourth"))
        XCTAssertFalse(fm.fileExists(atPath: file("external").path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: directory.path).count, 2)
    }

    #if os(macOS)
    func testLockedOldestThumbnailDoesNotBlockFurtherEviction() async throws {
        let directory = temporaryDirectory()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: directory) }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let locked = directory.appendingPathComponent("locked.jpg")
        let other = directory.appendingPathComponent("evictable.jpg")
        let data = try png(width: 200, height: 160)
        let limit = 16 * 1024
        try Data(count: limit / 2).write(to: locked)
        try Data(count: limit / 2).write(to: other)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: locked.path)
        try fm.setAttributes([.immutable: true], ofItemAtPath: locked.path)
        defer { try? fm.setAttributes([.immutable: false], ofItemAtPath: locked.path) }
        let store = ArticleThumbnailStore(directory: directory, diskLimit: limit) { _ in data }
        _ = try await store.image(for: request("fresh"))
        XCTAssertTrue(fm.fileExists(atPath: locked.path))
        XCTAssertFalse(fm.fileExists(atPath: other.path))
        XCTAssertTrue(fm.fileExists(atPath: directory.appendingPathComponent(request("fresh").cacheKey + ".jpg").path))
    }
    #endif

    func testConcurrentDownloadsAreBounded() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ThumbnailLoaderProbe(data: try png(), delay: .milliseconds(50))
        let store = ArticleThumbnailStore(directory: directory, maximumConcurrent: 2, loader: { try await probe.load($0) })
        let requests = (0..<10).map { request("image-\($0)") }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for request in requests { group.addTask { _ = try await store.image(for: request) } }
            try await group.waitForAll()
        }
        let peak = await probe.peak
        let calls = await probe.calls
        XCTAssertLessThanOrEqual(peak, 2)
        XCTAssertEqual(calls, 10)
    }

    func testDisableCancelsQueuedRequestsAndDoesNotPoisonFutureLoads() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ThumbnailLoaderProbe(data: try png(), delay: .milliseconds(150))
        let store = ArticleThumbnailStore(directory: directory, maximumConcurrent: 1, loader: { try await probe.load($0) })
        let firstRequest = request("first"), queuedRequest = request("queued")
        let first = Task { try await store.image(for: firstRequest) }
        try await waitForCalls(1, probe: probe)
        let queued = Task { try await store.image(for: queuedRequest) }
        // Let the second subscriber enter the gate, not the downloader.
        for _ in 0..<20 { await Task.yield() }
        await store.cancelAll()
        first.cancel()
        queued.cancel()
        do { _ = try await first.value; XCTFail("Active request was not cancelled") } catch {}
        do { _ = try await queued.value; XCTFail("Queued request was not cancelled") } catch {}
        let before = await probe.calls
        XCTAssertEqual(before, 1)
        _ = try await store.image(for: firstRequest)
        let after = await probe.calls
        XCTAssertEqual(after, 2, "Cancellation must not create a negative cache entry")
    }

    func testFailureMemoryAvoidsRepeatedBrokenImageRequests() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ThumbnailLoaderProbe(data: Data("not an image".utf8))
        let store = ArticleThumbnailStore(directory: directory, loader: { try await probe.load($0) })
        for _ in 0..<2 {
            do { _ = try await store.image(for: request()); XCTFail("Invalid image accepted") } catch {}
        }
        let calls = await probe.calls
        XCTAssertEqual(calls, 1)
        XCTAssertNil(store.cachedImage(for: request()))
    }

    func testUnsafeURLNeverReachesLoader() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ArticleThumbnailStore(directory: directory, loader: { _ in
            XCTFail("Unsafe URL reached the network loader")
            return Data()
        })
        for raw in ["file:///etc/passwd", "https://username:password@example.com/photo"] {
            let request = ArticleThumbnailRequest(accountID: "local", url: URL(string: raw)!, pixelSize: 80)
            do { _ = try await store.image(for: request); XCTFail("Unsafe URL accepted") } catch {}
        }
    }

    func testDecodeRejectsOversizeAndTrackingPixel() throws {
        XCTAssertThrowsError(try ArticleThumbnailStore.decode(Data(count: ArticleThumbnailStore.maximumDownloadBytes + 1), pixelSize: 160))
        XCTAssertThrowsError(try ArticleThumbnailStore.decode(png(width: 1, height: 1), pixelSize: 160))
        XCTAssertThrowsError(try ArticleThumbnailStore.decode(Data("<html>Not image</html>".utf8), pixelSize: 160))
    }

    func testCrossPixelSizeFallbackReusesExistingMemoryCache() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let probe = ThumbnailLoaderProbe(data: try png())
        let store = ArticleThumbnailStore(directory: directory, loader: { try await probe.load($0) })
        let smallRequest = request("img", account: "acc", size: 160)
        let largeRequest = request("img", account: "acc", size: 1280)

        _ = try await store.image(for: smallRequest)
        XCTAssertNotNil(store.cachedImage(for: smallRequest))
        XCTAssertNil(store.cachedImage(for: largeRequest))
        XCTAssertNotNil(store.cachedImage(for: largeRequest, allowFuzzySize: true))
    }
}

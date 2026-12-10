import XCTest
@testable import HongGuo

final class HGFormatTests: XCTestCase {
    func testCountBoundaries() {
        XCTAssertEqual(HGFormat.count(0), "0")
        XCTAssertEqual(HGFormat.count(9_999), "9999")
        XCTAssertEqual(HGFormat.count(10_000), "1万")
        XCTAssertEqual(HGFormat.count(99_999), "9万")
        XCTAssertEqual(HGFormat.count(100_000_000), "1.0亿")
        XCTAssertEqual(HGFormat.count(-1), "-1")
    }

    func testPlays() {
        XCTAssertEqual(HGFormat.plays(9_999), "9999播放")
        XCTAssertEqual(HGFormat.plays(12_345), "1万播放")
    }
}

final class HGPlaybackLauncherTests: XCTestCase {
    private func series(_ id: String = "s1") -> HGSeries {
        HGSeries(series_id: id, series_title: "旧标题", cover: nil, episode_count: nil, description: nil)
    }

    private func detail(_ id: String = "s1", count: Int = 3) -> HGDetail {
        HGDetail(series_id: id, series_title: "新标题", cover: "cover", description: "intro",
                 episodes: (0..<count).map { HGEpisode(vid: "v\($0)", number: $0 + 1, locked: nil) })
    }

    func testMergeFillsMissingFieldsAndClampsIndex() {
        let merged = HGPlaybackLauncher.merge(series(), merging: detail())
        XCTAssertEqual(merged.series_title, "旧标题")
        XCTAssertEqual(merged.episode_count, 3)
        XCTAssertEqual(merged.cover, "cover")
        XCTAssertEqual(merged.description, "intro")

        let r = HGPlaybackLauncher.request(series: series(), detail: detail(), index: 99, startAt: -5)
        XCTAssertEqual(r.index, 2)
        XCTAssertEqual(r.startAt, 0)
    }

    func testResumeUsesProgress() {
        let progress = HGLibrary.Progress(series: series(), episodeIndex: 1, position: 42, updatedAt: Date())
        let r = HGPlaybackLauncher.request(series: series(), detail: detail(), progress: progress)
        XCTAssertEqual(r.index, 1)
        XCTAssertEqual(r.startAt, 42)
    }
}

final class HGTTLCacheTests: XCTestCase {
    func testExpiryAndCapacity() async {
        let cache = HGTTLCache<String, Int>(ttl: 0.05, maxCount: 2)
        cache.insert(1, for: "a")
        XCTAssertEqual(cache.value(for: "a"), 1)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertNil(cache.value(for: "a"))

        cache.insert(1, for: "a")
        cache.insert(2, for: "b")
        cache.insert(3, for: "c")
        XCTAssertLessThanOrEqual(cache.count, 2)
    }
}

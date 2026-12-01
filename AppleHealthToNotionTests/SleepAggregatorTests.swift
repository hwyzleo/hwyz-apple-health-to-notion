import XCTest
@testable import AppleHealthToNotion

final class SleepAggregatorTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    func testMergesOverlappingSourcesAndComputesStages() {
        let samples: [SleepStageSample] = [
            SleepStageSample(start: date(1, 1, 23), end: date(1, 2, 7), stage: .core, source: "Apple Watch"),
            SleepStageSample(start: date(1, 1, 23, 30), end: date(1, 2, 6, 30), stage: .core, source: "iPhone"),
            SleepStageSample(start: date(1, 2, 1), end: date(1, 2, 2), stage: .deep, source: "Apple Watch"),
            SleepStageSample(start: date(1, 2, 5), end: date(1, 2, 5, 30), stage: .rem, source: "Apple Watch"),
            SleepStageSample(start: date(1, 2, 6), end: date(1, 2, 6, 30), stage: .awake, source: "Apple Watch"),
            SleepStageSample(start: date(1, 1, 22, 45), end: date(1, 2, 7, 15), stage: .inBed, source: "Apple Watch")
        ]

        let sessions = SleepAggregator.sessions(from: samples, calendar: calendar)
        XCTAssertEqual(sessions.count, 1)
        let session = try! XCTUnwrap(sessions.first)
        XCTAssertEqual(session.day, "2026-01-02")
        XCTAssertEqual(session.asleepMinutes, 480)
        XCTAssertEqual(session.deepMinutes, 60)
        XCTAssertEqual(session.coreMinutes, 480)
        XCTAssertEqual(session.remMinutes, 30)
        XCTAssertEqual(session.awakeMinutes, 30)
        XCTAssertEqual(session.inBedMinutes, 510)
        XCTAssertEqual(session.start, date(1, 1, 23))
        XCTAssertEqual(session.end, date(1, 2, 7))
    }

    func testSeparatesNapsByWakeDay() {
        let samples: [SleepStageSample] = [
            SleepStageSample(start: date(1, 1, 13), end: date(1, 1, 14), stage: .core, source: "Apple Watch"),
            SleepStageSample(start: date(1, 2, 1), end: date(1, 2, 2), stage: .deep, source: "Apple Watch")
        ]
        let sessions = SleepAggregator.sessions(from: samples, calendar: calendar)
        XCTAssertEqual(sessions.map(\.day), ["2026-01-01", "2026-01-02"])
    }

    func testIgnoresEmptyIntervals() {
        let samples: [SleepStageSample] = [
            SleepStageSample(start: date(1, 1, 10), end: date(1, 1, 10), stage: .core, source: "Apple Watch")
        ]
        XCTAssertTrue(SleepAggregator.sessions(from: samples, calendar: calendar).isEmpty)
    }
}

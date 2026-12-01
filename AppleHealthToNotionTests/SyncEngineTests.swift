import XCTest
@testable import AppleHealthToNotion

final class SyncEngineTests: XCTestCase {
    func testSecondSyncDoesNotCreateDuplicate() async throws {
        let notion = FakeNotion()
        let stateStore = MemoryStateStore()
        let record = TestFixtures.daily()
        let provider = FakeProvider { _, _ in TestFixtures.changes(records: [record], anchors: [.steps: Data([1])]) }
        let engine = SyncEngine(provider: provider, notion: notion, stateStore: stateStore, databases: TestFixtures.databases)

        let first = await engine.sync(types: [.steps], startDate: .now, forceFullScan: false)
        XCTAssertEqual(first.created, 1)
        XCTAssertEqual(first.failed, 0)
        let observed1 = await notion.pageCount()
        XCTAssertEqual(observed1, 1)

        let second = await engine.sync(types: [.steps], startDate: .now, forceFullScan: false)
        XCTAssertEqual(second.created, 0)
        XCTAssertEqual(second.unchanged, 1)
        let observed2 = await notion.pageCount()
        XCTAssertEqual(observed2, 1)
    }

    func testChangedContentUpdatesExistingPage() async throws {
        let notion = FakeNotion()
        let stateStore = MemoryStateStore()
        let engine = SyncEngine(
            provider: FakeProvider { _, _ in TestFixtures.changes(records: [TestFixtures.daily(steps: 8_000)]) },
            notion: notion,
            stateStore: stateStore,
            databases: TestFixtures.databases
        )
        _ = await engine.sync(types: [.steps], startDate: .now, forceFullScan: false)

        let changed = SyncEngine(
            provider: FakeProvider { _, _ in TestFixtures.changes(records: [TestFixtures.daily(steps: 9_500)]) },
            notion: notion,
            stateStore: stateStore,
            databases: TestFixtures.databases
        )
        let result = await changed.sync(types: [.steps], startDate: .now, forceFullScan: false)
        XCTAssertEqual(result.updated, 1)
        let observed3 = await notion.pageCount()
        XCTAssertEqual(observed3, 1)
    }

    func testUnknownCreateResultIsReconciledOnRetry() async throws {
        let notion = FakeNotion()
        let stateStore = MemoryStateStore()
        let record = TestFixtures.daily()
        let provider = FakeProvider { _, _ in TestFixtures.changes(records: [record], anchors: [.steps: Data([9])]) }
        let engine = SyncEngine(provider: provider, notion: notion, stateStore: stateStore, databases: TestFixtures.databases)

        await notion.setCreateErrorAfterPersist(URLError(.timedOut))
        let failed = await engine.sync(types: [.steps], startDate: .now, forceFullScan: false)
        XCTAssertEqual(failed.failed, 1)
        let observed4 = await notion.pageCount()
        XCTAssertEqual(observed4, 1)
        XCTAssertTrue(stateStore.state.anchors.isEmpty, "写入未确认时不得推进 Anchor")

        await notion.clearCreateError()
        let retried = await engine.sync(types: [.steps], startDate: .now, forceFullScan: false)
        XCTAssertEqual(retried.updated, 1)
        XCTAssertEqual(retried.created, 0)
        let observed5 = await notion.pageCount()
        XCTAssertEqual(observed5, 1)
        XCTAssertEqual(stateStore.state.anchors[HealthDataType.steps.rawValue], Data([9]))
    }

    func testFailureDoesNotAdvanceAnchor() async throws {
        let notion = FakeNotion()
        await notion.setCreateError(URLError(.notConnectedToInternet))
        let stateStore = MemoryStateStore()
        let provider = FakeProvider { _, _ in
            TestFixtures.changes(records: [TestFixtures.daily()], anchors: [.steps: Data([2])])
        }
        let engine = SyncEngine(provider: provider, notion: notion, stateStore: stateStore, databases: TestFixtures.databases)

        let result = await engine.sync(types: [.steps], startDate: .now, forceFullScan: false)
        XCTAssertEqual(result.failed, 1)
        XCTAssertFalse(result.errors.isEmpty)
        XCTAssertNil(stateStore.state.anchors[HealthDataType.steps.rawValue])
        XCTAssertTrue(stateStore.state.pageMappings.isEmpty)
    }

    func testDuplicateSyncKeyStopsWrites() async throws {
        let notion = FakeNotion()
        let record = TestFixtures.sleep()
        await notion.insertDuplicate(
            databaseID: TestFixtures.databases.sleep,
            syncKey: record.syncKey,
            hash: NotionRecordMapper.expectedHash(for: record)
        )
        await notion.insertDuplicate(
            databaseID: TestFixtures.databases.sleep,
            syncKey: record.syncKey,
            hash: "other-hash"
        )
        let stateStore = MemoryStateStore()
        let provider = FakeProvider { _, _ in TestFixtures.changes(records: [record], anchors: [.sleep: Data([3])]) }
        let engine = SyncEngine(provider: provider, notion: notion, stateStore: stateStore, databases: TestFixtures.databases)

        let result = await engine.sync(types: [.sleep], startDate: .now, forceFullScan: false)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(result.created, 0)
        let observed6 = await notion.pageCount()
        XCTAssertEqual(observed6, 2)
        XCTAssertNil(stateStore.state.anchors[HealthDataType.sleep.rawValue])
    }

    func testDeletedSampleMarksPageWithoutRemovingIt() async throws {
        let notion = FakeNotion()
        let stateStore = MemoryStateStore()
        let record = TestFixtures.sleep()
        let key = record.syncKey
        let createEngine = SyncEngine(
            provider: FakeProvider { _, _ in TestFixtures.changes(records: [record], anchors: [.sleep: Data([1])]) },
            notion: notion,
            stateStore: stateStore,
            databases: TestFixtures.databases
        )
        _ = await createEngine.sync(types: [.sleep], startDate: .now, forceFullScan: false)
        let activeStatus = await notion.pageStatus(syncKey: key)
        XCTAssertEqual(activeStatus, "Active")

        let deleteEngine = SyncEngine(
            provider: FakeProvider { _, _ in TestFixtures.changes(records: [], anchors: [.sleep: Data([1])], deleted: [key]) },
            notion: notion,
            stateStore: stateStore,
            databases: TestFixtures.databases
        )
        let result = await deleteEngine.sync(types: [.sleep], startDate: .now, forceFullScan: false)
        XCTAssertEqual(result.markedDeleted, 1)
        let observed7 = await notion.pageCount()
        XCTAssertEqual(observed7, 1)
        let deletedStatus = await notion.pageStatus(syncKey: key)
        XCTAssertEqual(deletedStatus, "Deleted")
    }

    func testDeletedDailyRecordIsMarkedDeleted() async throws {
        let notion = FakeNotion()
        let stateStore = MemoryStateStore()
        let record = TestFixtures.daily(steps: nil, distance: nil, energy: nil, exercise: nil)
        let engine = SyncEngine(
            provider: FakeProvider { _, _ in TestFixtures.changes(records: [record], anchors: [.steps: Data([1])]) },
            notion: notion,
            stateStore: stateStore,
            databases: TestFixtures.databases
        )
        let result = await engine.sync(types: [.steps], startDate: .now, forceFullScan: false)
        XCTAssertEqual(result.created, 1)
        let dailyStatus = await notion.pageStatus(syncKey: record.syncKey)
        XCTAssertEqual(dailyStatus, "Deleted")
    }

    func testSelectedDailyMetricWithoutSamplesProducesWarning() async throws {
        let notion = FakeNotion()
        let stateStore = MemoryStateStore()
        let record = TestFixtures.daily()
        let provider = FakeProvider { _, _ in
            HealthChangeSet(
                records: [record],
                dailySampleDays: [
                    .steps: ["sample-1": "2026-01-01"],
                    .restingHeartRate: [:]
                ]
            )
        }
        let engine = SyncEngine(provider: provider, notion: notion, stateStore: stateStore, databases: TestFixtures.databases)

        let result = await engine.sync(types: [.steps, .restingHeartRate], startDate: .now, forceFullScan: false)
        let warnings = try XCTUnwrap(result.warnings)
        XCTAssertTrue(warnings.contains { $0.contains("静息心率") })
        XCTAssertFalse(warnings.contains { $0.contains("步数") })
        XCTAssertEqual(result.failed, 0, "无样本只是提示，不应计为失败")
    }

    func testDailyMetricsWithSamplesProduceNoWarning() async {
        let notion = FakeNotion()
        let stateStore = MemoryStateStore()
        let provider = FakeProvider { _, _ in
            HealthChangeSet(
                records: [TestFixtures.daily()],
                dailySampleDays: [
                    .steps: ["sample-1": "2026-01-01"],
                    .restingHeartRate: ["sample-2": "2026-01-01"]
                ]
            )
        }
        let engine = SyncEngine(provider: provider, notion: notion, stateStore: stateStore, databases: TestFixtures.databases)

        let result = await engine.sync(types: [.steps, .restingHeartRate], startDate: .now, forceFullScan: false)
        XCTAssertNil(result.warnings)
    }

    func testNutritionRecordGoesToNutritionDatabase() async {
        let notion = FakeNotion()
        let stateStore = MemoryStateStore()
        let record = TestFixtures.nutrition()
        let provider = FakeProvider { _, _ in
            HealthChangeSet(records: [record], dailySampleDays: [.water: ["sample-1": "2026-01-01"]])
        }
        let engine = SyncEngine(provider: provider, notion: notion, stateStore: stateStore, databases: TestFixtures.databases)

        let result = await engine.sync(types: [.water], startDate: .now, forceFullScan: false)
        XCTAssertEqual(result.created, 1)
        XCTAssertEqual(result.failed, 0)
        XCTAssertNil(result.warnings)
        let databaseID = await notion.databaseID(for: record.syncKey)
        XCTAssertEqual(databaseID, "db-nutrition")
    }

    func testOneTypeFailureDoesNotBlockAnotherType() async throws {
        let notion = FakeNotion()
        let stateStore = MemoryStateStore()
        let daily = TestFixtures.daily()
        let sleep = TestFixtures.sleep()
        struct PartialFailure: Error {}
        let provider = FakeProvider { types, _ in
            if types.contains(.steps) {
                return TestFixtures.changes(records: [daily], anchors: [.steps: Data([1])])
            }
            return TestFixtures.changes(records: [sleep], anchors: [.sleep: Data([2])])
        }
        let engine = SyncEngine(provider: provider, notion: notion, stateStore: stateStore, databases: TestFixtures.databases)

        await notion.setCreateErrorOnDatabase("db-daily", error: PartialFailure())
        let result = await engine.sync(types: [.steps, .sleep], startDate: .now, forceFullScan: false)

        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(result.created, 1)
        let observed8 = await notion.pageCount()
        XCTAssertEqual(observed8, 1)
        XCTAssertNil(stateStore.state.anchors[HealthDataType.steps.rawValue])
        XCTAssertNotNil(stateStore.state.anchors[HealthDataType.sleep.rawValue])
    }
}

final class SyncProgressTests: XCTestCase {
    func testProgressReportsReadingWritingAndFinishing() async {
        let notion = FakeNotion()
        let stateStore = MemoryStateStore()
        let record = TestFixtures.daily()
        let provider = FakeProvider { _, _ in
            TestFixtures.changes(records: [record], anchors: [.steps: Data([1])])
        }
        let engine = SyncEngine(provider: provider, notion: notion, stateStore: stateStore, databases: TestFixtures.databases)
        let recorder = ProgressRecorder()

        _ = await engine.sync(types: [.steps], startDate: .now, forceFullScan: false) { progress in
            await recorder.append(progress)
        }

        let items = await recorder.items
        XCTAssertTrue(items.contains { $0.phase == .reading })
        XCTAssertTrue(items.contains { $0.phase == .writing && $0.total == 1 && $0.completed == 1 })
        XCTAssertEqual(items.last?.phase, .finishing)
        XCTAssertEqual(items.last?.message, "同步完成")
    }

    func testStopsAfterFiveConsecutiveFailures() async {
        let notion = FakeNotion()
        await notion.setCreateError(URLError(.notConnectedToInternet))
        let stateStore = MemoryStateStore()
        let records = (0..<10).map { index in
            TestFixtures.daily(day: String(format: "2026-01-%02d", index + 1))
        }
        let provider = FakeProvider { _, _ in TestFixtures.changes(records: records) }
        let engine = SyncEngine(provider: provider, notion: notion, stateStore: stateStore, databases: TestFixtures.databases)

        let result = await engine.sync(types: [.steps], startDate: .now, forceFullScan: false)
        XCTAssertEqual(result.failed, 5)
        XCTAssertTrue(result.errors.contains { $0.contains("连续失败 5 条") })
        XCTAssertTrue(stateStore.state.anchors.isEmpty)
    }
}

private actor ProgressRecorder {
    private(set) var items: [SyncProgress] = []

    func append(_ progress: SyncProgress) {
        items.append(progress)
    }
}

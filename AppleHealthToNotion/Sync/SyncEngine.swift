import Foundation

enum SyncEngineError: LocalizedError {
    case duplicateKey(String)

    var errorDescription: String? {
        switch self {
        case .duplicateKey(let key): "Notion 中同步键 \(key) 对应多条记录，已停止写入该记录"
        }
    }
}

struct SyncEngine {
    let provider: HealthDataProviding
    let notion: NotionGateway
    let stateStore: SyncStateStoring
    let databases: NotionDatabaseIDs

    func sync(
        types: Set<HealthDataType>,
        startDate: Date,
        forceFullScan: Bool,
        progress: @Sendable (SyncProgress) async -> Void = { _ in }
    ) async -> SyncSummary {
        var summary = SyncSummary()
        var warnings: [String] = []
        var state = stateStore.load()

        await progress(SyncProgress(phase: .preparing, message: "准备同步…"))

        let dailyTypes = types.filter(\.isDaily)
        let groups: [Set<HealthDataType>] = (dailyTypes.isEmpty ? [] : [dailyTypes])
            + types.filter { !$0.isDaily }.map { [$0] }

        var cancelled = false
        for group in groups {
            if Task.isCancelled {
                cancelled = true
                break
            }
            let label = groupLabel(group)
            await progress(SyncProgress(phase: .reading, message: "读取\(label)健康数据…"))

            do {
                let changes = try await provider.changes(
                    types: group,
                    startDate: startDate,
                    state: state,
                    forceFullScan: forceFullScan,
                    progress: { message in
                        await progress(SyncProgress(phase: .reading, message: message))
                    }
                )
                let total = changes.records.count + changes.deletedKeys.count
                await progress(SyncProgress(
                    phase: .planning,
                    message: "\(label)：待处理 \(total) 条",
                    completed: 0,
                    total: total
                ))

                var groupFailed = false
                var consecutiveFailures = 0
                var completed = 0

                for record in changes.records {
                    if Task.isCancelled {
                        cancelled = true
                        break
                    }
                    completed += 1
                    await progress(SyncProgress(
                        phase: .writing,
                        message: "写入 Notion（\(completed)/\(total)）：\(NotionDatabaseSchema.title(for: record.databaseKind))",
                        completed: completed,
                        total: total
                    ))
                    do {
                        let expectedHash = NotionRecordMapper.expectedHash(for: record)
                        let outcome = try await upsert(
                            record,
                            expectedHash: expectedHash,
                            knownHash: state.contentHashes[record.syncKey]
                        )
                        consecutiveFailures = 0
                        state.contentHashes[record.syncKey] = expectedHash
                        switch outcome {
                        case .created(let pageID):
                            summary.created += 1
                            state.pageMappings[record.syncKey] = pageID
                        case .updated(let pageID):
                            summary.updated += 1
                            state.pageMappings[record.syncKey] = pageID
                        case .unchanged(let pageID):
                            summary.unchanged += 1
                            state.pageMappings[record.syncKey] = pageID
                        }
                    } catch {
                        if Task.isCancelled || Self.isCancellation(error) {
                            cancelled = true
                            break
                        }
                        groupFailed = true
                        consecutiveFailures += 1
                        summary.failed += 1
                        summary.errors.append("\(label)：\(error.localizedDescription)")
                        if consecutiveFailures >= 5 {
                            summary.errors.append("\(label)：连续失败 5 条，已停止该类型，请检查错误后重试")
                            break
                        }
                    }
                }

                if !cancelled, group == [.sleep] {
                    let currentDays = Set(changes.sleepDays)
                    let removedDays = Set(state.sleepDays).subtracting(currentDays).sorted()
                    for (index, day) in removedDays.enumerated() {
                        if Task.isCancelled {
                            cancelled = true
                            break
                        }
                        await progress(SyncProgress(
                            phase: .deleting,
                            message: "清理已无数据的睡眠记录（\(index + 1)/\(removedDays.count)）",
                            completed: index + 1,
                            total: removedDays.count
                        ))
                        let key = SyncKey.sleep(day: day)
                        do {
                            let changed = try await markDeleted(
                                syncKey: key,
                                databaseID: databases.id(for: .sleep),
                                knownHash: state.contentHashes[key]
                            )
                            let deletionHash = NotionRecordMapper.deletionHash(syncKey: key)
                            state.contentHashes[key] = deletionHash
                            if changed { summary.markedDeleted += 1 } else { summary.unchanged += 1 }
                        } catch {
                            if Task.isCancelled || Self.isCancellation(error) {
                                cancelled = true
                                break
                            }
                            groupFailed = true
                            summary.failed += 1
                            summary.errors.append("睡眠清理 \(day)：\(error.localizedDescription)")
                        }
                    }
                    if !groupFailed && !cancelled {
                        state.sleepDays = changes.sleepDays
                    }
                }

                if !cancelled {
                    for key in changes.deletedKeys {
                        if Task.isCancelled {
                            cancelled = true
                            break
                        }
                        completed += 1
                        await progress(SyncProgress(
                            phase: .deleting,
                            message: "标记删除（\(completed)/\(total)）",
                            completed: completed,
                            total: total
                        ))
                        do {
                            let changed = try await markDeleted(
                                syncKey: key,
                                databaseID: databases.id(for: SyncKey.databaseKind(forKey: key)),
                                knownHash: state.contentHashes[key]
                            )
                            state.contentHashes[key] = NotionRecordMapper.deletionHash(syncKey: key)
                            if changed { summary.markedDeleted += 1 } else { summary.unchanged += 1 }
                        } catch {
                            if Task.isCancelled || Self.isCancellation(error) {
                                cancelled = true
                                break
                            }
                            groupFailed = true
                            summary.failed += 1
                            summary.errors.append("删除同步 \(key)：\(error.localizedDescription)")
                        }
                    }
                }

                var detail: String?
                if group.contains(.sleep) {
                    if let first = changes.sleepDays.first, let last = changes.sleepDays.last {
                        detail = "\(changes.sleepDays.count) 晚（\(first) ~ \(last)）"
                    } else {
                        detail = "0 晚"
                    }
                } else if group.contains(where: \.isDaily) {
                    let days = changes.records.compactMap(Self.dayKey).sorted()
                    if let first = days.first, let last = days.last {
                        detail = "\(days.count) 天（\(first) ~ \(last)）"
                    } else {
                        detail = "0 天"
                    }
                } else {
                    detail = "\(changes.records.count) 条"
                }
                if let detail {
                    var details = summary.details ?? [:]
                    details[label] = detail
                    summary.details = details
                }

                // 已选每日指标在范围内没有任何样本时，给出可理解的提示，
                // 区分“无数据 / 未授权”与“同步失败”。
                for type in group.filter(\.isDaily).sorted(by: { $0.displayName < $1.displayName }) {
                    guard changes.dailySampleDays[type]?.isEmpty != false else { continue }
                    warnings.append("\(type.displayName)：所选范围内没有样本。请确认已在“健康”App 中授权，并且设备已记录该指标")
                }

                if !groupFailed && !cancelled {
                    for (type, data) in changes.anchors {
                        state.anchors[type.rawValue] = data
                    }
                    for (type, index) in changes.dailySampleDays {
                        state.dailySampleDays[type.rawValue] = index
                    }
                }
                stateStore.save(state)
            } catch {
                if Task.isCancelled || Self.isCancellation(error) {
                    cancelled = true
                    break
                }
                summary.failed += 1
                summary.errors.append("\(label)：\(error.localizedDescription)")
            }

            if cancelled { break }
        }

        stateStore.save(state)
        if !warnings.isEmpty {
            summary.warnings = warnings
        }
        let finalMessage = cancelled
            ? "同步已取消"
            : (summary.failed == 0 ? "同步完成" : "同步完成，\(summary.failed) 项失败")
        await progress(SyncProgress(phase: .finishing, message: finalMessage))
        return summary
    }

    private enum UpsertOutcome {
        case created(String)
        case updated(String)
        case unchanged(String)
    }

    private func upsert(
        _ record: HealthRecord,
        expectedHash: String,
        knownHash: String?
    ) async throws -> UpsertOutcome {
        let databaseID = databases.id(for: record.databaseKind)
        let existing = try await notion.pages(databaseID: databaseID, syncKey: record.syncKey)
        if existing.count > 1 { throw SyncEngineError.duplicateKey(record.syncKey) }

        let properties = NotionRecordMapper.properties(for: record)
        if let page = existing.first {
            if knownHash == expectedHash {
                return .unchanged(page.id)
            }
            try await notion.updatePage(pageID: page.id, properties: properties)
            return .updated(page.id)
        }

        let page = try await notion.createPage(databaseID: databaseID, properties: properties)
        return .created(page.id)
    }

    private func markDeleted(syncKey: String, databaseID: String, knownHash: String?) async throws -> Bool {
        let existing = try await notion.pages(databaseID: databaseID, syncKey: syncKey)
        if existing.count > 1 { throw SyncEngineError.duplicateKey(syncKey) }
        guard let page = existing.first else { return false }

        let expected = NotionRecordMapper.deletionHash(syncKey: syncKey)
        if knownHash == expected { return false }

        try await notion.updatePage(
            pageID: page.id,
            properties: NotionRecordMapper.deletionProperties(syncKey: syncKey)
        )
        return true
    }

    private func groupLabel(_ group: Set<HealthDataType>) -> String {
        group.map(\.displayName).sorted().joined(separator: "、")
    }

    /// 每日类记录的日期键，用于同步结果中的“N 天”摘要。
    private static func dayKey(_ record: HealthRecord) -> String? {
        switch record.payload {
        case .daily(let day, _), .nutrition(let day, _): return day
        default: return nil
        }
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }
}

import SwiftUI
import UIKit

struct HomeView: View {
    @EnvironmentObject private var model: MainViewModel

    var body: some View {
        NavigationStack {
            List {
                overviewSection
                syncSection
                privacySection
            }
            .navigationTitle("健康同步")
        }
    }

    private var overviewSection: some View {
        Section("概览") {
            LabeledContent("Notion 父页面") {
                Text(model.parentDisplay)
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("已选健康数据", value: "\(model.selectedTypeCount) 项")
            LabeledContent("同步范围", value: model.syncRangeText)
            if !model.selectedTypeSummary.isEmpty {
                Text(model.selectedTypeSummary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !model.connectionReady {
                Label("尚未完成 Notion 配置，请到设置页完成", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var syncSection: some View {
        Section("同步") {
            LabeledContent("上次同步", value: model.lastSyncText)
            if let summary = model.summary {
                HStack {
                    ResultChip(title: "新建", value: summary.created, color: .blue)
                    ResultChip(title: "更新", value: summary.updated, color: .orange)
                    ResultChip(title: "无变化", value: summary.unchanged, color: .secondary)
                    ResultChip(title: "删除", value: summary.markedDeleted, color: .red)
                    ResultChip(title: "失败", value: summary.failed, color: .red)
                }
                .padding(.vertical, 4)
            }
            if let details = model.summary?.details {
                ForEach(details.keys.sorted(), id: \.self) { key in
                    LabeledContent(key, value: details[key] ?? "")
                        .font(.footnote)
                }
            }
            if let warnings = model.summary?.warnings, !warnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(warnings, id: \.self) { warning in
                        Label(warning, systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.vertical, 2)
            }

            Button {
                model.startSync()
            } label: {
                Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .disabled(!canSync)
            .buttonStyle(.borderedProminent)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

            Button {
                model.startSync(forceFullScan: true)
            } label: {
                Label("重新扫描所选范围", systemImage: "magnifyingglass")
            }
            .disabled(!canSync)

            if model.isBusy {
                SyncProgressView(progress: model.syncProgress) {
                    model.cancelSync()
                }
            }

            Text(model.statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)

            if let error = model.errorText {
                VStack(alignment: .leading, spacing: 6) {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                    Button {
                        UIPasteboard.general.string = error
                    } label: {
                        Label("复制错误", systemImage: "doc.on.doc")
                            .font(.footnote)
                    }
                }
            }
            if !model.healthAvailable {
                Text("当前设备不支持 Apple 健康数据，请使用真实 iPhone 运行。")
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    private var privacySection: some View {
        Section("隐私") {
            Text("健康数据仅在本机读取，并只发送到你填写的 Notion 集成。应用不包含广告、统计或第三方健康服务。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var canSync: Bool {
        model.connectionReady && !model.configuration.selectedTypes.isEmpty && !model.isBusy
    }
}

private struct SyncProgressView: View {
    let progress: SyncProgress?
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(progress?.message ?? "正在同步…")
                .font(.footnote)
            if let progress, let fraction = progress.fraction {
                ProgressView(value: fraction)
                Text("\(progress.completed) / \(progress.total)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
            Button(role: .cancel, action: onCancel) {
                Label("取消同步", systemImage: "xmark.circle")
                    .font(.footnote)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ResultChip: View {
    let title: String
    let value: Int
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.headline)
                .foregroundStyle(color)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

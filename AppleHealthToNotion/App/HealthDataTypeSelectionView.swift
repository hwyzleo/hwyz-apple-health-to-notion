import SwiftUI

struct HealthDataTypeSelectionView: View {
    private enum Filter: String, CaseIterable, Identifiable {
        case all
        case selected

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "全部"
            case .selected: "仅看已选"
            }
        }
    }

    @EnvironmentObject private var model: MainViewModel
    @State private var query = ""
    @State private var filter: Filter = .all

    var body: some View {
        List {
            Section {
                Picker("显示范围", selection: $filter) {
                    ForEach(Filter.allCases) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
            }

            if sections.isEmpty {
                Section {
                    Text(query.isEmpty ? "没有已选择的健康数据" : "没有匹配“\(query)”的健康数据")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(sections, id: \.category.id) { section in
                Section(section.category.title) {
                    ForEach(section.types) { type in
                        row(for: type)
                    }
                }
            }

            Section {
                Button {
                    Task { await model.requestHealthAuthorization() }
                } label: {
                    Label("申请健康读取权限", systemImage: "heart.text.square")
                        .frame(maxWidth: .infinity)
                }
                .disabled(model.isBusy || model.configuration.selectedTypes.isEmpty)
            } footer: {
                Text(footerText)
            }
        }
        .navigationTitle("健康数据")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜索健康数据")
        .overlay { if model.isBusy { ProgressView().controlSize(.large) } }
    }

    private var footerText: String {
        let count = model.configuration.selectedTypes.count
        let base = "已选择 \(count) 项。只读取所选类型，不写入 Apple 健康；取消选择只停止后续同步，不会删除已同步的数据。"
        return model.healthAvailable ? base : base + "\n当前设备不支持 Apple 健康数据，请使用真实 iPhone 运行。"
    }

    private var sections: [(category: HealthDataCategory, types: [HealthDataType])] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return HealthDataType.groupedByCategory.compactMap { group in
            let types = group.types.filter { type in
                if filter == .selected, !model.configuration.selectedTypes.contains(type) { return false }
                guard !keyword.isEmpty else { return true }
                return type.displayName.localizedCaseInsensitiveContains(keyword)
                    || type.category.title.localizedCaseInsensitiveContains(keyword)
            }
            return types.isEmpty ? nil : (group.category, types)
        }
    }

    private func row(for type: HealthDataType) -> some View {
        Toggle(isOn: Binding(
            get: { model.configuration.selectedTypes.contains(type) },
            set: { model.setType(type, enabled: $0) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(type.displayName)
                Text(type.detailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(model.isBusy)
    }
}

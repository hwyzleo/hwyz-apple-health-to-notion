import SwiftUI
import UIKit

struct SettingsView: View {
    private enum Field: Hashable {
        case token
        case query
        case manual
    }

    @EnvironmentObject private var model: MainViewModel
    @State private var showManualInput = false
    @FocusState private var focusedField: Field?

    var body: some View {
        NavigationStack {
            Form {
                tokenSection
                statusSection
                parentSection
                healthSection
                rangeSection
                maintenanceSection
                privacySection
            }
            .navigationTitle("设置")
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focusedField = nil }
                }
            }
            .overlay { if model.isBusy { ProgressView().controlSize(.large) } }
        }
    }

    private var tokenSection: some View {
        Section {
            SecureField("Notion Integration Token", text: $model.tokenInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button {
                Task { await model.saveTokenAndLoadPages() }
            } label: {
                Label("保存 Token 并加载可访问页面", systemImage: "key")
            }
            .disabled(model.isBusy)
            Text(model.tokenHint)
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Text("Notion Token")
        } footer: {
            Text("在 notion.so/my-integrations 创建 Internal Integration，Token 只保存在本机钥匙串。")
        }
    }

    private var statusSection: some View {
        Section("连接状态") {
            HStack(spacing: 8) {
                if model.isBusy || model.isLoadingPages {
                    ProgressView()
                }
                Text(model.statusText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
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
        }
    }

    private var parentSection: some View {
        Section {
            if model.connectionReady {
                LabeledContent("当前父页面", value: model.parentDisplay)
            }
            if let info = model.integrationInfo {
                LabeledContent("当前集成") {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(info.name)
                        Text(info.credentialLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if let workspace = info.workspace, !workspace.isEmpty {
                            Text("工作区：\(workspace)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let ownerName = info.ownerName, !ownerName.isEmpty {
                            Text("账号：\(ownerName)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if model.hasToken {
                HStack {
                    TextField("按标题搜索页面（可选）", text: $model.pageQuery)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .query)
                        .submitLabel(.search)
                        .onSubmit {
                            focusedField = nil
                            Task { await model.loadAccessiblePages() }
                        }
                    Button {
                        Task { await model.loadAccessiblePages() }
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .disabled(model.isBusy || model.isLoadingPages)
                }
            }

            if model.isLoadingPages {
                HStack {
                    ProgressView()
                    Text("正在加载可访问页面…")
                        .foregroundStyle(.secondary)
                }
            } else if !model.hasToken {
                Text("保存 Token 后可加载已共享给集成的页面")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if model.parentCandidates.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("没有可访问页面")
                        .font(.subheadline.weight(.semibold))
                    if model.integrationInfo?.isPersonalAccessToken == true {
                        Text("你使用的是个人访问令牌：它本应能访问你本人可访问的页面。搜索索引有延迟，请稍后刷新、按标题搜索，或直接粘贴父页面链接。")
                            .font(.footnote)
                    } else {
                        Text("内部连接默认没有任何页面权限，需要先授权：")
                            .font(.footnote)
                        Text("方式一：Developer portal → 该连接 → Content access → Edit access 选择页面")
                            .font(.footnote)
                        Text("方式二：打开页面 → 右上角 ••• → 连接（Connections）→ + 添加连接")
                            .font(.footnote)
                        Text("另外，页面刚授权时搜索索引可能延迟，可稍后刷新或直接粘贴链接。")
                            .font(.footnote)
                    }
                    Text("Notion 文档说明：搜索不能作为完整的内容清单，所以列表为空不代表没有权限。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(model.parentCandidates) { page in
                    Button {
                        Task { await model.selectParent(page) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(page.title)
                                    .foregroundStyle(.primary)
                                Text(page.id)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if model.configuration.parentPageID == page.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                    .disabled(model.isBusy)
                }
            }

            Button {
                Task { await model.loadAccessiblePages() }
            } label: {
                Label("刷新可访问页面", systemImage: "arrow.clockwise")
            }
            .disabled(model.isBusy || model.isLoadingPages || !model.hasToken)

            DisclosureGroup("手动填写页面链接或 ID", isExpanded: $showManualInput) {
                Button {
                    if let value = UIPasteboard.general.string {
                        model.manualParentInput = value
                    }
                } label: {
                    Label("从剪贴板粘贴链接", systemImage: "doc.on.clipboard")
                }
                TextField("https://www.notion.so/… 或页面 ID", text: $model.manualParentInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .focused($focusedField, equals: .manual)
                    .submitLabel(.done)
                    .onSubmit { focusedField = nil }
                Button {
                    Task { await model.connectManualParent() }
                } label: {
                    Label("使用此页面并初始化数据库", systemImage: "link.badge.plus")
                }
                .disabled(model.isBusy)
            }
        } header: {
            Text("Notion 父页面")
        } footer: {
            Text("列表来自已共享给该集成的页面。首次选择后会在父页面下自动创建 4 个数据库。")
        }
    }

    private var healthSection: some View {
        Section {
            ForEach(HealthDataType.allCases) { type in
                Toggle(type.displayName, isOn: Binding(
                    get: { model.configuration.selectedTypes.contains(type) },
                    set: { model.setType(type, enabled: $0) }
                ))
            }
            Button {
                Task { await model.requestHealthAuthorization() }
            } label: {
                Label("申请健康读取权限", systemImage: "heart.text.square")
            }
            .disabled(model.isBusy || model.configuration.selectedTypes.isEmpty)
            if !model.healthAvailable {
                Text("当前设备不支持 Apple 健康数据，请使用真实 iPhone 运行。")
                    .foregroundStyle(.red)
            }
        } header: {
            Text("健康数据")
        } footer: {
            Text("只读取所选类型，不写入 Apple 健康。取消选择只停止后续同步，不会删除已同步的数据。")
        }
    }

    private var rangeSection: some View {
        Section {
            DatePicker(
                "首次同步起点",
                selection: Binding(
                    get: { model.configuration.syncStartDate },
                    set: { model.configuration.syncStartDate = Calendar.current.startOfDay(for: $0) }
                ),
                in: ...Date.now,
                displayedComponents: .date
            )
        } header: {
            Text("同步范围")
        } footer: {
            Text("首次同步默认最近 30 天。之后的同步从上次成功位置继续。")
        }
    }

    private var maintenanceSection: some View {
        Section("维护") {
            if let version = model.notionAPIVersion {
                LabeledContent("Notion API 版本", value: version)
            }
            Button {
                model.resetAPIVersion()
            } label: {
                Label("重置 API 版本协商", systemImage: "arrow.counterclockwise")
            }
            Button(role: .destructive) {
                model.clearToken()
            } label: {
                Label("仅清除 Token", systemImage: "key.slash")
            }
            .disabled(!model.hasToken)
            Button(role: .destructive) {
                model.clearAll()
            } label: {
                Label("清除全部本地配置与同步状态", systemImage: "trash")
            }
            .disabled(model.isBusy)
        }
    }

    private var privacySection: some View {
        Section("隐私") {
            Text("Token 只保存在钥匙串。清除本地配置不会删除 Notion 或 Apple 健康中的数据。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

# hwyz-apple-health-to-notion

一个 iOS 应用：读取本机 Apple 健康数据，在用户手动触发后同步到自己的 Notion 数据库。

## 功能

- 首页展示 Notion 父页面、已选指标、上次同步时间与结果，并提供手动同步。
- 设置页配置 Token、从集成可访问页面列表选择父页面（也支持手动填写），并选择健康指标。
- 支持 Notion 内部连接 API Token 和个人访问令牌（PAT），凭据仅存于钥匙串。
- 在指定 Notion 父页面下自动创建 4 个数据库：每日活动、睡眠、训练、身体测量。
- 可选同步 7 类指标：步数、步行/跑步距离、活动能量、锻炼时长、睡眠、体能训练、体重。
- 仅手动同步，首次默认最近 30 天，之后增量同步。
- 同步过程中显示阶段、当前条目和进度条，可随时取消。
- 睡眠按夜晚合并，重叠来源去重，只写入每天一条可读记录。
- 基于稳定 `Sync Key` 的 Upsert：重复同步和失败重试不会重复插入。
- 只更新 App 管理的属性，不覆盖页面正文和用户自行添加的字段。
- Notion 中只保留必要的 `Sync Key` / `Sync Status`；内容哈希存本地，`Content Hash`、`Synced At` 不再写入。
- 来源样本删除后只把 Notion 记录标记为 `Deleted`，不物理删除。

## 环境要求

- Xcode 16 或更新版本
- iOS 17+
- 真实 iPhone（模拟器不支持 HealthKit 数据读取）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)：`brew install xcodegen`

## 构建

```bash
xcodegen generate
open AppleHealthToNotion.xcodeproj
```

在 Xcode 中选择 `AppleHealthToNotion` scheme 和你的 iPhone，配置开发者 Team 后运行。HealthKit 能力已写入 `AppleHealthToNotion/AppleHealthToNotion.entitlements`。

命令行构建：

```bash
xcodebuild -project AppleHealthToNotion.xcodeproj -scheme AppleHealthToNotion \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.3.1' \
  CODE_SIGNING_ALLOWED=NO build
```

## 测试

```bash
xcodebuild -project AppleHealthToNotion.xcodeproj -scheme AppleHealthToNotion \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.3.1' \
  CODE_SIGNING_ALLOWED=NO test
```

当前 23 个单元测试覆盖同步键、单位转换、属性映射、幂等创建/更新、超时重放、失败不推进锚点、重复键保护、删除标记、未选指标不清空历史值，以及跨类型失败隔离。

## Notion 配置

Notion 目前有两种可用的静态凭据，本项目都支持，填在同一个 Token 输入框：

| 凭据 | 创建位置 | 权限 |
| --- | --- | --- |
| 内部连接（Internal Connection） | `app.notion.com/developers/connections` → Configuration | 独立 bot，只能访问明确授权给它的页面 |
| 个人访问令牌（PAT） | `notion.so/developers/tokens` → New token | 以创建者本人权限访问，不需要逐页共享 |

内部连接的页面授权有两种方式：

1. **Developer portal** → 打开连接 → `Content access` → `Edit access` 选择页面
2. **Notion 页面** → 右上角 `•••` → `连接（Connections）` → `+ 添加连接`

保存 Token 后，设置页会显示凭据类型、集成名称和工作区，可确认用的是哪一种。

### No data available for the specified predicate

HealthKit 对没有匹配样本的统计查询会返回该错误。App 已把它视为“当天无数据”（写入空值或标记删除），不再中断整组同步。

### could not find property with name or id

说明数据库字段没建出来（新模型下旧创建方式会忽略 properties）。App 现在会在同步前和连接时检查字段，缺少的字段通过 `PATCH /data_sources/{id}` 或 `PATCH /databases/{id}` 自动补建，不再直接失败。

首页和设置页的错误文本均可选中，并提供“复制错误”按钮。

### Invalid request URL / 数据源模式

Notion 2025-09 起把“数据库”和“data source”拆开，旧接口 `POST /databases/{id}/query` 对新模型数据库会返回 `Invalid request URL`。App 现在会自动：

- 查询失败时通过 `GET /databases/{id}` 发现 `data_sources`
- 改用 `POST /data_sources/{id}/query`
- 创建页面时使用 `parent: { type: "data_source_id" }`
- 需要时用 `2025-09-03` 版本头重试
- 缓存 database → data source 映射，后续直接使用

### Invalid request URL（旧版数据库）

Notion 拒绝数据库/页面路径。App 现在会：

- 在错误中附带具体方法和路径，便于定位
- 遇到带连字符 ID 被拒绝时，自动用紧凑 ID 重试
- 同步前校验 4 个数据库 ID，失效时尝试在父页面下重新初始化

### 同步很久没有结果

同步按阶段显示进度：读取某个健康指标、统计每日数据、写入 Notion 第几条。常见原因：

- 首次同步范围过大：每日指标天数多、历史记录多时会较慢；可先把“首次同步起点”改近一些。
- Notion 限流或写入报错：连续失败 5 条会自动停止该类型并展示错误。
- HealthKit 查询无响应：单次查询 60 秒、每日统计 30 秒超时，不会无限等待。

可随时点击“取消同步”。取消后不会推进增量位置，下次重试依赖同步键，不会重复插入。

### Notion-Version header failed validation

若报错类似：

```text
Notion 请求失败（400）：Notion-Version header failed validation:
Notion-Version header shoud be "2021-05-11", "2021-05-13", instead was "2022-10-28"
```

说明该端点只接受旧版 API 版本。App 会自动解析服务端列出的可用版本、重试并持久化协商结果，后续请求复用。当前使用的版本显示在设置页“维护”区域，可点击“重置 API 版本协商”重新协商。

旧版本若不支持搜索接口，设置页会提示直接手动填写父页面链接，不影响同步。

### 点击保存没有反应

设置页顶部有“连接状态”区域，会显示进度、成功信息和红色错误文本。若仍看不到变化，说明运行的是旧构建，请重新 `xcodegen generate` 并安装。

需要查看详细日志时，在 macOS 的 Console.app 中按 subsystem 过滤：

```text
subsystem == "net.hwyz.AppleHealthToNotion"
```

日志只记录阶段、凭据类型、工作区和错误，不记录 Token 或健康数据。

### 为什么列表为空

Notion 文档明确说明：**搜索索引有延迟，且搜索不能作为完整的内容清单**。因此列表为空不代表 Token 无效：

- 个人访问令牌：稍后刷新、按标题搜索，或直接粘贴页面链接
- 内部连接：先确认已通过 Content access 或页面 `••• → 连接` 授权
- 任何情况下都可以用“手动填写页面链接或 ID”，成功即说明权限正常

### 同步范围与 Health Daily 条数

首页会显示本次“同步范围”。每日活动指标不再使用增量锚点，每次同步都按所选范围重新计算，HealthKit 补录历史数据也会自动补全。

训练和体重仍使用增量锚点。点击“重新扫描所选范围”会清除锚点与本地内容哈希，强制重算并重写这些记录。

同步结果会列出每类实际处理量，例如“每日活动：31 天（2026-01-01 ~ 2026-01-31）”。

### 列说明与小数精度

- 所有数据库列都带中文说明（鼠标悬停列名可见）。
- 数值统一保留最多 2 位小数。
- `Sync Key` 与 `Sync Status` 是幂等与软删除所必需，Notion API 不支持在旧版本隐藏属性；可在 Notion 表格中手动隐藏这两列，设置会按视图保存。

### 从旧版睡眠数据库升级

旧版本按每个睡眠阶段样本写入，一个月可能有数千条。升级后：

1. 在 Notion 中删除（移到回收站）旧的 `Health Sleep` 数据库
2. 重新同步，App 会自动重建该数据库
3. 新数据库按夜晚写入约 30 条/月，字段为入睡、醒来、总睡眠、深睡、核心、REM、清醒、卧床

其他三个数据库无需删除，旧的技术字段会在下次连接时自动移除。

App 创建的数据库：

| 数据库 | 内容 |
| --- | --- |
| Health Daily | 每日步数、距离、活动能量、锻炼时长 |
| Health Sleep | 按夜晚聚合，每天一条 |
| Health Workouts | 每次体能训练 |
| Health Body Measurements | 每条体重样本 |

## 同步语义

- 同步键示例：`daily:v1:2026-01-01`、`sleep:v1:<HealthKit UUID>`、`workout:v1:<UUID>`、`weight:v1:<UUID>`。
- Notion 没有唯一约束，App 在写入前按 `Sync Key` 查询：无记录则创建，有记录则比较内容哈希，变化才更新。
- 写入结果未知（如超时）时不盲目重试创建；下一次同步先查询再决定。
- Notion 写入成功后才推进增量锚点。失败的类型保留旧锚点，下次重放不会重复插入。
- 每日数据按来源样本变化重算受影响日期；当天已选指标全部无样本时标记为 `Deleted`。

## 文档

- 需求：`docs/spec/SPEC_REQUIREMENTS.md`
- 技术设计：`docs/spec/SPEC_DESIGN.md`
- 开发约定：`AGENTS.md`

## 已知限制

- 使用 Integration Token，不是 Notion 账号 OAuth 登录；不需要后端。
- 只支持手动同步，没有后台或定时同步。
- 首次同步的范围统一用于所有类型；Notion 中不提供自定义数据库或字段映射。
- 睡眠按醒来日期合并为每天一条；同一醒来日的多次小睡会合并，不区分多次会话。
- 模拟器无法验证 HealthKit 授权和真实数据，需真机验收。

# hwyz-apple-health-to-notion

一个 iOS 应用：读取本机 Apple 健康数据，在用户手动触发后同步到自己的 Notion 数据库。

## 功能

- 首页展示 Notion 父页面、已选指标、上次同步时间与结果，并提供手动同步。
- 设置页配置 Token、从集成可访问页面列表选择父页面（也支持手动填写）。
- 独立的“健康数据”选择页：按分类展示、支持搜索与“仅看已选”，每项显示同步粒度和单位。
- 支持 Notion 内部连接 API Token 和个人访问令牌（PAT），凭据仅存于钥匙串。
- 在指定 Notion 父页面下自动创建 6 个数据库：每日活动、睡眠、训练、身体测量、饮食营养、血压。
- 可选同步 21 类指标：步数、步行/跑步距离、活动能量、锻炼时长、静息能量、总消耗能量、睡眠、心率变异性 HRV、静息心率、血氧、呼吸频率、血压、体重、体脂率、BMI、体能训练、饮水、膳食能量、蛋白质、碳水化合物、脂肪。
- 所有数据库列名使用简短中文；旧版本写入的英文列名在连接或同步时原地重命名，数据保留。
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

## 应用图标

App 图标由 `docs/assets/app-icon-source.jpeg` 生成，产物在
`AppleHealthToNotion/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`。

```bash
python3 tools/make_app_icon.py   # 需要 Pillow + SciPy
```

iOS 图标必须是不透明的正方形，系统会自己加圆角；源图白色圆角外侧会被脚本用周围背景渐变填充（而不是做成透明，透明区域在真机上会渲染成黑色），因此脚本输出的是满幅不透明的 1024x1024 PNG。

## 测试

```bash
xcodebuild -project AppleHealthToNotion.xcodeproj -scheme AppleHealthToNotion \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.3.1' \
  CODE_SIGNING_ALLOWED=NO test
```

当前 54 个单元测试覆盖同步键、单位与百分比转换、步数取整、属性映射（含血氧三分量、体脂率、营养数据库）、多来源能量累加、新类型默认关闭、旧配置兼容、无样本提示、幂等创建/更新、超时重放、失败不推进锚点、重复键保护、删除标记、未选指标不清空历史值，以及跨类型失败隔离。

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
- 同步前校验 6 个数据库 ID，失效时尝试在父页面下重新初始化
- 旧英文列名会在校验时原地重命名为中文，随后再补建缺失字段

### 新增指标没有写进 Notion

先区分三种情况：

1. **数据库 schema 里有列，但表格视图看不到**：Notion 的列显示是**视图级设置**，公开 API 只能写入数据库字段定义，不能修改视图属性。手动隐藏过列的视图属于“已定制属性显示”，新增字段不会自动可见；API 新增的列也会被追加到表格最右侧。
   - 恢复方法：打开该数据库 → 视图右上角「…」或「属性」→ 勾选 `Resting Heart Rate`、`HRV`、`Blood Oxygen`、`Blood Oxygen Min`、`Blood Oxygen Max`、`Respiratory Rate`。
   - 可先用 API 验证字段是否存在（GET `/databases/{id}` 的 `properties`），不要只看表格当前可见列。
2. **列存在但单元格为空**：说明列已自动补建，但该指标在同步范围内没有样本。常见原因：
  1. 重新安装或新增指标后，还没有授予新增类型的读取权限。App 现在会在每次“立即同步”前自动请求一次（已授权的类型不会重复弹窗），也可以在选择页手动点“申请健康读取权限”。
  2. 设备或手表没有记录该指标：血氧需要 Apple Watch Series 6 及以上，静息心率、HRV、呼吸频率需佩戴手表（呼吸频率还需开启睡眠跟踪）。
3. **列完全不存在**：说明数据库 schema 修复未执行，先到设置页重新选择一次父页面，让 App 重新校验并补建字段。

同步完成后首页会在结果下方用橙色提示列出“所选范围内没有样本”的指标，可据此区分“无数据/未授权”与“同步失败”。

每日指标每次同步都会按“首次同步起点”到现在全量重算，**不需要点“重新扫描所选范围”**；该按钮只影响训练和体重/体脂率这类增量样本。

### 旧记录缺少新增字段（例如 Unit）

体重、体脂率、训练走增量锚点，已同步过的旧样本不会重新读取，因此升级前写入的体重行 `Unit` 为空、内容哈希仍是旧值。这类记录需点一次“重新扫描所选范围”才会重写补齐。每日活动记录不受影响，每次同步都会重算。

### 重新扫描所选范围到底影响什么

- 训练、体重、体脂率、BMI：清除锚点后重新读取全部历史样本。
- 血压：本来就每次全量重读，按钮不影响结果。
- 每日指标（步数、距离、活动能量、锻炼时长、静息心率、HRV、血氧、呼吸频率）：本来每次就全量重算，按钮不影响结果。
- 睡眠：每次按范围重新合并计算，按钮不影响结果。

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
- 数值统一保留最多 2 位小数；步数取整，避免第三方小数样本累加后出现 10948.56 这类值。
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
| Health Daily | 列名：日期、步数、距离、活动能量、锻炼时长、静息能量、总消耗、静息心率、HRV、血氧、血氧最低、血氧最高、呼吸频率；每天一条 |
| Health Sleep | 列名：日期、入睡时间、醒来时间、睡眠时长、深睡、核心睡眠、REM、清醒、卧床；每天一条 |
| Health Workouts | 列名：训练类型、开始时间、结束时间、时长、活动能量、距离；每次训练一条 |
| Health Body Measurements | 列名：测量类型、数值、单位、测量时间；每次测量一条（体重/体脂率/BMI） |
| Health Blood Pressure | 列名：收缩压、舒张压、测量时间；每次血压测量一条 |
| Health Nutrition | 列名：日期、饮水（L）、膳食能量（kcal）、蛋白质、碳水、脂肪（g）；每天一条 |

### 新增健康指标的升级行为

- 新增的静息心率、HRV、血氧、呼吸频率、体脂率、静息能量、总消耗能量、饮水、膳食能量、蛋白质、碳水、脂肪默认关闭，不会自动为已有用户开启。
- 在“设置 → 健康数据”中手动开启后，需再次点击“申请健康读取权限”以授权新增类型。
- 新字段会在下次连接或同步时通过 schema 修复自动补建到已有数据库，不重建数据库、不删除历史记录。
- `Health Nutrition`、`Health Blood Pressure` 为后加数据库，旧配置中无对应 ID，下次连接或同步时会按标题自动创建或复用。
- 未开启的指标不会写入对应属性，因此不会清空已同步的历史值。

## 同步语义

- 同步键示例：`daily:v1:2026-01-01`、`nutrition:v1:2026-01-01`、`sleep:v2:2026-01-01`、`workout:v1:<UUID>`、`weight:v1:<UUID>`、`bodyFat:v1:<UUID>`。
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
- 原始高频心率、体温、食物条目清单等类型暂不支持；新增类型按需通过 `HealthMetricCatalog` 注册。HealthKit 只提供营养总量，不提供具体食物名称或餐次。
- 血压授权只申请收缩压/舒张压分量类型：HealthKit 不允许申请相关性类型本身，否则会抛 NSException 崩溃（已修复）。
- 血压依赖血压计或第三方 App 写入 Apple 健康的相关性样本；`Health Blood Pressure` 每次同步按所选范围重读，删除检测依赖本地已同步的键，清除本地状态后无法回溯历史删除。
- 睡眠按醒来日期合并为每天一条；同一醒来日的多次小睡会合并，不区分多次会话。
- 模拟器无法验证 HealthKit 授权和真实数据，需真机验收。

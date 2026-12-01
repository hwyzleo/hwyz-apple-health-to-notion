# Apple Health to Notion — SPEC 技术设计

| 项目 | 内容 |
| --- | --- |
| 文档版本 | v0.5 |
| 状态 | 待实现 |
| 对应需求 | `SPEC_REQUIREMENTS.md` v0.5（已确认） |

## 1. 技术选型

- SwiftUI + MVVM，最低 iOS 17。
- Swift Concurrency（async/await）。
- HealthKit 读取本机数据。
- Notion REST API，`Notion-Version` 默认 `2022-10-28`；遇到服务端返回版本校验 400 时，解析其可接受版本、重试并持久化协商结果。
- Keychain 保存 Integration Token。
- UserDefaults 保存非敏感配置、同步锚点和台账。
- 无第三方 SDK、无自建后端、无后台任务。

## 2. 模块划分

```text
App / Features
  └─ SwiftUI 页面与 MainViewModel
Core
  ├─ Models：健康类型、同步记录、配置、结果
  ├─ Storage：Keychain、配置及同步状态存储
  └─ Utilities：日期、同步键、内容哈希、JSON
Health
  ├─ HealthDataProviding / HealthKitProvider
  └─ HealthMetricAdapter：HealthKit 类型、单位、统计策略与记录转换
Notion
  ├─ NotionGateway / NotionClient
  └─ 数据库 Schema 与健康记录属性映射
Sync
  └─ SyncEngine：增量、Upsert、删除、锚点推进
```

同步引擎只依赖 `HealthDataProviding`、`NotionGateway` 和 `SyncStateStoring` 协议，单元测试使用内存 Fake，不访问真实 HealthKit 或 Notion。

## 3. 配置与初始化

1. 从父页面 URL 提取最后一段 32 位 Notion ID，并规范化为带连字符的 UUID。
2. 使用 Token 调用 `GET /users/me` 和 `GET /pages/{page_id}` 验证连接。
3. 调用 `GET /blocks/{page_id}/children`，按固定标题寻找已存在的子数据库。
4. 对缺失数据库调用 `POST /databases`，保存返回的数据库 ID。
5. 此查找过程保证即使本地数据库 ID 丢失，也不会在同一父页面下直接重复创建同名数据库。
6. Token 仅通过 Keychain 读取；网络请求在内存中构造，日志不输出请求头。

## 4. Notion 数据模型

六个数据库 ID 组成 `NotionDatabaseIDs`。`nutrition` 与 `bloodPressure` 为后加字段，旧配置解码时缺省为空字符串，下次连接时自动补建；其余四个字段必填。所有记录包含需求 SPEC 中的通用字段，另有内部字段：

- `Content Hash` 与 `Synced At` 不再写入 Notion；内容哈希保存在本地同步状态，用于跳过未变化记录。列名统一为中文：名称、同步键、来源、同步状态、UUID、日期、步数、距离、活动能量、锻炼时长、静息心率、HRV、血氧、血氧最低、血氧最高、呼吸频率、静息能量、总消耗、入睡时间、醒来时间、睡眠时长、深睡、核心睡眠、REM、清醒、卧床、训练类型、开始时间、结束时间、时长、测量类型、数值、单位、测量时间、饮水、膳食能量、蛋白质、碳水、脂肪。
- 本地 Hash 与待写入 Hash 相同时跳过更新，计数为 `unchanged`。
- 更新只提交 App 管理的属性，不修改页面正文和用户新增属性。
- Notion API 不支持隐藏属性；`Sync Key` 与 `Sync Status` 仍保留用于幂等和软删除，其余技术字段已移除或在 schema 修复时删除。
- 每日记录只写入当前已选指标：未选指标完全不出现在属性中，避免用 `null` 清空历史值；已选但当天无数据的指标写入 `null`。

属性名统一使用简短中文，集中定义在 `NotionPropertyName` 与 `NotionDatabaseSchema`；`NotionRecordMapper`、`NotionClient` 的同步键查询与 schema 声明共用同一组常量。数据库标题仍为英文。

升级迁移：`NotionDatabaseSchema.legacyPropertyNames(for:)` 维护旧英文列名 → 中文列名映射。`ensureSchema` 读取现有字段后先做原地重命名（`PATCH { properties: { 旧名: { name: 新名 } } }`），成功则重新拉取一次 schema，再补建缺失字段；重命名失败不阻断后续步骤。重命名保留已有页面数据，但由于属性键变化，内容哈希会整体变化，升级后首次同步会重写一次已存在的页面。

属性统一映射为内部 `JSONValue`，避免依赖第三方 JSON 库。数值单位在 HealthKit 适配器中统一转换：km、kcal、min、kg、bpm、ms、次/分钟；血氧和体脂率从 0–1 比例转换为 0–100 的百分比数值；步数四舍五入为整数，避免第三方小数样本累加后出现不可读的小数。

每日记录使用通用指标值列表，而非为每个指标增加一组固定关联值。每个指标值携带类型、统计分量（普通值/最低/最高）及可空数值；Mapper 根据类型定义映射 Notion 字段。体重和体脂率共用通用身体测量 Payload，包含测量类型、数值、单位、测量时间和 UUID。

## 5. 幂等 Upsert

同步键格式：

```text
daily:v1:yyyy-MM-dd
nutrition:v1:yyyy-MM-dd
bp:v1:{HealthKit UUID}
sleep:v2:yyyy-MM-dd
workout:v1:{HealthKit UUID}
weight:v1:{HealthKit UUID}
bodyFat:v1:{HealthKit UUID}
```

处理顺序：

1. `POST /databases/{database_id}/query`，以 `Sync Key` rich_text equals 查询。
2. 0 条：创建页面；1 条：比较 Hash，决定更新或跳过；多条：抛出重复键异常。
3. 创建或更新成功后保存 `Sync Key -> Notion Page ID` 映射。
4. 网络超时等未知结果不盲目重复创建；本次任务失败，下一次仍先查询同步键再决定操作。
5. 单类型串行处理，ViewModel 禁止多个同步任务并发。

本地映射用于恢复和诊断，但 Upsert 始终以 Notion 查询结果为准。

## 6. HealthKit 与增量策略

### 6.1 睡眠聚合

- 睡眠不再逐样本写入。按样本结束日期（醒来日）分组，每天生成一条记录。
- 同一阶段的重叠区间先做并集，再计算深睡、核心、REM、清醒和卧床时长，避免多来源重复计时。
- 同步键为 `sleep:v2:{醒来日期}`。
- 每日记录与本地已知睡眠日期集合比较；某天不再有数据时标记为 `Deleted`。

### 6.2 原始样本

训练、体重使用 `HKAnchoredObjectQuery`：

- 首次查询带开始日期 predicate。
- 后续使用持久化的 `HKQueryAnchor`。
- 新增样本转换为对应 `HealthRecord`。
- 删除对象按 UUID 生成同步键，并将已有 Notion 页面标记为 `Deleted`。
- 全部记录处理成功后才保存新 Anchor；失败时保留旧 Anchor，已成功记录通过 Upsert 安全重放。

### 6.3 每日汇总

每日指标分为两类统计策略：

- 累计求和：步数、距离、活动能量和锻炼时长，使用 `HKStatisticsOptions.cumulativeSum`。
- 离散统计：静息心率、HRV、呼吸频率使用 `discreteAverage`；血氧在一次查询中读取 `discreteAverage`、`discreteMin`、`discreteMax`。

各类型由适配器提供 HealthKit Quantity Type、HKUnit、统计选项和值转换，读取流程不在通用统计函数中硬编码具体指标。

饮食营养（饮水、膳食能量、蛋白质、碳水、脂肪）也是每日累加，但写入独立的 `Health Nutrition` 数据库，同步键为 `nutrition:v1:{day}`，避免 `Health Daily` 字段持续膨胀。提供器按 `HealthDataType.dailyDatabaseKind` 将其按数据库分组，同一天可能产生一条 daily 记录和一条 nutrition 记录。

单个指标可累加多个 HealthKit 样本类型：`总消耗能量` 同时查询活动能量与静息能量，将各分量相加后再换算单位。授权阶段同样展开全部样本类型。

原有活动指标分别维护 Anchor 及 `样本 UUID -> 自然日` 索引：

- 新增样本将其自然日加入待重算集合。
- 删除样本通过本地索引找到原自然日并加入待重算集合。
- 对每个受影响自然日，使用 `HKStatisticsQuery` 重算所有已选每日指标。
- 多个指标合并为一条 `Health Daily` 记录。
- 当日所有已选指标都无样本时，以 `Deleted` 状态 Upsert。
- Notion 成功后同时推进本次涉及的各指标 Anchor 和样本日期索引。

自然日使用同步时的 `Calendar.current`。时区或夏令时变化后的全量重算通过“重新扫描”完成，避免同一日期生成不同键。

### 6.3.1 血压

- 血压使用 `HKCorrelationQuery` 查询 `HKCorrelationType.bloodPressure`，从每个相关性中取收缩压与舒张压两个 `HKQuantitySample`，单位 mmHg。
- 授权只申请收缩压/舒张压两个分量类型。HealthKit 禁止申请相关性类型本身的读取权限，会抛不可捕获的 NSException 导致崩溃；`HealthMetricCatalog.authorizationTypes(for:)` 统一剔除相关性类型作为兜底。
- 相关性查询无锚点版本，因此每次按范围全量重读；Upsert 由内容哈希跳过未变化记录。
- 删除检测：以本地已成功同步的 `bp:` 同步键与本次结果做差集，仅标记消失的键；本地状态被清除后无法回溯历史删除。
- 写入独立数据库 `Health Blood Pressure`，列：UUID、收缩压、舒张压、测量时间。

### 6.4 原始身体测量与适配扩展

- 体重和体脂率共用 `HKAnchoredObjectQuery`、通用身体测量 Payload 和 `Health Body Measurements` 数据库。
- 适配器定义样本类型、单位转换、测量类型名称、同步键前缀及 Notion 映射元数据。
- 新增普通每日指标或身体测量指标时，只增加注册定义及相应测试；特殊类型（例如睡眠）仍可有独立聚合器，不重写已有同步逻辑。
- 每日指标可以标记为写入 `Health Daily` 或 `Health Nutrition`，由 `dailyDatabaseKind` 决定；新增营养类指标不需要修改同步器。
- `HealthDataType.defaultSelection` 显式列出推荐默认的原有 7 项，不能以 `allCases` 作为默认选择。
- 已持久化的选择集合保持原样，新版本增加的 case 不自动开启。

### 6.5 同步可观测性

- 每次手动同步开始前，先对已选类型调用读取授权请求：已决定的类型不会再次弹窗，重新安装或新增指标后的未决定类型会在本次同步前完成授权。
- 若某个已选每日指标在同步范围内没有任何样本，同步结果新增非错误提示（例如“静息心率：所选范围内没有样本”），用于区分“无数据/未授权”与“同步失败”；提示不计入失败数。
- 同步按阶段上报进度：准备、读取健康数据、待处理总数、写入/标记删除第 N 条、完成。
- HealthKit 每读取一个指标、每统计一个自然日都会更新进度描述。
- 单次 HealthKit 查询 60 秒、单日统计 30 秒超时，避免无限等待。
- 同一类型连续失败 5 条后停止该类型，保留错误供用户处理。
- 用户可取消同步；取消不推进未完成类型的 Anchor，已成功页面不回滚，重试仍按同步键 Upsert。

## 7. 同步事务边界

HealthKit Anchor 不与 Notion 处于同一事务，因此采用“先写远端、后推进游标”的至少一次读取策略，并以同步键实现最终幂等：

```text
读取变化 -> 逐条 Query/Upsert -> 保存映射 -> 保存 Anchor -> 处理下一类型
```

任一记录失败：

- 当前类型 Anchor 不推进；
- 已成功的 Notion 页面不回滚；
- 已成功映射保留；
- 其他类型继续处理；
- 下次重放当前类型，不产生重复页面。

删除操作使用原记录的最小属性更新，只设置 `Sync Status`、`Synced At` 和 Hash 所必需字段；若删除对象从未同步到 Notion，则无需创建墓碑页面。

## 8. API 版本协商与限流

- 启动时使用已协商版本；无记录时使用 `2022-10-28`。
- 收到包含 `Notion-Version` 的 400 时，从错误消息的 accepted 列表中选择最新版本，重试一次并写入本地存储。
- 搜索请求在旧版本不支持 `filter` 时自动降级为不带 filter，并在客户端过滤出 page 对象。
- 搜索接口不可用时提示用户手动填写父页面链接。
- 对 HTTP 429 按 `Retry-After` 或指数退避进行最多 3 次尝试。

- 对可安全重试的服务端错误进行有界退避。
- 写入请求出现传输层未知结果时交给下一次 Upsert 查询确认，不直接自动重复创建。
- 401/403、字段校验、重复同步键等错误直接呈现。
- 单类型错误被收集到结果中，不阻断其他类型。

## 9. UI 流程

使用两个 Tab：首页负责同步，设置负责配置。

**首页**

1. 概览：Notion 父页面名称、已选健康数据数量和名称。
2. 上次同步时间，以及新建、更新、无变化、标记删除、失败数量。
3. “立即同步”“重新扫描所选范围”、当前状态和错误摘要。
4. 未完成配置时提示前往设置页。

**设置**

1. Notion Token：保存后调用 `/users/me` 识别凭据类型（内部连接或个人访问令牌）、集成名称和工作区，写入钥匙串并加载可访问页面。
2. 父页面：调用 `POST /search` 列出可访问页面供选择；保留手动填写链接或 ID 的入口。Notion 搜索索引存在延迟且不能作为完整清单，因此手动入口是必要兜底。
3. 选择父页面或手动确认后验证连接、创建或复用 5 个数据库，并保存页面标题。
4. “健康数据”入口显示已选数量，进入独立选择页面。
5. 独立选择页使用分类 List、名称搜索、全部/仅看已选分段过滤；每行显示开关、同步粒度与单位，底部提供“申请健康读取权限”。
6. 选择即时持久化，不自动扩大老用户已有选择。
7. 首次同步开始日期。
8. 维护：仅清除 Token；清除全部本地配置与同步状态。

首页已选名称最多展示 3 项，其余显示“等 N 项”。上次同步时间与结果持久化在本地，App 重启后仍显示。

应用没有 HealthKit Observer、BGTask 或启动自动同步。

## 10. 测试策略

- Notion URL/ID 解析与同步键稳定性。
- 单位转换和记录属性映射，包括百分比转换、血氧三分量及通用身体测量。
- 新增类型元数据分类、默认选择不随 `allCases` 扩大、未选每日字段不写入。
- 首次创建、重复不变、内容变化更新。
- 超时重放不重复插入。
- 写入失败时 Anchor 不推进。
- 删除记录仅标记状态。
- 多同步键异常。
- 每日样本日期索引和受影响日期重算。
- 使用 iOS Simulator 做编译和单元测试；HealthKit 权限及端到端同步需真实 iPhone 验收。

# AGENTS.md

## 项目定位

这是一个独立的 iOS 应用项目：读取本机 Apple 健康（HealthKit）数据，并在用户手动触发后同步到用户自己的 Notion 数据库。

项目不关联外部 Notion SPEC 文档，也不使用 `cr-init` 流程。需求、设计及后续变更记录均保存在本仓库。

## 文档约定

- 需求基准：`docs/spec/SPEC_REQUIREMENTS.md`
- 技术设计：后续创建于 `docs/spec/SPEC_DESIGN.md`
- 需求发生变更时，先更新需求 SPEC，再修改实现。
- 技术设计或实现不得静默扩大需求范围；如需扩大范围，应先更新 SPEC。

## 当前阶段

已实现首版同步闭环（需求 SPEC v0.2）。新增健康数据类型时，先更新 `docs/spec/SPEC_REQUIREMENTS.md` 与 `docs/spec/SPEC_DESIGN.md`，再在 `HealthMetricCatalog` 中注册并补充测试。

## 核心约束

- 首版使用 Notion Internal Integration Token，不实现 Notion OAuth，不依赖自建后端。
- 健康数据仅读取，不写入 Apple 健康。
- 首版只支持用户手动同步，不增加启动自动同步、定时同步或后台同步。
- 同步必须增量、可重试且幂等；同一健康记录不得因重试而重复插入。
- Notion Token 必须存入 Keychain，不得写入日志或普通偏好设置。
- 需求内的健康数据类型应可独立选择；新增健康数据类型应通过可扩展的数据适配机制实现。

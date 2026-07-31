# v0.12 工作树文件所有权

## 总则

三个后续工作树的写入范围互不重叠。允许范围是白名单：未列入某工作树“可修改”的文件一律禁止修改。需要跨范围改动时，工作树只提交接口需求和测试证据，由集成负责人统一接线；不得直接修改他人所有权文件。

所有工作树共同禁止：

- 修改薄入口、集成编排、既有测试、既有飞书/OAuth/凭据/调度/桥接脚本。
- 修改公开配置模板、runtime manifest、包文件、发布文档或安装副本。
- 读取私有配置、凭据、state、handoff、真实日报、真实消息或业务仓库。
- 扩大飞书 endpoint、scope、权限、事件类型、群范围、历史覆盖声明或发送能力。
- 通过标题相似度自动跨来源合并，或让 Workstream 拥有事件正文。

## Reliability 工作树

可修改：

- `scripts/InternDailyDraft/Reliability.ps1`
- `references/source-status.schema.json`
- `references/cutoff-metadata.schema.json`
- `tests/v0.12/reliability/**`

禁止修改：除上述四个范围外的所有文件，特别是 `Evaluation.ps1`、`EventWorkstream.ps1`、`Rendering.ps1`、`Core.ps1`、`Invoke.ps1` 和薄入口。

职责：每来源实例状态、读取失败、截断、覆盖窗口、cutoff、计数与安全降级。不得决定成果分类或主归属。

## Event/workstream 工作树

可修改：

- `scripts/InternDailyDraft/EventWorkstream.ps1`
- `scripts/InternDailyDraft/Rendering.ps1`
- `references/intern-event.schema.json`
- `references/workstream.schema.json`
- `references/attribution.schema.json`
- `tests/v0.12/event-workstream/**`

禁止修改：除上述六个范围外的所有文件，特别是 `Reliability.ps1`、`Evaluation.ps1`、`Core.ps1`、`Invoke.ps1` 和薄入口。

职责：不可丢弃的事件账本、显式关系、精确重复、碰撞保留、Workstream 引用及人类视图渲染。`Attribution` schema 归该工作树维护，但归属评价算法由 Evaluation 工作树在其模块内实现；接口冲突交给集成负责人裁决。

## Evaluation 工作树

可修改：

- `scripts/InternDailyDraft/Evaluation.ps1`
- `references/evaluation-policy.schema.json`
- `tests/v0.12/evaluation/**`

禁止修改：除上述三个范围外的所有文件，特别是 `Reliability.ps1`、`EventWorkstream.ps1`、`Rendering.ps1`、`Core.ps1`、`Invoke.ps1` 和薄入口。

职责：过滤优先级、唯一主归属决策、五类成果语义、模型证据上限和人工复核策略。不得读取新来源、修改来源状态或扩展权限。

## 仅集成负责人可写

- `scripts/New-InternDailyDraft.ps1`
- `scripts/InternDailyDraft/Core.ps1`
- `scripts/InternDailyDraft/Invoke.ps1`
- `docs/v0.12/**`
- `SKILL.md`
- `README.md`
- `CHANGELOG.md`
- `references/config.template.json`
- `references/runtime-manifest.json`
- `references/audit-artifact.schema.json`
- `package.json`
- `package-lock.json`
- `agents/openai.yaml`
- `LICENSE`
- `tests/v0.12/integration/**`
- 所有既有测试
- 所有既有飞书、凭据、OAuth、调度和桥接脚本

集成负责人还负责跨模块接口、公共行为冻结、集成与匿名历史格式评估、manifest、完整验收、三方合并顺序和最终安装裁决。安装更新不属于任何后续工作树的默认授权。

## 合并纪律

1. 每个工作树从同一 `SEAM_COMMIT` 创建。
2. 提交前运行本范围测试和 R1 characterization。
3. 只提交白名单文件；用基于 `SEAM_COMMIT` 的 changed-files 检查证明无越权。
4. 集成时先验证 schema/接口，再按 Reliability、Event/workstream、Evaluation 的依赖结果接线；顺序不授予跨范围写权限。
5. 冲突由集成负责人解决。工作树不得通过重写 seam 文件规避冲突。

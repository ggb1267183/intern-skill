# v0.12 事件、工作流与审计字段

## 契约级别

`references/*.schema.json` 是 Draft 2020-12 严格骨架，使用 `additionalProperties: false` 冻结字段面。跨对象唯一性、引用完整性和状态转换由集成层验证；单个 JSON Schema 不能替代这些集合级不变量。

## InternEvent

`InternEvent` 是永久可追踪的安全事实单元。

| 字段组 | 字段 | 语义 |
| --- | --- | --- |
| 身份 | `eventId`, `eventKey` | `eventId` 是 v0.12 审计身份；`eventKey` 保留旧公式兼容，不因工作流变化而重算 |
| 来源 | `sourceType`, `sourceInstanceId`, `sourceRecordId` | 精确指出来源类型、来源实例和安全来源记录 |
| 时间 | `date`, `occurredAt` | 日报日期与可选精确发生时间 |
| 内容 | `actor`, `category`, `artifactType`, `title`, `details` | 仅允许已脱敏、可进入审计的内容 |
| 评价输入 | `confidence`, `relevance`, `reportDisposition` | 来源置信度、相关性和显式正文分流 |
| 状态 | `validityState`, `dedupState`, `visibility`, `reasonCodes` | 有效性、去重、可见性和确定性理由相互独立 |
| 证据 | `evidenceRefs`, `lineage` | 安全证据定位和 duplicate/collision/withdrawn/superseded 关系 |
| 兼容 | `legacyCompatibility` | 记录 v0.10/v0.11 来源、旧 eventKey 与手工工作流 |

状态转换：

- `validityState`: `current -> withdrawn | superseded | excluded`。后三者是终态；若来源产生新版本，应创建或恢复一个新的 current 事件并用 lineage 连接，不能覆盖旧事件。
- `dedupState`: 初始 `unique`；精确重复可标为 `duplicate` 并指向保留事件；键相同但内容不同标为 `collision`，所有碰撞成员保留并进入审计。
- `visibility`: 初始按策略解析为 `eligible`、`review_only` 或 `excluded`。excluded 不进入主稿或人工复核，但事件仍在 audit。

## Workstream

`Workstream` 是事件的组织视图，不是事件容器。

| 字段 | 语义 |
| --- | --- |
| `workstreamId`, `title` | 工作流身份与人类标签 |
| `state` | `proposed`, `active`, `blocked`, `completed`, `archived` |
| `eventIds` | 唯一的事件引用；禁止嵌入事件正文 |
| `completionBasisEventIds` | 使 completed 可审计的直接证据事件引用 |
| `createdAt`, `updatedAt` | 工作流版本时间 |
| `legacyManualLabel` | v0.10 手工标签的可选兼容字段 |

允许的状态转换：

- `proposed -> active | archived`
- `active -> blocked | completed | archived`
- `blocked -> active | archived`
- `completed -> archived`
- `archived` 为终态

`completed` 必须至少有一个可证明完成的 `completionBasisEventIds`，不能只依赖模型候选或标题推断。

## Attribution

`Attribution` 决定事件在当前人类主稿中的唯一主归属和成果语义。

| 字段 | 语义 |
| --- | --- |
| `attributionId`, `eventId` | 归属决策身份和目标事件 |
| `state`, `workstreamId` | `assigned` 必须引用工作流；`unassigned` 或 `withheld` 必须为 null |
| `isPrimary` | 固定为 true；集合层保证每个 current 事件恰有一条 |
| `outcomeClass` | 五类互斥成果语义 |
| `decisionBasis`, `confidence`, `reasonCode` | 规则、显式关系、人工确认或旧版映射的可审计依据 |
| `needsHumanReview`, `attributedAt` | 复核要求与决策时间 |

成果分类：

- `completed`: 有直接证据证明交付物、代码、测试、部署或明确任务已完成。
- `progress`: 有直接证据证明工作推进，但不能证明完成。
- `problem_discovered`: 发现了问题、风险或缺陷；不自动表示工作被阻塞。
- `blocked`: 有证据表明当前无法继续，并能指出仍存在的阻塞条件。
- `evidence_only`: 只有上下文、候选、观察或不足以支持上述四类的证据。

模型候选的上限是 `evidence_only`。从 `evidence_only` 升级必须新增非模型直接证据或人工确认，并产生新的归属决策版本。重新归属必须原子替换当前 Attribution，同时保留旧决策的 audit lineage，不能让一个 current 事件短暂或最终拥有两个主归属。

## SourceStatus

每个来源实例每次运行恰有一条 `SourceStatus`。

| 状态 | 含义 |
| --- | --- |
| `disabled` | 已配置但明确关闭，未尝试读取 |
| `not_configured` | 缺少可用配置，未尝试读取 |
| `policy_blocked` | 配置存在，但安全或授权策略禁止读取 |
| `unavailable` | 运行环境或适配器不可用 |
| `read_failed` | 已尝试读取但没有可靠结果 |
| `partial` | 部分读取成功，存在明确失败或缺口 |
| `truncated` | 因项目、行、字节、页或运行时上限截断 |
| `unverifiable` | 可保留安全候选，但完整窗口无法验证 |
| `empty` | 已启用且完整读取成功，目标窗口内确实为零记录 |
| `ok` | 已启用且完整读取成功，并有可计数结果 |

`disabled`、`not_configured` 和 `policy_blocked` 的 completeness 必须是 `not_attempted`。`read_failed`、`partial`、`truncated` 和 `unverifiable` 不能降级为 `empty`。来源从一次运行到下一次运行可以改变状态，但每次运行的原状态都保留在 audit，不原地重写历史。

## CutoffMetadata

`CutoffMetadata` 与一条 `SourceStatus` 一一引用，描述目标窗口和未读取边界：

- `windowStart`, `windowEnd`: 声明的日报窗口。
- `isComplete`, `wasTruncated`, `cutoffKind`: 是否完整、是否截断及具体上限类型。
- `configuredLimit`, `lastObservedCursor`: 安全的限制值与最后位置；不得包含原始消息或裸外部 ID。
- `coverageStart`, `watermark`: 长连接或增量来源的实际覆盖边界。
- `unverifiableScopes`: 历史覆盖、实时编辑、旧话题回复或撤回完整性等不可验证范围。
- `reasonCode`: 固定、无私密信息的原因码。

`isComplete=true` 时必须满足 `wasTruncated=false`、`cutoffKind=none` 且无不可验证范围。读取失败不是“零活动”，截断也不是完整窗口。

## EvaluationPolicy

策略骨架冻结以下优先级：

1. 显式 `reportDisposition`
2. `exclude_keyword`
3. `low_relevance`
4. include 或 high relevance
5. 默认进入复核

其中显式 `communication` 与 `review_only` 保持 v0.11 分流；对普通事件，exclude 优先于 include、高相关性和普通复核。策略同时禁止标题相似度自动跨来源合并，要求 current 事件恰有一个 Attribution，并冻结全部飞书关闭时“Markdown 隐藏噪声、audit 保留 disabled”的双层行为。

## v0.10 兼容

- 已脱敏手工笔记和手工沟通继续产生事件，不要求用户迁移旧输入。
- 旧 `eventKey` 公式原样保留；v0.12 `eventId` 在其上建立审计身份，不反向改写旧 key。
- 无 v0.12 节点的旧配置继续采用默认关闭和既有十章节输出。
- 兼容映射不得把手工文本或模型候选自动升级为 completed。

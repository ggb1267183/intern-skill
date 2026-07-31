# intern-skill v0.12 架构契约

## 状态与范围

本目录最初冻结 v0.12 的 seam、数据边界和后续工作树所有权；当前集成工作树已经接通严格 schema、运行时 ledger、评价、唯一 Attribution、Markdown 和 audit JSON sidecar。状态仍是 `integration_candidate`；安装、推送和发布都需要另行授权。

v0.12 的首要目标是提高可靠性、可追踪性和评价准确性。扩大飞书长连接权限、事件类型、群范围、历史回补或发送能力不在首要目标内。

## 分层

```mermaid
flowchart LR
    S["来源适配器"] --> R["Reliability：读取结果与边界"]
    R --> E["不可丢弃的安全 InternEvent 账本"]
    E --> V["Evaluation：可见性与成果分类"]
    E --> W["Event/Workstream：关系与工作流"]
    V --> A["Integration：唯一主 Attribution"]
    W --> A
    R --> J["Audit JSON"]
    E --> J
    W --> J
    A --> J
    J --> M["Rendering：人类 Markdown"]
```

各层职责如下：

- `Core.ps1` 提供无领域归属的路径、配置、文本和稳定标识辅助函数。
- `Reliability.ps1` 负责来源读取、每个来源实例的 `SourceStatus`、`CutoffMetadata` 截断与覆盖边界；它不能决定事件属于哪个工作流。
- `EventWorkstream.ps1` 负责事件身份、精确去重、碰撞保留、显式关系和 `Workstream` 引用；它不能评价完成状态。
- `Evaluation.ps1` 负责过滤优先级、证据门禁和五类成果语义；它不能读取新来源、选择人类分区或改变来源权限。
- `Rendering.ps1` 只把已决策的人类视图渲染为固定结构，不拥有审计事实。
- `Invoke.ps1` 适配 v0.10/v0.11 事件、编排各层、形成当前 Attribution、合并同日期历史，并写入同目录 Markdown 与 audit JSON；薄入口保留公共 CLI、直接执行与 dot-source 行为。

## 不变量

1. 每条通过安全规范化的原始 `InternEvent` 都进入审计账本。精确重复可以在主稿折叠，但 duplicate lineage 不得丢失。
2. collision、withdrawn、superseded 和 excluded 都是可审计状态，不等同于删除。
3. `Workstream` 只保存 `eventId` 引用，不复制或拥有事件正文；删除或重建工作流不得删除事件。
4. 不得仅凭标题相似度跨来源自动合并。跨来源关系必须有稳定身份、明确引用、确定性规则或人工确认。
5. 每个当前有效事件恰有一个当前 `Attribution`。同一事件在面向用户的主稿中只能有一个主归属。
6. `completed`、`progress`、`problem_discovered`、`blocked` 和 `evidence_only` 不得互相代替。
7. 模型输出最多是 `evidence_only` 候选，不能证明代码、测试、部署或任务完成。
8. `SourceStatus` 每个来源实例一条；关闭、未配置、策略阻塞、读取失败、截断、部分覆盖和不可验证必须明确呈现。
9. `empty` 只表示来源已启用、读取成功且完整、目标窗口内为零记录。
10. Markdown 是人类视图，audit JSON 是证据与 lineage 视图。Markdown 隐藏不等于审计删除。
11. 同日期下一代必须先校验上一代 Markdown/audit 的 generation、日期、UTF-8 哈希与 schema；成功后保留原事件和事实，并把上一代 current 视图追加到 `generationHistory`。
12. 两个输出文件各自原子替换但不构成跨文件事务。代际标记或哈希不匹配必须可检测并失败关闭，不得自动覆盖人工修改、损坏或半完成的一对文件。

## 生产事实适配器

- Git commit 产生与 commit 引用绑定的 verified `commit/recorded`，最多升级为 `progress`。
- Git dirty workspace 只产生 workspace 快照引用；它保持 `evidence_only`、`withheld`、`audit_only`，不能证明实现推进。
- Codex session 当前没有可由本技能独立验证的版本化调用—结果 envelope。工具 payload 自报的 `resultKind`、`call_id` 和 `exitCode` 即使彼此看似匹配，也只保留为低信任上下文，不生成 verified `test_result`，不能映射为 completed 或 problem_discovered。以后启用该适配器前必须同时证明顶层记录类型、调用关联、测试命令分类和工具拥有的退出状态。
- Codex `task_complete`、Agent/模型文本、自然语言完成或 blocker 声明均不构成事实。当前生产入口没有 blocker、deployment、artifact、acceptance 或一般 task result 的 verified 结构化适配器。
- 飞书沟通保持 `communication` 分流和人工复核，成果语义为 `evidence_only`；v0.12 不扩大任何飞书读取或连接范围。

## 跨次账本与写入边界

audit 根对象用 `generationId`、`previousGenerationId`、`generatedForDate`、`markdownSha256` 绑定人类稿，并保存 `internEvents`、`evidenceFacts`、当前 `workstreams`/`attributions`/来源视图和 `generationHistory`。同日期重跑只追加新一代，不删除旧 occurrence、终态 lineage 或事实。

写入流程在同一 output/date 命名互斥锁内运行；两个文件先写同目录唯一临时文件、落盘刷新并重新解析校验，再逐个原子替换。该协议提供单文件原子性、串行化和失配检测，不声称跨文件事务。若第一替换成功而第二替换失败，下一次运行必须拒绝该不一致对，等待显式恢复。

## 公共行为冻结

- 保留 v0.10 已脱敏手工笔记、手工沟通和旧 `eventKey` 公式。
- `reportDisposition=communication` 与 `review_only` 保留既有显式分流；普通事件中 `exclude_keyword` 优先于 include、高相关性和默认复核。
- excluded 事件不进入主稿或人工复核，但 audit 保留 `visibility=excluded` 与 `reasonCode=exclude_keyword`。
- 所有飞书来源关闭时，Markdown 隐藏“飞书沟通摘要 0 项”和三条飞书详细 SourceStatus；audit 仍为每个飞书来源记录 `disabled`。
- 固定十章节、CLI 参数、退出码和通用安全错误文本保持兼容。Markdown 继续使用严格 UTF-8 与既有 BOM 合同；新 audit JSON 使用无 BOM UTF-8，读取器仍接受旧 BOM audit 以支持同日续跑。
- CLI 仍只向标准输出返回 Markdown 路径；audit sidecar 固定为同目录 `intern-log-YYYY-MM-DD.audit.json`，不会回显私有路径或内容。数据源段分别标出 current-view 数量与包含历史的 audit ledger 总量。

## 安全边界

- schema 和 audit 只允许安全标识、固定状态、计数、截断元数据及已脱敏文本；不得写入凭据、原始消息、裸外部 ID、私有路径或异常栈。
- 持久化前最后一道文本门统一替换标签型秘密、Bearer/JWT、常见云 access-key ID、提供商令牌和私钥材料；净化声明必须与最终文本复扫一致。
- 来源读取失败必须失败关闭。已有成功来源的安全事件可以保留，但相应来源必须标为 `partial`、`read_failed` 或 `unverifiable`，不能标为 `empty`。
- v0.12 不改变飞书 endpoint、OAuth scope、应用权限、DPAPI、handoff、调度或桥接安全边界。
- 安装副本只有在完整集成验收通过且获得另行明确授权后才能更新。

## Seam 提交与回滚点

- R1 冻结两项已裁决行为和 characterization；回滚点是 v0.11 基线提交。
- R2 只做函数搬移、薄入口和 seam-aware 测试适配；回滚点是 R1 提交。R1 与 R2 在同一隔离 fixture 下必须 Markdown 字节一致。
- R3 只新增文档与 schema 骨架；回滚点是 R2 提交。

任一阶段失败时停止在最近一个已通过的回滚点。不得通过修改安装副本、跳过失败测试或扩大外部权限来修复 seam。

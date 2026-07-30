# intern-skill v0.12 架构契约

## 状态与范围

本目录冻结 v0.12 的 seam、数据边界和后续工作树所有权。当前 schema 是严格骨架，不表示 audit JSON 已在运行时落盘。任何实现都必须先满足 characterization，再扩充 schema 与测试，最后由集成负责人统一接线。

v0.12 的首要目标是提高可靠性、可追踪性和评价准确性。扩大飞书长连接权限、事件类型、群范围、历史回补或发送能力不在首要目标内。

## 分层

```mermaid
flowchart LR
    S["来源适配器"] --> R["Reliability：读取结果与边界"]
    R --> E["不可丢弃的安全 InternEvent 账本"]
    E --> W["Event/Workstream：关系与工作流"]
    E --> A["Evaluation：唯一主归属与成果分类"]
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
- `Evaluation.ps1` 负责过滤优先级、`Attribution` 和五类成果语义；它不能读取新来源或改变来源权限。
- `Rendering.ps1` 只把已决策的人类视图渲染为固定结构，不拥有审计事实。
- `Invoke.ps1` 按既有顺序编排各层；薄入口保留公共 CLI、直接执行与 dot-source 行为。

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

## 公共行为冻结

- 保留 v0.10 已脱敏手工笔记、手工沟通和旧 `eventKey` 公式。
- `reportDisposition=communication` 与 `review_only` 保留既有显式分流；普通事件中 `exclude_keyword` 优先于 include、高相关性和默认复核。
- excluded 事件不进入主稿或人工复核，但 audit 保留 `visibility=excluded` 与 `reasonCode=exclude_keyword`。
- 所有飞书来源关闭时，Markdown 隐藏“飞书沟通摘要 0 项”和三条飞书详细 SourceStatus；audit 仍为每个飞书来源记录 `disabled`。
- 固定十章节、UTF-8、CLI 参数、退出码和通用安全错误文本保持兼容。

## 安全边界

- schema 和 audit 只允许安全标识、固定状态、计数、截断元数据及已脱敏文本；不得写入凭据、原始消息、裸外部 ID、私有路径或异常栈。
- 来源读取失败必须失败关闭。已有成功来源的安全事件可以保留，但相应来源必须标为 `partial`、`read_failed` 或 `unverifiable`，不能标为 `empty`。
- v0.12 不改变飞书 endpoint、OAuth scope、应用权限、DPAPI、handoff、调度或桥接安全边界。
- 安装副本只有在完整集成验收通过且获得另行明确授权后才能更新。

## Seam 提交与回滚点

- R1 冻结两项已裁决行为和 characterization；回滚点是 v0.11 基线提交。
- R2 只做函数搬移、薄入口和 seam-aware 测试适配；回滚点是 R1 提交。R1 与 R2 在同一隔离 fixture 下必须 Markdown 字节一致。
- R3 只新增文档与 schema 骨架；回滚点是 R2 提交。

任一阶段失败时停止在最近一个已通过的回滚点。不得通过修改安装副本、跳过失败测试或扩大外部权限来修复 seam。

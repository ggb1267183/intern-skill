# v0.12 验收与停止条件

## Seam 基线验收

在创建后续工作树前，必须同时满足：

- 分支从精确 v0.11 基线产生，且只有规定的 R1、R2、R3 三个本地提交。
- R1 已冻结 exclude 优先和全部飞书关闭时的人类视图降噪。
- R2 保留 57 个原函数的名称、签名和函数文本；六个模块 dot-source 不执行主流程，重复加载无输出。
- 同一隔离配置与证据下，R1 与 R2 Markdown 原始字节一致。
- 公共参数 `ConfigPath`、`Date`、内部 `FeishuRunId`、退出码和通用安全错误文本一致。
- v0.10 配置、手工笔记、手工沟通、旧 eventKey、sessions 与 archived_sessions 兼容。
- 固定十章节和严格 UTF-8 输出通过。
- 安装副本和私有状态未改变。

## 后续工作树验收

每个工作树必须：

1. 只修改 `file-ownership.md` 白名单。
2. 为新增状态、边界和失败路径增加本范围合成测试。
3. 保持 R1 characterization 全部通过。
4. 对所有输入截断、读取失败、来源关闭、未配置、策略阻塞和不可验证窗口给出显式状态。
5. 不使用真实飞书、DeepSeek、GitHub 或其他远端验收，不安装依赖，不注册计划任务。
6. 不在 fixture、日志、异常或提交中包含秘密、真实消息、裸外部 ID、私有路径或业务内容。

专项条件：

- Reliability：逐来源实例状态完整；`empty` 只用于成功完整零记录；cutoff 与覆盖缺口可审计。
- Event/workstream：原始事件不可丢弃；duplicate、collision、withdrawn、superseded、excluded lineage 完整；Workstream 只引用 eventId。
- Evaluation：每个 current 事件恰有一个主 Attribution；五类成果互斥；模型候选不能证明完成；exclude 普通事件不进入主稿或复核。

## 集成验收矩阵

必须运行并全部通过：

- `tests/characterization/Test-InternDailyDraft-Seams.ps1`
- 当前全部安全离线 PowerShell 测试
- `tests/Test-FeishuEventBridge.js`
- Windows PowerShell 5.1 对入口、六模块和测试的 AST/语法检查
- 所有新增 schema 的严格 JSON 解析及 Draft 2020-12 声明、严格对象和关键字结构检查
- skill quick validation
- 基于基线提交的越权文件检查
- 私有内容、凭据形态、裸外部 ID、异常栈和绝对私有路径残留扫描

任何必需项失败时不得声明通过，不得提供可用于创建工作树的 `SEAM_COMMIT`。

## v0.12.0 本地发布验收结果

2026-07-31 的 `feature/v0.12-integration` 候选提交 `0e1c9c4dcde3646f37808930da4aa6f65dc1c44b` 已完成以下本地门禁：

- 22 个 PowerShell runner 与 1 个 Node runner 共 330 项检查通过，失败 0。专项结果包括 seam characterization 11、主回归 47、手工沟通 31、只读采集 45、reliability 18、tail/recent/workspace 3、event/workstream/rendering 15、evaluation 37、integration 5、生产 CLI 10、严格布尔 5、跨次账本/故障注入/并发 7、独立三代修订链 1、匿名历史 7、Node bridge 7；其余 OAuth、凭据、调度、事件设置/状态/worker/draft 与本地进程 E2E 全部通过。
- 匿名历史格式评估五类 outcome 全覆盖，7 个匿名合成 case 精确匹配 7 个；语料 provenance 固定为 `synthetic-anonymized-contract-corpus`，不得称为真实历史或真实飞书验收。
- Windows PowerShell AST 51/51 文件无语法错误；JSON 17/17 可解析；7 个 v0.12 schema 均声明 Draft 2020-12、严格顶层对象和 `additionalProperties=false`。
- runtime manifest 发布转换前为 `0.12.0`、`integration_candidate`；完整门禁通过后仅把发布元数据转换为 `released`。43 个无重复且全部存在的白名单文件包含 `LICENSE` 与 audit-artifact 根 schema，不包含 tests、docs、examples、node_modules 或私有/生成路径。
- npm package dry-run 为 4 个文件，tests/docs/examples/private/generated 命中为 0；package、lockfile 根版本均为 `0.12.0`，SDK 仍精确固定为 `1.70.0`。
- skill quick validation、agent YAML 严格校验、`git diff --check` 和 seam characterization 11/11 通过；runtime host 私有绝对路径、裸外部 ID、凭据字面量、异常栈残留均为 0，源码工作树内私有/生成路径为 0。
- 全新上下文的独立前向复验分别覆盖公开 CLI 隐私/分类、同日三代 ledger 与 withheld、manifest/package/Node JSON 互操作；修复后最终三组均通过。公开 CLI 复验的 12 个精确敏感诱饵和 11 类不安全形态残留均为 0。
- 候选提交由 seam `357fdd6a3fa0c8d3a02e3a9bacad9741ce606bcf` 形成，包含 39 个已审查文件；提交后工作树干净，并再次通过 reliability 18、生产 CLI 10、integration 5、跨次账本 7、独立三代修订链 1 和严格布尔 5。

这些结果与本轮用户明确授权共同支持本地发布提交、`v0.12.0` 标签和 manifest 白名单安装。该验收轮次本身没有执行远端 push 或 PR；后续远端同步必须另行明确授权。真实飞书/DeepSeek 调用和计划任务变更仍不在授权范围内。

## 人类稿与 audit 验收

- 人类 Markdown 继续使用固定十章节，只显示当前、可见、唯一主归属的事件。
- audit JSON 保存所有安全 InternEvent、EvidenceFact、Workstream 引用、Attribution、SourceStatus、CutoffMetadata 和同日期 `generationHistory`。
- Markdown 折叠或隐藏 duplicate、withdrawn、superseded、excluded、disabled 零值噪声时，audit 对应记录仍存在。
- 本代未再次观察到的旧事件继续留在 audit，但不会重放到人类稿；同一 occurrence 的内容修订产生新事件并用 supersession lineage 保留旧版。
- Markdown generation marker、UTF-8 SHA-256、严格 prior-pair 校验和同 output/date mutex 共同保护重跑；两个文件各自原子替换，但不声称跨文件事务，检测到失配时失败关闭。
- 所有飞书来源关闭时，Markdown 不显示飞书摘要零值和三条详细状态；audit 中每个飞书来源实例状态为 `disabled`。

## 安全与非目标

- 不扩大飞书长连接范围，不新增发送能力，不改变 scope、endpoint、OAuth、DPAPI、handoff、调度或桥接安全合同。
- 不把本地合成 fixture 称为真实飞书验收。
- 该验收轮次未 push 或创建 PR；远端同步是后续单独授权、单独核验的发布步骤。不运行真实飞书/DeepSeek 调用，也不改变计划任务。
- 只有完整集成验收和明确安装授权同时成立时才更新安装副本；更新必须备份旧 manifest 文件并保留私有配置、凭据、state、sessions 和既有日报。

## 回滚与停止

- R1 失败：回到 v0.11 基线，重新裁决行为。
- R2 失败：回到 R1，保留已冻结行为和 characterization。
- R3 失败：回到 R2，不向后续工作树发布不完整契约。
- 后续任一工作树越权或破坏公共行为：拒绝该提交，其他工作树不代为修改其范围。
- 集成验收失败：停在最近的已通过提交并报告失败证据，不用安装副本或真实外部调用绕过。
- v0.12.0 的源码发布点由发布标签及其提交确定；发布前候选回滚点是 `0e1c9c4dcde3646f37808930da4aa6f65dc1c44b`。安装回滚使用安装时在 `%LOCALAPPDATA%\intern-skill\release-backups` 下创建的 v0.11 manifest 文件备份。执行 worktree/分支删除仍需另行明确授权。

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

## 人类稿与 audit 验收

- 人类 Markdown 继续使用固定十章节，只显示当前、可见、唯一主归属的事件。
- audit JSON 保存所有安全 InternEvent、Workstream 引用、Attribution、SourceStatus 和 CutoffMetadata。
- Markdown 折叠或隐藏 duplicate、withdrawn、superseded、excluded、disabled 零值噪声时，audit 对应记录仍存在。
- 所有飞书来源关闭时，Markdown 不显示飞书摘要零值和三条详细状态；audit 中每个飞书来源实例状态为 `disabled`。

## 安全与非目标

- 不扩大飞书长连接范围，不新增发送能力，不改变 scope、endpoint、OAuth、DPAPI、handoff、调度或桥接安全合同。
- 不把本地合成 fixture 称为真实飞书验收。
- 不 push、不创建 PR、不发布、不安装。
- 完整集成验收及另行明确授权之前，不更新安装副本。

## 回滚与停止

- R1 失败：回到 v0.11 基线，重新裁决行为。
- R2 失败：回到 R1，保留已冻结行为和 characterization。
- R3 失败：回到 R2，不向后续工作树发布不完整契约。
- 后续任一工作树越权或破坏公共行为：拒绝该提交，其他工作树不代为修改其范围。
- 集成验收失败：停在最近的已通过提交并报告失败证据，不用安装副本或真实外部调用绕过。

# CODEX_CONTEXT

## Project

intern-skill

## Purpose

面向工程研发过程记录的 AI Agent 工具。

## Current Version

v0.9.0

## Completed Features

- InternEvent event model
- Git analysis
- Codex session summary
- confidence scoring
- relevance scoring
- artifactType classification
- human intervention extraction
- SourceStatus reporting
- eventKey event identity
- duplicateCount tracking
- exact same-source event deduplication
- deterministic lightweight summary
- SourceStatus deduplication statistics
- offline PowerShell 5.1 tests
- daily log generation

## Architecture

Current pipeline:

```text
source
  (Git / Codex / Manual Notes)
  ↓
InternEvent
  (artifactType / relevance / confidence)
  ↓
exact same-source deduplication
  ↓
lightweight relation
  ↓
filter
  ↓
deterministic lightweight summary
  ↓
daily markdown

SourceStatus is a parallel status channel for source availability and pipeline counts.
```

## Important Design Decisions

- Git 优先作为事实来源。
- Codex 用于过程记录。
- 不夸大 Agent 贡献。
- 人工最终确认。
- 低相关事件进入人工确认区，而不是自动删除。
- 当前版本保持本地 PowerShell 实现。
- 配置缺失进入 SourceStatus，不进入实习事件。
- 只折叠 eventKey 和身份字段均一致的同源事件。
- Git、Codex、Manual Notes 永远不自动跨来源合并。
- lightweight summary 只复用过滤后的标题和确定性计数，不调用 LLM。
- eventKey 冲突保留全部事件并进入人工确认。

## Constraints

Do not:

- 修改业务仓库
- 上传敏感信息
- 上传真实日志/session
- 引入数据库
- 引入外部服务
- 使用 LLM 生成摘要
- 自动跨来源语义合并

## v0.9.0 Non-Goals

- GitHub collector
- weekly report
- project status
- semantic merge
- LLM summary

## Future TODO

- opt-in read-only GitHub event collection
- project status
- weekly report
- evaluate stronger cross-source relation without automatic merging

## Validation

Run the offline Windows PowerShell 5.1 test suite with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/Test-New-InternDailyDraft.ps1
```

The suite uses temporary fixed fixtures and does not require Pester or network access.

## Codex Working Rules

When modifying this project:

1. 先分析。
2. 输出计划。
3. 最小修改。
4. 测试。
5. 汇报风险。

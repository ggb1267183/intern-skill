# CODEX_CONTEXT

## Project

intern-skill

## Purpose

面向工程研发过程记录的 AI Agent 工具。

## Current Version

v0.8.1

## Completed Features

- InternEvent event model
- Git analysis
- Codex session summary
- confidence scoring
- relevance scoring
- artifactType classification
- human intervention extraction
- SourceStatus reporting
- daily log generation

## Architecture

Current pipeline:

```text
source
  (Git / Codex / Manual Notes)
  ↓
InternEvent
  ↓
artifactType / relevance
  ↓
filter
  ↓
confidence
  ↓
lightweight relation
  ↓
daily markdown
```

## Important Design Decisions

- Git 优先作为事实来源。
- Codex 用于过程记录。
- 不夸大 Agent 贡献。
- 人工最终确认。
- 低相关事件进入人工确认区，而不是自动删除。
- 当前版本保持本地 PowerShell 实现。
- 配置缺失进入 SourceStatus，不进入实习事件。

## Constraints

Do not:

- 修改业务仓库
- 上传敏感信息
- 上传真实日志/session
- 引入数据库
- 引入外部服务

## Future TODO

- event deduplication
- better summary
- project status
- weekly report

## Codex Working Rules

When modifying this project:

1. 先分析。
2. 输出计划。
3. 最小修改。
4. 测试。
5. 汇报风险。

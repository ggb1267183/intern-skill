# intern-skill

AI-assisted engineering workflow memory and internship daily log generator.

## Current Version

v0.8

## Overview

intern-skill turns local engineering activity into structured daily internship log drafts. It reads short evidence from Codex sessions, Git repository activity, and manual notes, then produces a concise Markdown report with confidence labels and a human review area.

The tool is designed for local-first workflows. It does not upload private code, read remote services by default, or replace human technical judgment.

## 项目简介

intern-skill 是一个面向工程研发场景的 AI Agent 辅助工具。

它通过采集和整理：

- Codex 开发过程
- Git 代码变化
- 人工补充信息

生成结构化实习日志草稿。

这个工具的定位不是替代工程师写判断结论，而是帮助工程师把每天真实发生的研发过程整理成可检查、可追溯、可修改的日志初稿。AI 负责整理研发证据，人工负责技术判断和最终确认。

## Project Origin / 项目来源

This project is based on:

https://github.com/Orange-master/intern.skill.git

Licensed under the MIT License.

本项目基于 `Orange-master/intern.skill` 进行二次开发。原项目采用 MIT License。

当前版本新增和完善：

- InternEvent 事件模型
- Git commit/workspace 分析
- Codex session 摘要
- confidence/relevance 评分
- artifactType 分类
- 人工介入识别
- 工程实习日志生成模板

## Features / 核心功能

- InternEvent architecture
- Git evidence collection
- Git workspace change analysis
- Codex session summarization
- Confidence and relevance scoring
- Artifact classification
- Human review support
- Windows PowerShell workflow

## Installation / 使用方式

Copy this repository into your Codex skills directory:

```powershell
Copy-Item -Recurse .\intern-skill "$HOME\.codex\skills\intern-skill"
```

在 Windows 上也可以使用：

```powershell
Copy-Item -Recurse .\intern-skill "$env:USERPROFILE\.codex\skills\intern-skill"
```

安装后，Codex 会在需要生成实习日志草稿时加载该 skill。

## Configuration / 配置

Start from:

```text
references/config.template.json
```

For daily local use, copy the public template to a private local config:

```powershell
Copy-Item references/config.template.json references/config.local.json
```

Then run with:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/New-InternDailyDraft.ps1 -ConfigPath references/config.local.json
```

Do not commit `references/config.local.json`. It is ignored by the repository `.gitignore` rules.

Example:

```json
{
  "outputDirectory": "%USERPROFILE%\\Documents\\intern-logs",
  "gitRepositories": [
    "D:\\your-project\\repository"
  ],
  "codex": {
    "sessionsDirectory": "%USERPROFILE%\\.codex\\sessions"
  },
  "feishu": {
    "manualNotesDirectory": "%USERPROFILE%\\Documents\\intern-notes"
  }
}
```

`gitRepositories` 只会读取显式配置的仓库，不会自动扫描本机项目。请不要把包含真实路径、私有仓库地址、飞书内容或本地 session 的配置文件提交到公开仓库。

## Generate Daily Log

```powershell
powershell -ExecutionPolicy Bypass -File scripts/New-InternDailyDraft.ps1 -ConfigPath references/config.template.json -Date 2026-07-08
```

生成结果是 Markdown 草稿，提交前应由人工确认。

## Output

The generated daily log uses these sections:

- 今日完成工作
- 遇到的问题
- Agent解决部分
- 人工介入点
- 失败原因
- 明日改进计划
- 人工确认区

## Limitations

- Does not use GitHub API.
- Does not automatically read PR review threads.
- Does not automatically read GitHub Actions logs.
- Codex summaries are heuristic and require human confirmation.
- Final internship logs should always be reviewed before submission.

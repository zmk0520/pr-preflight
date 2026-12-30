# PR Preflight · 算力下乡

[![License: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](LICENSE)
[![Python 3.9+](https://img.shields.io/badge/Python-3.9%2B-3776AB.svg)](scripts/preflight.py)
[![Agent Skills](https://img.shields.io/badge/Agent%20Skills-Codex%20%7C%20Antigravity%20%7C%20Multi--Agent-111827.svg)](#支持的-ai-agent-与路径)
[![CI](https://github.com/zmk0520/pr-preflight/actions/workflows/ci.yml/badge.svg)](https://github.com/zmk0520/pr-preflight/actions/workflows/ci.yml)

一个在提交开源 PR 前使用的多平台 **AI Agent Skill**（支持 **Codex、Antigravity、Gemini CLI、Cursor、Windsurf、OpenCode、GitHub Copilot** 及通用 `~/.agents/skills` 标准）。它阅读当前仓库的贡献指南和 CI，按实际要求在隔离临时副本中运行可用检查，如实记录失败、跳过以及只能在远端 CI 验证的部分。

## 一键部署

需要 **Git** 和 **Python 3.9+**。安装脚本默认不覆盖已有目录，部署前可先审阅 [工作流程](SKILL.md)、[执行脚本](scripts/preflight.py)、[Unix 安装脚本](scripts/install.sh) 与 [Windows 安装脚本](scripts/install.ps1)。

### macOS / Linux（一键脚本）

**自动检测本机已安装的 AI Agent 并部署**（推荐；多目标时以 `~/.agents/skills/pr-preflight` 为实体并软链到各 Agent，避免重复加载）：

```bash
curl -fsSL https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.sh | bash
```

**指定单个或多个 AI Agent 部署：**

```bash
# 同时部署到 Codex 与 Antigravity
curl -fsSL https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.sh | bash -s -- --agent codex,antigravity

# 仅部署到 Antigravity（~/.gemini/config/skills/pr-preflight）
curl -fsSL https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.sh | bash -s -- --agent antigravity

# 仅部署到 Codex（~/.codex/skills/pr-preflight）
curl -fsSL https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.sh | bash -s -- --agent codex

# 仅部署到跨工具通用目录（~/.agents/skills/pr-preflight，Codex / Antigravity / Gemini CLI 均可直接发现）
curl -fsSL https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.sh | bash -s -- --agent universal

# 安装到当前项目目录，便于团队共享（.agents/skills/pr-preflight）
curl -fsSL https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.sh | bash -s -- --scope project --agent antigravity
```

### Windows（PowerShell 一键脚本）

```powershell
# 自动检测本机已安装的 AI Agent 并部署
irm https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.ps1 | iex

# 指定同时部署到 Codex 与 Antigravity
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.ps1))) -Agent codex,antigravity

# 仅部署到当前项目目录
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.ps1))) -Scope project -Agent antigravity
```

### 本地克隆后离线部署、更新与卸载

如果你希望先审阅仓库再安装，或需要查看状态、更新、卸载：

```bash
git clone --depth 1 https://github.com/zmk0520/pr-preflight.git
cd pr-preflight

./scripts/install.sh --list                         # 查看各 Agent 路径与安装状态
./scripts/install.sh --dry-run --agent auto         # 仅预览，不写入文件
./scripts/install.sh --agent codex,antigravity      # 从本地离线安装
./scripts/install.sh --agent auto --update          # 覆盖更新已安装版本
./scripts/install.sh --uninstall                    # 卸载全部已安装副本
```

> 常用选项：`--agent all` 部署到全部受支持 Agent；`--mode copy` 强制每个目标独立复制；`--ref <tag|branch|sha>` 固定版本；`--no-verify` 跳过安装后自检。

## 支持的 AI Agent 与路径

| `--agent` 标识 | AI Agent | 全局安装路径（`--scope global`） | 项目级路径（`--scope project`） |
| :--- | :--- | :--- | :--- |
| `universal` (`agents`) | 跨工具通用标准（Codex / Antigravity / Gemini CLI 等） | `~/.agents/skills/pr-preflight` | `.agents/skills/pr-preflight` |
| `codex` | OpenAI Codex | `~/.codex/skills/pr-preflight` | `.codex/skills/pr-preflight` |
| `antigravity` (`agy`) | Google Antigravity | `~/.gemini/config/skills/pr-preflight` | `.agents/skills/pr-preflight` |
| `gemini` (`gemini-cli`) | Gemini CLI | `~/.gemini/skills/pr-preflight` | `.gemini/skills/pr-preflight` |
| `cursor` | Cursor | `~/.cursor/skills/pr-preflight` | `.cursor/skills/pr-preflight` |
| `windsurf` | Windsurf | `~/.codeium/windsurf/skills/pr-preflight` | `.windsurf/skills/pr-preflight` |
| `opencode` | OpenCode | `~/.config/opencode/skills/pr-preflight` | `.opencode/skills/pr-preflight` |
| `copilot` (`vscode`) | GitHub Copilot / VS Code | `~/.copilot/skills/pr-preflight` | `.github/skills/pr-preflight` |

> 说明：由于本仓库采用 **MITNC-1.1** 协议，安装器不内置 Claude Code 目标。

### 在不同 Agent 中触发

**Codex：**

```text
$pr-preflight 预检当前变更，按贡献指南和 CI 运行可用检查。列出未执行项及原因，不修改配置或推送。
```

**Antigravity / Gemini CLI / Cursor / Windsurf / OpenCode：**

```text
请使用 pr-preflight skill 预检当前仓库改动，按贡献指南和 CI 运行可用检查，列出失败、跳过和待 CI 验证项，不要修改工作树或推送。
```

## 仓库结构

```text
pr-preflight/
├── SKILL.md                 # Agent Skill 主流程与约束规范
├── LICENSE                  # MIT + No Capture License (MITNC-1.1)
├── README.md                # 使用与部署说明
├── agents/
│   └── openai.yaml          # Codex 界面展示名与默认提示词
├── scripts/
│   ├── preflight.py         # 本地改动扫描器与已审阅检查执行器（Python 3.9+）
│   ├── install.sh           # macOS / Linux 多 Agent 一键部署脚本
│   └── install.ps1          # Windows PowerShell 多 Agent 一键部署脚本
└── tests/
    ├── test_preflight.py    # 扫描器、计划校验与执行器单元测试
    └── test_install.py      # 一键部署脚本端到端测试
```

## 工作方式

- **清晰区分改动范围**：分别识别已提交、暂存、未暂存和未跟踪文件。使用本地基线，不自动同步或改动远端。
- **脚本索引 + Agent 复核**：`scripts/preflight.py scan` 收集仓库指南、CI 入口与工具配置清单并执行 Git 空白检查；AI Agent 复核工作流条件、版本、工作目录和实际命令后，在仓库外生成临时计划并运行。
- **临时副本只读执行**：在独立临时快照中运行审阅后的只读检查命令，记录退出码、耗时与日志。退出码为 0 时仍会核对跳过、零测试等提示，不凭退出码直接判通过。
- **如实报告缺口**：缺少 Git 元数据、已安装依赖、配套服务或平台支持时明确列明差异。绝不自动修复、安装依赖、提交、推送或创建 PR。

> **安全提示**：临时副本不能隔离任意代码。只在信任项目及依赖时运行其中的命令；对不可信仓库应使用容器/虚拟机隔离或仅做静态审阅。检查日志可能含有本地路径或环境信息，请勿直接公开。

## 复现实例

在 [CoreC-Dashboard #34](https://github.com/CoreC-Dev/CoreC-Dashboard/pull/34) 的源码上，21 个定向 Vitest 用例和 Git 空白检查均通过。Biome 2.6.6 仍标出了两个数组断言的排版问题，格式化建议与 [#36](https://github.com/CoreC-Dev/CoreC-Dashboard/pull/36) 的测试文件逐字节一致。复现使用 Linux 临时环境，未重跑完整远端 CI。

## 许可证

本仓库采用 **[MIT + No Capture License (MITNC-1.1)](LICENSE)**（`SPDX-License-Identifier: LicenseRef-MITNC-1.1`，源自 [the-shop/mitnc](https://github.com/the-shop/mitnc)）。

- **对绝大多数用户等同 MIT**：个人开发者、科研团队、开源社区及一般商业公司可免费使用、复制、修改、分发、再许可或商用。
- **反不对等知识捕获（No Capture）**：明确保留包括 EU 2019/790 Art. 4(3) 在内的文本与数据挖掘（TDM）权利，排除利用公开作品训练通用大模型却对公众施加非对称研究限制或 VIP 门控的 AI 实验室及其受控实体（完整条款与安全港/30 天纠正恢复机制见 [LICENSE](LICENSE)）。
- **性质说明**：`MITNC-1.1` 属于 **Source-Available（源码可用）** 许可证，而非 OSI 定义下的传统开源协议。

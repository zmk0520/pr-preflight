# PR Preflight · 算力下乡

一个在提交开源 PR 前使用的 Codex Skill。它阅读当前仓库的贡献指南和 CI，按实际要求运行可用检查，记录失败、跳过以及只能在 CI 验证的部分。

## 在 Mac 上安装

需要 Git、Python 3.9 或更新版本，以及支持本地 Skill 的 Codex。安装前可以先审阅 [工作流程](SKILL.md) 和 [执行脚本](scripts/preflight.py)。

```bash
(
  set -e
  dest="$HOME/.agents/skills/pr-preflight"
  mkdir -p "$HOME/.agents/skills"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    echo "目标路径已存在，未覆盖。"
    exit 1
  fi
  git clone --depth 1 https://github.com/zmk0520/pr-preflight.git "$dest"
  python3 -I "$dest/scripts/preflight.py" --help
)
```

在目标项目的 Codex 对话中输入以下请求。

```text
$pr-preflight 预检当前变更，按贡献指南和 CI 运行可用检查。列出未执行项及原因，不修改配置或推送。
```

## 工作方式

- 区分已提交、暂存、未暂存和未跟踪的改动。使用本地基线，不自动同步远端。
- Python 脚本建立候选清单，Codex 复核工作流条件、版本、工作目录和命令，然后编制临时计划并运行。单独执行 scan 只会生成清单和 Git 空白检查结果。
- 在临时副本运行已审阅的检查，按命令记录输出、退出码和耗时。退出码为零时仍须核对跳过和零测试等情况。
- 在缺少 Git 元数据、已安装依赖、配套服务或平台支持时，明确列出差异。不会自动提交、推送或创建 PR。

临时副本不能隔离任意代码。只在信任项目及依赖时运行其中的命令。对不可信仓库使用隔离环境或仅做静态审阅。检查日志可能含有本地信息，请勿直接公开。

## 复现实例

在 [CoreC-Dashboard #34](https://github.com/CoreC-Dev/CoreC-Dashboard/pull/34) 的源码上，21 个定向 Vitest 用例和 Git 空白检查均通过。Biome 2.6.6 仍标出了两个数组断言的排版问题，格式化建议与 [#36](https://github.com/CoreC-Dev/CoreC-Dashboard/pull/36) 的测试文件逐字节一致。复现使用 Linux 临时环境，未重跑完整远端 CI。

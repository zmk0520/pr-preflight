#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
#
# PR Preflight one-click skill deployer for Codex, Antigravity, Gemini CLI,
# Cursor, Windsurf, OpenCode, GitHub Copilot, and the universal ~/.agents standard.

set -euo pipefail

SKILL_NAME="pr-preflight"
DEFAULT_REPO_URL="${PR_PREFLIGHT_REPO:-https://github.com/zmk0520/pr-preflight.git}"
DEFAULT_REF="${PR_PREFLIGHT_REF:-main}"
ALL_AGENTS="universal codex antigravity gemini cursor windsurf opencode copilot"

AGENT_SPEC="auto"
AGENT_EXPLICIT=0
SCOPE="global"
PROJECT_DIR="."
MODE="auto"
REPO_URL="$DEFAULT_REPO_URL"
REF="$DEFAULT_REF"
SOURCE_DIR=""
FORCE_REMOTE=0
UPDATE=0
UNINSTALL=0
DRY_RUN=0
LIST_ONLY=0
NO_VERIFY=0
TMP_CLONE_DIR=""
RESOLVED_SRC_DIR=""

cleanup() {
  if [ -n "${TMP_CLONE_DIR:-}" ] && [ -d "$TMP_CLONE_DIR" ]; then
    rm -rf "$TMP_CLONE_DIR"
  fi
}
trap cleanup EXIT

usage() {
  cat <<'EOF'
PR Preflight · AI Agent Skill 一键部署脚本 (MITNC-1.1)

用法:
  install.sh [选项]
  curl -fsSL https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.sh | bash
  curl -fsSL https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.sh | bash -s -- --agent codex,antigravity

选项:
  -a, --agent <list>     目标 Agent，逗号分隔（默认: auto）
                         支持: auto, all, universal, codex, antigravity (agy),
                               gemini (gemini-cli), cursor, windsurf, opencode, copilot (vscode)
  -s, --scope <scope>    安装作用域: global（默认）或 project
  -p, --project-dir <d>  project 作用域下的项目根目录（默认: 当前目录 .）
  -m, --mode <mode>      多目标部署方式: auto（默认，多目标时共享软链）、symlink、copy
  -u, --update, --force  覆盖更新已安装的 pr-preflight Skill
      --uninstall        卸载已安装的 pr-preflight Skill
      --list             列出所有支持的 Agent 路径及当前安装状态
      --dry-run          仅预览将执行的操作，不修改文件系统
      --ref <ref>        远端拉取的分支、标签或提交（默认: main）
      --repo <url>       自定义 Git 仓库地址
      --source <dir>     从本地目录安装（离线模式）
      --remote           强制从远端仓库拉取，忽略当前本地检出
      --no-verify        安装后跳过 Python 3.9+ 与 preflight.py --help 自检
  -h, --help             显示此帮助信息

示例:
  install.sh                                   # 自动检测已安装的 AI Agent 并部署
  install.sh --agent codex,antigravity         # 同时部署到 Codex 与 Antigravity
  install.sh --agent universal                 # 仅部署到通用目录 ~/.agents/skills/pr-preflight
  install.sh --scope project --agent antigravity  # 安装到当前仓库的 .agents/skills/pr-preflight
  install.sh --update                          # 更新已安装的 Skill
  install.sh --uninstall                       # 卸载当前作用域下已安装的 Skill
EOF
}

log() {
  printf '%s\n' "$*"
}

warn() {
  printf '警告: %s\n' "$*" >&2
}

die() {
  printf '错误: %s\n' "$*" >&2
  exit 1
}

to_lower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

normalize_agent() {
  local raw
  raw="$(to_lower "$1")"
  case "$raw" in
    auto|all) printf '%s' "$raw" ;;
    universal|agents|shared) printf 'universal' ;;
    codex) printf 'codex' ;;
    antigravity|agy) printf 'antigravity' ;;
    gemini|gemini-cli) printf 'gemini' ;;
    cursor) printf 'cursor' ;;
    windsurf) printf 'windsurf' ;;
    opencode) printf 'opencode' ;;
    copilot|vscode|github-copilot) printf 'copilot' ;;
    claude|claude-code)
      die "本项目采用 MITNC-1.1 (MIT + No Capture) 协议，不提供 Claude Code 内置部署目标。支持的目标: universal, codex, antigravity, gemini, cursor, windsurf, opencode, copilot。"
      ;;
    *)
      die "未知 Agent 目标: '$1'。支持的目标: auto, all, universal, codex, antigravity, gemini, cursor, windsurf, opencode, copilot"
      ;;
  esac
}

agent_label() {
  case "$1" in
    universal)   printf 'Universal (~/.agents spec)' ;;
    codex)       printf 'OpenAI Codex' ;;
    antigravity) printf 'Google Antigravity' ;;
    gemini)      printf 'Gemini CLI' ;;
    cursor)      printf 'Cursor' ;;
    windsurf)    printf 'Windsurf' ;;
    opencode)    printf 'OpenCode' ;;
    copilot)     printf 'GitHub Copilot' ;;
    *)           printf '%s' "$1" ;;
  esac
}

agent_path() {
  local agent="$1"
  local scope="$2"
  local base="$3"
  if [ "$scope" = "global" ]; then
    case "$agent" in
      universal)   printf '%s/.agents/skills/%s' "$HOME" "$SKILL_NAME" ;;
      codex)       printf '%s/.codex/skills/%s' "$HOME" "$SKILL_NAME" ;;
      antigravity) printf '%s/.gemini/config/skills/%s' "$HOME" "$SKILL_NAME" ;;
      gemini)      printf '%s/.gemini/skills/%s' "$HOME" "$SKILL_NAME" ;;
      cursor)      printf '%s/.cursor/skills/%s' "$HOME" "$SKILL_NAME" ;;
      windsurf)    printf '%s/.codeium/windsurf/skills/%s' "$HOME" "$SKILL_NAME" ;;
      opencode)    printf '%s/.config/opencode/skills/%s' "$HOME" "$SKILL_NAME" ;;
      copilot)     printf '%s/.copilot/skills/%s' "$HOME" "$SKILL_NAME" ;;
    esac
  else
    case "$agent" in
      universal)   printf '%s/.agents/skills/%s' "$base" "$SKILL_NAME" ;;
      codex)       printf '%s/.codex/skills/%s' "$base" "$SKILL_NAME" ;;
      antigravity) printf '%s/.agents/skills/%s' "$base" "$SKILL_NAME" ;;
      gemini)      printf '%s/.gemini/skills/%s' "$base" "$SKILL_NAME" ;;
      cursor)      printf '%s/.cursor/skills/%s' "$base" "$SKILL_NAME" ;;
      windsurf)    printf '%s/.windsurf/skills/%s' "$base" "$SKILL_NAME" ;;
      opencode)    printf '%s/.opencode/skills/%s' "$base" "$SKILL_NAME" ;;
      copilot)     printf '%s/.github/skills/%s' "$base" "$SKILL_NAME" ;;
    esac
  fi
}

detect_installed_agents() {
  local found=""
  if [ -d "$HOME/.codex" ] || command -v codex >/dev/null 2>&1; then
    found="$found codex"
  fi
  if [ -d "$HOME/.gemini/config" ] || [ -d "$HOME/.gemini/antigravity" ] || command -v agy >/dev/null 2>&1; then
    found="$found antigravity"
  fi
  if [ -d "$HOME/.gemini/skills" ] || [ -f "$HOME/.gemini/settings.json" ] || command -v gemini >/dev/null 2>&1; then
    found="$found gemini"
  fi
  if [ -d "$HOME/.cursor" ] || command -v cursor >/dev/null 2>&1; then
    found="$found cursor"
  fi
  if [ -d "$HOME/.codeium/windsurf" ] || command -v windsurf >/dev/null 2>&1; then
    found="$found windsurf"
  fi
  if [ -d "$HOME/.config/opencode" ] || command -v opencode >/dev/null 2>&1; then
    found="$found opencode"
  fi
  if [ -d "$HOME/.copilot" ]; then
    found="$found copilot"
  fi
  printf '%s' "${found# }"
}

is_safe_skill_target() {
  local dest="$1"
  if [ -L "$dest" ]; then
    return 0
  fi
  if [ -d "$dest" ] && [ -f "$dest/SKILL.md" ] && [ -f "$dest/scripts/preflight.py" ]; then
    return 0
  fi
  return 1
}

validate_source_dir() {
  local src="$1"
  [ -d "$src" ] && [ -f "$src/SKILL.md" ] && [ -f "$src/LICENSE" ] && [ -f "$src/scripts/preflight.py" ]
}

resolve_project_dir() {
  if [ ! -d "$PROJECT_DIR" ]; then
    die "项目目录不存在: $PROJECT_DIR"
  fi
  (cd "$PROJECT_DIR" && pwd -P)
}

resolve_source_dir() {
  RESOLVED_SRC_DIR=""
  if [ -n "$SOURCE_DIR" ]; then
    local abs_src
    abs_src="$(cd "$SOURCE_DIR" 2>/dev/null && pwd -P)" || die "指定的本地源目录不存在: $SOURCE_DIR"
    validate_source_dir "$abs_src" || die "源目录缺少 SKILL.md、LICENSE 或 scripts/preflight.py: $abs_src"
    RESOLVED_SRC_DIR="$abs_src"
    return 0
  fi

  if [ "$FORCE_REMOTE" -eq 0 ] && [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
    local script_dir repo_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
    repo_dir="$(cd "$script_dir/.." && pwd -P)"
    if validate_source_dir "$repo_dir"; then
      RESOLVED_SRC_DIR="$repo_dir"
      return 0
    fi
  fi

  command -v git >/dev/null 2>&1 || die "未找到 git，无法从远端仓库拉取。请先安装 Git 或通过 --source 指定本地目录。"
  TMP_CLONE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pr-preflight-install.XXXXXXXX")"
  log "正在从 ${REPO_URL} (${REF}) 拉取 ${SKILL_NAME}..."
  if ! git clone --depth 1 --branch "$REF" "$REPO_URL" "$TMP_CLONE_DIR/repo" >/dev/null 2>&1; then
    # Support commit SHA or non-branch refs
    git init -q "$TMP_CLONE_DIR/repo"
    git -C "$TMP_CLONE_DIR/repo" remote add origin "$REPO_URL"
    git -C "$TMP_CLONE_DIR/repo" fetch --depth 1 origin "$REF" >/dev/null 2>&1 \
      || die "无法拉取 ${REPO_URL} 的引用 '${REF}'，请检查网络或 --ref 参数。"
    git -C "$TMP_CLONE_DIR/repo" checkout -q FETCH_HEAD
  fi
  validate_source_dir "$TMP_CLONE_DIR/repo" || die "拉取的仓库缺少必要文件 (SKILL.md / LICENSE / scripts/preflight.py)。"
  RESOLVED_SRC_DIR="$TMP_CLONE_DIR/repo"
}

copy_skill_payload() {
  local src="$1"
  local dest="$2"
  local parent staging
  parent="$(dirname "$dest")"
  mkdir -p "$parent"
  staging="$(mktemp -d "${parent}/.${SKILL_NAME}.staging.XXXXXXXX")"

  cp "$src/SKILL.md" "$staging/SKILL.md"
  cp "$src/LICENSE" "$staging/LICENSE"
  if [ -f "$src/README.md" ]; then
    cp "$src/README.md" "$staging/README.md"
  fi
  mkdir -p "$staging/scripts"
  cp "$src/scripts/preflight.py" "$staging/scripts/preflight.py"
  chmod +x "$staging/scripts/preflight.py"
  if [ -d "$src/agents" ]; then
    mkdir -p "$staging/agents"
    cp -R "$src/agents/." "$staging/agents/"
  fi

  if [ -e "$dest" ] || [ -L "$dest" ]; then
    rm -rf "$dest"
  fi
  mv "$staging" "$dest"
}

print_list() {
  local abs_proj="."
  if [ "$SCOPE" = "project" ]; then
    abs_proj="$(resolve_project_dir)"
  fi
  log "支持的 AI Agent Skill 部署路径（作用域: ${SCOPE}）:"
  log ""
  printf '  %-13s %-28s %-14s %s\n' "ID" "Agent" "Status" "Path"
  printf '  %-13s %-28s %-14s %s\n' "-------------" "----------------------------" "--------------" "----"
  local a p st
  for a in $ALL_AGENTS; do
    p="$(agent_path "$a" "$SCOPE" "$abs_proj")"
    if [ -L "$p" ]; then
      st="installed(link)"
    elif [ -f "$p/SKILL.md" ]; then
      st="installed"
    elif [ -e "$p" ]; then
      st="occupied"
    else
      st="-"
    fi
    printf '  %-13s %-28s %-14s %s\n' "$a" "$(agent_label "$a")" "$st" "$p"
  done
}

verify_install() {
  local target_dir="$1"
  if [ "$NO_VERIFY" -eq 1 ] || [ "$DRY_RUN" -eq 1 ]; then
    return 0
  fi
  if ! command -v python3 >/dev/null 2>&1; then
    warn "未检测到 python3，跳过运行自检。使用 pr-preflight 需要 Python 3.9+。"
    return 0
  fi
  if ! python3 -I -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
    warn "当前 python3 版本低于 3.9，pr-preflight 需要 Python 3.9+。"
    return 0
  fi
  if python3 -I "$target_dir/scripts/preflight.py" --help >/dev/null 2>&1; then
    log "自检通过: python3 -I \"$target_dir/scripts/preflight.py\" --help"
  else
    die "自检失败: $target_dir/scripts/preflight.py 无法正常运行。"
  fi
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -a|--agent)
        [ "$#" -ge 2 ] || die "$1 需要参数"
        AGENT_SPEC="$2"
        AGENT_EXPLICIT=1
        shift 2
        ;;
      --agent=*)
        AGENT_SPEC="${1#*=}"
        AGENT_EXPLICIT=1
        shift
        ;;
      -s|--scope)
        [ "$#" -ge 2 ] || die "$1 需要参数"
        SCOPE="$(to_lower "$2")"
        shift 2
        ;;
      --scope=*)
        SCOPE="$(to_lower "${1#*=}")"
        shift
        ;;
      -p|--project-dir)
        [ "$#" -ge 2 ] || die "$1 需要参数"
        PROJECT_DIR="$2"
        shift 2
        ;;
      --project-dir=*)
        PROJECT_DIR="${1#*=}"
        shift
        ;;
      -m|--mode)
        [ "$#" -ge 2 ] || die "$1 需要参数"
        MODE="$(to_lower "$2")"
        shift 2
        ;;
      --mode=*)
        MODE="$(to_lower "${1#*=}")"
        shift
        ;;
      --ref)
        [ "$#" -ge 2 ] || die "$1 需要参数"
        REF="$2"
        shift 2
        ;;
      --ref=*)
        REF="${1#*=}"
        shift
        ;;
      --repo)
        [ "$#" -ge 2 ] || die "$1 需要参数"
        REPO_URL="$2"
        shift 2
        ;;
      --repo=*)
        REPO_URL="${1#*=}"
        shift
        ;;
      --source)
        [ "$#" -ge 2 ] || die "$1 需要参数"
        SOURCE_DIR="$2"
        shift 2
        ;;
      --source=*)
        SOURCE_DIR="${1#*=}"
        shift
        ;;
      --remote)
        FORCE_REMOTE=1
        shift
        ;;
      -u|--update|--force)
        UPDATE=1
        shift
        ;;
      --uninstall)
        UNINSTALL=1
        shift
        ;;
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      --list)
        LIST_ONLY=1
        shift
        ;;
      --no-verify)
        NO_VERIFY=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "未知选项: ${1}（使用 --help 查看帮助）"
        ;;
    esac
  done

  case "$SCOPE" in
    global|project) ;;
    *) die "无效作用域: '${SCOPE}'（仅支持 global 或 project）" ;;
  esac
  case "$MODE" in
    auto|copy|symlink) ;;
    *) die "无效模式: '${MODE}'（仅支持 auto、copy 或 symlink）" ;;
  esac
}

resolve_agents_list() {
  local result=""
  local raw_items=""
  local item norm detected

  if [ "$UNINSTALL" -eq 1 ] && [ "$AGENT_EXPLICIT" -eq 0 ]; then
    printf '%s' "$ALL_AGENTS"
    return 0
  fi

  local old_ifs="$IFS"
  IFS=','
  for item in $AGENT_SPEC; do
    IFS="$old_ifs"
    [ -n "$item" ] || continue
    norm="$(normalize_agent "$item")"
    case "$norm" in
      all)
        raw_items="$raw_items $ALL_AGENTS"
        ;;
      auto)
        if [ "$SCOPE" = "project" ]; then
          raw_items="$raw_items universal"
        else
          detected="$(detect_installed_agents)"
          if [ -n "$detected" ]; then
            raw_items="$raw_items universal $detected"
          else
            raw_items="$raw_items universal"
          fi
        fi
        ;;
      *)
        raw_items="$raw_items $norm"
        ;;
    esac
  done
  IFS="$old_ifs"

  # Deduplicate agent IDs while preserving order
  for item in $raw_items; do
    case " $result " in
      *" $item "*) ;;
      *) result="$result $item" ;;
    esac
  done
  printf '%s' "${result# }"
}

do_uninstall() {
  local agents="$1"
  local abs_proj="$2"
  local removed=0
  local seen_paths=""
  local a p

  for a in $agents; do
    p="$(agent_path "$a" "$SCOPE" "$abs_proj")"
    case "$seen_paths" in
      *"|$p|"*) continue ;;
    esac
    seen_paths="${seen_paths}|$p|"

    if [ ! -e "$p" ] && [ ! -L "$p" ]; then
      continue
    fi
    if ! is_safe_skill_target "$p"; then
      warn "跳过非 ${SKILL_NAME} 目录（未删除）: $p"
      continue
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
      log "[dry-run] 将删除 ($a): $p"
    else
      rm -rf "$p"
      log "已卸载 ($a): $p"
    fi
    removed=$((removed + 1))
  done

  if [ "$removed" -eq 0 ]; then
    log "在 ${SCOPE} 作用域下未找到可卸载的 ${SKILL_NAME}。"
  fi
}

main() {
  parse_args "$@"

  if [ "$LIST_ONLY" -eq 1 ]; then
    print_list
    exit 0
  fi

  local abs_proj="."
  if [ "$SCOPE" = "project" ]; then
    abs_proj="$(resolve_project_dir)"
  fi

  local agents
  agents="$(resolve_agents_list)"
  [ -n "$agents" ] || die "未解析到任何目标 Agent。"

  if [ "$UNINSTALL" -eq 1 ]; then
    do_uninstall "$agents" "$abs_proj"
    exit 0
  fi

  # Deduplicate concrete target paths while preserving order
  local unique_agents=()
  local unique_paths=()
  local seen_paths=""
  local a p
  for a in $agents; do
    p="$(agent_path "$a" "$SCOPE" "$abs_proj")"
    case "$seen_paths" in
      *"|$p|"*) continue ;;
    esac
    seen_paths="${seen_paths}|$p|"
    unique_agents+=("$a")
    unique_paths+=("$p")
  done

  # Pre-flight safety check on all target paths before modifying anything
  local i dest
  for ((i = 0; i < ${#unique_paths[@]}; i++)); do
    dest="${unique_paths[$i]}"
    if [ -e "$dest" ] || [ -L "$dest" ]; then
      if [ "$UPDATE" -eq 0 ]; then
        die "目标路径已存在: ${dest}（未覆盖；如需更新请重新运行并加上 --update）"
      fi
      if ! is_safe_skill_target "$dest"; then
        die "拒绝覆盖非 ${SKILL_NAME} 目录: $dest"
      fi
    fi
  done

  # Decide effective deployment mode
  local effective_mode="$MODE"
  if [ "$effective_mode" = "auto" ]; then
    if [ "${#unique_paths[@]}" -gt 1 ]; then
      effective_mode="symlink"
    else
      effective_mode="copy"
    fi
  fi

  local src=""
  if [ "$DRY_RUN" -eq 0 ]; then
    resolve_source_dir
    src="$RESOLVED_SRC_DIR"
  fi

  local canonical_path="${unique_paths[0]}"
  local agent_name
  for ((i = 0; i < ${#unique_paths[@]}; i++)); do
    agent_name="${unique_agents[$i]}"
    dest="${unique_paths[$i]}"
    if [ "$i" -eq 0 ] || [ "$effective_mode" = "copy" ]; then
      if [ "$DRY_RUN" -eq 1 ]; then
        log "[dry-run] 复制安装 (${agent_name}): $dest"
      else
        copy_skill_payload "$src" "$dest"
        log "已安装 (${agent_name}): $dest"
      fi
    else
      if [ "$DRY_RUN" -eq 1 ]; then
        log "[dry-run] 软链安装 (${agent_name}): $dest -> $canonical_path"
      else
        mkdir -p "$(dirname "$dest")"
        if [ -e "$dest" ] || [ -L "$dest" ]; then
          rm -rf "$dest"
        fi
        ln -s "$canonical_path" "$dest"
        log "已链接 (${agent_name}): $dest -> $canonical_path"
      fi
    fi
  done

  verify_install "$canonical_path"

  if [ "$DRY_RUN" -eq 0 ]; then
    log ""
    log "部署完成（协议: MITNC-1.1）。使用示例:"
    log "  Codex:       \$pr-preflight 预检当前变更，按贡献指南和 CI 运行可用检查，列出未执行项及原因。"
    log "  Antigravity: 请使用 pr-preflight skill 预检当前仓库改动，按贡献指南与 CI 运行可用检查。"
  fi
}

main "$@"

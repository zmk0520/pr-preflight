# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
#
# PR Preflight one-click skill deployer for Windows (PowerShell 5.1+ / 7+)
# Supports Codex, Antigravity, Gemini CLI, Cursor, Windsurf, OpenCode,
# GitHub Copilot, and the universal ~/.agents standard.

[CmdletBinding()]
param(
    [Alias('a')]
    [string[]]$Agent = @('auto'),

    [Alias('s')]
    [ValidateSet('global', 'project')]
    [string]$Scope = 'global',

    [Alias('p')]
    [string]$ProjectDir = '.',

    [Alias('m')]
    [ValidateSet('auto', 'copy', 'symlink')]
    [string]$Mode = 'auto',

    [string]$Ref = $(if ($env:PR_PREFLIGHT_REF) { $env:PR_PREFLIGHT_REF } else { 'main' }),
    [string]$RepoUrl = $(if ($env:PR_PREFLIGHT_REPO) { $env:PR_PREFLIGHT_REPO } else { 'https://github.com/zmk0520/pr-preflight.git' }),
    [string]$Source = '',

    [switch]$Remote,
    [Alias('u', 'Force')]
    [switch]$Update,
    [switch]$Uninstall,
    [switch]$DryRun,
    [switch]$List,
    [switch]$NoVerify,
    [Alias('h')]
    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$SkillName = 'pr-preflight'
$AllAgents = @('universal', 'codex', 'antigravity', 'gemini', 'cursor', 'windsurf', 'opencode', 'copilot')
$AgentExplicit = $PSBoundParameters.ContainsKey('Agent')

function Show-Usage {
    @"
PR Preflight · AI Agent Skill 一键部署脚本 (Windows PowerShell, MITNC-1.1)

用法:
  .\scripts\install.ps1 [参数]
  irm https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.ps1 | iex
  & ([scriptblock]::Create((irm https://raw.githubusercontent.com/zmk0520/pr-preflight/main/scripts/install.ps1))) -Agent codex,antigravity

参数:
  -Agent <list>      目标 Agent，逗号分隔（默认: auto）
                     支持: auto, all, universal, codex, antigravity (agy),
                           gemini (gemini-cli), cursor, windsurf, opencode, copilot (vscode)
  -Scope <scope>     安装作用域: global（默认）或 project
  -ProjectDir <dir>  project 作用域下的项目根目录（默认: 当前目录 .）
  -Mode <mode>       部署方式: auto（Windows 默认 copy）、copy、symlink
  -Update / -Force   覆盖更新已安装的 pr-preflight Skill
  -Uninstall         卸载已安装的 pr-preflight Skill
  -List              列出所有支持的 Agent 路径及当前安装状态
  -DryRun            仅预览操作，不修改文件系统
  -Ref <ref>         远端拉取的分支、标签或提交（默认: main）
  -RepoUrl <url>     自定义 Git 仓库地址
  -Source <dir>      从本地目录安装（离线模式）
  -Remote            强制从远端拉取，忽略本地检出
  -NoVerify          跳过 Python 3.9+ 与 preflight.py --help 自检
  -Help              显示帮助信息
"@
}

function Normalize-AgentName([string]$Raw) {
    $lower = $Raw.Trim().ToLowerInvariant()
    switch ($lower) {
        'auto'           { return 'auto' }
        'all'            { return 'all' }
        'universal'      { return 'universal' }
        'agents'         { return 'universal' }
        'shared'         { return 'universal' }
        'codex'          { return 'codex' }
        'antigravity'    { return 'antigravity' }
        'agy'            { return 'antigravity' }
        'gemini'         { return 'gemini' }
        'gemini-cli'     { return 'gemini' }
        'cursor'         { return 'cursor' }
        'windsurf'       { return 'windsurf' }
        'opencode'       { return 'opencode' }
        'copilot'        { return 'copilot' }
        'vscode'         { return 'copilot' }
        'github-copilot' { return 'copilot' }
        'claude'         { throw '本项目采用 MITNC-1.1 (MIT + No Capture) 协议，不提供 Claude Code 内置部署目标。支持的目标: universal, codex, antigravity, gemini, cursor, windsurf, opencode, copilot。' }
        'claude-code'    { throw '本项目采用 MITNC-1.1 (MIT + No Capture) 协议，不提供 Claude Code 内置部署目标。支持的目标: universal, codex, antigravity, gemini, cursor, windsurf, opencode, copilot。' }
        default          { throw "未知 Agent 目标: '$Raw'。支持的目标: auto, all, universal, codex, antigravity, gemini, cursor, windsurf, opencode, copilot" }
    }
}

function Get-AgentLabel([string]$Id) {
    switch ($Id) {
        'universal'   { return 'Universal (~/.agents spec)' }
        'codex'       { return 'OpenAI Codex' }
        'antigravity' { return 'Google Antigravity' }
        'gemini'      { return 'Gemini CLI' }
        'cursor'      { return 'Cursor' }
        'windsurf'    { return 'Windsurf' }
        'opencode'    { return 'OpenCode' }
        'copilot'     { return 'GitHub Copilot' }
        default       { return $Id }
    }
}

function Get-AgentPath([string]$Id, [string]$TargetScope, [string]$BaseDir) {
    $HomeDir = $HOME
    if ($TargetScope -eq 'global') {
        switch ($Id) {
            'universal'   { return Join-Path $HomeDir ".agents\skills\$SkillName" }
            'codex'       { return Join-Path $HomeDir ".codex\skills\$SkillName" }
            'antigravity' { return Join-Path $HomeDir ".gemini\config\skills\$SkillName" }
            'gemini'      { return Join-Path $HomeDir ".gemini\skills\$SkillName" }
            'cursor'      { return Join-Path $HomeDir ".cursor\skills\$SkillName" }
            'windsurf'    { return Join-Path $HomeDir ".codeium\windsurf\skills\$SkillName" }
            'opencode'    { return Join-Path $HomeDir ".config\opencode\skills\$SkillName" }
            'copilot'     { return Join-Path $HomeDir ".copilot\skills\$SkillName" }
        }
    } else {
        switch ($Id) {
            'universal'   { return Join-Path $BaseDir ".agents\skills\$SkillName" }
            'codex'       { return Join-Path $BaseDir ".codex\skills\$SkillName" }
            'antigravity' { return Join-Path $BaseDir ".agents\skills\$SkillName" }
            'gemini'      { return Join-Path $BaseDir ".gemini\skills\$SkillName" }
            'cursor'      { return Join-Path $BaseDir ".cursor\skills\$SkillName" }
            'windsurf'    { return Join-Path $BaseDir ".windsurf\skills\$SkillName" }
            'opencode'    { return Join-Path $BaseDir ".opencode\skills\$SkillName" }
            'copilot'     { return Join-Path $BaseDir ".github\skills\$SkillName" }
        }
    }
}

function Test-CommandExists([string]$Name) {
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

function Detect-InstalledAgents {
    $found = New-Object System.Collections.Generic.List[string]
    if ((Test-Path (Join-Path $HOME '.codex')) -or (Test-CommandExists 'codex')) { $found.Add('codex') }
    if ((Test-Path (Join-Path $HOME '.gemini\config')) -or (Test-Path (Join-Path $HOME '.gemini\antigravity')) -or (Test-CommandExists 'agy')) { $found.Add('antigravity') }
    if ((Test-Path (Join-Path $HOME '.gemini\skills')) -or (Test-Path (Join-Path $HOME '.gemini\settings.json')) -or (Test-CommandExists 'gemini')) { $found.Add('gemini') }
    if ((Test-Path (Join-Path $HOME '.cursor')) -or (Test-CommandExists 'cursor')) { $found.Add('cursor') }
    if ((Test-Path (Join-Path $HOME '.codeium\windsurf')) -or (Test-CommandExists 'windsurf')) { $found.Add('windsurf') }
    if ((Test-Path (Join-Path $HOME '.config\opencode')) -or (Test-CommandExists 'opencode')) { $found.Add('opencode') }
    if (Test-Path (Join-Path $HOME '.copilot')) { $found.Add('copilot') }
    return $found.ToArray()
}

function Test-ValidSource([string]$Dir) {
    return (Test-Path (Join-Path $Dir 'SKILL.md')) -and
           (Test-Path (Join-Path $Dir 'LICENSE')) -and
           (Test-Path (Join-Path $Dir 'scripts\preflight.py'))
}

function Test-SafeSkillTarget([string]$Dest) {
    if (-not (Test-Path -LiteralPath $Dest)) { return $false }
    $item = Get-Item -LiteralPath $Dest -Force
    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { return $true }
    return (Test-Path (Join-Path $Dest 'SKILL.md')) -and (Test-Path (Join-Path $Dest 'scripts\preflight.py'))
}

function Remove-SafeTarget([string]$Dest) {
    $item = Get-Item -LiteralPath $Dest -Force
    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
        $item.Delete()
    } else {
        Remove-Item -LiteralPath $Dest -Recurse -Force
    }
}

function Copy-SkillPayload([string]$SrcDir, [string]$DestDir) {
    $parent = Split-Path -Parent $DestDir
    if (-not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $staging = Join-Path $parent (".${SkillName}.staging." + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $staging -Force | Out-Null
    try {
        Copy-Item -LiteralPath (Join-Path $SrcDir 'SKILL.md') -Destination (Join-Path $staging 'SKILL.md') -Force
        Copy-Item -LiteralPath (Join-Path $SrcDir 'LICENSE') -Destination (Join-Path $staging 'LICENSE') -Force
        if (Test-Path (Join-Path $SrcDir 'README.md')) {
            Copy-Item -LiteralPath (Join-Path $SrcDir 'README.md') -Destination (Join-Path $staging 'README.md') -Force
        }
        $scriptsOut = Join-Path $staging 'scripts'
        New-Item -ItemType Directory -Path $scriptsOut -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $SrcDir 'scripts\preflight.py') -Destination (Join-Path $scriptsOut 'preflight.py') -Force
        if (Test-Path (Join-Path $SrcDir 'agents')) {
            Copy-Item -LiteralPath (Join-Path $SrcDir 'agents') -Destination (Join-Path $staging 'agents') -Recurse -Force
        }
        if (Test-Path -LiteralPath $DestDir) {
            Remove-SafeTarget $DestDir
        }
        Move-Item -LiteralPath $staging -Destination $DestDir
    } catch {
        if (Test-Path -LiteralPath $staging) {
            Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
        }
        throw
    }
}

function Invoke-SelfVerify([string]$TargetDir) {
    if ($NoVerify -or $DryRun) { return }
    $scriptPath = Join-Path $TargetDir 'scripts\preflight.py'
    $pyCmd = $null
    $pyArgs = @()
    if (Test-CommandExists 'py') {
        $pyCmd = 'py'
        $pyArgs = @('-3', '-I')
    } elseif (Test-CommandExists 'python') {
        $pyCmd = 'python'
        $pyArgs = @('-I')
    } elseif (Test-CommandExists 'python3') {
        $pyCmd = 'python3'
        $pyArgs = @('-I')
    } else {
        Write-Warning '未检测到 Python 3，跳过运行自检。使用 pr-preflight 需要 Python 3.9+。'
        return
    }
    & $pyCmd @pyArgs -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Warning '当前 Python 版本低于 3.9，pr-preflight 需要 Python 3.9+。'
        return
    }
    & $pyCmd @pyArgs $scriptPath --help | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw "自检失败: $scriptPath 无法正常运行。"
    }
    Write-Host "自检通过: $pyCmd $($pyArgs -join ' ') `"$scriptPath`" --help"
}

if ($Help) {
    Show-Usage
    exit 0
}

$AbsProject = '.'
if ($Scope -eq 'project') {
    if (-not (Test-Path -LiteralPath $ProjectDir -PathType Container)) {
        throw "项目目录不存在: $ProjectDir"
    }
    $AbsProject = (Resolve-Path -LiteralPath $ProjectDir).Path
}

if ($List) {
    Write-Host "支持的 AI Agent Skill 部署路径（作用域: $Scope）:`n"
    Write-Host ("  {0,-13} {1,-28} {2,-15} {3}" -f 'ID', 'Agent', 'Status', 'Path')
    Write-Host ("  {0,-13} {1,-28} {2,-15} {3}" -f '-------------', '----------------------------', '---------------', '----')
    foreach ($a in $AllAgents) {
        $p = Get-AgentPath $a $Scope $AbsProject
        $status = '-'
        if (Test-Path -LiteralPath $p) {
            $item = Get-Item -LiteralPath $p -Force
            if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
                $status = 'installed(link)'
            } elseif (Test-Path (Join-Path $p 'SKILL.md')) {
                $status = 'installed'
            } else {
                $status = 'occupied'
            }
        }
        Write-Host ("  {0,-13} {1,-28} {2,-15} {3}" -f $a, (Get-AgentLabel $a), $status, $p)
    }
    exit 0
}

$resolvedAgents = New-Object System.Collections.Generic.List[string]
if ($Uninstall -and -not $AgentExplicit) {
    foreach ($a in $AllAgents) { $resolvedAgents.Add($a) }
} else {
    foreach ($entry in $Agent) {
        foreach ($rawItem in ($entry -split ',')) {
            if ([string]::IsNullOrWhiteSpace($rawItem)) { continue }
            $norm = Normalize-AgentName $rawItem
            if ($norm -eq 'all') {
                foreach ($a in $AllAgents) {
                    if (-not $resolvedAgents.Contains($a)) { $resolvedAgents.Add($a) }
                }
            } elseif ($norm -eq 'auto') {
                if (-not $resolvedAgents.Contains('universal')) { $resolvedAgents.Add('universal') }
                if ($Scope -eq 'global') {
                    foreach ($d in (Detect-InstalledAgents)) {
                        if (-not $resolvedAgents.Contains($d)) { $resolvedAgents.Add($d) }
                    }
                }
            } else {
                if (-not $resolvedAgents.Contains($norm)) { $resolvedAgents.Add($norm) }
            }
        }
    }
}

$targets = New-Object System.Collections.Generic.List[object]
$seenPaths = New-Object System.Collections.Generic.HashSet[string]([System.StringComparer]::OrdinalIgnoreCase)
foreach ($a in $resolvedAgents) {
    $p = Get-AgentPath $a $Scope $AbsProject
    if ($seenPaths.Add($p)) {
        $targets.Add([pscustomobject]@{ Agent = $a; Path = $p })
    }
}

if ($Uninstall) {
    $removed = 0
    foreach ($t in $targets) {
        if (-not (Test-Path -LiteralPath $t.Path)) { continue }
        if (-not (Test-SafeSkillTarget $t.Path)) {
            Write-Warning "跳过非 $SkillName 目录（未删除）: $($t.Path)"
            continue
        }
        if ($DryRun) {
            Write-Host "[dry-run] 将删除 ($($t.Agent)): $($t.Path)"
        } else {
            Remove-SafeTarget $t.Path
            Write-Host "已卸载 ($($t.Agent)): $($t.Path)"
        }
        $removed++
    }
    if ($removed -eq 0) {
        Write-Host "在 $Scope 作用域下未找到可卸载的 $SkillName。"
    }
    exit 0
}

foreach ($t in $targets) {
    if (Test-Path -LiteralPath $t.Path) {
        if (-not $Update) {
            throw "目标路径已存在: $($t.Path)（未覆盖；如需更新请加上 -Update）"
        }
        if (-not (Test-SafeSkillTarget $t.Path)) {
            throw "拒绝覆盖非 $SkillName 目录: $($t.Path)"
        }
    }
}

$effectiveMode = if ($Mode -eq 'auto') { 'copy' } else { $Mode }
$tmpClone = $null
$srcDir = $null

try {
    if (-not $DryRun) {
        if (-not [string]::IsNullOrWhiteSpace($Source)) {
            $srcDir = (Resolve-Path -LiteralPath $Source).Path
            if (-not (Test-ValidSource $srcDir)) {
                throw "源目录缺少 SKILL.md、LICENSE 或 scripts\preflight.py: $srcDir"
            }
        } elseif ((-not $Remote) -and $PSScriptRoot) {
            $candidate = Split-Path -Parent $PSScriptRoot
            if (Test-ValidSource $candidate) {
                $srcDir = $candidate
            }
        }

        if (-not $srcDir) {
            if (-not (Test-CommandExists 'git')) {
                throw '未找到 git，无法从远端仓库拉取。请先安装 Git 或通过 -Source 指定本地目录。'
            }
            $tmpClone = Join-Path ([System.IO.Path]::GetTempPath()) ("pr-preflight-install-" + [guid]::NewGuid().ToString('N'))
            $repoClone = Join-Path $tmpClone 'repo'
            New-Item -ItemType Directory -Path $tmpClone -Force | Out-Null
            Write-Host "正在从 $RepoUrl ($Ref) 拉取 $SkillName..."
            git clone --depth 1 --branch $Ref $RepoUrl $repoClone 2>$null | Out-Null
            if ($LASTEXITCODE -ne 0) {
                git init -q $repoClone
                git -C $repoClone remote add origin $RepoUrl
                git -C $repoClone fetch --depth 1 origin $Ref 2>$null | Out-Null
                if ($LASTEXITCODE -ne 0) {
                    throw "无法拉取 $RepoUrl 的引用 '$Ref'，请检查网络或 -Ref 参数。"
                }
                git -C $repoClone checkout -q FETCH_HEAD
            }
            if (-not (Test-ValidSource $repoClone)) {
                throw '拉取的仓库缺少必要文件 (SKILL.md / LICENSE / scripts\preflight.py)。'
            }
            $srcDir = $repoClone
        }
    }

    $canonicalPath = $targets[0].Path
    for ($i = 0; $i -lt $targets.Count; $i++) {
        $t = $targets[$i]
        if ($i -eq 0 -or $effectiveMode -eq 'copy') {
            if ($DryRun) {
                Write-Host "[dry-run] 复制安装 ($($t.Agent)): $($t.Path)"
            } else {
                Copy-SkillPayload $srcDir $t.Path
                Write-Host "已安装 ($($t.Agent)): $($t.Path)"
            }
        } else {
            if ($DryRun) {
                Write-Host "[dry-run] 软链安装 ($($t.Agent)): $($t.Path) -> $canonicalPath"
            } else {
                $parent = Split-Path -Parent $t.Path
                if (-not (Test-Path -LiteralPath $parent)) {
                    New-Item -ItemType Directory -Path $parent -Force | Out-Null
                }
                if (Test-Path -LiteralPath $t.Path) {
                    Remove-SafeTarget $t.Path
                }
                try {
                    New-Item -ItemType SymbolicLink -Path $t.Path -Target $canonicalPath | Out-Null
                    Write-Host "已链接 ($($t.Agent)): $($t.Path) -> $canonicalPath"
                } catch {
                    Write-Warning "创建软链失败（可能需要开发者模式或管理员权限），回退为复制安装: $($t.Path)"
                    Copy-SkillPayload $srcDir $t.Path
                    Write-Host "已安装 ($($t.Agent)): $($t.Path)"
                }
            }
        }
    }

    Invoke-SelfVerify $canonicalPath

    if (-not $DryRun) {
        Write-Host "`n部署完成（协议: MITNC-1.1）。使用示例:"
        Write-Host '  Codex:       $pr-preflight 预检当前变更，按贡献指南和 CI 运行可用检查，列出未执行项及原因。'
        Write-Host '  Antigravity: 请使用 pr-preflight skill 预检当前仓库改动，按贡献指南与 CI 运行可用检查。'
    }
} finally {
    if ($tmpClone -and (Test-Path -LiteralPath $tmpClone)) {
        Remove-Item -LiteralPath $tmpClone -Recurse -Force -ErrorAction SilentlyContinue
    }
}

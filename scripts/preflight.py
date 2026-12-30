#!/usr/bin/env python3
# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Local PR inventory + reviewed check runner. Python >=3.9. Use python3 -I."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

GUIDE = re.compile(r"^(agents(?:\.override)?|contributing|readme|development|developers?|hacking|testing|ci|engineering|pull_request_template|codeowners)(?:[.-].*)?$", re.I)
CI = re.compile(r"(^\.github/(workflows/[^/]+\.ya?ml|actions/.*/action\.ya?ml)$|^\.circleci/|(^|/)(\.gitlab-ci.*\.ya?ml|azure-pipelines.*\.ya?ml|jenkinsfile.*|\.travis\.yml|bitbucket-pipelines\.yml|\.drone\.yml|buildkite.*\.ya?ml)$|^\.buildkite/)", re.I)
CONFIG = re.compile(r"^(package\.json|package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-.*|bun\.lockb?|\.nvmrc|\.node-version|\.python-version|\.tool-versions|\.npmrc|\.yarnrc.*|\.editorconfig|\.pre-commit-config.*|\.?biome.*|\.?prettier.*|\.?eslint.*|tsconfig.*|vitest.*|jest.*|turbo\.json|nx\.json|deno\.jsonc?|makefile.*|gnumakefile|justfile|taskfile.*|pyproject\.toml|requirements.*|setup\.(cfg|py)|tox\.ini|noxfile\.py|pytest\.ini|\.?ruff\.toml|uv\.lock|poetry\.lock|pipfile.*|go\.(mod|sum|work)|\.golangci.*|cargo\.(toml|lock)|rust-toolchain.*|rustfmt\.toml|pom.xml|mvnw|gradlew|.*\.gradle(\.kts)?|gemfile.*|rakefile|composer\.json|.*\.(sln|csproj|xcodeproj)|package\.swift|\.swift.*|cmakelists.txt|meson.build|dockerfile.*|flake.nix)$", re.I)
SCRIPT = re.compile(r"(^|[:_-])(lint|test|check|verify|build|format|fmt|typecheck|coverage|ratchet|gates?|ci|validate|integration|e2e|smoke|agent|package|quality)([:_-]|$)", re.I)
SECRET = re.compile(r"^(\.env($|\.)|\.npmrc$|\.netrc$|\.pypirc$|id_(rsa|ed25519)|.*\.(pem|p12|pfx|key)$)", re.I)
SKIPS = re.compile(r"\b(?:skipped|skipping|pending|todo)\b|\bno (?:tests?\b|files? (?:were )?processed)|\b0 (?:tests?|passed)\b|\[no test files\]|^\s*skip\b", re.I)
GIT = ["git", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
       "-c", "color.ui=false", "-c", "core.quotePath=false"]
DIFF = ["diff", "--no-ext-diff", "--no-textconv", "--no-renames"]
GIT_ENV = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_NO_LAZY_FETCH="1", GIT_PAGER="cat")


def git(*args, allowed=(0,)):
    p = subprocess.run(GIT + list(args), env=GIT_ENV, capture_output=True, timeout=90)
    if p.returncode not in allowed:
        raise ValueError("git " + args[0] + " failed: " + p.stderr.decode(errors="replace")[:300])
    return os.fsdecode(p.stdout).rstrip("\n")


def paths(*args):
    return [x for x in git(*args, "-z").split("\0") if x]


def resolve(ref):
    return git("rev-parse", "--verify", "--quiet", "--end-of-options", ref + "^{commit}", allowed=(0, 1, 128))


def scope(requested):
    head = resolve("HEAD")
    refs = [requested] if requested else []
    if not refs:
        for remote in ("upstream", "origin"):
            default = git("symbolic-ref", "-q", "--short", "refs/remotes/" + remote + "/HEAD", allowed=(0, 1, 128))
            refs.extend([default, remote + "/main", remote + "/master"])
        refs.extend(["main", "master"])
    base, tip = next(((r, s) for r in refs if r and (s := resolve(r))), (requested, ""))
    mb = git("merge-base", tip, head, allowed=(0, 1, 128)) if tip and head else ""
    return dict(head=head, base=base, base_sha=tip, inferred=not requested, merge_base=mb,
                ahead_behind=git("rev-list", "--left-right", "--count", head + "..." + tip).split() if mb else None,
                remote_freshness="unknown (local refs only)",
                shallow=git("rev-parse", "--is-shallow-repository") == "true",
                committed=paths(*DIFF, "--name-only", mb, head) if mb else None,
                staged=paths(*DIFF, "--cached", "--name-only"),
                unstaged=paths(*DIFF, "--name-only"),
                untracked=paths("ls-files", "--others", "--exclude-standard"),
                conflicts=paths(*DIFF, "--name-only", "--diff-filter=U"))


def regular(path):
    return not path.is_symlink() and path.resolve() == path.absolute() and path.is_file()


def inventory(ctx):
    names = sorted(set(paths("ls-files", "--cached") + ctx["untracked"]))
    files, omitted, evidence, jobs = [], [], [], []
    digest = hashlib.sha256(json.dumps([str(Path.cwd()), ctx], sort_keys=True).encode())

    def candidate(label, source, cwd, argv=None):
        jobs.append(dict(id=str(len(jobs) + 1), label=label, source=source, cwd=cwd, argv=argv or []))

    for name in names:
        f = Path(name)
        b, cwd = f.name, str(f.parent)
        ci = CI.search(name)
        if ci or GUIDE.match(b) or CONFIG.match(b) or re.search(r"(^|/)(\.husky|PULL_REQUEST_TEMPLATE|merge_request_templates|\.gitlab/ci)/", name, re.I):
            evidence.append(name)
        if not regular(f) or SECRET.match(b) or ".git" in f.parts or any(x in (".ssh", ".aws", ".gnupg") for x in f.parts):
            if f.exists() or f.is_symlink() or name not in ctx["unstaged"]:
                omitted.append(name)
            continue
        files.append(name)
        st = f.stat()
        digest.update(os.fsencode(name) + b"\0" + str((st.st_mode, st.st_size, st.st_mtime_ns)).encode())
        if ci or b == "package.json":
            if st.st_size > 2000000:
                candidate("oversize: inspect separately", name, cwd)
                continue
            content = f.read_text(encoding="utf-8-sig", errors="replace")
            digest.update(content.encode())
            if ci:
                # This indexes locations only. The agent resolves YAML semantics and includes.
                candidate("CI workflow / conditions", name, ".")
                for i, line in enumerate(content.splitlines(), 1):
                    match = re.match(r"^\s*(?:-\s*)?(run|uses|script|before_script|after_script|include|commands)\s*:", line)
                    if match:
                        candidate("CI " + match[1], name + ":" + str(i), ".")
                continue
            try:
                package = json.loads(content)
                scripts = package.get("scripts", {})
                if not isinstance(scripts, dict):
                    raise ValueError
            except (ValueError, AttributeError):
                candidate("invalid package.json", name, cwd)
                continue
            manager = str(package.get("packageManager", "")).split("@")[0]
            if not manager:
                for d in [f.parent] + list(f.parent.parents):
                    managers = {m for lock, m in [("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"),
                                ("package-lock.json", "npm"), ("npm-shrinkwrap.json", "npm"),
                                ("bun.lock", "bun"), ("bun.lockb", "bun")] if (d / lock).is_file()}
                    if managers:
                        manager = next(iter(managers)) if len(managers) == 1 else "ambiguous"
                        break
            for k, value in scripts.items():
                if not SCRIPT.search(k):
                    continue
                risky = re.search(r"(?:^|\s)-[wu](?:\s|$)|(^|[: _-])(fix|write|watch|deploy|publish|release|update|unsafe|start|install)([: =_-]|$)", k + " " + str(value), re.I)
                cmd = [manager, "run", k] if not risky and manager in ("npm", "yarn", "pnpm", "bun") else []
                candidate(k, name + "#scripts." + k, cwd, cmd)
        elif b in ("biome.json", "biome.jsonc", ".biome.json"):
            candidate("Biome", name, cwd, ["node_modules/.bin/biome", "check", "."])
        elif b == "Cargo.toml":
            for sub in (["fmt", "--all", "--", "--check"], ["check", "--locked", "--offline"], ["test", "--locked", "--offline"]):
                candidate("cargo " + sub[0], name, cwd, ["cargo"] + sub)
        elif b == "go.mod":
            for sub in ("vet", "build", "test"):
                candidate("go " + sub, name, cwd, ["go", sub, "-mod=readonly", "./..."])
        elif b in ("pyproject.toml", "pytest.ini", "setup.cfg", "ruff.toml", ".ruff.toml"):
            cfg = f.read_text(errors="replace")[:250000]
            if b == "pytest.ini" or "pytest" in cfg:
                candidate("pytest", name, cwd, ["python3", "-m", "pytest"])
            if "ruff" in cfg or "ruff" in b:
                candidate("ruff", name, cwd, ["ruff", "check", "."])
                candidate("ruff format", name, cwd, ["ruff", "format", "--check", "."])
        elif b.lower() in ("makefile", "gnumakefile", "justfile"):
            for k in re.findall(r"^([a-zA-Z0-9_-]+)\s*:(?!=)", f.read_text(errors="replace")[:250000], re.M):
                if SCRIPT.search(k):
                    candidate(k, name + "#" + k, cwd, ["just" if b.lower() == "justfile" else "make", k])
        elif b == "Package.swift":
            for k in ("build", "test"):
                candidate("swift " + k, name, cwd, ["swift", k, "--skip-update"])
    digest.update(json.dumps([jobs, omitted], sort_keys=True).encode())
    return dict(scope=ctx, evidence=evidence, omitted=omitted, candidates=jobs, scan_id=digest.hexdigest()), files


def whitespace(ctx):
    results = []
    def check(label, args, new=False):
        p = subprocess.run(GIT + DIFF + args, capture_output=True, env=GIT_ENV, timeout=90)
        ok = p.returncode == 0 or (new and p.returncode == 1 and not p.stdout and not p.stderr)
        # Keep diagnostics and locations, suppress added source lines.
        output = (p.stdout + p.stderr).decode(errors="replace")
        detail = "\n".join(line for line in output.splitlines() if not line.startswith("+"))
        results.append(dict(label=label, argv=["git"] + DIFF + args, status="PASS" if ok else "FAIL",
                            exit=p.returncode, detail=detail[:1500]))
    if ctx["merge_base"]:
        check("PR commits", ["--check", ctx["merge_base"], ctx["head"], "--"])
        check("combined tracked", ["--check", ctx["merge_base"], "--"])
    else:
        results.append(dict(label="PR commits", status="SKIP", reason="no local merge base"))
    check("staged", ["--check", "--cached", "--"])
    check("unstaged", ["--check", "--"])
    for name in ctx["untracked"]:
        if regular(Path(name)) and not SECRET.match(Path(name).name):
            check("untracked " + name, ["--no-index", "--check", "--", "/dev/null", name], True)
        else:
            results.append(dict(label="untracked " + name, status="SKIP", reason="excluded path"))
    if ctx["conflicts"]:
        results.append(dict(label="conflicts", status="FAIL", detail=ctx["conflicts"]))
    return results


def decisions(scan, plan):
    if not isinstance(plan, dict) or plan.get("scan_id") != scan["scan_id"]:
        raise ValueError("scope or files changed, scan again")
    choices = plan.get("decisions", {})
    extra = plan.get("extra", [])
    if not isinstance(choices, dict) or not isinstance(extra, list):
        raise ValueError("bad plan")
    if any(not isinstance(j, dict) or "id" in j for j in extra) or not all(isinstance(j, dict) for j in choices.values()):
        raise ValueError("use decision objects and omit ids for extra checks")
    if set(choices) - {j["id"] for j in scan["candidates"]}:
        raise ValueError("unknown id")
    rows = []
    for job in scan["candidates"] + extra:
        if "id" in job:
            opt = choices.get(job["id"], {"action": "review", "reason": "no decision"})
        else:
            opt = job
        row = {key: opt.get(key, job.get(key)) for key in ("label", "source", "cwd", "argv", "action", "reason")}
        row["id"] = job.get("id", "extra-" + str(len(rows) + 1))
        if not all(isinstance(row[k], str) and row[k].strip() for k in ("source", "label", "reason")):
            raise ValueError("missing evidence or reason: " + row["id"])
        if row["action"] not in ("run", "skip", "ci", "na", "review"):
            raise ValueError("bad action")
        if row["action"] == "run":
            args = row["argv"]
            if not isinstance(args, list) or not args or not all(isinstance(a, str) and a and "\0" not in a for a in args):
                raise ValueError("supply reviewed argv for " + row["id"])
            cwd = Path(row["cwd"] or ".")
            if cwd.is_absolute() or ".." in cwd.parts or ".git" in cwd.parts:
                raise ValueError("invalid working directory")
            row["cwd"] = str(cwd)
            if Path(args[0]).name in ("git", "gh", "curl", "wget", "sudo", "sh", "zsh", "bash", "npx", "ssh", "docker", "rm", "eval") or any(
                    re.match(r"^(--(fix|write|unsafe|update-snapshots|updateSnapshot|watch)(=|$)|-w$|--?u$|publish$|deploy$|push$|install$|add$|exec$|dlx$|release$)", a) for a in args[1:]):
                raise ValueError("unsafe or unsupported command: " + row["id"])
        row["order"] = int(opt.get("order", 100))
        rows.append(row)
    return sorted(rows, key=lambda r: r["order"])


def snapshot(root, dest, files, deps):
    for name in files:
        target = dest / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(root / name, target)
    for cwd in deps:
        d = Path(cwd)
        src = root / d / "node_modules"
        if d.is_absolute() or ".." in d.parts or src.resolve() != src or not src.is_dir():
            raise ValueError("invalid dependencies directory")
        out = dest / d / "node_modules"
        shutil.copytree(src, out, symlinks=True, dirs_exist_ok=True, ignore=shutil.ignore_patterns(".git", ".cache"))
        for item in out.rglob("*"):
            if item.is_symlink() and (os.path.isabs(os.readlink(item)) or not item.resolve().is_relative_to(dest)):
                raise ValueError("external dependency link, omit dependency copy")


def child_env(home, root):
    bins = [s for s in os.get_exec_path() if os.path.isabs(s) and not Path(s).resolve().is_relative_to(root)]
    return dict(PATH=os.pathsep.join(bins), HOME=str(home), TMPDIR=str(home), CI="true",
                LANG=os.environ.get("LANG", "en_US.UTF-8"), HUSKY="0", NO_COLOR="1",
                PYTHONDONTWRITEBYTECODE="1", PYTEST_ADDOPTS="-p no:cacheprovider",
                GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull, GIT_TERMINAL_PROMPT="0",
                npm_config_offline="true", npm_config_audit="false", npm_config_fund="false",
                COREPACK_ENABLE_NETWORK="0", PIP_NO_INDEX="1", CARGO_NET_OFFLINE="true",
                GOPROXY="off", GOTOOLCHAIN="local")


def has_warnings(log):
    with log.open("rb") as fh:
        for line in fh:
            s = re.sub(r"\x1b\[[0-9;]*m", "", line.decode(errors="replace"))
            s = re.sub(r"\b(?:0 (?:skipped|pending|todo)|(?:skipped|pending|todo)[: ]+0)\b", "", s, flags=re.I)
            if SKIPS.search(s):
                return True
    return False


def execute(row, dest, env, log, timeout):
    start = time.monotonic()
    cwd = (dest / row["cwd"]).resolve()
    args = row["argv"]
    if not cwd.is_relative_to(dest) or not cwd.is_dir():
        return dict(status="SKIP", detail="working directory missing or outside snapshot")
    exe = Path(args[0])
    if "/" in args[0] and not exe.is_absolute() and not (cwd / exe).resolve().is_relative_to(dest):
        return dict(status="SKIP", detail="executable outside snapshot")
    result = dict(log=str(log), exit=None)
    use_pg = hasattr(os, "killpg") and hasattr(signal, "SIGKILL")
    with log.open("xb") as out:
        try:
            popen_kwargs = dict(cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=out,
                                stderr=subprocess.STDOUT)
            if use_pg:
                popen_kwargs["start_new_session"] = True
            p = subprocess.Popen(args, **popen_kwargs)
        except OSError as e:
            return dict(status="SKIP", detail=str(e))
        try:
            result["exit"] = p.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            result.update(status="TIMEOUT", detail="limit %ds" % timeout)
        finally:
            if use_pg:
                try:
                    os.killpg(p.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            elif p.poll() is None:
                try:
                    p.kill()
                except OSError:
                    pass
            p.wait()
    result["seconds"] = round(time.monotonic() - start, 2)
    if "status" not in result:
        result["status"] = "FAIL" if result["exit"] else ("REVIEW" if has_warnings(log) else "PASS")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["scan", "run"])
    parser.add_argument("--base", help="explicit local base ref or SHA")
    parser.add_argument("--plan", type=Path, help="reviewed JSON outside the working tree")
    parser.add_argument("--timeout", type=int, default=600, help="seconds per command")
    parser.add_argument("--copy-deps", action="append", default=[], metavar="DIR",
                        help="copy DIR/node_modules into snapshot, repeat if needed")
    opts = parser.parse_args()
    if opts.timeout <= 0:
        parser.error("timeout must be positive")
    plan = opts.plan.resolve() if opts.plan else None
    root = Path(git("rev-parse", "--show-toplevel")).resolve()
    os.chdir(root)
    ctx = scope(opts.base)
    scan, files = inventory(ctx)
    scan["whitespace"] = whitespace(ctx)
    scan["root"] = str(root)
    if opts.mode == "scan":
        print(json.dumps(scan, ensure_ascii=False, indent=2))
        return 0
    if not plan or plan.is_relative_to(root) or not plan.is_file():
        parser.error("use a private --plan outside the repository")
    rows = decisions(scan, json.loads(plan.read_text(encoding="utf-8")))
    if Path(tempfile.gettempdir()).resolve().is_relative_to(root):
        raise ValueError("choose a TMPDIR outside the repository")
    logs = Path(tempfile.mkdtemp(prefix="pr-evidence-")).resolve()
    report = dict(root=str(root), scope=ctx, scan_id=scan["scan_id"], omitted=scan["omitted"],
                  checked_at=datetime.datetime.now(datetime.timezone.utc).isoformat(),
                  results=scan["whitespace"], log_dir=str(logs), copied_deps=opts.copy_deps,
                  execution="local working snapshot without Git metadata; inspect logs before sign-off")
    with tempfile.TemporaryDirectory(prefix="pr-copy-") as folder:
        temp = Path(folder).resolve()
        dest, home = temp / "src", temp / "home"
        dest.mkdir()
        home.mkdir()
        error = "unresolved Git conflicts" if ctx["conflicts"] else None
        if any(r["action"] == "run" for r in rows) and not error:
            try:
                snapshot(root, dest, files, opts.copy_deps)
            except (OSError, ValueError, RuntimeError) as e:
                error = "snapshot failed: " + str(e)
        env = child_env(home, root)
        for i, row in enumerate(rows):
            if row["action"] != "run":
                row.update(status=row["action"].upper())
            elif error:
                row.update(status="SKIP", detail=error)
            else:
                row.update(execute(row, dest, env, logs / ("%04d.log" % i), opts.timeout))
            report["results"].append(row)
    end, _ = inventory(scope(opts.base))
    if end["scan_id"] != scan["scan_id"]:
        report["results"].append(dict(label="scope changed; rescan", status="REVIEW"))
    statuses = {r["status"] for r in report["results"]}
    if not any(r["action"] == "run" and r["status"] == "PASS" for r in rows):
        statuses.add("REVIEW")
    rc = 1 if statuses & {"FAIL", "TIMEOUT"} else 2 if statuses - {"NA", "PASS"} or scan["omitted"] else 0
    report["runner_exit"] = rc
    data = json.dumps(report, indent=2, ensure_ascii=False)
    (logs / "report.json").write_text(data, encoding="utf-8")
    print(data)
    return rc


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, TypeError, RuntimeError, subprocess.SubprocessError) as exc:
        sys.exit("preflight incomplete: " + str(exc))

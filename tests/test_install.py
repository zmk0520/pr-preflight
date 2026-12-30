# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""End-to-end tests for scripts/install.sh (POSIX)."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

REPO_ROOT = Path(__file__).resolve().parent.parent
INSTALL_SH = REPO_ROOT / "scripts" / "install.sh"


@unittest.skipIf(os.name == "nt" or shutil.which("bash") is None, "POSIX bash required")
class InstallScriptTests(unittest.TestCase):
    def run_installer(self, home: Path, *args: str, cwd: Path = REPO_ROOT) -> subprocess.CompletedProcess:
        env = os.environ.copy()
        env["HOME"] = str(home)
        return subprocess.run(
            ["bash", str(INSTALL_SH), *args],
            cwd=cwd,
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_syntax_and_help(self) -> None:
        syntax = subprocess.run(["bash", "-n", str(INSTALL_SH)], capture_output=True, text=True, check=False)
        self.assertEqual(syntax.returncode, 0, syntax.stderr)
        with tempfile.TemporaryDirectory() as home:
            proc = self.run_installer(Path(home), "--help")
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("antigravity", proc.stdout)
            self.assertIn("codex", proc.stdout)

    def test_rejects_claude_target(self) -> None:
        with tempfile.TemporaryDirectory() as home:
            proc = self.run_installer(Path(home), "--agent", "claude")
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("MITNC-1.1", proc.stderr)

    def test_multi_agent_symlink_update_and_uninstall(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pr-install-home-") as tmp:
            home = Path(tmp)

            # Dry run creates nothing
            dry = self.run_installer(home, "--agent", "codex,antigravity", "--dry-run")
            self.assertEqual(dry.returncode, 0, dry.stderr)
            self.assertFalse((home / ".codex" / "skills" / "pr-preflight").exists())
            self.assertFalse((home / ".gemini" / "config" / "skills" / "pr-preflight").exists())

            # Real install (multi-target auto -> canonical copy + symlink)
            inst = self.run_installer(home, "--agent", "codex,antigravity")
            self.assertEqual(inst.returncode, 0, inst.stderr + inst.stdout)

            codex_dir = home / ".codex" / "skills" / "pr-preflight"
            agy_dir = home / ".gemini" / "config" / "skills" / "pr-preflight"
            self.assertTrue((codex_dir / "SKILL.md").is_file())
            self.assertTrue((codex_dir / "LICENSE").is_file())
            self.assertTrue((codex_dir / "scripts" / "preflight.py").is_file())
            self.assertTrue(agy_dir.is_symlink())
            self.assertEqual(agy_dir.resolve(), codex_dir.resolve())

            # Refuses overwrite without --update
            again = self.run_installer(home, "--agent", "codex,antigravity")
            self.assertNotEqual(again.returncode, 0)
            self.assertIn("目标路径已存在", again.stderr)

            # Succeeds with --update and --mode copy
            upd = self.run_installer(home, "--agent", "codex,antigravity", "--mode", "copy", "--update")
            self.assertEqual(upd.returncode, 0, upd.stderr + upd.stdout)
            self.assertFalse(agy_dir.is_symlink())
            self.assertTrue((agy_dir / "SKILL.md").is_file())
            self.assertTrue((agy_dir / "LICENSE").is_file())

            # --list reports installed status
            listed = self.run_installer(home, "--list")
            self.assertEqual(listed.returncode, 0, listed.stderr)
            self.assertIn("installed", listed.stdout)

            # --uninstall cleans both targets
            uninst = self.run_installer(home, "--uninstall")
            self.assertEqual(uninst.returncode, 0, uninst.stderr + uninst.stdout)
            self.assertFalse(codex_dir.exists())
            self.assertFalse(agy_dir.exists())

    def test_auto_detects_installed_agents_without_false_gemini(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pr-install-auto-") as tmp:
            home = Path(tmp) / "home"
            fake_bin = Path(tmp) / "bin"
            (home / ".codex").mkdir(parents=True)
            (home / ".gemini" / "config").mkdir(parents=True)
            fake_bin.mkdir()
            for tool in ("bash", "git", "python3", "tr", "dirname", "mkdir", "mktemp", "cp", "chmod", "rm", "mv", "ln"):
                resolved = shutil.which(tool)
                if resolved:
                    os.symlink(resolved, fake_bin / tool)

            env = os.environ.copy()
            env["HOME"] = str(home)
            env["PATH"] = str(fake_bin)
            proc = subprocess.run(
                [str(fake_bin / "bash"), str(INSTALL_SH), "--agent", "auto"],
                cwd=REPO_ROOT,
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr + proc.stdout)

            uni = home / ".agents" / "skills" / "pr-preflight"
            codex = home / ".codex" / "skills" / "pr-preflight"
            agy = home / ".gemini" / "config" / "skills" / "pr-preflight"
            gemini = home / ".gemini" / "skills" / "pr-preflight"

            self.assertTrue((uni / "SKILL.md").is_file())
            self.assertTrue(codex.is_symlink())
            self.assertTrue(agy.is_symlink())
            self.assertEqual(codex.resolve(), uni.resolve())
            self.assertEqual(agy.resolve(), uni.resolve())
            # Having ~/.gemini/config alone must not false-trigger Gemini CLI
            self.assertFalse(gemini.exists())

    def test_project_scope_deduplicates_antigravity_and_universal(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pr-install-proj-") as tmp:
            home = Path(tmp) / "home"
            proj = Path(tmp) / "project"
            home.mkdir()
            proj.mkdir()

            proc = self.run_installer(
                home,
                "--scope",
                "project",
                "--project-dir",
                str(proj),
                "--agent",
                "universal,antigravity,codex",
            )
            self.assertEqual(proc.returncode, 0, proc.stderr + proc.stdout)
            self.assertTrue((proj / ".agents" / "skills" / "pr-preflight" / "SKILL.md").is_file())
            self.assertTrue((proj / ".codex" / "skills" / "pr-preflight").is_symlink())

    def test_refuses_to_overwrite_unrelated_directory(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pr-install-safe-") as tmp:
            home = Path(tmp)
            unrelated = home / ".codex" / "skills" / "pr-preflight"
            unrelated.mkdir(parents=True)
            marker = unrelated / "important.txt"
            marker.write_text("keep me", encoding="utf-8")

            proc = self.run_installer(home, "--agent", "codex", "--update")
            self.assertNotEqual(proc.returncode, 0)
            self.assertTrue(marker.is_file())

    def test_remote_clone_via_piped_stdin(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pr-install-remote-") as tmp:
            home = Path(tmp) / "home"
            remote_repo = Path(tmp) / "remote-repo"
            home.mkdir()
            remote_repo.mkdir()
            subprocess.run(["git", "init", "-b", "main"], cwd=remote_repo, check=True, capture_output=True)
            subprocess.run(["git", "config", "user.name", "Test"], cwd=remote_repo, check=True, capture_output=True)
            subprocess.run(["git", "config", "user.email", "t@example.com"], cwd=remote_repo, check=True, capture_output=True)
            for rel in ("SKILL.md", "LICENSE", "README.md"):
                shutil.copy2(REPO_ROOT / rel, remote_repo / rel)
            (remote_repo / "scripts").mkdir()
            shutil.copy2(REPO_ROOT / "scripts" / "preflight.py", remote_repo / "scripts" / "preflight.py")
            (remote_repo / "agents").mkdir()
            shutil.copy2(REPO_ROOT / "agents" / "openai.yaml", remote_repo / "agents" / "openai.yaml")
            subprocess.run(["git", "add", "."], cwd=remote_repo, check=True, capture_output=True)
            subprocess.run(["git", "commit", "-m", "init"], cwd=remote_repo, check=True, capture_output=True)

            env = os.environ.copy()
            env["HOME"] = str(home)
            script_text = INSTALL_SH.read_text(encoding="utf-8")
            proc = subprocess.run(
                ["bash", "-s", "--", "--repo", str(remote_repo), "--ref", "main", "--agent", "codex,antigravity"],
                input=script_text,
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr + proc.stdout)
            self.assertTrue((home / ".codex" / "skills" / "pr-preflight" / "SKILL.md").is_file())
            self.assertTrue((home / ".gemini" / "config" / "skills" / "pr-preflight").is_symlink())


if __name__ == "__main__":
    unittest.main()

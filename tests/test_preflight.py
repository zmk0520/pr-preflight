# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
"""Unit tests for scripts/preflight.py."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

REPO_ROOT = Path(__file__).resolve().parent.parent
PREFLIGHT = REPO_ROOT / "scripts" / "preflight.py"


def run_git(cwd: Path, *args: str) -> None:
    subprocess.run(
        ["git", *args],
        cwd=cwd,
        check=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )


class PreflightTests(unittest.TestCase):
    def test_help_isolated(self) -> None:
        proc = subprocess.run(
            [sys.executable, "-I", str(PREFLIGHT), "--help"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("scan", proc.stdout)
        self.assertIn("run", proc.stdout)

    def test_scan_and_run_in_temp_repo(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pr-preflight-test-") as tmp:
            tmp_path = Path(tmp)
            repo = tmp_path / "demo"
            repo.mkdir()
            run_git(repo, "init", "-b", "main")
            run_git(repo, "config", "user.name", "Test User")
            run_git(repo, "config", "user.email", "test@example.com")

            (repo / "README.md").write_text("# Demo\n", encoding="utf-8")
            (repo / "app.py").write_text("def add(a, b):\n    return a + b\n", encoding="utf-8")
            run_git(repo, "add", ".")
            run_git(repo, "commit", "-m", "init")

            (repo / "test_app.py").write_text(
                "import unittest\nfrom app import add\n\n"
                "class T(unittest.TestCase):\n"
                "    def test_add(self):\n"
                "        self.assertEqual(add(1, 2), 3)\n",
                encoding="utf-8",
            )

            scan_proc = subprocess.run(
                [sys.executable, "-I", str(PREFLIGHT), "scan", "--base", "main"],
                cwd=repo,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(scan_proc.returncode, 0, scan_proc.stderr)
            scan = json.loads(scan_proc.stdout)
            self.assertIn("test_app.py", scan["scope"]["untracked"])
            self.assertIn("README.md", scan["evidence"])

            plan_path = tmp_path / "plan.json"
            plan = {
                "scan_id": scan["scan_id"],
                "decisions": {},
                "extra": [
                    {
                        "label": "unittest",
                        "source": "test fixture",
                        "cwd": ".",
                        "argv": [sys.executable, "-m", "unittest", "discover"],
                        "action": "run",
                        "order": 10,
                        "reason": "run unit tests",
                    }
                ],
            }
            plan_path.write_text(json.dumps(plan), encoding="utf-8")

            run_proc = subprocess.run(
                [sys.executable, "-I", str(PREFLIGHT), "run", "--base", "main", "--plan", str(plan_path)],
                cwd=repo,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(run_proc.returncode, 0, run_proc.stderr + run_proc.stdout)
            report = json.loads(run_proc.stdout)
            self.assertEqual(report["runner_exit"], 0)
            extra_rows = [r for r in report["results"] if r.get("label") == "unittest"]
            self.assertEqual(len(extra_rows), 1)
            self.assertEqual(extra_rows[0]["status"], "PASS")

    def test_rejects_unsafe_command_in_plan(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pr-preflight-unsafe-") as tmp:
            tmp_path = Path(tmp)
            repo = tmp_path / "demo"
            repo.mkdir()
            run_git(repo, "init", "-b", "main")
            run_git(repo, "config", "user.name", "Test User")
            run_git(repo, "config", "user.email", "test@example.com")
            (repo / "README.md").write_text("# Demo\n", encoding="utf-8")
            run_git(repo, "add", ".")
            run_git(repo, "commit", "-m", "init")

            scan = json.loads(
                subprocess.check_output(
                    [sys.executable, "-I", str(PREFLIGHT), "scan", "--base", "main"],
                    cwd=repo,
                    text=True,
                )
            )
            plan_path = tmp_path / "bad-plan.json"
            plan_path.write_text(
                json.dumps(
                    {
                        "scan_id": scan["scan_id"],
                        "decisions": {},
                        "extra": [
                            {
                                "label": "unsafe shell",
                                "source": "test",
                                "cwd": ".",
                                "argv": ["bash", "-c", "echo nope"],
                                "action": "run",
                                "reason": "should be rejected",
                            }
                        ],
                    }
                ),
                encoding="utf-8",
            )
            run_proc = subprocess.run(
                [sys.executable, "-I", str(PREFLIGHT), "run", "--base", "main", "--plan", str(plan_path)],
                cwd=repo,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(run_proc.returncode, 0)
            self.assertIn("unsafe or unsupported command", run_proc.stderr)


if __name__ == "__main__":
    unittest.main()

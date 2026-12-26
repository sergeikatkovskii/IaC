"""What the pages' own commands write into this folder is never Git's: this repository is public.

A saved plan holds the last state too, with every key in it in plain text, and so does its
JSON. `git add .` after an apply would have published them (tcm KAT-684's security read,
2026-12-25). The names are read from the pages, so a new command is asked the same.
"""
import pathlib
import re
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SAVES = re.compile(r"-out[= ]([^\s`\"']+)|(?:show|output) -json\b[^\n>]*> ([^\s`\"']+)|-var-file=([^\s`\"']+\.local\.tfvars)")
PAGES = [page for kind in ("README.md", "envs/*/README.md", "envs/*/*.tfvars", "scripts/*.py") for page in sorted(ROOT.glob(kind))]


def names() -> set:
    """Each file a command on a page writes here, or reads and must not be Git's; not one written elsewhere."""
    found = {next(filter(None, one)) for page in PAGES for one in SAVES.findall(page.read_text())}
    return {name for name in found if not name.startswith("/")}


def git_would_take(path: str, *how: str) -> bool:
    asked = subprocess.run(["git", "check-ignore", "--quiet", *how, path], cwd=ROOT)
    if asked.returncode not in (0, 1):
        raise RuntimeError(f"git could not say whether it ignores {path}")
    return asked.returncode == 1


class GitNeverTakesAPlan(unittest.TestCase):
    def test_the_pages_name_what_they_write(self):
        self.assertLessEqual({"tfplan", "plan.json", "outputs.json", "az2-nonprod.tfplan", "az2-nonprod.local.tfvars"}, names())

    def test_git_ignores_each_of_them_in_every_folder_a_plan_is_made_in(self):
        folders = sorted(folder.relative_to(ROOT).as_posix() for folder in (ROOT / "envs").iterdir() if folder.is_dir())
        self.assertGreaterEqual(len(folders), 4)
        would = [f"{folder}/{name}" for folder in folders for name in sorted(names() | {"staging.tfplan", "production.tfplan"})
                 if git_would_take(f"{folder}/{name}")]
        self.assertEqual([], would)

    def test_what_is_ours_is_still_taken(self):
        for path in ("envs/staging/terraform.tfvars", "envs/staging/outputs.tf", "scripts/tests/fixtures/plan-staging.json"):
            self.assertTrue(git_would_take(path, "--no-index"), path)      # Git has them, and would say yes whatever the list says


if __name__ == "__main__":
    unittest.main()

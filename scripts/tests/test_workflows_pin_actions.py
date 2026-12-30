"""Every GitHub Action this repository runs is pinned by its full commit SHA.

A tag is a name somebody can move: in March 2026 most of aquasecurity/trivy-action's
version tags were force-pushed to code that stole CI secrets (CVE-2026-33634).
ARD-059 §2; the same rule KAT-648 T-005 holds tcm's workflows to.
"""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
USES = re.compile(r"^\s*-?\s*uses:\s*(\S+)", re.M)
PINNED = re.compile(r"^[\w.-]+/[\w./-]+@[0-9a-f]{40}$")


def uses_lines(text: str) -> list:
    return USES.findall(text)


def loose_collections(requirements: str, bootstrap: str) -> list:
    """What would come from anywhere but one commit of a collection's own repository."""
    found = []
    for entry in re.split(r"^\s*- (?=name:)", requirements, flags=re.M)[1:]:
        field = dict(re.findall(r"^\s*(name|type|version):\s*[\"']?([^\s\"'#]+)", entry, re.M))
        if field.get("type") != "git" or not field["name"].startswith("https://github.com/"):
            found.append(f"{field['name']} comes from Ansible Galaxy")
        if not re.fullmatch(r"[0-9a-f]{40}", field.get("version", "")):
            found.append(f"{field['name']} is not named by its full commit")
    for line in bootstrap.replace("\\\n", " ").splitlines():
        if "ansible-galaxy" in line and not line.lstrip().startswith("#"):
            if "--no-deps" not in line or '-r "$here/requirements.yml"' not in line:
                found.append(f"what this fetches is not in requirements.yml: {line.strip()}")
    return found


class EveryActionIsPinned(unittest.TestCase):
    def test_there_is_a_workflow_to_check(self):
        self.assertTrue(list((ROOT / ".github" / "workflows").glob("*.yml")))

    def test_every_uses_is_a_full_commit_sha(self):
        loose = []
        for workflow in sorted((ROOT / ".github" / "workflows").glob("*.y*ml")):
            for ref in uses_lines(workflow.read_text()):
                if ref.startswith("./"):
                    continue
                if not PINNED.match(ref):
                    loose.append(f"{workflow.name}: {ref}")
        self.assertEqual(loose, [], "pin each Action by its 40-character commit SHA, with the tag as a comment")

    def test_the_check_can_fail(self):
        self.assertFalse(PINNED.match("actions/checkout@v7.0.1"))
        self.assertFalse(PINNED.match("actions/checkout@3d3c42e"))
        self.assertTrue(PINNED.match("actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"))


class EveryCollectionIsPinned(unittest.TestCase):
    """galaxy.ansible.com was broken into on 2026-12-07 and was taken offline on 2026-12-26.
    bootstrap.sh asked it for kubernetes.core, so no new checkout and no run of the
    workflow `ansible` could have got one."""

    def setUp(self):
        self.requirements, self.bootstrap = (
            (ROOT / "ansible" / name).read_text() for name in ("requirements.yml", "bootstrap.sh"))

    def test_a_collection_is_one_commit_of_its_own_repository(self):
        self.assertIn("- name:", self.requirements)
        self.assertEqual(loose_collections(self.requirements, self.bootstrap), [])

    def test_the_check_can_fail(self):
        commit = re.search(r"[0-9a-f]{40}", self.requirements)[0]
        self.assertTrue(loose_collections(self.requirements.replace(commit, "6.6.0"), self.bootstrap))
        self.assertTrue(loose_collections(self.requirements.replace("type: git", "type: galaxy"), self.bootstrap))
        self.assertTrue(loose_collections(self.requirements, self.bootstrap.replace("--no-deps", "")))


if __name__ == "__main__":
    unittest.main()

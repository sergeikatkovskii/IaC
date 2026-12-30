"""The small machine on this computer asks Terraform what Azure's machine gets (tcm KAT-688 T-002).

Terraform answers once its plug-in is there, and a folder for it is no plug-in. An `init` that broke
off leaves an empty folder, and one that took the plug-in from a cache leaves a link, which leads
nowhere once the cache is gone. Terraform uses neither, and it installs nothing over a link. The
rehearsal of KAT-695 stopped on such a link (2026-12-29).

Terraform here is a stand-in that does those three things. Nothing is fetched.
"""

import os
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

import practice_machine  # noqa: E402

PLACE = ".terraform/providers/registry.terraform.io/hashicorp/azurerm/5.12.0/darwin_arm64"
PLUGIN = "terraform-provider-azurerm_v5.12.0"

TERRAFORM = f"""#!{sys.executable}
import base64, json, pathlib, sys
module = pathlib.Path(sys.argv[1].removeprefix("-chdir="))
place = module / "{PLACE}"
with (module / "asked").open("a") as asked:
    asked.write(sys.argv[2] + " ")
if sys.argv[2] == "init":
    if place.is_symlink():
        sys.exit("cannot install package into target directory because it is a symlink")
    place.mkdir(parents=True, exist_ok=True)
    (place / "{PLUGIN}").touch()
elif not (place / "{PLUGIN}").exists():
    sys.exit("Required plugins are not installed")
else:
    print('"' + base64.b64encode(json.dumps({{"document": "what the machine gets"}}).encode()).decode() + '"')
"""


class ItsPlugInIsAskedFor(unittest.TestCase):
    def asked(self, before):
        """What Terraform was asked for, in a module that `before` made ready."""
        with tempfile.TemporaryDirectory() as folder:
            module, tools = pathlib.Path(folder, "way-in"), pathlib.Path(folder, "tools")
            module.mkdir()
            tools.mkdir()
            before(module / PLACE)
            (tools / "terraform").write_text(TERRAFORM)
            (tools / "terraform").chmod(0o755)
            with mock.patch.object(practice_machine, "MODULE", module), \
                    mock.patch.dict(os.environ, {"PATH": f"{tools}{os.pathsep}{os.environ['PATH']}"}):
                self.assertEqual(practice_machine.from_terraform(), {"document": "what the machine gets"})
            return (module / "asked").read_text().split()

    def test_it_is_fetched_when_nothing_is_there(self):
        self.assertEqual(self.asked(lambda place: None), ["init", "console"])

    def test_it_is_fetched_when_the_folder_is_empty(self):
        self.assertEqual(self.asked(lambda place: place.mkdir(parents=True)), ["init", "console"])

    def test_it_is_fetched_when_a_link_leads_nowhere(self):
        def a_dead_link(place):
            place.parent.mkdir(parents=True)
            place.symlink_to("/nowhere/at/all")

        self.assertEqual(self.asked(a_dead_link), ["init", "console"])

    def test_it_is_not_fetched_twice(self):
        def is_there(place):
            place.mkdir(parents=True)
            (place / PLUGIN).touch()

        self.assertEqual(self.asked(is_there), ["console"])


if __name__ == "__main__":
    unittest.main()

"""The machine takes Azure's Bastion away when nobody is connected (tcm KAT-688 T-002).

modules/way-in/files/take_bastion_away.py runs here against a stand-in for Azure
(scripts/practice_azure.py) that answers on this computer. A look every two minutes, as the
machine's timer makes them; the clock and the question *who is connected* are the test's.
"""

import contextlib
import io
import os
import pathlib
import ssl
import sys
import tempfile
import types
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

import practice_azure  # noqa: E402

SCRIPT = pathlib.Path(__file__).resolve().parents[2] / "modules/way-in/files/take_bastion_away.py"

GROUPS = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups"
BASTION = f"{GROUPS}/katachi-test/providers/Microsoft.Network/bastionHosts/katachi-test-bastion"
ADDRESS = f"{GROUPS}/katachi-test-bastion/providers/Microsoft.Network/publicIPAddresses/katachi-test-bastion"
GATEWAY = f"{GROUPS}/katachi-test/providers/Microsoft.Network/publicIPAddresses/katachi-test-gateway"


def load():
    """By hand, because an import leaves a folder of its own beside the machine's files."""
    module = types.ModuleType("take_bastion_away")
    exec(compile(SCRIPT.read_text(), str(SCRIPT), "exec"), module.__dict__)
    return module


class Azure(practice_azure.Azure):
    """The stand-in, with what one of the machine's looks can find there."""

    def __init__(self):
        super().__init__(there={GATEWAY: {"properties": {"ipConfiguration": {"id": "the gateway"}}}})
        self.address = self.listen()

    def bastion(self, condition="Succeeded", made="visit 1"):
        self.free_address(made)
        self.make(BASTION, {"tags": {"made": made}, "properties": {
            "provisioningState": condition,
            "ipConfigurations": [{"properties": {"publicIPAddress": {"id": ADDRESS}}}],
        }})

    def free_address(self, made="visit 1"):
        self.there[ADDRESS] = {"tags": {"made": made}, "properties": {"provisioningState": "Succeeded"}}

    def bastion_is_gone(self):
        self.gone(BASTION)


class TakesBastionAway(unittest.TestCase):
    def setUp(self):
        self.script = load()
        self.azure = Azure()
        self.addCleanup(self.azure.close)
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.state = pathlib.Path(folder.name) / "state.json"
        self.asks = self.script.Azure(management=self.azure.address, metadata=self.azure.address)
        self.now = 90_000.0
        self.somebody = False
        self.log: list[str] = []

    def look(self, after=2):
        """One look, so many minutes after the last."""
        self.now += after * 60
        for _ in range(5):
            said = io.StringIO()
            with contextlib.redirect_stdout(said):
                self.script.run(self.asks, BASTION, ADDRESS, self.state, connected=lambda: self.somebody, now=self.now)
            # A busy Mac holds a connection to itself for longer than the script waits. The
            # stand-in never does, so that look is made again.
            if "timed out" not in said.getvalue():
                break
        self.log += said.getvalue().splitlines()

    def minutes(self, count):
        for _ in range(count // 2):
            self.look()

    def removed(self, *ids, why=""):
        """What Azure was told to remove so far, in this order."""
        self.assertEqual(self.azure.removed(), list(ids), f"{why} The log: {self.log}")

    # ── the table of T-002, row by row ──────────────────────────────────────────

    def test_somebody_who_is_connected_starts_the_ten_minutes_again(self):
        self.azure.bastion()
        self.minutes(10)
        self.somebody = True
        self.minutes(60)
        self.somebody = False
        self.minutes(10)
        self.removed()
        self.look()
        self.removed(BASTION)

    def test_a_visit_of_a_moment_starts_them_again_too(self):
        """Shorter than the time between two looks that still count as one stretch."""
        self.azure.bastion()
        self.minutes(8)
        self.somebody = True
        self.look()
        self.somebody = False
        self.minutes(10)
        self.removed()
        self.look()
        self.removed(BASTION)

    def test_one_that_is_still_being_made_is_left_alone(self):
        self.azure.bastion("Updating")
        self.minutes(120)
        self.removed()
        # And the ten minutes count from when it is ready, or the visit that waited for it finds it gone.
        self.azure.bastion("Succeeded")
        self.minutes(10)
        self.removed()

    def test_one_that_somebody_else_is_removing_is_left_alone(self):
        self.azure.bastion("Deleting")
        self.minutes(40)
        self.removed()

    def test_ten_quiet_minutes_remove_it(self):
        self.azure.bastion()
        self.minutes(10)
        self.removed(why="the first look starts the clock, and eight minutes later is too soon")
        self.look()
        self.removed(BASTION)
        self.assertEqual(len(self.log), 1, self.log)
        self.minutes(20)
        self.removed(BASTION, why="once is enough while Azure removes it")

    def test_one_that_azure_failed_to_make_goes_too(self):
        self.azure.bastion("Failed")
        self.minutes(12)
        self.removed(BASTION)

    def test_its_address_goes_after_it(self):
        self.azure.bastion()
        self.minutes(12)
        self.minutes(6)
        self.removed(BASTION, why="Azure refuses an address that a Bastion still holds")
        self.azure.bastion_is_gone()
        self.look()
        self.removed(BASTION, ADDRESS)
        self.minutes(20)
        self.removed(BASTION, ADDRESS)

    def test_an_address_that_azure_frees_late_goes_then(self):
        """The Bastion is gone, and Azure still calls its address held for a while."""
        self.azure.bastion()
        self.minutes(12)
        del self.azure.there[BASTION]
        self.minutes(6)
        self.removed(BASTION)
        self.azure.free_address()
        self.look()
        self.removed(BASTION, ADDRESS)

    def test_an_address_that_nothing_has_held_for_ten_minutes_goes(self):
        self.azure.free_address()
        self.minutes(10)
        self.removed()
        self.look()
        self.removed(ADDRESS)

    def test_an_address_made_a_moment_ago_is_left_alone(self):
        self.azure.free_address()
        self.minutes(4)
        self.azure.bastion("Updating")
        self.minutes(12)
        self.azure.bastion("Succeeded")
        self.look()
        self.somebody = True
        self.minutes(30)
        self.removed()

    def test_an_address_that_something_else_holds_is_left_alone(self):
        self.azure.free_address()
        self.azure.there[ADDRESS]["properties"]["ipConfiguration"] = {"id": "something made by hand"}
        self.minutes(60)
        self.removed()

    def test_the_next_visits_address_is_not_the_last_ones(self):
        """Somebody comes back while Azure still removes the old Bastion: their address waits for a new one."""
        self.azure.bastion(made="visit 1")
        self.minutes(12)
        self.azure.bastion_is_gone()
        self.azure.free_address(made="visit 2")
        self.minutes(4)
        self.removed(BASTION)

    def test_azure_does_not_answer(self):
        self.azure.bastion()
        self.minutes(6)
        self.azure.silent = True
        self.look()
        self.assertEqual(len(self.log), 1, self.log)
        self.assertIn("503", self.log[0])
        self.azure.silent = False
        self.minutes(4)
        self.removed(BASTION, why="one look without an answer doesn't start the ten minutes again")

    def test_ten_minutes_nobody_saw_do_not_count(self):
        """A Bastion can go and another come while nobody looks."""
        self.azure.bastion()
        self.minutes(8)
        self.azure.silent = True
        self.minutes(10)
        self.azure.silent = False
        self.minutes(10)
        self.removed()
        self.look()
        self.removed(BASTION)

    def test_a_machine_that_just_woke_waits_ten_minutes(self):
        self.azure.bastion()
        self.minutes(8)
        self.state.unlink()  # /run is empty after a start
        self.now = 40.0
        self.minutes(10)
        self.removed()
        self.look()
        self.removed(BASTION)

    # ── what it may not do ──────────────────────────────────────────────────────

    def test_the_gateways_address_is_never_asked_about(self):
        self.azure.free_address()
        self.minutes(14)
        self.azure.bastion()
        self.minutes(14)
        self.azure.bastion_is_gone()
        self.minutes(14)
        self.assertEqual({path for _, path in self.azure.asked}, {"/metadata/identity/oauth2/token", BASTION, ADDRESS})
        self.assertIn(GATEWAY, self.azure.there)

    def test_nobody_can_say_who_is_connected(self):
        self.azure.bastion()
        self.minutes(10)

        def lost():
            raise OSError("ss isn't here")

        said = io.StringIO()
        with contextlib.redirect_stdout(said):
            self.script.run(self.asks, BASTION, ADDRESS, self.state, connected=lost, now=self.now + 120)
        self.removed()
        self.assertIn("ss isn't here", said.getvalue())

    def test_a_refusal_is_told_in_azures_words(self):
        """Microsoft's pages don't list what a removal asks for, so the log has to say what is missing."""
        self.azure.bastion()
        self.azure.refuses["DELETE"] = (403, "AuthorizationFailed", "does not have authorization to perform action 'Microsoft.Network/some/action'")
        self.minutes(12)
        self.assertIn("AuthorizationFailed", self.log[-1])
        self.assertNotIn("No answer", self.log[-1], "Azure did answer")
        self.assertIn("Microsoft.Network/some/action", self.log[-1])
        self.azure.refuses.clear()
        self.look()
        self.assertEqual(self.azure.there[BASTION]["properties"]["provisioningState"], "Deleting", "and it asks again")

    def test_a_note_that_was_cut_off_is_no_note(self):
        self.azure.bastion()
        self.state.write_text('{"found": "bast')
        self.minutes(10)
        self.removed()
        self.look()
        self.removed(BASTION)

    def test_azure_is_asked_over_verified_tls_13(self):
        azure = self.script.Azure()
        self.assertEqual(azure.management, "https://management.azure.com")
        self.assertEqual(azure.metadata, "http://169.254.169.254")
        self.assertEqual(azure.tls.minimum_version, ssl.TLSVersion.TLSv1_3)
        self.assertEqual(azure.tls.verify_mode, ssl.CERT_REQUIRED)
        self.assertTrue(azure.tls.check_hostname)

    def test_a_proxy_in_the_environment_gets_no_token(self):
        self.azure.bastion()
        old = dict(os.environ)
        self.addCleanup(lambda: (os.environ.clear(), os.environ.update(old)))
        os.environ["http_proxy"] = os.environ["https_proxy"] = "http://127.0.0.1:9"
        self.asks = self.script.Azure(management=self.azure.address, metadata=self.azure.address)
        self.minutes(12)
        self.removed(BASTION)


class WhoIsConnected(unittest.TestCase):
    """`ss` is the machine's own; here a stand-in says what was asked of it."""

    def ask(self, answer, code=0):
        script = load()
        with tempfile.TemporaryDirectory() as folder:
            ss = pathlib.Path(folder) / "ss"
            ss.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$@\" > '{folder}/asked'\nprintf '{answer}'\nexit {code}\n")
            ss.chmod(0o755)
            old = os.environ["PATH"]
            os.environ["PATH"] = f"{folder}:{old}"
            try:
                return script.somebody_is_connected(), (pathlib.Path(folder) / "asked").read_text().splitlines()
            finally:
                os.environ["PATH"] = old

    def test_a_connection_to_the_door_counts(self):
        there, asked = self.ask("0 0 10.40.9.68:22 10.40.9.5:51514\\n")
        self.assertTrue(there)
        self.assertEqual(asked, ["-Hnt", "state", "established", "( sport = :22 )"])

    def test_no_connection_is_nobody(self):
        self.assertFalse(self.ask("")[0])

    def test_an_answer_that_failed_is_no_answer(self):
        with self.assertRaises(Exception):
            self.ask("", code=1)


if __name__ == "__main__":
    unittest.main()

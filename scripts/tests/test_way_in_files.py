"""The files that make the machine what it is (modules/way-in/files, tcm KAT-688 T-002 and T-005).

Terraform's own tests hold that they reach the machine. These hold what they say, and run its
scripts against stand-ins for the programs they call. test_may_run.py and test_take_bastion_away.py
have a script each.
"""

import base64
import concurrent.futures
import functools
import hashlib
import os
import pathlib
import pty
import re
import select
import subprocess
import tempfile
import termios
import time
import unittest

FILES = pathlib.Path(__file__).resolve().parents[2] / "modules/way-in/files"

SENTENCE = b"Katachi: nobody holds the private half of this key, 2"

SIGN_IN = """\
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
AuthorizedKeysFile none
AllowTcpForwarding local
PermitOpen ${join(" ", leads_to)}
GatewayPorts no
AllowAgentForwarding no
AllowStreamLocalForwarding no
PermitTunnel no
X11Forwarding no
ClientAliveInterval 60
ClientAliveCountMax 2
"""


@functools.cache
def one_for_all():
    """The folder goes with the last test, because the cache holds it."""
    folder = tempfile.TemporaryDirectory()
    program = pathlib.Path(folder.name) / "stand-in"
    program.write_text('#!/bin/bash\n. "${0%/*}/.does/${0##*/}"\n')
    program.chmod(0o755)
    return folder, program


def stand_in(place, name, does):
    """A program called `name`, for a script that finds it first. They are all one program, which
    looks up what it does: a Mac inspects each new one before it starts, for longer than a test takes."""
    (place / ".does").mkdir(exist_ok=True)
    (place / ".does" / name).write_text(f"{does}\n")
    (place / name).symlink_to(one_for_all()[1])


def says(name):
    """A file without its remarks."""
    text = (FILES / name).read_text()
    return [line for line in text.splitlines() if line.strip() and not line.lstrip().startswith(("#", "//"))]


class WhatTheySay(unittest.TestCase):
    def test_nobody_holds_the_private_half_of_the_key(self):
        """Its 32 bytes are the sum of a sentence, so nobody made it from a private one."""
        kind, key, *_ = (FILES / "nobody.pub").read_text().split()
        self.assertEqual(kind, "ssh-ed25519")
        self.assertEqual(base64.b64decode(key), b"\0\0\0\x0bssh-ed25519\0\0\0 " + hashlib.sha256(SENTENCE).digest())

    def test_the_sign_in_file_has_these_lines_and_no_others(self):
        self.assertEqual("\n".join(says("sshd.conf.tftpl")) + "\n", SIGN_IN)

    def test_no_package_list_is_named_by_http(self):
        addresses = [line.split(":", 1)[1].split() for name in ("ubuntu.sources", "azure-cli.sources") for line in says(name) if line.startswith("URIs:")]
        self.assertEqual(addresses, [
            ["https://azure.archive.ubuntu.com/ubuntu/"], ["https://security.ubuntu.com/ubuntu/"], ["https://packages.microsoft.com/repos/azure-cli/"]])

    def test_the_only_plain_address_is_the_hosts_own(self):
        """Port 80 is closed but for our own gateway. The machine's sign-in to Azure comes from its host."""
        plain = {(f.name, a) for f in FILES.iterdir() for a in re.findall(r"http://[^\s\"'/]+", f.read_text())}
        self.assertEqual(plain, {("take_bastion_away.py", "http://169.254.169.254")})

    def test_every_list_is_signed(self):
        """A list may also say that it is to be believed without that."""
        for name in ("ubuntu.sources", "azure-cli.sources"):
            fields = {line.split(":", 1)[0] for line in says(name) if not line.startswith(" ")}
            self.assertEqual(fields, {"Types", "URIs", "Suites", "Components", "Signed-By"}, name)
        text = "\n".join(says("ubuntu.sources"))
        self.assertEqual(text.count("Types: deb"), text.count("Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg"))

    def test_microsofts_list_is_signed_with_microsofts_own_key(self):
        """The key is in the list itself. Its fingerprint is the one that Microsoft publishes."""
        _, _, key = (FILES / "azure-cli.sources").read_text().partition("Signed-By:\n")
        lines = key.splitlines()
        self.assertTrue(all(line.startswith(" ") for line in lines), "a line that doesn't begin with a space ends the key")
        begin, end = lines.index(" -----BEGIN PGP PUBLIC KEY BLOCK-----"), lines.index(" -----END PGP PUBLIC KEY BLOCK-----")
        self.assertEqual((begin, end), (0, len(lines) - 1), "one key, and nothing behind it")
        raw = base64.b64decode("".join(line.strip() for line in lines[lines.index(" .") + 1:end] if not line.startswith(" =")))
        size = int.from_bytes(raw[1:3], "big")
        self.assertEqual(raw[0], 0x99)
        self.assertEqual(hashlib.sha1(raw[:3 + size]).hexdigest().upper(), "BC528686B50D79E339D3721CEB3E94ADBE1229CF")

    def test_updates_come_over_tls_13_alone(self):
        self.assertEqual(says("gnutls.conf"), ["[overrides]", *(f"disabled-version = {v}" for v in ("tls1.0", "tls1.1", "tls1.2", "dtls0.9", "dtls1.0", "dtls1.2"))])
        self.assertIn("export GNUTLS_SYSTEM_PRIORITY_FILE=/opt/way-in/gnutls.conf", says("update.sh"))

    def test_the_updates_are_ubuntus_fixes_and_microsofts_packages(self):
        text = "\n".join(says("apt.conf"))
        self.assertIn('Unattended-Upgrade::Origins-Pattern { "site=packages.microsoft.com"; };', text)
        self.assertNotIn("Allowed-Origins", text, "Ubuntu's own list of what is a security fix stays")

    def test_ubuntus_own_timers_stand_down(self):
        text = "\n".join(says("apt.conf"))
        self.assertIn('APT::Periodic::Enable "0";', text)
        self.assertIn('Unattended-Upgrade::Automatic-Reboot "false";', text)

    def test_when_the_updates_come(self):
        self.assertIn("OnCalendar=*-*-* 08:00:00 UTC", says("way-in-update.timer"))
        self.assertIn("OnBootSec=2min", says("way-in-update-at-start.timer"))
        self.assertIn("Unit=way-in-update.service", says("way-in-update-at-start.timer"))
        unit = says("way-in-update.service")
        for line in ("Restart=on-failure", "RestartSec=10min", "StartLimitIntervalSec=0"):
            self.assertIn(line, unit)

    def test_an_update_holds_a_lock_that_a_release_waits_for(self):
        """And lets go of it when it ends: a program that an update starts, and that stays, would
        keep it for good."""
        self.assertIn("ExecStart=/usr/bin/flock --close /run/way-in-update.lock /opt/way-in/update.sh", says("way-in-update.service"))
        self.assertIn("updating=${2:-/run/way-in-update.lock}", says("may-run.sh"))

    def test_a_look_every_two_minutes(self):
        timer = says("way-in-bastion.timer")
        self.assertIn("OnBootSec=2min", timer)
        self.assertIn("OnUnitActiveSec=2min", timer)
        self.assertIn("AccuracySec=5s", timer, "systemd puts a timer off by up to a minute otherwise")

    def test_the_look_is_nobody_in_particular(self):
        """It needs no right on the machine: it asks who is connected, and Azure."""
        unit = says("way-in-bastion.service.tftpl")
        for line in ("DynamicUser=yes", "RuntimeDirectory=way-in-bastion", "RuntimeDirectoryPreserve=yes", "ProtectSystem=strict", "ProtectHome=yes"):
            self.assertIn(line, unit)

    def test_a_look_that_found_nothing_leaves_no_line(self):
        """systemd's own two lines a look are 1,440 a day. The script's are a notice, and stay."""
        unit = says("way-in-bastion.service.tftpl")
        self.assertIn("LogLevelMax=notice", unit)
        self.assertIn("SyslogLevel=notice", unit)

    def test_the_set_up_stops_at_the_first_thing_that_fails(self):
        for script in ("set-up.sh", "set-up-runner.sh", "update.sh", "register-runner.sh.tftpl"):
            with self.subTest(script=script):
                self.assertEqual(says(script)[0], "set -euo pipefail")
                self.assertTrue((FILES / script).read_text().startswith("#!/bin/bash\n"))

    def test_the_set_up_takes_the_updates_before_a_timer_could(self):
        """Azure installs its sign-in right after this. Two installers at once end in an error."""
        steps = says("set-up.sh")
        first = next(i for i, step in enumerate(steps) if step.startswith("/opt/way-in/update.sh"))
        runner = steps.index("/opt/way-in/set-up-runner.sh")
        started = next(i for i, step in enumerate(steps) if step.startswith("systemctl enable --now"))
        self.assertLess(first, runner, "the runner's programs come from the lists that the update fetched")
        self.assertLess(runner, started)
        self.assertNotIn("way-in-update-at-start.timer", steps[started])
        self.assertIn("systemctl enable way-in-update-at-start.timer", steps)

    def test_the_set_up_never_restarts_the_machine(self):
        """An apply between seven and eleven in the morning, UTC, with a new kernel among the updates:
        a restart would cut Azure off in the middle, and no timer would ever start."""
        asks = [step for step in says("set-up.sh") if "update.sh" in step]
        self.assertEqual(asks, ["/opt/way-in/update.sh /no-restart"])
        self.assertIn("restart_wanted=${1:-/run/reboot-required}", says("update.sh"))
        self.assertFalse([step for step in says("set-up.sh") if "reboot" in step or "shutdown" in step])


class TheUpdate(unittest.TestCase):
    """update.sh, with stand-ins for every program it calls."""

    def run_it(self, connected="", released=False, hour=9, restart=False, appears=False, job_comes=False, ss_fails=False, apt_fails=False):
        with tempfile.TemporaryDirectory() as folder:
            place = pathlib.Path(folder)
            did = place / "did"
            did.touch()

            # Somebody may connect while the update runs, or a job come: once apt has begun.
            there = f"if [ -s '{did}' ]; then echo somebody; fi" if appears else f"printf '%s' '{connected}'"
            stand_in(place, "ss", f"{'exit 1' if ss_fails else there}")
            runs = f"[ -s '{did}' ]" if job_comes else ("true" if released else "false")
            stand_in(place, "pgrep", f"[ \"$*\" = '-x Runner.Worker' ] || exit 2; {runs}")
            stand_in(place, "apt-get", f"echo \"apt-get $*\" >> '{did}'; exit {100 if apt_fails else 0}")
            stand_in(place, "unattended-upgrade", f"echo \"unattended-upgrade $GNUTLS_SYSTEM_PRIORITY_FILE\" >> '{did}'")
            stand_in(place, "systemctl", f"echo \"systemctl $*\" >> '{did}'")
            stand_in(place, "date", f"[ \"$*\" = '-u +%-H' ] && echo {hour}")
            flag = place / "reboot-required"
            if restart:
                flag.touch()
            done = subprocess.run(
                ["/bin/bash", str(FILES / "update.sh"), str(flag)],
                env={"PATH": f"{place}:/usr/bin:/bin"}, capture_output=True, text=True, timeout=30,
            )
            return done.returncode, did.read_text().splitlines(), done.stdout + done.stderr

    def test_a_quiet_machine_takes_its_updates(self):
        code, did, said = self.run_it()
        self.assertEqual(code, 0, said)
        self.assertTrue(did[0].startswith("apt-get ") and did[0].endswith(" update"), did)
        self.assertEqual(did[1:], ["unattended-upgrade /opt/way-in/gnutls.conf", "systemctl try-restart way-in-runner.service"])

    def test_it_waits_while_somebody_is_connected(self):
        code, did, said = self.run_it(connected="0 0 10.40.9.68:22 10.40.9.5:51514")
        self.assertEqual((code, did), (75, []), said)

    def test_it_waits_for_a_release(self):
        code, did, said = self.run_it(released=True)
        self.assertEqual((code, did), (75, []), said)

    def test_it_waits_when_nobody_can_say_who_is_connected(self):
        code, did, said = self.run_it(ss_fails=True)
        self.assertEqual((code, did), (75, []), said)

    def test_a_list_that_did_not_come_is_a_failure(self):
        code, did, said = self.run_it(apt_fails=True)
        self.assertNotEqual(code, 0, said)
        self.assertEqual(len(did), 1, did)
        self.assertIn(" -o APT::Update::Error-Mode=any ", did[0], "or apt itself calls it a warning, and ends well")

    def test_it_restarts_for_an_update_between_seven_and_eleven(self):
        hours = (0, 6, 7, 8, 10, 11, 23)
        with concurrent.futures.ThreadPoolExecutor() as pool:
            runs = pool.map(lambda hour: self.run_it(restart=True, hour=hour), hours)
        for hour, (code, did, said) in zip(hours, runs):
            with self.subTest(hour=hour):
                self.assertEqual(code, 0, said)
                self.assertEqual("systemctl reboot" in did, hour in (7, 8, 10), did)

    def test_it_never_restarts_for_nothing(self):
        code, did, said = self.run_it(restart=False, hour=9)
        self.assertEqual(code, 0, said)
        self.assertNotIn("systemctl reboot", did)

    def test_it_never_restarts_under_somebody(self):
        """They came while the update ran. It tries again in ten minutes."""
        for came in ("appears", "job_comes"):
            with self.subTest(came=came):
                code, did, said = self.run_it(restart=True, hour=9, **{came: True})
                self.assertEqual(code, 75, said)
                self.assertNotIn("systemctl reboot", did)

    def test_the_runner_starts_anew_with_what_came(self):
        """needrestart leaves it alone, and it may run for weeks between two releases. Somebody at a
        terminal of the machine isn't in its way, and a job that waits for this update is."""
        restarts = "systemctl try-restart way-in-runner.service"
        for came, expected in (({}, True), ({"appears": True}, True), ({"job_comes": True}, False), ({"restart": True, "hour": 12}, True)):
            with self.subTest(**came):
                code, did, said = self.run_it(**came)
                self.assertEqual((code, restarts in did), (0, expected), said)


class TheRunner(unittest.TestCase):
    """GitHub's own program, which takes a release's part in the cluster (FR14). It takes one job for
    each start, so whatever a job leaves is cleared by systemd, and no script of ours has to know it."""

    def has(self, *lines):
        unit = says("way-in-runner.service")
        for line in lines:
            with self.subTest(line=line):
                self.assertIn(line, unit)

    def test_nothing_of_a_job_outlives_it(self):
        empties = "+/usr/bin/rm -rf --one-file-system /opt/releases/_work"
        self.has(
            "KillMode=mixed",                                          # its programs
            f"ExecStartPre={empties}", f"ExecStopPost={empties}",      # its folder
            "RuntimeDirectory=way-in-runner", "RuntimeDirectoryMode=0700",  # its home, which is in memory
            "PrivateTmp=yes", "RemoveIPC=yes",                         # and wherever else it could write
        )
        self.assertFalse([line for line in says("way-in-runner.service") if line.startswith("RuntimeDirectoryPreserve")])
        self.assertIn("--home-dir /run/way-in-runner ", " ".join(says("set-up-runner.sh")).replace("\\ ", ""))

    def test_a_job_has_no_right_on_the_machine(self):
        self.has("User=releases", "NoNewPrivileges=yes", "CapabilityBoundingSet=", "ProtectSystem=strict", "ReadWritePaths=/opt/releases", "ProtectHome=yes")

    def test_nor_on_what_it_runs_on(self):
        self.has("PrivateDevices=yes", "ProtectKernelTunables=yes", "ProtectKernelModules=yes", "ProtectControlGroups=yes")

    def test_a_job_cannot_ask_for_the_machines_own_sign_in(self):
        """The machine may take a Bastion away. That is no release's business."""
        self.has("IPAddressDeny=169.254.169.254 168.63.129.16")

    def test_a_job_cannot_ask_systemd_to_keep_something(self):
        self.has("InaccessiblePaths=/run/dbus")

    def test_it_takes_one_job_and_starts_anew(self):
        self.assertIn("ACTIONS_RUNNER_INPUT_ONCE=true", (FILES / "runner.env").read_text().splitlines())
        self.has("ExecStart=/opt/releases/bin/runsvc.sh", "WorkingDirectory=/opt/releases", "Restart=always", "StartLimitIntervalSec=0")

    def test_every_job_is_asked_about(self):
        """Its two lines are all there is: whatever else stands there would be every job's own."""
        self.assertEqual((FILES / "runner.env").read_text(), "ACTIONS_RUNNER_HOOK_JOB_STARTED=/opt/way-in/may-run.sh\nACTIONS_RUNNER_INPUT_ONCE=true\n")

    def test_it_starts_with_the_machine_once_it_is_signed_up(self):
        self.has("ConditionPathExists=/opt/releases/.runner", "WantedBy=multi-user.target")

    def test_a_release_that_ran_out_of_memory_can_still_go_back(self):
        """systemd would end the whole of it otherwise, with the step that failed."""
        self.has("OOMPolicy=continue")

    def test_an_update_never_ends_a_release(self):
        self.assertEqual(says("needrestart.conf"), ["$nrconf{override_rc}{qr(^way-in-runner\\.service$)} = 0;"])


class ItsSetUp(unittest.TestCase):
    """set-up-runner.sh, with stand-ins for what only root can do and for the network."""

    # As GitHub's own page of that release has them.
    VERSION, SUM = "2.339.0", "f0838d46be1acab720e7d01fdb60ff7b3b5b6c763c3de9d045aadfcbbb4a1599"

    def run_it(self, place, sends="the runner", user=False, apt_fails=False):
        programs = pathlib.Path(tempfile.mkdtemp(dir=place))
        did = place / "did"
        did.write_text("")
        note = f"echo \"$(basename $0) $*\" >> '{did}'"
        stand_in(programs, "dpkg", "[ \"$*\" = --print-architecture ] && echo amd64")
        stand_in(programs, "id", f"exit {int(not user)}")
        stand_in(programs, "useradd", note)
        stand_in(programs, "apt-get", f"{note}; echo \"by $GNUTLS_SYSTEM_PRIORITY_FILE\" >> '{did}'; exit {100 * apt_fails}")
        stand_in(programs, "install", f"{note}; mkdir -p \"${{@: -1}}\"")
        stand_in(programs, "curl", f"{note}; while [ \"$1\" != -o ]; do shift; done; echo '{sends}' > \"$2\"")
        # The one file that is right is the one that says so.
        stand_in(programs, "sha256sum", "read -r sum file; [ \"$*\" = '--check --status' ] && [ \"$sum\" = \"$SUM\" ] && [ \"$(cat \"$file\")\" = 'the runner' ]")
        stand_in(programs, "runuser", f"{note}; [ \"$1 $2 $3\" = '-u releases --' ] && shift 3 && \"$@\"")
        stand_in(programs, "tar", "[ \"$(cat \"$2\")\" = 'the runner' ] || exit 2; while [ \"$1\" != -C ]; do shift; done; echo it > \"$2/unpacked\"")
        stand_in(programs, "systemctl", note)
        done = subprocess.run(
            ["bash", str(FILES / "set-up-runner.sh"), str(place / "releases"), str(place / "cache"), str(place / "there")],
            env={"PATH": f"{programs}:/usr/bin:/bin", "SUM": self.SUM}, capture_output=True, text=True, timeout=30)
        return done.returncode, did.read_text().splitlines(), done.stdout + done.stderr

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.place = pathlib.Path(folder.name)
        self.unpacked = self.place / "releases" / "unpacked"

    def test_a_new_machine_gets_it_unpacked_for_its_own_user(self):
        code, did, said = self.run_it(self.place)
        self.assertEqual(code, 0, said)
        self.assertTrue(self.unpacked.exists())
        [unpacked] = [d for d in did if d.startswith("runuser -u releases -- tar ")]
        self.assertIn(" --no-overwrite-dir ", unpacked, "the archive holds the folder too, which stays root's and closed")
        self.assertEqual(did[-1], "systemctl enable way-in-runner.service")

    def test_it_comes_from_github_over_tls_13_by_its_version(self):
        _, did, _ = self.run_it(self.place)
        [fetched] = [d for d in did if d.startswith("curl ")]
        address = f"https://github.com/actions/runner/releases/download/v{self.VERSION}/actions-runner-linux-x64-{self.VERSION}.tar.gz"
        for words in (" --proto =https ", " --tlsv1.3 ", " -fsSL ", f" {address}"):
            self.assertIn(words, fetched)

    def test_a_file_with_another_sum_is_never_unpacked(self):
        code, did, said = self.run_it(self.place, sends="something else")
        self.assertNotEqual(code, 0)
        self.assertIn("isn't the one", said)
        self.assertFalse(self.unpacked.exists())
        self.assertFalse([d for d in did if d.startswith("runuser")], did)

    def test_a_second_run_leaves_the_runner_as_it_is(self):
        """It may have brought itself up to date since, and be signed up."""
        self.run_it(self.place)
        self.unpacked.write_text("a later version")
        code, did, said = self.run_it(self.place, user=True)
        self.assertEqual(code, 0, said)
        self.assertEqual(self.unpacked.read_text(), "a later version")
        self.assertFalse([d for d in did if d.startswith(("curl", "useradd", "runuser"))], did)

    def test_one_that_broke_off_is_done_again(self):
        self.assertNotEqual(self.run_it(self.place, apt_fails=True)[0], 0)
        self.assertNotEqual(self.run_it(self.place, sends="half of it", user=True)[0], 0)
        code, _, said = self.run_it(self.place, user=True)
        self.assertEqual(code, 0, said)
        self.assertTrue(self.unpacked.exists())

    def test_its_user_can_neither_sign_in_nor_become_somebody(self):
        _, did, _ = self.run_it(self.place)
        [user] = [d for d in did if d.startswith("useradd ")]
        for words in (" --system ", " --no-create-home ", " --shell /usr/sbin/nologin "):
            self.assertIn(words, user)
        self.assertNotIn("--groups", user)
        self.assertNotIn("sudo", "".join(did))

    def test_the_folder_is_roots_and_nobody_removes_anothers_file_there(self):
        """The runner has to be able to bring itself up to date, and it can't touch root's two
        files. Nobody else sees what a job has in there: Azure's sign-in is part of it."""
        _, did, _ = self.run_it(self.place)
        self.assertIn(f"install -d -m 1770 -o root -g releases {self.place}/releases", did)

    def test_its_programs_come_from_signed_lists_over_tls_13(self):
        _, did, _ = self.run_it(self.place)
        i = next(i for i, d in enumerate(did) if d.startswith("apt-get "))
        for name in ("azure-cli", "git", "unzip", "libicu74"):
            self.assertIn(f" {name}", did[i])
        self.assertEqual(did[i + 1], "by /opt/way-in/gnutls.conf")


class SigningUp(unittest.TestCase):
    """register-runner: what the founder says on the machine, once for each."""

    TOKEN = "ATOKENOFGITHUBSTHATNOBODYELSESHOULDREAD"

    def run_it(self, types=TOKEN + "\n", root=True, refuses=False, on_a_terminal=False):
        with tempfile.TemporaryDirectory() as folder:
            place = pathlib.Path(folder)
            (place / "releases").mkdir()
            for name in (".runner", ".credentials", ".credentials_rsaparams", ".env"):
                (place / "releases" / name).write_text("of before")
            did = place / "did"
            did.touch()

            note = f"echo \"$(basename $0) $*\" >> '{did}'"
            stand_in(place, "id", f"echo {0 if root else 1000}")
            stand_in(place, "chown", note)
            stand_in(place, "systemctl", note)
            stand_in(place, "runuser", f"{note}; echo \"with $ACTIONS_RUNNER_INPUT_TOKEN in $PWD, still there: $(ls -A | xargs)\" >> '{did}'; [ -d \"$HOME\" ] || exit 3; echo \"$HOME\" > '{place}/home'; exit {int(refuses)}")
            text = (FILES / "register-runner.sh.tftpl").read_text()
            for name, value in (("repository", "somebody/something"), ("machine", "katachi-practice-way-in"), ("label", "katachi-practice")):
                self.assertIn(f"${{{name}}}", text)
                text = text.replace(f"${{{name}}}", value)
            (place / "script").write_text(text.replace("$${", "${"))
            runs = self.typed if on_a_terminal else self.sent
            code, said = runs(types, ["bash", str(place / "script"), str(place / "releases")],
                              {"PATH": f"{place}:/usr/bin:/bin", "HOME": "/nonexistent", "TMPDIR": folder})
            left = {f.name for f in (place / "releases").iterdir()}
            if (place / "home").exists():
                self.assertFalse(pathlib.Path((place / "home").read_text().strip()).exists(), "the home it signed up from is gone")
            return code, did.read_text().splitlines(), said, left, place / "releases"

    def sent(self, types, words, env):
        done = subprocess.run(words, input=types, capture_output=True, text=True, timeout=30, env=env)
        return done.returncode, done.stdout + done.stderr

    def typed(self, types, words, env):
        """As a person does: a word after it was asked for, on a terminal, which shows what is typed unless it is told not to."""
        screen, keys = pty.openpty()
        with subprocess.Popen(words, stdin=keys, stdout=keys, stderr=keys, env=env, start_new_session=True) as process:
            said, ends = b"", time.monotonic() + 20
            while process.poll() is None and time.monotonic() < ends:
                if select.select([screen], [], [], 0.05)[0]:
                    said += os.read(screen, 65536)
                elif types and said.endswith(b"The token: "):
                    quiet = time.monotonic() + 1        # it asks first, and then the terminal goes quiet
                    while termios.tcgetattr(keys)[3] & termios.ECHO and time.monotonic() < quiet:
                        time.sleep(0.01)
                    os.write(screen, types.encode())
                    types = ""
            process.kill()
            while select.select([screen], [], [], 0.05)[0] and (last := os.read(screen, 65536)):
                said += last
        os.close(keys)
        os.close(screen)
        return process.returncode, said.decode()

    def test_it_signs_up_and_starts(self):
        code, did, said, left, folder = self.run_it()
        self.assertEqual(code, 0, said)
        self.assertEqual(did[0], "systemctl stop way-in-runner.service", "one that runs would take a job meanwhile")
        self.assertEqual(did[-1], "systemctl start way-in-runner.service")
        [configured] = [d for d in did if d.startswith("runuser ")]
        self.assertEqual(configured, (
            "runuser -u releases -- ./bin/Runner.Listener configure --unattended --url https://github.com/somebody/something"
            " --name katachi-practice-way-in --labels katachi-practice --no-default-labels --replace"))
        self.assertIn(f"with {self.TOKEN} in {folder}, still there: .env", did, "GitHub's runner signs up only where nothing of an earlier one is")

    def test_the_token_is_neither_shown_nor_on_a_command_line(self):
        """Everybody on the machine can read a command line."""
        code, did, said, _, _ = self.run_it(on_a_terminal=True)
        self.assertEqual(code, 0, said)
        self.assertIn("The token: ", said)
        self.assertNotIn(self.TOKEN, said)
        self.assertEqual(len([d for d in did if d.startswith(f"with {self.TOKEN} in ")]), 1, did)
        self.assertFalse([d for d in did if self.TOKEN in d and not d.startswith("with ")], did)

    def test_only_roots_word_counts(self):
        code, did, said, left, _ = self.run_it(root=False)
        self.assertNotEqual(code, 0)
        self.assertIn("sudo register-runner", said)
        self.assertEqual((did, ".runner" in left), ([], True))

    def test_nothing_typed_changes_nothing(self):
        for types in ("\n", ""):
            with self.subTest(types=types):
                code, did, said, left, _ = self.run_it(types=types)
                self.assertNotEqual(code, 0)
                self.assertIn("nothing was changed", said)
                self.assertEqual((did, ".runner" in left), ([], True))

    def test_what_github_refuses_isnt_started(self):
        code, did, said, _, _ = self.run_it(refuses=True)
        self.assertNotEqual(code, 0)
        self.assertIn("isn't signed up", said)
        self.assertNotIn("systemctl start way-in-runner.service", did)


if __name__ == "__main__":
    unittest.main()

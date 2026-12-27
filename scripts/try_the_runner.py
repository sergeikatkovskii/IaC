"""Asks GitHub's runner on the small machine everything it promises, on this computer (tcm KAT-688
T-005, Gate 3).

    python3 scripts/try_the_runner.py                  about two minutes
    python3 scripts/try_the_runner.py --from-nothing   and everything is fetched, as on a new machine

The second way brings half a gigabyte: the programs, the runner, and a later version of the runner,
which it takes by itself.

The machine is a container that Ubuntu sets up from the very document Azure gets
(practice_machine.py). The runner on it is GitHub's own, at the version the setup names, and only
the GitHub that it asks for work is a stand-in (practice_github.py). One line for each promise, and
an exit of 1 if one of them isn't kept.
"""

import argparse
import sys
import time

from practice_github import SERVICE as GITHUB
from practice_machine import MODULE, REPOSITORY, RUNNER, Machine, image, until
from try_the_machine import BROKEN, expect, promise

TOKEN = "APRACTICETOKENTHATGITHUBNEVERMADE"
SERVICE = "way-in-runner.service"

# A later version than the setup's, as GitHub's page of that release has it.
LATER = "2.339.1"
LATER_SUMS = {
    "x64": "54f810059f43463d2caf9d57fec2fc04fab8f57fd207c6d77be57ff7f07ba11f",
    "arm64": "e281e58381a03c67a5f4387b0323ac57c879e24872a46e14570b1ef0690f49d0",
}

# What a step of a job begins with: it can tell GitHub's stand-in something.
SAYS = f'says() {{ curl -sS --data-binary "$*" {GITHUB}practice/says; }}\n'


def give(machine, *steps, workflow="deploy.yml@refs/heads/any/branch", event="workflow_dispatch"):
    """A job for the runner. A step is a script, or a script and an `if`."""
    steps = [step if isinstance(step, dict) else {"run": step} for step in steps]
    return machine.ask_github("job", {
        "workflow_ref": f"{REPOSITORY}/.github/workflows/{workflow}", "event_name": event,
        "steps": [{**step, "run": SAYS + step["run"]} for step in steps]})["job"]


def end_of(machine, job, seconds=60):
    """What the runner told GitHub at its end."""
    until(lambda: machine.ask_github("ended", {"job": job})["ended"], "the end of a job", seconds)
    return machine.ask_github("ended", {"job": job})["ended"][-1]


def said(machine):
    return machine.ask_github()["said"]


def shows(machine, *properties, unit=SERVICE):
    seen = machine.run("systemctl", "show", *(f"--property={p}" for p in properties), unit).stdout.splitlines()
    seen = dict(line.split("=", 1) for line in seen)
    return [seen[p] for p in properties]


def its_words(machine, unit=SERVICE, lines=60):
    return machine.run("journalctl", "--no-pager", "-o", "cat", "-n", str(lines), "-u", unit).stdout


def went_well(ended):
    return ended["conclusion"] in (0, "succeeded")


# ── it is there, and signs up ───────────────────────────────────────────────────

def it_is_there(machine, from_nothing):
    if from_nothing:
        machine.run("sh", "-c", "apt-get clean && rm -r /var/cache/way-in")

    with promise("The setup brings GitHub's runner and the programs of a release, for a user without rights") as more:
        done = machine.set_up()
        expect(done.returncode == 0, done.stdout + done.stderr)
        seen = machine.run("runuser", "-u", "releases", "--", "/opt/releases/bin/Runner.Listener", "--version").stdout.strip()
        expect(seen == RUNNER, seen)
        for program in (["az", "version"], ["git", "--version"], ["unzip", "-v"], ["python3", "--version"], ["openssl", "version"]):
            machine.run(*program)
        seen = machine.run("stat", "-c", "%n %U:%G %a", "/opt/releases", "/opt/releases/.env", "/opt/releases/.path", "/opt/releases/bin").stdout.split("\n")
        expect(seen[:3] == ["/opt/releases root:releases 1770", "/opt/releases/.env root:root 644", "/opt/releases/.path root:root 644"]
               and seen[3].startswith("/opt/releases/bin releases:releases"), seen)
        seen = machine.run("getent", "passwd", "releases").stdout.strip().split(":")
        expect(seen[5:] == ["/run/way-in-runner", "/usr/sbin/nologin"], seen)
        expect(machine.run("id", "-Gn", "releases").stdout.strip() == "releases", "more groups than its own")
        more(machine.run("sh", "-c", "du -sh /opt/releases /opt/az | cut -f1 | xargs").stdout.strip())

    with promise("The address it comes from answers over TLS 1.3, through the machine's own rules"):
        script = (MODULE / "files" / "set-up-runner.sh").read_text()
        expect('"https://github.com/actions/runner/releases/download/v$version/${file##*/}"' in script, "another address in the setup")
        address = f"https://github.com/actions/runner/releases/download/v{RUNNER}/actions-runner-linux-x64-{RUNNER}.tar.gz"
        seen = machine.run("curl", "--proto", "=https", "--tlsv1.3", "-fsSL", "-r", "0-1", "-o", "/dev/null", "-w", "%{http_code}", address, check=False)
        expect(seen.stdout == "206", (seen.stdout, seen.stderr))

    with promise("Until it is signed up it doesn't start, and nothing calls that a failure"):
        machine.run("systemctl", "start", SERVICE)
        expect(shows(machine, "ActiveState", "ConditionResult", "UnitFileState") == ["inactive", "no", "enabled"], its_words(machine))


def it_signs_up(machine):
    with promise("A token that GitHub doesn't know signs nothing up, and says so"):
        done = machine.run("register-runner", check=False, text="ANOTHERTOKEN\n")
        expect(done.returncode == 1 and "isn't signed up" in done.stderr, done.stdout + done.stderr)
        expect(machine.run("test", "-e", "/opt/releases/.runner", check=False).returncode == 1, "a registration")
        expect(shows(machine, "ActiveState") == ["inactive"], its_words(machine))

    with promise("`sudo register-runner` signs it up under its own name, for its one label") as more:
        done = machine.run("register-runner", check=False, text=f"{TOKEN}\n")
        expect(done.returncode == 0, done.stdout + done.stderr)
        until(lambda: machine.ask_github()["sessions"], "the runner asks for work")
        seen = machine.ask_github()
        [runner] = seen["runners"]
        labels = [label.get("name", label) if isinstance(label, dict) else label for label in runner["labels"]]
        expect((runner["name"], labels, runner["version"]) == ("katachi-practice-way-in", ["katachi-practice"], RUNNER), runner)
        expect(not runner.get("ephemeral") and not runner.get("updates_disabled"), runner)
        expect(not seen["unknown"], seen["unknown"])
        more(f"after {done.stdout.count(chr(10))} lines")

    with promise("The token is in no file, in no journal and on no command line"):
        found = machine.run("sh", "-c", f"grep -rsl {TOKEN} /opt /etc /run /tmp /var /root /home; journalctl --no-pager -o cat | grep -c {TOKEN}", check=False).stdout.split()
        # The stand-in was started with it, and systemd keeps what it starts.
        expect(not [f for f in found if not f.startswith(("/run/systemd/transient/practice-github", "/var/log/journal", "/run/log/journal"))
                    and f != "0" and not f.isdigit()], found)


# ── a job ───────────────────────────────────────────────────────────────────────

# One line for each thing it finds: a word, and what it saw.
LOOKS = """\
says "who $(id -un) $(id -Gn)"
says "home $HOME $(stat -c '%U %a' "$HOME") $(findmnt -no FSTYPE -T "$HOME")"
says "path $PATH"
says "told $(env | grep -o '^ACTIONS_RUNNER[A-Z_]*' | sort | xargs)"
says "sudo $(sudo -n true 2>&1 | head -1)"
says "etc $(touch /etc/x 2>&1; touch /opt/way-in/x 2>&1)"
says "env $(echo x 2>&1 >> /opt/releases/.env; rm -f /opt/releases/.env 2>&1; mv /opt/releases/.env /opt/releases/other 2>&1; ln -sf /tmp/x /opt/releases/.path 2>&1)"
says "azures $(curl -s --max-time 3 -H Metadata:true 'http://169.254.169.254/metadata/identity/oauth2/token?resource=https%3A%2F%2Fmanagement.azure.com%2F'; echo "ended with $?")"
says "keeps $(loginctl enable-linger 2>&1; systemctl stop ssh.service 2>&1; systemd-run --user true 2>&1)"
says "others $(ls /home /root /run/way-in-bastion 2>&1 | xargs)"
says "programs $(az version --query '"azure-cli"' -o tsv 2>&1 | tail -1) $(git --version) $(python3 --version)"
"""

# Everywhere a job can write, and a program that means to stay.
LEAVES = """\
for place in "$HOME" /tmp /var/tmp /dev/shm "$RUNNER_TEMP" "$GITHUB_WORKSPACE" "$RUNNER_TOOL_CACHE" "$RUNNER_WORKSPACE" /opt/releases/_work; do
  mkdir -p "$place" && echo mine > "$place/left-behind" && says "left $place"
done
python3 -c 'import ctypes; print(ctypes.CDLL(None).shmget(4711, 4096, 0o1666))' > /dev/null
setsid nohup sleep 4711 > /dev/null 2>&1 &
( setsid nohup bash -c 'exec -a hidden sleep 4712' > /dev/null 2>&1 & )
"""

FINDS = """\
says "found $(find "$HOME" /tmp /var/tmp /dev/shm /opt/releases -name left-behind 2>/dev/null | xargs)"
says "runs $(pgrep -af 'sleep 471[12]' | grep -v pgrep | xargs)"
says "shared $(ipcs -m | grep -c 0x00001267)"
"""


def a_job_runs(machine):
    with promise("A named workflow's job runs, as a user that can neither become root nor change what root wrote") as more:
        ended = end_of(machine, give(machine, LOOKS))
        seen = said(machine)
        expect(went_well(ended), (ended, seen, its_words(machine)))
        saw = dict(line.split(" ", 1) for line in seen)
        expect(saw["who"] == "releases releases", saw["who"])
        expect(saw["home"] == "/run/way-in-runner releases 700 tmpfs", saw["home"])
        expect(saw["path"] == "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin", saw["path"])
        expect("no new privileges" in saw["sudo"], saw["sudo"])
        expect(saw["etc"].count("Read-only file system") == 2, saw["etc"])
        for path in (".env", ".path"):
            kept = machine.run("cat", f"/opt/releases/{path}").stdout
            expect(kept == machine.gets["files"][f"/opt/releases/{path}"]["text"], (path, kept, saw["env"]))
        expect(machine.run("stat", "-c", "%U %a %F", "/opt/releases/.env", "/opt/releases/.path").stdout == "root 644 regular file\n" * 2, saw["env"])
        more(saw["programs"])

    with promise("It can't ask for the machine's own sign-in, which root there can") as more:
        address = "http://169.254.169.254/metadata/identity/oauth2/token?resource=https%3A%2F%2Fmanagement.azure.com%2F"
        roots = machine.run("curl", "-s", "--max-time", "3", "-H", "Metadata:true", address).stdout
        expect("access_token" in roots, roots)
        expect("access_token" not in saw["azures"] and saw["azures"].startswith("ended with ") and not saw["azures"].endswith(" 0"), saw["azures"])
        # The same question from the same place, without the unit's line about addresses.
        machine.run("systemctl", "set-property", "--runtime", SERVICE, "IPAddressDeny=")
        said(machine)
        expect(went_well(end_of(machine, give(machine, f'says "$(curl -s --max-time 3 -H Metadata:true \'{address}\')"'))), "the job ended badly")
        control = said(machine)
        machine.run("systemctl", "revert", SERVICE)
        expect("access_token" in control[0], control)
        more("without its unit's line it gets one")

    with promise("It can't have systemd keep or stop something"):
        expect(machine.run("systemctl", "is-active", "ssh.service", check=False).stdout.strip() == "active", saw["keeps"])
        expect(not machine.run("sh", "-c", "ls /var/lib/systemd/linger 2>/dev/null").stdout, saw["keeps"])

    with promise("Nothing of it outlives it: no program, no folder, no file and no shared memory") as more:
        expect(went_well(end_of(machine, give(machine, LEAVES))), "the job ended badly")
        left = [line for line in said(machine) if line.startswith("left ")]
        expect(len(left) == 9, left)
        started = len(machine.ask_github()["sessions"])
        until(lambda: len(machine.ask_github()["sessions"]) > started, "the runner's next start")
        expect(machine.run("pgrep", "-af", "sleep 471|hidden", check=False).stdout == "", "a program of it runs")
        found = machine.run("sh", "-c", "find / -xdev -name left-behind 2>/dev/null; find /run /tmp /dev/shm -name left-behind 2>/dev/null", check=False).stdout
        expect(not found, found)
        expect(machine.run("sh", "-c", "ipcs -m | grep -c 0x00001267", check=False).stdout.strip() == "0", "shared memory")
        ended = end_of(machine, give(machine, FINDS))
        expect(went_well(ended), ended)
        expect(said(machine) == ["found ", "runs ", "shared 0"], said(machine))
        more(f"{len(left)} places looked at")


def who_may(machine):
    with promise("A job of another workflow ends before its first step, and a step that runs `always` doesn't either") as more:
        job = give(machine, 'says "a step ran"', {"run": 'says "a step ran whatever happened"', "if": "always()"}, workflow="test.yml@refs/heads/main")
        ended = end_of(machine, job)
        expect(said(machine) == [], "a step of it ran")
        expect(not went_well(ended), ended)
        words = str(ended.get("annotations"))
        expect("This machine takes no such job" in words and "deploy.yml" in words, ended)
        noted = machine.run("journalctl", "--no-pager", "-o", "cat", "-t", "may-run").stdout.splitlines()
        expect(len(noted) == 1 and "test.yml@refs/heads/main" in noted[0], noted)
        more("GitHub's page says why")

    with promise("So does one that nobody pressed, and one from a branch that its line doesn't name"):
        for given in ({"event": "push"}, {"workflow": "first-boot.yml@refs/heads/other"}):
            ended = end_of(machine, give(machine, {"run": 'says "a step ran"', "if": "always()"}, **given))
            expect(not went_well(ended) and said(machine) == [], (given, ended))

    with promise("And the next one that is named runs"):
        ended = end_of(machine, give(machine, 'says "here"', workflow="first-boot.yml@refs/heads/main"))
        expect(went_well(ended) and said(machine) == ["here"], ended)


def memory(machine):
    with promise("A step that wants more memory than there is fails by itself, and the job goes on") as more:
        # Less than there is, so that this computer doesn't have to be full for it.
        machine.run("systemctl", "set-property", "--runtime", SERVICE, "MemoryMax=600M", "MemorySwapMax=0")
        ended = end_of(machine, give(
            machine, "python3 -c \"x = bytearray(900 * 1024 * 1024)\"", {"run": 'says "went on"', "if": "always()"}), seconds=90)
        expect(said(machine) == ["went on"], (ended, its_words(machine)))
        expect(not went_well(ended), ended)
        machine.run("systemctl", "revert", SERVICE)
        more("as a release has to, to go back")


# ── its machine's updates ───────────────────────────────────────────────────────

def updates(machine):
    waits = 'says "it runs"; for i in $(seq 200); do [ -e /opt/releases/_work/go ] && break; sleep 0.1; done; says "it ended"'

    with promise("The machine's update waits for a job"):
        job = give(machine, waits)
        until(lambda: "it runs" in said(machine), "a job")
        done = machine.run("/opt/way-in/update.sh", check=False)
        expect(done.returncode == 75, (done.returncode, done.stdout, done.stderr))
        machine.run("touch", "/opt/releases/_work/go")
        expect(went_well(end_of(machine, job)), "the job ended badly")

    with promise("A job waits for the machine's update, and isn't ended by it") as more:
        said(machine)
        # An update that takes as long as this says: apt is another program for a moment.
        machine.put("/usr/local/bin/apt-get", "#!/bin/sh\ntouch /run/practice-updates; while [ -e /run/practice-updates ]; do sleep 0.1; done\n", mode=0o755)
        machine.run("systemctl", "start", "--no-block", "way-in-update.service")
        until(lambda: machine.run("test", "-e", "/run/practice-updates", check=False).returncode == 0, "the update")
        job = give(machine, 'says "it runs"')
        until(lambda: machine.run("pgrep", "-x", "Runner.Worker", check=False).returncode == 0, "the runner takes the job")
        time.sleep(4)
        expect(said(machine) == [], "it ran in the middle of the update")
        before = shows(machine, "MainPID")
        machine.run("rm", "/run/practice-updates")
        expect(went_well(end_of(machine, job)) and said(machine) == ["it runs"], its_words(machine))
        until(lambda: shows(machine, "ActiveState", unit="way-in-update.service") == ["inactive"], "the end of the update")
        expect(shows(machine, "Result", unit="way-in-update.service") == ["success"], its_words(machine, "way-in-update.service"))
        more(f"its service was {before[0]} all along")

    with promise("After an update a runner without a job starts anew"):
        machine.run("rm", "-f", "/usr/local/bin/apt-get")
        until(lambda: shows(machine, "ActiveState", "SubState") == ["active", "running"], "the runner")
        before = shows(machine, "MainPID", "NRestarts")
        machine.run("systemctl", "start", "way-in-update.service")
        until(lambda: shows(machine, "ActiveState", "SubState") == ["active", "running"], "the runner")
        expect(shows(machine, "MainPID") != before[:1], before)

    with promise("needrestart, which runs with each update, would leave it alone"):
        seen = machine.run("perl", "-e", 'our %nrconf; do "/etc/needrestart/needrestart.conf"; for my $re (keys %{$nrconf{override_rc}}) {'
                           ' print "$nrconf{override_rc}{$re}\\n" if "way-in-runner.service" =~ /$re/ }').stdout.split()
        expect(seen == ["0"], seen)


def later_version(machine):
    with promise(f"It brings itself up to date, and what is root's stays: {RUNNER} becomes {LATER}") as more:
        kind = "arm64" if machine.run("uname", "-m").stdout.strip() == "aarch64" else "x64"
        machine.ask_github("update", {
            "target_version": LATER, "os": f"linux-{kind}", "sha256_checksum": LATER_SUMS[kind],
            "download_url": f"https://github.com/actions/runner/releases/download/v{LATER}/actions-runner-linux-{kind}-{LATER}.tar.gz"})
        until(lambda: LATER in str(machine.ask_github()["sessions"][-1]["version"]), "the later version asks for work", 240)
        seen = machine.run("readlink", "/opt/releases/bin").stdout.strip()
        expect(seen == f"/opt/releases/bin.{LATER}", seen)
        for path in (".env", ".path"):
            expect(machine.run("cat", f"/opt/releases/{path}").stdout == machine.gets["files"][f"/opt/releases/{path}"]["text"], path)
        ended = end_of(machine, give(machine, 'says "after it"'))
        expect(went_well(ended) and said(machine) == ["after it"], ended)
        ended = end_of(machine, give(machine, {"run": 'says "a step ran"', "if": "always()"}, workflow="test.yml@refs/heads/main"))
        expect(not went_well(ended) and said(machine) == [], ended)
        more("and asks about each job as before")

    with promise("A second setup of the machine never puts the older one back"):
        done = machine.set_up()
        expect(done.returncode == 0, done.stdout + done.stderr)
        seen = machine.run("runuser", "-u", "releases", "--", "/opt/releases/bin/Runner.Listener", "--version").stdout.strip()
        expect(seen == LATER, seen)


def a_restart(machine):
    with promise("After a restart of the machine it asks for work again, by itself"):
        machine.run("systemctl", "reboot", check=False)
        until(lambda: not machine.awake(), "the end of the machine", 60)
        machine.wake()
        machine.azure_answers()
        machine.github(TOKEN)
        # The stand-in has forgotten everything, and GitHub wouldn't: the runner signs in as before.
        until(lambda: machine.ask_github()["sessions"], "the runner asks for work", 60)
        ended = end_of(machine, give(machine, 'says "here"'))
        expect(went_well(ended) and said(machine) == ["here"], ended)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--from-nothing", action="store_true", help="fetch the programs, the runner and a later version of it")
    given = parser.parse_args()
    image()
    started = time.monotonic()
    with Machine() as machine:
        it_is_there(machine, given.from_nothing)
        machine.azure()
        machine.github(TOKEN)
        it_signs_up(machine)
        for part in [] if BROKEN else [a_job_runs, who_may, updates, memory, *([later_version] if given.from_nothing else []), a_restart]:
            part(machine)
    print(f"{'Everything it promises is kept' if not BROKEN else f'{len(BROKEN)} promises are broken'}, in {time.monotonic() - started:.0f} s.")
    sys.exit(bool(BROKEN))


if __name__ == "__main__":
    main()

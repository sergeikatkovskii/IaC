"""Asks the small machine everything it promises, on this computer (tcm KAT-688 T-002, Gate 3).

    python3 scripts/try_the_machine.py --no-waiting   about a minute
    python3 scripts/try_the_machine.py                about five: two promises are about time

The machine is a container that Ubuntu sets up from the very document Azure gets
(practice_machine.py). One line for each promise, and an exit of 1 if one of them isn't kept.
Whatever the machine has to refuse is tried a second time without its sign-in file, and gets
through then: so it was the file that refused, and not a mistake in the trying.
"""

import argparse
import concurrent.futures
import contextlib
import json
import os
import pathlib
import socket
import subprocess
import sys
import threading
import time

from practice_machine import UBUNTU_AMD64, Machine, docker, for_this_processor, from_terraform, image, until

FOUNDER = "founder@katachi.test"
SOMEBODY = "somebody@katachi.test"
STAGINGS_GATEWAY = "10.40.9.84"
SIGN_IN_FILE = "/etc/ssh/sshd_config.d/10-way-in.conf"

# What answers on the machine, each with its name: the control address, another port there, another
# address, staging's gateway on both of its ports, and a socket. And a web server that is behind on
# TLS on purpose, for the machine to refuse.
LISTENERS = """\
import http.server, os, socket, socketserver, ssl, threading
def answer(s, name):
    while True:
        c, _ = s.accept()
        c.sendall(name.encode()); c.close()
places = [("127.0.0.2", 443, "the control address"), ("127.0.0.2", 8443, "another port"), ("127.0.0.4", 443, "another address"),
          ("10.40.9.84", 443, "the gateway"), ("10.40.9.84", 80, "plain HTTP")]
for host, port, name in places:
    threading.Thread(target=answer, args=(socket.create_server((host, port)), name)).start()
s = socket.socket(socket.AF_UNIX); s.bind("/run/practice.sock"); os.chmod("/run/practice.sock", 0o666); s.listen()
threading.Thread(target=answer, args=(s, "a socket")).start()
class Old(http.server.BaseHTTPRequestHandler):
    def do_GET(self): self.send_error(404)
class Server(http.server.ThreadingHTTPServer):
    server_bind = socketserver.TCPServer.server_bind
tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); tls.maximum_version = ssl.TLSVersion.TLSv1_2
tls.load_cert_chain("/opt/practice/server.pem")
old = Server(("127.0.0.5", 443), Old); old.socket = tls.wrap_socket(old.socket, server_side=True)
old.serve_forever()
"""

TALKING = threading.Lock()
BROKEN = []


@contextlib.contextmanager
def promise(words):
    """One line. What is raised inside says what was seen instead."""
    started, more = time.monotonic(), []
    try:
        yield more.append
    except Exception as error:  # the next promise is asked all the same
        BROKEN.append(words)
        line = f"NO  {words}\n      {str(error).strip()[-1500:]}"
    else:
        line = f"ok  {words}" + "".join(f" ({m})" for m in more)
    with TALKING:
        print(f"{line}  {time.monotonic() - started:.1f}s", flush=True)


def expect(true, seen=""):
    if not true:
        raise AssertionError(f"seen: {seen}")


# ── its making ──────────────────────────────────────────────────────────────────

def it_is_made(machine):
    with promise("Ubuntu takes the document as it is, and finds nothing wrong"):
        machine.put("/opt/practice/document", machine.gets["document"])
        machine.run("cloud-init", "schema", "--config-file", "/opt/practice/document")
        status = json.loads(machine.run("cloud-init", "status", "--wait", "--format", "json").stdout)
        expect(status["status"] == "done" and not status["errors"] and not status["recoverable_errors"], status)

    with promise("Every file is root's, with its mode, and says what the module says") as more:
        files = machine.gets["files"]
        stats = machine.run("stat", "-c", "%n %U:%G %04a", *files).stdout.splitlines()
        expect(sorted(stats) == sorted(f"{path} root:root {f['mode']}" for path, f in files.items()), stats)
        for path, f in files.items():
            expect(machine.run("cat", path).stdout == for_this_processor(f["text"]), path)
        more(f"{len(files)} files")

    with promise("Its setup ends well, with port 80 closed, and doesn't restart it even in the hours when it could") as more:
        closed = machine.run("curl", "-sS", "--max-time", "5", "http://ports.ubuntu.com/", check=False)
        expect(closed.returncode == 7, closed)
        machine.put("/usr/local/bin/date", '#!/bin/sh\n[ "$*" = "-u +%-H" ] && echo 9 || exec /usr/bin/date "$@"\n', mode=0o755)
        machine.put("/run/reboot-required", "")
        done = machine.set_up()
        expect(done.returncode == 0, done.stdout + done.stderr)
        expect(machine.awake() and machine.run("systemctl", "is-system-running", check=False).stdout.strip() == "running", "not running")
        machine.run("rm", "/run/reboot-required")
        lists = machine.run("sh", "-c", "ls /var/lib/apt/lists | grep -c Packages").stdout.strip()
        more(f"{lists} package lists")

    with promise("systemd finds nothing wrong in its units"):
        units = [path for path in machine.gets["files"] if path.startswith("/etc/systemd/")]
        done = machine.run("systemd-analyze", "verify", *units, check=False)
        expect(done.returncode == 0 and "way-in" not in done.stdout + done.stderr, done.stdout + done.stderr)

    with promise("Its own timers stand, and Ubuntu's take nothing by themselves"):
        for timer, active in (("way-in-bastion", "active"), ("way-in-update", "active"), ("way-in-update-at-start", "inactive")):
            seen = machine.run("systemctl", "show", "-p", "UnitFileState", "-p", "ActiveState", f"{timer}.timer").stdout.split()
            expect(sorted(seen) == [f"ActiveState={active}", "UnitFileState=enabled"], (timer, seen))
        seen = machine.run("sh", "-c", 'eval "$(apt-config shell wanted APT::Periodic::Enable)"; echo "$wanted"').stdout.strip()
        expect(seen == "0", seen)

    with promise("Its update brings Microsoft's packages too, and our sign-in file outlives that") as more:
        machine.microsofts_sign_in()
        version = lambda: machine.run("dpkg-query", "-W", "-f", "${Version}", "aadsshlogin").stdout  # noqa: E731
        before = version()
        machine.run("/opt/way-in/update.sh", "/no-restart")
        newest = machine.run("sh", "-c", "apt-cache madison aadsshlogin | awk 'NR == 1 { print $3 }'").stdout.strip()
        expect(before != newest == version(), (before, version(), newest))
        seen = machine.run("cat", SIGN_IN_FILE).stdout
        expect(seen == machine.gets["files"][SIGN_IN_FILE]["text"], seen)
        more(f"{before} became {newest}")


# ── who gets in, and where that leads ───────────────────────────────────────────

def what_sshd_says(machine):
    with promise("Every line of the sign-in file counts, for the person Microsoft lets in too") as more:
        machine.run("sshd", "-t")
        text = machine.gets["files"][SIGN_IN_FILE]["text"]
        lines = [line.split(None, 1) for line in text.splitlines() if line and not line.startswith("#")]
        for person in (FOUNDER, "local", "root"):
            seen = machine.run("sshd", "-T", "-C", f"user={person},host=x,addr=10.40.9.5").stdout.splitlines()
            missing = [line for line in lines if f"{line[0].lower()} {line[1]}" not in seen]
            expect(not missing, (person, missing))
        more(f"{len(lines)} lines")


def attempts(machine, agent):
    """What somebody may try, as (words, what they do, what they see if it works, gets through)."""
    folder = machine.folder
    local = folder / "local"
    ask = {**os.environ, "SSH_ASKPASS": str(folder / "password.sh"), "SSH_ASKPASS_REQUIRE": "force"}
    other_authority = machine.certificate(FOUNDER, authority="another")
    others_name = machine.certificate(SOMEBODY, named=FOUNDER)

    def says(*words, person=FOUNDER, key=None, env=None):
        command = machine.ssh(person, *words, key=key)
        if "-W" not in words:
            command.append('echo "in, agent: $SSH_AUTH_SOCK"')
        return lambda: subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=40, env=env).stdout

    def through(target):
        """A connection from this computer's own port, through the machine."""
        def run():
            with socket.create_server(("127.0.0.1", 0)) as free:
                port = free.getsockname()[1]
            with machine.connected(FOUNDER, "-L", f"127.0.0.1:{port}:{target}"):
                until(lambda: reachable(port), "a port of this computer")
                with socket.create_connection(("127.0.0.1", port), timeout=10) as there:
                    return there.recv(100).decode()
        return run

    control = machine.control_address
    return [
        ("somebody Azure names", says(), "in, ", True),
        ("the control address", says("-W", f"{control}:443"), "the control address", True),
        ("the control address, from a port here", through(f"{control}:443"), "the control address", True),
        ("the app's gateway", says("-W", f"{STAGINGS_GATEWAY}:443"), "the gateway", True),
        ("the app's gateway, from a port here", through(f"{STAGINGS_GATEWAY}:443"), "the gateway", True),
        ("the app's gateway by plain HTTP", says("-W", f"{STAGINGS_GATEWAY}:80"), "plain HTTP", False),
        ("a password", says("-o", "PreferredAuthentications=password", "-o", "BatchMode=no", person="local", env=ask), "in, ", False),
        ("a key", says(person="local", key=local), "in, ", False),
        ("root's key", says(person="root", key=local), "in, ", False),
        ("another port there", says("-W", f"{control}:8443"), "another port", False),
        ("another address", says("-W", "127.0.0.4:443"), "another address", False),
        ("the control address by its number", says("-W", "127.0.0.2:443"), "the control address", False),
        ("the machine itself", says("-W", "localhost:22"), "SSH-2.0", False),
        ("a socket of the machine", through("/run/practice.sock"), "a socket", False),
        ("a port there that leads back here", says("-o", "ExitOnForwardFailure=yes", "-R", "127.0.0.1:7777:127.0.0.1:9"), "in, ", False),
        ("this computer's keys, lent to the machine", says("-A", "-o", f"IdentityAgent={agent}"), "agent: /", False),
        # These are refused by Azure's answer, and not by our file: they never get through.
        ("somebody Azure doesn't name", says(person=SOMEBODY), "in, ", None),
        ("the founder's name, on a certificate of another authority", says(key=other_authority), "in, ", None),
        ("somebody else's name, with the founder's certificate", says(person=SOMEBODY, key=others_name), "in, ", None),
    ]


def reachable(port):
    with contextlib.suppress(OSError), socket.create_connection(("127.0.0.1", port), timeout=1):
        return True
    return False


def who_gets_in(machine):
    folder = machine.folder
    machine.let_in(FOUNDER)
    machine.run("useradd", "--create-home", "--shell", "/bin/bash", "local")
    machine.run("useradd", "--badname", "--create-home", "--shell", "/bin/bash", SOMEBODY)
    machine.run("chpasswd", text="local:the-right-password\n")
    (folder / "password.sh").write_text("#!/bin/sh\necho the-right-password\n")
    (folder / "password.sh").chmod(0o700)
    machine.new_key("local")
    machine.new_key("another")
    for home in ("/root", "/home/local"):
        machine.put(f"{home}/.ssh/authorized_keys", (folder / "local.pub").read_text(), mode=0o644)
    machine.run("ip", "address", "add", f"{STAGINGS_GATEWAY}/32", "dev", "lo")
    machine.put("/opt/practice/listeners.py", LISTENERS)
    machine.run("systemd-run", "--quiet", "--collect", "--unit=practice-listeners", "python3", "/opt/practice/listeners.py")

    what_sshd_says(machine)

    agent = subprocess.Popen(["ssh-agent", "-D", "-a", str(folder / "agent")], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        until((folder / "agent").exists, "an agent of this practice's own")
        tried = attempts(machine, folder / "agent")

        def outcome(attempt):
            _, do, mark, _ = attempt
            try:
                return mark in do()
            except (OSError, RuntimeError, subprocess.TimeoutExpired):
                return False

        def all_of_them():
            # One after another where a connection is counted, the others side by side.
            alone = [a for a in tried if "from a port" in a[0] or "a socket" in a[0]]
            seen = {a[0]: outcome(a) for a in alone}
            with concurrent.futures.ThreadPoolExecutor(4) as pool:
                rest = [a for a in tried if a not in alone]
                seen.update(zip((a[0] for a in rest), pool.map(outcome, rest)))
            return seen

        with promise("The founder gets in, to the control address and to the app; nobody and nothing else does") as more:
            seen = all_of_them()
            wrong = [words for words, _, _, through in tried if seen[words] != bool(through)]
            expect(not wrong, wrong)
            more(f"{sum(not t for *_, t in tried)} attempts refused")

        with promise("Without the sign-in file each of them gets through, so it is the file that refuses") as more:
            machine.run("sh", "-c", "mv /etc/ssh/sshd_config.d /etc/ssh/away && mkdir /etc/ssh/sshd_config.d && systemctl restart ssh")
            try:
                seen = all_of_them()
            finally:
                machine.run("sh", "-c", "rm -r /etc/ssh/sshd_config.d && mv /etc/ssh/away /etc/ssh/sshd_config.d && systemctl restart ssh")
            wrong = [words for words, _, _, through in tried if seen[words] != (through is not None)]
            expect(not wrong, wrong)
            more(f"{sum(t is False for *_, t in tried)} of them")

        # The app of production is on the internet, so there nobody has to go to it through the machine.
        with promise("With production's sign-in file a connection leads to the control address alone"):
            def signs_in_by(text):
                machine.put(SIGN_IN_FILE, text)
                machine.run("systemctl", "restart", "ssh")

            signs_in_by(from_terraform()["files"][SIGN_IN_FILE]["text"])
            try:
                seen = {a[0]: outcome(a) for a in tried if a[0] in ("the control address", "the app's gateway")}
            finally:
                signs_in_by(machine.gets["files"][SIGN_IN_FILE]["text"])
            expect(seen == {"the control address": True, "the app's gateway": False}, seen)
    finally:
        agent.terminate()
        agent.wait()


# ── its updates ─────────────────────────────────────────────────────────────────

def its_updates(machine):
    def state():
        lines = machine.run("systemctl", "show", "way-in-update.service", "-p", "SubState", "-p", "ExecMainStatus", "-p", "RestartUSec").stdout.splitlines()
        return dict(line.split("=", 1) for line in lines)

    def waits():
        machine.run("systemctl", "start", "way-in-update.service", check=False)
        seen = state()
        machine.run("systemctl", "stop", "way-in-update.service")
        machine.run("systemctl", "reset-failed", "way-in-update.service", check=False)
        expect(seen == {"SubState": "auto-restart", "ExecMainStatus": "75", "RestartUSec": "10min"}, seen)

    with promise("Its update waits ten minutes while somebody is connected, or a release runs"):
        with machine.connected(FOUNDER):
            waits()
        machine.run("sh", "-c", "cp /usr/bin/sleep /opt/practice/Runner.Worker")
        machine.run("systemd-run", "--quiet", "--collect", "--unit=practice-release", "/opt/practice/Runner.Worker", "60")
        waits()
        machine.run("systemctl", "stop", "practice-release")

    with promise("A server behind on TLS gives it nothing, and a list that doesn't come is a failure, not a remark"):
        extra = "/etc/apt/sources.list.d/practice.list"
        old, nobody = (f"deb [trusted=yes] https://{host}.katachi.test/ubuntu noble main\n" for host in ("old", "nobody"))

        def without_our_settings(line):
            machine.put(extra, line)
            return machine.run("apt-get", "-qq", "-o", "Acquire::Retries=0", "update", check=False)

        try:
            done = without_our_settings(old)
            expect("404  Not Found" in done.stderr, f"apt doesn't even reach the old one: {done.stderr}")
            done = without_our_settings(nobody)
            expect(done.returncode == 0 and "W: " in done.stderr, done)
            machine.put(extra, old + nobody)
            done = machine.run("/opt/way-in/update.sh", "/no-restart", check=False)
            expect(done.returncode != 0, done.stderr)
            why = {host: next(line for line in done.stderr.splitlines() if f"{host}.katachi.test" in line) for host in ("old", "nobody")}
            expect("tls" in why["old"].lower() or "handshake" in why["old"].lower(), why)
        finally:
            machine.run("rm", "-f", extra)


def the_exact_lists(machine):
    """The document's own hosts, which have packages for Azure's processor alone. An empty Ubuntu of
    that kind, behind this machine's closed port 80."""
    with promise("The lists of Azure's own processor come from the document's own hosts") as more:
        name = f"{machine.name}-lists"
        docker("create", "--name", name, "--platform", "linux/amd64", "--network", f"container:{machine.name}", UBUNTU_AMD64, "sleep", "300")
        try:
            sources = machine.gets["files"]["/etc/apt/sources.list.d/ubuntu.sources"]["text"]
            script = (
                "cat > /etc/apt/sources.list.d/ubuntu.sources; dpkg --print-architecture;"
                "GNUTLS_SYSTEM_PRIORITY_FILE=/opt/gnutls.conf apt-get -qq -o APT::Update::Error-Mode=any -o Acquire::https::CAInfo=/opt/authorities update"
                " && apt-get indextargets --format '$(SITE) $(RELEASE)' 'Created-By: Packages' | sort -u"
            )
            for path, there in (("/etc/ssl/certs/ca-certificates.crt", "/opt/authorities"), ("/opt/way-in/gnutls.conf", "/opt/gnutls.conf")):
                local = machine.folder / "carried"
                local.write_text(machine.run("cat", path).stdout)
                docker("cp", "-q", str(local), f"{name}:{there}")
            docker("start", name)
            done = docker("exec", "-i", name, "sh", "-ec", script, text=sources)
            expect(done.stdout.splitlines() == [
                "amd64",
                "https://azure.archive.ubuntu.com/ubuntu noble",
                "https://azure.archive.ubuntu.com/ubuntu noble-backports",
                "https://azure.archive.ubuntu.com/ubuntu noble-updates",
                "https://security.ubuntu.com/ubuntu noble-security",
            ], done.stdout)
            more("four")
        finally:
            docker("rm", "-f", name, check=False)


# ── how Bastion goes ────────────────────────────────────────────────────────────

def put_bastion(machine, condition="Succeeded", made="visit 1"):
    bastion, address = machine.gets["bastion"], machine.gets["address"]
    if machine.ask_azure("GET", address)[0] == 404:
        machine.ask_azure("PUT", address, {"tags": {"made": made}, "properties": {"provisioningState": "Succeeded"}})
    machine.ask_azure("PUT", bastion, {"tags": {"made": made}, "properties": {
        "provisioningState": condition,
        "ipConfigurations": [{"properties": {"publicIPAddress": {"id": address}}}],
    }})


def the_note(machine):
    return json.loads(machine.run("cat", "/run/way-in-bastion/state.json").stdout)


def how_bastion_goes(machine):
    bastion, address = machine.gets["bastion"], machine.gets["address"]

    def there():
        return [machine.ask_azure("GET", what)[0] for what in (bastion, address)]

    machine.run("systemctl", "stop", "way-in-bastion.timer")
    try:
        with promise("Bastion stays while somebody is connected, or Azure still makes it"):
            put_bastion(machine, "Updating")
            for _ in range(8):
                machine.looks()
            expect(there() == [200, 200], there())
            put_bastion(machine)
            with machine.connected(FOUNDER):
                for _ in range(8):
                    machine.looks()
            expect(there() == [200, 200], there())

        with promise("After ten quiet minutes it goes, its address after it, and that is all the log says"):
            since = machine.run("date", "+%F %T").stdout.strip()
            for _ in range(5):
                machine.looks()
            expect(machine.ask_azure("GET", bastion)[1]["properties"]["provisioningState"] == "Succeeded", "gone too soon")
            machine.looks()
            expect(there() == [200, 200] and machine.ask_azure("GET", bastion)[1]["properties"]["provisioningState"] == "Deleting", there())
            until(lambda: there()[0] == 404, "its removal")
            machine.looks()
            expect(there() == [404, 404], there())
            log = machine.run("journalctl", "-u", "way-in-bastion.service", "-o", "cat", "--since", since).stdout.splitlines()
            expect(log == ["Nobody has been connected for ten minutes. Azure removes Bastion.", "Its address goes too."], log)
    finally:
        machine.run("systemctl", "start", "way-in-bastion.timer")


# ── a restart ───────────────────────────────────────────────────────────────────

def a_restart(machine):
    with promise("In its hours it restarts for an update, and comes back with everything in place") as more:
        machine.put("/run/reboot-required", "")
        machine.run("systemctl", "start", "--no-block", "way-in-update.service")
        until(lambda: not machine.awake(), "its restart", 60)
        started = time.monotonic()
        machine.wake()
        done = subprocess.run(machine.ssh(FOUNDER, "-W", "localhost:22", "-o", "LogLevel=INFO"), stdin=subprocess.DEVNULL, capture_output=True, text=True)
        expect("administratively prohibited" in done.stderr, done.stderr)
        for timer in ("way-in-bastion", "way-in-update", "way-in-update-at-start"):
            expect(machine.run("systemctl", "is-active", f"{timer}.timer", check=False).stdout.strip() == "active", timer)
        expect(machine.run("ls", "/run/way-in-bastion", check=False).returncode != 0, "a note of before")
        more(f"{time.monotonic() - started:.0f} s until somebody can sign in")


# ── what takes its time ─────────────────────────────────────────────────────────

def a_mac_that_went_to_sleep():
    """Real minutes: nobody touches a clock here."""
    with Machine() as machine:
        made = False
        with promise("A second machine's setup ends well beside it"):
            done = machine.set_up()
            expect(done.returncode == 0, done.stderr)
            made = True
        if not made:
            return
        machine.microsofts_sign_in()
        machine.let_in(FOUNDER)
        machine.azure()
        docker("restart", machine.name)
        machine.wake()
        machine.azure_answers()
        put_bastion(machine)

        with machine.connected(FOUNDER) as awake, machine.connected(FOUNDER) as asleep:
            asleep.send_signal(19 if sys.platform.startswith("linux") else 17)  # SIGSTOP
            stopped = time.monotonic()

            with promise("A connection whose Mac fell asleep is gone after three minutes, and one that says nothing stays") as more:
                until(lambda: machine.connections() == 1, "its end", 400)
                more(f"{time.monotonic() - stopped:.0f} s")
                expect(170 <= time.monotonic() - stopped <= 200, f"{time.monotonic() - stopped:.0f} s")
                expect(awake.poll() is None, "the other one went too")

            with promise("Two minutes after a start both timers ran by themselves, and saw that somebody was there"):
                seen = machine.run("systemctl", "show", "way-in-update.service", "-p", "SubState", "-p", "ExecMainStatus").stdout.split()
                expect(sorted(seen) == ["ExecMainStatus=75", "SubState=auto-restart"], seen)
                expect(the_note(machine) == {}, the_note(machine))


def main():
    parser = argparse.ArgumentParser(description=__doc__.partition("\n")[0])
    parser.add_argument("--no-waiting", action="store_true", help="leave out what takes real minutes")
    given = parser.parse_args()
    started = time.monotonic()
    image()

    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        beside = [] if given.no_waiting else [pool.submit(a_mac_that_went_to_sleep)]
        with Machine(private_gateway=STAGINGS_GATEWAY) as machine:
            it_is_made(machine)
            beside.append(pool.submit(the_exact_lists, machine))
            machine.azure()
            who_gets_in(machine)
            its_updates(machine)
            how_bastion_goes(machine)
            beside[-1].result()
            a_restart(machine)
        for other in beside:
            other.result()

    print(f"\n{'Every promise is kept' if not BROKEN else f'{len(BROKEN)} not kept'}. {time.monotonic() - started:.0f} s.")
    return 1 if BROKEN else 0


if __name__ == "__main__":
    sys.exit(main())

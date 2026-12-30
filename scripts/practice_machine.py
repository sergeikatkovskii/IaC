"""The small machine on this computer: a container that Ubuntu itself sets up from the very
document Azure gets (tcm KAT-688 T-002 and T-005).

Terraform prints the document, Ubuntu's own cloud-init takes it at the first start, and then the
command of Azure's extension runs. Microsoft's sign-in is Microsoft's own package. A few things
stand in for what isn't here:

- the two parts of that package that ask Azure who may sign in (`let_in` says it instead);
- the machine's rules, which Azure keeps outside it: here a firewall inside;
- Azure's own two addresses, which the machine asks about a Bastion (practice_azure.py);
- GitHub, which its runner asks for work (practice_github.py). The runner is GitHub's own;
- on a computer with an ARM processor, where the package lists come from: Azure's and Ubuntu's own
  hosts have nothing for one.

The swap file is left out: Docker's own machine would get it. The container may use as much swap
instead, and less memory than the machine's 1 GiB, because a container has no kernel of its own, no
agent of Azure's and not all of Ubuntu's services. MEMORY is what is left beside them, as a guess
on the low side: only the real machine can say.

scripts/try_the_machine.py and try_the_runner.py ask this machine everything it promises. tcm's
practice runs start one too, which is why it is a file of its own. It needs Docker, Terraform and OpenSSH, and creates
nothing in Azure.
"""

import base64
import contextlib
import hashlib
import io
import json
import pathlib
import platform
import re
import secrets
import shutil
import subprocess
import tarfile
import tempfile
import time

from practice_github import HOST as GITHUBS_BROKER

HERE = pathlib.Path(__file__).resolve().parent
MODULE = HERE.parent / "modules" / "way-in"
UBUNTU = "ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09"
# The same one for Azure's kind of processor, by its own sum: Docker keeps one kind under a name.
UBUNTU_AMD64 = "ubuntu@sha256:2cdbdced2e493da98397988c0b9d4da21e8d4e4294a9bda51ee17d2df95e246a"
MEMORY = 700  # MiB

GATEWAY = "203.0.113.10"
CONTROL_ADDRESS = "katachi-practice-abcd1234.00000000-0000-0000-0000-000000000002.privatelink.centralus.azmk8s.io"
GROUP = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-practice"

# Whose releases it takes: one workflow from any branch, and one from main alone.
REPOSITORY = "somebody/something"
MAY_RUN = ["deploy.yml@refs/heads/*", "first-boot.yml@refs/heads/main"]

# GitHub's runner, as the machine's setup names it.
RUNNER = re.search(r"^version=(\S+)$", (MODULE / "files" / "set-up-runner.sh").read_text(), re.M).group(1)

# What Azure's image of Ubuntu has and this one lacks, as far as the machine's files need it. And
# Microsoft's package, which Azure's extension puts there once the machine's own setup is done: the
# last version but one, so that the machine's update has something to bring. What the setup fetches
# for a release (300 MB) is there already, where it looks for it: it checks and installs it itself.
IMAGE = f"""\
FROM {UBUNTU}
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq \\
 && apt-get install -y -qq --no-install-recommends systemd systemd-sysv dbus openssh-server cloud-init \\
      unattended-upgrades needrestart sudo iproute2 procps python3 ca-certificates curl gpg openssl nftables >/dev/null \\
 && curl -fsS https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor -o /usr/share/keyrings/microsoft.gpg \\
 && echo "deb [signed-by=/usr/share/keyrings/microsoft.gpg] https://packages.microsoft.com/ubuntu/24.04/prod noble main" > /etc/apt/sources.list.d/microsoft.list \\
 && apt-get update -qq \\
 && mkdir -p /opt/practice/partial \\
 && last_but_one=$(apt-cache madison aadsshlogin | awk 'NR == 2 {{ print $3 }}') \\
 && apt-get install -y -qq --no-install-recommends --download-only -o Dir::Cache::archives=/opt/practice "aadsshlogin=$last_but_one" >/dev/null \\
 && mv /etc/apt/sources.list.d/microsoft.list /opt/practice/
RUN echo "deb [signed-by=/usr/share/keyrings/microsoft.gpg] https://packages.microsoft.com/repos/azure-cli/ noble main" > /etc/apt/sources.list.d/azure-cli.list \\
 && apt-get update -qq \\
 && apt-get install -y -qq --no-install-recommends --download-only azure-cli git unzip libicu74 >/dev/null \\
 && rm /etc/apt/sources.list.d/azure-cli.list \\
 && mkdir -p /var/cache/way-in && cd /var/cache/way-in \\
 && curl -fsSLO "https://github.com/actions/runner/releases/download/v{RUNNER}/actions-runner-linux-$(dpkg --print-architecture | sed s/amd64/x64/)-{RUNNER}.tar.gz"
RUN rm -rf /etc/apt/apt.conf.d/docker-* /var/lib/apt/lists/* /etc/ssh/ssh_host_* \\
 && : > /etc/machine-id \\
 && systemctl enable nftables.service
CMD ["/lib/systemd/systemd"]
"""

# The machine's rules (modules/way-in/main.tf). Azure drops what it doesn't let through. Here it is
# refused, so that a check of it needn't wait. Azure's name server isn't under its rules. Only this
# table is made anew: on a network with a name, Docker answers names by rules of its own in here.
RULES = """\
table inet machine
delete table inet machine
table inet machine {
  chain in {
    type filter hook input priority 0; policy drop;
    iif lo accept
    ct state established,related accept
    tcp dport 22 accept
  }
  chain out {
    type filter hook output priority 0; policy accept;
    oif lo accept
    ct state established,related accept
    tcp dport 443 accept
    ip daddr THE_GATEWAY tcp dport 80 accept
    meta l4proto { tcp, udp } th dport 53 accept
    reject
  }
}
"""

# Microsoft's own program asks Azure, and prints this same line for whoever Azure lets in.
WHO_MAY = """\
#!/bin/sh
grep -qxF "$1" /opt/practice/may-sign-in && echo "cert-authority,principals=\\"$1\\" $(cat /opt/practice/authority.pub)"
exit 0
"""

# Names that lead back into the machine: Azure, a server that is behind on TLS, and nobody at all.
NAMES = """\
127.0.0.3 management.azure.com
127.0.0.5 old.katachi.test
127.0.0.9 nobody.katachi.test
"""

# And GitHub, as its runner asks it. github.com itself stays the real one: the runner comes from there.
GITHUBS_NAMES = f"127.0.0.6 api.github.com {GITHUBS_BROKER}\n"

# An authority that this one machine trusts, and a certificate for those names.
CERTIFICATE = f"""\
set -e
cd /opt/practice
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 2 -subj "/CN=Practice" -keyout ca.key -out /opt/practice/ca.crt -addext keyUsage=critical,keyCertSign
openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj "/CN=practice" -keyout server.key -out /opt/practice/server.csr
echo "subjectAltName=DNS:management.azure.com,DNS:old.katachi.test,DNS:api.github.com,DNS:{GITHUBS_BROKER}" > names
openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 2 -extfile names -out /opt/practice/server.crt
cat server.crt server.key > server.pem
cp ca.crt /usr/local/share/ca-certificates/practice.crt
update-ca-certificates
"""


def docker(*words, check=True, text=None):
    done = subprocess.run(["docker", *words], input=text, capture_output=True, text=True, timeout=400)
    if check and done.returncode:
        raise RuntimeError(f"docker {' '.join(words[:4])}…: {(done.stderr or done.stdout).strip()[-2000:]}")
    return done


def until(true, what, seconds=20):
    end = time.monotonic() + seconds
    while not true():
        if time.monotonic() > end:
            raise RuntimeError(f"{what}: not in {seconds} seconds")
        time.sleep(0.1)


def from_terraform(control_address=CONTROL_ADDRESS, repository=REPOSITORY, may_run=MAY_RUN, private_gateway=""):
    """What modules/way-in gives the machine, as Terraform works it out. Nothing is applied."""
    given = {
        "name_prefix": "katachi-practice", "resource_group_name": "katachi-practice", "resource_group_id": GROUP,
        "location": "centralus", "subnet_id": f"{GROUP}/providers/Microsoft.Network/virtualNetworks/v/subnets/s",
        "bastion_subnet_prefix": "10.40.9.0/26", "cluster_subnet_prefix": "10.40.0.0/22",
        "gateway_address": private_gateway or GATEWAY, "public_gateway": json.dumps(not private_gateway),
        "control_address": control_address,
        "admin_object_ids": '["33333333-3333-3333-3333-333333333333"]',
        "github_repository": repository, "may_run": json.dumps(may_run),
    }
    wanted = """base64encode(jsonencode({
      document = local.cloud_init, files = local.files, set_up = local.set_up,
      bastion = local.bastion_id, address = local.address_id,
      without_swap = "#cloud-config\\n${yamlencode({ for k, v in yamldecode(local.cloud_init) : k => v if k != "swap" })}",
    }))"""
    # A folder alone is no plug-in, and Terraform installs nothing over a link that leads nowhere.
    if not any((MODULE / ".terraform" / "providers").glob("*/*/*/*/*/terraform-provider-*")):
        shutil.rmtree(MODULE / ".terraform", ignore_errors=True)
        subprocess.run(["terraform", f"-chdir={MODULE}", "init", "-backend=false", "-input=false", "-lockfile=readonly"],
                       check=True, capture_output=True)
    done = subprocess.run(["terraform", f"-chdir={MODULE}", "console", *(f"-var={k}={v}" for k, v in given.items())],
                          input=" ".join(wanted.split()), capture_output=True, text=True)
    if done.returncode:
        raise RuntimeError(f"terraform console: {done.stderr.strip()}")
    return json.loads(base64.b64decode(done.stdout.strip().strip('"')))


def for_this_processor(text):
    """Ubuntu keeps the packages for ARM on a host of their own."""
    if platform.machine() in ("arm64", "aarch64"):
        for host in ("azure.archive.ubuntu.com", "security.ubuntu.com"):
            text = text.replace(f"https://{host}/ubuntu/", "https://ports.ubuntu.com/ubuntu-ports/")
    return text


def image():
    """Built once, and again whenever its recipe above changes."""
    name = f"katachi-practice-machine:{hashlib.sha256(IMAGE.encode()).hexdigest()[:12]}"
    if docker("image", "inspect", name, check=False).returncode:
        docker("build", "-q", "-t", name, "-", text=IMAGE)
    return name


class Machine:
    """One of them, for as long as a `with` lasts. Its container and every key go at the end."""

    def __init__(self, control_address=CONTROL_ADDRESS, leads_to="127.0.0.2", options=(), repository=REPOSITORY, may_run=MAY_RUN,
                 private_gateway=""):
        """`leads_to`: what the control address means inside. `options`: more words for `docker
        create`, such as a network. `repository`, `may_run`: whose jobs its runner takes.
        `private_gateway`: where the app's gateway answers, if the internet doesn't reach it. That
        is staging's machine, and without one it is production's (tcm KAT-695)."""
        self.name = f"katachi-practice-{secrets.token_hex(4)}"
        self.control_address, self.leads_to, self.options = control_address, leads_to, options
        self.takes = {"repository": repository, "may_run": may_run, "private_gateway": private_gateway}

    @classmethod
    def that_runs(cls, name, folder):
        """One that another program started, and will remove."""
        machine = cls()
        machine.name, machine.folder = name, pathlib.Path(folder)
        return machine

    def __enter__(self):
        self.folder = pathlib.Path(tempfile.mkdtemp(prefix="practice-machine-"))
        try:
            self.start()
        except BaseException:
            self.__exit__()
            raise
        return self

    def __exit__(self, *_):
        docker("rm", "-f", self.name, check=False)
        shutil.rmtree(self.folder, ignore_errors=True)

    def start(self):
        self.gets = from_terraform(self.control_address, **self.takes)
        # Not --privileged: these are the few rights systemd needs to start its services, and the
        # firewall its rules. They reach nothing outside the container.
        docker("create", "--name", self.name, "--hostname", "katachi-practice-way-in",
               "--cgroupns=private", "--security-opt", "writable-cgroups=true",
               "--security-opt", "seccomp=unconfined", "--security-opt", "apparmor=unconfined",
               "--cap-add", "SYS_ADMIN", "--cap-add", "NET_ADMIN", "--stop-signal", "SIGRTMIN+3",
               "--tmpfs", "/run", "--tmpfs", "/run/lock", "--tmpfs", "/tmp",
               "--cpus", "2", "--memory", f"{MEMORY}m", "--memory-swap", f"{MEMORY + 2048}m",
               "--add-host", f"{self.control_address}:{self.leads_to}", "--publish", "127.0.0.1::22",
               *self.options, image())
        self.put("/var/lib/cloud/seed/nocloud/user-data", for_this_processor(self.gets["without_swap"]))
        self.put("/var/lib/cloud/seed/nocloud/meta-data", "instance-id: practice\nlocal-hostname: katachi-practice-way-in\n")
        self.put("/etc/nftables.conf", RULES.replace("THE_GATEWAY", self.takes["private_gateway"] or GATEWAY))
        self.wake()

    def wake(self):
        """Its first start, or the one after a restart: Docker leaves a machine that restarts asleep."""
        docker("start", self.name)
        self.port = int(docker("port", self.name, "22/tcp").stdout.rsplit(":", 1)[1])
        self.run("cloud-init", "status", "--wait", check=False)  # it makes the machine's own keys
        mine = self.run("cat", "/etc/ssh/ssh_host_ed25519_key.pub").stdout
        (self.folder / "known_hosts").write_text(f"[127.0.0.1]:{self.port} {mine}")

    def awake(self):
        return docker("inspect", "-f", "{{.State.Running}}", self.name).stdout.strip() == "true"

    def put(self, path, text, mode=0o644):
        """A file of root's on the machine, before its first start or while it runs."""
        if self.awake():
            self.run("install", "-D", "-m", f"{mode:o}", "/dev/stdin", path, text=text)
            return
        archive = io.BytesIO()
        with tarfile.open(fileobj=archive, mode="w") as tar:
            entry = tarfile.TarInfo(path.lstrip("/"))
            entry.size, entry.mode = len(text.encode()), mode
            tar.addfile(entry, io.BytesIO(text.encode()))
        subprocess.run(["docker", "cp", "-q", "-", f"{self.name}:/"], input=archive.getvalue(), check=True)

    def run(self, *words, check=True, text=None):
        """As root, on the machine."""
        return docker("exec", *(["-i"] if text is not None else []), self.name, *words, check=check, text=text)

    def set_up(self):
        """What Azure's extension does. What fails here fails the apply there."""
        return self.run("sh", "-c", self.gets["set_up"], check=False)

    # ── who may sign in ─────────────────────────────────────────────────────────

    def microsofts_sign_in(self):
        """Its package, from the image, and its list, as Azure's extension leaves them. It writes
        into sshd's own file, and into PAM."""
        self.run("sh", "-c", "DEBIAN_FRONTEND=noninteractive dpkg -i /opt/practice/*.deb && cp /opt/practice/microsoft.list /etc/apt/sources.list.d/")

    def let_in(self, *people):
        """Azure's yes for these, and for nobody else. A name with an @ in it is one of Microsoft's."""
        if not (self.folder / "authority").exists():
            self.new_key("authority")
        for person in people:
            self.run("useradd", "--badname", "--create-home", "--shell", "/bin/bash", person)
        self.put("/opt/practice/authority.pub", (self.folder / "authority.pub").read_text())
        self.put("/opt/practice/may-sign-in", "".join(f"{person}\n" for person in people))
        self.put("/usr/sbin/aad_certhandler", WHO_MAY, mode=0o755)
        # Or the machine's own update puts Microsoft's over it, as soon as nobody is connected.
        self.run("apt-mark", "hold", "aadsshlogin")
        # Its part in PAM asks Azure the same question a second time.
        self.run("sed", "-i", "/pam_aad.so/d", "/etc/pam.d/common-auth", "/etc/pam.d/common-account")

    def new_key(self, name):
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", name, "-f", str(self.folder / name)], check=True)
        return self.folder / name

    def certificate(self, person, named=None, authority="authority"):
        """What `az ssh` gets from Azure for an hour: a key, and a certificate with the person's name."""
        key = self.folder / f"visit-{person}-{named or person}-{authority}"
        if not key.exists():
            self.new_key(key.name)
            subprocess.run(["ssh-keygen", "-q", "-s", str(self.folder / authority), "-I", person, "-n", named or person,
                            "-V", "-1m:+1h", f"{key}.pub"], check=True)
        return key

    def ssh(self, person, *words, key=None):
        """The words that sign somebody in from this computer. Nothing of its owner's is read. Of
        two options of a kind ssh takes the first, so `words` come first."""
        key = key or self.certificate(person)
        return ["ssh", "-F", "none", *words, "-p", str(self.port), "-l", person, "-i", str(key),
                "-o", "IdentitiesOnly=yes", "-o", "IdentityAgent=none", "-o", "BatchMode=yes", "-o", "LogLevel=ERROR",
                "-o", "StrictHostKeyChecking=yes", "-o", f"UserKnownHostsFile={self.folder}/known_hosts",
                "-o", "ConnectTimeout=20", "127.0.0.1"]

    @contextlib.contextmanager
    def connected(self, person, *words):
        """Somebody who has signed in, and is there for as long as the `with` lasts."""
        before = self.connections()
        signed_in = self.folder / f"in-{secrets.token_hex(4)}"
        says_so = ["-o", "PermitLocalCommand=yes", "-o", f"LocalCommand=touch '{signed_in}'"]
        there = subprocess.Popen(self.ssh(person, "-N", *says_so, *words), stdin=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        try:
            until(lambda: signed_in.exists() or there.poll() is not None, "a sign-in")
            if there.poll() is not None:
                raise RuntimeError(f"nobody got in: {there.stderr.read().strip()}")
            yield there
        finally:
            there.kill()
            there.wait()
            there.stderr.close()
            until(lambda: self.connections() <= before, "the end of a connection")

    def connections(self):
        return len(self.run("ss", "-Hnt", "state", "established", "( sport = :22 )").stdout.splitlines())

    # ── Azure ───────────────────────────────────────────────────────────────────

    def trusts_the_practice(self):
        """An authority of its own, with a certificate for the names that lead back into it."""
        if self.run("test", "-e", "/opt/practice/server.pem", check=False).returncode:
            self.run("sh", "-c", CERTIFICATE)

    def azure(self, removal_takes=2):
        """The stand-in, at Azure's own two addresses."""
        self.trusts_the_practice()
        self.put("/opt/practice/practice_azure.py", (HERE / "practice_azure.py").read_text())
        self.azure_answers(removal_takes)

    def azure_answers(self, removal_takes=2):
        """Again after each start: it remembers nothing, and Docker writes the names anew."""
        self.run("sh", "-c", "cat >> /etc/hosts", text=NAMES)
        self.run("ip", "address", "replace", "169.254.169.254/32", "dev", "lo")
        self.run("systemd-run", "--quiet", "--collect", "--unit=practice-azure", "python3", "-I", "/opt/practice/practice_azure.py",
                 "--management", "127.0.0.3:443", "--certificate", "/opt/practice/server.pem", "--metadata", "169.254.169.254:80",
                 "--removal-takes", str(removal_takes))
        until(lambda: self.ask_azure("GET", "/nothing")[0] == 404, "the stand-in for Azure")
        until(lambda: self.run("curl", "-s", "http://169.254.169.254/", check=False).returncode == 0, "the stand-in for its host")

    def ask_azure(self, method, resource_id, thing=None):
        """As the founder's command would. Returns the code, and what came with it."""
        done = self.run("curl", "-sS", "--max-time", "10", "-X", method, "-H", "Authorization: Bearer the-machines-own",
                        "-w", "\n%{http_code}", "--data-binary", json.dumps(thing) if thing else "",
                        f"https://management.azure.com{resource_id}?api-version=2024-05-01", check=False)
        body, _, code = done.stdout.rpartition("\n")
        return int(code or 0), json.loads(body) if body.strip() else None

    def looks(self, minutes=2):
        """The machine's own unit looks at Bastion once, so many minutes after the last time: its
        note is made older. Its timer should stand still meanwhile."""
        self.run("python3", "-c", (
            "import json, pathlib, sys; p = pathlib.Path('/run/way-in-bastion/state.json')\n"
            "if p.exists():\n"
            "    n = json.loads(p.read_text())\n"
            "    p.write_text(json.dumps({k: v - 60 * int(sys.argv[1]) if k in ('since', 'looked') else v for k, v in n.items()}))\n"
        ), str(minutes))
        # systemd starts nothing six times in ten seconds, and here two minutes pass in a moment.
        self.run("systemctl", "reset-failed", "way-in-bastion.service", check=False)
        self.run("systemctl", "start", "way-in-bastion.service")

    # ── GitHub ──────────────────────────────────────────────────────────────────

    def github(self, token):
        """The stand-in, under the names that GitHub's runner asks. `token` is the one its page shows."""
        self.trusts_the_practice()
        self.put("/opt/practice/practice_github.py", (HERE / "practice_github.py").read_text())
        self.run("sh", "-c", "cat >> /etc/hosts", text=GITHUBS_NAMES)
        self.run("systemd-run", "--quiet", "--collect", "--unit=practice-github", "python3", "-I", "/opt/practice/practice_github.py",
                 "--at", "127.0.0.6:443", "--certificate", "/opt/practice/server.pem", "--token", token)
        until(lambda: self.run("curl", "-s", "https://api.github.com/practice/", check=False).returncode == 0, "the stand-in for GitHub")

    def ask_github(self, what="", thing=None):
        """What the stand-in has seen, or a job for it to hand out."""
        done = self.run("curl", "-sS", "--fail-with-body", "--max-time", "30", "-H", "Content-Type: application/json",
                        "--data-binary", json.dumps(thing), f"https://api.github.com/practice/{what}")
        return json.loads(done.stdout)

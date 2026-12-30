"""The edge, rendered for every inventory and read (tcm KAT-679 T-009, ARD-067).

The operator console has a name, and nothing public may carry it: no listener on the public
gateway, no redirect, no name on the public certificate, whose names anybody can read in the
public certificate logs. So this renders every template the platform playbook applies, with
each inventory's values, and reads what comes out. The playbook's questions, which come before
anything is applied, are asked by Ansible itself (tcm KAT-695). It reaches no cluster.

    ./.venv/bin/python -m unittest discover -s tests -v
"""

import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest

import jinja2
import yaml

HERE = pathlib.Path(__file__).resolve().parents[1]
INVENTORIES = sorted(p.name for p in (HERE / "inventories").iterdir() if p.is_dir())
ROLES = ("gateway", "certificates")
EDGE = "katachi-edge"
PUBLIC, CONSOLE = "katachi", "katachi-console"
#: Each inventory's folder, and the environment it says it is.
ENVIRONMENTS = {"minikube": "local", "staging": "staging", "production": "production"}
#: What an environment's file of values holds for this playbook (scripts/overlay_values.py writes
#: it): how the certificate is proved, and on staging where its gateway answers.
ADDRESS, SUBNET = "10.40.9.84", "katachi-staging-gateway"
WRITTEN = {
    name: {"AZURE_SUBSCRIPTION_ID": "00000000-0000-0000-0000-000000000000",
           "CLUSTER_RESOURCE_GROUP": f"katachi-{name}", "ACME_ZONE": f"acme.{name}.example.test",
           "CERT_MANAGER_CLIENT_ID": "77777777-0000-0000-0000-000000000002"}
    for name in ("staging", "production")}
WRITTEN["staging"] |= {"GATEWAY_ADDRESS": ADDRESS, "GATEWAY_SUBNET": SUBNET}
AZURE = "service.beta.kubernetes.io/azure-"
#: Routes attach from a namespace a person has labelled, never from any other.
FROM_THE_APP = {"namespaces": {"from": "Selector", "selector": {"matchLabels": {"katachi.io/routes": "true"}}}}


def _yaml(path: str) -> dict | list:
    return yaml.safe_load((HERE / path).read_text()) or {}


def values(inventory: str) -> dict:
    """What the playbook's templates read, in Ansible's own order: a role's defaults, then the
    inventory, then the play, then a role's own vars, which nothing before them can change. What
    the play reads from the environment's file is given here."""
    found: dict = {}
    for role in ROLES:
        found |= _yaml(f"roles/{role}/defaults/main.yml")
    found |= _yaml(f"inventories/{inventory}/group_vars/all.yml")
    found |= {name: value for name, value in _yaml("platform.yml")[0]["vars"].items()
              if name not in ("checked_values", "copied_values", "values_file")}
    found["environment_values"] = WRITTEN.get(inventory, {})
    for role in ROLES:
        if (HERE / "roles" / role / "vars" / "main.yml").exists():
            found |= _yaml(f"roles/{role}/vars/main.yml")
    return found


def played(play: dict, inventory: str, *words: str, programs: dict | None = None, **given) -> tuple[bool, str]:
    """One play, run by Ansible on this machine with an inventory's values. It answers whether
    every task went well, and what Ansible said. `programs` are stand-ins, by their name."""
    with tempfile.TemporaryDirectory() as folder:
        for name, text in (programs or {}).items():
            (pathlib.Path(folder) / name).write_text(text)
            (pathlib.Path(folder) / name).chmod(0o755)
        playbook = pathlib.Path(folder) / "play.yml"
        playbook.write_text(yaml.safe_dump([play], sort_keys=False))
        done = subprocess.run(
            [pathlib.Path(sys.executable).parent / "ansible-playbook", "-i", HERE / "inventories" / inventory, playbook,
             "-e", json.dumps(given), *words],
            capture_output=True, text=True, timeout=120,
            env={"PATH": f"{folder}:{os.environ['PATH']}", "HOME": folder, "ANSIBLE_NOCOLOR": "1", "ANSIBLE_LOCALHOST_WARNING": "0",
                 "LANG": "en_US.UTF-8", "LC_ALL": "en_US.UTF-8" if sys.platform == "darwin" else "C.UTF-8"})
    return done.returncode == 0, " ".join((done.stdout + done.stderr).split())


def asked(inventory: str, file: str | None, **given) -> tuple[bool, str]:
    """The playbook's own questions, all that comes before the first thing is applied, with a
    file of values that holds this text, or with none."""
    play = {name: value for name, value in _yaml("platform.yml")[0].items() if name != "tasks"}
    with tempfile.TemporaryDirectory() as folder:
        there = pathlib.Path(folder) / "environment.env"
        if file is not None:
            there.write_text(file)
        return played(play, inventory, values_file=str(there), **given)


def rendered(inventory: str) -> list[dict]:
    """Every object of every template of the two roles, so a new template is read too."""
    # As Ansible's template lookup does it: a block's own line leaves no empty one behind.
    env = jinja2.Environment(undefined=jinja2.StrictUndefined, trim_blocks=True)
    objects = []
    for role in ROLES:
        for template in sorted((HERE / "roles" / role / "templates").glob("*.j2")):
            text = env.from_string(template.read_text()).render(values(inventory))
            objects += [doc for doc in yaml.safe_load_all(text) if doc]
    return objects


def named(objects: list[dict], kind: str, name: str) -> dict:
    found = [o for o in objects if o["kind"] == kind and o["metadata"]["name"] == name]
    assert len(found) == 1, f"{len(found)} of {kind}/{name}"
    return found[0]


def keys(node) -> set[str]:
    """Every key anywhere in an object."""
    if isinstance(node, dict):
        return set(node).union(*(keys(value) for value in node.values()))
    return set().union(*(keys(item) for item in node)) if isinstance(node, list) else set()


class Edge:
    """One inventory's edge. A class for each inventory is made below, so a failure names it."""

    inventory = ""

    def setUp(self):
        self.values, self.objects = values(self.inventory), rendered(self.inventory)

    # ── what the public sees ────────────────────────────────────────────────

    def test_the_public_gateway_serves_the_app_and_the_mcp_host_alone(self):
        v, objects = self.values, self.objects
        gateway = named(objects, "Gateway", PUBLIC)
        listeners = [(item["name"], item["port"], item.get("hostname")) for item in gateway["spec"]["listeners"]]
        self.assertEqual(listeners, [
            ("http", 80, None), ("https-app", 443, v["app_host"]), ("https-mcp", 443, v["mcp_host"])])

    def test_plain_http_redirects_the_two_public_hosts_and_answers_no_other(self):
        v, objects = self.values, self.objects
        route = named(objects, "HTTPRoute", "redirect-to-https")
        self.assertEqual(route["spec"]["hostnames"], [v["app_host"], v["mcp_host"]])

    def test_the_public_certificate_names_the_two_public_hosts(self):
        v, objects = self.values, self.objects
        certificate = named(objects, "Certificate", "katachi-public")
        self.assertEqual(certificate["spec"]["dnsNames"], [v["app_host"], v["mcp_host"]])
        self.assertNotIn("commonName", certificate["spec"])

    def test_nothing_but_the_consoles_own_objects_names_it(self):
        v, objects = self.values, self.objects
        naming = {(o["kind"], o["metadata"]["name"]) for o in objects if v["admin_host"] in yaml.safe_dump(o)}
        self.assertEqual(naming, {
            ("Gateway", CONSOLE), ("Certificate", "console-ca"), ("Certificate", "console-certificate")})

    # ── the console's own gateway ───────────────────────────────────────────

    def test_the_console_has_a_gateway_of_its_own_with_one_listener(self):
        """Its proxy above all: every Gateway of the class gets the class's, the public load
        balancer, unless it names its own."""
        v, objects = self.values, self.objects
        gateway = named(objects, "Gateway", CONSOLE)
        self.assertEqual(gateway["metadata"]["namespace"], EDGE)
        self.assertEqual(gateway["spec"], {
            "gatewayClassName": "katachi",
            "infrastructure": {"parametersRef": {
                "group": "gateway.envoyproxy.io", "kind": "EnvoyProxy", "name": CONSOLE}},
            "listeners": [{
                "name": "https-console", "protocol": "HTTPS", "port": 443, "hostname": v["admin_host"],
                "tls": {"mode": "Terminate", "certificateRefs": [{"name": "console-certificate"}]},
                "allowedRoutes": FROM_THE_APP}]})

    def test_the_consoles_proxy_has_no_address_outside_the_cluster(self):
        objects = self.objects
        proxy = named(objects, "EnvoyProxy", CONSOLE)
        self.assertEqual(proxy["metadata"]["namespace"], EDGE)
        kubernetes = proxy["spec"]["provider"]["kubernetes"]
        self.assertEqual(kubernetes["envoyService"], {"type": "ClusterIP"})
        self.assertEqual(kubernetes["envoyDeployment"]["replicas"], 1)
        # One person uses it, and Envoy's own default asks for 100m and 512Mi.
        self.assertEqual(kubernetes["envoyDeployment"]["container"]["resources"]["requests"],
                         {"cpu": "10m", "memory": "64Mi"})

    def test_no_gateway_is_served_by_anothers_proxy(self):
        """`mergeGateways` would put the console's listener on the public load balancer, and a
        `mergeType` would hand its Service the public one's settings."""
        objects = self.objects
        proxies = [o for o in objects if o["kind"] == "EnvoyProxy"]
        self.assertEqual(sorted(o["metadata"]["name"] for o in proxies), [PUBLIC, CONSOLE])
        for proxy in proxies:
            self.assertFalse({"mergeGateways", "mergeType"} & set(proxy["spec"]), proxy["metadata"]["name"])
        self.assertEqual([o["metadata"]["name"] for o in objects if o["kind"] == "GatewayClass"], [PUBLIC])

    def test_every_gateway_speaks_tls_13_alone_and_believes_no_forwarded_address(self):
        objects = self.objects
        gateways = sorted(o["metadata"]["name"] for o in objects if o["kind"] == "Gateway")
        self.assertEqual(gateways, [PUBLIC, CONSOLE])
        policies = [o for o in objects if o["kind"] == "ClientTrafficPolicy"]
        targets = sorted(t["name"] for policy in policies for t in policy["spec"]["targetRefs"])
        self.assertEqual(targets, gateways)
        for policy in policies:
            self.assertEqual(policy["metadata"]["namespace"], EDGE)
            self.assertEqual({k: x for k, x in policy["spec"].items() if k != "targetRefs"},
                             {"tls": {"minVersion": "1.3"}})
        for proxy in (o for o in objects if o["kind"] == "EnvoyProxy"):
            self.assertEqual(proxy["spec"]["backendTLS"], {"minVersion": "1.3"}, proxy["metadata"]["name"])

    def test_the_public_gateway_is_told_the_visitors_own_address(self):
        """With `Cluster`, a node hands a visitor on under its own address. Then the log would
        name nobody, and the app's limits would count all its visitors as one (tcm KAT-690)."""
        service = named(self.objects, "EnvoyProxy", PUBLIC)["spec"]["provider"]["kubernetes"]["envoyService"]
        self.assertEqual(service["externalTrafficPolicy"], "Local")

    # ── what is written down of a visit ─────────────────────────────────────

    def test_a_line_of_either_log_holds_when_from_where_and_the_answer_alone(self):
        """Envoy's own default writes the whole address of the page, where a mailed link has its
        secret, and the visitor's browser. The privacy page says neither is written down, and
        tcm's `scripts/subprocessors.py` reads this list for it (tcm KAT-689 T-003)."""
        proxies = [o for o in self.objects if o["kind"] == "EnvoyProxy"]
        self.assertEqual(len(proxies), 2)
        for proxy in proxies:
            self.assertEqual(proxy["spec"].get("telemetry"), {"accessLog": {"settings": [{
                "format": {"type": "JSON", "json": {
                    "start_time": "%START_TIME%",
                    "downstream_remote_address": "%DOWNSTREAM_REMOTE_ADDRESS_WITHOUT_PORT%",
                    "response_code": "%RESPONSE_CODE%",
                    "response_flags": "%RESPONSE_FLAGS%"}},
                "sinks": [{"type": "File", "file": {"path": "/dev/stdout"}}]}]}}, proxy["metadata"]["name"])

    # ── its certificate ─────────────────────────────────────────────────────

    def test_the_consoles_authority_can_vouch_for_the_console_alone(self):
        """An operator's machine trusts this authority, so what it could sign is what somebody
        who took its key could pretend to be. DNS names are held to the console's, and no
        address may be vouched for either."""
        v, objects = self.values, self.objects
        authority = named(objects, "Certificate", "console-ca")
        self.assertEqual(authority["metadata"]["namespace"], EDGE)
        spec = authority["spec"]
        self.assertIs(spec["isCA"], True)
        self.assertEqual(spec["duration"], "87600h")
        self.assertEqual(spec["issuerRef"], {"kind": "Issuer", "name": "console-selfsigned"})
        self.assertEqual(spec["nameConstraints"], {
            "critical": True, "permitted": {"dnsDomains": [v["admin_host"]]},
            "excluded": {"ipRanges": ["0.0.0.0/0", "::/0"]}})
        # Renewed with the key it has: a new one would be an authority nobody trusts yet.
        self.assertEqual(spec["privateKey"]["rotationPolicy"], "Never")

    def test_the_consoles_certificate_comes_from_that_authority(self):
        v, objects = self.values, self.objects
        certificate = named(objects, "Certificate", "console-certificate")
        self.assertEqual(certificate["metadata"]["namespace"], EDGE)
        self.assertEqual(certificate["spec"], {
            "secretName": "console-certificate", "dnsNames": [v["admin_host"]],
            "duration": "2160h", "renewBefore": "360h",
            # macOS and Chrome take a server's certificate only when it says it is one.
            "usages": ["digital signature", "server auth"],
            "issuerRef": {"kind": "Issuer", "name": "console-ca"},
            "privateKey": {"algorithm": "ECDSA", "size": 256, "rotationPolicy": "Always"}})

    def test_only_this_namespace_can_ask_that_authority(self):
        """A ClusterIssuer answers every namespace; an Issuer answers its own."""
        objects = self.objects
        issuers = {o["metadata"]["name"]: o for o in objects if o["kind"] == "Issuer"}
        self.assertEqual({name: o["spec"] for name, o in issuers.items()}, {
            "console-selfsigned": {"selfSigned": {}}, "console-ca": {"ca": {"secretName": "console-ca"}}})
        self.assertEqual({o["metadata"]["namespace"] for o in issuers.values()}, {EDGE})
        for wide in (o for o in objects if o["kind"] == "ClusterIssuer"):
            self.assertNotIn("console", yaml.safe_dump(wide))

    def test_a_public_name_is_proved_in_one_small_zone_alone(self):
        """tcm KAT-695 T-002 (ARD-070 §3). Let's Encrypt reads a record, and never visits: staging
        isn't on the internet, and production's certificate is there before a name leads to it. A
        right to change DNS is a right to take any name of the zone, so the zone here has none:
        nothing but such proofs. Follow is what leads a proof there and not into the zone above."""
        v, objects = self.values, self.objects
        acme = [o for o in objects if "acme" in keys(o)]
        self.assertEqual([o["metadata"]["name"] for o in acme],
                         ["letsencrypt"] if v["public_issuer"] == "letsencrypt" else [])
        for issuer in acme:
            self.assertEqual(issuer["spec"]["acme"]["solvers"], [{"dns01": {
                "cnameStrategy": "Follow",
                "azureDNS": {
                    "subscriptionID": "00000000-0000-0000-0000-000000000000",
                    "resourceGroupName": f"katachi-{self.inventory}",
                    "hostedZoneName": f"acme.{self.inventory}.example.test",
                    "environment": "AzurePublicCloud",
                    "managedIdentity": {"clientID": "77777777-0000-0000-0000-000000000002"}}}}])

    def test_nothing_is_proved_over_http_any_more(self):
        for o in self.objects:
            self.assertFalse({"http01", "gatewayHTTPRoute"} & keys(o), o["metadata"]["name"])

    def test_the_console_asks_nobody_outside(self):
        """Its two certificates come from its own authority, so no public log names it."""
        v, objects = self.values, self.objects
        for o in objects:
            if o["kind"] == "Certificate" and v["admin_host"] in yaml.safe_dump(o):
                self.assertEqual(o["spec"]["issuerRef"]["kind"], "Issuer", o["metadata"]["name"])


class HowTheGatewayIsReached(unittest.TestCase):
    """tcm KAT-695 T-001 (ARD-070): production is on the internet, and staging is for us alone.
    Azure makes a public load balancer unless it is told otherwise, so what tells it is held
    here word by word."""

    maxDiff = None

    def service(self, inventory: str) -> dict:
        proxy = named(rendered(inventory), "EnvoyProxy", PUBLIC)
        return proxy["spec"]["provider"]["kubernetes"]["envoyService"]

    def test_stagings_gateway_asks_for_a_private_address_and_names_it(self):
        self.assertEqual(self.service("staging"), {
            "type": "LoadBalancer", "externalTrafficPolicy": "Local",
            "annotations": {f"{AZURE}load-balancer-internal": "true", f"{AZURE}load-balancer-ipv4": ADDRESS,
                            f"{AZURE}load-balancer-internal-subnet": SUBNET}})

    def test_productions_gateway_asks_for_the_address_terraform_made(self):
        v = values("production")
        self.assertEqual(self.service("production"), {
            "type": "LoadBalancer", "externalTrafficPolicy": "Local",
            "annotations": {f"{AZURE}pip-name": v["gateway_ip_name"],
                            f"{AZURE}load-balancer-resource-group": v["gateway_ip_resource_group"]}})

    def test_minikubes_is_a_port_of_its_node(self):
        self.assertEqual(self.service("minikube"), {"type": "NodePort", "externalTrafficPolicy": "Local"})

    def test_no_inventory_says_how_the_gateway_is_reached(self):
        """One wrong word in a file of values would put staging on the internet. So the name of
        the environment decides, in a table that no inventory can change."""
        for inventory in INVENTORIES:
            held = _yaml(f"inventories/{inventory}/group_vars/all.yml")
            self.assertEqual({n for n in held if n.startswith("gateway_")},
                             {"gateway_ip_name", "gateway_ip_resource_group"} if inventory == "production" else set(),
                             inventory)
        self.assertEqual(_yaml("roles/gateway/vars/main.yml"),
                         {"gateway_exposures": {"local": "node-port", "staging": "private", "production": "public"}})

    def test_a_word_the_template_does_not_know_makes_no_load_balancer(self):
        """What isn't known has to end inside: a port of the node, never an address of Azure's."""
        env = jinja2.Environment(undefined=jinja2.StrictUndefined, trim_blocks=True)
        text = env.from_string((HERE / "roles/gateway/templates/edge.yaml.j2").read_text()).render(
            values("production") | {"gateway_exposures": {"production": "Public"}})
        proxy = named([o for o in yaml.safe_load_all(text) if o], "EnvoyProxy", PUBLIC)
        self.assertEqual(proxy["spec"]["provider"]["kubernetes"]["envoyService"]["type"], "NodePort")

    def test_an_inventory_says_which_environment_it_is(self):
        self.assertEqual({name: values(name)["platform_environment"] for name in INVENTORIES}, ENVIRONMENTS)

    # ── what is asked before anything is applied ────────────────────────────

    FILES = {environment: "".join(f"{name}={value}\n" for name, value in held.items())
             for environment, held in WRITTEN.items()}
    #: What the founder's answer to KAT-648 §8 Q2 will fill in.
    PRODUCTIONS = {"acme_email": "ops@example.test", "app_host": "app.example.test", "mcp_host": "mcp.example.test",
                   "admin_host": "admin.example.test"}

    def test_a_right_file_passes(self):
        went, said = asked("staging", f"# Generated\nAPP_HOST=staging.example.test\n{self.FILES['staging']}",
                           acme_email="ops@example.test")
        self.assertTrue(went, said)

    def test_the_address_to_copy_is_asked_for_on_production_alone(self):
        file, given = self.FILES["production"], self.PRODUCTIONS
        went, said = asked("production", file, **given)
        self.assertFalse(went, said)
        self.assertIn("gateway_ip_name, gateway_ip_resource_group", said)
        went, said = asked("production", file, **given, gateway_ip_name="", gateway_ip_resource_group="")
        self.assertFalse(went, said)
        went, said = asked("production", file, **given, gateway_ip_name="a-name", gateway_ip_resource_group="a-group")
        self.assertTrue(went, said)

    def test_an_environment_with_no_values_yet_is_refused(self):
        went, said = asked("staging", None, acme_email="ops@example.test")
        self.assertFalse(went, said)
        self.assertIn("staging has no values yet. Run overlay_values.py for it first, from the machine that has "
                      "Terraform's state.", said)

    def test_a_file_from_before_something_was_asked_of_it_is_refused(self):
        """Each name the playbook reads is asked for, one by one, and the sentence says which is
        missing. Production is never asked for a private address: it has none."""
        for environment, given in (("staging", {"acme_email": "ops@example.test"}),
                                   ("production", self.PRODUCTIONS | {"gateway_ip_name": "a", "gateway_ip_resource_group": "b"})):
            for missing in WRITTEN[environment]:
                file = "".join(f"{name}={value}\n" for name, value in WRITTEN[environment].items() if name != missing)
                with self.subTest(environment=environment, missing=missing):
                    went, said = asked(environment, file, **given)
                    self.assertFalse(went, said)
                    self.assertIn(f"names no {missing}: it was written before this playbook read that. Run "
                                  "overlay_values.py again.", said)

    def test_minikube_needs_no_file(self):
        went, said = asked("minikube", None)
        self.assertTrue(went, said)

    def test_an_environment_this_playbook_does_not_know_is_refused(self):
        went, said = asked("staging", self.FILES["staging"], acme_email="ops@example.test", platform_environment="Staging")
        self.assertFalse(went, said)

    def test_the_file_is_the_one_the_script_writes(self):
        sys.path.insert(0, str(HERE.parent / "scripts"))
        import overlay_values
        play = _yaml("platform.yml")[0]["vars"]
        for environment in ("staging", "production"):
            read = jinja2.Template(play["values_file"]).render(playbook_dir=str(HERE), platform_environment=environment)
            written = pathlib.Path(overlay_values.__file__).resolve().parents[2] / "tcm/k8s/overlays" / environment / "environment.env"
            self.assertEqual(pathlib.Path(read).resolve(), written.resolve())

    # ── what is read back from the cluster ──────────────────────────────────

    def last_question(self, *services: dict, inventory: str = "staging", check: bool = False) -> tuple[bool, str]:
        """The role's own question about the Service that the cluster has, with these for an answer."""
        tasks = _yaml("roles/gateway/tasks/edge.yml")
        read, question = tasks[-2:]
        self.assertEqual(read["register"], "gateway_services")
        self.assertIn("ansible.builtin.assert", question)
        play = {"hosts": "localhost", "gather_facts": False, "tasks": [question],
                "vars": _yaml("roles/gateway/vars/main.yml") | {
                    "gateway_name": PUBLIC, "edge_namespace": EDGE, "gateway_namespace": "envoy-gateway-system",
                    "gateway_class_name": PUBLIC, "environment_values": WRITTEN["staging"]}}
        return played(play, inventory, *(["--check"] if check else []), gateway_services={"resources": list(services)})

    @staticmethod
    def answered(*addresses: str, kind: str = "LoadBalancer", internal: str | None = "true", **spec) -> dict:
        annotations = {f"{AZURE}load-balancer-ipv4": ADDRESS} | (
            {} if internal is None else {f"{AZURE}load-balancer-internal": internal})
        return {"metadata": {"name": "envoy", "annotations": annotations}, "spec": {"type": kind, **spec},
                "status": {"loadBalancer": {"ingress": [{"ip": a} for a in addresses]} if addresses else {}}}

    def test_the_private_address_alone_passes(self):
        went, said = self.last_question(self.answered(ADDRESS))
        self.assertTrue(went, said)

    def test_any_other_service_is_refused_and_says_what_was_found(self):
        for service, found in (
            (self.answered("203.0.113.9"), "203.0.113.9"),
            (self.answered(ADDRESS, "203.0.113.9"), "203.0.113.9"),
            (self.answered(), "no address"),
            (self.answered(ADDRESS, internal=None), ADDRESS),
            (self.answered(ADDRESS, internal="false"), ADDRESS),
            (self.answered(ADDRESS, kind="NodePort"), "NodePort"),
            (self.answered(ADDRESS, externalIPs=["203.0.113.9"]), ADDRESS),
        ):
            went, said = self.last_question(service)
            self.assertFalse(went, service)
            self.assertIn("Release nothing on it", said)
            self.assertIn(found, said)

    def test_one_service_and_no_other(self):
        for services in ((), (self.answered(ADDRESS), self.answered(ADDRESS))):
            went, said = self.last_question(*services)
            self.assertFalse(went, said)

    def test_a_dry_run_on_a_new_cluster_has_no_service_to_ask_about(self):
        went, said = self.last_question(check=True)
        self.assertTrue(went, said)
        went, said = self.last_question(self.answered("203.0.113.9"), check=True)
        self.assertFalse(went, said)

    def test_the_question_is_about_the_public_gateways_service_and_staging_alone(self):
        read, question = _yaml("roles/gateway/tasks/edge.yml")[-2:]
        self.assertEqual(read["kubernetes.core.k8s_info"]["label_selectors"],
                         ["gateway.envoyproxy.io/owning-gateway-name={{ gateway_name }}"])
        self.assertEqual(read["kubernetes.core.k8s_info"]["namespace"], "{{ gateway_namespace }}")
        for task in (read, question):
            self.assertEqual(task["when"], "gateway_exposures[platform_environment] == 'private'")
        went, said = self.last_question(self.answered("203.0.113.9"), inventory="production")
        self.assertTrue(went, said)


class HowACertificateIsProved(unittest.TestCase):
    """tcm KAT-695 T-002 (ARD-070 §3): what Let's Encrypt will look for in the public DNS is looked
    for first, so that what is missing is said by its name and nothing is asked of Let's Encrypt."""

    #: The three questions about staging, and the right answers.
    RIGHT = {
        "NS acme.staging.example.test": ["ns1-01.azure-dns.com.", "ns2-01.azure-dns.net.", "ns3-01.azure-dns.org.",
                                         "ns4-01.azure-dns.info."],
        "CNAME _acme-challenge.staging.example.test": ["app.acme.staging.example.test."],
        "CNAME _acme-challenge.mcp.staging.example.test": ["mcp.acme.staging.example.test."]}

    def questions(self) -> list[dict]:
        """All that the role does before it touches the cluster."""
        tasks = _yaml("roles/certificates/tasks/issue.yml")
        first = next(i for i, task in enumerate(tasks) if any(name.startswith("kubernetes.core.") for name in task))
        self.assertGreater(first, 0)
        return tasks[:first]

    def looked(self, *words: str, inventory: str = "staging", code: int = 0, **answers) -> tuple[bool, str]:
        lines = "".join(f"  {question!r}) printf '%s\\n' {' '.join(map(repr, said))} ;;\n"
                        for question, said in (self.RIGHT | answers).items() if said)
        dig = ('#!/bin/sh\nfor word in "$@"; do before="$last"; last="$word"; done\n'
               f'[ {code} = 0 ] || {{ echo ";; no servers could be reached"; exit {code}; }}\n'
               f'case "$before $last" in\n{lines}esac\n')
        play = {"hosts": "localhost", "gather_facts": False, "tasks": self.questions(),
                "vars": _yaml("roles/certificates/vars/main.yml") | {"environment_values": WRITTEN["staging"]}}
        return played(play, inventory, *words, programs={"dig": dig}, app_host="staging.example.test",
                      mcp_host="mcp.staging.example.test")

    def test_the_three_answers_together_pass(self):
        went, said = self.looked()
        self.assertTrue(went, said)

    def test_a_record_that_is_missing_is_named(self):
        for question, sentence in (
            ("NS acme.staging.example.test",
             "acme.staging.example.test isn't handed over to Azure yet. It needs its four NS records."),
            ("CNAME _acme-challenge.staging.example.test",
             "_acme-challenge.staging.example.test leads nowhere. It needs a CNAME to app.acme.staging.example.test."),
            ("CNAME _acme-challenge.mcp.staging.example.test",
             "_acme-challenge.mcp.staging.example.test leads nowhere. It needs a CNAME to mcp.acme.staging.example.test."),
        ):
            with self.subTest(question=question):
                went, said = self.looked(**{question: []})
                self.assertFalse(went, said)
                self.assertIn(sentence, said)
                self.assertIn("terraform output -raw acme_records", said)

    def test_every_missing_record_is_named_at_once(self):
        """A person types all of them in one go, and not one after each run."""
        went, said = self.looked(**dict.fromkeys(self.RIGHT, []))
        self.assertFalse(went, said)
        for name in ("acme.staging.example.test isn't handed over", "_acme-challenge.staging.example.test leads nowhere",
                     "_acme-challenge.mcp.staging.example.test leads nowhere"):
            self.assertIn(name, said)

    def test_a_record_that_leads_elsewhere_is_named_with_where(self):
        for question, answer, sentence in (
            ("CNAME _acme-challenge.mcp.staging.example.test", ["app.acme.staging.example.test."],
             "_acme-challenge.mcp.staging.example.test leads to app.acme.staging.example.test, and has to lead to "
             "mcp.acme.staging.example.test."),
            ("NS acme.staging.example.test", ["ns1.another.test.", "ns2.another.test."],
             "acme.staging.example.test is handed over to ns1.another.test, ns2.another.test, and those aren't Azure's."),
        ):
            with self.subTest(question=question):
                went, said = self.looked(**{question: answer})
                self.assertFalse(went, said)
                self.assertIn(sentence, said)

    def test_no_answer_is_never_called_a_missing_record(self):
        went, said = self.looked(code=9)
        self.assertFalse(went, said)
        self.assertIn("The public DNS gave no answer about acme.staging.example.test", said)
        self.assertNotIn("leads nowhere", said)

    def test_a_dry_run_asks_too(self):
        went, said = self.looked("--check", **dict.fromkeys(self.RIGHT, []))
        self.assertFalse(went, said)
        self.assertIn("_acme-challenge.staging.example.test leads nowhere", said)
        went, said = self.looked("--check")
        self.assertTrue(went, said)

    def test_minikube_asks_nobody(self):
        went, said = self.looked(inventory="minikube", code=9)
        self.assertTrue(went, said)

    def test_the_questions_are_the_records_terraform_makes(self):
        """modules/acme says which name leads where, and the two may not drift apart."""
        module = (HERE.parent / "modules/acme/main.tf").read_text()
        self.assertIn('trimsuffix("_acme-challenge.${host}"', module)
        self.assertIn('value = "${key}.${var.zone_name}"', module)
        given = (HERE.parent / "modules/environment/main.tf").read_text()
        self.assertIn("    app = var.app_host\n    mcp = var.mcp_host\n", given)

    def test_cert_manager_can_sign_in_to_azure_and_reads_no_gateway(self):
        """The label is what makes Azure's sign-in reach the pod. The part that answered over HTTP
        wrote routes on the public gateway, and nothing uses it any more."""
        [install] = [t["kubernetes.core.helm"] for t in _yaml("roles/certificates/tasks/install.yml") if "kubernetes.core.helm" in t]
        self.assertEqual(install["values"], {"crds": {"enabled": True, "keep": True},
                                             "podLabels": {"azure.workload.identity/use": "true"}})
        self.assertEqual((install["name"], install["release_namespace"]), ("cert-manager", "{{ certificates_namespace }}"))
        self.assertEqual(_yaml("roles/certificates/defaults/main.yml")["certificates_namespace"], "cert-manager")
        identity = (HERE.parent / "modules/acme/main.tf").read_text()
        self.assertIn('"system:serviceaccount:cert-manager:cert-manager"', identity)


class WhatANewerGatewayBrings(unittest.TestCase):
    """Helm makes a chart's resource types when it installs the chart, and never changes them after
    that. On a cluster that runs, a newer gateway would stand on the old types, and a cluster drops
    a setting that its type has no field for without a word. So the playbook brings the types
    itself. cert-manager's are part of its chart's templates, and move with it."""

    #: What stands in for Helm: it knows this one question, and answers in the real one's shape.
    HELM = """#!/bin/sh
[ "$*" = "show crds /the/verified.tgz" ] || { echo "asked: $*" >&2; exit 9; }
cat <<'TYPES'
# Whose they are
---
metadata: {name: first.example.test}
---
# Nothing
---
metadata: {name: second.example.test}
TYPES
"""

    def test_a_real_run_and_a_dry_one_read_every_type_from_the_verified_archive(self):
        _, read, bring, _ = _yaml("roles/gateway/tasks/install.yml")
        say = {"name": "Say which", "ansible.builtin.debug": {"msg": "found {{ item.metadata.name }}"},
               "loop": bring["loop"], "loop_control": bring["loop_control"]}
        play = {"hosts": "localhost", "gather_facts": False, "tasks": [read, say], "vars": {"chart_path": "/the/verified.tgz"}}
        for words in ((), ("--check",)):
            went, said = played(play, "minikube", *words, programs={"helm": self.HELM})
            self.assertTrue(went, said)
            self.assertEqual(re.findall(r"found (\S+\.test)", said), ["first.example.test", "second.example.test"], words)
            self.assertIn("changed=0 ", said, "reading them is no change, or every run would say that it made one")

    def test_the_types_come_after_the_checksum_and_before_the_gateway(self):
        verify, _, bring, install = _yaml("roles/gateway/tasks/install.yml")
        self.assertEqual(verify["vars"]["chart_sha256"], "{{ gateway_chart_sha256 }}")
        self.assertEqual(bring["kubernetes.core.k8s"]["definition"], "{{ item }}")
        self.assertEqual(install["kubernetes.core.helm"]["chart_ref"], "{{ chart_path }}")

    def test_the_cluster_merges_them_and_takes_ours(self):
        """They are too long for an apply that keeps a copy of itself in a note on the object, and
        Helm wrote them first: without force the cluster refuses each field as another's."""
        bring = _yaml("roles/gateway/tasks/install.yml")[2]["kubernetes.core.k8s"]
        self.assertEqual((bring["state"], bring["apply"]), ("present", True))
        self.assertIs(bring["server_side_apply"]["force_conflicts"], True)


assert set(ENVIRONMENTS) == set(INVENTORIES), INVENTORIES
for _name in INVENTORIES:
    globals()[_name.title()] = type(_name.title(), (Edge, unittest.TestCase), {"inventory": _name})


if __name__ == "__main__":
    unittest.main()

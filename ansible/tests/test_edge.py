"""The edge, rendered for every inventory and read (tcm KAT-679 T-009, ARD-067).

The operator console has a name, and nothing public may carry it: no listener on the public
gateway, no redirect, no name on the public certificate, whose names anybody can read in the
public certificate logs. So this renders every template the platform playbook applies, with
each inventory's values, and reads what comes out. It reaches no cluster and runs no playbook.

    ./.venv/bin/python -m unittest discover -s tests -v
"""

import pathlib
import unittest

import jinja2
import yaml

HERE = pathlib.Path(__file__).resolve().parents[1]
INVENTORIES = sorted(p.name for p in (HERE / "inventories").iterdir() if p.is_dir())
ROLES = ("gateway", "certificates")
EDGE = "katachi-edge"
PUBLIC, CONSOLE = "katachi", "katachi-console"
#: Routes attach from a namespace a person has labelled, never from any other.
FROM_THE_APP = {"namespaces": {"from": "Selector", "selector": {"matchLabels": {"katachi.io/routes": "true"}}}}


def _yaml(path: str) -> dict | list:
    return yaml.safe_load((HERE / path).read_text()) or {}


def values(inventory: str) -> dict:
    """What the playbook's templates read, in Ansible's own order: a role's defaults, then the
    inventory, then the play."""
    found: dict = {}
    for role in ROLES:
        found |= _yaml(f"roles/{role}/defaults/main.yml")
    found |= _yaml(f"inventories/{inventory}/group_vars/all.yml")
    play = _yaml("platform.yml")[0]["vars"]
    return found | {name: value for name, value in play.items() if name != "checked_values"}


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

    def test_no_name_is_proved_through_dns(self):
        """A right to change DNS would be a right to take any name of the zone."""
        v, objects = self.values, self.objects
        for o in objects:
            self.assertNotIn("dns01", keys(o), o["metadata"]["name"])
        acme = [o["metadata"]["name"] for o in objects if "acme" in keys(o)]
        self.assertEqual(acme, ["letsencrypt"] if v["public_issuer"] == "letsencrypt" else [])


assert {"minikube", "staging", "production"} <= set(INVENTORIES), INVENTORIES
for _name in INVENTORIES:
    globals()[_name.title()] = type(_name.title(), (Edge, unittest.TestCase), {"inventory": _name})


if __name__ == "__main__":
    unittest.main()

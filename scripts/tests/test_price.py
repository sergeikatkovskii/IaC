"""KAT-648 T-005 Step 5 — price.py, against a recorded plan and recorded prices.

No test here touches the network: the prices are the Retail Prices API's answers
recorded on 2026-11-05, and others later, each with its day
(fixtures/prices-centralus.json), and urlopen is replaced by one that fails the
test if it is called.
"""
import copy
import io
import json
import pathlib
import re
import sys
import unittest
from contextlib import redirect_stdout
from unittest import mock

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))

import price  # noqa: E402

PLAN = HERE / "fixtures" / "plan-staging.json"
PRICES = HERE / "fixtures" / "prices-centralus.json"

HOURS = 730
DAYS = 730 / 24

# Each figure is the recorded retail price, written out so the arithmetic can be read.
NODE = 0.0972          # Standard_D2as_v5, Linux, pay as you go: the recorded plan's node
NODE_NOW = 0.128       # Standard_E2as_v5, recorded 2026-12-25: both environments' node since tcm KAT-671 T-008
AKS_FREE = 0.05        # FreeTierInfrastructureCost Uptime SLA, effective 2026-10-01
PG_B2S = 0.07684       # Flexible Server Burstable BS Series, B2S
PG_GB = 0.13           # Flex Server Storage, Storage Data Stored
ACR_BASIC = 0.1666     # Basic Registry Unit, per day
IP = 0.005             # Standard IPv4 Static Public IP
LOGS_GB = 2.76         # Analytics Logs Data Ingestion, the paid tier
BASIC_GB = 0.615       # Basic Logs Data Ingestion, recorded 2026-11-24 (tcm KAT-661 T-004)
PRIVATE_ZONE = 0.5     # Private Zone, the first-25 tier
LB = 0.025             # Standard Included LB Rules and Outbound Rules (Global), recorded 2026-11-07
ENDPOINT = 0.01        # Standard Private Endpoint (Global), recorded 2026-12-26 (tcm KAT-688)
WAY_IN = 0.0106        # Standard_B2ats_v2, Linux, pay as you go, recorded the same day
WAY_IN_DISK = 2.40     # E4 LRS Disk, a month: the machine's 30 GiB are billed as 32

# KAT-648 T-005: what AKS makes in its own resource group, which no plan shows: a
# Standard load balancer and one outbound address (outbound_type = "loadBalancer").
AKS_OWN = HOURS * LB + HOURS * IP
FIXED = HOURS * AKS_FREE + HOURS * PG_B2S + 32 * PG_GB + DAYS * ACR_BASIC + HOURS * IP + PRIVATE_ZONE + AKS_OWN
UP_TO = 1 * DAYS * LOGS_GB  # the workspace's daily cap, every day of the month
MINIMUM = round(2 * HOURS * NODE + FIXED + UP_TO, 2)
MAXIMUM = round(3 * HOURS * NODE + FIXED + UP_TO, 2)


def no_network(*_args, **_kwargs):
    raise AssertionError("price.py tried to reach the network in a test")


def run(args, plan=None):
    """Runs price.main with a plan (a path or a dict), returns (exit code, output)."""
    path = PLAN
    if plan is not None:
        path = pathlib.Path(HERE / "fixtures" / "_plan.tmp.json")
        path.write_text(json.dumps(plan))
    out = io.StringIO()
    try:
        with mock.patch("urllib.request.urlopen", no_network), redirect_stdout(out):
            code = price.main([str(path), "--prices", str(PRICES), *args])
    finally:
        if plan is not None:
            path.unlink()
    return code, out.getvalue()


def recorded_plan():
    return json.loads(PLAN.read_text())


class PricesTheRecordedPlan(unittest.TestCase):
    def test_the_monthly_figure_at_the_fewest_and_the_most_nodes(self):
        code, out = run(["--json"])
        self.assertEqual(code, 0, out)
        report = json.loads(out)
        self.assertEqual(report["monthly_minimum"], MINIMUM)
        self.assertEqual(report["monthly_maximum"], MAXIMUM)
        self.assertEqual(report["currency"], "USD")

    def test_a_cost_bounded_by_a_cap_says_up_to(self):
        report = json.loads(run(["--json"])[1])
        logs = [c for c in report["charges"] if c["type"] == "azurerm_log_analytics_workspace"]
        self.assertEqual(len(logs), 1)
        self.assertEqual(logs[0]["bound"], "up to")
        self.assertAlmostEqual(logs[0]["monthly"], round(UP_TO, 2), places=2)

    def test_usage_priced_resources_are_named_and_kept_out_of_the_total(self):
        report = json.loads(run(["--json"])[1])
        usage = {u["type"] for u in report["usage_priced"]}
        self.assertEqual(usage, {"azurerm_key_vault", "azurerm_storage_account", "azurerm_monitor_scheduled_query_rules_alert_v2"})

    def test_a_resource_being_deleted_is_not_priced(self):
        report = json.loads(run(["--json"])[1])
        self.assertNotIn("azurerm_public_ip.left_over", [c["address"] for c in report["charges"]])

    def test_the_human_report_names_the_total(self):
        code, out = run([])
        self.assertEqual(code, 0)
        self.assertIn(f"{MINIMUM:,.2f}", out)
        self.assertIn(f"{MAXIMUM:,.2f}", out)


def cluster_of(plan):
    return next(c for c in plan["resource_changes"] if c["type"] == "azurerm_kubernetes_cluster")


class TheNodesTheEnvironmentsRunOn(unittest.TestCase):
    """The runbook prices every plan before it is applied, and price.py refuses a plan
    with a price it can't read. So each environment's committed node has to have one: when
    the node became Standard_E2as_v5 it had two, because Azure writes "Cloud Services" in
    one series' product and "CloudServices" in the next."""

    def test_the_node_each_environment_names_has_one_price(self):
        for env in ("staging", "production"):
            with self.subTest(env=env):
                values = (HERE.parents[1] / "envs" / env / "terraform.tfvars").read_text()
                [size] = re.findall(r'^node_vm_size\s*=\s*"([^"]+)"', values, re.M)
                plan = recorded_plan()
                cluster_of(plan)["change"]["after"]["default_node_pool"][0]["vm_size"] = size
                code, out = run(["--json"], plan)
                self.assertEqual(code, 0, out)
                [node] = [c for c in json.loads(out)["charges"] if c["label"].endswith(f"{size} node")]
                self.assertEqual(node["monthly"], round(2 * HOURS * NODE_NOW, 2))


class WhatAksMakesItself(unittest.TestCase):
    """KAT-648 T-005: with outbound_type "loadBalancer", AKS makes a Standard load
    balancer and an outbound address in its own resource group. Neither is in the
    plan, and both bill every hour, a stopped cluster included. price.py left them
    out until 2026-11-07, 21.90 USD a month low."""

    def made(self, plan=None):
        code, out = run(["--json"], plan)
        self.assertEqual(code, 0, out)
        charges = [c for c in json.loads(out)["charges"] if c["type"] == "azurerm_kubernetes_cluster"]
        return ([c for c in charges if "load balancer" in c["label"]],
                [c for c in charges if "outbound address" in c["label"]])

    def test_its_load_balancer_and_its_outbound_address_are_priced(self):
        balancer, address = self.made()
        self.assertEqual([c["monthly"] for c in balancer], [round(HOURS * LB, 2)])  # 18.25
        self.assertEqual([c["monthly"] for c in address], [round(HOURS * IP, 2)])   # 3.65

    def test_a_cluster_with_no_network_block_is_priced_at_azures_defaults(self):
        plan = recorded_plan()
        del cluster_of(plan)["change"]["after"]["network_profile"]
        balancer, address = self.made(plan)
        self.assertEqual(len(balancer), 1)
        self.assertEqual(len(address), 1)

    def test_each_outbound_address_aks_makes_is_priced_and_none_the_plan_makes(self):
        for profile, count in (({"managed_outbound_ip_count": 2}, 2),
                               ({"outbound_ip_address_ids": ["/subscriptions/0/publicIPAddresses/out"]}, 0)):
            with self.subTest(profile=profile):
                plan = recorded_plan()
                cluster_of(plan)["change"]["after"]["network_profile"][0]["load_balancer_profile"] = [profile]
                balancer, address = self.made(plan)
                self.assertEqual(len(balancer), 1)
                self.assertEqual([c["monthly"] for c in address], [round(count * HOURS * IP, 2)] if count else [])

    def test_a_load_balancer_or_a_way_out_no_rule_prices_is_refused(self):
        for key, value in (("outbound_type", "managedNATGateway"), ("load_balancer_sku", "basic")):
            with self.subTest(value=value):
                plan = recorded_plan()
                cluster_of(plan)["change"]["after"]["network_profile"][0][key] = value
                code, out = run([], plan)
                self.assertEqual(code, 2, out)
                self.assertIn(value, out)


class TheControlAddress(unittest.TestCase):
    """tcm KAT-688 T-001: a cluster whose control address is on its network alone has a
    private endpoint there. AKS makes it in its own resource group, so no plan shows it,
    and it bills every hour, a stopped cluster included, as the load balancer does."""

    def endpoints(self, private):
        plan = recorded_plan()
        if private is not None:
            cluster_of(plan)["change"]["after"]["private_cluster_enabled"] = private
        code, out = run(["--json"], plan)
        self.assertEqual(code, 0, out)
        report = json.loads(out)
        return report, [c for c in report["charges"] if "control address" in c["label"]]

    def test_a_private_cluster_pays_for_its_own_address(self):
        report, [address] = self.endpoints(True)
        self.assertEqual((address["monthly"], address["monthly_max"]), (round(HOURS * ENDPOINT, 2),) * 2)  # 7.30
        self.assertEqual(report["monthly_minimum"], round(MINIMUM + HOURS * ENDPOINT, 2))
        self.assertEqual(report["monthly_maximum"], round(MAXIMUM + HOURS * ENDPOINT, 2))

    def test_a_public_cluster_pays_for_none(self):
        for private in (False, None):
            with self.subTest(private=private):
                report, addresses = self.endpoints(private)
                self.assertEqual(addresses, [])
                self.assertEqual(report["monthly_minimum"], MINIMUM)


class ThePrivateGateway(unittest.TestCase):
    """tcm KAT-695 T-001: for a Service with a private address AKS makes a second load balancer,
    in its own resource group. No plan shows it, and it bills while the cluster is stopped."""

    #: As modules/network makes it: a rename there has to reach the price.
    NAME = "gateway"

    def report(self, private: bool) -> tuple[dict, list]:
        self.assertIn(f'resource "azurerm_subnet" "{self.NAME}" {{', (HERE.parents[1] / "modules/network/main.tf").read_text())
        plan = recorded_plan()
        plan["resource_changes"].append({
            "address": f"module.katachi.module.network.azurerm_subnet.{self.NAME + '[0]' if private else 'way_in'}",
            "mode": "managed", "type": "azurerm_subnet", "change": {"actions": ["create"], "after": {"name": "x"}}})
        code, out = run(["--json"], plan)
        self.assertEqual(code, 0, out)
        report = json.loads(out)
        return report, [c for c in report["charges"] if "load balancer" in c["label"]]

    def test_a_private_gateway_pays_for_a_load_balancer_of_its_own(self):
        report, balancers = self.report(private=True)
        self.assertEqual([c["monthly"] for c in balancers], [round(HOURS * LB, 2)] * 2)  # 18.25 each
        self.assertEqual(report["monthly_minimum"], round(MINIMUM + HOURS * LB, 2))
        self.assertEqual(report["monthly_maximum"], round(MAXIMUM + HOURS * LB, 2))

    def test_a_public_one_shares_the_clusters(self):
        report, balancers = self.report(private=False)
        self.assertEqual(len(balancers), 1)
        self.assertEqual(report["monthly_minimum"], MINIMUM)
        # A part of the network with nothing to pay is still counted, among the free ones.
        self.assertEqual(report["free"], json.loads(run(["--json"])[1])["free"] + 1)


class TheWayIn(unittest.TestCase):
    """tcm KAT-688 T-002: the small machine that leads to the cluster's control address."""

    def plan(self, **disk):
        text = (HERE.parents[1] / "modules" / "way-in" / "main.tf").read_text()
        [size] = re.findall(r'^\s*size\s*=\s*"([^"]+)"', text, re.M)
        plan = recorded_plan()
        plan["resource_changes"].append({
            "address": "module.katachi.module.way_in.azurerm_linux_virtual_machine.this",
            "mode": "managed", "type": "azurerm_linux_virtual_machine",
            "change": {"actions": ["create"], "after": {
                "location": "centralus", "size": size,
                "os_disk": [{"storage_account_type": "StandardSSD_LRS", "disk_size_gb": 30, **disk}],
            }},
        })
        return plan

    def test_the_machine_and_its_disk_are_priced(self):
        code, out = run(["--json"], self.plan())
        self.assertEqual(code, 0, out)
        report = json.loads(out)
        ours = {c["label"]: c["monthly"] for c in report["charges"] if c["type"] == "azurerm_linux_virtual_machine"}
        self.assertEqual(ours, {"the machine that leads to the cluster, Standard_B2ats_v2": 7.74,
                                "its disk, 30 GiB billed as 32": 2.40})
        self.assertEqual(report["monthly_minimum"], round(MINIMUM + HOURS * WAY_IN + WAY_IN_DISK, 2))
        self.assertEqual(report["monthly_maximum"], round(MAXIMUM + HOURS * WAY_IN + WAY_IN_DISK, 2))

    def test_a_disk_no_rule_prices_is_refused(self):
        for disk, said in (({"storage_account_type": "Premium_LRS"}, "Premium_LRS"),
                           ({"disk_size_gb": 4096}, "4096"),
                           ({"disk_size_gb": None}, "no size")):
            with self.subTest(disk=disk):
                code, out = run([], self.plan(**disk))
                self.assertEqual(code, 2, out)
                self.assertIn(said, out)


class TheCeiling(unittest.TestCase):
    def test_over_the_ceiling_fails(self):
        code, out = run(["--ceiling", "100"])
        self.assertEqual(code, 1)
        self.assertIn("over the ceiling", out)

    def test_the_ceiling_is_held_against_the_most_nodes(self):
        code, _ = run(["--ceiling", str(MINIMUM + 1)])
        self.assertEqual(code, 1, "a ceiling between the minimum and the maximum must fail")

    def test_under_the_ceiling_passes(self):
        code, out = run(["--ceiling", str(MAXIMUM + 1)])
        self.assertEqual(code, 0, out)

    def test_no_ceiling_says_whose_it_is(self):
        code, out = run([])
        self.assertEqual(code, 0)
        self.assertIn("KAT-648 §8 Q7", out)


class Refusals(unittest.TestCase):
    def test_mails_records_cost_nothing_and_nothing_of_azures_sends(self):
        """tcm KAT-684 T-004: Amazon sends the mail, so its price is on Amazon's bill and
        not in this one. What is left here is DNS records, which cost nothing of their own."""
        self.assertEqual({"azurerm_dns_txt_record", "azurerm_dns_cname_record", "azurerm_dns_mx_record"} - price.FREE, set())
        gone = [t for t in (*price.FREE, *price.USAGE) if "communication" in t or t.startswith("azuread_")]
        self.assertEqual(gone, [])

    def test_the_plans_ai_costs_nothing_until_it_is_called(self):
        """KAT-650 T-001: a Foundry resource bills only for what it serves, and a Global
        Standard deployment is pay-per-token, with no monthly fee (feature §5a)."""
        base = json.loads(run(["--json"])[1])
        plan = recorded_plan()
        for kind, name, after in (("azurerm_cognitive_account", "this", {"location": "centralus"}),
                                  ("azurerm_cognitive_deployment", "models[\"gpt-6-luna\"]", {})):
            plan["resource_changes"].append({
                "address": f"module.katachi.module.foundry.{kind}.{name}", "mode": "managed", "type": kind,
                "name": name, "change": {"actions": ["create"], "after": after}})
        code, out = run(["--json"], plan)
        self.assertEqual(code, 0, out)
        report = json.loads(out)
        self.assertEqual((report["monthly_minimum"], report["monthly_maximum"]),
                         (base["monthly_minimum"], base["monthly_maximum"]))
        self.assertIn("azurerm_cognitive_account", price.FREE)
        billed = {u["type"]: u["billed_by"] for u in report["usage_priced"]}
        self.assertIn("per million", billed["azurerm_cognitive_deployment"])
        self.assertIn("no monthly fee", billed["azurerm_cognitive_deployment"])

    def test_staging_s_switch_costs_nothing(self):
        """KAT-648 T-005: the identity, its sign-in and its custom role cost nothing."""
        self.assertIn("azurerm_role_definition", price.FREE)

    def _with_app_logs(self, tags):
        plan = recorded_plan()
        prefix = "module.katachi.module.app_logs[0]"
        for kind, name, after in (
                ("azurerm_log_analytics_workspace", "app",
                 {"location": "centralus", "daily_quota_gb": 0.1, "tags": tags}),
                ("azurerm_log_analytics_workspace_table", "container_logs",
                 {"name": "ContainerLogV2", "plan": "Basic"}),
                ("azurerm_monitor_data_collection_rule", "container_logs", {"location": "centralus"}),
                ("azurerm_monitor_data_collection_rule_association", "cluster", {}),
                ("azurerm_monitor_action_group", "app_logs", {}),
                ("azurerm_monitor_scheduled_query_rules_alert_v2", "capped", {"location": "centralus"}),
                ("azurerm_monitor_scheduled_query_rules_alert_v2", "over_cap", {"location": "centralus"})):
            plan["resource_changes"].append({
                "address": f"{prefix}.{kind}.{name}", "mode": "managed", "type": kind,
                "name": name, "change": {"actions": ["create"], "after": after}})
        return plan

    def test_the_app_logs_cost_up_to_their_own_cap_at_the_basic_price(self):
        """tcm KAT-661 T-004: the app logs' workspace says its rows land on the Basic
        plan, so its own cap is priced at Basic's 0.615 USD per GB, not Analytics'
        2.76; its table, collection rule and association cost nothing of their own,
        and its two alert rules are named among what is billed by use."""
        base = json.loads(run(["--json"])[1])
        code, out = run(["--json"], self._with_app_logs({"ingestion-plan": "Basic"}))
        self.assertEqual(code, 0, out)
        report = json.loads(out)
        [app] = [c for c in report["charges"] if c["address"].endswith("azurerm_log_analytics_workspace.app")]
        self.assertEqual((app["unit_price"], app["bound"]), (BASIC_GB, "up to"))
        self.assertAlmostEqual(app["monthly_max"], round(0.1 * DAYS * BASIC_GB, 2), places=2)
        self.assertAlmostEqual(report["monthly_maximum"] - base["monthly_maximum"], 0.1 * DAYS * BASIC_GB, places=1)
        self.assertEqual(report["free"] - base["free"], 4)
        self.assertEqual(sum(u["address"].startswith("module.katachi.module.app_logs[0].")
                             for u in report["usage_priced"]), 2)

    def test_a_workspace_that_names_no_plan_is_priced_at_analytics(self):
        code, out = run(["--json"], self._with_app_logs({}))
        self.assertEqual(code, 0, out)
        [app] = [c for c in json.loads(out)["charges"] if c["address"].endswith("azurerm_log_analytics_workspace.app")]
        self.assertEqual(app["unit_price"], LOGS_GB)

    def test_a_workspace_on_a_plan_no_rule_prices_is_refused(self):
        code, out = run([], self._with_app_logs({"ingestion-plan": "Auxiliary"}))
        self.assertEqual(code, 2)
        self.assertIn("'Auxiliary'", out)

    def test_the_customer_ai_stand_in_costs_nothing_until_it_is_called(self):
        """tcm KAT-667 T-009: the stand-in's GPT and Claude deployments bill per token, its
        account and project bill nothing, and the monthly figure does not move."""
        base = json.loads(run(["--json"])[1])
        plan = recorded_plan()
        claude = {"type": "Microsoft.CognitiveServices/accounts/deployments@2025-10-01-preview"}
        for kind, name, after in (("azurerm_cognitive_account", "this", {"location": "centralus"}),
                                  ("azurerm_cognitive_account_project", "claude[0]", {"location": "centralus"}),
                                  ("azurerm_cognitive_deployment", "gpt[\"gpt-6-luna\"]", {}),
                                  ("azapi_resource", "claude[\"claude-sonnet-4-6\"]", claude)):
            plan["resource_changes"].append({
                "address": f"module.customer_ai.{kind}.{name}", "mode": "managed", "type": kind,
                "name": name, "change": {"actions": ["create"], "after": after}})
        code, out = run(["--json"], plan)
        self.assertEqual(code, 0, out)
        report = json.loads(out)
        self.assertEqual((report["monthly_minimum"], report["monthly_maximum"]),
                         (base["monthly_minimum"], base["monthly_maximum"]))
        billed = {u["address"]: u["billed_by"] for u in report["usage_priced"]}
        self.assertIn("Claude", billed['module.customer_ai.azapi_resource.claude["claude-sonnet-4-6"]'])
        self.assertIn("no monthly fee", billed['module.customer_ai.azapi_resource.claude["claude-sonnet-4-6"]'])
        self.assertEqual(report["free"], base["free"] + 2)

    def test_an_azapi_resource_of_any_other_azure_type_is_refused_by_that_type(self):
        """azapi_resource can make anything, so only the Azure types a rule names pass."""
        plan = recorded_plan()
        plan["resource_changes"].append({
            "address": "azapi_resource.surprise", "mode": "managed", "type": "azapi_resource", "name": "surprise",
            "change": {"actions": ["create"], "after": {"type": "Microsoft.Compute/virtualMachines@2024-07-01"}}})
        code, out = run([], plan)
        self.assertEqual(code, 2)
        self.assertIn("azapi_resource (Microsoft.Compute/virtualMachines)", out)

    def test_every_type_this_repository_makes_is_accounted_for(self):
        """Or the founder's first plan with a new one is refused, on the day it is needed."""
        makes = {}
        for path in sorted((HERE.parents[1]).glob("modules/*/*.tf")) + sorted((HERE.parents[1]).glob("envs/*/*.tf")):
            for kind in re.findall(r'^resource "([a-z0-9_]+)"', path.read_text(), re.M):
                makes.setdefault(kind, path)
        self.assertIn("azurerm_kubernetes_cluster", makes)
        # azapi_resource is judged by the Azure type it makes, in the two tests above.
        missing = {kind: str(path.relative_to(HERE.parents[1])) for kind, path in makes.items()
                   if kind != "azapi_resource" and not price.known(price.Resource("x", kind, {}))}
        self.assertEqual(missing, {})

    def test_an_unknown_resource_type_is_refused_by_name(self):
        plan = recorded_plan()
        plan["resource_changes"].append({"address": "azurerm_redis_cache.surprise", "mode": "managed", "type": "azurerm_redis_cache",
                                         "name": "surprise", "change": {"actions": ["create"], "after": {"location": "centralus"}}})
        code, out = run([], plan)
        self.assertEqual(code, 2)
        self.assertIn("azurerm_redis_cache", out)

    def test_a_price_nobody_recorded_is_refused(self):
        plan = recorded_plan()
        cluster = next(c for c in plan["resource_changes"] if c["type"] == "azurerm_kubernetes_cluster")
        cluster["change"]["after"]["default_node_pool"][0]["vm_size"] = "Standard_D4as_v5"
        code, out = run([], plan)
        self.assertEqual(code, 2)
        self.assertIn("Standard_D4as_v5", out)

    def test_a_resource_with_no_region_is_refused(self):
        plan = recorded_plan()
        db = next(c for c in plan["resource_changes"] if c["type"] == "azurerm_postgresql_flexible_server")
        del db["change"]["after"]["location"]
        code, out = run([], plan)
        self.assertEqual(code, 2)
        self.assertIn("region", out)

    def test_two_different_prices_for_one_charge_are_refused(self):
        prices = json.loads(PRICES.read_text())
        [key] = [k for k in prices["responses"] if "productName eq 'IP Addresses'" in k]
        twin = copy.deepcopy(next(i for i in prices["responses"][key] if i["meterName"] == "Standard IPv4 Static Public IP"))
        twin["retailPrice"] = 0.5
        prices["responses"][key].append(twin)
        path = HERE / "fixtures" / "_prices.tmp.json"
        path.write_text(json.dumps(prices))
        out = io.StringIO()
        try:
            with mock.patch("urllib.request.urlopen", no_network), redirect_stdout(out):
                code = price.main([str(PLAN), "--prices", str(path)])
        finally:
            path.unlink()
        self.assertEqual(code, 2)
        self.assertIn("Standard IPv4 Static Public IP", out.getvalue())


if __name__ == "__main__":
    unittest.main()

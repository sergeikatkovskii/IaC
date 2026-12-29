#!/usr/bin/env python3
"""What a Terraform plan costs a month, read before anything is applied.

KAT-648 T-005 Step 5. Nothing in Azure is created until the founder has read the
plan and this figure (KAT-648 FR10).

    terraform -chdir=envs/staging plan -out tfplan
    terraform -chdir=envs/staging show -json tfplan > plan.json
    python3 scripts/price.py plan.json --ceiling 400

Prices are Azure's public Retail Prices API (https://prices.azure.com/api/retail/prices),
pay-as-you-go, in the API's currency (USD). A month is 730 hours.

Every resource in the plan lands in exactly one of three groups:

- **priced**: a rule below turns it into a monthly figure. The cluster's nodes
  are priced at the autoscaler's minimum and at its maximum, and the ceiling is
  held against the maximum.
- **usage-priced**: billed by what is done with it (requests, gigabytes stored),
  so it has no figure here and is listed by name instead of being counted as zero.
- **free**: no charge of its own.

A resource type in none of the three is refused by name, and so is a charge
whose price is missing or ambiguous, because a total that quietly leaves
something out is worse than no total.

**What AKS makes itself is priced with the cluster.** AKS makes a Standard load
balancer and an outbound address in its own resource group, so no plan shows
them, and both bill every hour, a stopped cluster included. They were left out
until 2026-11-07, 21.90 USD a month low (KAT-648 T-005). A private control
address is one more of them (tcm KAT-688 T-001), and so is the load balancer of a
gateway with a private address (tcm KAT-695 T-001).

Exit codes: 0 priced and within the ceiling (or no ceiling given); 1 over the
ceiling; 2 refused.

--prices FILE reads recorded responses instead of the network (the tests do);
--record FILE writes the live responses in that shape.
"""

from __future__ import annotations

import argparse
import json
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass, field

API = "https://prices.azure.com/api/retail/prices"
HOURS_PER_MONTH = 730
DAYS_PER_MONTH = HOURS_PER_MONTH / 24

FREE = frozenset({
    "azurerm_consumption_budget_subscription",
    "azurerm_dns_a_record",
    "azurerm_dns_ns_record",  # tcm KAT-695 T-002: what hands the certificates' zone over
    # tcm KAT-684 T-004: mail's records. Amazon sends the mail and bills for it apart: 0.10
    # USD for 1,000 messages and nothing a month (its pricing page, 2026-12-25).
    "azurerm_dns_txt_record",
    "azurerm_dns_cname_record",
    "azurerm_dns_mx_record",
    # KAT-650 T-001: the Foundry resource bills only for what its deployments serve.
    "azurerm_cognitive_account",
    # tcm KAT-667 T-009: a project on it, which a Claude deployment is made under, bills
    # nothing of its own either.
    "azurerm_cognitive_account_project",
    "azurerm_federated_identity_credential",
    "azurerm_key_vault_secret",
    # tcm KAT-661 T-004: the app logs' collection. A table bills nothing of its own
    # (its plan sets its workspace's price, which the workspace's ingestion-plan tag
    # says), and neither does a data collection rule or its association: what they
    # collect is billed at the workspace.
    "azurerm_log_analytics_workspace_table",
    "azurerm_monitor_data_collection_rule",
    "azurerm_monitor_data_collection_rule_association",
    "azurerm_monitor_action_group",
    "azurerm_monitor_activity_log_alert",  # tcm KAT-695 T-003: Azure takes nothing for one
    "azurerm_monitor_diagnostic_setting",
    # tcm KAT-688 T-002: what comes with the machine that leads to the cluster. The machine and
    # its disk have a rule; a Bastion isn't in any plan, because a command makes it, and
    # neither is a visitor's door (tcm KAT-695 T-008).
    "azurerm_network_interface",
    "azurerm_network_security_group",
    "azurerm_subnet_network_security_group_association",
    "azurerm_virtual_machine_extension",
    "azurerm_postgresql_flexible_server_configuration",
    "azurerm_private_dns_zone_virtual_network_link",
    "azurerm_resource_group",
    "azurerm_role_assignment",
    "azurerm_role_definition",  # KAT-648 T-005: staging's switch
    "azurerm_storage_container",
    "azurerm_user_assigned_identity",
    "azurerm_virtual_network",
    "random_string",
    "time_sleep",
})

USAGE = {
    # KAT-650 T-001: Global Standard is pay-per-token (Retail Prices API, centralus,
    # 2026-11-08); reasoning tokens bill as output.
    "azurerm_cognitive_deployment": "tokens: gpt-6-luna 0.10 in and 0.50 out USD per million, no monthly fee",
    "azurerm_key_vault": "operations: a few cents per 10,000",
    "azurerm_storage_account": "gigabytes stored and operations",
    "azurerm_monitor_scheduled_query_rules_alert_v2": "each rule, by how often it runs",
}

# tcm KAT-667 T-009: azapi reaches what azurerm cannot yet (a Claude deployment, azurerm
# issue 31140). `azapi_resource` is one type for every Azure type, so a rule for it would
# price anything at all; each one is judged by the Azure type it makes instead, and an
# Azure type with no entry here is refused by name, as an unknown Terraform type is.
AZAPI_USAGE = {
    "Microsoft.CognitiveServices/accounts/deployments": "tokens: a Claude model at its Foundry price, no monthly fee",
}


class Refused(Exception):
    """A total that would be wrong. The message says what to fix."""


@dataclass
class Resource:
    address: str
    type: str
    after: dict


@dataclass
class Charge:
    address: str
    type: str
    label: str
    unit_price: float
    unit: str
    quantity_min: float
    quantity_max: float
    bound: str = "fixed"  # "fixed", or "up to" for a cost a cap bounds

    @property
    def monthly_min(self) -> float:
        return self.unit_price * self.quantity_min

    @property
    def monthly_max(self) -> float:
        return self.unit_price * self.quantity_max


@dataclass
class PriceBook:
    """Retail prices, from a recording or the live API, one response per filter."""

    recorded: dict | None = None
    fetched: dict = field(default_factory=dict)
    currencies: set = field(default_factory=set)

    def items(self, query: str) -> list:
        if self.recorded is not None:
            if query not in self.recorded:
                raise Refused(f"no recorded prices for: {query}")
            return self.recorded[query]
        if query not in self.fetched:
            self.fetched[query] = fetch(query)
        return self.fetched[query]

    def one(self, query: str, select, what: str, tiered: bool = False):
        """The single price `select` picks. With tiered=True, several tiers of one
        meter are expected and the highest is taken, so the figure is never low."""
        matches = [i for i in self.items(query) if select(i)]
        if not matches:
            raise Refused(f"no price for {what} (query: {query})")
        units = {(i["unitOfMeasure"], i["currencyCode"]) for i in matches}
        if len(units) > 1:
            raise Refused(f"{what} is priced in more than one unit or currency: {sorted(units)}")
        prices = sorted({float(i["retailPrice"]) for i in matches})
        if len(prices) > 1 and not tiered:
            raise Refused(f"{what} has {len(prices)} different prices ({prices}); a rule must say which one applies")
        unit, currency = units.pop()
        self.currencies.add(currency)
        return prices[-1], unit


def fetch(query: str) -> list:
    """Every page of one query. Retries a rate limit a bounded number of times."""
    url = f"{API}?{urllib.parse.urlencode({'$filter': query})}"
    items = []
    while url:
        for attempt in range(6):
            try:
                with urllib.request.urlopen(url, timeout=30) as response:
                    page = json.load(response)
                break
            except urllib.error.HTTPError as error:
                if error.code != 429 or attempt == 5:
                    raise
                time.sleep(4 * (attempt + 1))
        items.extend(page.get("Items", []))
        url = page.get("NextPageLink")
    return items


def quote(value: str) -> str:
    return value.replace("'", "''")


def region_of(resource: Resource) -> str:
    location = resource.after.get("location")
    if not location:
        raise Refused(f"{resource.address} has no region in the plan, so it cannot be priced")
    return location.replace(" ", "").lower()


# ── The rules: one per priced type ────────────────────────────────────────────

def linux_hour(size: str, region: str, what: str, book: PriceBook):
    """One hour of a Linux machine of this size, pay as you go, and its unit."""
    return book.one(
        f"serviceName eq 'Virtual Machines' and armRegionName eq '{region}' and armSkuName eq '{quote(size)}' and priceType eq 'Consumption'",
        # Azure writes "Cloud Services" in one series' product and "CloudServices" in the next.
        lambda i: "Windows" not in i["productName"] and "CloudServices" not in i["productName"].replace(" ", "")
        and "Spot" not in i["skuName"] and "Low Priority" not in i["skuName"],
        f"a {size} {what} (Linux, pay as you go)",
    )


def price_cluster(resource: Resource, book: PriceBook) -> list:
    region = region_of(resource)
    pool = resource.after["default_node_pool"][0]
    size = pool["vm_size"]
    if pool.get("auto_scaling_enabled"):
        fewest, most = pool["min_count"], pool["max_count"]
    else:
        fewest = most = pool["node_count"]
    node, unit = linux_hour(size, region, "node", book)
    charges = [Charge(resource.address, resource.type, f"{fewest}–{most} × {size} node", node, unit,
                      fewest * HOURS_PER_MONTH, most * HOURS_PER_MONTH)]

    tier = resource.after.get("sku_tier") or "Free"
    meter = {"Free": "FreeTierInfrastructureCost Uptime SLA", "Standard": "Standard Uptime SLA"}.get(tier)
    if meter is None:
        raise Refused(f"no rule prices the AKS {tier} tier")
    control, unit = book.one(
        f"serviceName eq 'Azure Kubernetes Service' and armRegionName eq '{region}' and priceType eq 'Consumption'",
        lambda i: i["meterName"] == meter,
        f"the AKS control plane, {tier} tier ({meter})",
    )
    charges.append(Charge(resource.address, resource.type, f"AKS control plane, {tier} tier", control, unit,
                          HOURS_PER_MONTH, HOURS_PER_MONTH))
    return charges + aks_own_network(resource, book, region)


def load_balancer_hour(book: PriceBook):
    """One hour of a Standard load balancer with up to five rules, and its unit."""
    meter = "Standard Included LB Rules and Outbound Rules"
    return book.one(
        "serviceName eq 'Load Balancer' and armRegionName eq 'Global' and priceType eq 'Consumption'",
        lambda i: i["skuName"] == "Standard" and i["meterName"] == meter,
        f"AKS's load balancer ({meter})",
    )


def price_subnet(resource: Resource, book: PriceBook) -> list:
    """A part of the network costs nothing. The gateway's own is there only where the gateway has
    a private address (modules/network), and for such a Service AKS makes a load balancer beside
    the cluster's: it bills by the hour, a stopped cluster included (tcm KAT-695 T-001)."""
    if not resource.address.endswith("azurerm_subnet.gateway[0]"):
        return []
    hourly, unit = load_balancer_hour(book)
    return [Charge(resource.address, resource.type, "the private gateway's own load balancer, outside the plan", hourly,
                   unit, HOURS_PER_MONTH, HOURS_PER_MONTH)]


def aks_own_network(resource: Resource, book: PriceBook, region: str) -> list:
    """What AKS makes in its own resource group, which no plan shows. With
    outbound_type "loadBalancer" (Azure's default, and modules/cluster's) it makes
    a Standard load balancer, which a public gateway's address sits on too, and one
    outbound address unless the profile says otherwise. Up to five rules are one
    price: the gateway's two and the way out's one are three. The data through it
    is billed by the gigabyte, like the internet traffic nothing here prices.
    A cluster whose control address is private has a private endpoint in the
    network for it, which bills by the hour too."""
    network = (resource.after.get("network_profile") or [{}])[0]
    sku = network.get("load_balancer_sku") or "standard"
    way_out = network.get("outbound_type") or "loadBalancer"
    if sku != "standard":
        raise Refused(f"no rule prices AKS's {sku} load balancer")
    if way_out != "loadBalancer":
        raise Refused(f"no rule prices AKS's outbound type {way_out}, which makes something else to bill")
    hourly, unit = load_balancer_hour(book)
    charges = [Charge(resource.address, resource.type, "AKS's own load balancer, outside the plan", hourly, unit,
                      HOURS_PER_MONTH, HOURS_PER_MONTH)]
    if resource.after.get("private_cluster_enabled"):
        meter = "Standard Private Endpoint"
        hourly, unit = book.one(
            "serviceName eq 'Virtual Network' and armRegionName eq 'Global' and productName eq 'Virtual Network Private Link' and priceType eq 'Consumption'",
            lambda i: i["meterName"] == meter,
            f"the control address inside the network ({meter})",
        )
        charges.append(Charge(resource.address, resource.type, "the control address inside the network, outside the plan",
                              hourly, unit, HOURS_PER_MONTH, HOURS_PER_MONTH))
    profile = (network.get("load_balancer_profile") or [{}])[0]
    if profile.get("outbound_ip_address_ids") or profile.get("outbound_ip_prefix_ids"):
        return charges  # the plan makes those addresses, and they are priced there
    count = profile.get("managed_outbound_ip_count") or 1
    meter = "Standard IPv4 Static Public IP"
    hourly, unit = book.one(ip_query(region), lambda i: i["meterName"] == meter, meter)
    charges.append(Charge(resource.address, resource.type, f"{count} × AKS's own outbound address, outside the plan",
                          hourly, unit, count * HOURS_PER_MONTH, count * HOURS_PER_MONTH))
    return charges


#: A Standard SSD is billed as the smallest of Azure's sizes that holds it (GiB, and its name).
STANDARD_SSD = ((4, "E1"), (8, "E2"), (16, "E3"), (32, "E4"), (64, "E6"), (128, "E10"))


def price_way_in(resource: Resource, book: PriceBook) -> list:
    """The machine that leads to the cluster (tcm KAT-688 T-002), and its disk, which bills
    while the machine sleeps too."""
    region = region_of(resource)
    size = resource.after["size"]
    hourly, unit = linux_hour(size, region, "machine", book)
    disk = resource.after["os_disk"][0]
    kind, holds = disk.get("storage_account_type"), disk.get("disk_size_gb")
    if holds is None:
        raise Refused(f"{resource.address} has a disk of no size in the plan, so it cannot be priced")
    billed = next(((size_gb, name) for size_gb, name in STANDARD_SSD if holds <= size_gb), None)
    if kind != "StandardSSD_LRS" or billed is None:
        raise Refused(f"no rule prices a {kind} disk of {holds} GiB")
    monthly, disk_unit = book.one(
        f"serviceName eq 'Storage' and armRegionName eq '{region}' and productName eq 'Standard SSD Managed Disks' and skuName eq '{billed[1]} LRS' and priceType eq 'Consumption'",
        lambda i: i["meterName"] == f"{billed[1]} LRS Disk",
        f"a Standard SSD of {billed[0]} GiB",
    )
    return [
        Charge(resource.address, resource.type, f"the machine that leads to the cluster, {size}", hourly, unit,
               HOURS_PER_MONTH, HOURS_PER_MONTH),
        Charge(resource.address, resource.type, f"its disk, {holds} GiB billed as {billed[0]}", monthly, disk_unit, 1, 1),
    ]


POSTGRES_PRODUCTS = {"B": "Azure Database for PostgreSQL Flexible Server Burstable BS Series Compute"}


def price_postgres(resource: Resource, book: PriceBook) -> list:
    region = region_of(resource)
    sku = resource.after["sku_name"]
    tier, _, size = sku.split("_", 2)
    product = POSTGRES_PRODUCTS.get(tier)
    if product is None:
        raise Refused(f"no rule prices the PostgreSQL tier {sku}")
    query = f"serviceName eq 'Azure Database for PostgreSQL' and armRegionName eq '{region}' and priceType eq 'Consumption'"
    compute, unit = book.one(query, lambda i: i["productName"] == product and i["skuName"].lower() == size.lower(),
                             f"PostgreSQL {size}")
    storage, storage_unit = book.one(
        query,
        lambda i: i["productName"] == "Azure Database for PostgreSQL Flex Server Storage" and i["meterName"] == "Storage Data Stored",
        "PostgreSQL storage",
    )
    gigabytes = resource.after.get("storage_mb", 32768) / 1024
    return [
        Charge(resource.address, resource.type, f"PostgreSQL {size}", compute, unit, HOURS_PER_MONTH, HOURS_PER_MONTH),
        Charge(resource.address, resource.type, f"PostgreSQL storage, {gigabytes:g} GB", storage, storage_unit, gigabytes, gigabytes),
    ]


def price_registry(resource: Resource, book: PriceBook) -> list:
    region = region_of(resource)
    sku = resource.after["sku"]
    daily, unit = book.one(
        f"serviceName eq 'Container Registry' and armRegionName eq '{region}' and priceType eq 'Consumption'",
        lambda i: i["meterName"] == f"{sku} Registry Unit",
        f"a {sku} registry",
    )
    return [Charge(resource.address, resource.type, f"Container registry, {sku}", daily, unit, DAYS_PER_MONTH, DAYS_PER_MONTH)]


def ip_query(region: str) -> str:
    return f"serviceName eq 'Virtual Network' and armRegionName eq '{region}' and productName eq 'IP Addresses' and priceType eq 'Consumption'"


def price_public_ip(resource: Resource, book: PriceBook) -> list:
    region = region_of(resource)
    meter = f"{resource.after['sku']} IPv4 {resource.after['allocation_method']} Public IP"
    hourly, unit = book.one(ip_query(region), lambda i: i["meterName"] == meter, meter)
    return [Charge(resource.address, resource.type, meter, hourly, unit, HOURS_PER_MONTH, HOURS_PER_MONTH)]


#: The plan a workspace's billable rows land on, and where its ingestion meter is
#: listed. A workspace says its plan with an `ingestion-plan` tag (tcm KAT-661 T-004:
#: modules/app-logs says "Basic", and its test holds the tag to its one table's plan);
#: one that says nothing is on Analytics, the plan every table starts on.
INGESTION_METERS = {
    "Analytics": ("Log Analytics", "Analytics Logs Data Ingestion", "Log Analytics ingestion"),
    "Basic": ("Azure Monitor", "Basic Logs Data Ingestion", "Basic logs ingestion"),
}


def price_log_workspace(resource: Resource, book: PriceBook) -> list:
    region = region_of(resource)
    cap = resource.after.get("daily_quota_gb")
    if cap is None or cap < 0:
        raise Refused(f"{resource.address} has no daily cap, so its cost has no upper bound")
    plan = (resource.after.get("tags") or {}).get("ingestion-plan", "Analytics")
    if plan not in INGESTION_METERS:
        raise Refused(f"{resource.address} says its rows land on the {plan!r} plan, and no rule here prices it")
    service, meter, what = INGESTION_METERS[plan]
    per_gb, unit = book.one(
        f"serviceName eq '{service}' and armRegionName eq '{region}' and priceType eq 'Consumption'",
        lambda i: i["meterName"] == meter,
        what,
        tiered=True,
    )
    gigabytes = cap * DAYS_PER_MONTH
    return [Charge(resource.address, resource.type, f"{what} at the {cap:g} GB daily cap", per_gb, unit,
                   gigabytes, gigabytes, bound="up to")]


def price_dns_zone(meter: str):
    def rule(resource: Resource, book: PriceBook) -> list:
        # Every commercial billing zone charges the same; the US Government cloud
        # does not, and is not where this runs.
        monthly, unit = book.one("serviceName eq 'Azure DNS' and priceType eq 'Consumption'",
                                 lambda i: i["meterName"] == meter and not i["armRegionName"].startswith("US Gov"),
                                 f"a DNS {meter.lower()}", tiered=True)
        return [Charge(resource.address, resource.type, f"DNS {meter.lower()}", monthly, unit, 1, 1)]
    return rule


RULES = {
    "azurerm_kubernetes_cluster": price_cluster,
    "azurerm_linux_virtual_machine": price_way_in,
    "azurerm_postgresql_flexible_server": price_postgres,
    "azurerm_container_registry": price_registry,
    "azurerm_public_ip": price_public_ip,
    "azurerm_subnet": price_subnet,
    "azurerm_log_analytics_workspace": price_log_workspace,
    "azurerm_private_dns_zone": price_dns_zone("Private Zone"),
    "azurerm_dns_zone": price_dns_zone("Public Zone"),
}


# ── Reading the plan, and the report ──────────────────────────────────────────

def resources_after_apply(plan: dict) -> list:
    """Every managed resource that exists once the plan is applied."""
    found = []
    for change in plan.get("resource_changes", []):
        if change.get("mode") != "managed":
            continue
        actions = change["change"]["actions"]
        if actions == ["delete"]:
            continue
        found.append(Resource(change["address"], change["type"], change["change"].get("after") or {}))
    return found


def azure_type(resource: Resource) -> str:
    """An azapi resource's Azure type without its API version, or '' for any other."""
    if resource.type != "azapi_resource":
        return ""
    return str(resource.after.get("type") or "").split("@", 1)[0]


def billed_by(resource: Resource):
    """Why a usage-priced resource has no figure, or None when it is not usage-priced."""
    if resource.type == "azapi_resource":
        return AZAPI_USAGE.get(azure_type(resource))
    return USAGE.get(resource.type)


def known(resource: Resource) -> bool:
    return resource.type in RULES or resource.type in FREE or billed_by(resource) is not None


def named(resource: Resource) -> str:
    """How a refusal names a resource: its type, and for azapi the Azure type it makes."""
    if resource.type == "azapi_resource":
        return f"azapi_resource ({azure_type(resource) or 'no Azure type'})"
    return resource.type


def price(plan: dict, book: PriceBook) -> dict:
    resources = resources_after_apply(plan)
    unknown = sorted({named(r) for r in resources if not known(r)})
    if unknown:
        raise Refused("no rule says how these are billed: " + ", ".join(unknown)
                      + ". Add each to RULES, USAGE, AZAPI_USAGE or FREE in scripts/price.py, with its reason.")
    charges = [c for r in resources if r.type in RULES for c in RULES[r.type](r, book)]
    if len(book.currencies) > 1:
        raise Refused(f"prices came in more than one currency: {sorted(book.currencies)}")
    charged = {c.address for c in charges}
    return {
        "currency": book.currencies.pop() if book.currencies else "USD",
        "monthly_minimum": round(sum(c.monthly_min for c in charges), 2),
        "monthly_maximum": round(sum(c.monthly_max for c in charges), 2),
        "charges": [
            {"address": c.address, "type": c.type, "label": c.label, "bound": c.bound, "unit_price": c.unit_price,
             "unit": c.unit, "monthly": round(c.monthly_min, 2), "monthly_max": round(c.monthly_max, 2)}
            for c in charges
        ],
        "usage_priced": [{"address": r.address, "type": r.type, "billed_by": billed_by(r)}
                         for r in resources if billed_by(r) is not None],
        "free": sum(1 for r in resources if billed_by(r) is None and r.address not in charged),
    }


def human(report: dict, ceiling: float | None) -> str:
    cur = report["currency"]
    lines = [f"What this plan costs a month ({cur}, pay as you go, {HOURS_PER_MONTH} hours):", ""]
    for c in report["charges"]:
        span = f"{c['monthly']:>9,.2f}" if c["monthly"] == c["monthly_max"] else f"{c['monthly']:,.2f}–{c['monthly_max']:,.2f}"
        prefix = "up to " if c["bound"] == "up to" else ""
        lines.append(f"  {prefix + span:>22}  {c['label']}  ({c['unit_price']:g} per {c['unit']})")
    lines += ["", f"  {report['monthly_minimum']:,.2f} {cur} a month with the fewest nodes, "
                  f"{report['monthly_maximum']:,.2f} {cur} with the most."]
    if report["usage_priced"]:
        lines += ["", "Billed by use, so not in the total:"]
        lines += [f"  {u['address']}: {u['billed_by']}" for u in report["usage_priced"]]
    lines += ["", f"Free: {report['free']} resources."]
    if ceiling is None:
        lines.append("Ceiling: none given. It is the founder's to set (KAT-648 §8 Q7).")
    elif report["monthly_maximum"] > ceiling:
        lines.append(f"This plan is over the ceiling: {report['monthly_maximum']:,.2f} {cur} at the most nodes, against {ceiling:,.2f}.")
    else:
        lines.append(f"Within the ceiling of {ceiling:,.2f} {cur}, even at the most nodes.")
    return "\n".join(lines)


def main(argv: list | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("plan", help="`terraform show -json tfplan` output")
    parser.add_argument("--ceiling", type=float, help="the monthly ceiling (KAT-648 §8 Q7); held against the most nodes")
    parser.add_argument("--json", action="store_true", help="print the report as JSON")
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--prices", help="recorded responses instead of the network")
    source.add_argument("--record", help="write the live responses used, in --prices's shape")
    args = parser.parse_args(argv)

    with open(args.plan, encoding="utf-8") as handle:
        plan = json.load(handle)
    recorded = None
    if args.prices:
        with open(args.prices, encoding="utf-8") as handle:
            recorded = json.load(handle)["responses"]
    book = PriceBook(recorded=recorded)

    try:
        report = price(plan, book)
    except Refused as refusal:
        print(f"Refused: {refusal}")
        return 2

    if args.record:
        with open(args.record, "w", encoding="utf-8") as handle:
            json.dump({"recorded": time.strftime("%Y-%m-%d") + f" from {API}", "responses": book.fetched},
                      handle, indent=1, sort_keys=True)

    over = args.ceiling is not None and report["monthly_maximum"] > args.ceiling
    if args.json:
        print(json.dumps({**report, "ceiling": args.ceiling, "over_ceiling": over}, indent=1))
    else:
        print(human(report, args.ceiling))
    return 1 if over else 0


if __name__ == "__main__":
    sys.exit(main())

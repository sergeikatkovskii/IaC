# KAT-648 T-005 — the committed values are placeholders, and a placeholder must
# fail rather than plan clean (this repository's second rule). Reads the committed
# terraform.tfvars as it stands.
mock_provider "azurerm" {
  # The provider still validates what a mock answers, so ids are shaped as Azure's.
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id       = "00000000-0000-0000-0000-000000000001"
      object_id       = "33333333-3333-3333-3333-333333333333"
      subscription_id = "00000000-0000-0000-0000-000000000000"
      client_id       = "55555555-5555-5555-5555-555555555555"
    }
  }

  mock_data "azurerm_subscription" {
    defaults = {
      display_name = "AZ1-TCM"
    }
  }
}

run "the_committed_values_cannot_be_applied" {
  command = plan

  expect_failures = [
    var.subscription_id,
    var.app_host,
    var.mcp_host,
    var.admin_host,
    var.acme_zone_name,
    var.operator_ip_ranges,
  ]
}

# KAT-648 T-005: the shape the founder approved for production (2026-11-07, "two
# reserved node"): two nodes, which he reserves for a year, PostgreSQL B1ms, and logs
# capped at 0.3 GB a day. Standard_E2as_v5 since 2026-12-09 (tcm KAT-671 T-008). With the
# reservation it is 201.08 USD a month, at most 226.27 with logs at the cap: AKS's own load
# balancer and outbound address are in it, and the way in (tcm KAT-688, 17.44). The two
# never-committed values are given here; the hosts stay placeholders until production's are
# answered.
run "the_committed_shape_is_two_reserved_nodes_and_the_smallest_database" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
    app_host           = "app.example.test"
    mcp_host           = "mcp.example.test"
    admin_host         = "admin.example.test"
    acme_zone_name     = "acme.example.test"
  }

  assert {
    condition     = var.node_vm_size == "Standard_E2as_v5" && var.node_min_count == 2 && var.node_max_count == 2
    error_message = "Two nodes, the size the reservation is bought for, and no third the reservation would not cover."
  }

  # tcm KAT-684 T-006 (AC4): production's pipeline reads staging's registry, never the
  # other way round. No identity is made for a reader here (tcm KAT-695 T-009).
  assert {
    condition     = module.katachi.registry_puller_names == tolist(["kubelet"]) && output.images_reader_client_id == null
    error_message = "Only production's own cluster reads production's registry."
  }

  assert {
    condition     = output.postgres_max_user_connections == 35 && var.log_daily_quota_gb == 0.3
    error_message = "PostgreSQL B1ms, whose 35 connections production's pools are sized for, and logs capped at 0.3 GB a day."
  }

  assert {
    condition     = output.ai_deployment_capacity == 250 && output.ai_model_default == "gpt-6-luna"
    error_message = "production's gpt-6-luna deployment takes 250 thousand tokens a minute, its subscription's whole Tier 1 pool for the model (KAT-650 FR10); it costs nothing."
  }
}

# tcm KAT-684 T-004: who sends the mail and from which address are the founder's answers
# (2026-12-25). Amazon's three values are typed once it knows the domain.
run "mail_comes_from_the_address_the_founder_chose" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
    app_host           = "app.example.test"
    mcp_host           = "mcp.example.test"
    admin_host         = "admin.example.test"
    acme_zone_name     = "acme.example.test"
    mail_dkim_values   = ["aaa111.dkim.amazonses.com", "bbb222.dkim.amazonses.com", "ccc333.dkim.amazonses.com"]
  }

  assert {
    condition     = output.mail_from == "donotreply@katachi.io" && output.smtp_host == "email-smtp.us-east-2.amazonaws.com"
    error_message = "production's mail comes from donotreply@katachi.io, through Amazon in Ohio."
  }

  assert {
    condition     = !module.katachi.mail_written_here
    error_message = "katachi.io is kept at GoDaddy: its records are printed, and none is written."
  }
}

# tcm KAT-688 §8 Q1, the founder on 2026-12-26: "only me for now". A second name in this
# environment's committed values is a second person who can open the way to its cluster.
run "nobody_but_whoever_applies_can_open_the_way_in" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
    app_host           = "app.example.test"
    mcp_host           = "mcp.example.test"
    admin_host         = "admin.example.test"
    acme_zone_name     = "acme.example.test"
  }

  assert {
    condition     = output.way_in_admin_object_ids == tolist(["33333333-3333-3333-3333-333333333333"])
    error_message = "The one who runs the apply, and nobody else."
  }

  assert {
    condition     = output.way_in_machine == "katachi-production-way-in" && output.way_in_network == "katachi-production-vnet" && output.way_in_bastion == "katachi-production-bastion"
    error_message = "The names reach tcm's environment.env."
  }
}

# tcm KAT-688 T-005 (FR14): which of GitHub's jobs run on the machine inside the network.
run "only_productions_two_workflows_run_on_its_machine" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
    app_host           = "app.example.test"
    mcp_host           = "mcp.example.test"
    admin_host         = "admin.example.test"
    acme_zone_name     = "acme.example.test"
  }

  assert {
    condition     = module.katachi.way_in_may_run == tolist(["sergeikatkovskii/tcm/.github/workflows/release-production.yml@refs/heads/main", "sergeikatkovskii/tcm/.github/workflows/first-boot-production.yml@refs/heads/main"])
    error_message = "A release and a first boot, from main and from nothing else, staging's own among it."
  }
}

# tcm KAT-695 (ARD-070): customers reach production from the internet, and staging isn't there.
run "production_answers_on_the_internet" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
    app_host           = "app.example.test"
    mcp_host           = "mcp.example.test"
    admin_host         = "admin.example.test"
    acme_zone_name     = "acme.example.test"
  }

  assert {
    condition     = output.gateway_ip_name == "katachi-production-gateway"
    error_message = "production's gateway has a public address."
  }

  assert {
    condition     = output.gateway_address == null && output.gateway_subnet_name == null
    error_message = "And no private one."
  }

  # tcm KAT-695 T-008: whoever visits production needs no door.
  assert {
    condition     = output.door == null && output.door_site == null
    error_message = "And no visitor's door."
  }

  # tcm KAT-695 T-006: which part of the network a program may call the database in.
  assert {
    condition     = output.database_cidr == "10.40.8.0/24"
    error_message = "tcm's environment.env gives the network rules the database's range."
  }
}

# tcm KAT-695 T-002 (ARD-070 §3): production's certificate is proved by a record too, so it's there
# before a name leads to the gateway. The product's domain is kept at GoDaddy, where a person types.
run "production_prints_the_certificates_records" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
    app_host           = "app.example.test"
    mcp_host           = "mcp.example.test"
    admin_host         = "admin.example.test"
    acme_zone_name     = "acme.example.test"
  }

  override_resource {
    target          = module.katachi.module.acme.azurerm_dns_zone.proofs
    override_during = plan
    values = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-production/providers/Microsoft.Network/dnsZones/acme.example.test"
      name_servers = ["ns1-01.azure-dns.com.", "ns2-01.azure-dns.net.", "ns3-01.azure-dns.org.", "ns4-01.azure-dns.info."]
    }
  }

  assert {
    condition     = strcontains(output.acme_records, "Type these where example.test's DNS is kept") && length(regexall("azure-dns", output.acme_records)) == 4 && length(regexall("_acme-challenge", output.acme_records)) == 2
    error_message = "Six records to type: four that hand the small zone over, and one for each of the two names."
  }

  assert {
    condition     = output.acme_zone_name == "acme.example.test"
    error_message = "ACME_ZONE in tcm's environment.env."
  }
}

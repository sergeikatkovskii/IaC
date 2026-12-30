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
      display_name = "AZ2-NonProd"
    }
  }
}

run "the_committed_values_cannot_be_applied" {
  command = plan

  # The addresses are answered (§8 Q2). What stays refused is what is never
  # committed: this repository is public.
  expect_failures = [
    var.subscription_id,
    var.operator_ip_ranges,
  ]
}

# KAT-648 T-005: the early shape the founder approved (2026-11-07), read from the
# committed values with the two that are never committed given here. B1ms's 35 user
# connections reach tcm's environment.env as DB_MAX_USER_CONNECTIONS, which its pool
# guard holds every pool to (tests/test_k8s_manifests.py).
run "the_committed_shape_is_one_node_and_the_smallest_database" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
  }

  assert {
    condition     = var.node_vm_size == "Standard_E2as_v5" && var.node_min_count == 1 && var.node_max_count == 1
    error_message = "One node, the size the malware scanner's signatures fit on (tcm KAT-671 T-008), which staging's overlay is sized for."
  }

  assert {
    condition     = output.postgres_max_user_connections == 35
    error_message = "staging's database is B1ms, whose 35 connections the pools are sized for."
  }

  assert {
    condition     = output.ai_deployment_capacity == 50 && output.ai_model_default == "gpt-6-luna"
    error_message = "staging's gpt-6-luna deployment takes 50 thousand tokens a minute, a few calls a minute, enough to test on (KAT-650 FR10); it costs nothing."
  }
}

# tcm KAT-695 T-009: a release to production copies the images that staging ran, as an identity of
# staging's own. No number of production's is typed here, so one apply is enough.
run "a_release_to_production_may_read_the_images" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
  }

  assert {
    condition     = module.katachi.registry_puller_names == tolist(["a-visitors-door", "kubelet", "productions-release"])
    error_message = "The cluster, a visitor's door, and production's release."
  }

  # Its number is known after the apply, and staging's environment.env carries it.
  assert {
    condition     = length(module.katachi.images_reader_principal_ids) == 1
    error_message = "One identity, made here."
  }
}

# tcm KAT-684 T-004: who sends the mail and from which address are the founder's answers
# (2026-12-25). Amazon's three values are typed once it knows the domain.
run "mail_comes_from_the_address_the_founder_chose" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
    mail_dkim_values   = ["aaa111.dkim.amazonses.com", "bbb222.dkim.amazonses.com", "ccc333.dkim.amazonses.com"]
  }

  assert {
    condition     = output.mail_from == "donotreply@staging.katachi.io" && output.smtp_host == "email-smtp.us-east-2.amazonaws.com"
    error_message = "staging's mail comes from donotreply@staging.katachi.io, through Amazon in Ohio."
  }

  assert {
    condition     = module.katachi.mail_written_here
    error_message = "The records go into the zone this subscription serves."
  }
}

# tcm KAT-688 §8 Q1, the founder on 2026-12-26: "only me for now". A second name in this
# environment's committed values is a second person who can open the way to its cluster.
run "nobody_but_whoever_applies_can_open_the_way_in" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
  }

  assert {
    condition     = output.way_in_admin_object_ids == tolist(["33333333-3333-3333-3333-333333333333"])
    error_message = "The one who runs the apply, and nobody else."
  }

  assert {
    condition     = output.way_in_machine == "katachi-staging-way-in" && output.way_in_network == "katachi-staging-vnet" && output.way_in_bastion == "katachi-staging-bastion"
    error_message = "The names reach tcm's environment.env."
  }
}

# tcm KAT-688 T-005 (FR14): which of GitHub's jobs run on the machine inside the network.
run "only_stagings_two_workflows_run_on_its_machine" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
  }

  assert {
    condition     = module.katachi.way_in_may_run == tolist(["sergeikatkovskii/tcm/.github/workflows/deploy.yml@refs/heads/*", "sergeikatkovskii/tcm/.github/workflows/first-boot.yml@refs/heads/*"])
    error_message = "A release and a first boot, from any branch: staging takes what is about to be merged too (tcm's staging-power.yml stays with GitHub's machines)."
  }
}

# tcm KAT-695 (ARD-070): staging is for us alone. A plan of this root that declared itself
# production would put it on the internet, and fails here.
run "nobody_reaches_staging_from_the_internet" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
  }

  assert {
    condition     = output.gateway_ip_name == "" && output.gateway_ip_resource_group == "" && output.gateway_ip_address == ""
    error_message = "staging's gateway has no public address."
  }

  assert {
    condition     = output.gateway_address == "10.40.9.84" && output.gateway_subnet_name == "katachi-staging-gateway"
    error_message = "It answers inside the network, and tcm's environment.env says where."
  }

  # tcm KAT-695 T-006: which part of the network a program may call the database in.
  assert {
    condition     = output.database_cidr == "10.40.8.0/24"
    error_message = "tcm's environment.env gives the network rules the database's range."
  }
}

# tcm KAT-695 T-008 (ARD-070 §8), the founder on 2026-12-29: on the days that the founder names, an
# investor uses staging through a web app that Microsoft runs, with its sign-in in front. A command
# makes it. What it needs is here from the first apply.
run "a_visitors_door_can_be_opened_here" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
  }

  override_resource {
    target          = module.katachi.random_string.suffix
    override_during = plan
    values          = { result = "ab12c" }
  }

  override_resource {
    target          = module.katachi.module.edge.azurerm_dns_zone.this
    override_during = plan
    values = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-staging/providers/Microsoft.Network/dnsZones/staging.katachi.io"
      name_servers = ["ns1-01.azure-dns.com."]
    }
  }

  override_resource {
    target          = module.katachi.module.door[0].azurerm_resource_group.this
    override_during = plan
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-staging-door" }
  }

  override_resource {
    target          = module.katachi.module.power[0].azurerm_user_assigned_identity.power
    override_during = plan
    values = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-staging/providers/Microsoft.ManagedIdentity/userAssignedIdentities/katachi-staging-power"
      principal_id = "22222222-0000-0000-0000-000000000001"
      client_id    = "22222222-0000-0000-0000-000000000003"
    }
  }

  assert {
    condition     = output.door == "katachi-staging-door" && output.door_site == "katachi-staging-door-ab12c"
    error_message = "tcm's environment.env says what the command makes, and where."
  }

  assert {
    condition     = module.katachi.door_taken_away_by == tolist(["22222222-0000-0000-0000-000000000001 in katachi-staging-door", "22222222-0000-0000-0000-000000000001 in staging.katachi.io"])
    error_message = "And the job that puts staging to sleep takes it away, with its name."
  }
}

# tcm KAT-695 T-002 (ARD-070 §3): Let's Encrypt can't visit a staging that isn't on the internet.
# Its certificate is proved by a record, in a small zone inside the one that is served here.
run "stagings_certificate_is_proved_in_a_zone_of_its_own" {
  command = plan

  variables {
    subscription_id    = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges = ["203.0.113.7"]
  }

  override_resource {
    target          = module.katachi.module.acme.azurerm_dns_zone.proofs
    override_during = plan
    values = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-staging/providers/Microsoft.Network/dnsZones/acme.staging.katachi.io"
      name_servers = ["ns1-01.azure-dns.com.", "ns2-01.azure-dns.net.", "ns3-01.azure-dns.org.", "ns4-01.azure-dns.info."]
    }
  }

  assert {
    condition     = output.acme_zone_name == "acme.staging.katachi.io" && strcontains(output.acme_records, "Written into the zone staging.katachi.io")
    error_message = "The committed values: nobody types anything for staging."
  }
}

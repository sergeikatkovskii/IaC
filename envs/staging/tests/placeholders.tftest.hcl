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

# tcm KAT-684 T-006: production's pipeline copies the images staging ran. Its id is known once
# production is applied, and is given beside the two values that are never committed.
run "productions_pipeline_may_read_the_images" {
  command = plan

  variables {
    subscription_id               = "00000000-0000-0000-0000-000000000000"
    operator_ip_ranges            = ["203.0.113.7"]
    registry_reader_principal_ids = { production-pipeline = "44444444-4444-4444-4444-444444444444" }
  }

  assert {
    condition     = module.katachi.registry_puller_names == tolist(["kubelet", "production-pipeline"])
    error_message = "What staging.local.tfvars gives reaches the registry."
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

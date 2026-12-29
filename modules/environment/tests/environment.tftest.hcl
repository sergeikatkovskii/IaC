# KAT-648 T-005 — one environment, composed. staging and production call this module
# with their own tfvars, so they differ by values and never by an edited copy.
mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id       = "00000000-0000-0000-0000-000000000001"
      object_id       = "33333333-3333-3333-3333-333333333333"
      subscription_id = "00000000-0000-0000-0000-000000000000"
      client_id       = "55555555-5555-5555-5555-555555555555"
    }
  }

  # KAT-648 T-005: the subscription the provider is pointed at, by its name.
  mock_data "azurerm_subscription" {
    defaults = {
      display_name = "AZ2-NonProd"
    }
  }
}

variables {
  environment           = "staging"
  subscription_name     = "AZ2-NonProd"
  location              = "centralus"
  resource_group_name   = "katachi-test"
  app_host              = "staging.example.test"
  mcp_host              = "mcp.staging.example.test"
  admin_host            = "admin.staging.example.test"
  acme_zone_name        = "acme.staging.example.test"
  operator_ip_ranges    = ["203.0.113.7"]
  alert_email_receivers = { oncall = "ops@example.test" }
  ai_capacity           = 50
  way_in_may_run        = ["deploy.yml@refs/heads/*"]
}

run "the_values_the_overlay_needs_come_out" {
  command = plan

  assert {
    condition     = output.app_host == "staging.example.test" && output.mcp_host == "mcp.staging.example.test"
    error_message = "The hosts reach environment.env as APP_HOST and MCP_HOST."
  }

  assert {
    condition     = output.admin_host == "admin.staging.example.test"
    error_message = "The operator console's host reaches environment.env as ADMIN_HOST (KAT-648 §8 Q2)."
  }

  assert {
    condition     = output.postgres_max_user_connections == 414
    error_message = "DB_MAX_USER_CONNECTIONS is the chosen tier's own figure."
  }

  assert {
    condition     = output.pod_cidr == "10.244.0.0/16"
    error_message = "TRUSTED_PROXY_CIDR is the pod range the gateway's pods live in (KAT-S9)."
  }

  assert {
    condition     = output.database_cidr == "10.40.8.0/24"
    error_message = "DATABASE_CIDR is the subnet that holds only the database (tcm KAT-695 T-006)."
  }

  assert {
    condition     = toset(keys(output.unit_client_ids)) == toset(["backend", "worker", "scheduler", "migrate", "redis", "db-bootstrap"])
    error_message = "Every unit's client id comes out, for its service account."
  }

  assert {
    condition     = output.postgres_admin_login == "katachiadmin"
    error_message = "DB_ADMIN_USER is the server administrator first boot signs in as."
  }
}

# KAT-648 T-004: first boot's database bootstrap makes the role DATABASE_URL names,
# which lives in the app vault — and the administrator's password in the admin one.
run "first_boot_reads_the_role_from_the_app_vault_and_the_password_from_the_admin_one" {
  command = plan

  assert {
    condition     = contains(module.vault_app.reader_names, "db-bootstrap")
    error_message = "db-bootstrap reads the app vault's database-url."
  }

  assert {
    condition     = toset(module.vault_admin.reader_names) == toset(["db-bootstrap"])
    error_message = "Only db-bootstrap reads the admin vault."
  }
}

run "the_environment_is_one_of_two" {
  command = plan

  variables {
    environment = "dev"
  }

  expect_failures = [var.environment]
}

run "a_placeholder_host_is_refused" {
  command = plan

  variables {
    app_host = "REPLACE"
  }

  expect_failures = [var.app_host]
}

# tcm KAT-679 (ARD-067): an environment gives the operator console's name to its overlay
# and to nothing public. A tunnel is the only way in.
run "the_console_has_no_public_name" {
  command = plan

  variables {
    dns_zone_name = "example.test"
  }

  assert {
    condition     = !contains(module.edge.public_hosts, "admin.staging.example.test")
    error_message = "No record names the console."
  }

  assert {
    condition     = output.admin_host == "admin.staging.example.test"
    error_message = "The overlay is still told where the console answers: environment.env's ADMIN_HOST."
  }
}

# tcm KAT-695 T-001 (ARD-070), the founder on 2026-12-28: "staging must replicate prod's setup as
# close as possible, but not reacheable for the enternet". The environment's name decides it, and
# no value does: a value can be typed wrong.
run "nobody_reaches_staging_from_the_internet" {
  command = plan

  variables {
    dns_zone_name = "example.test"
  }

  assert {
    condition     = output.gateway_ip_name == "" && output.gateway_ip_address == "" && length(module.edge.public_hosts) == 0
    error_message = "No public address, and no name that leads to one."
  }

  assert {
    condition     = output.gateway_address == "10.40.9.84" && output.gateway_subnet_name == "katachi-staging-gateway"
    error_message = "Its gateway answers inside the network: the first address Azure lets anybody use in the gateway's own subnet."
  }
}

# tcm KAT-695 T-003 (ARD-070 §4): a second wall. If a file of ours ever asked for a public address
# on staging, nobody would get in through it.
run "nothing_from_the_internet_reaches_stagings_nodes" {
  command = plan

  assert {
    condition = module.network.nodes_let_in == tolist([
      "100 nodes-to-nodes: any port of 10.40.0.0/22 from 10.40.0.0/22",
      "110 nodes-to-pods: any port of 10.244.0.0/16 from 10.40.0.0/22",
      "120 pods-to-pods: any port of 10.244.0.0/16 from 10.244.0.0/16",
      "200 the-machine-to-the-control-address: Tcp 443 of 10.40.0.0/22 from 10.40.9.64/28",
      "210 the-machine-to-the-gateway: Tcp 443, 80 of 10.40.9.84 from 10.40.9.64/28",
      "220 a-visitors-door-to-the-gateway: Tcp 443 of 10.40.9.84 from 10.40.9.96/28",
      "300 azures-health-checks: any port of anything from AzureLoadBalancer",
    ])
    error_message = "What the cluster itself needs, the small machine, a visitor's door, and Azure's own checks. A new road is a new line here."
  }
}

run "production_lets_in_two_ports_to_one_address" {
  command = plan

  variables {
    environment    = "production"
    node_min_count = 2
    node_max_count = 2
  }

  override_resource {
    target          = module.edge.azurerm_public_ip.gateway
    override_during = plan
    values = {
      id         = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/publicIPAddresses/katachi-production-gateway"
      ip_address = "203.0.113.10"
    }
  }

  assert {
    condition = module.network.nodes_let_in == tolist([
      "100 nodes-to-nodes: any port of 10.40.0.0/22 from 10.40.0.0/22",
      "110 nodes-to-pods: any port of 10.244.0.0/16 from 10.40.0.0/22",
      "120 pods-to-pods: any port of 10.244.0.0/16 from 10.244.0.0/16",
      "200 the-machine-to-the-control-address: Tcp 443 of 10.40.0.0/22 from 10.40.9.64/28",
      "300 azures-health-checks: any port of anything from AzureLoadBalancer",
      "400 the-internet-to-the-gateway: Tcp 443, 80 of 203.0.113.10 from Internet",
    ])
    error_message = "Customers reach the gateway's two ports, at its one address. A second address, made by mistake, leads nowhere here either."
  }
}

run "production_answers_on_the_internet" {
  command = plan

  variables {
    environment    = "production"
    dns_zone_name  = "example.test"
    node_min_count = 2
    node_max_count = 2
  }

  assert {
    condition     = output.gateway_ip_name == "katachi-production-gateway" && toset(module.edge.public_hosts) == toset(["staging.example.test", "mcp.staging.example.test"])
    error_message = "A public address, and the app's name and the MCP host's lead to it. Never the console's."
  }

  assert {
    condition     = output.gateway_address == null && output.gateway_subnet_name == null
    error_message = "It has no private address to name, so its environment.env says nothing of one."
  }
}

# tcm KAT-695 T-008 (ARD-070 §8), the founder on 2026-12-29: "A small web app that Microsoft runs,
# with Microsoft's sign-in built in, stands in front. Behind it is only the app, on staging's private
# network." Its parts that stay are here, and none of them is an address.
run "staging_has_a_visitors_door" {
  command = plan

  variables {
    dns_zone_name  = "staging.example.test"
    power_schedule = true
  }

  override_resource {
    target          = random_string.suffix
    override_during = plan
    values          = { result = "ab12c" }
  }

  override_resource {
    target          = module.edge.azurerm_dns_zone.this
    override_during = plan
    values = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/dnsZones/staging.example.test"
      name_servers = ["ns1-01.azure-dns.com."]
    }
  }

  override_resource {
    target          = module.door[0].azurerm_resource_group.this
    override_during = plan
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-staging-door" }
  }

  override_resource {
    target          = module.network.azurerm_subnet.door
    override_during = plan
    values          = { id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/virtualNetworks/katachi-staging-vnet/subnets/katachi-staging-door" }
  }

  override_resource {
    target          = module.power[0].azurerm_user_assigned_identity.power
    override_during = plan
    values = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/katachi-staging-power"
      principal_id = "22222222-0000-0000-0000-000000000001"
      client_id    = "22222222-0000-0000-0000-000000000003"
    }
  }

  assert {
    condition     = output.door == "katachi-staging-door" && output.door_site == "katachi-staging-door-ab12c"
    error_message = "What the command asks for reaches environment.env as DOOR and DOOR_SITE."
  }

  assert {
    condition     = module.door[0].lets_through == tolist(["out 443 to ${output.gateway_address}", "out 443 to AzureActiveDirectory"]) && basename(module.door[0].subnet_id) == output.door
    error_message = "From its own part of the network to staging's gateway, and to Microsoft's sign-in."
  }

  assert {
    condition     = module.door[0].taken_away_by == tolist(["22222222-0000-0000-0000-000000000001 in katachi-staging-door", "22222222-0000-0000-0000-000000000001 in staging.example.test"])
    error_message = "The night's identity, and nobody else's, takes it and its name away."
  }

  assert {
    condition     = module.registry.puller_names == tolist(["a-visitors-door", "kubelet"]) && module.registry.pusher_names == tolist(["pipeline"])
    error_message = "It runs the image that serves the app's pages, and pushes none."
  }
}

run "staging_without_a_schedule_or_a_zone_can_be_planned" {
  command = plan

  assert {
    condition     = length(module.door) == 1 && length(module.door[0].taken_away_by) == 0
    error_message = "Then nobody gets the right to take a door away, and the command makes none where it can't write the name."
  }
}

run "production_has_none" {
  command = plan

  variables {
    environment    = "production"
    dns_zone_name  = "example.test"
    node_min_count = 2
    node_max_count = 2
  }

  assert {
    condition     = length(module.door) == 0 && output.door == null && output.door_site == null && module.network.door_subnet_id == null
    error_message = "Customers reach production by itself. A second way to it would be one that nobody watches."
  }

  assert {
    condition     = module.registry.puller_names == tolist(["kubelet"])
    error_message = "And nobody but the cluster pulls its images."
  }
}

# tcm KAT-695 T-002 (ARD-070 §3): the issuer of certificates names one resource group, the
# cluster's, for the zone it writes to.
run "the_certificates_zone_is_in_the_clusters_group" {
  command = plan

  assert {
    condition     = module.acme.zone_resource_group == output.cluster_resource_group && output.acme_zone_name == "acme.staging.example.test"
    error_message = "ACME_ZONE and CLUSTER_RESOURCE_GROUP, side by side in environment.env, lead to one zone."
  }
}

run "cert_manager_signs_in_from_this_cluster_and_its_id_comes_out" {
  command = plan

  override_resource {
    target          = module.acme.azurerm_user_assigned_identity.cert_manager
    override_during = plan
    values = {
      id        = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/katachi-staging-cert-manager"
      client_id = "77777777-0000-0000-0000-000000000002"
    }
  }

  override_resource {
    target          = module.cluster.azurerm_kubernetes_cluster.this
    override_during = plan
    values = {
      id              = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ContainerService/managedClusters/katachi-staging-aks"
      private_fqdn    = "katachi-staging-abcd1234.00000000-0000-0000-0000-000000000002.privatelink.centralus.azmk8s.io"
      oidc_issuer_url = "https://centralus.oic.prod-aks.azure.com/00000000-0000-0000-0000-000000000001/a/"
    }
  }

  assert {
    condition     = output.cert_manager_client_id == "77777777-0000-0000-0000-000000000002"
    error_message = "The issuer signs in as this identity."
  }

  assert {
    condition     = module.acme.trusts == "https://centralus.oic.prod-aks.azure.com/00000000-0000-0000-0000-000000000001/a/"
    error_message = "And Azure takes this cluster's word for it, no other's."
  }
}

run "the_records_are_written_where_the_zone_is_served_here" {
  command = plan

  variables {
    dns_zone_name = "staging.example.test"
  }

  override_resource {
    target          = module.acme.azurerm_dns_zone.proofs
    override_during = plan
    values = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/dnsZones/acme.staging.example.test"
      name_servers = ["ns1-01.azure-dns.com.", "ns2-01.azure-dns.net.", "ns3-01.azure-dns.org.", "ns4-01.azure-dns.info."]
    }
  }

  assert {
    condition     = strcontains(output.acme_records, "Written into the zone staging.example.test")
    error_message = "Staging's own zone holds them, and nobody types anything."
  }
}

run "the_console_has_a_name_of_its_own" {
  command = plan

  variables {
    admin_host = "staging.example.test"
  }

  expect_failures = [var.admin_host]
}

run "a_placeholder_admin_host_is_refused" {
  command = plan

  variables {
    admin_host = "REPLACE"
  }

  expect_failures = [var.admin_host]
}

# KAT-648 T-005: four subscriptions, and az's default is not staging's. The
# subscription the provider is pointed at must be the one this environment names, or
# nothing is planned in it.
run "a_plan_in_another_subscription_is_refused" {
  command = plan

  variables {
    subscription_name = "AZ1-TCM"
  }

  expect_failures = [azurerm_resource_group.this]
}

# KAT-648 T-005: staging runs the Kubernetes minor minikube proved the manifests on,
# which the pipeline's kubectl matches; the patch channel keeps it current.
run "the_cluster_runs_the_minor_it_is_given" {
  command = plan

  variables {
    kubernetes_version = "1.35"
  }

  assert {
    condition     = module.cluster.kubernetes_version == "1.35"
    error_message = "environment's kubernetes_version reaches the cluster."
  }
}

# tcm KAT-688 T-001: the cluster's identity gets its right on the network itself. The ids are
# known at plan here, so modules/cluster's own check of vnet_id judges what it is handed.
run "the_cluster_is_handed_its_network_and_not_a_part_of_it" {
  command = plan

  override_resource {
    target          = module.network.azurerm_virtual_network.this
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/virtualNetworks/katachi-staging-vnet"
    }
  }

  override_resource {
    target          = module.network.azurerm_subnet.aks
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/virtualNetworks/katachi-staging-vnet/subnets/aks-nodes"
    }
  }

  assert {
    condition     = module.network.vnet_id != module.network.aks_subnet_id
    error_message = "The network and the nodes' part of it are two ids."
  }
}

# tcm KAT-684 T-004: mail through Amazon's service, from a domain of its own. The domain
# used to be the zone served here, so an environment whose DNS is elsewhere had no mail.
run "the_way_in_leads_to_this_environments_control_address" {
  command = plan

  override_resource {
    target          = module.cluster.azurerm_kubernetes_cluster.this
    override_during = plan
    values = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ContainerService/managedClusters/katachi-staging-aks"
      fqdn         = "katachi-staging-abcd1234.hcp.centralus.azmk8s.io"
      private_fqdn = "katachi-staging-abcd1234.00000000-0000-0000-0000-000000000002.privatelink.centralus.azmk8s.io"
    }
  }

  assert {
    condition     = module.way_in.leads_to == tolist(["katachi-staging-abcd1234.00000000-0000-0000-0000-000000000002.privatelink.centralus.azmk8s.io:443", "10.40.9.84:443"])
    error_message = "This environment's own control address, by its private name, and its gateway, which the internet doesn't reach."
  }

  assert {
    condition = module.way_in.lets_through == tolist([
      "in 22 from 10.40.9.0/26",
      "out 443 to 10.40.0.0/22",
      "out 443, 80 to 10.40.9.84",
      "out 443 to Internet",
    ])
    error_message = "Bastion's subnet in; the nodes' subnet, our own gateway and the internet out."
  }
}

# The machine asks its own environment's gateway, whichever address that has (tcm KAT-695).
run "the_machine_is_told_the_gateways_address" {
  command = plan

  variables {
    environment    = "production"
    node_min_count = 2
    node_max_count = 2
  }

  override_resource {
    target          = module.edge.azurerm_public_ip.gateway
    override_during = plan
    values = {
      id         = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/publicIPAddresses/katachi-production-gateway"
      ip_address = "203.0.113.10"
    }
  }

  assert {
    condition     = contains(module.way_in.lets_through, "out 443, 80 to 203.0.113.10")
    error_message = "Production's is the public one that Azure gave."
  }

  assert {
    condition     = length(module.way_in.leads_to) == 1
    error_message = "And nobody goes to it through the machine: there it leads to the control address alone."
  }
}

run "the_way_ins_names_come_out" {
  command = plan

  assert {
    condition     = output.way_in_machine == "katachi-staging-way-in" && output.way_in_network == "katachi-staging-vnet" && output.way_in_bastion == "katachi-staging-bastion"
    error_message = "A command on the Mac finds the machine and makes a Bastion by these (tcm's environment.env, WAY_IN_*)."
  }
}

# tcm KAT-688 §8 Q1, answered 2026-12-26: "only me for now".
run "whoever_applies_is_the_only_one_who_may_sign_in" {
  command = plan

  assert {
    condition     = output.way_in_admin_object_ids == tolist(["33333333-3333-3333-3333-333333333333"])
    error_message = "Nobody was named, so it is the one who runs the apply."
  }
}

run "the_ones_who_are_named_may_sign_in" {
  command = plan

  variables {
    way_in_admin_object_ids = ["66666666-6666-6666-6666-666666666666"]
  }

  assert {
    condition     = output.way_in_admin_object_ids == tolist(["66666666-6666-6666-6666-666666666666"])
    error_message = "They, and nobody by having run the apply."
  }
}

# tcm KAT-688 T-005: a release's part in the cluster runs on that machine.
run "the_machine_takes_this_environments_workflows_from_this_repository" {
  command = plan

  assert {
    condition     = output.way_in_may_run == tolist(["sergeikatkovskii/tcm/.github/workflows/deploy.yml@refs/heads/*"])
    error_message = "The ones this environment names, in the repository whose jobs sign in as its pipeline."
  }
}

run "the_pipeline_can_ask_whether_the_machine_is_awake" {
  command = plan

  override_resource {
    target          = module.way_in.azurerm_linux_virtual_machine.this
    override_during = plan
    values = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Compute/virtualMachines/katachi-staging-way-in"
      identity = { principal_id = "44444444-4444-4444-4444-444444444444" }
    }
  }

  override_resource {
    target          = module.cluster.azurerm_kubernetes_cluster.this
    override_during = plan
    values = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ContainerService/managedClusters/katachi-staging-aks"
      private_fqdn = "katachi-staging-abcd1234.00000000-0000-0000-0000-000000000002.privatelink.centralus.azmk8s.io"
    }
  }

  assert {
    condition     = module.identities.pipeline_may == tolist(["Azure Kubernetes Service Cluster User Role on katachi-staging-aks", "Reader on katachi-staging-way-in"])
    error_message = "Of this environment's own cluster and machine."
  }
}

run "mail_from_the_zone_served_here_has_its_records_in_it" {
  command = plan

  variables {
    dns_zone_name    = "staging.example.test"
    app_host         = "staging.example.test"
    mail_domain      = "staging.example.test"
    mail_dkim_values = ["aaa111.dkim.amazonses.com", "bbb222.dkim.amazonses.com", "ccc333.dkim.amazonses.com"]
  }

  assert {
    condition     = output.smtp_host == "email-smtp.us-east-2.amazonaws.com" && output.mail_from == "donotreply@staging.example.test"
    error_message = "Where and as whom to send reach environment.env as SMTP_HOST and MAIL_FROM."
  }

  assert {
    condition     = module.mail[0].written_here && strcontains(output.mail_records, "Written into the zone staging.example.test")
    error_message = "With the zone here, Terraform writes the records and nobody types one."
  }
}

run "mail_from_a_domain_kept_elsewhere_prints_its_records" {
  command = plan

  variables {
    mail_domain      = "example.test"
    mail_dkim_values = ["aaa111.dkim.amazonses.com", "bbb222.dkim.amazonses.com", "ccc333.dkim.amazonses.com"]
  }

  assert {
    condition     = output.mail_from == "donotreply@example.test" && !module.mail[0].written_here
    error_message = "An environment with no zone here sends mail all the same."
  }

  assert {
    condition     = strcontains(output.mail_records, "Type these where example.test's DNS is kept") && strcontains(output.mail_records, "aaa111._domainkey")
    error_message = "Its records come out for a person to type."
  }
}

run "no_mail_domain_means_no_mail" {
  command = plan

  assert {
    condition     = length(module.mail) == 0 && output.smtp_host == null && output.mail_from == null && output.mail_records == null
    error_message = "An environment with no mail domain makes no mail."
  }
}

# KAT-648 T-005, the founder's early shape (2026-11-07): staging may start on one node;
# production keeps two, so a node's upgrade or failure does not take it down.
run "staging_may_start_on_one_node" {
  command = plan

  variables {
    node_min_count = 1
    node_max_count = 1
  }
}

run "production_runs_on_two_nodes_at_least" {
  command = plan

  variables {
    environment    = "production"
    node_min_count = 1
    node_max_count = 1
  }

  expect_failures = [var.node_min_count]
}

# KAT-648 T-005: staging is turned off on a schedule and on demand (the founder,
# 2026-11-07), by a sign-in that may only read, start and stop (modules/power).
# Production is never turned off by a job nobody approves.
run "staging_can_be_turned_off_on_a_schedule" {
  command = plan

  variables {
    power_schedule = true
  }

  override_resource {
    target          = module.cluster.azurerm_kubernetes_cluster.this
    override_during = plan
    values = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ContainerService/managedClusters/katachi-staging-aks"
      private_fqdn = "katachi-staging-abcd1234.00000000-0000-0000-0000-000000000002.privatelink.centralus.azmk8s.io"
    }
  }

  override_resource {
    target          = module.database.azurerm_postgresql_flexible_server.this
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.DBforPostgreSQL/flexibleServers/katachi-staging-pg"
    }
  }

  override_resource {
    target          = module.way_in.azurerm_linux_virtual_machine.this
    override_during = plan
    values = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Compute/virtualMachines/katachi-staging-way-in"
      identity = { principal_id = "44444444-4444-4444-4444-444444444444" }
    }
  }

  assert {
    condition     = length(module.power) == 1
    error_message = "Staging gets the switch its schedule signs in as."
  }

  assert {
    condition     = tolist([for id in module.power[0].turns_off : basename(id)]) == tolist(["katachi-staging-aks", "katachi-staging-pg", "katachi-staging-way-in"])
    error_message = "Its cluster, its database and the machine that leads to the cluster (tcm KAT-688 T-003): what costs money by the hour."
  }
}

run "production_has_no_unattended_switch" {
  command = plan

  variables {
    environment    = "production"
    power_schedule = true
  }

  expect_failures = [var.power_schedule]
}

# tcm KAT-684 T-006 (AC4): production runs the images staging ran, so its pipeline copies
# them out of staging's registry. Reading is the one thing it may do there, and nothing of
# staging's reaches production's.
run "nobody_else_reads_a_registry_until_named" {
  command = plan

  assert {
    condition     = module.registry.puller_names == tolist(["a-visitors-door", "kubelet"]) && module.registry.pusher_names == tolist(["pipeline"])
    error_message = "The cluster pulls, a visitor's door runs one of the images (tcm KAT-695 T-008), and this environment's own pipeline pushes."
  }
}

run "productions_pipeline_reads_stagings_registry_and_pushes_nothing" {
  command = plan

  variables {
    registry_reader_principal_ids = { production-pipeline = "44444444-4444-4444-4444-444444444444" }
  }

  assert {
    condition     = module.registry.puller_names == tolist(["a-visitors-door", "kubelet", "production-pipeline"])
    error_message = "The pipeline that is named reads the images."
  }

  assert {
    condition     = module.registry.pusher_names == tolist(["pipeline"])
    error_message = "And pushes none: only staging's own pipeline does."
  }
}

run "nothing_outside_production_reads_its_registry" {
  command = plan

  variables {
    environment                   = "production"
    registry_reader_principal_ids = { staging-pipeline = "44444444-4444-4444-4444-444444444444" }
  }

  expect_failures = [var.registry_reader_principal_ids]
}

run "a_reader_cannot_take_the_clusters_place" {
  command = plan

  variables {
    registry_reader_principal_ids = { kubelet = "44444444-4444-4444-4444-444444444444" }
  }

  expect_failures = [var.registry_reader_principal_ids]
}

run "nor_a_visitors_doors" {
  command = plan

  variables {
    registry_reader_principal_ids = { a-visitors-door = "44444444-4444-4444-4444-444444444444" }
  }

  expect_failures = [var.registry_reader_principal_ids]
}

run "a_reader_is_named_by_its_object_id" {
  command = plan

  variables {
    registry_reader_principal_ids = { production-pipeline = "REPLACE" }
  }

  expect_failures = [var.registry_reader_principal_ids]
}

# KAT-418 T-003 (feature §8 Q7, the founder's "Recommendation accepted", 2026-11-07):
# the units that run storage code alone hold the storage role: the API, and the
# scheduler, whose nightly purge deletes files. The MCP host held it until KAT-654
# T-008 made it a relay that holds nothing (attach_evidence runs in the API). The
# worker's jobs are ping and deliver_webhook (tcm's test_the_worker_runs_no_storage_job,
# KAT-418 T-004, ties this list to the code); the migration Job's pod carries no
# workload identity; Redis and db-bootstrap never touch a file.
run "storage_is_reached_by_the_api_and_the_scheduler" {
  command = plan

  assert {
    condition     = toset(module.storage.holder_names) == toset(["backend", "scheduler"])
    error_message = "The API and the scheduler hold the storage role, and no other unit does: not the MCP host, which holds nothing (KAT-654 T-008)."
  }
}

run "the_worker_migrate_redis_and_the_mcp_host_hold_no_storage_role" {
  command = plan

  assert {
    condition     = length(setintersection(toset(module.storage.holder_names), toset(["worker", "migrate", "redis", "db-bootstrap", "mcp"]))) == 0
    error_message = "The worker, the migration Job, Redis, db-bootstrap and the MCP host run no storage code, so none holds a storage role, and a token stolen there reaches no file."
  }
}

# KAT-654 T-008: the MCP host is a relay that holds nothing, so it has no identity:
# no managed identity, no federated credential, no vault role, no storage role.
run "the_mcp_host_has_no_identity" {
  command = plan

  assert {
    condition     = !contains(keys(output.unit_client_ids), "mcp")
    error_message = "The MCP host holds nothing (KAT-654 T-008): it has no identity of its own."
  }
}

run "the_account_address_comes_out" {
  command = plan

  override_resource {
    target          = module.storage.azurerm_storage_account.this
    override_during = plan
    values = {
      id                    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Storage/storageAccounts/katachistgdataabcde"
      primary_blob_endpoint = "https://katachistgdataabcde.blob.core.windows.net/"
    }
  }

  assert {
    condition     = output.storage_blob_endpoint == "https://katachistgdataabcde.blob.core.windows.net/"
    error_message = "The account's address reaches environment.env as STORAGE_ACCOUNT_URL (scripts/overlay_values.py)."
  }
}

# KAT-650 T-001 (the founder's answers to §8, 2026-11-08: "GPT fist", "pt-6-luna",
# "global"): the plan's AI on Foundry. Only the backend's code makes a platform AI
# call, so it alone holds the role; tcm's test_only_the_backend_makes_a_platform_ai_call
# (KAT-650 T-002) ties this list to the code, and its message points here.
run "only_the_backend_calls_the_plans_ai" {
  command = plan

  assert {
    condition     = toset(module.foundry.holder_names) == toset(["backend"])
    error_message = "The backend holds the Foundry role, and no other unit does: no other unit's code makes a platform AI call."
  }
}

run "the_plans_ai_is_gpt_6_luna_and_its_address_comes_out" {
  command = plan

  override_resource {
    target          = random_string.suffix
    override_during = plan
    values = {
      result = "abcde"
    }
  }

  assert {
    condition     = output.ai_foundry_url == "https://kat-stg-ai-abcde.services.ai.azure.com/"
    error_message = "The resource's address reaches environment.env as AI_FOUNDRY_URL (scripts/overlay_values.py)."
  }

  assert {
    condition     = output.ai_model_default == "gpt-6-luna" && toset(module.foundry.deployment_names) == toset(["gpt-6-luna"])
    error_message = "One deployment, gpt-6-luna, the founder's answer to §8 Q2, and it is the default: AI_MODEL_DEFAULT."
  }

  assert {
    condition     = output.ai_deployment_capacity == 50
    error_message = "The capacity given is the deployment's: a rate limit in thousands of tokens a minute, which costs nothing (FR10)."
  }
}

run "a_capacity_below_one_is_refused_here_too" {
  command = plan

  variables {
    ai_capacity = 0
  }

  expect_failures = [var.ai_capacity]
}

# tcm KAT-661 T-004: the app's own logs are collected only when asked, and then
# into a workspace of their own, never the audit log's.
run "app_logs_are_not_collected_until_asked" {
  command = plan

  assert {
    condition     = length(module.app_logs) == 0
    error_message = "With collect_app_logs off nothing of the app logs is planned: no workspace, no rule, no alert."
  }

  assert {
    condition     = module.cluster.container_log_workspace_id == null
    error_message = "With collect_app_logs off the cluster runs no monitoring add-on."
  }
}

run "asked_app_logs_go_to_their_own_workspace_and_never_the_audit_logs" {
  command = plan

  variables {
    collect_app_logs       = true
    app_log_daily_quota_gb = 0.1
  }

  # Each workspace's id known at plan, so where the add-on writes can be compared.
  override_resource {
    target          = module.logs.azurerm_log_analytics_workspace.this
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.OperationalInsights/workspaces/katachi-staging-logs"
    }
  }

  override_resource {
    target          = module.app_logs[0].azurerm_log_analytics_workspace.app
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.OperationalInsights/workspaces/katachi-staging-app-logs"
    }
  }

  assert {
    condition     = length(module.app_logs) == 1 && module.app_logs[0].name == "katachi-staging-app-logs"
    error_message = "With collect_app_logs on, the app logs' own workspace is planned."
  }

  assert {
    condition     = module.cluster.container_log_workspace_id == module.app_logs[0].workspace_id
    error_message = "The cluster's add-on writes to the app logs' own workspace."
  }

  assert {
    condition     = module.cluster.container_log_workspace_id != module.logs.workspace_id
    error_message = "App logs never go to the workspace that holds the audit log: their volume would spend its cap."
  }
}

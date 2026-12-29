# KAT-648 T-005 — the public address the gateway answers on, where it has one (tcm KAT-695).
mock_provider "azurerm" {}

variables {
  name                 = "katachi-test-gateway"
  resource_group_name  = "katachi-test"
  location             = "centralus"
  app_host             = "staging.example.test"
  mcp_host             = "mcp.staging.example.test"
  public               = true
  cluster_principal_id = "44444444-4444-4444-4444-444444444444"
}

run "the_address_is_static" {
  command = plan

  assert {
    condition     = azurerm_public_ip.gateway[0].allocation_method == "Static" && azurerm_public_ip.gateway[0].sku == "Standard"
    error_message = "A static Standard address, so DNS never points at somebody else's machine."
  }

  assert {
    condition     = azurerm_role_assignment.cluster_network[0].role_definition_name == "Network Contributor" && azurerm_role_assignment.cluster_network[0].principal_id == "44444444-4444-4444-4444-444444444444"
    error_message = "The cluster may attach its load balancer to this address."
  }
}

run "no_zone_until_one_is_named" {
  command = plan

  assert {
    condition     = length(azurerm_dns_zone.this) == 0 && length(azurerm_dns_a_record.host) == 0
    error_message = "With no zone named (KAT-648 §8 Q2 open), nothing is created in DNS."
  }
}

# tcm KAT-695 T-001 (ARD-070): staging isn't on the internet. Its gateway answers on an address
# inside the network, so there is no public one to make, and no name leads anywhere.
run "a_private_gateway_has_no_public_address_and_no_record" {
  command = plan

  variables {
    public        = false
    dns_zone_name = "example.test"
  }

  assert {
    condition     = length(azurerm_public_ip.gateway) == 0 && length(azurerm_role_assignment.cluster_network) == 0
    error_message = "No public address, and so no right on one either."
  }

  assert {
    condition     = length(azurerm_dns_a_record.host) == 0 && length(output.public_hosts) == 0
    error_message = "No name of a private gateway has an address in the public DNS."
  }

  assert {
    condition     = length(azurerm_dns_zone.this) == 1 && output.zone_name == "example.test"
    error_message = "The zone stays: the mail's records are in it, and the certificate's."
  }

  assert {
    condition     = output.ip_name == "" && output.ip_resource_group == "" && output.ip_address == ""
    error_message = "What isn't there is said to be empty, so nobody copies a name of nothing."
  }
}

run "a_public_gateway_has_both" {
  command = plan

  variables {
    dns_zone_name = "example.test"
  }

  assert {
    condition     = length(azurerm_public_ip.gateway) == 1 && length(azurerm_role_assignment.cluster_network) == 1 && length(azurerm_dns_a_record.host) == 2
    error_message = "One address, the cluster's right on it, and a record for each of the two hosts."
  }

  assert {
    condition     = output.ip_name == "katachi-test-gateway" && output.ip_resource_group == "katachi-test"
    error_message = "The inventory copies these two."
  }
}

# The app and the MCP host each get an alias record in the named zone, and nothing else
# does. The operator console has no public address (tcm KAT-679, ARD-067), so a name for
# it here would only tell a stranger that there is one.
run "no_record_names_the_console" {
  command = plan

  variables {
    dns_zone_name = "example.test"
  }

  assert {
    condition     = length(azurerm_dns_zone.this) == 1 && toset([for r in azurerm_dns_a_record.host : r.name]) == toset(["staging", "mcp.staging"])
    error_message = "The zone names the app and the MCP host alone: ${join(", ", [for r in azurerm_dns_a_record.host : r.name])}."
  }

  assert {
    condition     = toset(output.public_hosts) == toset(["staging.example.test", "mcp.staging.example.test"])
    error_message = "The names with a public record are the app's and the MCP host's."
  }
}

run "a_host_outside_the_zone_is_refused" {
  command = plan

  variables {
    dns_zone_name = "example.test"
    app_host      = "staging.other.test"
  }

  expect_failures = [var.app_host]
}

# tcm KAT-695 T-002 (ARD-070 §3) — Let's Encrypt gives a gateway its certificate without visiting
# it. The proof is a record in a small zone that holds nothing else, so what writes the proof can
# write nothing that matters.
mock_provider "azurerm" {}

variables {
  name_prefix         = "katachi-test"
  resource_group_name = "katachi-test"
  resource_group_id   = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test"
  location            = "centralus"
  zone_name           = "acme.staging.example.test"
  parent_zone_name    = "staging.example.test"
  oidc_issuer_url     = "https://centralus.oic.prod-aks.azure.com/00000000-0000-0000-0000-000000000001/a/"
  hosts = {
    app = "staging.example.test"
    mcp = "mcp.staging.example.test"
  }
}

override_resource {
  target          = azurerm_dns_zone.proofs
  override_during = plan
  values = {
    id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/dnsZones/acme.staging.example.test"
    name_servers = ["ns1-01.azure-dns.com.", "ns2-01.azure-dns.net.", "ns3-01.azure-dns.org.", "ns4-01.azure-dns.info."]
  }
}

override_resource {
  target          = azurerm_user_assigned_identity.cert_manager
  override_during = plan
  values = {
    id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ManagedIdentity/userAssignedIdentities/katachi-test-cert-manager"
    principal_id = "77777777-0000-0000-0000-000000000001"
    client_id    = "77777777-0000-0000-0000-000000000002"
  }
}

run "it_may_write_one_kind_of_record_in_one_small_zone" {
  command = plan

  assert {
    condition = one(azurerm_role_definition.certificate_records.permissions).actions == tolist([
      "Microsoft.Network/dnszones/read",
      "Microsoft.Network/dnszones/TXT/read",
      "Microsoft.Network/dnszones/TXT/write",
      "Microsoft.Network/dnszones/TXT/delete",
    ])
    error_message = "Four rights, word for word. Azure's own role, DNS Zone Contributor, also writes addresses and mail."
  }

  assert {
    condition     = length(one(azurerm_role_definition.certificate_records.permissions).data_actions) == 0 && length(one(azurerm_role_definition.certificate_records.permissions).not_actions) == 0
    error_message = "And nothing said another way."
  }

  assert {
    condition     = azurerm_role_assignment.cert_manager.scope == azurerm_dns_zone.proofs.id && azurerm_role_assignment.cert_manager.principal_id == "77777777-0000-0000-0000-000000000001" && azurerm_role_assignment.cert_manager.principal_type == "ServicePrincipal"
    error_message = "Given in the small zone, to cert-manager, and nowhere else."
  }

  assert {
    condition     = azurerm_role_definition.certificate_records.assignable_scopes == tolist(["/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test"])
    error_message = "Nobody can give it in another environment."
  }
}

run "only_cert_manager_can_use_it" {
  command = plan

  assert {
    condition     = azurerm_federated_identity_credential.cert_manager.subject == "system:serviceaccount:cert-manager:cert-manager"
    error_message = "The one program of the cluster that asks for certificates."
  }

  assert {
    condition     = azurerm_federated_identity_credential.cert_manager.issuer == var.oidc_issuer_url && one(azurerm_federated_identity_credential.cert_manager.audience) == "api://AzureADTokenExchange"
    error_message = "This cluster's own word for who is asking, and no password anywhere."
  }

  assert {
    condition     = output.client_id == "77777777-0000-0000-0000-000000000002"
    error_message = "The issuer names the identity by this id."
  }
}

run "each_name_has_a_record_of_its_own" {
  command = plan

  assert {
    condition = { for r in azurerm_dns_cname_record.proof : r.name => r.record } == {
      "_acme-challenge"     = "app.acme.staging.example.test"
      "_acme-challenge.mcp" = "mcp.acme.staging.example.test"
    }
    error_message = "Let's Encrypt may ask about both names at once, and neither answer may take the other's place."
  }

  assert {
    condition     = length(azurerm_dns_ns_record.proofs) == 1 && azurerm_dns_ns_record.proofs[0].name == "acme" && toset(azurerm_dns_ns_record.proofs[0].records) == toset(azurerm_dns_zone.proofs.name_servers)
    error_message = "The zone above hands the small one over to Azure's four servers."
  }

  assert {
    condition     = toset([for r in concat(values(azurerm_dns_cname_record.proof), azurerm_dns_ns_record.proofs) : r.zone_name]) == toset(["staging.example.test"])
    error_message = "All of them are in the zone above. The small one starts empty."
  }

  assert {
    condition     = strcontains(output.records_to_read, "Written into the zone staging.example.test")
    error_message = "Nobody types a record that is there already."
  }
}

# Production: katachi.io is kept at GoDaddy.
run "where_the_dns_is_elsewhere_the_records_are_printed" {
  command = plan

  variables {
    zone_name        = "acme.example.test"
    parent_zone_name = ""
    hosts = {
      app = "app.example.test"
      mcp = "mcp.example.test"
    }
  }

  assert {
    condition     = length(azurerm_dns_cname_record.proof) + length(azurerm_dns_ns_record.proofs) == 0
    error_message = "No record is made for a domain whose DNS is somewhere else."
  }

  assert {
    condition = jsonencode(output.records) == jsonencode([
      { name = "acme", type = "NS", value = "ns1-01.azure-dns.com" },
      { name = "acme", type = "NS", value = "ns2-01.azure-dns.net" },
      { name = "acme", type = "NS", value = "ns3-01.azure-dns.org" },
      { name = "acme", type = "NS", value = "ns4-01.azure-dns.info" },
      { name = "_acme-challenge.app", type = "CNAME", value = "app.acme.example.test" },
      { name = "_acme-challenge.mcp", type = "CNAME", value = "mcp.acme.example.test" },
    ])
    error_message = "Six records, each with its name, its type and its value, written the way GoDaddy takes them: without the domain in the name, and without a dot at the end."
  }

  assert {
    condition     = strcontains(output.records_to_read, "Type these where example.test's DNS is kept") && alltrue([for r in output.records : strcontains(output.records_to_read, r.value)])
    error_message = "What a person reads says what to do with the records, and leaves none out."
  }
}

run "a_zone_of_another_name_is_not_the_one_above" {
  command = plan

  variables {
    parent_zone_name = "example.test"
  }

  assert {
    condition     = length(azurerm_dns_cname_record.proof) + length(azurerm_dns_ns_record.proofs) == 0 && strcontains(output.records_to_read, "Type these where staging.example.test's DNS is kept")
    error_message = "A record is written only into the zone it belongs to. For any other the person is told to type it."
  }
}

run "a_placeholder_zone_is_refused" {
  command = plan

  variables {
    zone_name = "REPLACE-acme.the-products-domain"
  }

  expect_failures = [var.zone_name]
}

run "a_name_the_zone_above_does_not_hold_is_refused" {
  command = plan

  variables {
    hosts = {
      app = "staging.example.test"
      mcp = "mcp.another.test"
    }
  }

  expect_failures = [var.hosts]
}

# Whoever holds the identity can prove any name that is in the zone it writes to.
run "the_small_zone_holds_none_of_our_names" {
  command = plan

  variables {
    zone_name        = "staging.example.test"
    parent_zone_name = "example.test"
  }

  expect_failures = [var.hosts]
}

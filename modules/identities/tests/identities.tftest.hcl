# KAT-648 T-005 — who signs in as what.
mock_provider "azurerm" {}

variables {
  name_prefix         = "katachi-test"
  resource_group_name = "katachi-test"
  location            = "centralus"
  oidc_issuer_url     = "https://oidc.example.test/tenant/cluster/"
  cluster_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ContainerService/managedClusters/aks"
  machine_id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Compute/virtualMachines/katachi-test-way-in"
  github_repository   = "sergeikatkovskii/tcm"
  github_environment  = "staging"
}

run "each_unit_is_federated_to_exactly_its_own_service_account" {
  command = plan

  assert {
    condition     = length(azurerm_federated_identity_credential.unit) == 5 && alltrue([for u, c in azurerm_federated_identity_credential.unit : c.subject == "system:serviceaccount:tcm-system:${u}"])
    error_message = "backend, worker, scheduler, migrate and redis each sign in as their own service account in tcm-system, and nothing else. The MCP host has no identity (KAT-654 T-008)."
  }

  assert {
    condition     = alltrue([for c in azurerm_federated_identity_credential.unit : length(c.audience) == 1 && c.audience[0] == "api://AzureADTokenExchange" && c.issuer == "https://oidc.example.test/tenant/cluster/"])
    error_message = "Each credential trusts only this cluster's issuer, for the token-exchange audience."
  }
}

run "first_boot_closed_means_the_bootstrap_cannot_sign_in" {
  command = plan

  assert {
    condition     = length(azurerm_federated_identity_credential.db_bootstrap) == 0
    error_message = "Anything that can start a pod in tcm-system can start it as db-bootstrap, which can read the administrator's password. Its sign-in exists only while first boot is open."
  }
}

run "first_boot_open_lets_the_bootstrap_sign_in" {
  command = plan

  variables {
    first_boot_open = true
  }

  assert {
    condition     = length(azurerm_federated_identity_credential.db_bootstrap) == 1 && azurerm_federated_identity_credential.db_bootstrap[0].subject == "system:serviceaccount:tcm-system:db-bootstrap"
    error_message = "During first boot, db-bootstrap signs in as its own service account."
  }
}

run "the_pipeline_signs_in_only_from_its_environment" {
  command = plan

  assert {
    condition     = azurerm_federated_identity_credential.pipeline.subject == "repo:sergeikatkovskii/tcm:environment:staging" && azurerm_federated_identity_credential.pipeline.issuer == "https://token.actions.githubusercontent.com"
    error_message = "Only a GitHub job in the repository's staging environment, which needs the founder's approval, signs in as the pipeline."
  }
}

# KAT-648 T-005: inside the cluster the pipeline holds the one release Role, bound by a
# person with setup.yml (tcm k8s/setup/<env>/release.yaml), and no Azure role at all:
# Azure's "AKS RBAC Writer" also reads every Secret in the namespace, and cannot write
# the custom kinds a release applies without a custom role and preview ABAC
# conditions. One Azure role fetches its sign-in configuration. With the other it asks whether the
# machine that its last part runs on is awake (tcm KAT-688 T-005).
run "the_pipelines_two_azure_roles_change_nothing" {
  command = plan

  assert {
    condition     = output.pipeline_may == tolist(["Azure Kubernetes Service Cluster User Role on aks", "Reader on katachi-test-way-in"])
    error_message = "The pipeline holds two Azure roles, and neither can change anything. Its rights inside the cluster are the release Role, which a person binds (setup.yml)."
  }

  assert {
    condition     = azurerm_role_assignment.pipeline["cluster_user"].role_definition_name == "Azure Kubernetes Service Cluster User Role" && azurerm_role_assignment.pipeline["cluster_user"].scope == "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.ContainerService/managedClusters/aks"
    error_message = "At cluster scope the pipeline may only fetch its sign-in configuration."
  }

  assert {
    condition     = azurerm_role_assignment.pipeline["machine_reader"].role_definition_name == "Reader" && azurerm_role_assignment.pipeline["machine_reader"].scope == var.machine_id
    error_message = "It sees that one machine: it can't sign in there, start it or run anything on it."
  }
}

# tcm KAT-695 T-009: a release to production takes the images that staging ran. Its own identity is of
# another tenant, where Azure can give it no right. So staging has one for it.
run "another_environments_release_fetches_images_as_an_identity_of_ours" {
  command = plan

  variables {
    images_for = "production"
  }

  assert {
    condition     = length(azurerm_user_assigned_identity.images_reader) == 1 && azurerm_user_assigned_identity.images_reader[0].name == "katachi-test-images-reader"
    error_message = "One identity more, by a name that says what it is for."
  }

  assert {
    condition     = length(azurerm_federated_identity_credential.images_reader) == 1 && azurerm_federated_identity_credential.images_reader[0].subject == "repo:sergeikatkovskii/tcm:environment:production"
    error_message = "Only a GitHub job in the repository's production environment, which main alone may use, signs in as it."
  }

  assert {
    condition     = azurerm_federated_identity_credential.images_reader[0].issuer == "https://token.actions.githubusercontent.com" && azurerm_federated_identity_credential.images_reader[0].audience == tolist(["api://AzureADTokenExchange"])
    error_message = "It trusts GitHub's tokens for that exchange, and nobody else's."
  }

  assert {
    condition     = output.pipeline_may == tolist(["Azure Kubernetes Service Cluster User Role on aks", "Reader on katachi-test-way-in"]) && length(output.images_reader_principal_ids) == 1
    error_message = "It holds none of the pipeline's roles. What it may do is said where the registry is."
  }
}

run "without_one_nobody_elses_job_signs_in_here" {
  command = plan

  assert {
    condition     = length(azurerm_user_assigned_identity.images_reader) == 0 && length(azurerm_federated_identity_credential.images_reader) == 0
    error_message = "An environment whose images nobody takes has no such identity."
  }

  assert {
    condition     = output.images_reader_client_id == null && length(output.images_reader_principal_ids) == 0
    error_message = "And names none."
  }
}

run "nobody_takes_productions_images" {
  command = plan

  variables {
    github_environment = "production"
    images_for         = "production"
  }

  expect_failures = [var.images_for]
}

run "and_staging_takes_nobodys" {
  command = plan

  variables {
    images_for = "staging"
  }

  expect_failures = [var.images_for]
}

run "every_identity_has_a_client_id_out" {
  command = plan

  assert {
    condition     = toset(keys(output.unit_client_ids)) == toset(["backend", "worker", "scheduler", "migrate", "redis", "db-bootstrap"])
    error_message = "Each unit, and db-bootstrap, has an identity whose client id reaches the overlay; KAT-648 T-003 added migrate and redis, which read the vault too."
  }
}

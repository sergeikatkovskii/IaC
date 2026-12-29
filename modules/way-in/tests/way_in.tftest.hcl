# tcm KAT-688 T-002 and T-005 — the one machine Azure's Bastion leads to, and where a release's
# part in the cluster runs. Each run holds one thing the feature promises: nobody else can reach
# it, it leads to the control address alone, the only thing it may do in Azure is take a Bastion
# away, and it takes the named workflows of one repository.
mock_provider "azurerm" {
  # Azure gives these. They are given at plan, so that what names them can be read, and shaped
  # as Azure's, because the provider still validates what a mock answers.
  mock_resource "azurerm_role_definition" {
    override_during = plan
    defaults = {
      role_definition_resource_id = "/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.Authorization/roleDefinitions/11111111-0000-0000-0000-000000000001"
    }
  }

  # The one group this module makes: the address's.
  mock_resource "azurerm_resource_group" {
    override_during = plan
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test-bastion"
    }
  }

  mock_resource "azurerm_network_security_group" {
    override_during = plan
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/networkSecurityGroups/katachi-test-way-in"
    }
  }

  mock_resource "azurerm_network_interface" {
    override_during = plan
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/networkInterfaces/katachi-test-way-in"
    }
  }

  mock_resource "azurerm_linux_virtual_machine" {
    override_during = plan
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Compute/virtualMachines/katachi-test-way-in"
      identity = {
        principal_id = "44444444-4444-4444-4444-444444444444"
      }
    }
  }
}

variables {
  name_prefix           = "katachi-test"
  resource_group_name   = "katachi-test"
  resource_group_id     = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test"
  location              = "centralus"
  subnet_id             = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/katachi-test/providers/Microsoft.Network/virtualNetworks/katachi-test-vnet/subnets/katachi-test-way-in"
  bastion_subnet_prefix = "10.40.9.0/26"
  cluster_subnet_prefix = "10.40.0.0/22"
  gateway_address       = "203.0.113.10"
  public_gateway        = true
  control_address       = "katachi-test-abc12345.22222222-0000-0000-0000-000000000001.privatelink.centralus.azmk8s.io"
  admin_object_ids      = ["33333333-3333-3333-3333-333333333333"]
  github_repository     = "somebody/something"
  may_run               = ["deploy.yml@refs/heads/*", "first-boot.yml@refs/heads/main"]
}

run "it_has_no_public_address" {
  command = plan

  assert {
    condition     = length(azurerm_network_interface.this.ip_configuration) == 1 && one(azurerm_network_interface.this.ip_configuration).public_ip_address_id == null
    error_message = "The machine has one address, inside the network."
  }

  assert {
    condition     = azurerm_linux_virtual_machine.this.network_interface_ids == tolist([azurerm_network_interface.this.id])
    error_message = "And one way onto the network."
  }
}

run "only_bastion_may_knock" {
  command = plan

  assert {
    condition = toset([for r in azurerm_network_security_group.this.security_rule :
      "${r.priority} ${r.access} ${r.protocol} ${r.source_address_prefix}:${r.source_port_range} > ${r.destination_address_prefix}:${r.destination_port_range}" if r.direction == "Inbound"
      ]) == toset([
      "100 Allow Tcp 10.40.9.0/26:* > *:22",
      "4096 Deny * *:* > *:*",
    ])
    error_message = "One port, from Bastion's subnet. Everything else is refused, the rest of the network too, which Azure's own rules would let in."
  }

  assert {
    condition     = azurerm_subnet_network_security_group_association.this.subnet_id == var.subnet_id && azurerm_subnet_network_security_group_association.this.network_security_group_id == azurerm_network_security_group.this.id
    error_message = "The rules are bound to the machine's subnet."
  }
}

run "it_goes_out_to_three_places" {
  command = plan

  assert {
    condition = toset([for r in azurerm_network_security_group.this.security_rule :
      "${r.priority} ${r.access} ${r.protocol} ${r.source_address_prefix}:${r.source_port_range} > ${r.destination_address_prefix}:${r.destination_port_range != null ? r.destination_port_range : join(" and ", r.destination_port_ranges)}" if r.direction == "Outbound"
      ]) == toset([
      "100 Allow Tcp *:* > 10.40.0.0/22:443",
      "110 Allow Tcp *:* > 203.0.113.10:443 and 80",
      "120 Allow Tcp *:* > Internet:443",
      "4096 Deny * *:* > *:*",
    ])
    error_message = "The control address, our own gateway (a release asks it, and whether its port 80 leads to HTTPS), and the internet over HTTPS. Never the database, and never plain HTTP to anybody else."
  }
}

run "nobody_signs_in_with_a_password_or_a_key" {
  command = plan

  assert {
    condition     = azurerm_linux_virtual_machine.this.disable_password_authentication == true && azurerm_linux_virtual_machine.this.admin_password == null
    error_message = "The machine has no password."
  }

  assert {
    condition     = one(azurerm_linux_virtual_machine.this.admin_ssh_key).public_key == trimspace(file("files/nobody.pub"))
    error_message = "Azure wants a public key to make a Linux machine: it gets the one nobody has the other half of."
  }

  assert {
    condition     = local.files["/etc/ssh/sshd_config.d/10-way-in.conf"].text == templatefile("files/sshd.conf.tftpl", { leads_to = output.leads_to })
    error_message = "The sign-in file is on the machine, under a name that comes before the ones Ubuntu's image brings: the first line of its kind counts."
  }
}

run "on_production_it_leads_to_the_control_address_alone" {
  command = plan

  assert {
    condition     = [for line in split("\n", local.files["/etc/ssh/sshd_config.d/10-way-in.conf"].text) : line if startswith(line, "PermitOpen")] == ["PermitOpen katachi-test-abc12345.22222222-0000-0000-0000-000000000001.privatelink.centralus.azmk8s.io:443"]
    error_message = "A connection through the machine ends at the cluster's control address and nowhere else. The app is on the internet, and needs no way in."
  }
}

# tcm KAT-695 T-004 (ARD-070 §5): the app of staging isn't on the internet, so whoever opens it
# goes through this machine.
run "where_the_gateway_is_private_it_leads_there_too" {
  command = plan

  variables {
    public_gateway  = false
    gateway_address = "10.40.9.84"
  }

  assert {
    condition     = [for line in split("\n", local.files["/etc/ssh/sshd_config.d/10-way-in.conf"].text) : line if startswith(line, "PermitOpen")] == ["PermitOpen katachi-test-abc12345.22222222-0000-0000-0000-000000000001.privatelink.centralus.azmk8s.io:443 10.40.9.84:443"]
    error_message = "Two places, each written out: sshd takes no pattern here. Plain HTTP isn't one of them."
  }

  assert {
    condition     = [for r in azurerm_network_security_group.this.security_rule : [r.destination_address_prefix, r.destination_port_ranges] if r.priority == 110] == [["10.40.9.84", toset(["80", "443"])]]
    error_message = "And the machine may go there."
  }
}

run "a_public_name_is_no_control_address" {
  command = plan

  variables {
    control_address = "katachi-test-abc12345.hcp.centralus.azmk8s.io"
  }

  expect_failures = [var.control_address]
}

run "it_may_remove_a_bastion_and_nothing_else" {
  command = plan

  assert {
    condition     = azurerm_linux_virtual_machine.this.identity[0].type == "SystemAssigned"
    error_message = "The machine has an identity of its own, which goes when it does."
  }

  assert {
    condition = (toset(azurerm_role_definition.remove_bastion.permissions[0].actions) == toset([
      "Microsoft.Network/bastionHosts/read",
      "Microsoft.Network/bastionHosts/delete",
    ]) && azurerm_role_assignment.remove_bastion.scope == var.resource_group_id)
    error_message = "It sees and removes a Bastion in the environment's group."
  }

  assert {
    condition = (toset(azurerm_role_definition.remove_address.permissions[0].actions) == toset([
      "Microsoft.Network/publicIPAddresses/read",
      "Microsoft.Network/publicIPAddresses/delete",
    ]) && azurerm_role_assignment.remove_address.scope == azurerm_resource_group.bastion.id)
    error_message = "It sees and removes an address in the small group alone. The gateway's public address is in the environment's group, and this right never covers it."
  }

  assert {
    condition = alltrue([for d in [azurerm_role_definition.remove_bastion, azurerm_role_definition.remove_address] :
    length(d.permissions) == 1 && length(d.permissions[0].data_actions) == 0 && length(d.permissions[0].not_actions) == 0])
    error_message = "Nothing beside those four."
  }

  assert {
    condition     = toset([for a in [azurerm_role_assignment.remove_bastion, azurerm_role_assignment.remove_address] : a.principal_id]) == toset([output.principal_id])
    error_message = "And both are the machine's own."
  }

  assert {
    condition     = toset(azurerm_role_definition.remove_bastion.assignable_scopes) == toset([var.resource_group_id]) && toset(azurerm_role_definition.remove_address.assignable_scopes) == toset([azurerm_resource_group.bastion.id])
    error_message = "Neither role can be given anywhere else."
  }
}

run "what_it_asks_azure_about_is_what_it_may_remove" {
  command = plan

  assert {
    condition     = azurerm_resource_group.bastion.name == "katachi-test-bastion" && output.bastion_name == "katachi-test-bastion"
    error_message = "One word for the Bastion, its address and the address's group."
  }

  assert {
    condition     = strcontains(local.files["/etc/systemd/system/way-in-bastion.service"].text, "--bastion ${var.resource_group_id}/providers/Microsoft.Network/bastionHosts/katachi-test-bastion ")
    error_message = "The machine looks for the Bastion where its right is."
  }

  assert {
    condition     = strcontains(local.files["/etc/systemd/system/way-in-bastion.service"].text, "--address ${azurerm_resource_group.bastion.id}/providers/Microsoft.Network/publicIPAddresses/katachi-test-bastion ")
    error_message = "And for the address in the small group."
  }
}

run "the_founder_may_sign_in" {
  command = plan

  assert {
    condition     = { for who, a in azurerm_role_assignment.sign_in : who => a.role_definition_name } == { "33333333-3333-3333-3333-333333333333" = "Virtual Machine Administrator Login" }
    error_message = "The ones who are named, and nobody else. Azure asks for this right even of the subscription's owner."
  }

  assert {
    condition     = azurerm_role_assignment.sign_in["33333333-3333-3333-3333-333333333333"].principal_id == "33333333-3333-3333-3333-333333333333" && azurerm_role_assignment.sign_in["33333333-3333-3333-3333-333333333333"].scope == azurerm_linux_virtual_machine.this.id
    error_message = "The right is that person's, on this one machine."
  }

  assert {
    condition     = azurerm_virtual_machine_extension.entra_sign_in.publisher == "Microsoft.Azure.ActiveDirectory" && azurerm_virtual_machine_extension.entra_sign_in.type == "AADSSHLoginForLinux"
    error_message = "Microsoft's own sign-in is what lets them in."
  }
}

run "nobody_is_named_is_refused" {
  command = plan

  variables {
    admin_object_ids = []
  }

  expect_failures = [var.admin_object_ids]
}

run "it_is_the_smallest_size" {
  command = plan

  assert {
    condition     = azurerm_linux_virtual_machine.this.size == "Standard_B2ats_v2"
    error_message = "7.74 USD a month. The next size is 31."
  }

  assert {
    condition     = one(azurerm_linux_virtual_machine.this.os_disk).storage_account_type == "StandardSSD_LRS" && one(azurerm_linux_virtual_machine.this.os_disk).disk_size_gb == 30
    error_message = "2.40 USD a month, which is what 32 GiB cost."
  }

  assert {
    condition     = yamldecode(local.cloud_init).swap == { filename = "/swapfile", size = "2G" }
    error_message = "1 GiB of memory gets 2 GiB of swap: a release has to fit (T-005)."
  }
}

run "it_starts_only_what_is_signed" {
  command = plan

  assert {
    condition     = azurerm_linux_virtual_machine.this.secure_boot_enabled == true && azurerm_linux_virtual_machine.this.vtpm_enabled == true
    error_message = "Secure boot and a virtual TPM: the start of the machine can't be changed unnoticed."
  }

  assert {
    condition     = one(azurerm_linux_virtual_machine.this.source_image_reference).publisher == "Canonical" && one(azurerm_linux_virtual_machine.this.source_image_reference).offer == "ubuntu-24_04-lts" && one(azurerm_linux_virtual_machine.this.source_image_reference).sku == "server"
    error_message = "Ubuntu 24.04 LTS from Canonical, which GitHub's own machines run too."
  }
}

# What the machine is, is in its making: Azure reads this once, so another file is another machine.
run "every_file_is_in_what_azure_reads" {
  command = plan

  assert {
    condition     = nonsensitive(azurerm_linux_virtual_machine.this.custom_data) == base64encode(local.cloud_init) && startswith(local.cloud_init, "#cloud-config\n")
    error_message = "Azure is given the setup, as cloud-init reads it."
  }

  assert {
    condition     = { for f in yamldecode(local.cloud_init).write_files : f.path => f.content } == { for path, f in local.files : path => f.text }
    error_message = "Every file, word for word."
  }

  assert {
    condition     = alltrue([for f in yamldecode(local.cloud_init).write_files : f.owner == "root:root" && contains(["0644", "0755"], f.permissions)])
    error_message = "All of them root's, and nobody else may write one."
  }

  assert {
    condition     = yamldecode(local.cloud_init).apt.preserve_sources_list == true && contains(keys(local.files), "/etc/apt/sources.list.d/ubuntu.sources")
    error_message = "The package lists are the ones named by https here. Without the first word cloud-init writes its own over them, by http, and port 80 is closed."
  }
}

# Azure's agent installs its sign-in while the machine still sets itself up, and two installers
# at once end in an error.
run "azures_sign_in_waits_for_the_setup" {
  command = plan

  assert {
    condition     = azurerm_virtual_machine_extension.entra_sign_in.provision_after_extensions == tolist([azurerm_virtual_machine_extension.set_up.name])
    error_message = "First the machine's own setup, then Microsoft's sign-in."
  }

  assert {
    condition     = jsondecode(azurerm_virtual_machine_extension.set_up.settings).commandToExecute == "cloud-init status --wait --long; /opt/way-in/set-up.sh"
    error_message = "The files are there once cloud-init is done, and the last word is the setup's: if it failed, the apply did."
  }

  assert {
    condition     = local.files["/opt/way-in/set-up.sh"].mode == "0755" && !contains(keys(yamldecode(local.cloud_init)), "runcmd")
    error_message = "The setup runs once, where a failure is seen."
  }
}

# ── releases (T-005) ──

run "only_the_named_workflows_run_here" {
  command = plan

  assert {
    condition     = local.files["/opt/way-in/may-run.list"].text == "somebody/something/.github/workflows/deploy.yml@refs/heads/*\nsomebody/something/.github/workflows/first-boot.yml@refs/heads/main\n"
    error_message = "One line for each, as GitHub names a workflow that a person started, and the last line ends too: a shell reads no line without an end."
  }

  assert {
    condition     = output.may_run == tolist(["somebody/something/.github/workflows/deploy.yml@refs/heads/*", "somebody/something/.github/workflows/first-boot.yml@refs/heads/main"])
    error_message = "Each environment's tests hold its own."
  }
}

run "a_list_that_lets_nothing_in_is_refused" {
  command = plan

  variables {
    may_run = []
  }

  expect_failures = [var.may_run]
}

# Whoever writes one without a branch means any, and would have a machine that takes nothing.
run "a_workflow_without_its_branch_is_refused" {
  command = plan

  variables {
    may_run = ["deploy.yml@refs/heads/*", "first-boot.yml"]
  }

  expect_failures = [var.may_run]
}

run "a_star_stands_for_a_branch_and_for_nothing_else" {
  command = plan

  variables {
    may_run = ["deploy.yml@*"]
  }

  expect_failures = [var.may_run]
}

run "a_star_stands_for_no_workflow" {
  command = plan

  variables {
    may_run = ["*.yml@refs/heads/main"]
  }

  expect_failures = [var.may_run]
}

run "a_repository_is_named_by_its_owner_and_its_name" {
  command = plan

  variables {
    github_repository = "https://github.com/somebody/something"
  }

  expect_failures = [var.github_repository]
}

run "every_file_of_the_runner_is_in_its_place" {
  command = plan

  assert {
    condition = alltrue([for path, name in {
      "/etc/apt/sources.list.d/azure-cli.sources" = "azure-cli.sources"
      "/etc/needrestart/conf.d/way-in.conf"       = "needrestart.conf"
      "/etc/systemd/system/way-in-runner.service" = "way-in-runner.service"
      "/etc/systemd/system/way-in-update.service" = "way-in-update.service"
      "/opt/releases/.env"                        = "runner.env"
      "/opt/releases/.path"                       = "runner.path"
      "/opt/way-in/may-run.sh"                    = "may-run.sh"
      "/opt/way-in/set-up-runner.sh"              = "set-up-runner.sh"
    } : try(local.files[path].text, "") == file("files/${name}")])
    error_message = "The runner looks for its two files in its own folder, and systemd, apt and needrestart for theirs in these."
  }

  assert {
    condition     = toset([for path, f in local.files : path if f.mode == "0755"]) == toset(["/opt/way-in/may-run.sh", "/opt/way-in/set-up.sh", "/opt/way-in/set-up-runner.sh", "/opt/way-in/update.sh", "/opt/way-in/take_bastion_away.py", "/usr/local/sbin/register-runner"])
    error_message = "What is run may be run, and nothing else."
  }
}

run "it_signs_up_as_itself_for_its_environment" {
  command = plan

  assert {
    condition     = strcontains(local.files["/usr/local/sbin/register-runner"].text, " --url https://github.com/somebody/something --name katachi-test-way-in --labels katachi-test --no-default-labels --replace; then")
    error_message = "A job asks for katachi-<environment>, the machine's one label (tcm's onto-<environment>.yml). A second signing up replaces the first."
  }

  assert {
    condition     = strcontains(local.files["/usr/local/sbin/register-runner"].text, "cd \"$${1:-/opt/releases}\"") && !strcontains(local.files["/usr/local/sbin/register-runner"].text, "$$")
    error_message = "What the shell fills in is left to the shell."
  }
}

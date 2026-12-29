# tcm KAT-688 T-002 — the way in to a cluster whose control address isn't on the internet
# (ARD-069). One small machine per environment. Azure's Bastion leads to it, for as long as a
# visit lasts, and it leads to the control address, and where the app isn't on the internet
# either, to its gateway (tcm KAT-695). The sign-in to the cluster stays on the Mac, and what
# passes through is encrypted from the Mac to the other end.
#
# A release's part in the cluster runs on it too (T-005), because GitHub's own machines can't
# reach the cluster either. GitHub's runner there asks GitHub for work, and takes what may_run
# names.
#
# What the machine is, is in its making: Azure reads local.cloud_init once. So a changed file
# below is a new machine, and nobody ever mends one by hand. A new one is signed up at GitHub
# again (tcm's docs/runbooks/the-way-in.md).

locals {
  bastion = "${var.name_prefix}-bastion"

  leads_to = concat(["${var.control_address}:443"], var.public_gateway ? [] : ["${var.gateway_address}:443"])

  machine = "${var.name_prefix}-way-in"

  # As GitHub tells a job which workflow a person started.
  may_run = [for one in var.may_run : "${var.github_repository}/.github/workflows/${one}"]

  # Worked out rather than read from Azure, so that a plan shows what the machine will hold.
  # The tests hold the second one to the group this module makes.
  bastion_id = "${var.resource_group_id}/providers/Microsoft.Network/bastionHosts/${local.bastion}"
  address_id = "${dirname(var.resource_group_id)}/${local.bastion}/providers/Microsoft.Network/publicIPAddresses/${local.bastion}"

  # What is put on the machine: where, what it says, and who may run it.
  files = {
    "/etc/ssh/sshd_config.d/10-way-in.conf" = {
      text = templatefile("${path.module}/files/sshd.conf.tftpl", { leads_to = local.leads_to })
      mode = "0644"
    }
    "/etc/apt/sources.list.d/ubuntu.sources" = {
      text = file("${path.module}/files/ubuntu.sources")
      mode = "0644"
    }
    "/etc/apt/sources.list.d/azure-cli.sources" = {
      text = file("${path.module}/files/azure-cli.sources")
      mode = "0644"
    }
    "/etc/apt/apt.conf.d/60way-in" = {
      text = file("${path.module}/files/apt.conf")
      mode = "0644"
    }
    "/etc/needrestart/conf.d/way-in.conf" = {
      text = file("${path.module}/files/needrestart.conf")
      mode = "0644"
    }
    "/opt/way-in/gnutls.conf" = {
      text = file("${path.module}/files/gnutls.conf")
      mode = "0644"
    }
    "/opt/way-in/set-up.sh" = {
      text = file("${path.module}/files/set-up.sh")
      mode = "0755"
    }
    "/opt/way-in/set-up-runner.sh" = {
      text = file("${path.module}/files/set-up-runner.sh")
      mode = "0755"
    }
    "/opt/way-in/update.sh" = {
      text = file("${path.module}/files/update.sh")
      mode = "0755"
    }
    "/opt/way-in/take_bastion_away.py" = {
      text = file("${path.module}/files/take_bastion_away.py")
      mode = "0755"
    }
    "/opt/way-in/may-run.sh" = {
      text = file("${path.module}/files/may-run.sh")
      mode = "0755"
    }
    "/opt/way-in/may-run.list" = {
      text = join("", [for one in local.may_run : "${one}\n"])
      mode = "0644"
    }
    # GitHub's runner looks for these two in its own folder. They are root's, and stay so.
    "/opt/releases/.env" = {
      text = file("${path.module}/files/runner.env")
      mode = "0644"
    }
    "/opt/releases/.path" = {
      text = file("${path.module}/files/runner.path")
      mode = "0644"
    }
    "/usr/local/sbin/register-runner" = {
      text = templatefile("${path.module}/files/register-runner.sh.tftpl", { repository = var.github_repository, machine = local.machine, label = var.name_prefix })
      mode = "0755"
    }
    "/etc/systemd/system/way-in-runner.service" = {
      text = file("${path.module}/files/way-in-runner.service")
      mode = "0644"
    }
    "/etc/systemd/system/way-in-bastion.service" = {
      text = templatefile("${path.module}/files/way-in-bastion.service.tftpl", { bastion_id = local.bastion_id, address_id = local.address_id })
      mode = "0644"
    }
    "/etc/systemd/system/way-in-bastion.timer" = {
      text = file("${path.module}/files/way-in-bastion.timer")
      mode = "0644"
    }
    "/etc/systemd/system/way-in-update.service" = {
      text = file("${path.module}/files/way-in-update.service")
      mode = "0644"
    }
    "/etc/systemd/system/way-in-update.timer" = {
      text = file("${path.module}/files/way-in-update.timer")
      mode = "0644"
    }
    "/etc/systemd/system/way-in-update-at-start.timer" = {
      text = file("${path.module}/files/way-in-update-at-start.timer")
      mode = "0644"
    }
  }

  cloud_init = "#cloud-config\n${yamlencode({
    # Or cloud-init writes its own lists over ours, by http.
    apt = { preserve_sources_list = true }
    # A release and Ubuntu itself may ask for more than 1 GiB of memory at once.
    swap       = { filename = "/swapfile", size = "2G" }
    ssh_pwauth = false
    write_files = [for path, f in local.files : {
      path        = path
      content     = f.text
      permissions = f.mode
      owner       = "root:root"
    }]
  })}"

  # What Azure's extension runs, once cloud-init has put the files there. Its first word is
  # what the message holds if it couldn't.
  set_up = "cloud-init status --wait --long; /opt/way-in/set-up.sh"
}

# ── who may knock, and where the machine may go ─────────────────────────────────

resource "azurerm_network_security_group" "this" {
  name                = "${var.name_prefix}-way-in"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  security_rule {
    name                       = "bastion"
    description                = "Azure's Bastion, and nobody else."
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefix      = var.bastion_subnet_prefix
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "22"
  }

  security_rule {
    name                       = "nobody-else"
    description                = "Azure's own rules would let in the whole network: the cluster and the database too."
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "*"
  }

  security_rule {
    name                       = "control-address"
    description                = "The cluster's control address is somewhere in the nodes' subnet."
    priority                   = 100
    direction                  = "Outbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = var.cluster_subnet_prefix
    destination_port_range     = "443"
  }

  security_rule {
    name                       = "own-gateway"
    description                = "A release asks it, and whether plain HTTP leads to HTTPS there. On staging a person's way to the app ends there."
    priority                   = 110
    direction                  = "Outbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = var.gateway_address
    destination_port_ranges    = ["80", "443"]
  }

  security_rule {
    name                       = "internet-by-https"
    description                = "Updates, Azure's sign-in, and GitHub, which the machine asks for work: GitHub never calls it."
    priority                   = 120
    direction                  = "Outbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = "Internet"
    destination_port_range     = "443"
  }

  # Azure's name server, clock and sign-in for machines aren't subject to these rules.
  security_rule {
    name                       = "nowhere-else"
    description                = "Not the database, and nothing by plain HTTP."
    priority                   = 4096
    direction                  = "Outbound"
    access                     = "Deny"
    protocol                   = "*"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "this" {
  subnet_id                 = var.subnet_id
  network_security_group_id = azurerm_network_security_group.this.id
}

# ── the machine ─────────────────────────────────────────────────────────────────

# No public address, and no value of this module could give it one.
resource "azurerm_network_interface" "this" {
  name                = "${var.name_prefix}-way-in"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  ip_configuration {
    name                          = "inside"
    subnet_id                     = var.subnet_id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_linux_virtual_machine" "this" {
  name                  = local.machine
  resource_group_name   = var.resource_group_name
  location              = var.location
  size                  = "Standard_B2ats_v2"
  network_interface_ids = [azurerm_network_interface.this.id]
  custom_data           = base64encode(local.cloud_init)
  tags                  = var.tags

  # Azure makes no Linux machine without a name and a key. Nobody holds the private half of
  # this one (files/nobody.pub), and sshd reads no key file.
  admin_username                  = "nobody-signs-in"
  disable_password_authentication = true

  admin_ssh_key {
    username   = "nobody-signs-in"
    public_key = trimspace(file("${path.module}/files/nobody.pub"))
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
    disk_size_gb         = 30
  }

  secure_boot_enabled = true
  vtpm_enabled        = true

  # What it said while it started, for the day nobody can sign in. Azure keeps it.
  boot_diagnostics {}

  identity {
    type = "SystemAssigned"
  }

  # Not one second without its rules.
  depends_on = [azurerm_subnet_network_security_group_association.this]
}

# The machine's own setup, by Azure's hand rather than cloud-init's: this way a failure is a
# failed apply, with the words of whatever failed, and the next apply tries again.
resource "azurerm_virtual_machine_extension" "set_up" {
  name                       = "set-up"
  virtual_machine_id         = azurerm_linux_virtual_machine.this.id
  publisher                  = "Microsoft.Azure.Extensions"
  type                       = "CustomScript"
  type_handler_version       = "2.1"
  auto_upgrade_minor_version = true
  tags                       = var.tags

  settings = jsonencode({ commandToExecute = local.set_up })
}

# ── who may sign in ─────────────────────────────────────────────────────────────

# Microsoft's own sign-in. It lets in whoever Azure gives one of its two rights on this
# machine, with a certificate that ends within the hour.
resource "azurerm_virtual_machine_extension" "entra_sign_in" {
  name                       = "entra-sign-in"
  virtual_machine_id         = azurerm_linux_virtual_machine.this.id
  publisher                  = "Microsoft.Azure.ActiveDirectory"
  type                       = "AADSSHLoginForLinux"
  type_handler_version       = "1.0"
  auto_upgrade_minor_version = true
  provision_after_extensions = [azurerm_virtual_machine_extension.set_up.name]
  tags                       = var.tags
}

# Azure asks for this right even of the subscription's owner.
resource "azurerm_role_assignment" "sign_in" {
  for_each = toset(var.admin_object_ids)

  scope                = azurerm_linux_virtual_machine.this.id
  role_definition_name = "Virtual Machine Administrator Login"
  principal_id         = each.value
}

# ── what the machine may do in Azure: take a Bastion away ───────────────────────

# A Bastion has to be in its network's group. Its address needn't, so it gets a group with
# nothing else in it: the gateway's public address is in the environment's group, and the
# machine's right must never reach that one.
resource "azurerm_resource_group" "bastion" {
  name     = local.bastion
  location = var.location
  tags     = var.tags
}

resource "azurerm_role_definition" "remove_bastion" {
  name        = "${var.name_prefix} remove a Bastion"
  scope       = var.resource_group_id
  description = "See and remove a Bastion in ${var.name_prefix}, and nothing else (tcm KAT-688 T-002)."

  permissions {
    actions = [
      "Microsoft.Network/bastionHosts/read",
      "Microsoft.Network/bastionHosts/delete",
    ]
    not_actions  = []
    data_actions = []
  }

  assignable_scopes = [var.resource_group_id]
}

resource "azurerm_role_definition" "remove_address" {
  name        = "${var.name_prefix} remove a Bastion's address"
  scope       = azurerm_resource_group.bastion.id
  description = "See and remove an address in ${local.bastion}, and nothing else (tcm KAT-688 T-002)."

  permissions {
    actions = [
      "Microsoft.Network/publicIPAddresses/read",
      "Microsoft.Network/publicIPAddresses/delete",
    ]
    not_actions  = []
    data_actions = []
  }

  assignable_scopes = [azurerm_resource_group.bastion.id]
}

resource "azurerm_role_assignment" "remove_bastion" {
  scope              = var.resource_group_id
  role_definition_id = azurerm_role_definition.remove_bastion.role_definition_resource_id
  principal_id       = azurerm_linux_virtual_machine.this.identity[0].principal_id
  principal_type     = "ServicePrincipal"
}

resource "azurerm_role_assignment" "remove_address" {
  scope              = azurerm_resource_group.bastion.id
  role_definition_id = azurerm_role_definition.remove_address.role_definition_resource_id
  principal_id       = azurerm_linux_virtual_machine.this.identity[0].principal_id
  principal_type     = "ServicePrincipal"
}

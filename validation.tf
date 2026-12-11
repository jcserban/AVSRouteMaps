variable "validation_vms_enabled" {
  description = "Create one private Windows Server validation VM per spoke (eight for the example topology). Disable for network-only deployments."
  type        = bool
  default     = true
}

variable "validation_admin_username" {
  description = "Local administrator name for the Windows Server validation VMs."
  type        = string
  default     = "labadmin"
}

variable "validation_admin_password" {
  description = "Windows administrator password, supplied securely by scripts\\New-LabPlan.ps1 or TF_VAR_validation_admin_password. Sensitive but still stored in Terraform state."
  type        = string
  sensitive   = true
  default     = null

  validation {
    condition = !var.validation_vms_enabled || try(
      length(var.validation_admin_password) >= 12 && length(var.validation_admin_password) <= 123,
      false
    )
    error_message = "Windows validation VMs require a 12-123 character administrator password meeting Azure Windows complexity rules. Run .\\scripts\\New-LabPlan.ps1 to enter it securely, or set TF_VAR_validation_admin_password; never commit the password."
  }
}

variable "validation_vm_size" {
  description = "Size of the Windows Server VMs. Must support the Generation 2 image, Trusted Launch, and NVMe."
  type        = string
  default     = "Standard_F1als_v7"
}

locals {
  probe_definitions = merge(
    {
      for key, spoke in local.spoke_networks : key => {
        region              = spoke.region_key
        location            = var.regions[spoke.region_key].location
        resource_group_name = azurerm_resource_group.network.name
        subnet_id           = azurerm_subnet.spoke_workload[key].id
        address_space       = spoke.address_space
      }
    },
    {
      onprem = {
        region              = "onprem"
        location            = var.additional_network.location
        resource_group_name = azurerm_resource_group.additional_network.name
        subnet_id           = azurerm_subnet.additional_spoke_workload.id
        address_space       = var.additional_network.spoke_address_space
      }
    },
    {
      for key, spoke in var.additional_network.extra_spokes : "onprem-${key}" => {
        region              = "onprem"
        location            = var.additional_network.location
        resource_group_name = azurerm_resource_group.additional_network.name
        subnet_id           = azurerm_subnet.additional_extra_spoke_workload[key].id
        address_space       = spoke.address_space
      }
    }
  )

  enabled_probes = {
    for key, probe in local.probe_definitions : key => probe if var.validation_vms_enabled
  }

  probe_source_prefixes = {
    for key, probe in local.probe_definitions : key => [
      for source_key, source in local.probe_definitions : source.address_space
      if probe.region != "onprem" || source.region != "onprem" || source_key == key
    ]
  }
}

resource "azurerm_network_security_group" "probe" {
  for_each = local.enabled_probes

  name                = "probe-${each.key}-nsg"
  location            = each.value.location
  resource_group_name = each.value.resource_group_name
  tags                = var.tags

  security_rule {
    name                       = "PrivateValidationHttp"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "8080"
    source_address_prefixes    = local.probe_source_prefixes[each.key]
    destination_address_prefix = "*"
  }

  security_rule {
    name                   = "BastionRdp"
    priority               = 110
    direction              = "Inbound"
    access                 = "Allow"
    protocol               = "Tcp"
    source_port_range      = "*"
    destination_port_range = "3389"
    source_address_prefixes = concat(
      [for region in var.regions : region.hub.subnets["AzureBastionSubnet"]],
      each.value.region == "onprem" && var.additional_network.bastion != null ? [var.additional_network.bastion.subnet_prefix] : []
    )
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "DenyOtherInbound"
    priority                   = 4096
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_network_interface" "probe" {
  for_each = local.enabled_probes

  name                  = "probe-${each.key}-nic"
  location              = each.value.location
  resource_group_name   = each.value.resource_group_name
  ip_forwarding_enabled = false
  tags                  = var.tags

  ip_configuration {
    name                          = "private"
    subnet_id                     = each.value.subnet_id
    private_ip_address_allocation = "Static"
    private_ip_address            = cidrhost(each.value.address_space, 10)
  }
}

resource "azurerm_network_interface_security_group_association" "probe" {
  for_each = local.enabled_probes

  network_interface_id      = azurerm_network_interface.probe[each.key].id
  network_security_group_id = azurerm_network_security_group.probe[each.key].id
}

resource "azurerm_windows_virtual_machine" "probe" {
  for_each = local.enabled_probes

  name                  = "probe-${replace(each.key, "_", "-")}"
  computer_name         = "probe-${substr(sha256(each.key), 0, 8)}"
  location              = each.value.location
  resource_group_name   = each.value.resource_group_name
  size                  = var.validation_vm_size
  admin_username        = var.validation_admin_username
  admin_password        = var.validation_admin_password
  network_interface_ids = [azurerm_network_interface.probe[each.key].id]
  provision_vm_agent    = true
  secure_boot_enabled   = true
  vtpm_enabled          = true
  disk_controller_type  = "NVMe"
  tags                  = var.tags

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_reference {
    publisher = "MicrosoftWindowsServer"
    offer     = "WindowsServer"
    sku       = "2022-datacenter-azure-edition"
    version   = "latest"
  }

  boot_diagnostics {}

  depends_on = [azurerm_network_interface_security_group_association.probe]
}

resource "azurerm_virtual_machine_extension" "probe" {
  for_each = local.enabled_probes

  name                       = "private-validation-endpoint"
  virtual_machine_id         = azurerm_windows_virtual_machine.probe[each.key].id
  publisher                  = "Microsoft.Compute"
  type                       = "CustomScriptExtension"
  type_handler_version       = "1.10"
  auto_upgrade_minor_version = true
  tags                       = var.tags

  settings = jsonencode({
    commandToExecute = "powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand ${textencodebase64(templatefile("${path.module}/scripts/Initialize-Probe.ps1.tftpl", {
      identity_base64 = base64encode(jsonencode({ probe_id = each.key, region = each.value.region }))
      source_prefixes = join(",", local.probe_source_prefixes[each.key])
    }), "UTF-16LE")}"
  })
}

locals {
  hub_subnets = merge([
    for region_key, region in var.regions : {
      for subnet_name, address_prefix in region.hub.subnets :
      "${region_key}.${subnet_name}" => {
        region_key     = region_key
        subnet_name    = subnet_name
        address_prefix = address_prefix
      }
    }
  ]...)

  spoke_networks = merge([
    for region_key, region in var.regions : {
      for spoke_key, spoke in region.spokes :
      "${region_key}-${spoke_key}" => {
        region_key            = region_key
        spoke_key             = spoke_key
        name                  = spoke.name
        address_space         = spoke.address_space
        vm_name               = spoke.vm_name
        computer_name         = spoke.computer_name
        bastion_subnet_prefix = region.hub.subnets["AzureBastionSubnet"]
      }
    }
  ]...)

  hub_peering_pairs = {
    for pair in setproduct(keys(var.regions), keys(var.regions)) :
    "${pair[0]}-to-${pair[1]}" => {
      local_region  = pair[0]
      remote_region = pair[1]
    }
    if pair[0] != pair[1]
  }

  remote_regions = {
    for region_key in keys(var.regions) :
    region_key => [
      for candidate in keys(var.regions) : candidate
      if candidate != region_key
    ][0]
  }
}

resource "azurerm_resource_group" "network" {
  name     = var.resource_group_name
  location = var.resource_group_location
  tags     = var.tags
}

resource "azurerm_virtual_network" "hub" {
  for_each = var.regions

  name                = each.value.hub.name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  address_space       = [each.value.hub.address_space]
  tags                = var.tags
}

resource "azurerm_subnet" "hub" {
  for_each = local.hub_subnets

  name                 = each.value.subnet_name
  resource_group_name  = azurerm_resource_group.network.name
  virtual_network_name = azurerm_virtual_network.hub[each.value.region_key].name
  address_prefixes     = [each.value.address_prefix]
}

resource "azurerm_virtual_network" "spoke" {
  for_each = local.spoke_networks

  name                = each.value.name
  location            = var.regions[each.value.region_key].location
  resource_group_name = azurerm_resource_group.network.name
  address_space       = [each.value.address_space]
  tags                = var.tags
}

resource "azurerm_subnet" "spoke_workload" {
  for_each = local.spoke_networks

  name                 = var.workload_subnet_name
  resource_group_name  = azurerm_resource_group.network.name
  virtual_network_name = azurerm_virtual_network.spoke[each.key].name
  address_prefixes     = [each.value.address_space]
}

resource "azurerm_network_security_group" "spoke_workload" {
  for_each = local.spoke_networks

  name                = "${each.value.vm_name}-nsg"
  location            = var.regions[each.value.region_key].location
  resource_group_name = azurerm_resource_group.network.name
  tags                = var.tags
}

resource "azurerm_network_security_rule" "allow_bastion_rdp" {
  for_each = local.spoke_networks

  name                        = "AllowBastionRdp"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "3389"
  source_address_prefix       = each.value.bastion_subnet_prefix
  destination_address_prefix  = "*"
  resource_group_name         = azurerm_resource_group.network.name
  network_security_group_name = azurerm_network_security_group.spoke_workload[each.key].name
}

resource "azurerm_network_security_rule" "deny_other_rdp" {
  for_each = local.spoke_networks

  name                        = "DenyOtherRdp"
  priority                    = 110
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "3389"
  source_address_prefix       = "VirtualNetwork"
  destination_address_prefix  = "*"
  resource_group_name         = azurerm_resource_group.network.name
  network_security_group_name = azurerm_network_security_group.spoke_workload[each.key].name
}

resource "azurerm_subnet_network_security_group_association" "spoke_workload" {
  for_each = local.spoke_networks

  subnet_id                 = azurerm_subnet.spoke_workload[each.key].id
  network_security_group_id = azurerm_network_security_group.spoke_workload[each.key].id

  depends_on = [
    azurerm_subnet_route_table_association.spoke_east_west,
    azurerm_network_security_rule.allow_bastion_rdp,
    azurerm_network_security_rule.deny_other_rdp,
  ]
}

resource "azurerm_network_interface" "spoke_vm" {
  for_each = local.spoke_networks

  name                = "${each.value.vm_name}-nic"
  location            = var.regions[each.value.region_key].location
  resource_group_name = azurerm_resource_group.network.name
  tags                = var.tags

  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.spoke_workload[each.key].id
    private_ip_address_allocation = "Dynamic"
  }

  depends_on = [
    azurerm_subnet_network_security_group_association.spoke_workload,
  ]
}

resource "azurerm_windows_virtual_machine" "spoke" {
  for_each = local.spoke_networks

  name                = each.value.vm_name
  computer_name       = each.value.computer_name
  location            = var.regions[each.value.region_key].location
  resource_group_name = azurerm_resource_group.network.name
  size                = var.windows_vm_size
  admin_username      = var.windows_vm_admin_username
  admin_password      = var.windows_vm_admin_passwords[each.key]
  network_interface_ids = [
    azurerm_network_interface.spoke_vm[each.key].id
  ]
  provision_vm_agent        = true
  automatic_updates_enabled = true
  tags                      = var.tags

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Standard_LRS"
  }

  source_image_reference {
    publisher = var.windows_image_publisher
    offer     = var.windows_image_offer
    sku       = var.windows_image_sku
    version   = var.windows_image_version
  }
}

resource "azurerm_virtual_network_peering" "hub_to_spoke" {
  for_each = local.spoke_networks

  name                         = "${var.regions[each.value.region_key].hub.name}-to-${each.value.name}"
  resource_group_name          = azurerm_resource_group.network.name
  virtual_network_name         = azurerm_virtual_network.hub[each.value.region_key].name
  remote_virtual_network_id    = azurerm_virtual_network.spoke[each.key].id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
  allow_gateway_transit        = true
}

resource "azurerm_virtual_network_peering" "spoke_to_hub" {
  for_each = local.spoke_networks

  name                         = "${each.value.name}-to-${var.regions[each.value.region_key].hub.name}"
  resource_group_name          = azurerm_resource_group.network.name
  virtual_network_name         = azurerm_virtual_network.spoke[each.key].name
  remote_virtual_network_id    = azurerm_virtual_network.hub[each.value.region_key].id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
  use_remote_gateways          = true
}

resource "azurerm_virtual_network_peering" "hub_to_hub" {
  for_each = local.hub_peering_pairs

  name                         = "${var.regions[each.value.local_region].hub.name}-to-${var.regions[each.value.remote_region].hub.name}"
  resource_group_name          = azurerm_resource_group.network.name
  virtual_network_name         = azurerm_virtual_network.hub[each.value.local_region].name
  remote_virtual_network_id    = azurerm_virtual_network.hub[each.value.remote_region].id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
}

resource "azurerm_public_ip" "route_server" {
  for_each = var.regions

  name                = each.value.route_server_public_ip_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

resource "azurerm_public_ip" "bastion" {
  for_each = var.regions

  name                = each.value.bastion_public_ip_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

resource "azurerm_bastion_host" "regional" {
  for_each = var.regions

  name                = each.value.bastion_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  sku                 = var.bastion_sku
  tags                = var.tags

  ip_configuration {
    name                 = "bastion-ip-configuration"
    subnet_id            = azurerm_subnet.hub["${each.key}.AzureBastionSubnet"].id
    public_ip_address_id = azurerm_public_ip.bastion[each.key].id
  }
}

resource "azurerm_route_server" "regional" {
  for_each = var.regions

  name                             = each.value.route_server_name
  location                         = each.value.location
  resource_group_name              = azurerm_resource_group.network.name
  sku                              = var.route_server_sku
  subnet_id                        = azurerm_subnet.hub["${each.key}.RouteServerSubnet"].id
  public_ip_address_id             = azurerm_public_ip.route_server[each.key].id
  branch_to_branch_traffic_enabled = true
  tags                             = var.tags
}

resource "azurerm_public_ip" "firewall" {
  for_each = var.regions

  name                = each.value.firewall_public_ip_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

resource "azurerm_firewall" "regional" {
  for_each = var.regions

  name                = each.value.firewall_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  sku_name            = var.firewall_sku_name
  sku_tier            = var.firewall_sku_tier
  firewall_policy_id  = azurerm_firewall_policy.regional[each.key].id
  tags                = var.tags

  ip_configuration {
    name                 = "firewall-ip-configuration"
    subnet_id            = azurerm_subnet.hub["${each.key}.AzureFirewallSubnet"].id
    public_ip_address_id = azurerm_public_ip.firewall[each.key].id
  }

  management_ip_configuration {
    name                 = "firewall-management-ip-configuration"
    subnet_id            = azurerm_subnet.hub["${each.key}.AzureFirewallManagementSubnet"].id
    public_ip_address_id = azurerm_public_ip.firewall_management[each.key].id
  }
}

resource "azurerm_firewall_policy" "regional" {
  for_each = var.regions

  name                = "${each.value.firewall_name}-policy"
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  sku                 = var.firewall_sku_tier
  tags                = var.tags
}

resource "azurerm_firewall_policy_rule_collection_group" "east_west" {
  for_each = var.regions

  name               = "east-west-traffic"
  firewall_policy_id = azurerm_firewall_policy.regional[each.key].id
  priority           = 200

  network_rule_collection {
    name     = "allow-east-west"
    action   = "Allow"
    priority = 200

    rule {
      name                  = "allow-${each.key}-to-${local.remote_regions[each.key]}"
      protocols             = ["Any"]
      source_addresses      = [var.regions[each.key].region_address_space]
      destination_addresses = [var.regions[local.remote_regions[each.key]].region_address_space]
      destination_ports     = ["*"]
    }

    rule {
      name                  = "allow-${local.remote_regions[each.key]}-to-${each.key}"
      protocols             = ["Any"]
      source_addresses      = [var.regions[local.remote_regions[each.key]].region_address_space]
      destination_addresses = [var.regions[each.key].region_address_space]
      destination_ports     = ["*"]
    }
  }
}

resource "azurerm_public_ip" "firewall_management" {
  for_each = var.regions

  name                = each.value.firewall_management_public_ip_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

resource "azurerm_route_table" "spoke_east_west" {
  for_each = local.spoke_networks

  name                = "${each.value.name}-east-west-rt"
  location            = var.regions[each.value.region_key].location
  resource_group_name = azurerm_resource_group.network.name
  tags                = var.tags

  route {
    name                   = "to-remote-region-firewall"
    address_prefix         = var.regions[local.remote_regions[each.value.region_key]].region_address_space
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = azurerm_firewall.regional[each.value.region_key].ip_configuration[0].private_ip_address
  }
}

resource "azurerm_subnet_route_table_association" "spoke_east_west" {
  for_each = local.spoke_networks

  subnet_id      = azurerm_subnet.spoke_workload[each.key].id
  route_table_id = azurerm_route_table.spoke_east_west[each.key].id
}

resource "azurerm_route_table" "firewall_east_west" {
  for_each = var.regions

  name                = "${each.value.firewall_name}-east-west-rt"
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  tags                = var.tags

  route {
    name                   = "to-remote-region-firewall"
    address_prefix         = var.regions[local.remote_regions[each.key]].region_address_space
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = azurerm_firewall.regional[local.remote_regions[each.key]].ip_configuration[0].private_ip_address
  }
}

resource "azurerm_subnet_route_table_association" "firewall_east_west" {
  for_each = var.regions

  subnet_id      = azurerm_subnet.hub["${each.key}.AzureFirewallSubnet"].id
  route_table_id = azurerm_route_table.firewall_east_west[each.key].id
}

resource "azurerm_public_ip" "express_route_gateway" {
  for_each = var.regions

  name                = each.value.gateway_public_ip_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

resource "azurerm_virtual_network_gateway" "express_route" {
  for_each = var.regions

  name                = each.value.gateway_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  type                = "ExpressRoute"
  sku                 = var.express_route_gateway_sku
  tags                = var.tags

  ip_configuration {
    name                 = "gateway-ip-configuration"
    public_ip_address_id = azurerm_public_ip.express_route_gateway[each.key].id
    subnet_id            = azurerm_subnet.hub["${each.key}.GatewaySubnet"].id
  }
}

resource "azurerm_virtual_network_gateway_connection" "express_route" {
  for_each = var.regions

  name                       = each.value.gateway_connection_name
  location                   = each.value.location
  resource_group_name        = azurerm_resource_group.network.name
  type                       = "ExpressRoute"
  virtual_network_gateway_id = azurerm_virtual_network_gateway.express_route[each.key].id
  express_route_circuit_id   = var.express_route_circuit_id
  authorization_key          = try(var.express_route_authorization_keys[each.key], null)
  tags                       = var.tags
}

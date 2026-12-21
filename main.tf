locals {
  vpn_reserved_remote_asns = [8074, 8075, 12076, 65515, 65517, 65518, 65519, 65520]

  # Changing this deployed IP tag forces replacement, even when the IP is attached.
  public_ip_tags = {
    FirstPartyUsage = "/Unprivileged"
  }

  vpn_gateway_regions = {
    for region_key, region in var.regions : region_key => region
    if region.vpn_gateway != null
  }

  vpn_public_ips = merge([
    for region_key, region in local.vpn_gateway_regions : {
      for index, name in region.vpn_gateway.public_ip_names :
      "${region_key}.${index}" => {
        region_key            = region_key
        name                  = name
        ip_configuration_name = "ipconfig-${index + 1}"
      }
    }
  ]...)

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
        region_key    = region_key
        spoke_key     = spoke_key
        name          = spoke.name
        address_space = spoke.address_space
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

  remote_destination_prefixes = {
    for region_key, remote_key in local.remote_regions : region_key => merge(
      {
        summary = var.regions[remote_key].region_address_space
        hub     = var.regions[remote_key].hub.address_space
      },
      { for spoke_key, spoke in var.regions[remote_key].spokes : "spoke-${spoke_key}" => spoke.address_space }
    )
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

resource "azurerm_public_ip" "vpn" {
  for_each = local.vpn_public_ips

  name                = each.value.name
  location            = var.regions[each.value.region_key].location
  resource_group_name = azurerm_resource_group.network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  ip_tags             = local.public_ip_tags
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_virtual_network_gateway" "regional_vpn" {
  for_each = local.vpn_gateway_regions

  name                = each.value.vpn_gateway.name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  type                = "Vpn"
  vpn_type            = "RouteBased"
  sku                 = each.value.vpn_gateway.sku
  active_active       = true
  bgp_enabled         = each.value.vpn_gateway.bgp_settings != null
  tags                = var.tags

  dynamic "bgp_settings" {
    for_each = each.value.vpn_gateway.bgp_settings == null ? [] : [each.value.vpn_gateway.bgp_settings]

    content {
      asn = bgp_settings.value.asn

      dynamic "peering_addresses" {
        for_each = each.value.vpn_gateway.public_ip_names

        content {
          ip_configuration_name = local.vpn_public_ips["${each.key}.${peering_addresses.key}"].ip_configuration_name
        }
      }
    }
  }

  dynamic "ip_configuration" {
    for_each = each.value.vpn_gateway.public_ip_names

    content {
      name                          = local.vpn_public_ips["${each.key}.${ip_configuration.key}"].ip_configuration_name
      public_ip_address_id          = azurerm_public_ip.vpn["${each.key}.${ip_configuration.key}"].id
      private_ip_address_allocation = "Dynamic"
      subnet_id                     = azurerm_subnet.hub["${each.key}.GatewaySubnet"].id
    }
  }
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

resource "azurerm_virtual_network_peering" "hub_to_spoke" {
  for_each = local.spoke_networks

  name                         = "${var.regions[each.value.region_key].hub.name}-to-${each.value.name}"
  resource_group_name          = azurerm_resource_group.network.name
  virtual_network_name         = azurerm_virtual_network.hub[each.value.region_key].name
  remote_virtual_network_id    = azurerm_virtual_network.spoke[each.key].id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
  allow_gateway_transit        = true
  use_remote_gateways          = false
}

resource "azurerm_virtual_network_peering" "spoke_to_hub" {
  for_each = local.spoke_networks

  name                         = "${each.value.name}-to-${var.regions[each.value.region_key].hub.name}"
  resource_group_name          = azurerm_resource_group.network.name
  virtual_network_name         = azurerm_virtual_network.spoke[each.key].name
  remote_virtual_network_id    = azurerm_virtual_network.hub[each.value.region_key].id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
  allow_gateway_transit        = false
  use_remote_gateways          = true

  depends_on = [
    azurerm_virtual_network_gateway.regional_vpn,
    azurerm_virtual_network_peering.hub_to_spoke
  ]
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
  ip_tags             = local.public_ip_tags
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
  ip_tags             = local.public_ip_tags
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

  depends_on = [azurerm_virtual_network_gateway.regional_vpn]
}

resource "azurerm_public_ip" "firewall" {
  for_each = var.regions

  name                = each.value.firewall_public_ip_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  ip_tags             = local.public_ip_tags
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
  ip_tags             = local.public_ip_tags
  tags                = var.tags
}

resource "azurerm_route_table" "spoke_east_west" {
  for_each = local.spoke_networks

  name                          = "${each.value.name}-east-west-rt"
  location                      = var.regions[each.value.region_key].location
  resource_group_name           = azurerm_resource_group.network.name
  tags                          = var.tags
  bgp_route_propagation_enabled = true

  dynamic "route" {
    for_each = local.remote_destination_prefixes[each.value.region_key]

    content {
      name                   = "to-remote-${route.key}"
      address_prefix         = route.value
      next_hop_type          = "VirtualAppliance"
      next_hop_in_ip_address = azurerm_firewall.regional[each.value.region_key].ip_configuration[0].private_ip_address
    }
  }
}

resource "azurerm_subnet_route_table_association" "spoke_east_west" {
  for_each = local.spoke_networks

  subnet_id      = azurerm_subnet.spoke_workload[each.key].id
  route_table_id = azurerm_route_table.spoke_east_west[each.key].id
}

resource "azurerm_route_table" "firewall_east_west" {
  for_each = var.regions

  name                          = "${each.value.firewall_name}-east-west-rt"
  location                      = each.value.location
  resource_group_name           = azurerm_resource_group.network.name
  tags                          = var.tags
  bgp_route_propagation_enabled = true

  dynamic "route" {
    for_each = local.remote_destination_prefixes[each.key]

    content {
      name                   = "to-remote-${route.key}"
      address_prefix         = route.value
      next_hop_type          = "VirtualAppliance"
      next_hop_in_ip_address = azurerm_firewall.regional[local.remote_regions[each.key]].ip_configuration[0].private_ip_address
    }
  }
}

resource "azurerm_subnet_route_table_association" "firewall_east_west" {
  for_each = var.regions

  subnet_id      = azurerm_subnet.hub["${each.key}.AzureFirewallSubnet"].id
  route_table_id = azurerm_route_table.firewall_east_west[each.key].id
}

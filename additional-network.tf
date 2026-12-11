locals {
  onprem_spoke_prefixes = concat(
    [var.additional_network.spoke_address_space],
    [for spoke in var.additional_network.extra_spokes : spoke.address_space]
  )

  onprem_azure_destination_prefixes = merge([
    for region_key, region in var.regions : merge(
      {
        "${region_key}-summary" = region.region_address_space
        "${region_key}-hub"     = region.hub.address_space
      },
      { for spoke_key, spoke in region.spokes : "${region_key}-${spoke_key}" => spoke.address_space }
    )
  ]...)
}

resource "azurerm_resource_group" "additional_network" {
  name     = var.additional_network.resource_group_name
  location = var.additional_network.location
  tags     = var.tags

  lifecycle {
    precondition {
      condition     = var.additional_network.resource_group_name != var.resource_group_name
      error_message = "The additional network must use a separate resource group."
    }
  }
}

resource "azurerm_public_ip" "additional_network" {
  name                = var.additional_network.public_ip_name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_virtual_network_gateway" "additional_network" {
  name                = var.additional_network.vpn_gateway.name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  type                = "Vpn"
  vpn_type            = "RouteBased"
  sku                 = var.additional_network.vpn_gateway.sku
  generation          = "Generation1"
  active_active       = false
  bgp_enabled         = true
  tags                = var.tags

  bgp_settings {
    asn = var.additional_network.vpn_gateway.bgp_settings.asn

    peering_addresses {
      ip_configuration_name = "ipconfig-1"
    }
  }

  ip_configuration {
    name                          = "ipconfig-1"
    public_ip_address_id          = azurerm_public_ip.additional_network.id
    private_ip_address_allocation = "Dynamic"
    subnet_id                     = azurerm_subnet.additional_gateway.id
  }
}

resource "azurerm_local_network_gateway" "additional_network" {
  name                = var.additional_network.local_network_gateway.name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  gateway_address     = azurerm_public_ip.additional_network.ip_address
  address_space       = [var.additional_network.hub_address_space]
  tags                = var.tags

  bgp_settings {
    asn                 = azurerm_virtual_network_gateway.additional_network.bgp_settings[0].asn
    bgp_peering_address = azurerm_virtual_network_gateway.additional_network.bgp_settings[0].peering_addresses[0].default_addresses[0]
  }

  lifecycle {
    precondition {
      condition = (
        !contains(local.vpn_reserved_remote_asns, var.additional_network.vpn_gateway.bgp_settings.asn) &&
        alltrue([
          for site in var.circuit_sites :
          !contains(local.vpn_reserved_remote_asns, site.asn) &&
          site.asn != var.additional_network.vpn_gateway.bgp_settings.asn
        ])
      )
      error_message = "Only the on-premises and circuit gateways are LNG peers: their ASNs must be nonreserved and different. Regional ASN 65515 is required for Route Server and is not an LNG peer."
    }
  }
}

resource "azurerm_virtual_network_gateway_connection" "circuit_to_onprem" {
  for_each = var.circuit_sites

  name                               = "${azurerm_local_network_gateway.additional_network.name}-to-${each.value.gateway_name}"
  location                           = each.value.location
  resource_group_name                = azurerm_resource_group.network.name
  type                               = "IPsec"
  connection_protocol                = "IKEv2"
  virtual_network_gateway_id         = azurerm_virtual_network_gateway.circuit[each.key].id
  local_network_gateway_id           = azurerm_local_network_gateway.additional_network.id
  bgp_enabled                        = true
  use_policy_based_traffic_selectors = false
  tags                               = var.tags
}

resource "azurerm_local_network_gateway" "circuit" {
  for_each = local.circuit_public_ips

  name                = "${each.value.name}-LNG"
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  gateway_address     = azurerm_public_ip.circuit[each.key].ip_address
  address_space       = [var.circuit_sites[each.value.site_key].address_space]
  tags                = var.tags

  bgp_settings {
    asn = azurerm_virtual_network_gateway.circuit[each.value.site_key].bgp_settings[0].asn
    bgp_peering_address = one([
      for address in azurerm_virtual_network_gateway.circuit[each.value.site_key].bgp_settings[0].peering_addresses :
      address.default_addresses[0] if address.ip_configuration_name == each.value.ip_configuration_name
    ])
  }
}

resource "azurerm_virtual_network_gateway_connection" "onprem_to_circuit" {
  for_each = local.circuit_public_ips

  name                               = "${azurerm_virtual_network_gateway.additional_network.name}-to-${each.value.name}"
  location                           = var.additional_network.location
  resource_group_name                = azurerm_resource_group.additional_network.name
  type                               = "IPsec"
  connection_protocol                = "IKEv2"
  virtual_network_gateway_id         = azurerm_virtual_network_gateway.additional_network.id
  local_network_gateway_id           = azurerm_local_network_gateway.circuit[each.key].id
  bgp_enabled                        = true
  use_policy_based_traffic_selectors = false
  shared_key                         = azurerm_virtual_network_gateway_connection.circuit_to_onprem[each.value.site_key].shared_key
  tags                               = var.tags
}

resource "azurerm_virtual_network" "additional_hub" {
  name                = var.additional_network.hub_name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  address_space       = [var.additional_network.hub_address_space]
  tags                = var.tags
}

resource "azurerm_subnet" "additional_gateway" {
  name                 = "GatewaySubnet"
  resource_group_name  = azurerm_resource_group.additional_network.name
  virtual_network_name = azurerm_virtual_network.additional_hub.name
  address_prefixes     = [var.additional_network.gateway_subnet_prefix]
}

resource "azurerm_subnet" "additional_firewall" {
  count = var.additional_network.firewall == null ? 0 : 1

  name                 = "AzureFirewallSubnet"
  resource_group_name  = azurerm_resource_group.additional_network.name
  virtual_network_name = azurerm_virtual_network.additional_hub.name
  address_prefixes     = [var.additional_network.firewall.subnet_prefix]
}

resource "azurerm_public_ip" "additional_firewall" {
  count = var.additional_network.firewall == null ? 0 : 1

  name                = var.additional_network.firewall.public_ip_name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags
}

resource "azurerm_firewall_policy" "additional_network" {
  count = var.additional_network.firewall == null ? 0 : 1

  name                = "${var.additional_network.firewall.name}-policy"
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_firewall" "additional_network" {
  count = var.additional_network.firewall == null ? 0 : 1

  name                = var.additional_network.firewall.name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  sku_name            = "AZFW_VNet"
  sku_tier            = "Standard"
  firewall_policy_id  = azurerm_firewall_policy.additional_network[0].id
  tags                = var.tags

  ip_configuration {
    name                 = "firewall-ip-configuration"
    subnet_id            = azurerm_subnet.additional_firewall[0].id
    public_ip_address_id = azurerm_public_ip.additional_firewall[0].id
  }
}

resource "azurerm_firewall_policy_rule_collection_group" "additional_network" {
  count = var.additional_network.firewall == null ? 0 : 1

  name               = "hybrid-traffic"
  firewall_policy_id = azurerm_firewall_policy.additional_network[0].id
  priority           = 200

  network_rule_collection {
    name     = "allow-hybrid"
    action   = "Allow"
    priority = 200

    rule {
      name                  = "allow-onprem-to-azure"
      protocols             = ["Any"]
      source_addresses      = local.onprem_spoke_prefixes
      destination_addresses = [for region in var.regions : region.region_address_space]
      destination_ports     = ["*"]
    }

    rule {
      name                  = "allow-azure-to-onprem"
      protocols             = ["Any"]
      source_addresses      = [for region in var.regions : region.region_address_space]
      destination_addresses = local.onprem_spoke_prefixes
      destination_ports     = ["*"]
    }
  }
}

resource "azurerm_route_table" "additional_spoke" {
  count = var.additional_network.firewall == null ? 0 : 1

  name                          = "${var.additional_network.spoke_name}-hybrid-rt"
  location                      = var.additional_network.location
  resource_group_name           = azurerm_resource_group.additional_network.name
  bgp_route_propagation_enabled = true
  tags                          = var.tags

  dynamic "route" {
    for_each = local.onprem_azure_destination_prefixes

    content {
      name                   = "to-azure-${route.key}"
      address_prefix         = route.value
      next_hop_type          = "VirtualAppliance"
      next_hop_in_ip_address = azurerm_firewall.additional_network[0].ip_configuration[0].private_ip_address
    }
  }
}

resource "azurerm_route_table" "additional_gateway" {
  count = var.additional_network.firewall == null ? 0 : 1

  name                          = "${var.additional_network.hub_name}-hybrid-rt"
  location                      = var.additional_network.location
  resource_group_name           = azurerm_resource_group.additional_network.name
  bgp_route_propagation_enabled = true
  tags                          = var.tags

  # Override exact peering routes so replies and Azure-initiated flows cannot bypass the firewall.
  dynamic "route" {
    for_each = merge(
      { spoke = var.additional_network.spoke_address_space },
      { for key, spoke in var.additional_network.extra_spokes : "extra-${key}" => spoke.address_space }
    )

    content {
      name                   = "to-onprem-${route.key}"
      address_prefix         = route.value
      next_hop_type          = "VirtualAppliance"
      next_hop_in_ip_address = azurerm_firewall.additional_network[0].ip_configuration[0].private_ip_address
    }
  }
}

resource "azurerm_subnet_route_table_association" "additional_spoke" {
  count = var.additional_network.firewall == null ? 0 : 1

  subnet_id      = azurerm_subnet.additional_spoke_workload.id
  route_table_id = azurerm_route_table.additional_spoke[0].id

  depends_on = [azurerm_firewall_policy_rule_collection_group.additional_network]
}

resource "azurerm_subnet_route_table_association" "additional_gateway" {
  count = var.additional_network.firewall == null ? 0 : 1

  subnet_id      = azurerm_subnet.additional_gateway.id
  route_table_id = azurerm_route_table.additional_gateway[0].id

  depends_on = [azurerm_firewall_policy_rule_collection_group.additional_network]
}

resource "azurerm_subnet" "additional_bastion" {
  count = var.additional_network.bastion == null ? 0 : 1

  name                 = "AzureBastionSubnet"
  resource_group_name  = azurerm_resource_group.additional_network.name
  virtual_network_name = azurerm_virtual_network.additional_hub.name
  address_prefixes     = [var.additional_network.bastion.subnet_prefix]
}

resource "azurerm_public_ip" "additional_bastion" {
  count = var.additional_network.bastion == null ? 0 : 1

  name                = var.additional_network.bastion.public_ip_name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  ip_version          = "IPv4"
  tags                = var.tags

  # Removing this deployed IP tag replaces both the public IP and Bastion.
  ip_tags = {
    FirstPartyUsage = "/Unprivileged"
  }
}

resource "azurerm_bastion_host" "additional_network" {
  count = var.additional_network.bastion == null ? 0 : 1

  name                = var.additional_network.bastion.name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  sku                 = var.bastion_sku
  tags                = var.tags

  ip_configuration {
    name                 = "bastion-ip-configuration"
    subnet_id            = azurerm_subnet.additional_bastion[0].id
    public_ip_address_id = azurerm_public_ip.additional_bastion[0].id
  }
}

resource "azurerm_virtual_network" "additional_spoke" {
  name                = var.additional_network.spoke_name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  address_space       = [var.additional_network.spoke_address_space]
  tags                = var.tags
}

resource "azurerm_subnet" "additional_spoke_workload" {
  name                 = var.workload_subnet_name
  resource_group_name  = azurerm_resource_group.additional_network.name
  virtual_network_name = azurerm_virtual_network.additional_spoke.name
  address_prefixes     = [var.additional_network.spoke_address_space]
}

resource "azurerm_virtual_network_peering" "additional_hub_to_spoke" {
  name                         = "${var.additional_network.hub_name}-to-${var.additional_network.spoke_name}"
  resource_group_name          = azurerm_resource_group.additional_network.name
  virtual_network_name         = azurerm_virtual_network.additional_hub.name
  remote_virtual_network_id    = azurerm_virtual_network.additional_spoke.id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
  allow_gateway_transit        = true
  use_remote_gateways          = false
}

resource "azurerm_virtual_network_peering" "additional_spoke_to_hub" {
  name                         = "${var.additional_network.spoke_name}-to-${var.additional_network.hub_name}"
  resource_group_name          = azurerm_resource_group.additional_network.name
  virtual_network_name         = azurerm_virtual_network.additional_spoke.name
  remote_virtual_network_id    = azurerm_virtual_network.additional_hub.id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
  allow_gateway_transit        = false
  use_remote_gateways          = true

  depends_on = [
    azurerm_virtual_network_gateway.additional_network,
    azurerm_virtual_network_peering.additional_hub_to_spoke
  ]
}

resource "azurerm_virtual_network" "additional_extra_spoke" {
  for_each = var.additional_network.extra_spokes

  name                = each.value.name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  address_space       = [each.value.address_space]
  tags                = var.tags
}

resource "azurerm_subnet" "additional_extra_spoke_workload" {
  for_each = var.additional_network.extra_spokes

  name                 = var.workload_subnet_name
  resource_group_name  = azurerm_resource_group.additional_network.name
  virtual_network_name = azurerm_virtual_network.additional_extra_spoke[each.key].name
  address_prefixes     = [each.value.address_space]
}

resource "azurerm_virtual_network_peering" "additional_hub_to_extra_spoke" {
  for_each = var.additional_network.extra_spokes

  name                         = "${var.additional_network.hub_name}-to-${each.value.name}"
  resource_group_name          = azurerm_resource_group.additional_network.name
  virtual_network_name         = azurerm_virtual_network.additional_hub.name
  remote_virtual_network_id    = azurerm_virtual_network.additional_extra_spoke[each.key].id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
  allow_gateway_transit        = true
  use_remote_gateways          = false
}

resource "azurerm_virtual_network_peering" "additional_extra_spoke_to_hub" {
  for_each = var.additional_network.extra_spokes

  name                         = "${each.value.name}-to-${var.additional_network.hub_name}"
  resource_group_name          = azurerm_resource_group.additional_network.name
  virtual_network_name         = azurerm_virtual_network.additional_extra_spoke[each.key].name
  remote_virtual_network_id    = azurerm_virtual_network.additional_hub.id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = true
  allow_gateway_transit        = false
  use_remote_gateways          = true

  depends_on = [
    azurerm_virtual_network_gateway.additional_network,
    azurerm_virtual_network_peering.additional_hub_to_extra_spoke
  ]
}

resource "azurerm_subnet_route_table_association" "additional_extra_spoke" {
  for_each = {
    for key, spoke in var.additional_network.extra_spokes : key => spoke
    if var.additional_network.firewall != null
  }

  subnet_id      = azurerm_subnet.additional_extra_spoke_workload[each.key].id
  route_table_id = azurerm_route_table.additional_spoke[0].id

  depends_on = [azurerm_firewall_policy_rule_collection_group.additional_network]
}

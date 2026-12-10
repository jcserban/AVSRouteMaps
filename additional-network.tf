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

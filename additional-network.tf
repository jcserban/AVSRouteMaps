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

resource "azurerm_local_network_gateway" "additional_network" {
  name                = var.additional_network.local_network_gateway.name
  location            = var.additional_network.location
  resource_group_name = azurerm_resource_group.additional_network.name
  gateway_address     = azurerm_public_ip.additional_network.ip_address
  address_space       = var.additional_network.local_network_gateway.address_prefixes
  tags                = var.tags

  bgp_settings {
    asn                 = var.additional_network.local_network_gateway.bgp_settings.asn
    bgp_peering_address = var.additional_network.local_network_gateway.bgp_settings.bgp_peering_address
  }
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
  allow_gateway_transit        = false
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
  use_remote_gateways          = false
}

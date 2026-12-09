locals {
  circuit_public_ips = merge([
    for site_key, site in var.circuit_sites : {
      for index, name in site.public_ip_names : "${site_key}.${index}" => {
        site_key              = site_key
        name                  = name
        ip_configuration_name = "ipconfig-${index + 1}"
      }
    }
  ]...)

  backbone_links = {
    for pair in setproduct(keys(var.circuit_sites), keys(var.regions)) :
    "${pair[0]}.${pair[1]}" => {
      site_key   = pair[0]
      region_key = pair[1]
    }
  }

  network_prefixes = concat(
    [for region in var.regions : region.hub.address_space],
    [for spoke in local.spoke_networks : spoke.address_space],
    [for site in var.circuit_sites : site.address_space],
    [var.additional_network.hub_address_space, var.additional_network.spoke_address_space]
  )
}

resource "terraform_data" "address_plan" {
  lifecycle {
    precondition {
      condition = try(alltrue(flatten([
        for index, prefix in local.network_prefixes : [
          for other_index, other in local.network_prefixes :
          cidrhost("${cidrhost(prefix, 0)}/${min(tonumber(split("/", prefix)[1]), tonumber(split("/", other)[1]))}", 0) !=
          cidrhost("${cidrhost(other, 0)}/${min(tonumber(split("/", prefix)[1]), tonumber(split("/", other)[1]))}", 0)
          if other_index > index
        ]
      ])), false)
      error_message = "All workload hubs, spokes, circuit transit VNets, and on-premises VNets must use non-overlapping IPv4 prefixes."
    }
  }
}

resource "azurerm_virtual_network" "circuit" {
  for_each = var.circuit_sites

  name                = each.value.hub_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  address_space       = [each.value.address_space]
  tags                = var.tags
}

resource "azurerm_subnet" "circuit_gateway" {
  for_each = var.circuit_sites

  name                 = "GatewaySubnet"
  resource_group_name  = azurerm_resource_group.network.name
  virtual_network_name = azurerm_virtual_network.circuit[each.key].name
  address_prefixes     = [each.value.gateway_subnet_prefix]
}

resource "azurerm_public_ip" "circuit" {
  for_each = local.circuit_public_ips

  name                = each.value.name
  location            = var.circuit_sites[each.value.site_key].location
  resource_group_name = azurerm_resource_group.network.name
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_virtual_network_gateway" "circuit" {
  for_each = var.circuit_sites

  name                = each.value.gateway_name
  location            = each.value.location
  resource_group_name = azurerm_resource_group.network.name
  type                = "Vpn"
  vpn_type            = "RouteBased"
  sku                 = each.value.gateway_sku
  active_active       = true
  bgp_enabled         = true
  tags                = var.tags

  bgp_settings {
    asn = each.value.asn

    dynamic "peering_addresses" {
      for_each = each.value.public_ip_names

      content {
        ip_configuration_name = "ipconfig-${peering_addresses.key + 1}"
      }
    }
  }

  dynamic "ip_configuration" {
    for_each = each.value.public_ip_names

    content {
      name                          = "ipconfig-${ip_configuration.key + 1}"
      public_ip_address_id          = azurerm_public_ip.circuit["${each.key}.${ip_configuration.key}"].id
      private_ip_address_allocation = "Dynamic"
      subnet_id                     = azurerm_subnet.circuit_gateway[each.key].id
    }
  }
}

resource "azurerm_virtual_network_gateway_connection" "circuit_to_region" {
  for_each = local.backbone_links

  name                            = "circuit-${each.value.site_key}-to-${each.value.region_key}"
  location                        = var.circuit_sites[each.value.site_key].location
  resource_group_name             = azurerm_resource_group.network.name
  type                            = "Vnet2Vnet"
  connection_protocol             = "IKEv2"
  virtual_network_gateway_id      = azurerm_virtual_network_gateway.circuit[each.value.site_key].id
  peer_virtual_network_gateway_id = azurerm_virtual_network_gateway.regional_vpn[each.value.region_key].id
  bgp_enabled                     = true
  tags                            = var.tags
}

resource "azurerm_virtual_network_gateway_connection" "region_to_circuit" {
  for_each = local.backbone_links

  name                            = "${each.value.region_key}-to-circuit-${each.value.site_key}"
  location                        = var.regions[each.value.region_key].location
  resource_group_name             = azurerm_resource_group.network.name
  type                            = "Vnet2Vnet"
  connection_protocol             = "IKEv2"
  virtual_network_gateway_id      = azurerm_virtual_network_gateway.regional_vpn[each.value.region_key].id
  peer_virtual_network_gateway_id = azurerm_virtual_network_gateway.circuit[each.value.site_key].id
  bgp_enabled                     = true
  shared_key                      = azurerm_virtual_network_gateway_connection.circuit_to_region[each.key].shared_key
  tags                            = var.tags
}

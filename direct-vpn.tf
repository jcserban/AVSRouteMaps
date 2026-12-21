locals {
  network_prefixes = concat(
    [for region in var.regions : region.hub.address_space],
    [for spoke in local.spoke_networks : spoke.address_space],
    [var.additional_network.hub_address_space],
    local.onprem_spoke_prefixes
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
      error_message = "All workload hubs, spokes, and on-premises VNets must use non-overlapping IPv4 prefixes."
    }
  }
}

resource "azurerm_virtual_network_gateway_connection" "region_to_onprem" {
  for_each = local.vpn_gateway_regions

  name                            = "${each.key}-to-onprem"
  location                        = each.value.location
  resource_group_name             = azurerm_resource_group.network.name
  type                            = "Vnet2Vnet"
  connection_protocol             = "IKEv2"
  virtual_network_gateway_id      = azurerm_virtual_network_gateway.regional_vpn[each.key].id
  peer_virtual_network_gateway_id = azurerm_virtual_network_gateway.additional_network.id
  bgp_enabled                     = true
  tags                            = var.tags
}

resource "azurerm_virtual_network_gateway_connection" "onprem_to_region" {
  for_each = local.vpn_gateway_regions

  name                            = "onprem-to-${each.key}"
  location                        = var.additional_network.location
  resource_group_name             = azurerm_resource_group.additional_network.name
  type                            = "Vnet2Vnet"
  connection_protocol             = "IKEv2"
  virtual_network_gateway_id      = azurerm_virtual_network_gateway.additional_network.id
  peer_virtual_network_gateway_id = azurerm_virtual_network_gateway.regional_vpn[each.key].id
  bgp_enabled                     = true
  shared_key                      = azurerm_virtual_network_gateway_connection.region_to_onprem[each.key].shared_key
  tags                            = var.tags
}
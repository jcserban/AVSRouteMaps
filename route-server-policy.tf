resource "azapi_resource" "regional_summary" {
  for_each = var.regions

  type                    = "Microsoft.Network/virtualHubs/routeMaps@2026-03-01"
  name                    = "summarize-${each.key}-spokes"
  parent_id               = azurerm_route_server.regional[each.key].id
  locks                   = [azurerm_route_server.regional[each.key].id]
  ignore_missing_property = false

  body = {
    properties = {
      rules = [{
        name              = "replace-local-spokes-with-regional-summary"
        nextStepIfMatched = "Terminate"
        matchCriteria = [{
          matchCondition = "Equals"
          routePrefix    = sort([for spoke in each.value.spokes : spoke.address_space])
        }]
        actions = [{
          type = "Replace"
          parameters = [{
            routePrefix = [each.value.region_address_space]
          }]
        }]
      }]
    }
  }

  timeouts {
    create = "90m"
    update = "60m"
    delete = "60m"
  }
}

resource "azapi_resource" "spoke_policy" {
  for_each = local.spoke_networks

  type                    = "Microsoft.Network/virtualHubs/hubVirtualNetworkConnections@2026-03-01"
  name                    = each.key
  parent_id               = azurerm_route_server.regional[each.value.region_key].id
  locks                   = [azurerm_route_server.regional[each.value.region_key].id]
  ignore_missing_property = false

  body = {
    properties = {
      remoteVirtualNetwork = {
        id = azurerm_virtual_network.spoke[each.key].id
      }
      routingConfiguration = {
        inboundRouteMap = {
          id = azapi_resource.regional_summary[each.value.region_key].id
        }
      }
    }
  }

  depends_on = [
    azurerm_virtual_network_peering.hub_to_spoke,
    azurerm_virtual_network_peering.spoke_to_hub
  ]

  timeouts {
    create = "60m"
    update = "60m"
    delete = "60m"
  }
}

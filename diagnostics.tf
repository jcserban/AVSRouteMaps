variable "diagnostics_enabled" {
  description = "Collect gateway routing/tunnel, Route Server health, and firewall diagnostics in a lab Log Analytics workspace."
  type        = bool
  default     = true
}

locals {
  diagnostic_targets = var.diagnostics_enabled ? merge(
    { for key, gateway in azurerm_virtual_network_gateway.regional_vpn : "regional-${key}" => gateway.id },
    { for key, gateway in azurerm_virtual_network_gateway.circuit : "circuit-${key}" => gateway.id },
    { for key, server in azurerm_route_server.regional : "routeserver-${key}" => server.id },
    { for key, firewall in azurerm_firewall.regional : "firewall-${key}" => firewall.id },
    { for firewall in azurerm_firewall.additional_network : "firewall-onprem" => firewall.id },
    { onprem = azurerm_virtual_network_gateway.additional_network.id }
  ) : {}
}

resource "azurerm_log_analytics_workspace" "lab" {
  count = var.diagnostics_enabled ? 1 : 0

  name                = "${var.resource_group_name}-lab-logs"
  location            = var.resource_group_location
  resource_group_name = azurerm_resource_group.network.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = var.tags
}

data "azurerm_monitor_diagnostic_categories" "lab" {
  for_each = local.diagnostic_targets

  resource_id = each.value
}

resource "azurerm_monitor_diagnostic_setting" "lab" {
  for_each = local.diagnostic_targets

  name                       = "lab-routing-and-health"
  target_resource_id         = each.value
  log_analytics_workspace_id = azurerm_log_analytics_workspace.lab[0].id

  dynamic "enabled_log" {
    for_each = data.azurerm_monitor_diagnostic_categories.lab[each.key].log_category_types

    content {
      category = enabled_log.value
    }
  }

  dynamic "enabled_metric" {
    for_each = data.azurerm_monitor_diagnostic_categories.lab[each.key].metrics

    content {
      category = enabled_metric.value
    }
  }
}

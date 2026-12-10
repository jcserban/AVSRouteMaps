mock_provider "azurerm" {
  mock_data "azurerm_monitor_diagnostic_categories" {
    defaults = {
      log_category_types = ["GatewayDiagnosticLog", "RouteDiagnosticLog", "TunnelDiagnosticLog"]
      metrics            = ["AllMetrics"]
    }
  }
}
mock_provider "azapi" {}

variables {
  validation_admin_password = "Test-Only-Not-A-Real-Credential-42!"
}

override_resource {
  target          = azurerm_virtual_network_gateway.circuit["a"]
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/network/providers/Microsoft.Network/virtualNetworkGateways/circuit-a"
    bgp_settings = {
      peering_addresses = { default_addresses = ["10.38.0.132"] }
    }
  }
}

override_resource {
  target          = azurerm_virtual_network_gateway.circuit["b"]
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/network/providers/Microsoft.Network/virtualNetworkGateways/circuit-b"
    bgp_settings = {
      peering_addresses = { default_addresses = ["10.39.0.132"] }
    }
  }
}

override_resource {
  target          = azurerm_virtual_network_gateway.regional_vpn["eastus2"]
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/network/providers/Microsoft.Network/virtualNetworkGateways/east"
  }
}

override_resource {
  target          = azurerm_virtual_network_gateway.regional_vpn["centralus"]
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/network/providers/Microsoft.Network/virtualNetworkGateways/central"
  }
}

override_resource {
  target          = azurerm_firewall.regional["eastus2"]
  override_during = plan
  values = {
    id               = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/network/providers/Microsoft.Network/azureFirewalls/east"
    ip_configuration = { private_ip_address = "10.36.0.68" }
  }
}

override_resource {
  target          = azurerm_firewall.regional["centralus"]
  override_during = plan
  values = {
    id               = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/network/providers/Microsoft.Network/azureFirewalls/central"
    ip_configuration = { private_ip_address = "10.37.1.68" }
  }
}

override_resource {
  target          = azurerm_route_server.regional["eastus2"]
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/network/providers/Microsoft.Network/virtualHubs/east-rs"
  }
}

override_resource {
  target          = azurerm_route_server.regional["centralus"]
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/network/providers/Microsoft.Network/virtualHubs/central-rs"
  }
}

override_resource {
  target          = azapi_resource.regional_summary["eastus2"]
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/network/providers/Microsoft.Network/virtualHubs/east-rs/routeMaps/east-summary"
  }
}

override_resource {
  target          = azapi_resource.regional_summary["centralus"]
  override_during = plan
  values = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/network/providers/Microsoft.Network/virtualHubs/central-rs/routeMaps/central-summary"
  }
}

run "independent_managed_circuits_reach_both_regions" {
  command = plan

  assert {
    condition = (
      length(azurerm_virtual_network_gateway.circuit) == 2 &&
      length(azurerm_public_ip.circuit) == 4 &&
      alltrue([
        for key, gateway in azurerm_virtual_network_gateway.circuit :
        gateway.active_active && gateway.bgp_enabled &&
        gateway.bgp_settings[0].asn == var.circuit_sites[key].asn &&
        gateway.bgp_settings[0].asn != 65515 &&
        length(gateway.ip_configuration) == 2 &&
        gateway.location == var.circuit_sites[key].location
      ]) &&
      length(toset([for gateway in azurerm_virtual_network_gateway.circuit : gateway.location])) == 2 &&
      alltrue([
        for ip in azurerm_public_ip.circuit :
        ip.sku == "Standard" && ip.allocation_method == "Static" &&
        toset(ip.zones) == toset(["1", "2", "3"])
      ])
    )
    error_message = "Two independent active-active circuit gateways require distinct locations/ASNs and four zone-redundant endpoints."
  }

  assert {
    condition = (
      toset(keys(azurerm_virtual_network_gateway_connection.circuit_to_region)) ==
      toset(["a.eastus2", "a.centralus", "b.eastus2", "b.centralus"]) &&
      toset(keys(azurerm_virtual_network_gateway_connection.region_to_circuit)) ==
      toset(keys(azurerm_virtual_network_gateway_connection.circuit_to_region)) &&
      alltrue([
        for key, connection in azurerm_virtual_network_gateway_connection.circuit_to_region :
        connection.type == "Vnet2Vnet" && connection.bgp_enabled &&
        connection.virtual_network_gateway_id == azurerm_virtual_network_gateway.circuit[local.backbone_links[key].site_key].id &&
        connection.peer_virtual_network_gateway_id == azurerm_virtual_network_gateway.regional_vpn[local.backbone_links[key].region_key].id &&
        azurerm_virtual_network_gateway_connection.region_to_circuit[key].type == "Vnet2Vnet" &&
        azurerm_virtual_network_gateway_connection.region_to_circuit[key].bgp_enabled &&
        azurerm_virtual_network_gateway_connection.region_to_circuit[key].virtual_network_gateway_id == connection.peer_virtual_network_gateway_id &&
        azurerm_virtual_network_gateway_connection.region_to_circuit[key].peer_virtual_network_gateway_id == connection.virtual_network_gateway_id
      ])
    )
    error_message = "Each circuit must have a BGP-enabled, bidirectional backbone link to BOTH workload regions."
  }
}

run "backbone_shared_keys_are_reciprocal" {
  command = plan

  override_resource {
    target          = azurerm_virtual_network_gateway_connection.circuit_to_region["b.centralus"]
    override_during = plan
    values = {
      shared_key = "Test-only-backbone-key"
    }
  }

  assert {
    condition     = azurerm_virtual_network_gateway_connection.region_to_circuit["b.centralus"].shared_key == "Test-only-backbone-key"
    error_message = "Both ends of each backbone link must use the same circuit/region-specific shared key."
  }
}

run "summaries_apply_inbound_to_spokes_not_vpn_links" {
  command = plan

  assert {
    condition = (
      length(azapi_resource.regional_summary) == 2 &&
      alltrue([
        for key, policy in azapi_resource.regional_summary :
        policy.parent_id == azurerm_route_server.regional[key].id &&
        policy.body.properties.rules[0].nextStepIfMatched == "Terminate" &&
        policy.body.properties.rules[0].matchCriteria[0].matchCondition == "Equals" &&
        toset(policy.body.properties.rules[0].matchCriteria[0].routePrefix) ==
        toset([for spoke in var.regions[key].spokes : spoke.address_space]) &&
        policy.body.properties.rules[0].actions[0].type == "Replace" &&
        toset(policy.body.properties.rules[0].actions[0].parameters[0].routePrefix) ==
        toset([var.regions[key].region_address_space])
      ])
    )
    error_message = "Each map must replace only exact local spoke prefixes with its own regional /16."
  }

  assert {
    condition = (
      length(azapi_resource.spoke_policy) == 6 &&
      alltrue([
        for key, connection in azapi_resource.spoke_policy :
        connection.parent_id == azurerm_route_server.regional[local.spoke_networks[key].region_key].id &&
        connection.body.properties.routingConfiguration.inboundRouteMap.id ==
        azapi_resource.regional_summary[local.spoke_networks[key].region_key].id &&
        !can(connection.body.properties.routingConfiguration.outboundRouteMap) &&
        !can(connection.body.properties.routingConfiguration.associatedRouteTable)
      ]) &&
      alltrue([for server in azurerm_route_server.regional : server.branch_to_branch_traffic_enabled])
    )
    error_message = "Six inbound spoke policy connections must use the correct regional Route Server and map, without Virtual WAN route tables."
  }
}

run "inspection_covers_more_specific_remote_routes" {
  command = plan

  assert {
    condition = alltrue([
      for key, table in azurerm_route_table.spoke_east_west :
      table.bgp_route_propagation_enabled &&
      toset([for route in table.route : route.address_prefix]) ==
      toset(concat(
        [
          var.regions[local.remote_regions[local.spoke_networks[key].region_key]].region_address_space,
          var.regions[local.remote_regions[local.spoke_networks[key].region_key]].hub.address_space
        ],
        [for spoke in var.regions[local.remote_regions[local.spoke_networks[key].region_key]].spokes : spoke.address_space]
      )) &&
      alltrue([
        for route in table.route :
        route.next_hop_type == "VirtualAppliance" &&
        route.next_hop_in_ip_address == azurerm_firewall.regional[local.spoke_networks[key].region_key].ip_configuration[0].private_ip_address
      ])
      ]) && alltrue([
      for key, table in azurerm_route_table.firewall_east_west :
      table.bgp_route_propagation_enabled &&
      toset([for route in table.route : route.address_prefix]) ==
      toset(values(local.remote_destination_prefixes[key])) &&
      alltrue([
        for route in table.route :
        route.next_hop_in_ip_address == azurerm_firewall.regional[local.remote_regions[key]].ip_configuration[0].private_ip_address
      ])
    ])
    error_message = "Remote hub/spoke specifics plus the /16 fallback must retain firewall inspection without disabling hybrid BGP propagation."
  }
}

run "validation_vms_can_be_disabled" {
  command = plan

  variables {
    validation_vms_enabled = false
  }

  assert {
    condition = (
      length(azurerm_windows_virtual_machine.probe) == 0 &&
      length(azurerm_network_interface.probe) == 0 &&
      length(azurerm_network_security_group.probe) == 0 &&
      length(azurerm_virtual_machine_extension.probe) == 0
    )
    error_message = "Network-only deployments must omit validation VMs, NICs, NSGs, and extensions."
  }
}

run "windows_probes_are_private_and_cover_every_spoke" {
  command = plan

  assert {
    condition = (
      var.validation_vms_enabled &&
      toset(keys(azurerm_windows_virtual_machine.probe)) ==
      setunion(toset(keys(azurerm_virtual_network.spoke)), toset(["onprem"])) &&
      length(azurerm_windows_virtual_machine.probe) == 7 &&
      length(azurerm_network_interface.probe) == 7 &&
      length(azurerm_network_security_group.probe) == 7 &&
      length(azurerm_virtual_machine_extension.probe) == 7 &&
      alltrue([
        for extension in azurerm_virtual_machine_extension.probe :
        length(jsondecode(extension.settings).commandToExecute) < 8191
      ]) &&
      alltrue([
        for key, vm in azurerm_windows_virtual_machine.probe :
        vm.source_image_reference[0].publisher == "MicrosoftWindowsServer" &&
        vm.source_image_reference[0].offer == "WindowsServer" &&
        vm.source_image_reference[0].sku == "2022-datacenter-azure-edition"
      ])
    )
    error_message = "The configured design must create one Windows Server probe in every regional and on-premises spoke."
  }

  assert {
    condition = alltrue([
      for key, nic in azurerm_network_interface.probe :
      !nic.ip_forwarding_enabled &&
      nic.ip_configuration[0].public_ip_address_id == null &&
      nic.ip_configuration[0].private_ip_address_allocation == "Static" &&
      nic.ip_configuration[0].private_ip_address == cidrhost(local.probe_definitions[key].address_space, 10)
    ])
    error_message = "Validation NICs must use only static private addresses with IP forwarding disabled."
  }

  assert {
    condition = alltrue([
      for key, nsg in azurerm_network_security_group.probe :
      toset(one([for rule in nsg.security_rule : rule.source_address_prefixes if rule.name == "BastionRdp"])) ==
      toset(concat(
        [for region in var.regions : region.hub.subnets["AzureBastionSubnet"]],
        key == "onprem" && var.additional_network.bastion != null ? [var.additional_network.bastion.subnet_prefix] : []
      ))
    ])
    error_message = "Only the on-premises Windows VM may add RDP access from the new on-premises Bastion subnet; existing regional Bastion access must remain unchanged."
  }
}

run "reject_missing_windows_password" {
  command = plan

  variables {
    validation_admin_password = null
  }

  expect_failures = [var.validation_admin_password]
}

run "reject_reserved_circuit_asn" {
  command = plan

  variables {
    circuit_sites = {
      a = {
        location              = "eastus2"
        hub_name              = "Circuit-A-Transit-VNet"
        address_space         = "10.38.0.0/22"
        gateway_subnet_prefix = "10.38.0.128/27"
        gateway_name          = "Circuit-A-VNG"
        gateway_sku           = "VpnGw1AZ"
        public_ip_names       = ["Circuit-A-VPN-PIP-001", "Circuit-A-VPN-PIP-002"]
        asn                   = 65515
      }
      b = {
        location              = "centralus"
        hub_name              = "Circuit-B-Transit-VNet"
        address_space         = "10.39.0.0/22"
        gateway_subnet_prefix = "10.39.0.128/27"
        gateway_name          = "Circuit-B-VNG"
        gateway_sku           = "VpnGw1AZ"
        public_ip_names       = ["Circuit-B-VPN-PIP-001", "Circuit-B-VPN-PIP-002"]
        asn                   = 65012
      }
    }
  }

  expect_failures = [azurerm_local_network_gateway.additional_network]
}

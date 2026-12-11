output "regional_address_spaces" {
  description = "Regional aggregate address spaces."
  value = {
    for region_key, region in var.regions : region_key => region.region_address_space
  }
}

output "hub_virtual_network_ids" {
  description = "Hub VNet resource IDs by region."
  value = {
    for region_key, vnet in azurerm_virtual_network.hub : region_key => vnet.id
  }
}

output "spoke_virtual_network_ids" {
  description = "Spoke VNet resource IDs by region and spoke."
  value = {
    for spoke_key, vnet in azurerm_virtual_network.spoke : spoke_key => vnet.id
  }
}

output "route_server_ids" {
  description = "Azure Route Server resource IDs by region."
  value = {
    for region_key, route_server in azurerm_route_server.regional : region_key => route_server.id
  }
}

output "bastion_host_ids" {
  description = "Azure Bastion host resource IDs by region."
  value = {
    for region_key, bastion in azurerm_bastion_host.regional : region_key => bastion.id
  }
}

output "firewall_private_ips" {
  description = "Azure Firewall private IP addresses by region."
  value = {
    for region_key, firewall in azurerm_firewall.regional : region_key => firewall.ip_configuration[0].private_ip_address
  }
}

output "additional_network" {
  description = "Simulated on-premises network, VPN gateway connection details, optional Standard Firewall, and optional Bastion."
  value = {
    resource_group_name = azurerm_resource_group.additional_network.name
    hub_vnet_id         = azurerm_virtual_network.additional_hub.id
    spoke_vnet_id       = azurerm_virtual_network.additional_spoke.id
    spoke_vnet_ids = merge(
      { onprem = azurerm_virtual_network.additional_spoke.id },
      { for key, spoke in azurerm_virtual_network.additional_extra_spoke : "onprem-${key}" => spoke.id }
    )
    vpn_gateway_id             = azurerm_virtual_network_gateway.additional_network.id
    public_ip_address          = azurerm_public_ip.additional_network.ip_address
    bgp_asn                    = azurerm_virtual_network_gateway.additional_network.bgp_settings[0].asn
    bgp_peering_address        = azurerm_virtual_network_gateway.additional_network.bgp_settings[0].peering_addresses[0].default_addresses[0]
    firewall_id                = var.additional_network.firewall == null ? null : azurerm_firewall.additional_network[0].id
    firewall_private_ip        = var.additional_network.firewall == null ? null : azurerm_firewall.additional_network[0].ip_configuration[0].private_ip_address
    firewall_public_ip_address = var.additional_network.firewall == null ? null : azurerm_public_ip.additional_firewall[0].ip_address
    bastion_host_id            = var.additional_network.bastion == null ? null : azurerm_bastion_host.additional_network[0].id
    bastion_public_ip_address  = var.additional_network.bastion == null ? null : azurerm_public_ip.additional_bastion[0].ip_address
  }
}

output "onprem_vpn_connection_id" {
  description = "Deprecated alias: now the circuit A to on-premises connection, not a direct workload-hub connection."
  value       = azurerm_virtual_network_gateway_connection.circuit_to_onprem["a"].id
}

output "centralus_vpn_connection_id" {
  description = "Deprecated alias: now the circuit B to on-premises connection, not a direct workload-hub connection."
  value       = azurerm_virtual_network_gateway_connection.circuit_to_onprem["b"].id
}

output "onprem_return_connection_ids" {
  description = "On-premises connections to the four circuit endpoints, keyed a.0, a.1, b.0 and b.1."
  value = {
    for key, connection in azurerm_virtual_network_gateway_connection.onprem_to_circuit : key => connection.id
  }
}

output "circuit_gateway_ids" {
  description = "Managed active-active circuit-surrogate gateways. Neither site contains an NVA."
  value       = { for key, gateway in azurerm_virtual_network_gateway.circuit : key => gateway.id }
}

output "backbone_connection_ids" {
  description = "Four bidirectional VNet-to-VNet transport links, with one connection resource at each end."
  value = {
    for key, connection in azurerm_virtual_network_gateway_connection.circuit_to_region : key => {
      circuit_end = connection.id
      region_end  = azurerm_virtual_network_gateway_connection.region_to_circuit[key].id
    }
  }
}

output "route_summary_policy_ids" {
  description = "Inbound spoke summarization policies; downstream learned routes must be verified before failover tests."
  value       = { for key, policy in azapi_resource.regional_summary : key => policy.id }
}

output "validation_manifest" {
  description = "Nonsecret input to scripts/Test-Lab.ps1. Export only this output, never the entire Terraform state."
  value = {
    schema_version        = 2
    subscription_id       = var.subscription_id
    expected_summaries    = sort([for region in var.regions : region.region_address_space])
    spoke_prefixes        = sort([for spoke in local.spoke_networks : spoke.address_space])
    onprem_spoke_prefixes = sort(local.onprem_spoke_prefixes)
    onprem_gateway_id     = azurerm_virtual_network_gateway.additional_network.id
    onprem_bgp_peer_ip    = azurerm_virtual_network_gateway.additional_network.bgp_settings[0].peering_addresses[0].default_addresses[0]
    onprem_resource_group = azurerm_resource_group.additional_network.name
    learned_route_gateways = merge(
      {
        onprem = {
          name                = azurerm_virtual_network_gateway.additional_network.name
          resource_group_name = azurerm_resource_group.additional_network.name
        }
      },
      {
        for key, gateway in azurerm_virtual_network_gateway.circuit : key => {
          name                = gateway.name
          resource_group_name = azurerm_resource_group.network.name
        }
      }
    )
    customer_connections = {
      for key, connection in azurerm_virtual_network_gateway_connection.onprem_to_circuit : key => {
        id        = connection.id
        circuit   = local.circuit_public_ips[key].site_key
        remote_ip = azurerm_public_ip.circuit[key].ip_address
      }
    }
    backbone_connections = merge(
      {
        for key, connection in azurerm_virtual_network_gateway_connection.circuit_to_region : "circuit-${key}" => {
          id      = connection.id
          circuit = local.backbone_links[key].site_key
        }
      },
      {
        for key, connection in azurerm_virtual_network_gateway_connection.region_to_circuit : "region-${key}" => {
          id      = connection.id
          circuit = local.backbone_links[key].site_key
        }
      }
    )
    route_servers = {
      for key, server in azurerm_route_server.regional : key => server.id
    }
    inspection = merge(
      {
        for key, region in var.regions : key => {
          firewall_ip     = azurerm_firewall.regional[key].ip_configuration[0].private_ip_address
          remote_prefixes = values(local.remote_destination_prefixes[key])
        }
      },
      var.additional_network.firewall == null ? {} : {
        onprem = {
          firewall_ip     = azurerm_firewall.additional_network[0].ip_configuration[0].private_ip_address
          remote_prefixes = values(local.onprem_azure_destination_prefixes)
        }
      }
    )
    probes = {
      for key, vm in azurerm_windows_virtual_machine.probe : key => {
        vm_name             = vm.name
        vm_id               = vm.id
        nic_id              = azurerm_network_interface.probe[key].id
        region              = local.probe_definitions[key].region
        resource_group_name = local.probe_definitions[key].resource_group_name
        private_ip          = cidrhost(local.probe_definitions[key].address_space, 10)
      }
    }
    log_analytics_workspace_id = var.diagnostics_enabled ? azurerm_log_analytics_workspace.lab[0].workspace_id : null
  }
}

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
  validation_vms_enabled = false
}

run "networks_with_gateway_transit" {
  command = plan

  override_resource {
    target          = azurerm_virtual_network.additional_hub
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/virtualNetworks/Onprem-VN-HUB-001"
    }
  }

  override_resource {
    target          = azurerm_virtual_network.additional_extra_spoke["spoke_2"]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/virtualNetworks/Onprem-VN-Spoke-2"
    }
  }

  assert {
    condition = (
      length(azurerm_virtual_network.hub) == 2 &&
      length(azurerm_virtual_network.spoke) == 6 &&
      length(azurerm_virtual_network_peering.hub_to_hub) == 2 &&
      azurerm_resource_group.additional_network.name != azurerm_resource_group.network.name &&
      azurerm_virtual_network.additional_hub.resource_group_name == azurerm_resource_group.additional_network.name &&
      azurerm_virtual_network.additional_spoke.resource_group_name == azurerm_resource_group.additional_network.name &&
      toset(azurerm_virtual_network.additional_hub.address_space) == toset([var.additional_network.hub_address_space]) &&
      toset(azurerm_virtual_network.additional_spoke.address_space) == toset([var.additional_network.spoke_address_space]) &&
      azurerm_subnet.additional_gateway.address_prefixes[0] == var.additional_network.gateway_subnet_prefix
    )
    error_message = "The original networks, additional hub and spoke, separate resource group, and gateway subnet must be retained."
  }

  assert {
    condition = (
      length(azurerm_virtual_network.additional_extra_spoke) == 1 &&
      azurerm_virtual_network.additional_extra_spoke["spoke_2"].name == "Onprem-VN-Spoke-2" &&
      toset(azurerm_virtual_network.additional_extra_spoke["spoke_2"].address_space) == toset(["10.150.0.0/16"]) &&
      azurerm_virtual_network.additional_extra_spoke["spoke_2"].location == var.additional_network.location &&
      azurerm_virtual_network.additional_extra_spoke["spoke_2"].resource_group_name == azurerm_resource_group.additional_network.name &&
      azurerm_subnet.additional_extra_spoke_workload["spoke_2"].virtual_network_name == "Onprem-VN-Spoke-2" &&
      azurerm_subnet.additional_extra_spoke_workload["spoke_2"].name == var.workload_subnet_name &&
      azurerm_subnet.additional_extra_spoke_workload["spoke_2"].address_prefixes[0] == "10.150.0.0/16" &&
      azurerm_virtual_network_peering.additional_hub_to_extra_spoke["spoke_2"].remote_virtual_network_id == azurerm_virtual_network.additional_extra_spoke["spoke_2"].id &&
      azurerm_virtual_network_peering.additional_extra_spoke_to_hub["spoke_2"].remote_virtual_network_id == azurerm_virtual_network.additional_hub.id &&
      toset(keys(output.additional_network.spoke_vnet_ids)) == toset(["onprem", "onprem-spoke_2"])
    )
    error_message = "Onprem-VN-Spoke-2 must use 10.150.0.0/16 in the existing on-premises resource group, with its own workload subnet and bidirectional hub peering."
  }

  assert {
    condition = alltrue([
      for peering in concat(
        values(azurerm_virtual_network_peering.hub_to_spoke),
        [azurerm_virtual_network_peering.additional_hub_to_spoke],
        values(azurerm_virtual_network_peering.additional_hub_to_extra_spoke)
      ) :
      peering.allow_virtual_network_access &&
      peering.allow_forwarded_traffic &&
      peering.allow_gateway_transit &&
      !peering.use_remote_gateways
    ])
    error_message = "Every hub-to-spoke peering must enable gateway transit without using remote gateways."
  }

  assert {
    condition = alltrue([
      for peering in concat(
        values(azurerm_virtual_network_peering.spoke_to_hub),
        [azurerm_virtual_network_peering.additional_spoke_to_hub],
        values(azurerm_virtual_network_peering.additional_extra_spoke_to_hub)
      ) :
      peering.allow_virtual_network_access &&
      peering.allow_forwarded_traffic &&
      !peering.allow_gateway_transit &&
      peering.use_remote_gateways
    ])
    error_message = "Every spoke must use its own hub's remote gateway."
  }
}

run "additional_vpn_public_ip" {
  command = plan

  assert {
    condition = (
      azurerm_public_ip.additional_network.name == "Onprem-VPN-PIP-001" &&
      azurerm_public_ip.additional_network.resource_group_name == azurerm_resource_group.additional_network.name &&
      azurerm_public_ip.additional_network.location == var.additional_network.location &&
      azurerm_public_ip.additional_network.allocation_method == "Static" &&
      azurerm_public_ip.additional_network.sku == "Standard" &&
      azurerm_public_ip.additional_network.ip_version == "IPv4" &&
      toset(azurerm_public_ip.additional_network.zones) == toset(["1", "2", "3"]) &&
      azurerm_public_ip.additional_network.tags == var.tags
    )
    error_message = "The additional resource group must contain Onprem-VPN-PIP-001 as a Standard static, zone-redundant IPv4 public IP with the configured tags."
  }
}

run "additional_local_network_gateway" {
  command = plan

  override_resource {
    target          = azurerm_public_ip.additional_network
    override_during = plan
    values = {
      id         = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/publicIPAddresses/Onprem-VPN-PIP-001"
      ip_address = "203.0.113.10"
    }
  }

  override_resource {
    target          = azurerm_subnet.additional_gateway
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/virtualNetworks/Onprem-VN-HUB-001/subnets/GatewaySubnet"
    }
  }

  override_resource {
    target          = azurerm_virtual_network_gateway.additional_network
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/virtualNetworkGateways/Onprem-VNG-001"
      bgp_settings = {
        peering_addresses = {
          default_addresses   = ["10.100.0.132"]
          tunnel_ip_addresses = ["203.0.113.10"]
        }
      }
    }
  }

  assert {
    condition = (
      azurerm_virtual_network_gateway.additional_network.name == "Onprem-VNG-001" &&
      azurerm_virtual_network_gateway.additional_network.sku == "VpnGw1AZ" &&
      azurerm_virtual_network_gateway.additional_network.type == "Vpn" &&
      azurerm_virtual_network_gateway.additional_network.vpn_type == "RouteBased" &&
      !azurerm_virtual_network_gateway.additional_network.active_active &&
      azurerm_virtual_network_gateway.additional_network.bgp_enabled &&
      azurerm_virtual_network_gateway.additional_network.ip_configuration[0].public_ip_address_id == azurerm_public_ip.additional_network.id &&
      azurerm_virtual_network_gateway.additional_network.ip_configuration[0].subnet_id == azurerm_subnet.additional_gateway.id &&
      azurerm_local_network_gateway.additional_network.name == "OnPremLocalGateway-001" &&
      azurerm_local_network_gateway.additional_network.resource_group_name == azurerm_resource_group.additional_network.name &&
      azurerm_local_network_gateway.additional_network.location == "eastus2" &&
      azurerm_local_network_gateway.additional_network.gateway_address == azurerm_public_ip.additional_network.ip_address &&
      toset(azurerm_local_network_gateway.additional_network.address_space) == toset(["10.100.0.0/22"]) &&
      azurerm_local_network_gateway.additional_network.bgp_settings[0].asn == 65521 &&
      azurerm_local_network_gateway.additional_network.bgp_settings[0].bgp_peering_address == "10.100.0.132" &&
      azurerm_local_network_gateway.additional_network.tags == var.tags
    )
    error_message = "The Onprem active-standby BGP gateway must use its existing public IP and GatewaySubnet; OnPremLocalGateway-001 must derive the actual Onprem endpoint, ASN 65521, BGP peer and hub prefix."
  }
}

run "regional_active_active_vpn_gateways" {
  command = plan

  override_resource {
    target          = azurerm_subnet.hub["eastus2.GatewaySubnet"]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/NTPUS-Network-PRD-RG-001/providers/Microsoft.Network/virtualNetworks/NTPUS-EUS2-VN-EXR-HUB-PRD-001/subnets/GatewaySubnet"
    }
  }

  override_resource {
    target          = azurerm_public_ip.vpn["eastus2.0"]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/NTPUS-Network-PRD-RG-001/providers/Microsoft.Network/publicIPAddresses/NTPUS-EUS2-VPN-PIP-001"
    }
  }

  override_resource {
    target          = azurerm_public_ip.vpn["eastus2.1"]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/NTPUS-Network-PRD-RG-001/providers/Microsoft.Network/publicIPAddresses/NTPUS-EUS2-VPN-PIP-002"
    }
  }

  override_resource {
    target          = azurerm_subnet.hub["centralus.GatewaySubnet"]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/NTPUS-Network-PRD-RG-001/providers/Microsoft.Network/virtualNetworks/NTPUS-CUS-VN-EXR-HUB-PRD-001/subnets/GatewaySubnet"
    }
  }

  override_resource {
    target          = azurerm_public_ip.vpn["centralus.0"]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/NTPUS-Network-PRD-RG-001/providers/Microsoft.Network/publicIPAddresses/NTPUS-CUS-VPN-PIP-001"
    }
  }

  override_resource {
    target          = azurerm_public_ip.vpn["centralus.1"]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/NTPUS-Network-PRD-RG-001/providers/Microsoft.Network/publicIPAddresses/NTPUS-CUS-VPN-PIP-002"
    }
  }

  assert {
    condition = (
      length(azurerm_virtual_network_gateway.regional_vpn) == 2 &&
      azurerm_virtual_network.hub["eastus2"].name == "NTPUS-EUS2-VN-EXR-HUB-PRD-001" &&
      azurerm_virtual_network.hub["centralus"].name == "NTPUS-CUS-VN-EXR-HUB-PRD-001" &&
      alltrue([
        for region_key, gateway in azurerm_virtual_network_gateway.regional_vpn :
        gateway.name == var.regions[region_key].vpn_gateway.name &&
        gateway.location == var.regions[region_key].location &&
        gateway.sku == "VpnGw2AZ" &&
        gateway.type == "Vpn" &&
        gateway.vpn_type == "RouteBased" &&
        gateway.active_active &&
        gateway.bgp_enabled &&
        gateway.bgp_settings[0].asn == 65515 &&
        gateway.resource_group_name == azurerm_resource_group.network.name &&
        length(gateway.ip_configuration) == 2 &&
        alltrue([
          for config in gateway.ip_configuration :
          config.subnet_id == azurerm_subnet.hub["${region_key}.GatewaySubnet"].id
        ]) &&
        toset([
          for config in gateway.ip_configuration : config.public_ip_address_id
        ]) == toset([for index in range(2) : azurerm_public_ip.vpn["${region_key}.${index}"].id])
      ])
    )
    error_message = "Both regional hubs must retain active-active VpnGw2AZ gateways and use BGP ASN 65515 for Route Server integration."
  }

  assert {
    condition = (
      toset([for ip in azurerm_public_ip.vpn : ip.name]) == toset([
        "NTPUS-EUS2-VPN-PIP-001", "NTPUS-EUS2-VPN-PIP-002",
        "NTPUS-CUS-VPN-PIP-001", "NTPUS-CUS-VPN-PIP-002"
      ]) &&
      alltrue([
        for key, ip in azurerm_public_ip.vpn :
        ip.location == var.regions[local.vpn_public_ips[key].region_key].location &&
        ip.resource_group_name == azurerm_resource_group.network.name &&
        ip.sku == "Standard" &&
        ip.allocation_method == "Static" &&
        toset(ip.zones) == toset(["1", "2", "3"])
      ])
    )
    error_message = "Each regional VPN gateway must have its two requested Standard static, zone-redundant public IPs in the correct region."
  }
}

run "circuit_onprem_vpn_connections" {
  command = plan

  override_resource {
    target          = azurerm_virtual_network_gateway.circuit["a"]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/NTPUS-Network-PRD-RG-001/providers/Microsoft.Network/virtualNetworkGateways/Circuit-A-VNG"
      bgp_settings = {
        peering_addresses = {
          default_addresses = ["10.38.0.132"]
        }
      }
    }
  }

  override_resource {
    target          = azurerm_virtual_network_gateway.circuit["b"]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/NTPUS-Network-PRD-RG-001/providers/Microsoft.Network/virtualNetworkGateways/Circuit-B-VNG"
      bgp_settings = {
        peering_addresses = {
          default_addresses = ["10.39.0.132"]
        }
      }
    }
  }

  override_resource {
    target          = azurerm_local_network_gateway.additional_network
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/localNetworkGateways/OnPremLocalGateway-001"
    }
  }

  assert {
    condition = (
      length(azurerm_virtual_network_gateway_connection.circuit_to_onprem) == 2 &&
      alltrue([
        for key, connection in azurerm_virtual_network_gateway_connection.circuit_to_onprem :
        connection.name == "OnPremLocalGateway-001-to-${var.circuit_sites[key].gateway_name}" &&
        connection.resource_group_name == azurerm_resource_group.network.name &&
        connection.location == var.circuit_sites[key].location &&
        connection.type == "IPsec" &&
        connection.connection_protocol == "IKEv2" &&
        connection.virtual_network_gateway_id == azurerm_virtual_network_gateway.circuit[key].id &&
        connection.local_network_gateway_id == azurerm_local_network_gateway.additional_network.id &&
        connection.bgp_enabled &&
        !connection.use_policy_based_traffic_selectors &&
        connection.tags == var.tags
      ])
    )
    error_message = "On-premises connections must terminate on the two circuit gateways, not the regional workload gateways."
  }
}

run "reciprocal_connections_use_matching_keys" {
  command = plan

  override_resource {
    target          = azurerm_virtual_network_gateway.additional_network
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/virtualNetworkGateways/Onprem-VNG-001"
      bgp_settings = {
        peering_addresses = {
          default_addresses = ["10.100.0.132"]
        }
      }
    }
  }

  override_resource {
    target          = azurerm_virtual_network_gateway_connection.circuit_to_onprem["a"]
    override_during = plan
    values = {
      shared_key = "test-only-east-key"
    }
  }

  override_resource {
    target          = azurerm_virtual_network_gateway_connection.circuit_to_onprem["b"]
    override_during = plan
    values = {
      shared_key = "test-only-central-key"
    }
  }

  assert {
    condition = (
      length(azurerm_local_network_gateway.circuit) == 4 &&
      length(azurerm_virtual_network_gateway_connection.onprem_to_circuit) == 4 &&
      alltrue([
        for key, connection in azurerm_virtual_network_gateway_connection.onprem_to_circuit :
        connection.virtual_network_gateway_id == azurerm_virtual_network_gateway.additional_network.id &&
        connection.type == "IPsec" &&
        connection.connection_protocol == "IKEv2" &&
        connection.bgp_enabled &&
        !connection.use_policy_based_traffic_selectors &&
        connection.shared_key == (
          local.circuit_public_ips[key].site_key == "a" ? "test-only-east-key" : "test-only-central-key"
        )
      ])
    )
    error_message = "On-premises must have exactly four reciprocal BGP/IKEv2 connections, each using its circuit's shared key."
  }
}

run "onprem_bastion_uses_its_own_hub_and_public_ip" {
  command = plan

  override_resource {
    target          = azurerm_subnet.additional_bastion[0]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/virtualNetworks/Onprem-VN-HUB-001/subnets/AzureBastionSubnet"
    }
  }

  override_resource {
    target          = azurerm_public_ip.additional_bastion[0]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/publicIPAddresses/Onprem-Bastion-PIP-001"
    }
  }

  assert {
    condition = (
      length(azurerm_bastion_host.additional_network) == 1 &&
      azurerm_bastion_host.additional_network[0].name == var.additional_network.bastion.name &&
      azurerm_bastion_host.additional_network[0].resource_group_name == azurerm_resource_group.additional_network.name &&
      azurerm_bastion_host.additional_network[0].location == var.additional_network.location &&
      azurerm_bastion_host.additional_network[0].sku == var.bastion_sku &&
      azurerm_bastion_host.additional_network[0].ip_configuration[0].subnet_id == azurerm_subnet.additional_bastion[0].id &&
      azurerm_bastion_host.additional_network[0].ip_configuration[0].public_ip_address_id == azurerm_public_ip.additional_bastion[0].id &&
      azurerm_subnet.additional_bastion[0].name == "AzureBastionSubnet" &&
      azurerm_subnet.additional_bastion[0].virtual_network_name == azurerm_virtual_network.additional_hub.name &&
      azurerm_subnet.additional_bastion[0].address_prefixes[0] == var.additional_network.bastion.subnet_prefix &&
      azurerm_public_ip.additional_bastion[0].name == var.additional_network.bastion.public_ip_name &&
      azurerm_public_ip.additional_bastion[0].resource_group_name == azurerm_resource_group.additional_network.name &&
      azurerm_public_ip.additional_bastion[0].location == var.additional_network.location &&
      azurerm_public_ip.additional_bastion[0].sku == "Standard" &&
      azurerm_public_ip.additional_bastion[0].allocation_method == "Static"
    )
    error_message = "On-premises Bastion must use its own hub's dedicated subnet and Standard static public IP in the on-premises resource group."
  }
}

run "onprem_standard_firewall_and_hybrid_policy" {
  command = plan

  override_resource {
    target          = azurerm_subnet.additional_firewall[0]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/virtualNetworks/Onprem-VN-HUB-001/subnets/AzureFirewallSubnet"
    }
  }

  override_resource {
    target          = azurerm_public_ip.additional_firewall[0]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/publicIPAddresses/Onprem-AFW-PIP-001"
    }
  }

  override_resource {
    target          = azurerm_firewall_policy.additional_network[0]
    override_during = plan
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/Onprem-RG-001/providers/Microsoft.Network/firewallPolicies/Onprem-AFW-001-policy"
    }
  }

  assert {
    condition = (
      length(azurerm_firewall.additional_network) == 1 &&
      azurerm_firewall.additional_network[0].name == var.additional_network.firewall.name &&
      azurerm_firewall.additional_network[0].resource_group_name == azurerm_resource_group.additional_network.name &&
      azurerm_firewall.additional_network[0].location == var.additional_network.location &&
      azurerm_firewall.additional_network[0].sku_name == "AZFW_VNet" &&
      azurerm_firewall.additional_network[0].sku_tier == "Standard" &&
      azurerm_firewall.additional_network[0].firewall_policy_id == azurerm_firewall_policy.additional_network[0].id &&
      azurerm_firewall_policy.additional_network[0].sku == "Standard" &&
      azurerm_firewall.additional_network[0].ip_configuration[0].subnet_id == azurerm_subnet.additional_firewall[0].id &&
      azurerm_firewall.additional_network[0].ip_configuration[0].public_ip_address_id == azurerm_public_ip.additional_firewall[0].id &&
      length(azurerm_firewall.additional_network[0].management_ip_configuration) == 0 &&
      azurerm_subnet.additional_firewall[0].name == "AzureFirewallSubnet" &&
      azurerm_subnet.additional_firewall[0].virtual_network_name == azurerm_virtual_network.additional_hub.name &&
      azurerm_subnet.additional_firewall[0].address_prefixes[0] == var.additional_network.firewall.subnet_prefix &&
      azurerm_public_ip.additional_firewall[0].sku == "Standard" &&
      azurerm_public_ip.additional_firewall[0].allocation_method == "Static" &&
      alltrue([for firewall in azurerm_firewall.regional : firewall.sku_tier == var.firewall_sku_tier])
    )
    error_message = "The on-premises hub must have its own Standard firewall and policy, dedicated subnet and static public IP, without a Basic management configuration or regional tier changes."
  }

  assert {
    condition = (
      azurerm_firewall_policy_rule_collection_group.additional_network[0].firewall_policy_id == azurerm_firewall_policy.additional_network[0].id &&
      one(azurerm_firewall_policy_rule_collection_group.additional_network[0].network_rule_collection).action == "Allow" &&
      length(one(azurerm_firewall_policy_rule_collection_group.additional_network[0].network_rule_collection).rule) == 2 &&
      alltrue([
        for rule in one(azurerm_firewall_policy_rule_collection_group.additional_network[0].network_rule_collection).rule :
        toset(rule.protocols) == toset(["Any"]) &&
        toset(rule.destination_ports) == toset(["*"]) &&
        (rule.name == "allow-onprem-to-azure" ? (
          toset(rule.source_addresses) == toset(local.onprem_spoke_prefixes) &&
          toset(rule.destination_addresses) == toset([for region in var.regions : region.region_address_space])
          ) : rule.name == "allow-azure-to-onprem" && (
          toset(rule.source_addresses) == toset([for region in var.regions : region.region_address_space]) &&
          toset(rule.destination_addresses) == toset(local.onprem_spoke_prefixes)
        ))
      ])
    )
    error_message = "Hybrid policy must permit initiation from either side only between both on-premises spokes and the configured regional ranges, without inter-spoke rules."
  }
}

run "onprem_optional_services_can_be_omitted" {
  command = plan

  variables {
    additional_network = {
      resource_group_name   = "Onprem-RG-001"
      location              = "eastus2"
      public_ip_name        = "Onprem-VPN-PIP-001"
      hub_name              = "Onprem-VN-HUB-001"
      hub_address_space     = "10.100.0.0/22"
      gateway_subnet_prefix = "10.100.0.128/27"
      spoke_name            = "Onprem-VN-Spoke-1"
      spoke_address_space   = "10.100.20.0/24"
      vpn_gateway = {
        name         = "Onprem-VNG-001"
        sku          = "VpnGw1AZ"
        bgp_settings = { asn = 65521 }
      }
      local_network_gateway = { name = "OnPremLocalGateway-001" }
    }
  }

  assert {
    condition = (
      length(azurerm_bastion_host.additional_network) == 0 &&
      length(azurerm_public_ip.additional_bastion) == 0 &&
      length(azurerm_subnet.additional_bastion) == 0 &&
      length(azurerm_firewall.additional_network) == 0 &&
      length(azurerm_firewall_policy.additional_network) == 0 &&
      length(azurerm_firewall_policy_rule_collection_group.additional_network) == 0 &&
      length(azurerm_public_ip.additional_firewall) == 0 &&
      length(azurerm_subnet.additional_firewall) == 0 &&
      length(azurerm_route_table.additional_spoke) == 0 &&
      length(azurerm_route_table.additional_gateway) == 0 &&
      length(azurerm_subnet_route_table_association.additional_spoke) == 0 &&
      length(azurerm_subnet_route_table_association.additional_gateway) == 0 &&
      length(azurerm_virtual_network.additional_extra_spoke) == 0 &&
      length(azurerm_subnet.additional_extra_spoke_workload) == 0 &&
      length(azurerm_virtual_network_peering.additional_hub_to_extra_spoke) == 0 &&
      length(azurerm_virtual_network_peering.additional_extra_spoke_to_hub) == 0 &&
      length(azurerm_subnet_route_table_association.additional_extra_spoke) == 0 &&
      output.additional_network.firewall_id == null &&
      !contains(keys(output.validation_manifest.inspection), "onprem") &&
      !contains(keys(local.diagnostic_targets), "firewall-onprem")
    )
    error_message = "Omitting optional Bastion and Firewall objects must omit those services, hybrid UDRs, diagnostics and inspection expectations."
  }
}

run "reject_extra_onprem_spoke_overlap" {
  command = plan

  variables {
    additional_network = {
      resource_group_name   = "Onprem-RG-001"
      location              = "eastus2"
      public_ip_name        = "Onprem-VPN-PIP-001"
      hub_name              = "Onprem-VN-HUB-001"
      hub_address_space     = "10.100.0.0/22"
      gateway_subnet_prefix = "10.100.0.128/27"
      spoke_name            = "Onprem-VN-Spoke-1"
      spoke_address_space   = "10.100.20.0/24"
      extra_spokes = {
        spoke_2 = { name = "Onprem-VN-Spoke-2", address_space = "10.100.20.0/24" }
      }
      vpn_gateway = {
        name         = "Onprem-VNG-001"
        sku          = "VpnGw1AZ"
        bgp_settings = { asn = 65521 }
      }
      local_network_gateway = { name = "OnPremLocalGateway-001" }
    }
  }

  expect_failures = [terraform_data.address_plan]
}

run "reject_extra_onprem_spoke_without_vm_host_address" {
  command = plan

  variables {
    additional_network = {
      resource_group_name   = "Onprem-RG-001"
      location              = "eastus2"
      public_ip_name        = "Onprem-VPN-PIP-001"
      hub_name              = "Onprem-VN-HUB-001"
      hub_address_space     = "10.100.0.0/22"
      gateway_subnet_prefix = "10.100.0.128/27"
      spoke_name            = "Onprem-VN-Spoke-1"
      spoke_address_space   = "10.100.20.0/24"
      extra_spokes = {
        spoke_2 = { name = "Onprem-VN-Spoke-2", address_space = "10.150.0.0/29" }
      }
      vpn_gateway = {
        name         = "Onprem-VNG-001"
        sku          = "VpnGw1AZ"
        bgp_settings = { asn = 65521 }
      }
      local_network_gateway = { name = "OnPremLocalGateway-001" }
    }
  }

  expect_failures = [var.additional_network]
}

run "reject_undersized_onprem_firewall_subnet" {
  command = plan

  variables {
    additional_network = {
      resource_group_name   = "Onprem-RG-001"
      location              = "eastus2"
      public_ip_name        = "Onprem-VPN-PIP-001"
      hub_name              = "Onprem-VN-HUB-001"
      hub_address_space     = "10.100.0.0/22"
      gateway_subnet_prefix = "10.100.0.128/27"
      spoke_name            = "Onprem-VN-Spoke-1"
      spoke_address_space   = "10.100.20.0/24"
      vpn_gateway = {
        name         = "Onprem-VNG-001"
        sku          = "VpnGw1AZ"
        bgp_settings = { asn = 65521 }
      }
      local_network_gateway = { name = "OnPremLocalGateway-001" }
      firewall = {
        name           = "Onprem-AFW-001"
        public_ip_name = "Onprem-AFW-PIP-001"
        subnet_prefix  = "10.100.0.64/27"
      }
    }
  }

  expect_failures = [var.additional_network]
}

run "reject_onprem_firewall_gateway_overlap" {
  command = plan

  variables {
    additional_network = {
      resource_group_name   = "Onprem-RG-001"
      location              = "eastus2"
      public_ip_name        = "Onprem-VPN-PIP-001"
      hub_name              = "Onprem-VN-HUB-001"
      hub_address_space     = "10.100.0.0/22"
      gateway_subnet_prefix = "10.100.0.128/27"
      spoke_name            = "Onprem-VN-Spoke-1"
      spoke_address_space   = "10.100.20.0/24"
      vpn_gateway = {
        name         = "Onprem-VNG-001"
        sku          = "VpnGw1AZ"
        bgp_settings = { asn = 65521 }
      }
      local_network_gateway = { name = "OnPremLocalGateway-001" }
      firewall = {
        name           = "Onprem-AFW-001"
        public_ip_name = "Onprem-AFW-PIP-001"
        subnet_prefix  = "10.100.0.128/26"
      }
    }
  }

  expect_failures = [var.additional_network]
}

run "reject_onprem_firewall_bastion_overlap" {
  command = plan

  variables {
    additional_network = {
      resource_group_name   = "Onprem-RG-001"
      location              = "eastus2"
      public_ip_name        = "Onprem-VPN-PIP-001"
      hub_name              = "Onprem-VN-HUB-001"
      hub_address_space     = "10.100.0.0/22"
      gateway_subnet_prefix = "10.100.0.128/27"
      spoke_name            = "Onprem-VN-Spoke-1"
      spoke_address_space   = "10.100.20.0/24"
      vpn_gateway = {
        name         = "Onprem-VNG-001"
        sku          = "VpnGw1AZ"
        bgp_settings = { asn = 65521 }
      }
      local_network_gateway = { name = "OnPremLocalGateway-001" }
      firewall = {
        name           = "Onprem-AFW-001"
        public_ip_name = "Onprem-AFW-PIP-001"
        subnet_prefix  = "10.100.1.0/26"
      }
      bastion = {
        name           = "Onprem-Bastion-001"
        public_ip_name = "Onprem-Bastion-PIP-001"
        subnet_prefix  = "10.100.1.0/26"
      }
    }
  }

  expect_failures = [var.additional_network]
}

run "reject_onprem_firewall_outside_hub" {
  command = plan

  variables {
    additional_network = {
      resource_group_name   = "Onprem-RG-001"
      location              = "eastus2"
      public_ip_name        = "Onprem-VPN-PIP-001"
      hub_name              = "Onprem-VN-HUB-001"
      hub_address_space     = "10.100.0.0/22"
      gateway_subnet_prefix = "10.100.0.128/27"
      spoke_name            = "Onprem-VN-Spoke-1"
      spoke_address_space   = "10.100.20.0/24"
      vpn_gateway = {
        name         = "Onprem-VNG-001"
        sku          = "VpnGw1AZ"
        bgp_settings = { asn = 65521 }
      }
      local_network_gateway = { name = "OnPremLocalGateway-001" }
      firewall = {
        name           = "Onprem-AFW-001"
        public_ip_name = "Onprem-AFW-PIP-001"
        subnet_prefix  = "10.101.0.0/26"
      }
    }
  }

  expect_failures = [var.additional_network]
}

run "reject_undersized_onprem_bastion_subnet" {
  command = plan

  variables {
    additional_network = {
      resource_group_name   = "Onprem-RG-001"
      location              = "eastus2"
      public_ip_name        = "Onprem-VPN-PIP-001"
      hub_name              = "Onprem-VN-HUB-001"
      hub_address_space     = "10.100.0.0/22"
      gateway_subnet_prefix = "10.100.0.128/27"
      spoke_name            = "Onprem-VN-Spoke-1"
      spoke_address_space   = "10.100.20.0/24"
      vpn_gateway = {
        name         = "Onprem-VNG-001"
        sku          = "VpnGw1AZ"
        bgp_settings = { asn = 65521 }
      }
      local_network_gateway = { name = "OnPremLocalGateway-001" }
      bastion = {
        name           = "Onprem-Bastion-001"
        public_ip_name = "Onprem-Bastion-PIP-001"
        subnet_prefix  = "10.100.1.0/27"
      }
    }
  }

  expect_failures = [var.additional_network]
}

run "reject_overlapping_onprem_bastion_subnet" {
  command = plan

  variables {
    additional_network = {
      resource_group_name   = "Onprem-RG-001"
      location              = "eastus2"
      public_ip_name        = "Onprem-VPN-PIP-001"
      hub_name              = "Onprem-VN-HUB-001"
      hub_address_space     = "10.100.0.0/22"
      gateway_subnet_prefix = "10.100.0.128/27"
      spoke_name            = "Onprem-VN-Spoke-1"
      spoke_address_space   = "10.100.20.0/24"
      vpn_gateway = {
        name         = "Onprem-VNG-001"
        sku          = "VpnGw1AZ"
        bgp_settings = { asn = 65521 }
      }
      local_network_gateway = { name = "OnPremLocalGateway-001" }
      bastion = {
        name           = "Onprem-Bastion-001"
        public_ip_name = "Onprem-Bastion-PIP-001"
        subnet_prefix  = "10.100.0.128/26"
      }
    }
  }

  expect_failures = [var.additional_network]
}

run "reject_reserved_remote_asn" {
  command = plan

  variables {
    additional_network = {
      resource_group_name   = "Onprem-RG-001"
      location              = "eastus2"
      public_ip_name        = "Onprem-VPN-PIP-001"
      hub_name              = "Onprem-VN-HUB-001"
      hub_address_space     = "10.100.0.0/22"
      gateway_subnet_prefix = "10.100.0.128/27"
      spoke_name            = "Onprem-VN-Spoke-1"
      spoke_address_space   = "10.100.20.0/24"
      vpn_gateway = {
        name         = "Onprem-VNG-001"
        sku          = "VpnGw1AZ"
        bgp_settings = { asn = 65517 }
      }
      local_network_gateway = { name = "OnPremLocalGateway-001" }
    }
  }

  expect_failures = [azurerm_local_network_gateway.additional_network]
}

run "reject_shared_resource_group" {
  command = plan

  variables {
    resource_group_name = "Onprem-RG-001"
  }

  expect_failures = [azurerm_resource_group.additional_network]
}

run "create_mock_public_ips" {
  command = apply

  plan_options {
    target = [
      azurerm_public_ip.firewall,
      azurerm_public_ip.firewall_management,
      azurerm_public_ip.additional_firewall,
      azurerm_public_ip.bastion,
      azurerm_public_ip.additional_bastion,
      azurerm_public_ip.vpn,
      azurerm_public_ip.route_server,
      azurerm_public_ip.additional_network,
      azurerm_public_ip.circuit
    ]
  }
}

run "all_public_ips_allow_replacement_and_deletion" {
  command = apply

  plan_options {
    target = [
      azurerm_public_ip.firewall,
      azurerm_public_ip.firewall_management,
      azurerm_public_ip.additional_firewall,
      azurerm_public_ip.bastion,
      azurerm_public_ip.additional_bastion,
      azurerm_public_ip.vpn,
      azurerm_public_ip.route_server,
      azurerm_public_ip.additional_network,
      azurerm_public_ip.circuit
    ]
    replace = [
      azurerm_public_ip.firewall["eastus2"],
      azurerm_public_ip.firewall["centralus"],
      azurerm_public_ip.firewall_management["eastus2"],
      azurerm_public_ip.firewall_management["centralus"],
      azurerm_public_ip.additional_firewall[0],
      azurerm_public_ip.bastion["eastus2"],
      azurerm_public_ip.bastion["centralus"],
      azurerm_public_ip.additional_bastion[0],
      azurerm_public_ip.vpn["eastus2.0"],
      azurerm_public_ip.vpn["eastus2.1"],
      azurerm_public_ip.vpn["centralus.0"],
      azurerm_public_ip.vpn["centralus.1"],
      azurerm_public_ip.route_server["eastus2"],
      azurerm_public_ip.route_server["centralus"],
      azurerm_public_ip.additional_network,
      azurerm_public_ip.circuit["a.0"],
      azurerm_public_ip.circuit["a.1"],
      azurerm_public_ip.circuit["b.0"],
      azurerm_public_ip.circuit["b.1"]
    ]
  }
}

mock_provider "azurerm" {}

run "networks_without_gateway_transit" {
  command = plan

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
    condition = alltrue([
      for peering in concat(
        values(azurerm_virtual_network_peering.hub_to_spoke),
        values(azurerm_virtual_network_peering.spoke_to_hub),
        [
          azurerm_virtual_network_peering.additional_hub_to_spoke,
          azurerm_virtual_network_peering.additional_spoke_to_hub
        ]
      ) :
      peering.allow_virtual_network_access &&
      peering.allow_forwarded_traffic &&
      !peering.allow_gateway_transit &&
      !peering.use_remote_gateways
    ])
    error_message = "Hub-spoke peering must retain network access and forwarding without gateway transit or remote gateways."
  }
}

run "additional_standalone_public_ip" {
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
      ip_address = "203.0.113.10"
    }
  }

  assert {
    condition = (
      azurerm_local_network_gateway.additional_network.name == "OnPremLocalGateway-001" &&
      azurerm_local_network_gateway.additional_network.resource_group_name == azurerm_resource_group.additional_network.name &&
      azurerm_local_network_gateway.additional_network.location == "eastus2" &&
      azurerm_local_network_gateway.additional_network.gateway_address == azurerm_public_ip.additional_network.ip_address &&
      toset(azurerm_local_network_gateway.additional_network.address_space) == toset(["10.150.0.0/16", "10.160.0.0/16"]) &&
      azurerm_local_network_gateway.additional_network.bgp_settings[0].asn == 65515 &&
      azurerm_local_network_gateway.additional_network.bgp_settings[0].bgp_peering_address == "172.147.229.48" &&
      azurerm_local_network_gateway.additional_network.tags == var.tags
    )
    error_message = "OnPremLocalGateway-001 must retain its endpoint and prefixes in eastus2 with BGP ASN 65515 and peering address 172.147.229.48."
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
        !gateway.bgp_enabled &&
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
    error_message = "Both existing regional hubs must receive active-active VpnGw2AZ gateways using their own GatewaySubnets and both regional public IPs, without enabling BGP."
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

run "reject_shared_resource_group" {
  command = plan

  variables {
    resource_group_name = "Onprem-RG-001"
  }

  expect_failures = [azurerm_resource_group.additional_network]
}

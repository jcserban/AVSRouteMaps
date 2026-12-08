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
  description = "Additional resource group and hub/spoke VNet IDs."
  value = {
    resource_group_name = azurerm_resource_group.additional_network.name
    hub_vnet_id         = azurerm_virtual_network.additional_hub.id
    spoke_vnet_id       = azurerm_virtual_network.additional_spoke.id
  }
}

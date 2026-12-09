variable "subscription_id" {
  description = "Azure subscription that will contain the hub-and-spoke infrastructure."
  type        = string
}

variable "resource_group_name" {
  description = "Name of the resource group for the regional networks."
  type        = string
}

variable "resource_group_location" {
  description = "Azure region for the resource group's metadata."
  type        = string
}

variable "tags" {
  description = "Tags applied to supported Azure resources."
  type        = map(string)
}

variable "regions" {
  description = "Regional hub, spoke, route server, firewall, Bastion, and optional VPN gateway configuration."
  type = map(object({
    location                           = string
    region_address_space               = string
    bastion_name                       = string
    bastion_public_ip_name             = string
    route_server_name                  = string
    route_server_public_ip_name        = string
    firewall_name                      = string
    firewall_public_ip_name            = string
    firewall_management_public_ip_name = string
    vpn_gateway = optional(object({
      name            = string
      sku             = string
      public_ip_names = tuple([string, string])
      bgp_settings = optional(object({
        asn = number
      }))
    }))
    hub = object({
      name          = string
      address_space = string
      subnets       = map(string)
    })
    spokes = map(object({
      name          = string
      address_space = string
    }))
  }))

  validation {
    condition     = length(var.regions) == 2
    error_message = "Configure exactly two Azure regions."
  }

  validation {
    condition = alltrue([
      for region in var.regions :
      region.vpn_gateway == null ? true : length(toset(region.vpn_gateway.public_ip_names)) == 2
    ])
    error_message = "Each active-active regional VPN gateway requires two distinct public IP names."
  }
}

variable "route_server_sku" {
  description = "Azure Route Server SKU."
  type        = string
}

variable "firewall_sku_name" {
  description = "Azure Firewall SKU name."
  type        = string
}

variable "firewall_sku_tier" {
  description = "Azure Firewall tier; Basic is the lowest-cost tier."
  type        = string
}

variable "workload_subnet_name" {
  description = "Name of the workload subnet created in each spoke VNet."
  type        = string
}

variable "bastion_sku" {
  description = "Azure Bastion SKU."
  type        = string
}

variable "additional_network" {
  description = "Simulated on-premises hub and spoke with a BGP VPN gateway, its public IP, and a local network gateway representing that endpoint."
  type = object({
    resource_group_name   = string
    location              = string
    public_ip_name        = string
    hub_name              = string
    hub_address_space     = string
    gateway_subnet_prefix = string
    spoke_name            = string
    spoke_address_space   = string
    vpn_gateway = object({
      name = string
      sku  = string
      bgp_settings = object({
        asn = number
      })
    })
    local_network_gateway = object({
      name = string
    })
  })

  validation {
    condition = alltrue([
      for prefix in [
        var.additional_network.hub_address_space,
        var.additional_network.gateway_subnet_prefix,
        var.additional_network.spoke_address_space
      ] : can(cidrnetmask(prefix))
    ])
    error_message = "Additional network address spaces and the gateway subnet must be valid IPv4 CIDR prefixes."
  }

}

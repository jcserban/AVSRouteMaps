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
  description = "Two workload regions with Route Server, active-active ASN 65515 VPN gateways, and regional /16 spoke summaries."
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
    condition = (
      length(var.regions) == 2 &&
      length(toset([for region in var.regions : region.region_address_space])) == 2
    )
    error_message = "Configure exactly two Azure regions with distinct regional /16 summaries."
  }

  validation {
    condition = alltrue([
      for region in var.regions :
      region.vpn_gateway == null ? true : length(toset(region.vpn_gateway.public_ip_names)) == 2
    ])
    error_message = "Each active-active regional VPN gateway requires two distinct public IP names."
  }

  validation {
    condition = alltrue([
      for region in var.regions : try(region.vpn_gateway.bgp_settings.asn == 65515, false)
    ])
    error_message = "Both workload regions require BGP-enabled VPN gateways with ASN 65515 for co-located Route Server integration."
  }

  validation {
    condition = try(alltrue([
      for region in var.regions :
      can(cidrnetmask(region.region_address_space)) &&
      split("/", region.region_address_space)[1] == "16" &&
      cidrhost(region.region_address_space, 0) == split("/", region.region_address_space)[0] &&
      length(region.spokes) > 0 &&
      alltrue([
        for prefix in concat([region.hub.address_space], [for spoke in region.spokes : spoke.address_space]) :
        can(cidrnetmask(prefix)) &&
        tonumber(split("/", prefix)[1]) > 16 &&
        cidrhost(prefix, 0) == split("/", prefix)[0] &&
        cidrhost("${cidrhost(prefix, 0)}/16", 0) == cidrhost(region.region_address_space, 0)
      ])
    ]), false)
    error_message = "Each regional summary must be a canonical IPv4 /16 containing its canonical, more-specific hub and spoke prefixes."
  }
}

variable "circuit_sites" {
  description = "Two independent managed active-active VPN transit hubs, each connected to both workload regions. These are circuit surrogates, not NVAs."
  type = map(object({
    location              = string
    hub_name              = string
    address_space         = string
    gateway_subnet_prefix = string
    gateway_name          = string
    gateway_sku           = string
    public_ip_names       = tuple([string, string])
    asn                   = number
  }))

  default = {
    a = {
      location              = "eastus2"
      hub_name              = "Circuit-A-Transit-VNet"
      address_space         = "10.38.0.0/22"
      gateway_subnet_prefix = "10.38.0.128/27"
      gateway_name          = "Circuit-A-VNG"
      gateway_sku           = "VpnGw1AZ"
      public_ip_names       = ["Circuit-A-VPN-PIP-001", "Circuit-A-VPN-PIP-002"]
      asn                   = 65011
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

  validation {
    condition = (
      toset(keys(var.circuit_sites)) == toset(["a", "b"]) &&
      length(toset([for site in var.circuit_sites : site.location])) == 2 &&
      length(toset([for site in var.circuit_sites : site.asn])) == 2 &&
      length(toset(flatten([for site in var.circuit_sites : site.public_ip_names]))) == 4
    )
    error_message = "Configure circuit sites a and b in different regions, with different ASNs and four distinct public IP names."
  }

  validation {
    condition = try(alltrue([
      for site in var.circuit_sites :
      can(cidrnetmask(site.address_space)) &&
      can(cidrnetmask(site.gateway_subnet_prefix)) &&
      tonumber(split("/", site.gateway_subnet_prefix)[1]) <= 27 &&
      tonumber(split("/", site.gateway_subnet_prefix)[1]) > tonumber(split("/", site.address_space)[1]) &&
      cidrhost(site.address_space, 0) == split("/", site.address_space)[0] &&
      cidrhost(site.gateway_subnet_prefix, 0) == split("/", site.gateway_subnet_prefix)[0] &&
      cidrhost("${cidrhost(site.gateway_subnet_prefix, 0)}/${split("/", site.address_space)[1]}", 0) == cidrhost(site.address_space, 0) &&
      contains(["VpnGw1AZ", "VpnGw2AZ", "VpnGw3AZ"], site.gateway_sku) &&
      floor(site.asn) == site.asn && site.asn >= 64512 && site.asn <= 65534
    ]), false)
    error_message = "Circuit sites require canonical IPv4 ranges, a contained GatewaySubnet of /27 or larger, a Generation 1-compatible VpnGw1AZ/2AZ/3AZ SKU, and a private 16-bit ASN."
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
  description = "Simulated on-premises hub and spokes with a BGP VPN gateway, its public IP, a local network gateway, optional Standard Firewall hybrid inspection, and optional Azure Bastion."
  type = object({
    resource_group_name   = string
    location              = string
    public_ip_name        = string
    hub_name              = string
    hub_address_space     = string
    gateway_subnet_prefix = string
    spoke_name            = string
    spoke_address_space   = string
    extra_spokes = optional(map(object({
      name          = string
      address_space = string
    })), {})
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
    firewall = optional(object({
      name           = string
      public_ip_name = string
      subnet_prefix  = string
    }))
    bastion = optional(object({
      name           = string
      public_ip_name = string
      subnet_prefix  = string
    }))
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

  validation {
    condition = try(alltrue([
      for spoke in var.additional_network.extra_spokes :
      can(cidrnetmask(spoke.address_space)) &&
      tonumber(split("/", spoke.address_space)[1]) <= 28 &&
      cidrhost(spoke.address_space, 0) == split("/", spoke.address_space)[0]
    ]), false)
    error_message = "Extra on-premises spokes require canonical IPv4 /28 or larger prefixes so host address 10 is available for the validation VM."
  }

  validation {
    condition = length(toset(concat(
      [var.additional_network.spoke_name],
      [for spoke in var.additional_network.extra_spokes : spoke.name]
    ))) == 1 + length(var.additional_network.extra_spokes)
    error_message = "All on-premises spoke VNet names must be distinct."
  }

  validation {
    condition = var.additional_network.firewall == null ? true : try(
      can(cidrnetmask(var.additional_network.firewall.subnet_prefix)) &&
      tonumber(split("/", var.additional_network.firewall.subnet_prefix)[1]) <= 26 &&
      tonumber(split("/", var.additional_network.firewall.subnet_prefix)[1]) > tonumber(split("/", var.additional_network.hub_address_space)[1]) &&
      cidrhost(var.additional_network.firewall.subnet_prefix, 0) == split("/", var.additional_network.firewall.subnet_prefix)[0] &&
      cidrhost("${cidrhost(var.additional_network.firewall.subnet_prefix, 0)}/${split("/", var.additional_network.hub_address_space)[1]}", 0) == cidrhost(var.additional_network.hub_address_space, 0) &&
      alltrue([
        for prefix in concat(
          [var.additional_network.gateway_subnet_prefix],
          var.additional_network.bastion == null ? [] : [var.additional_network.bastion.subnet_prefix]
        ) :
        cidrhost("${cidrhost(var.additional_network.firewall.subnet_prefix, 0)}/${min(tonumber(split("/", var.additional_network.firewall.subnet_prefix)[1]), tonumber(split("/", prefix)[1]))}", 0) !=
        cidrhost("${cidrhost(prefix, 0)}/${min(tonumber(split("/", var.additional_network.firewall.subnet_prefix)[1]), tonumber(split("/", prefix)[1]))}", 0)
      ]),
      false
    )
    error_message = "The on-premises Firewall subnet must be a canonical IPv4 /26 or larger inside the hub, without overlapping GatewaySubnet or AzureBastionSubnet."
  }

  validation {
    condition = var.additional_network.bastion == null ? true : try(
      can(cidrnetmask(var.additional_network.bastion.subnet_prefix)) &&
      tonumber(split("/", var.additional_network.bastion.subnet_prefix)[1]) <= 26 &&
      tonumber(split("/", var.additional_network.bastion.subnet_prefix)[1]) > tonumber(split("/", var.additional_network.hub_address_space)[1]) &&
      cidrhost(var.additional_network.bastion.subnet_prefix, 0) == split("/", var.additional_network.bastion.subnet_prefix)[0] &&
      cidrhost("${cidrhost(var.additional_network.bastion.subnet_prefix, 0)}/${split("/", var.additional_network.hub_address_space)[1]}", 0) == cidrhost(var.additional_network.hub_address_space, 0) &&
      cidrhost("${cidrhost(var.additional_network.bastion.subnet_prefix, 0)}/${min(tonumber(split("/", var.additional_network.bastion.subnet_prefix)[1]), tonumber(split("/", var.additional_network.gateway_subnet_prefix)[1]))}", 0) !=
      cidrhost("${cidrhost(var.additional_network.gateway_subnet_prefix, 0)}/${min(tonumber(split("/", var.additional_network.bastion.subnet_prefix)[1]), tonumber(split("/", var.additional_network.gateway_subnet_prefix)[1]))}", 0),
      false
    )
    error_message = "The on-premises Bastion subnet must be a canonical IPv4 /26 or larger inside the hub, without overlapping GatewaySubnet."
  }
}

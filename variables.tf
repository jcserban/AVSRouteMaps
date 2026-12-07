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
  description = "Regional hub, spoke, route server, firewall, and ExpressRoute gateway configuration."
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
    gateway_name                       = string
    gateway_public_ip_name             = string
    gateway_connection_name            = string
    hub = object({
      name          = string
      address_space = string
      subnets       = map(string)
    })
    spokes = map(object({
      name          = string
      address_space = string
      vm_name       = string
      computer_name = string
    }))
  }))

  validation {
    condition     = length(var.regions) == 2
    error_message = "Configure exactly two Azure regions."
  }
}

variable "on_prem_address_spaces" {
  description = "On-premises address spaces expected to be advertised over ExpressRoute private peering."
  type        = set(string)

  validation {
    condition = alltrue([
      for prefix in var.on_prem_address_spaces : can(cidrnetmask(prefix))
    ])
    error_message = "Each on-premises address space must be a valid IPv4 CIDR prefix."
  }
}

variable "express_route_circuit_id" {
  description = "Resource ID of the existing ExpressRoute circuit with private peering configured."
  type        = string

  validation {
    condition     = can(regex("^/subscriptions/[^/]+/resourceGroups/[^/]+/providers/Microsoft\\.Network/expressRouteCircuits/[^/]+$", var.express_route_circuit_id))
    error_message = "Provide a valid ExpressRoute circuit resource ID."
  }
}

variable "express_route_authorization_keys" {
  description = "Optional per-region ExpressRoute circuit authorization keys for cross-subscription VNet links."
  type        = map(string)
  default     = {}
  sensitive   = true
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

variable "express_route_gateway_sku" {
  description = "ExpressRoute virtual network gateway SKU."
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

variable "windows_vm_size" {
  description = "Azure VM size used for the Windows test VM in each spoke."
  type        = string
}

variable "windows_vm_admin_username" {
  description = "Local administrator account name for the Windows spoke VMs."
  type        = string
}

variable "windows_vm_admin_passwords" {
  description = "Unique local administrator passwords keyed by region-spoke key."
  type        = map(string)
  sensitive   = true
}

variable "windows_image_publisher" {
  description = "Publisher of the Windows Server image."
  type        = string
}

variable "windows_image_offer" {
  description = "Offer of the Windows Server image."
  type        = string
}

variable "windows_image_sku" {
  description = "SKU of the Windows Server image."
  type        = string
}

variable "windows_image_version" {
  description = "Version of the Windows Server image; use latest to select the current image."
  type        = string
}

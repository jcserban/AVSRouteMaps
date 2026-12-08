# AVSRouteMaps Terraform

Terraform configuration for a two-region Azure hub-and-spoke network, plus an
isolated East US 2 hub and spoke in a separate resource group. Both original
regional hubs have active-active VPN gateways; the additional hub has no gateway;
no VPN connections are deployed.

![AVSRouteMaps two-region Azure network infographic](architecture-infographic.svg)

For the resource relationships and routed traffic paths, see the
[Azure architecture diagram](azure-architecture-diagram.md).

## Deployment inventory

The configuration creates two resource groups, three hub VNets, seven spoke
VNets, their peering and routing, and the Azure network resources listed below.
Names, address ranges, SKUs, and tags are provided through `variables.tf` and
`terraform.tfvars`.

| Region | Regional address space | Hub VNet | Hub address space |
| --- | --- | --- | --- |
| East US 2 | `10.36.0.0/16` | `NTPUS-EUS2-VN-EXR-HUB-PRD-001` | `10.36.0.0/22` |
| Central US | `10.37.0.0/16` | `NTPUS-CUS-VN-EXR-HUB-PRD-001` | `10.37.0.0/22` |

| Region | Spoke VNet | Address space |
| --- | --- | --- |
| East US 2 | `NTPUS-EUS2-VN-Spoke-1` | `10.36.20.0/24` |
| East US 2 | `NTPUS-EUS2-VN-Spoke-2` | `10.36.21.0/24` |
| East US 2 | `NTPUS-EUS2-VN-Spoke-3` | `10.36.22.0/24` |
| Central US | `NTPUS-CUS-VN-Spoke-1` | `10.37.20.0/24` |
| Central US | `NTPUS-CUS-VN-Spoke-2` | `10.37.21.0/24` |
| Central US | `NTPUS-CUS-VN-Spoke-3` | `10.37.22.0/24` |

### Hub subnets

The provided firewall and Route Server subnet sizes/names were adjusted to
Azure service requirements. Basic Azure Firewall also requires a management
subnet and a second public IP. Azure Bastion requires its own `/26` subnet.

| Region | Subnet | Address prefix |
| --- | --- | --- |
| East US 2 | `RouteServerSubnet` | `10.36.0.0/26` |
| East US 2 | `AzureFirewallSubnet` | `10.36.0.64/26` |
| East US 2 | `GatewaySubnet` (VPN gateway) | `10.36.0.128/27` |
| East US 2 | `AzureFirewallManagementSubnet` | `10.36.0.192/26` |
| East US 2 | `AzureBastionSubnet` | `10.36.1.0/26` |
| Central US | `RouteServerSubnet` | `10.37.0.0/26` |
| Central US | `GatewaySubnet` (VPN gateway) | `10.37.0.128/27` |
| Central US | `AzureFirewallSubnet` | `10.37.1.64/26` |
| Central US | `AzureFirewallManagementSubnet` | `10.37.1.128/26` |
| Central US | `AzureBastionSubnet` | `10.37.1.192/26` |

### Regional services

Each of the two original regional hubs contains:

- One Azure Route Server, with a Standard static public IP and
  `branch_to_branch_traffic_enabled` enabled.
- One Azure Firewall Basic with a Basic-tier Firewall Policy. The policy
  permits all IP protocols and ports in both directions between
  `10.36.0.0/16` and `10.37.0.0/16`.
- One Azure Firewall management public IP, as required by the Basic tier.
- One Basic Azure Bastion host with a Standard static public IP.

Azure Firewall does not support native BGP peering with Azure Route Server.
The firewall traffic path is controlled with user-defined routes.
Route Server's branch-to-branch setting is retained, but no BGP
peers are configured for route exchange.

The East US 2 hub `NTPUS-EUS2-VN-EXR-HUB-PRD-001` also contains
`NTPUS-EUS2-VPN-GW-001`: a route-based, active-active `VpnGw2AZ` VPN gateway.
It uses `NTPUS-EUS2-VPN-PIP-001` and `NTPUS-EUS2-VPN-PIP-002`, both Standard
static public IPs spanning zones 1/2/3. BGP is disabled on this gateway.
The Central US hub `NTPUS-CUS-VN-EXR-HUB-PRD-001` contains
`NTPUS-CUS-VPN-GW-001` with the same SKU and active-active, route-based
configuration, using `NTPUS-CUS-VPN-PIP-001` and `NTPUS-CUS-VPN-PIP-002`
as Standard static public IPs spanning zones 1/2/3. BGP is also disabled.
VPN connections and gateway transit remain
unconfigured.

### Spoke services

Each spoke contains:

- One `WorkloadSubnet` using the spoke's full `/24` address space.

No virtual machines, NICs, NSGs, or other workload compute resources are
deployed in the spokes. Bastion hosts are created in the hubs, but this
configuration does not create target VMs.

The workload subnet uses the entire spoke prefix. To add more subnet
segmentation, update the spoke address/subnet configuration and route-table
associations.

### Additional hub and spoke

`additional-network.tf` extends the same Terraform configuration and state;
it is not a separately deployed stack. The example creates:

| Resource | Name / configuration |
| --- | --- |
| Resource group | `Onprem-RG-001` in `eastus2` |
| Standalone public IP | `Onprem-VPN-PIP-001`; Standard static IPv4, zones 1/2/3 |
| Local network gateway | `OnPremLocalGateway-001` in `eastus2`; endpoint from `Onprem-VPN-PIP-001`; prefixes `10.150.0.0/16`, `10.160.0.0/16` |
| Hub VNet | `Onprem-VN-HUB-001`, `10.100.0.0/22` |
| GatewaySubnet (reserved, no gateway) | `10.100.0.128/27` |
| Spoke VNet | `Onprem-VN-Spoke-1`, `10.100.20.0/24` |
| WorkloadSubnet | Spoke's full `10.100.20.0/24` |

Bidirectional hub-spoke peering enables network access and forwarded traffic,
with gateway transit and remote gateway usage disabled. The additional
network does not add Firewall, Route Server, Bastion, or workload VMs.
It has no peering or VPN links to the original regional hubs and is therefore
isolated from them. The original east-west UDRs and firewall policies are
unchanged.

The standalone public IP is not attached to a VPN gateway or NIC.
The local network gateway references its allocated address as a remote endpoint;
this is a resource-group-level definition, not an attachment to the Onprem VNet.
The local network gateway has BGP ASN `65515` and peering address
`172.147.229.48`. The BGP peering address must belong to the same remote VPN
device represented by the public endpoint; a public endpoint address is not
normally the device's BGP peering address. Verify this supplied address against
the device's actual BGP configuration before deployment.
No VPN connection is configured. The public IP alone does not provide a VPN
device, so these resources do not establish VPN connectivity or a BGP session.

## Connectivity and traffic flow

- Each regional hub and its three spokes are peered in both directions.
  Forwarded traffic is enabled; gateway transit and remote gateways are disabled.
- The two hub VNets are globally peered with forwarded traffic enabled.
- Each original regional workload subnet has a route for the other region's `/16` to its local
  Azure Firewall.
- Each `AzureFirewallSubnet` has a route for the other region's `/16` to the
  remote regional firewall. Cross-region flows therefore traverse both
  firewalls, and the return path traverses them in reverse.
- There is no on-premises connection, VNet-to-VNet VPN, or gateway route
  propagation. The two regional hubs host VPN gateways; the additional hub's
  `GatewaySubnet` remains reserved.
- Azure Bastion is deployed in each hub for private access to workloads that
  may be added to the peered VNets; no Bastion target VMs are deployed here.

The east-west Firewall Policy rule is intentionally broad: it allows every
protocol and port between the two regional aggregate ranges. Review that access
scope before deployment. No other workload-specific firewall rules are
configured.

## Variables and outputs

- `variables.tf` declares the inputs.
- Copy `terraform.tfvars.example` to `terraform.tfvars` and replace the
  subscription and network values. `terraform.tfvars` is
  ignored by Git.
- `additional_network` configures the additional resource group, hub, spoke,
  location, standalone `public_ip_name`, address spaces, and reserved gateway subnet. The gateway subnet
  must be inside the hub. Keep network ranges non-overlapping before adding
  any future external connectivity.
- `additional_network.local_network_gateway` configures the local network
  gateway name, address prefixes, and `bgp_settings` (remote ASN and BGP peering
  address). It uses `additional_network.location`
  and the allocated address of the public IP named by
  `additional_network.public_ip_name`; no numeric IP needs to be copied into
  `terraform.tfvars`.
- No shared keys are required because no VPN connections are configured.
- `regions.<region>.vpn_gateway` configures each regional gateway name, SKU,
  and two public IP names. Omit `vpn_gateway` for regions without a gateway.

Terraform outputs include regional prefixes, hub and spoke VNet IDs,
Route Server IDs, Bastion host IDs, and Firewall private IPs.
The `additional_network` output includes the new resource group name, VNet
IDs only. VPN-related outputs and the external on-premises prefix output
have been removed.

With Terraform 1.9 or later (for plan-time test overrides), validate the network topology without Azure access:

```powershell
terraform test '-var-file=terraform.tfvars.example'
```

The tests use a mock Azure provider; they do not deploy resources or verify
live connectivity.

## Configure and deploy

1. Copy `terraform.tfvars.example` to `terraform.tfvars` and supply real
   subscription and network values, including `additional_network`.
2. Authenticate with Azure and select the target subscription:

   ```powershell
   az login
   az account set --subscription "<subscription-id>"
   ```

3. Initialize, validate, and review the plan:

   ```powershell
   terraform init
   terraform fmt -check -recursive
   terraform validate
   terraform plan
   ```

4. Apply only after reviewing the plan:

   ```powershell
   terraform apply
   ```

The default Terraform state is local. Configure a secured remote backend
before using this configuration collaboratively or in production. Firewall,
Bastion, Route Server, and public IP resources incur Azure charges.

## Updating gateways in an existing deployment

Review a fresh Terraform plan before applying. Previously managed VPN
gateways other than the East US 2 and Central US gateways, their public IPs,
local network gateways, and connections may be destroyed. `Onprem-VNG-001`
and its dedicated public IPs `OnpremVPN-PIP-001` and `OnpremVPN-PIP-002` will be
destroyed on apply if previously deployed in this state. Its VNet and reserved
GatewaySubnet are retained. The two regional gateways and their public IPs
remain managed by this configuration. Previous on-premises
connectivity and the links from the Onprem hub to
East US 2 and Central US will be lost. Gateway-transit peering settings are
disabled, while VNets, subnets, other peering, firewalls, Route Servers, and
Bastion hosts are retained.

Remove `additional_network.vpn_gateway` from variable sources. Remove obsolete
VPN inputs from other variable sources and update consumers of
the removed VPN outputs. Existing hub VNet names containing `EXR` are
intentionally retained to avoid replacing unrelated networks.
Discard previously saved plans; do not apply a plan generated before this
change. No Azure resource changes occur until a reviewed plan is applied.

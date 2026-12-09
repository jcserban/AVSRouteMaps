# AVSRouteMaps Terraform

Terraform configuration for a two-region Azure hub-and-spoke network, plus an
simulated on-premises East US 2 hub and spoke in a separate resource group.
Both original regional hubs have active-active, BGP-enabled VPN gateways.
The Onprem hub has an active-standby gateway, with reciprocal IPsec/IKEv2
connections to both regions.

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
static public IPs spanning zones 1/2/3. BGP is enabled with ASN `65015`.
The Central US hub `NTPUS-CUS-VN-EXR-HUB-PRD-001` contains
`NTPUS-CUS-VPN-GW-001` with the same SKU and active-active, route-based
configuration, using `NTPUS-CUS-VPN-PIP-001` and `NTPUS-CUS-VPN-PIP-002`
as Standard static public IPs spanning zones 1/2/3. BGP is enabled with ASN
`65516`, preserving the existing Azure configuration.

`OnPremLocalGateway-001-to-NTPUS-EUS2-VPN-GW-001` and
`OnPremLocalGateway-001-to-NTPUS-CUS-VPN-GW-001` are BGP-enabled IPsec/IKEv2
connections in the regional resource group. They share the local network
gateway representing the Onprem VPN device, not either regional gateway.
The Onprem gateway has four reciprocal connections: one for each of the two
public endpoints in each active-active region. Each reciprocal connection
uses the same shared key as its matching regional connection.
Gateway transit remains disabled on all hub-spoke peerings.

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
| VPN public IP | `Onprem-VPN-PIP-001`; existing Standard static IPv4, zones 1/2/3, attached to the Onprem gateway |
| VPN gateway | `Onprem-VNG-001`; route-based `VpnGw1AZ`, active-standby, BGP ASN `65521` |
| Local network gateway | `OnPremLocalGateway-001`; derives the Onprem public endpoint, ASN, BGP peer and hub prefix from the gateway resources |
| Regional endpoint definitions | Four local network gateways named `<regional-public-IP-name>-LNG`, one per regional gateway public IP |
| Reciprocal VPN connections | Four `Onprem-VNG-001-to-<regional-public-IP-name>` IPsec/IKEv2 connections with BGP enabled |
| Hub VNet | `Onprem-VN-HUB-001`, `10.100.0.0/22` |
| GatewaySubnet | `10.100.0.128/27`, used by `Onprem-VNG-001` |
| Spoke VNet | `Onprem-VN-Spoke-1`, `10.100.20.0/24` |
| WorkloadSubnet | Spoke's full `10.100.20.0/24` |

Bidirectional hub-spoke peering enables network access and forwarded traffic,
with gateway transit and remote gateway usage disabled. The additional
network does not add Firewall, Route Server, Bastion, or workload VMs.
The hub connects to both original regional hubs through VPN, not VNet peering.
The original east-west UDRs and firewall policies are unchanged.

A local network gateway is a remote-device definition, not a VPN device.
`OnPremLocalGateway-001` now represents the real, simulated Onprem gateway
using `Onprem-VPN-PIP-001` and the BGP address Azure assigns to its IP
configuration. The reciprocal endpoint definitions similarly derive each
regional public IP and its matching BGP peer, including both active-active
instances. Do not copy regional gateway addresses into the Onprem definition.
All remote ASNs must be nonreserved and differ from the Onprem ASN. East US 2
uses `65015` instead of Azure's default `65515`, which cannot be used as a
remote ASN in these local network gateway definitions.

## Connectivity and traffic flow

- Each regional hub and its three spokes are peered in both directions.
  Forwarded traffic is enabled; gateway transit and remote gateways are disabled.
- The two hub VNets are globally peered with forwarded traffic enabled.
- Each original regional workload subnet has a route for the other region's `/16` to its local
  Azure Firewall.
- Each `AzureFirewallSubnet` has a route for the other region's `/16` to the
  remote regional firewall. Cross-region flows therefore traverse both
  firewalls, and the return path traverses them in reverse.
- Both regional gateways have BGP-enabled IPsec/IKEv2 connections to
  `OnPremLocalGateway-001`, representing `Onprem-VNG-001`. Four reciprocal
  Onprem connections cover both public endpoints in each regional gateway.
  No VNet-to-VNet connection resources are used.
- Hub-spoke gateway transit and remote gateways remain disabled, including
  in Onprem. VPN/BGP establishment does not enable VPN access to all spokes.
  No workload VMs are deployed for application-level connectivity testing.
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
- `additional_network` configures the Onprem resource group, hub, spoke,
  location, `public_ip_name`, address spaces, and gateway subnet. The gateway
  subnet must be inside the hub; keep all network ranges non-overlapping.
- `additional_network.vpn_gateway` supplies the Onprem gateway name, SKU and
  `bgp_settings.asn`. Its single IP configuration reuses the existing public
  IP and GatewaySubnet.
- `additional_network.local_network_gateway` supplies only the name.
  Endpoint, hub prefix, ASN and Azure-assigned BGP peer are derived from the
  actual Onprem resources; manual remote-IP/BGP inputs are no longer used.
- The regional connections omit `shared_key`, so Azure generates their keys.
  Reciprocal connections reference the matching regional key automatically.
  The existing East US 2 key is retained. The provider stores sensitive keys
  in Terraform state; protect state and saved plans and never commit or print
  their contents.
- `regions.<region>.vpn_gateway` configures each regional gateway name, SKU,
  and two public IP names. Optional `bgp_settings.asn` enables BGP with the
  specified ASN; omitting it leaves BGP disabled. Omit `vpn_gateway` for regions
  without a gateway in other topologies. This topology requires both regional
  gateways with BGP enabled and nonreserved remote ASNs.

Terraform outputs include regional prefixes, hub and spoke VNet IDs,
Route Server IDs, Bastion host IDs, and Firewall private IPs.
The `additional_network` output includes resource and VNet IDs plus the
Onprem gateway ID, public endpoint, ASN and BGP peer.
`onprem_vpn_connection_id` retains the East US 2 connection ID;
`centralus_vpn_connection_id` and `onprem_return_connection_ids` expose the
other connection IDs without exposing shared keys.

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
Bastion, Route Server, VPN gateways, and public IP resources incur Azure charges.
VPN gateway provisioning commonly takes 30-60 minutes.

For an existing deployment, do not apply a full plan that includes unrelated
public-IP replacements or service changes. Deploy only the reviewed VPN
resources independently through ARM when necessary and import them at their
matching Terraform resource addresses. Preserve existing public IPs, the
East US 2 connection and its key; do not apply an unrelated full plan.

## Updating gateways in an existing deployment

Review a fresh Terraform plan before applying. This change adds the Onprem
gateway using the existing public IP and GatewaySubnet, corrects the shared
local network gateway to represent Onprem, and adds Central US and reciprocal
connections. East US 2's ASN changes from `65515` to `65015`; Central US remains
`65516`, and Onprem uses `65521`. ASN changes can interrupt BGP sessions.

Add `additional_network.vpn_gateway` to existing variable sources and remove
the old local network gateway `gateway_address`, `address_prefixes` and
`bgp_settings` inputs. Those settings are now derived from the real gateway
instead of accidentally pointing a regional gateway back to itself.
Existing VNet names containing `EXR`, peerings, routes, firewalls, Route Servers,
and Bastion definitions are retained. Discard old saved plans; do not apply a
plan generated before these changes.

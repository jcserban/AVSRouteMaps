# AVSRouteMaps Terraform

Terraform configuration for a two-region Azure hub-and-spoke network connected
to one customer on-premises datacenter.

![AVSRouteMaps two-region Azure network infographic](architecture-infographic.svg)

For the resource relationships and routed traffic paths, see the
[Azure architecture diagram](azure-architecture-diagram.md).

## Deployment inventory

The configuration creates one resource group, two regional hub VNets, six spoke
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
| East US 2 | `GatewaySubnet` | `10.36.0.128/27` |
| East US 2 | `AzureFirewallManagementSubnet` | `10.36.0.192/26` |
| East US 2 | `AzureBastionSubnet` | `10.36.1.0/26` |
| Central US | `RouteServerSubnet` | `10.37.0.0/26` |
| Central US | `GatewaySubnet` | `10.37.0.128/27` |
| Central US | `AzureFirewallSubnet` | `10.37.1.64/26` |
| Central US | `AzureFirewallManagementSubnet` | `10.37.1.128/26` |
| Central US | `AzureBastionSubnet` | `10.37.1.192/26` |

### Regional services

Each region contains:

- One Azure Route Server, with a Standard static public IP and
  `branch_to_branch_traffic_enabled` enabled.
- One Azure Firewall Basic with a Basic-tier Firewall Policy. The policy
  permits all IP protocols and ports in both directions between
  `10.36.0.0/16` and `10.37.0.0/16`.
- One Azure Firewall management public IP, as required by the Basic tier.
- One ExpressRoute virtual network gateway and one connection to the supplied
  existing ExpressRoute circuit.
- One Basic Azure Bastion host with a Standard static public IP.

Azure Firewall does not support native BGP peering with Azure Route Server.
Azure manages Route Server's route exchange with the ExpressRoute gateway;
the firewall traffic path is controlled with user-defined routes.

### Spoke services

Each spoke contains:

- One `WorkloadSubnet` using the spoke's full `/24` address space.

No virtual machines, NICs, NSGs, or other workload compute resources are
deployed in the spokes. Bastion hosts are created in the hubs, but this
configuration does not create target VMs.

The workload subnet uses the entire spoke prefix. To add more subnet
segmentation, update the spoke address/subnet configuration and route-table
associations.

## Connectivity and traffic flow

- Each regional hub and its three spokes are peered in both directions.
  Spokes use the regional hub gateway; forwarded traffic is enabled.
- The two hub VNets are globally peered with forwarded traffic enabled.
- Each workload subnet has a route for the other region's `/16` to its local
  Azure Firewall.
- Each `AzureFirewallSubnet` has a route for the other region's `/16` to the
  remote regional firewall. Cross-region flows therefore traverse both
  firewalls, and the return path traverses them in reverse.
- The ExpressRoute gateways connect to one existing circuit using BGP private
  peering. `10.100.0.0/16` and `10.125.0.0/16` are the expected on-premises
  prefixes; the circuit must advertise them. These prefixes are not created
  as static Terraform routes.
- Azure Bastion is deployed in each hub for private access to workloads that
  may be added to the peered VNets; no Bastion target VMs are deployed here.

The east-west Firewall Policy rule is intentionally broad: it allows every
protocol and port between the two regional aggregate ranges. Review that access
scope before deployment. No other workload-specific firewall rules are
configured.

## Variables, secrets, and outputs

- `variables.tf` declares the inputs.
- Copy `terraform.tfvars.example` to `terraform.tfvars` and replace the
  subscription and ExpressRoute circuit placeholders. `terraform.tfvars` is
  ignored by Git.
- For cross-subscription ExpressRoute links, provide a distinct authorization
  key for each regional VNet connection in
  `express_route_authorization_keys`.

Terraform outputs include regional and on-premises prefixes, hub and spoke
VNet IDs, Route Server IDs, Bastion host IDs, Firewall private IPs, and
ExpressRoute gateway IDs.

## Configure and deploy

The ExpressRoute circuit and its private peering are prerequisites; this
configuration creates the two Azure gateway connections but does not create
the circuit or configure the on-premises router. Confirm the circuit can link
to both regional VNets and supports the required route advertisements.

1. Copy `terraform.tfvars.example` to `terraform.tfvars` and supply real
   subscription/circuit values.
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
Bastion, public IP, and gateway resources incur Azure charges.

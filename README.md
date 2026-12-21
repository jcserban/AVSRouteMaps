# AVSRouteMaps Terraform

An NVA-free VPN lab with two direct, BGP-enabled VNet-to-VNet VPN links.
The simulated on-premises gateway connects directly to the East US 2 and
Central US workload gateways. There are no circuit-surrogate transit VNets,
transit gateways, or local network gateways. This is not a simulation of
ExpressRoute maximum-resiliency circuits.

This design is not by itself proof of deployed resources or routed connectivity.
Bastion provisioning does not validate the VPN topology, and no disruptive
routing testing is performed as part of Bastion deployment.
Route Server summarization over this complete managed-gateway topology remains
a **mandatory live pilot gate**, not an assumed or mock-verified capability.

For the resource relationships and routed traffic paths, see the
[Azure architecture diagram](azure-architecture-diagram.md).

## Deployment inventory

The configuration creates two resource groups, three hub VNets, eight
spoke VNets, three managed VPN gateways, two regional Basic firewalls, one
on-premises Standard firewall, and the services below. Each spoke
includes one private Windows Server validation VM, enabled by default.
Names, address ranges, SKUs, and tags are provided through `variables.tf` and
`terraform.tfvars`.

| Region | Regional address space | Hub VNet | Hub address space |
| --- | --- | --- | --- |
| East US 2 | `10.36.0.0/16` | `NTPUS-EUS2-VN-EXR-HUB-PRD-001` | `10.36.0.0/22` |
| Central US | `10.37.0.0/16` | `NTPUS-CUS-VN-EXR-HUB-PRD-001` | `10.37.0.0/22` |

| Region | Spoke VNet | Address space | Windows Server private IP |
| --- | --- | --- | --- |
| East US 2 | `NTPUS-EUS2-VN-Spoke-1` | `10.36.20.0/24` | `10.36.20.10` |
| East US 2 | `NTPUS-EUS2-VN-Spoke-2` | `10.36.21.0/24` | `10.36.21.10` |
| East US 2 | `NTPUS-EUS2-VN-Spoke-3` | `10.36.22.0/24` | `10.36.22.10` |
| Central US | `NTPUS-CUS-VN-Spoke-1` | `10.37.20.0/24` | `10.37.20.10` |
| Central US | `NTPUS-CUS-VN-Spoke-2` | `10.37.21.0/24` | `10.37.21.10` |
| Central US | `NTPUS-CUS-VN-Spoke-3` | `10.37.22.0/24` | `10.37.22.10` |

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
Route Server integrates automatically with each co-located active-active VPN
gateway, which must use ASN `65515`. No manual Route Server BGP peer resources,
Firewall BGP peerings, Route Servers in the transit hubs, or NVAs are added.

The East US 2 hub `NTPUS-EUS2-VN-EXR-HUB-PRD-001` also contains
`NTPUS-EUS2-VPN-GW-001`: a route-based, active-active `VpnGw2AZ` VPN gateway.
It uses `NTPUS-EUS2-VPN-PIP-001` and `NTPUS-EUS2-VPN-PIP-002`, both Standard
static public IPs spanning zones 1/2/3. BGP is enabled with ASN `65515`.
The Central US hub `NTPUS-CUS-VN-EXR-HUB-PRD-001` contains
`NTPUS-CUS-VPN-GW-001` with the same SKU and active-active, route-based
configuration, using `NTPUS-CUS-VPN-PIP-001` and `NTPUS-CUS-VPN-PIP-002`
as Standard static public IPs spanning zones 1/2/3. BGP is enabled with ASN
`65515`, as required for Route Server integration.

### Direct VPN links and Route Server policy

| Workload region | Regional gateway | Direct peer | Connection type |
| --- | --- | --- | --- |
| East US 2 | `NTPUS-EUS2-VPN-GW-001` | `Onprem-VNG-001` | BGP-enabled `Vnet2Vnet`, IKEv2 |
| Central US | `NTPUS-CUS-VPN-GW-001` | `Onprem-VNG-001` | BGP-enabled `Vnet2Vnet`, IKEv2 |

`direct-vpn.tf` creates one connection resource at each end of each link:
`eastus2-to-onprem`, `centralus-to-onprem`, `onprem-to-eastus2`, and
`onprem-to-centralus`. The reciprocal ends share a key. Azure manages the
remote gateway endpoint definitions; no local network gateway is created.
Each active-active regional gateway can establish two tunnels to the
active-standby on-premises gateway. Four connection resources represent two
logical links, not four independent circuits. A regional-link outage does
not provide an alternate path to that region through the other VPN link.

Two Route Server maps match the exact configured regional spoke prefixes and
**Replace** them with `10.36.0.0/16` or `10.37.0.0/16`. Six logical spoke virtual
network connection objects attach these maps **inbound**; these objects do not
create peering or VPN tunnels. Unmatched infrastructure routes remain allowed.
The replacement removes original AS-path/community attributes. Summaries cover
unused space and do not indicate individual spoke or VM health.

The policy resources use AzAPI and the schema-validated `2026-03-01` network API.
AzureRM's Virtual WAN connection schema requires unrelated routing-table fields,
so it is not used for these Route Server-only connections. Maps are created
before connection objects; peering and gateway transit must also be ready.
The first route map upgrades Route Server, taking up to 30 minutes and adding
charges. Gateway/spoke policy provisioning and end-to-end effects still require
live verification in the target Azure environment.

Microsoft documents that maps are **not supported on VPN VNet-to-VNet links**.
No map is attached to those links here. Do not silently substitute native
`summarizedGatewayPrefixes`: it does not satisfy this lab's Route Server-owned
summarization requirement. See the [Route Server configuration and restrictions](https://learn.microsoft.com/en-us/azure/route-server/route-maps-how-to).

### Spoke services

Each spoke contains:

- One `WorkloadSubnet` using the spoke's full address space (`/24` for the
  original spokes and `/16` for `Onprem-VN-Spoke-2`).
- One private Windows Server 2022 Azure Edition VM at host address `.10`,
  with a private NIC and NSG.

All eight VMs use `Standard_F1als_v7` (1 vCPU, 2 GiB RAM), the smallest
eligible size found in both East US 2 and Central US for the target
subscription. East US 2 has five VMs, including the two simulated on-premises
spokes; Central US has three. No VM has a public IP or IP forwarding enabled.
A Custom Script extension configures IIS
on private TCP/8080 with an identity-bearing health response. NSGs and guest
firewall rules permit private probes between the regional and on-premises
spokes, but exclude traffic between the two on-premises spokes. NSGs permit
RDP from the regional Bastion subnets, then deny other inbound traffic.
Both on-premises VMs also permit RDP from their own hub's Bastion subnet when
configured. The VMs are test endpoints, never NVAs.

The workload subnet uses the entire spoke prefix. To add more subnet
segmentation, update the spoke address/subnet configuration and route-table
associations.

### Additional hub and spokes

`additional-network.tf` extends the same Terraform configuration and state;
it is not a separately deployed stack. The example creates:

| Resource | Name / configuration |
| --- | --- |
| Resource group | `Onprem-RG-001` in `eastus2` |
| VPN public IP | `Onprem-VPN-PIP-001`; existing Standard static IPv4, zones 1/2/3, attached to the Onprem gateway |
| VPN gateway | `Onprem-VNG-001`; route-based `VpnGw1AZ`, active-standby, BGP ASN `65521` |
| Reciprocal VPN connections | `onprem-to-eastus2` and `onprem-to-centralus`, BGP-enabled VNet-to-VNet/IKEv2 connections directly to regional gateways |
| Hub VNet | `Onprem-VN-HUB-001`, `10.100.0.0/22` |
| AzureFirewallSubnet | `10.100.0.64/26` in `Onprem-VN-HUB-001` |
| Azure Firewall | `Onprem-AFW-001`, Standard SKU, with Standard-tier `Onprem-AFW-001-policy` |
| Firewall public IP | `Onprem-AFW-PIP-001`, Standard static IPv4 |
| Hybrid inspection routes | Both on-premises workload subnets route Azure prefixes to the firewall; GatewaySubnet routes both on-premises spoke prefixes back through the same firewall |
| GatewaySubnet | `10.100.0.128/27`, used by `Onprem-VNG-001` |
| AzureBastionSubnet | `10.100.1.0/26` in `Onprem-VN-HUB-001` |
| Azure Bastion | `Onprem-Bastion-001`, Basic SKU, with Standard static `Onprem-Bastion-PIP-001` |
| Spoke 1 VNet / WorkloadSubnet | `Onprem-VN-Spoke-1`, full `10.100.20.0/24` |
| Spoke 1 Windows Server VM | Windows Server 2022 Azure Edition, `Standard_F1als_v7`, private IP `10.100.20.10` |
| Spoke 2 VNet / WorkloadSubnet | `Onprem-VN-Spoke-2`, full `10.150.0.0/16` |
| Spoke 2 Windows Server VM | `probe-onprem-spoke-2`, same Windows image, size, Trusted Launch, NVMe OS disk, IIS bootstrap and private-only networking; private IP `10.150.0.10` |

All eight hub-to-spoke peerings enable gateway transit. Each spoke uses only
its own hub's remote gateway. The on-premises location and active-standby mode
remain unchanged. The new on-premises firewall is Standard independently of
the regional `firewall_sku_tier`; no Route Server is added there.
Use the on-premises hub's own Basic Bastion for browser-based RDP to
`10.100.20.10` or `10.150.0.10` through hub/spoke peering, or use Run Command.
Do not assume the regional Basic Bastion hosts can target it across VPN.

`additional_network.extra_spokes.spoke_2` configures the second spoke without
changing the original spoke or VM's Terraform resource addresses. The optional
`extra_spokes` map defaults to empty for configurations that need only the
original spoke. Extra prefixes must be canonical IPv4 `/28` or larger to
support VM host address 10, and all VNet ranges must remain non-overlapping.
The two on-premises spokes are deliberately isolated: they have no direct
peering, the firewall has no inter-spoke allow rule, and their NSGs and Windows
HTTP rules exclude the other on-premises prefix.

`additional_network.firewall` supplies the firewall name, public IP name, and
subnet prefix. Omit this optional object to omit the on-premises firewall,
policy, public IP, and hybrid inspection UDRs in other configurations. Its
subnet must be a canonical IPv4 `/26` or larger inside the hub, without
overlapping GatewaySubnet or AzureBastionSubnet. Standard does not require the
Basic tier's management subnet/public IP; forced tunneling is not enabled.
The firewall and its diagnostic logs incur ongoing Azure charges.

`additional_network.bastion` supplies the host name, public IP name, and subnet
prefix. Omit this optional object to omit on-premises Bastion resources in
other configurations. Its subnet must be `/26` or larger, contained in the
hub, and non-overlapping with GatewaySubnet. Bastion uses `bastion_sku` and
incurs ongoing Azure charges.

All public IPs retain the deployed immutable `FirstPartyUsage=/Unprivileged`
IP tag through `local.public_ip_tags` to avoid unnecessary service/IP
replacements during Terraform updates.

The VNet-to-VNet connections reference the actual gateway resource IDs rather
than public-IP/local-network-gateway definitions. ASN `65515` is required on
both regional gateways for Route Server integration; the on-premises gateway
retains nonreserved ASN `65521`. The regional gateways are not directly
BGP-peered with one another. Keep the existing public IPs and gateway modes.

## Connectivity and traffic flow

- Each regional hub and its three spokes are peered in both directions.
  Forwarding and gateway transit are enabled, with remote gateways used only
  from spoke to its own hub.
- The two hub VNets are globally peered with forwarded traffic enabled.
- Each regional workload subnet has routes for the remote hub `/22`, each
  remote spoke `/24`, and the remote `/16` fallback to its local Azure Firewall.
- Each regional `AzureFirewallSubnet` has the same remote-prefix coverage to the
  remote regional firewall. Cross-region flows therefore traverse both
  firewalls, and the return path traverses them in reverse.
- Equal-prefix UDRs take precedence over BGP/system routes. The more-specific
  UDRs prevent native/BGP `/24` or `/22` routes from bypassing a `/16` UDR.
  BGP propagation remains enabled.
- Both on-premises workload subnets share UDRs for both regional `/16` ranges,
  their hub prefixes, and every regional spoke prefix to the on-premises
  Standard firewall. Its firewall subnet uses BGP-learned VPN routes outward.
  The on-premises GatewaySubnet has exact `10.100.20.0/24` and `10.150.0.0/16`
  UDRs to the same firewall, overriding the peering routes for replies and
  Azure-initiated flows. Both route tables retain BGP propagation. No default route or
  on-premises hub/control-subnet route is added.
- Hybrid workload traffic is inspected at the on-premises firewall in both
  directions, with new connections allowed from either side. It continues
  through the direct regional VPN and own-hub gateway-transit paths, not the regional
  firewalls. Internet traffic and local Bastion access are not redirected.
- On-premises has one direct logical VPN link to each regional gateway.
  Cross-region east-west inspection still uses global hub peering, not VPN
  transit through on-premises.

The east-west Firewall Policy rule is intentionally broad: it allows every
protocol and port between the two regional aggregate ranges. Review that access
scope before deployment. The on-premises policy is also broad: all protocols
and ports are allowed between either on-premises spoke and the two regional
aggregate ranges, in either initiation direction. It adds no Internet allow
rule. Narrow these lab policies before production use.

## Variables and outputs

- `variables.tf` declares the inputs.
- Copy `terraform.tfvars.example` to `terraform.tfvars` and replace the
  subscription and network values. `terraform.tfvars` is
  ignored by Git.
- `additional_network` configures the Onprem resource group, hub, spokes,
  location, `public_ip_name`, address spaces, and gateway subnet. The gateway
  subnet must be inside the hub; keep all network ranges non-overlapping.
- `additional_network.vpn_gateway` supplies the Onprem gateway name, SKU and
  `bgp_settings.asn`. Its single IP configuration reuses the existing public
  IP and GatewaySubnet.
- `additional_network.extra_spokes` adds named spokes with `name` and
  `address_space` fields, each with a matching private validation VM when
  `validation_vms_enabled` is true.
- `additional_network.firewall` enables the independent Standard firewall and
  symmetric hybrid inspection described above. It is enabled in the example
  and local variable files.
- Regional direct connections omit `shared_key`, allowing Azure
  to generate keys. Reciprocal connections reference the matching connection's
  key. Replacement connections can receive new keys. The provider stores keys
  in Terraform state; protect state and saved plans and never commit or print
  their contents.
- `regions.<region>.vpn_gateway` requires BGP ASN `65515` and two public IPs.
- The obsolete `circuit_sites` and `additional_network.local_network_gateway`
  inputs are removed. Address-plan validation rejects
  overlapping hub/spoke VNets and summaries that do not contain their
  regional spokes.
- `diagnostics_enabled` defaults to true: a 30-day Log Analytics workspace
  collects supported gateway, Route Server, and Firewall log/metric categories.
  This includes the on-premises firewall when configured.
  Categories are discovered from each resource rather than inventing unsupported
  Route Server log names. Workspace ingestion and eight Windows VMs add costs.

Terraform outputs include regional prefixes, hub and spoke VNet IDs,
Route Server IDs, Bastion host IDs, and Firewall private IPs.
The `additional_network` output includes resource and VNet IDs plus the
Onprem gateway ID, public endpoint, ASN and BGP peer. When configured, it also
includes the on-premises Bastion host ID and public IP address.
Its `spoke_vnet_ids` map includes both on-premises spokes; the existing
`spoke_vnet_id` remains an alias for the original spoke.
When the firewall is configured, it also includes `firewall_id`,
`firewall_private_ip`, and `firewall_public_ip_address`. The validation manifest
includes both on-premises spoke prefixes and their shared expected inspection
prefixes/next hop. Re-export the schema-version-3 manifest before validation;
older manifests and baseline evidence must not be reused.
`direct_vpn_connection_ids` contains `region_end` and `onprem_end` IDs keyed
by region; `route_summary_policy_ids` describes the retained spoke policies.
The old `circuit_gateway_ids` and `backbone_connection_ids` outputs are removed.
`onprem_vpn_connection_id` identifies the East US 2 direct connection and
`centralus_vpn_connection_id` the Central US direct connection.
`onprem_return_connection_ids` is keyed by `eastus2` and `centralus`.
No shared keys or VM passwords are outputs.

With Terraform 1.9 or later (for plan-time test overrides), validate the network topology without Azure access:

```powershell
terraform test '-test-directory=tests' '-var-file=terraform.tfvars.example'
Invoke-Pester -Script .\tests\Validation.Tests.ps1
```

Terraform tests use mock providers. Pester tests exercise local validation
logic and the secure planning wrapper with Terraform mocked. Neither deploys
resources or proves live Azure routing. If local
script policy blocks Pester, use an approved process-only execution policy;
do not change machine-wide policy for this lab.
The bundled Pester 3.4 runner requires Windows PowerShell rather than
PowerShell 7; use a compatible Pester version for the selected runtime.

## Windows Server credentials and size

Windows VMs are enabled by default and in both supplied variable files.
Set `validation_vms_enabled = false` for a network-only deployment.
Supply credentials securely before planning; do not write a password to a
variable file. Use the secure planning command:

```powershell
.\scripts\New-LabPlan.ps1
```

If Windows blocks local scripts and your organization's policy permits it,
use a dedicated process without changing user or machine execution policy:

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\scripts\New-LabPlan.ps1
```

The script prompts with `Read-Host -AsSecureString` when
`TF_VAR_validation_admin_password` is not already set, supplies it to the
Terraform process, and restores the original environment and working directory
even if planning fails. It always plans from the repository root and saves
`reviewed.tfplan` there by default; `-PlanPath` changes the plan path and
`-TerraformArguments` accepts additional Terraform plan arguments.

Review the plan, then use `terraform apply reviewed.tfplan` so Terraform reads
the credentials from the saved plan rather than requiring another password
input. The script never applies resources. A bare `terraform plan` still
requires `TF_VAR_validation_admin_password` to be set; the missing-password
validation is intentional.

The selected size is [`Standard_F1als_v7`](https://learn.microsoft.com/en-us/azure/virtual-machines/sizes/compute-optimized/falsv7-series),
with 1 vCPU, 2 GiB RAM, no local temporary disk, and an NVMe OS disk controller.
It uses the existing Generation 2 Windows Server 2022 Azure Edition image,
Secure Boot, vTPM, and Standard SSD managed OS disk.

On December 9, 2026, read-only Azure queries confirmed that this was the
smallest unrestricted x64 Generation 2 size meeting the Windows Desktop
Experience minimum of 2 GiB in both configured regions. The subscription had
sufficient regional and VM-family vCPU quota. Smaller B-series sizes were
restricted for this subscription. Both regional image listings support
NVMe and Trusted Launch, so the shared `validation_vm_size` setting covers
all eight spokes without separate regional overrides.

SKU listings and quota do not reserve deployment capacity; recheck them before
applying. Changing sizes requires Generation 2, Trusted Launch, and NVMe
support. The password must satisfy Azure Windows complexity rules. Sensitive
Terraform inputs still appear in state and saved plans: protect both, use a
secured backend, and never commit or print them.

## Live validation gates and failure matrix

These are **future operator actions**, not tests executed by this change.
Do not inject faults without separate approval and an out-of-band restoration
procedure. The script makes no gateway, connection, key, or routing changes.
`All` mode executes read-only probe code inside Windows VMs through Azure Run
Command; actual HTTP packets use private spoke addresses, not public endpoints.

After an approved deployment, export only the nonsecret manifest:

```powershell
terraform output -json validation_manifest | Out-File .\lab-validation.json -Encoding utf8
.\scripts\Test-Lab.ps1 -ManifestPath .\lab-validation.json -Mode Routes
```

**Gate 1:** on-premises must learn both regional `/16` summaries and no exported
individual spoke prefixes, their more-specifics, or intermediate spoke aggregates.
Each regional gateway must advertise its own regional summary toward on-premises
and learn both on-premises spoke prefixes. Other hub/infrastructure routes may remain. Route Server **On-link**
entries alone are not export evidence. Verify native internal `/24` forwarding
is intact using effective NIC routes and private probes. If gateway-native
spoke advertisements bypass the map, or the policy API is rejected, **stop**:
this candidate has not met the Route Server requirement. Do not proceed to
failure testing or describe summarization as working.

**Gate 2:** with Windows VMs deployed, run the all-pairs baseline:

```powershell
.\scripts\Test-Lab.ps1 -ManifestPath .\lab-validation.json
```

All eight VMs concurrently probe all other private endpoints. Permitted paths
must return the expected identity; traffic between the two on-premises VMs
must fail in every scenario. The script also checks both ends of each direct VPN link, rejects
unexpected on-premises connections, and verifies active spoke inspection
UDRs, including both on-premises spokes when their firewall is configured. Also
verify that the on-premises GatewaySubnet is associated with its hybrid route
table and that its exact routes for both spoke prefixes point to the same firewall.
Evidence is written under the ignored `validation-evidence` directory.
Keep VM UTC clocks synchronized.

**Inspection evidence:** in the Log Analytics workspace, correlate the test's
TCP/8080 source/destination flows in **both** regional Firewall network logs,
in each direction. Allow for log ingestion delay. The script captures effective
NIC routes but does not automatically certify paired Firewall log evidence;
its completion is not an inspection/security sign-off.
For hybrid probes, correlate on-premises/Azure TCP/8080 flows at
`Onprem-AFW-001` in both initiation directions; those flows are not expected
in the regional firewall logs.

| Scenario argument | Operator-verified fault | Expected private data plane |
| --- | --- | --- |
| `baseline` | All four direct VPN connection resources connected | All permitted pairs succeed; on-premises spokes remain isolated |
| `eastus2-link-down` | Both ends of the direct East US 2 link down | East US 2 hybrid probes fail and its summary withdraws; Central US hybrid and regional east-west probes succeed |
| `centralus-link-down` | Both ends of the direct Central US link down | Central US hybrid probes fail and its summary withdraws; East US 2 hybrid and regional east-west probes succeed |
| `both-links-down` | Both ends of both direct links down | All hybrid probes fail; regional probes still succeed; on-premises spokes stay isolated; both on-premises summaries withdraw |
| `restored` | Restore every changed setting; all connections connected | Permitted pairs and route/inspection checks pass again; isolation is retained |

For each approved, manually applied fault, supply the successful full baseline
evidence and the UTC time at which the fault was actually verified:

```powershell
.\scripts\Test-Lab.ps1 -ManifestPath .\lab-validation.json `
    -Scenario centralus-link-down -AcknowledgeFaultTesting `
    -BaselineEvidencePath '<successful-baseline-evidence.json>' `
    -FaultVerifiedAtUtc '<verified-fault-time-in-UTC>'
```

The lab gate is convergence within **300 seconds**, followed by **30 consecutive
one-second samples** with the expected outcome. This is not an ExpressRoute SLA.
Faults and restoration must also be verified in the Azure connection/tunnel
views; a gateway reset alone is not proof of persistent isolation. Never reset
the shared on-premises gateway to simulate one regional link failing. Preserve any
changed settings and secrets securely and restore them after every scenario;
the validator deliberately does not automate destructive fault injection.
Its state checks require connection resources to remain present. Use an
approved persistent per-connection fault method, such as a temporary one-sided
key mismatch with secure key backup/restoration, rather than deleting gateways.
Changing a direct link's key affects its tunnels; the validator checks the
logical link, not individual active-active tunnel failures.

This remains a simulation: VPN adds its own tunnels/failure domains, on-premises
is still one active-standby gateway in East US 2, and that location is shared
with East workloads. A regional-link fault is not an entire Azure-region
outage. The design is not physically independent ExpressRoute connectivity
or a regional-disaster test, and it no longer models dual-circuit failover.

## Configure and deploy

1. Copy `terraform.tfvars.example` to `terraform.tfvars` and supply real
  subscription and network values. Review the two direct regional VPN links,
  diagnostics costs, and required Windows credentials.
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
   .\scripts\New-LabPlan.ps1
   ```

4. Apply only after reviewing the plan:

   ```powershell
   terraform apply reviewed.tfplan
   ```

The default Terraform state is local. Configure a secured remote backend
before using this configuration collaboratively or in production. Firewall,
Bastion, Route Server, VPN gateways, and public IP resources incur Azure charges.
VPN gateway provisioning commonly takes 30-60 minutes.

Do not apply unrelated public-IP replacements or service changes. A scoped
Bastion deployment does not validate the rest of the topology. Read-only SKU and quota checks
do not prove deployment-time capacity. Code-only tests cannot verify
service/API provisioning, Windows bootstrap, or actual route propagation.

### Public IP deletion and replacement

All Terraform-managed public IPs may be deleted or replaced, including VPN,
Route Server, Firewall data/management, and Bastion IPs. None has a
`prevent_destroy` lifecycle guard. Removing these guards does not itself delete
or replace any IP, and `terraform plan` never deletes Azure resources.

Generate and review a fresh plan after lifecycle-rule changes; do not reuse
older `main.tfplan` or `reviewed.tfplan` files. Review every proposed deletion
or replacement before applying: public IP changes can disrupt VPN endpoints,
Firewall connectivity, or Bastion access. Azure still requires in-use IPs to
be detached or their dependent services changed before deletion.

#### Recovering from `PublicIPAddressCannotBeDeleted`

The deployed lab IPs have the immutable IP tag
`FirstPartyUsage=/Unprivileged`. Omitting it from `ip_tags` makes AzureRM plan
to destroy and recreate the IP. Azure rejects that deletion while the IP is
attached to a Firewall, VPN gateway, or Bastion. Allowing Terraform deletion
does not override Azure's attachment rules.

The public-IP resources now preserve this tag explicitly. Do not retry the
old saved plan; it still contains the replacement requests. Generate a fresh
plan with `.\scripts\New-LabPlan.ps1` and confirm no public-IP replacement is
proposed solely to remove `ip_tags` before applying the newly reviewed plan.
Do not detach working services or remove resources from Terraform state just
to work around this error. Deliberate IP deletion/replacement remains allowed,
but requires a separate reviewed service migration or teardown.

## Updating gateways in an existing deployment

Discard old saved plans, including any existing `main.tfplan`. Back up state
securely and review a fresh plan in an approved maintenance window.
The direct design removes Circuit-A and Circuit-B gateways, their four public
IPs, two GatewaySubnets/VNets, all circuit-related connections/LNGs, the shared
on-premises LNG, and the two transit gateway diagnostic settings. It creates
four direct VNet-to-VNet connection resources. The obsolete circuit migration
blocks are removed; no state move repurposes a circuit gateway as a regional
gateway. Existing direct S2S connections from older designs are also retired.
If the deployment predates Route Server integration, changing regional ASNs
to the required `65515` interrupts BGP; otherwise regional ASNs stay unchanged.

Existing regional VNets, gateway public IPs, Firewalls, Bastion, and the
on-premises gateway/location are retained. Arrange a reviewed staged cutover
and rollback, prove the summary pilot, and verify all old circuit/S2S paths are absent.
This is not a zero-downtime migration or an instruction to apply blindly.
Do not use `terraform state rm` or `-target` to hide the removed transit
resources. Confirm the full plan retains all three existing gateways and their
public IPs, and only retires the obsolete transit resources/connections.
Keep the previous configuration and a secure state backup for rollback;
recreating a removed transit gateway can take 30-60 minutes. For a lower-risk
cutover, stage creation and verification of direct links before separately
approving transit teardown. This configuration describes the final topology,
not an automated two-phase migration. No Azure changes are made by editing it.
Adding the on-premises Standard firewall changes the hybrid data path through
new workload/GatewaySubnet UDRs and can interrupt existing sessions. Review
those route-table associations and the new service cost before applying a
fresh plan in an approved maintenance window.

After the first route map upgrade, Microsoft documents that older Route Server
delete APIs can fail with `RouteServerHasAssociatedHubIPConfigurationCannotBeDeleted`.
AzureRM 4.81 uses an older network API. For an explicitly approved future teardown,
follow the [documented current-API deletion procedure](https://learn.microsoft.com/en-us/azure/route-server/route-maps-how-to#azure-cli-or-azure-powershell-commands-fail-after-you-create-a-route-map)
and reconcile Terraform state; do not assume an unreviewed `terraform destroy`
can clean up an upgraded Route Server. No out-of-band deletion hook is installed.

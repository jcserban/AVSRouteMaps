# Azure Network Architecture

Deployed direct VNet-to-VNet VPN lab, verified on 2026-12-17. The baseline
passed VPN/BGP, private-probe, effective-route, and firewall-log checks;
failover faults were not tested. Solid links represent forwarding paths;
dotted links represent Route Server control-plane policy, not packet forwarding.

Editable Visio: [deployed-architecture.vsdx](deployed-architecture.vsdx).
Exports: [deployed-architecture.png](deployed-architecture.png) and
[deployed-architecture.pdf](deployed-architecture.pdf).
The Visio diagram includes all three Bastion hosts, which are simplified below.

Regenerate from local deployed Terraform state with desktop Visio installed:

```powershell
.\scripts\New-ArchitectureDiagram.ps1
```

```mermaid
flowchart LR
    subgraph Onprem["Simulated on-premises - East US 2 - separate resource group"]
        OnpremSpoke["10.100.20.0/24<br/>Windows Server 2022 - Standard_F1als_v7<br/>1 vCPU - 2 GiB - private 10.100.20.10"]
        OnpremSpoke2["Onprem-VN-Spoke-2 - 10.150.0.0/16<br/>Windows Server 2022 - Standard_F1als_v7<br/>1 vCPU - 2 GiB - private 10.150.0.10"]
        OnpremVPN["Onprem-VNG-001<br/>Hub 10.100.0.0/22<br/>VpnGw1AZ active-standby<br/>ASN 65521"]
        OnpremFW["Onprem-AFW-001<br/>Azure Firewall Standard<br/>AzureFirewallSubnet 10.100.0.64/26"]
        OnpremBastion["Onprem-Bastion-001<br/>Azure Bastion Basic<br/>AzureBastionSubnet 10.100.1.0/26"]
        OnpremSpoke & OnpremSpoke2 <-->|"regional summary/hub/spoke UDRs"| OnpremFW
        OnpremFW <-->|"BGP outward; exact spoke UDRs on GatewaySubnet inward"| OnpremVPN
        OnpremBastion -->|"private RDP over hub/spoke peering"| OnpremSpoke & OnpremSpoke2
    end

    subgraph East["East US 2 workload region"]
        subgraph EastHub["Existing hub - 10.36.0.0/22"]
            EastVPN["NTPUS-EUS2-VPN-GW-001<br/>VpnGw2AZ active-active<br/>ASN 65515"]
            EastRS["Route Server - branch-to-branch<br/>Inbound spoke map to 10.36.0.0/16"]
            EastFW["Azure Firewall Basic"]
        end
        subgraph EastSpokes["Three spokes - one private Windows Server 2022 VM each - Standard_F1als_v7 (1 vCPU / 2 GiB)"]
            EastSpoke1["10.36.20.0/24<br/>Windows Server - 10.36.20.10"]
            EastSpoke2["10.36.21.0/24<br/>Windows Server - 10.36.21.10"]
            EastSpoke3["10.36.22.0/24<br/>Windows Server - 10.36.22.10"]
        end
        EastVPN <-->|"own-hub gateway transit"| EastSpoke1 & EastSpoke2 & EastSpoke3
        EastSpoke1 & EastSpoke2 & EastSpoke3 -.->|"inbound policy connection"| EastRS
        EastRS -.->|"automatic gateway integration"| EastVPN
        EastSpoke1 & EastSpoke2 & EastSpoke3 <-->|"remote /16, hub /22, spoke /24 UDRs"| EastFW
    end
    subgraph Central["Central US workload region"]
        subgraph CentralHub["Existing hub - 10.37.0.0/22"]
            CentralVPN["NTPUS-CUS-VPN-GW-001<br/>VpnGw2AZ active-active<br/>ASN 65515"]
            CentralRS["Route Server - branch-to-branch<br/>Inbound spoke map to 10.37.0.0/16"]
            CentralFW["Azure Firewall Basic"]
        end
        subgraph CentralSpokes["Three spokes - one private Windows Server 2022 VM each - Standard_F1als_v7 (1 vCPU / 2 GiB)"]
            CentralSpoke1["10.37.20.0/24<br/>Windows Server - 10.37.20.10"]
            CentralSpoke2["10.37.21.0/24<br/>Windows Server - 10.37.21.10"]
            CentralSpoke3["10.37.22.0/24<br/>Windows Server - 10.37.22.10"]
        end
        CentralVPN <-->|"own-hub gateway transit"| CentralSpoke1 & CentralSpoke2 & CentralSpoke3
        CentralSpoke1 & CentralSpoke2 & CentralSpoke3 -.->|"inbound policy connection"| CentralRS
        CentralRS -.->|"automatic gateway integration"| CentralVPN
        CentralSpoke1 & CentralSpoke2 & CentralSpoke3 <-->|"remote /16, hub /22, spoke /24 UDRs"| CentralFW
    end
    OnpremVPN <-->|"direct BGP VNet-to-VNet VPN - IKEv2"| EastVPN
    OnpremVPN <-->|"direct BGP VNet-to-VNet VPN - IKEv2"| CentralVPN
    EastFW <-->|"global hub peering - remote-prefix UDRs"| CentralFW
```

## Configuration notes

- Three managed VPN gateways and two direct logical VPN links. Each link has
  one connection resource at each end and can form two tunnels between the
  active-active regional gateway and active-standby on-premises gateway.
- No circuit transit VNets/gateways or local network gateway definitions remain.
  Direct connections reference the actual peer gateway resource IDs.
- Regional gateways retain their existing public IPs and use ASN 65515.
  The two regional gateways are not directly BGP-peered with one another.
- All eight hub/spoke pairs enable correctly directed gateway transit.
- Route Server maps apply only to six inbound spoke policy connections, never
  to VPN VNet-to-VNet links. No native gateway-summary fallback is configured.
  Summaries must be verified downstream; native spoke `/24` exports must not
  bypass policy. Route Server does not forward data or peer with the Firewalls.
- East-west UDRs cover the remote `/16`, hub `/22`, and all remote spoke prefixes.
  BGP propagation stays enabled.
  Existing broad inter-region Firewall policy is retained.
- The on-premises hub adds an optional Standard firewall and Standard policy,
  independent of the two regional Basic firewalls. Both on-premises spokes send
  both regional summaries and their hub/spoke specifics through this firewall.
  Exact on-premises spoke-prefix UDRs on GatewaySubnet make replies and
  Azure-initiated connections symmetric. Both initiation directions are
  allowed only between either on-premises spoke and regional ranges.
  No Internet/default, hub-control, or Bastion route is added; the firewall
  subnet retains its BGP gateway routes. Hybrid flows bypass regional firewalls.
- The second on-premises spoke is `Onprem-VN-Spoke-2`, with a full
  `10.150.0.0/16` workload subnet and VM at `10.150.0.10`. The two on-premises
  spokes have no direct peering or firewall inter-spoke allow rule; NSGs and
  Windows HTTP rules exclude the other on-premises spoke. Validation expects
  those two directed probes to fail, including during the baseline.
- All eight spokes include a private Windows Server 2022 VM at host address 10, using
  `Standard_F1als_v7` (1 vCPU, 2 GiB) in both regions. These are identity-bearing
  TCP/8080 endpoints with Trusted Launch, NVMe OS disks, sensitive
  administrator-password input, and no public IP or IP forwarding. They are
  enabled by default; `validation_vms_enabled = false` opts out.
- The original regional Bastion services and hub subnet layout are retained
  but omitted above for clarity. Gateway, Route Server, and Firewall diagnostics
  (including the new on-premises firewall) go to an optional lab Log Analytics workspace.
- The on-premises hub adds its own optional Basic Bastion with a Standard static
  public IP and dedicated `10.100.1.0/26` subnet. Both on-premises VM NSGs
  permit RDP from this subnet; regional NSG Bastion rules remain unchanged.
- The on-premises gateway/location remain a shared dependency. Losing a direct
  regional link isolates that region's hybrid traffic; the other link is not
  an alternate path to that region. Regional east-west traffic uses peering.
  This is not dual-circuit failover, an entire Azure-region outage simulation,
  or an ExpressRoute SLA test.

See the [README live gates and failure matrix](README.md#live-validation-gates-and-failure-matrix)
for pilot acceptance, private probes, inspection evidence, fault approval,
restoration, deployment caveats, and the Route Server upgraded-delete API caveat.

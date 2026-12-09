# Azure Network Architecture

Desired NVA-free maximum-resiliency simulation. This is not a verified live
deployment. Solid links represent forwarding paths; dotted links represent
Route Server control-plane policy, not packet forwarding.

```mermaid
flowchart LR
    subgraph Onprem["Simulated on-premises - East US 2 - separate resource group"]
        OnpremSpoke["10.100.20.0/24<br/>Optional private Windows Server probe"]
        OnpremVPN["Onprem-VNG-001<br/>Hub 10.100.0.0/22<br/>VpnGw1AZ active-standby<br/>ASN 65521"]
        OnpremSpoke <-->|"own-hub gateway transit"| OnpremVPN
    end

    subgraph SiteA["Circuit surrogate A - East US 2"]
        A["10.38.0.0/22<br/>Circuit-A-VNG<br/>VpnGw1AZ active-active<br/>ASN 65011 - two public endpoints"]
    end
    subgraph SiteB["Circuit surrogate B - Central US"]
        B["10.39.0.0/22<br/>Circuit-B-VNG<br/>VpnGw1AZ active-active<br/>ASN 65012 - two public endpoints"]
    end
    OnpremVPN <-->|"two customer-facing IPsec tunnels"| A
    OnpremVPN <-->|"two customer-facing IPsec tunnels"| B

    subgraph East["East US 2 workload region"]
        subgraph EastHub["Existing hub - 10.36.0.0/22"]
            EastVPN["NTPUS-EUS2-VPN-GW-001<br/>VpnGw2AZ active-active<br/>ASN 65515"]
            EastRS["Route Server - branch-to-branch<br/>Inbound spoke map to 10.36.0.0/16"]
            EastFW["Azure Firewall Basic"]
        end
        EastSpokes["Three spokes<br/>10.36.20.0/24 - 10.36.21.0/24 - 10.36.22.0/24<br/>Optional private Windows Server VM in each"]
        EastVPN <-->|"own-hub gateway transit"| EastSpokes
        EastSpokes -.->|"three inbound policy connections"| EastRS
        EastRS -.->|"automatic gateway integration"| EastVPN
        EastSpokes <-->|"remote /16, hub /22, spoke /24 UDRs"| EastFW
    end
    subgraph Central["Central US workload region"]
        subgraph CentralHub["Existing hub - 10.37.0.0/22"]
            CentralVPN["NTPUS-CUS-VPN-GW-001<br/>VpnGw2AZ active-active<br/>ASN 65515"]
            CentralRS["Route Server - branch-to-branch<br/>Inbound spoke map to 10.37.0.0/16"]
            CentralFW["Azure Firewall Basic"]
        end
        CentralSpokes["Three spokes<br/>10.37.20.0/24 - 10.37.21.0/24 - 10.37.22.0/24<br/>Optional private Windows Server VM in each"]
        CentralVPN <-->|"own-hub gateway transit"| CentralSpokes
        CentralSpokes -.->|"three inbound policy connections"| CentralRS
        CentralRS -.->|"automatic gateway integration"| CentralVPN
        CentralSpokes <-->|"remote /16, hub /22, spoke /24 UDRs"| CentralFW
    end
    A <-->|"BGP VNet-to-VNet transport"| EastVPN
    A <-->|"BGP VNet-to-VNet transport"| CentralVPN
    B <-->|"BGP VNet-to-VNet transport"| EastVPN
    B <-->|"BGP VNet-to-VNet transport"| CentralVPN
    EastFW <-->|"global hub peering - remote-prefix UDRs"| CentralFW
```

## Configuration notes

- Five managed VPN gateways, four customer-facing tunnels, and four logical
  bidirectional backbone links. Active-active backbone links can have four
  physical tunnels each; these do not represent extra customer-facing circuits.
- LNGs are endpoint definitions, not forwarding devices. Four on-premises LNGs
  describe the transit endpoints; the shared on-premises definition describes
  the real on-premises gateway. No LNG uses regional ASN 65515.
- Regional gateways retain their existing public IPs and change to ASN 65515.
  The two regional gateways are not directly BGP-peered with one another.
- All seven hub/spoke pairs enable correctly directed gateway transit. Neither
  transit site contains an NVA, Route Server, or workload VM.
- Route Server maps apply only to six inbound spoke policy connections, never
  to VPN VNet-to-VNet links. No native gateway-summary fallback is configured.
  Summaries must be verified downstream; native spoke `/24` exports must not
  bypass policy. Route Server does not forward data or peer with the Firewalls.
- East-west UDRs cover the remote `/16`, hub `/22`, and all remote spoke prefixes.
  BGP propagation stays enabled. Hybrid traffic is not newly firewall-forced.
  Existing broad inter-region Firewall policy is retained.
- Windows Server 2022 probes are opt-in, private, identity-bearing TCP/8080
  endpoints, with sensitive administrator-password input and no IP forwarding.
- The original regional Bastion services and hub subnet layout are retained
  but omitted above for clarity. Gateway, Route Server, and Firewall diagnostics
  go to an optional lab Log Analytics workspace.
- The on-premises gateway/location remain a shared dependency. Transit-site
  isolation is not an entire Azure-region outage or an ExpressRoute SLA test.

See the [README live gates and failure matrix](README.md#live-validation-gates-and-failure-matrix)
for pilot acceptance, private probes, inspection evidence, fault approval,
restoration, deployment caveats, and the Route Server upgraded-delete API caveat.

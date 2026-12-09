# Azure Network Architecture

This diagram depicts the Terraform topology and traffic paths in this repository. Both regional hubs have active-active BGP VPN gateways. A simulated Onprem hub has an active-standby gateway with reciprocal IPsec/IKEv2 connections to both regions, covering both regional public endpoints.

<!-- mermaid-checked: no \n, no em-dash/en-dash, no {} in labels, subgraphs are id["label"], arrows are -->|"label"|, all subgraphs closed by end, ids unique -->
```mermaid
flowchart LR
    subgraph Azure["Azure subscription"]
        subgraph East["East US 2 - regional range 10.36.0.0/16"]
            subgraph EastHub["Hub VNet - NTPUS-EUS2-VN-EXR-HUB-PRD-001 - 10.36.0.0/22"]
                EastSubnets["Hub subnets<br/>RouteServerSubnet 10.36.0.0/26<br/>AzureFirewallSubnet 10.36.0.64/26<br/>GatewaySubnet 10.36.0.128/27<br/>AzureFirewallManagementSubnet 10.36.0.192/26"]
                EastRS["Azure Route Server<br/>Standard<br/>branch-to-branch enabled"]
                EastFW["Azure Firewall Basic<br/>regional east-west policy"]
                EastVPN["NTPUS-EUS2-VPN-GW-001<br/>VpnGw2AZ active-active<br/>BGP ASN 65015"]
                EastVPNIPs["Standard zone-redundant public IPs<br/>NTPUS-EUS2-VPN-PIP-001<br/>NTPUS-EUS2-VPN-PIP-002"]
                EastSubnets -->|"GatewaySubnet"| EastVPN
                EastVPN --> EastVPNIPs
                EastSubnets -->|"RouteServerSubnet"| EastRS
                EastSubnets -->|"AzureFirewallSubnet"| EastFW
            end
            EastSpoke1["Spoke 1 - 10.36.20.0/24<br/>WorkloadSubnet /24"]
            EastSpoke2["Spoke 2 - 10.36.21.0/24<br/>WorkloadSubnet /24"]
            EastSpoke3["Spoke 3 - 10.36.22.0/24<br/>WorkloadSubnet /24"]
            EastHub -->|"bidirectional peering; forwarding; no gateway transit"| EastSpoke1
            EastHub -->|"bidirectional peering; forwarding; no gateway transit"| EastSpoke2
            EastHub -->|"bidirectional peering; forwarding; no gateway transit"| EastSpoke3
            EastSpoke1 -->|"UDR for 10.37.0.0/16 to local firewall"| EastFW
            EastSpoke2 -->|"UDR for 10.37.0.0/16 to local firewall"| EastFW
            EastSpoke3 -->|"UDR for 10.37.0.0/16 to local firewall"| EastFW
        end

        subgraph Central["Central US - regional range 10.37.0.0/16"]
            subgraph CentralHub["Hub VNet - NTPUS-CUS-VN-EXR-HUB-PRD-001 - 10.37.0.0/22"]
                CentralSubnets["Hub subnets<br/>RouteServerSubnet 10.37.0.0/26<br/>GatewaySubnet 10.37.0.128/27<br/>AzureFirewallSubnet 10.37.1.64/26<br/>AzureFirewallManagementSubnet 10.37.1.128/26"]
                CentralRS["Azure Route Server<br/>Standard<br/>branch-to-branch enabled"]
                CentralFW["Azure Firewall Basic<br/>regional east-west policy"]
                CentralVPN["NTPUS-CUS-VPN-GW-001<br/>VpnGw2AZ active-active<br/>BGP ASN 65516"]
                CentralVPNIPs["Standard zone-redundant public IPs<br/>NTPUS-CUS-VPN-PIP-001<br/>NTPUS-CUS-VPN-PIP-002"]
                CentralSubnets -->|"GatewaySubnet"| CentralVPN
                CentralVPN --> CentralVPNIPs
                CentralSubnets -->|"RouteServerSubnet"| CentralRS
                CentralSubnets -->|"AzureFirewallSubnet"| CentralFW
            end
            CentralSpoke1["Spoke 1 - 10.37.20.0/24<br/>WorkloadSubnet /24"]
            CentralSpoke2["Spoke 2 - 10.37.21.0/24<br/>WorkloadSubnet /24"]
            CentralSpoke3["Spoke 3 - 10.37.22.0/24<br/>WorkloadSubnet /24"]
            CentralHub -->|"bidirectional peering; forwarding; no gateway transit"| CentralSpoke1
            CentralHub -->|"bidirectional peering; forwarding; no gateway transit"| CentralSpoke2
            CentralHub -->|"bidirectional peering; forwarding; no gateway transit"| CentralSpoke3
            CentralSpoke1 -->|"UDR for 10.36.0.0/16 to local firewall"| CentralFW
            CentralSpoke2 -->|"UDR for 10.36.0.0/16 to local firewall"| CentralFW
            CentralSpoke3 -->|"UDR for 10.36.0.0/16 to local firewall"| CentralFW
        end
        subgraph AdditionalRG["Separate resource group - East US 2"]
            AdditionalPIP["VPN public IP<br/>Onprem-VPN-PIP-001<br/>Standard static IPv4, zones 1/2/3"]
            AdditionalLNG["Local network gateway<br/>OnPremLocalGateway-001<br/>Onprem hub 10.100.0.0/22<br/>ASN 65521, Azure-assigned BGP peer"]
            EastLNGs["Two East US 2 local network gateways<br/>One per regional public endpoint<br/>ASN 65015, matching BGP peers"]
            CentralLNGs["Two Central US local network gateways<br/>One per regional public endpoint<br/>ASN 65516, matching BGP peers"]
            subgraph AdditionalHub["Simulated Onprem hub - 10.100.0.0/22"]
                AdditionalSubnet["GatewaySubnet<br/>10.100.0.128/27"]
                AdditionalVPN["Onprem-VNG-001<br/>VpnGw1AZ active-standby<br/>BGP ASN 65521"]
                AdditionalSubnet --> AdditionalVPN
                AdditionalVPN --> AdditionalPIP
            end
            AdditionalSpoke["Additional spoke - 10.100.20.0/24<br/>WorkloadSubnet /24"]
            AdditionalHub -->|"bidirectional peering; forwarding; no gateway transit"| AdditionalSpoke
        end
    end

    EastHub -->|"bidirectional global VNet peering; forwarded traffic"| CentralHub
    EastFW -->|"firewall subnet UDR to remote firewall"| CentralFW
    CentralFW -->|"firewall subnet UDR to remote firewall"| EastFW
    EastVPN -->|"IPsec/IKEv2 connection; BGP enabled"| AdditionalLNG
    CentralVPN -->|"IPsec/IKEv2 connection; BGP enabled"| AdditionalLNG
    AdditionalLNG -->|"represents actual Onprem VPN endpoint"| AdditionalVPN
    AdditionalVPN -->|"two reciprocal IPsec/IKEv2 connections"| EastLNGs
    AdditionalVPN -->|"two reciprocal IPsec/IKEv2 connections"| CentralLNGs
    EastLNGs -->|"regional public endpoints"| EastVPN
    CentralLNGs -->|"regional public endpoints"| CentralVPN
```

## Configuration notes

- Each of the original six spokes has a route table sending the other region's `/16` to its local Azure Firewall. Each original firewall subnet has a route sending the remote region's `/16` to the other region's firewall. This creates a two-firewall east-west path with a symmetric return path.
- Both regional firewall policies allow all IP protocols and ports between `10.36.0.0/16` and `10.37.0.0/16`. This is intentionally broad; narrow the policy before production use if workloads require least-privilege access.
- Azure Route Server has `branch_to_branch_traffic_enabled` set, but there are no BGP peers configured for route exchange. There is no direct Azure Firewall BGP peering; firewall forwarding is controlled by user-defined routes.
- The East US 2 and Central US hubs retain active-active `VpnGw2AZ` VPN gateways with two Standard static, zone-redundant public IPs. BGP ASNs are `65015` and `65516`; East US 2 no longer uses reserved remote ASN `65515`.
- `Onprem-VNG-001` is a route-based, active-standby `VpnGw1AZ` gateway with ASN `65521`. It reuses `Onprem-VPN-PIP-001` and the existing GatewaySubnet. `OnPremLocalGateway-001` derives its endpoint, BGP peer and hub prefix from these resources, rather than representing Central US itself.
- Two regional IPsec/IKEv2 connections share the Onprem local network gateway. Four reciprocal connections on Onprem cover both public endpoints of both active-active regional gateways. Each uses its matching regional connection's shared key; no key is exposed in outputs.
- The Onprem hub and spoke remain in the same Terraform state and separate resource group. Hub-spoke peerings keep gateway transit and remote gateways disabled, so VPN establishment alone does not provide VPN transit to the spokes. Existing regional east-west UDRs and firewall policies are unchanged.
- All seven spokes contain workload subnets only; Terraform does not provision workload VMs, NICs, or NSGs. Bastion resources remain part of the original hub design but are omitted from this diagram to keep focus on routing and connectivity.

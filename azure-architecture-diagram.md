# Azure Network Architecture

This diagram depicts the Terraform topology and traffic paths in this repository. The two regional hubs have VPN gateways; the additional hub has no gateway. No VPN connections or external datacenter connections are deployed.

<!-- mermaid-checked: no \n, no em-dash/en-dash, no {} in labels, subgraphs are id["label"], arrows are -->|"label"|, all subgraphs closed by end, ids unique -->
```mermaid
flowchart LR
    subgraph Azure["Azure subscription"]
        subgraph East["East US 2 - regional range 10.36.0.0/16"]
            subgraph EastHub["Hub VNet - NTPUS-EUS2-VN-EXR-HUB-PRD-001 - 10.36.0.0/22"]
                EastSubnets["Hub subnets<br/>RouteServerSubnet 10.36.0.0/26<br/>AzureFirewallSubnet 10.36.0.64/26<br/>GatewaySubnet 10.36.0.128/27<br/>AzureFirewallManagementSubnet 10.36.0.192/26"]
                EastRS["Azure Route Server<br/>Standard<br/>branch-to-branch enabled"]
                EastFW["Azure Firewall Basic<br/>regional east-west policy"]
                EastVPN["NTPUS-EUS2-VPN-GW-001<br/>VpnGw2AZ active-active<br/>BGP disabled"]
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
                CentralVPN["NTPUS-CUS-VPN-GW-001<br/>VpnGw2AZ active-active<br/>BGP disabled"]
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
            AdditionalPIP["Standalone public IP<br/>Onprem-VPN-PIP-001<br/>Standard static IPv4, zones 1/2/3"]
            AdditionalLNG["Local network gateway<br/>OnPremLocalGateway-001<br/>10.150.0.0/16, 10.160.0.0/16<br/>BGP ASN 65515, peer 172.147.229.48"]
            AdditionalLNG -->|"references endpoint address; no VPN connection"| AdditionalPIP
            subgraph AdditionalHub["Additional hub - 10.100.0.0/22"]
                AdditionalSubnet["Reserved GatewaySubnet<br/>10.100.0.128/27<br/>no gateway deployed"]
            end
            AdditionalSpoke["Additional spoke - 10.100.20.0/24<br/>WorkloadSubnet /24"]
            AdditionalHub -->|"bidirectional peering; forwarding; no gateway transit"| AdditionalSpoke
        end
    end

    EastHub -->|"bidirectional global VNet peering; forwarded traffic"| CentralHub
    EastFW -->|"firewall subnet UDR to remote firewall"| CentralFW
    CentralFW -->|"firewall subnet UDR to remote firewall"| EastFW
```

## Configuration notes

- Each of the original six spokes has a route table sending the other region's `/16` to its local Azure Firewall. Each original firewall subnet has a route sending the remote region's `/16` to the other region's firewall. This creates a two-firewall east-west path with a symmetric return path.
- Both regional firewall policies allow all IP protocols and ports between `10.36.0.0/16` and `10.37.0.0/16`. This is intentionally broad; narrow the policy before production use if workloads require least-privilege access.
- Azure Route Server has `branch_to_branch_traffic_enabled` set, but there are no BGP peers configured for route exchange. There is no direct Azure Firewall BGP peering; firewall forwarding is controlled by user-defined routes.
- The East US 2 and Central US hubs each host an active-active `VpnGw2AZ` VPN gateway with BGP disabled and two Standard static, zone-redundant public IPs. The additional hub's GatewaySubnet remains reserved with no VPN gateway. Its resource group contains the unattached Standard static public IP `Onprem-VPN-PIP-001` and local network gateway `OnPremLocalGateway-001`, which references that IP's address and represents `10.150.0.0/16` and `10.160.0.0/16`. The local network gateway is not attached to the VNet. Its BGP settings specify ASN `65515` and peer `172.147.229.48`; verify that the peer is the actual BGP address of the device represented by the public endpoint. No VPN connections or on-premises route propagation are configured; the standalone IP does not provide a functioning VPN endpoint or BGP session.
- The additional hub and single spoke are in a separate resource group but the same Terraform state. They remain peered with one another, without gateway transit, and are isolated from the two original regional hubs.
- All seven spokes contain workload subnets only; Terraform does not provision workload VMs, NICs, or NSGs. Bastion resources remain part of the original hub design but are omitted from this diagram to keep focus on routing and connectivity.

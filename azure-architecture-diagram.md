# Azure Network Architecture

This diagram depicts the Terraform topology and traffic paths in this repository. It distinguishes deployed Azure resources from the existing ExpressRoute circuit and customer datacenter.

<!-- mermaid-checked: no \n, no em-dash/en-dash, no {} in labels, subgraphs are id["label"], arrows are -->|"label"|, all subgraphs closed by end, ids unique -->
```mermaid
flowchart LR
    subgraph OnPrem["Customer on-premises datacenter"]
        Datacenter["Datacenter prefixes<br/>10.100.0.0/16<br/>10.125.0.0/16"]
        Circuit["Existing ExpressRoute circuit<br/>outside this Terraform deployment"]
        Datacenter -->|"BGP private peering"| Circuit
    end

    subgraph Azure["Azure subscription"]
        subgraph East["East US 2 - regional range 10.36.0.0/16"]
            subgraph EastHub["Hub VNet - NTPUS-EUS2-VN-EXR-HUB-PRD-001 - 10.36.0.0/22"]
                EastSubnets["Hub subnets<br/>RouteServerSubnet 10.36.0.0/26<br/>AzureFirewallSubnet 10.36.0.64/26<br/>GatewaySubnet 10.36.0.128/27<br/>AzureFirewallManagementSubnet 10.36.0.192/26"]
                EastRS["Azure Route Server<br/>Standard<br/>branch-to-branch enabled"]
                EastFW["Azure Firewall Basic<br/>regional east-west policy"]
                EastGW["ExpressRoute gateway<br/>ErGw1AZ"]
                EastSubnets -->|"RouteServerSubnet"| EastRS
                EastSubnets -->|"AzureFirewallSubnet"| EastFW
                EastSubnets -->|"GatewaySubnet"| EastGW
                EastRS -.->|"Azure-managed route exchange"| EastGW
            end
            EastSpoke1["Spoke 1 - 10.36.20.0/24<br/>WorkloadSubnet /24<br/>Windows Server 2022 Gen2<br/>Standard_B2s - private IP"]
            EastSpoke2["Spoke 2 - 10.36.21.0/24<br/>WorkloadSubnet /24<br/>Windows Server 2022 Gen2<br/>Standard_B2s - private IP"]
            EastSpoke3["Spoke 3 - 10.36.22.0/24<br/>WorkloadSubnet /24<br/>Windows Server 2022 Gen2<br/>Standard_B2s - private IP"]
            EastHub -->|"bidirectional peering; remote gateway; forwarding"| EastSpoke1
            EastHub -->|"bidirectional peering; remote gateway; forwarding"| EastSpoke2
            EastHub -->|"bidirectional peering; remote gateway; forwarding"| EastSpoke3
            EastSpoke1 -->|"UDR for 10.37.0.0/16 to local firewall"| EastFW
            EastSpoke2 -->|"UDR for 10.37.0.0/16 to local firewall"| EastFW
            EastSpoke3 -->|"UDR for 10.37.0.0/16 to local firewall"| EastFW
        end

        subgraph Central["Central US - regional range 10.37.0.0/16"]
            subgraph CentralHub["Hub VNet - NTPUS-CUS-VN-EXR-HUB-PRD-001 - 10.37.0.0/22"]
                CentralSubnets["Hub subnets<br/>RouteServerSubnet 10.37.0.0/26<br/>GatewaySubnet 10.37.0.128/27<br/>AzureFirewallSubnet 10.37.1.64/26<br/>AzureFirewallManagementSubnet 10.37.1.128/26"]
                CentralRS["Azure Route Server<br/>Standard<br/>branch-to-branch enabled"]
                CentralFW["Azure Firewall Basic<br/>regional east-west policy"]
                CentralGW["ExpressRoute gateway<br/>ErGw1AZ"]
                CentralSubnets -->|"RouteServerSubnet"| CentralRS
                CentralSubnets -->|"AzureFirewallSubnet"| CentralFW
                CentralSubnets -->|"GatewaySubnet"| CentralGW
                CentralRS -.->|"Azure-managed route exchange"| CentralGW
            end
            CentralSpoke1["Spoke 1 - 10.37.20.0/24<br/>WorkloadSubnet /24<br/>Windows Server 2022 Gen2<br/>Standard_B2s - private IP"]
            CentralSpoke2["Spoke 2 - 10.37.21.0/24<br/>WorkloadSubnet /24<br/>Windows Server 2022 Gen2<br/>Standard_B2s - private IP"]
            CentralSpoke3["Spoke 3 - 10.37.22.0/24<br/>WorkloadSubnet /24<br/>Windows Server 2022 Gen2<br/>Standard_B2s - private IP"]
            CentralHub -->|"bidirectional peering; remote gateway; forwarding"| CentralSpoke1
            CentralHub -->|"bidirectional peering; remote gateway; forwarding"| CentralSpoke2
            CentralHub -->|"bidirectional peering; remote gateway; forwarding"| CentralSpoke3
            CentralSpoke1 -->|"UDR for 10.36.0.0/16 to local firewall"| CentralFW
            CentralSpoke2 -->|"UDR for 10.36.0.0/16 to local firewall"| CentralFW
            CentralSpoke3 -->|"UDR for 10.36.0.0/16 to local firewall"| CentralFW
        end
    end

    Circuit -->|"ExpressRoute VNet connection"| EastGW
    Circuit -->|"ExpressRoute VNet connection"| CentralGW
    EastHub -->|"bidirectional global VNet peering; forwarded traffic"| CentralHub
    EastFW -->|"firewall subnet UDR to remote firewall"| CentralFW
    CentralFW -->|"firewall subnet UDR to remote firewall"| EastFW
```

## Configuration notes

- Each spoke has a route table sending the other region's `/16` to its local Azure Firewall. Each firewall subnet has a route sending the remote region's `/16` to the other region's firewall. This creates a two-firewall east-west path with a symmetric return path.
- Both regional firewall policies allow all IP protocols and ports between `10.36.0.0/16` and `10.37.0.0/16`. This is intentionally broad; narrow the policy before production use if workloads require least-privilege access.
- Azure Route Server has `branch_to_branch_traffic_enabled` set. The diagram shows Azure-managed route exchange with the ExpressRoute gateway; there is no direct Azure Firewall BGP peering configured. Firewall forwarding is controlled by user-defined routes.
- The on-premises prefixes shown are expected to be advertised over the existing circuit's BGP private peering. Terraform creates the two Azure gateway connections, but does not create the ExpressRoute circuit, configure the on-premises router, or install static routes for those prefixes.
- Spoke NSGs allow RDP from the regional Bastion subnet and deny other RDP sources in `VirtualNetwork`; Bastion itself is omitted from this diagram to keep focus on routing and connectivity.

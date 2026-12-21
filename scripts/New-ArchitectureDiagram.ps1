[CmdletBinding()]
param(
    [string]$OutputDirectory = (Split-Path $PSScriptRoot -Parent)
)

$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
$null = New-Item -ItemType Directory -Path $OutputDirectory -Force
Push-Location $root
try {
    $state = terraform show -json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0) { throw 'Unable to read deployed Terraform state.' }
} finally {
    Pop-Location
}
$resources = @($state.values.root_module.resources)
$manifest = $state.values.outputs.validation_manifest.value
if ($manifest.schema_version -ne 3 -or @($manifest.probes.PSObject.Properties).Count -ne 8) {
    throw 'Expected the deployed schema-3 topology with eight private probes.'
}

function Get-DeployedResource {
    param([string]$Address)
    $matches = @($resources | Where-Object { $_.address -eq $Address })
    if ($matches.Count -ne 1) { throw "Expected one deployed resource: $Address" }
    $matches[0].values
}

function Set-Cell {
    param($Shape, [string]$Name, [string]$Formula)
    $Shape.CellsU($Name).FormulaU = $Formula
}

function Add-Box {
    param($Page, [double]$X, [double]$Y, [double]$Width, [double]$Height,
        [string]$Text, [string]$Fill = 'RGB(255,255,255)',
        [string]$Stroke = 'RGB(180,192,201)', [double]$FontSize = 10,
        [string]$FontColor = 'RGB(29,45,57)', [switch]$Bold)
    $shape = $Page.DrawRectangle($X - $Width / 2, $Y - $Height / 2,
        $X + $Width / 2, $Y + $Height / 2)
    $shape.Text = $Text
    Set-Cell $shape 'FillForegnd' $Fill
    Set-Cell $shape 'LineColor' $Stroke
    Set-Cell $shape 'LineWeight' '0.8 pt'
    Set-Cell $shape 'Char.Size' "$FontSize pt"
    Set-Cell $shape 'Char.Color' $FontColor
    Set-Cell $shape 'Para.HorzAlign' '1'
    Set-Cell $shape 'VerticalAlign' '1'
    Set-Cell $shape 'LeftMargin' '0.08 in'
    Set-Cell $shape 'RightMargin' '0.08 in'
    if ($Bold) { Set-Cell $shape 'Char.Style' '1' }
    $shape
}

function Add-Label {
    param($Page, [double]$X, [double]$Y, [double]$Width, [double]$Height,
        [string]$Text, [double]$Size = 10, [switch]$Bold,
        [string]$Color = 'RGB(29,45,57)')
    $shape = Add-Box $Page $X $Y $Width $Height $Text -FontSize $Size -FontColor $Color -Bold:$Bold
    Set-Cell $shape 'FillPattern' '0'
    Set-Cell $shape 'LinePattern' '0'
    $shape
}

function Add-Path {
    param($Page, [double[]]$Points, [string]$Color = 'RGB(0,105,173)',
        [int]$Pattern = 1, [double]$Weight = 1.6, [switch]$Arrows)
    $shape = $Page.DrawPolyline($Points, 0)
    Set-Cell $shape 'LineColor' $Color
    Set-Cell $shape 'LineWeight' "$Weight pt"
    Set-Cell $shape 'LinePattern' "$Pattern"
    if ($Arrows) {
        Set-Cell $shape 'BeginArrow' '4'
        Set-Cell $shape 'EndArrow' '4'
    }
    $shape
}

$application = $null
$document = $null
try {
    $application = New-Object -ComObject Visio.Application
    $application.Visible = $false
    $application.AlertResponse = 7
    $document = $application.Documents.Add('')
    $page = $document.Pages.Item(1)
    $page.Name = 'Deployed Architecture'
    Set-Cell $page.PageSheet 'PageWidth' '22 in'
    Set-Cell $page.PageSheet 'PageHeight' '16 in'
    $null = Add-Label $page 11 15.45 21 0.5 'Direct VNet-to-VNet VPN Lab' 25 -Bold
    $null = Add-Label $page 11 14.94 21 0.4 'Deployed 2026-12-17 | Two logical VPN links | Three hubs | Eight private Windows Server probes' 12

    $networkGroup = (Get-DeployedResource 'azurerm_resource_group.network').name
    $onpremGroup = (Get-DeployedResource 'azurerm_resource_group.additional_network').name
    $columns = @(
        @{ Key = 'eastus2'; X = 3.8; Title = 'EAST US 2'; Group = $networkGroup; Fill = 'RGB(239,247,252)' },
        @{ Key = 'onprem'; X = 11.0; Title = 'SIMULATED ON-PREMISES'; Group = $onpremGroup; Fill = 'RGB(241,248,241)' },
        @{ Key = 'centralus'; X = 18.2; Title = 'CENTRAL US'; Group = $networkGroup; Fill = 'RGB(252,245,236)' }
    )
    foreach ($column in $columns) {
        $null = Add-Box $page $column.X 8.9 6.7 11.4 '' $column.Fill
        $null = Add-Label $page $column.X 14.2 6.3 0.4 $column.Title 16 -Bold
        $null = Add-Label $page $column.X 13.8 6.3 0.3 $column.Group 10
        if ($column.Key -eq 'onprem') {
            $hub = Get-DeployedResource 'azurerm_virtual_network.additional_hub'
            $gateway = Get-DeployedResource 'azurerm_virtual_network_gateway.additional_network'
            $firewall = Get-DeployedResource 'azurerm_firewall.additional_network[0]'
            $bastion = Get-DeployedResource 'azurerm_bastion_host.additional_network[0]'
            $mode = 'active-standby'
        } else {
            $hub = Get-DeployedResource ('azurerm_virtual_network.hub["{0}"]' -f $column.Key)
            $gateway = Get-DeployedResource ('azurerm_virtual_network_gateway.regional_vpn["{0}"]' -f $column.Key)
            $firewall = Get-DeployedResource ('azurerm_firewall.regional["{0}"]' -f $column.Key)
            $bastion = Get-DeployedResource ('azurerm_bastion_host.regional["{0}"]' -f $column.Key)
            $mode = 'active-active'
        }
        $null = Add-Box $page $column.X 11.0 6.2 4.8 '' 'RGB(255,255,255)'
        $null = Add-Label $page $column.X 13.05 5.9 0.45 "$($hub.name)`nHub VNet: $($hub.address_space -join ', ')" 11 -Bold
        $null = Add-Box $page $column.X 11.95 4.1 1.05 "$($gateway.name)`n$($gateway.sku) | $mode | ASN $($gateway.bgp_settings[0].asn)" 'RGB(223,239,252)' 'RGB(0,105,173)' 11 -Bold
        $firewallIp = $firewall.ip_configuration[0].private_ip_address
        $null = Add-Box $page ($column.X - 1.45) 10.1 2.85 0.95 "$($firewall.name)`nFirewall $($firewall.sku_tier)`n$firewallIp" 'RGB(255,236,215)' 'RGB(182,108,27)' 10 -Bold
        $null = Add-Box $page ($column.X + 1.6) 10.1 2.7 0.95 "$($bastion.name)`nBastion $($bastion.sku)`nPrivate RDP access" 'RGB(230,246,242)' 'RGB(37,130,114)' 9
        if ($column.Key -eq 'onprem') {
            $null = Add-Path $page @(($column.X - 1.45), 10.575, ($column.X - 1.45), 11.425) 'RGB(0,105,173)' -Arrows
        }

        if ($column.Key -ne 'onprem') {
            $server = Get-DeployedResource ('azurerm_route_server.regional["{0}"]' -f $column.Key)
            $summary = $state.values.outputs.regional_address_spaces.value.($column.Key)
            $null = Add-Box $page $column.X 9.0 5.8 0.65 "$($server.name) | Route Server`nInbound spoke route map: $summary | Branch-to-branch enabled" 'RGB(241,238,251)' 'RGB(117,94,164)' 10
            $null = Add-Path $page @(($column.X + 0.1), 9.325, ($column.X + 0.1), 11.425) 'RGB(117,94,164)' 2 1.3
        } else {
            $null = Add-Label $page $column.X 9.0 5.8 0.65 'East US 2 hosted simulation, not a physical datacenter' 10
        }

        $regionProbes = @($manifest.probes.PSObject.Properties | Where-Object { $_.Value.region -eq $column.Key })
        foreach ($probe in $regionProbes) {
            $probeIndex = [array]::IndexOf($regionProbes, $probe)
            $probeY = 7.1 - $probeIndex * 1.17
            $vnetId = if ($probe.Name -eq 'onprem') {
                $state.values.outputs.additional_network.value.spoke_vnet_id
            } elseif ($column.Key -eq 'onprem') {
                $state.values.outputs.additional_network.value.spoke_vnet_ids.($probe.Name)
            } else {
                $state.values.outputs.spoke_virtual_network_ids.value.($probe.Name)
            }
            $vnet = @($resources | Where-Object { $_.type -eq 'azurerm_virtual_network' -and $_.values.id -eq $vnetId })[0].values
            if ($null -eq $vnet) { throw "Missing spoke VNet for $($probe.Name)" }
            $null = Add-Box $page $column.X $probeY 5.4 0.85 "$($vnet.name) | $($vnet.address_space -join ', ')`n$($probe.Value.vm_name) | $($probe.Value.private_ip) | TCP/8080" 'RGB(255,255,255)' 'RGB(97,123,143)' 10
            $null = Add-Path $page @(($column.X - 2.92), 8.6, ($column.X - 2.92), $probeY, ($column.X - 2.7), $probeY) 'RGB(93,117,134)' 1 1.0
            if ($column.Key -ne 'onprem') {
                $null = Add-Path $page @(($column.X + 2.7), $probeY, ($column.X + 2.82), $probeY, ($column.X + 2.82), 8.675) 'RGB(117,94,164)' 2 0.9
            }
        }
        $null = Add-Label $page $column.X 3.77 6.1 0.7 "Hub/spoke peering + gateway transit`nPrivate Windows Server 2022 | Standard_F1als_v7 | No VM public IP" 10
    }

    $null = Add-Path $page @(5.85, 11.95, 8.95, 11.95) 'RGB(0,105,173)' 1 2.8 -Arrows
    $null = Add-Path $page @(13.05, 11.95, 16.15, 11.95) 'RGB(0,105,173)' 1 2.8 -Arrows
    $null = Add-Box $page 7.4 12.62 2.2 0.56 "Direct VNet2VNet`nIKEv2 + BGP" 'RGB(255,255,255)' 'RGB(255,255,255)' 10 -Bold
    $null = Add-Box $page 14.6 12.62 2.2 0.56 "Direct VNet2Vnet`nIKEv2 + BGP" 'RGB(255,255,255)' 'RGB(255,255,255)' 10 -Bold
    $null = Add-Path $page @(0.925, 10.1, 0.57, 10.1, 0.57, 8.18, 14.97, 8.18, 14.97, 10.1, 15.325, 10.1) 'RGB(182,108,27)' 1 2.4 -Arrows
    $null = Add-Box $page 11 8.18 8.0 0.5 'Regional east-west: global hub peering + UDRs through BOTH regional firewalls' 'RGB(255,255,255)' 'RGB(255,255,255)' 10 -Bold
    $null = Add-Label $page 11 4.8 5.8 1.0 "Hybrid flows traverse Onprem-AFW-001; regional firewalls are bypassed.`nGatewaySubnet exact spoke UDRs keep hybrid return paths symmetric." 11

    $null = Add-Box $page 11 2.55 20.7 0.65 'Log Analytics: NTPUS-Network-PRD-RG-001-lab-logs | Diagnostics from 3 VPN gateways, 2 Route Servers, and 3 firewalls' 'RGB(235,240,244)' 'RGB(126,148,164)' 11 -Bold
    $null = Add-Label $page 11 1.72 20.7 0.64 'Blue: direct VPN / gateway forwarding   |   Amber: inspected inter-region traffic   |   Gray: VNet peering   |   Dashed purple: control plane only' 11
    $null = Add-Label $page 11 1.1 20.7 0.65 "No Circuit-A / Circuit-B or ExpressRoute resources. Route Server never forwards packets or peers with the firewalls.`nEach VPN link has a connection resource at both ends. The on-premises hub/gateway is shared, not an alternate transit path between regions." 10
    $null = Add-Label $page 11 0.46 20.7 0.44 'Snapshot: deployed Terraform state | Baseline: VPN/BGP, private probes, effective routes, and firewall logs verified | Failover faults not tested' 10

    $diagramPath = Join-Path $OutputDirectory 'deployed-architecture.vsdx'
    $previewPath = Join-Path $OutputDirectory 'deployed-architecture.png'
    $pdfPath = Join-Path $OutputDirectory 'deployed-architecture.pdf'
    $document.SaveAs($diagramPath)
    $page.Export($previewPath)
    $null = $document.ExportAsFixedFormat(1, $pdfPath, 1, 0)
    [pscustomobject]@{ Visio = $diagramPath; Preview = $previewPath; Pdf = $pdfPath; Shapes = $page.Shapes.Count }
} finally {
    if ($null -ne $document) { $document.Close() }
    if ($null -ne $application) { $application.Quit() }
}
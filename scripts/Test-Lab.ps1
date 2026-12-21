[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ManifestPath,
    [ValidateSet('Routes', 'All')][string]$Mode = 'All',
    [ValidateSet('baseline', 'restored', 'eastus2-link-down', 'centralus-link-down', 'both-links-down')]
    [string]$Scenario = 'baseline',
    [switch]$AcknowledgeFaultTesting,
    [string]$BaselineEvidencePath,
    [string]$FaultVerifiedAtUtc,
    [string]$EvidenceDirectory = (Join-Path $PWD 'validation-evidence')
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'LabValidation.ps1')
$manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
$manifestHash = (Get-FileHash -LiteralPath $ManifestPath -Algorithm SHA256).Hash
if ($manifest.schema_version -ne 3 -or $manifest.expected_summaries.Count -ne 2 -or
    $manifest.onprem_spoke_prefixes.Count -lt 1 -or
    @($manifest.vpn_connections.PSObject.Properties).Count -ne 4 -or
    @($manifest.learned_route_gateways.PSObject.Properties).Count -ne 3) {
    throw 'Export a current schema-version-3 validation_manifest with both summaries, on-premises spoke prefixes, three gateways, and both ends of the two direct VPN links.'
}
if ($Mode -eq 'All' -and @($manifest.probes.PSObject.Properties).Count -ne ($manifest.spoke_prefixes.Count + $manifest.onprem_spoke_prefixes.Count)) {
    throw 'Enable and deploy the Windows validation VMs, or use -Mode Routes for the summary-only pilot.'
}
foreach ($probe in $manifest.probes.PSObject.Properties) {
    if (-not $probe.Value.vm_id.StartsWith("/subscriptions/$($manifest.subscription_id)/", [StringComparison]::OrdinalIgnoreCase)) {
        throw "Probe $($probe.Name) is not in the manifest subscription."
    }
}

$origin = [datetime]::UtcNow
if ($Scenario -ne 'baseline') {
    if (-not $AcknowledgeFaultTesting -or [string]::IsNullOrWhiteSpace($BaselineEvidencePath) -or
        [string]::IsNullOrWhiteSpace($FaultVerifiedAtUtc)) {
        throw 'Fault/restoration validation requires explicit acknowledgement, passing baseline evidence, and the UTC time the fault or restoration was verified. This script never injects or restores faults.'
    }
    $baseline = Get-Content -LiteralPath $BaselineEvidencePath -Raw | ConvertFrom-Json
    if ($baseline.scenario -ne 'baseline' -or $baseline.manifest_sha256 -ne $manifestHash -or
        -not $baseline.completed_successfully -or -not $baseline.route_gate_passed -or
        -not $baseline.private_probes_passed -or -not $baseline.effective_inspection_routes_passed) {
        throw 'The baseline must complete successfully and pass route, private-probe, and effective-inspection-route gates using the same manifest.'
    }
    $origin = [datetimeoffset]::Parse($FaultVerifiedAtUtc).UtcDateTime
    if ($origin -gt [datetime]::UtcNow -or ([datetime]::UtcNow - $origin).TotalSeconds -gt 300) {
        throw 'FaultVerifiedAtUtc must be a past UTC timestamp within the current 300-second convergence window.'
    }
}

function Get-LabConnections {
    foreach ($property in $manifest.vpn_connections.PSObject.Properties) {
        $url = 'https://management.azure.com{0}?api-version=2026-03-01' -f $property.Value.id
        $connection = Invoke-LabAzJson -Arguments @(
            'rest', '--method', 'get', '--url', $url, '--subscription', $manifest.subscription_id,
            '--query', '{id:id,status:properties.connectionStatus,tunnels:properties.tunnelConnectionStatus}'
        )
        [pscustomobject]@{
            key = $property.Name; region = $property.Value.region
            id = $connection.id; status = $connection.status; tunnels = $connection.tunnels
        }
    }
}

function Get-LabRouteEvidence {
    foreach ($property in $manifest.learned_route_gateways.PSObject.Properties) {
        $gateway = $property.Value
        $routes = Invoke-LabAzJson -Arguments @(
            'network', 'vnet-gateway', 'list-learned-routes', '--name', $gateway.name,
            '--resource-group', $gateway.resource_group_name, '--subscription', $manifest.subscription_id
        )
        $prefixes = @(Get-LabLearnedPrefixes -Response $routes)
        if ($property.Name -eq 'onprem') {
            foreach ($region in @('eastus2', 'centralus')) {
                $summary = $manifest.learned_route_gateways.$region.summary
                $range = Get-LabPrefixRange -Prefix $summary
                $spokes = @($manifest.spoke_prefixes | Where-Object {
                    $spokeRange = Get-LabPrefixRange -Prefix $_
                    $spokeRange.start -ge $range.start -and $spokeRange.end -le $range.end
                })
                $withdrawn = Test-LabRegionLinkDown -Region $region -Scenario $Scenario
                Assert-LabSummaries -Prefixes $prefixes -Summaries @($summary) -Spokes $spokes -ExpectWithdrawn:$withdrawn
            }
        } else {
            $withdrawn = Test-LabRegionLinkDown -Region $property.Name -Scenario $Scenario
            foreach ($prefix in $manifest.onprem_spoke_prefixes) {
                if (($prefix -in $prefixes) -eq $withdrawn) {
                    throw "Gateway $($property.Name) has unexpected on-premises route state for $prefix; expected withdrawn=$withdrawn."
                }
            }
        }
        [pscustomobject]@{ gateway = $property.Name; direction = 'learned'; prefixes = $prefixes; passed = $true }

        if ($property.Name -ne 'onprem' -and -not (Test-LabRegionLinkDown -Region $property.Name -Scenario $Scenario)) {
            $advertised = Invoke-LabAzJson -Arguments @(
                'network', 'vnet-gateway', 'list-advertised-routes', '--name', $gateway.name,
                '--resource-group', $gateway.resource_group_name, '--peer', $manifest.onprem_bgp_peer_ip,
                '--subscription', $manifest.subscription_id
            )
            $exportedPrefixes = @(Get-LabLearnedPrefixes -Response $advertised)
            $summary = $gateway.summary
            $range = Get-LabPrefixRange -Prefix $summary
            $spokes = @($manifest.spoke_prefixes | Where-Object {
                $spokeRange = Get-LabPrefixRange -Prefix $_
                $spokeRange.start -ge $range.start -and $spokeRange.end -le $range.end
            })
            Assert-LabSummaries -Prefixes $exportedPrefixes -Summaries @($summary) -Spokes $spokes
            [pscustomobject]@{ gateway = $property.Name; direction = 'advertised-to-onprem'; prefixes = $exportedPrefixes; passed = $true }
        }
    }
}

$null = New-Item -ItemType Directory -Path $EvidenceDirectory -Force
$evidencePath = Join-Path $EvidenceDirectory ("{0}-{1}.json" -f [datetime]::UtcNow.ToString('yyyyMMddTHHmmssfffZ'), $Scenario)
$evidence = [ordered]@{
    scenario = $Scenario; manifest_sha256 = $manifestHash; started_utc = [datetime]::UtcNow.ToString('o')
    route_gate_passed = $false; private_probes_passed = $false; effective_inspection_routes_passed = $false
    completed_successfully = $false
    firewall_log_review = 'Required separately: correlate cross-region TCP/8080 flows at BOTH regional firewalls and hybrid flows at the on-premises firewall when configured.'
}
$jobs = @()
try {
    $connections = @(Get-LabConnections)
    Assert-LabScenario -Connections $connections -Scenario $Scenario
    $evidence.connections_before = $connections

    $inventoryUrl = 'https://management.azure.com/subscriptions/{0}/resourceGroups/{1}/providers/Microsoft.Network/connections?api-version=2026-03-01' -f $manifest.subscription_id, $manifest.onprem_resource_group
    $inventory = Invoke-LabAzJson -Arguments @(
        'rest', '--method', 'get', '--url', $inventoryUrl, '--subscription', $manifest.subscription_id,
        '--query', 'value[].{id:id,gateway:properties.virtualNetworkGateway1.id}'
    )
    $actualIds = @($inventory | Where-Object { $_.gateway -eq $manifest.onprem_gateway_id } | ForEach-Object { $_.id.ToLowerInvariant() })
    $expectedIds = @($manifest.vpn_connections.PSObject.Properties | Where-Object { $_.Value.end -eq 'onprem' } | ForEach-Object { $_.Value.id.ToLowerInvariant() })
    if (@(Compare-Object $expectedIds $actualIds).Count -ne 0) {
        throw 'On-premises has unexpected/missing connections. Complete the approved Terraform cutover to exactly two direct regional VPN connections before testing.'
    }

    if ($Scenario -eq 'baseline') {
        $evidence.routes = @(Get-LabRouteEvidence)
        $evidence.route_gate_passed = $true
        $origin = [datetime]::UtcNow
    }
    $evidence.convergence_origin_utc = $origin.ToString('o')

    if ($Mode -eq 'All') {
        $probeScript = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Invoke-PrivateProbe.ps1') -Raw
        foreach ($source in $manifest.probes.PSObject.Properties) {
            $targets = @(Get-LabProbeTargets -SourceKey $source.Name -Probes $manifest.probes -Scenario $Scenario)
            $configuration = @{ source = $source.Name; origin_utc = $origin.ToString('o'); targets = $targets } | ConvertTo-Json -Depth 6 -Compress
            $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($configuration))
            $script = "& {`n$probeScript`n} -ConfigurationBase64 '$encoded'"
            $jobs += Start-Job -Name $source.Name -ArgumentList $manifest.subscription_id, $source.Value.vm_id, $script -ScriptBlock {
                param($subscription, $vmId, $probe)
                $ErrorActionPreference = 'Stop'
                $scriptPath = Join-Path ([IO.Path]::GetTempPath()) ("lab-probe-{0}.ps1" -f [guid]::NewGuid().ToString('N'))
                try {
                    [IO.File]::WriteAllText($scriptPath, $probe, (New-Object Text.UTF8Encoding($false)))
                    $json = & az vm run-command invoke --ids $vmId --subscription $subscription --command-id RunPowerShellScript --scripts "@$scriptPath" --only-show-errors --output json
                    if ($LASTEXITCODE -ne 0) { throw "Run Command failed for $vmId." }
                } finally {
                    if (Test-Path -LiteralPath $scriptPath) { Remove-Item -LiteralPath $scriptPath -Force }
                }
                $response = $json -join "`n" | ConvertFrom-Json
                $lines = @($response.value | Where-Object { $_.code -like '*/StdOut/*' } | ForEach-Object { $_.message -split "`r?`n" })
                $result = @($lines | Where-Object { $_.StartsWith('LAB_PROBE_RESULT:') })
                if ($result.Count -ne 1) {
                    $guestErrors = @($response.value | Where-Object { $_.code -like '*/StdErr/*' } | ForEach-Object { $_.message }) -join '; '
                    throw "Run Command returned no unique private-probe result for $vmId. Guest errors: $guestErrors. Inspect its extension status."
                }
                $result[0].Substring('LAB_PROBE_RESULT:'.Length) | ConvertFrom-Json
            }
        }
        $null = Wait-Job -Job $jobs -Timeout 480
        if (@($jobs | Where-Object { $_.State -ne 'Completed' }).Count -gt 0) {
            foreach ($job in @($jobs | Where-Object { $_.State -eq 'Failed' })) {
                Receive-Job -Job $job -ErrorAction Continue
            }
            throw 'One or more VM probe jobs failed or exceeded their bounded execution window.'
        }
        $evidence.probes = @(Receive-Job -Job $jobs -ErrorAction Stop)
        if ($evidence.probes.Count -ne @($manifest.probes.PSObject.Properties).Count -or
            @($evidence.probes | Where-Object { -not $_.passed }).Count -gt 0) {
            throw 'Private data-plane probes did not meet 300-second convergence and 30 consecutive one-second samples.'
        }
        $evidence.private_probes_passed = $true

        $evidence.effective_routes = @(
            foreach ($probe in $manifest.probes.PSObject.Properties) {
                $table = Invoke-LabAzJson -Arguments @('network', 'nic', 'show-effective-route-table', '--ids', $probe.Value.nic_id, '--subscription', $manifest.subscription_id)
                $inspection = $manifest.inspection.($probe.Value.region)
                if ($probe.Value.region -ne 'onprem' -or $null -ne $inspection) {
                    Assert-LabInspectionRoutes -ProbeName $probe.Name -Routes @($table.value) -Inspection $inspection
                }
                [pscustomobject]@{ probe = $probe.Name; routes = $table.value }
            }
        )
        $evidence.effective_inspection_routes_passed = $true
    }

    if ($Scenario -ne 'baseline') {
        $evidence.routes = @(Get-LabRouteEvidence)
        $evidence.route_gate_passed = $true
    }
    $evidence.connections_after = @(Get-LabConnections)
    Assert-LabScenario -Connections $evidence.connections_after -Scenario $Scenario
    $evidence.completed_successfully = $true
} finally {
    foreach ($job in $jobs) {
        if ($job.State -eq 'Running') { Stop-Job -Job $job }
        Remove-Job -Job $job -Force
    }
    $evidence.completed_utc = [datetime]::UtcNow.ToString('o')
    $evidence | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $evidencePath -Encoding UTF8
    Write-Output "Validation evidence: $evidencePath"
}

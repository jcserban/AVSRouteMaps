function Get-LabPrefixRange {
    param([Parameter(Mandatory = $true)][string]$Prefix)

    $parts = $Prefix.Split('/')
    $address = $null
    $length = 0
    if ($parts.Count -ne 2 -or
        -not [Net.IPAddress]::TryParse($parts[0], [ref]$address) -or
        $address.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork -or
        -not [int]::TryParse($parts[1], [ref]$length) -or $length -lt 0 -or $length -gt 32) {
        throw "Invalid IPv4 route prefix: $Prefix"
    }

    $bytes = $address.GetAddressBytes()
    $number = [double]$bytes[0] * 16777216 + [double]$bytes[1] * 65536 + [double]$bytes[2] * 256 + $bytes[3]
    $size = [Math]::Pow(2, 32 - $length)
    $start = [Math]::Floor($number / $size) * $size
    [pscustomobject]@{ start = $start; end = $start + $size - 1; length = $length }
}

function Get-LabLearnedPrefixes {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][object]$Response)

    if ($Response -is [array]) {
        $routes = @($Response)
    } elseif ($null -ne $Response -and $null -ne $Response.PSObject.Properties['value'] -and $null -ne $Response.value) {
        $routes = @($Response.value)
    } else {
        throw 'Unrecognized learned-route response; expected an array or a value array.'
    }

    @(
        foreach ($route in $routes) {
            if ($null -eq $route -or [string]::IsNullOrWhiteSpace($route.network)) {
                throw 'A learned route has no network prefix.'
            }
            $null = Get-LabPrefixRange -Prefix $route.network
            [string]$route.network
        }
    ) | Sort-Object -Unique
}

function Assert-LabSummaries {
    param(
        [AllowEmptyCollection()][string[]]$Prefixes,
        [Parameter(Mandatory = $true)][string[]]$Summaries,
        [Parameter(Mandatory = $true)][string[]]$Spokes,
        [switch]$ExpectWithdrawn
    )

    $missing = @($Summaries | Where-Object { $_ -notin $Prefixes })
    $present = @($Summaries | Where-Object { $_ -in $Prefixes })
    if (-not $ExpectWithdrawn -and $missing.Count -gt 0) {
        throw "Missing regional summaries: $($missing -join ', ')"
    }
    if ($ExpectWithdrawn -and $present.Count -gt 0) {
        throw "Negative control still learns regional summaries: $($present -join ', ')"
    }

    foreach ($prefix in $Prefixes) {
        $route = Get-LabPrefixRange -Prefix $prefix
        foreach ($spokePrefix in $Spokes) {
            $spoke = Get-LabPrefixRange -Prefix $spokePrefix
            if ($route.start -le $spoke.end -and $spoke.start -le $route.end) {
                $summary = @($Summaries | Where-Object {
                    $range = Get-LabPrefixRange -Prefix $_
                    $range.start -le $spoke.start -and $range.end -ge $spoke.end
                })
                if ($summary.Count -ne 1) {
                    throw "Spoke $spokePrefix must belong to exactly one expected summary."
                }
                if ($route.length -gt (Get-LabPrefixRange -Prefix $summary[0]).length) {
                    throw "Leaked spoke route or more-specific aggregate: $prefix"
                }
            }
        }
    }
}

function Assert-LabScenario {
    param(
        [Parameter(Mandatory = $true)][object[]]$Connections,
        [Parameter(Mandatory = $true)][string]$Scenario
    )

    $customers = @($Connections | Where-Object { $_.kind -eq 'customer' })
    if (@(Compare-Object @('a.0', 'a.1', 'b.0', 'b.1') @($customers | ForEach-Object { $_.key })).Count -ne 0) {
        throw 'Fault evidence must include exactly the four customer-facing connections.'
    }
    $allowed = @('baseline', 'restored', 'tunnel-a0-down', 'tunnel-a1-down', 'tunnel-b0-down', 'tunnel-b1-down',
        'circuit-a-down', 'circuit-b-down', 'site-a-down', 'site-b-down', 'both-circuits-down')
    if ($Scenario -notin $allowed) {
        throw "Unrecognized failure scenario: $Scenario"
    }
    if ($Scenario -like 'site-*-down' -and @($Connections | Where-Object { $_.kind -eq 'backbone' }).Count -ne 8) {
        throw 'Entire-site isolation requires evidence from all eight backbone connection resources.'
    }

    foreach ($connection in $Connections) {
        $down = $false
        if ($Scenario -eq 'both-circuits-down') {
            $down = $connection.kind -eq 'customer'
        } elseif ($Scenario -match '^tunnel-([ab])([01])-down$') {
            $down = $connection.kind -eq 'customer' -and $connection.key -eq "$($Matches[1]).$($Matches[2])"
        } elseif ($Scenario -match '^(circuit|site)-([ab])-down$') {
            $down = $connection.circuit -eq $Matches[2] -and ($Matches[1] -eq 'site' -or $connection.kind -eq 'customer')
        }
        $matchesState = if ($down) {
            $connection.status -in @('NotConnected', 'Connecting')
        } else {
            $connection.status -eq 'Connected'
        }
        if (-not $matchesState) {
            throw "Scenario $Scenario is not verified: $($connection.key) is $($connection.status); expected connected=$(-not $down)."
        }
    }
}

function Get-LabProbeTargets {
    param(
        [Parameter(Mandatory = $true)][string]$SourceKey,
        [Parameter(Mandatory = $true)][object]$Probes,
        [Parameter(Mandatory = $true)][string]$Scenario
    )

    $source = $Probes.PSObject.Properties[$SourceKey]
    if ($null -eq $source) {
        throw "Unknown source probe: $SourceKey"
    }
    foreach ($destination in $Probes.PSObject.Properties) {
        if ($destination.Name -eq $SourceKey) { continue }
        $isolated = $source.Value.region -eq 'onprem' -and $destination.Value.region -eq 'onprem'
        $hybrid = ($source.Value.region -eq 'onprem') -ne ($destination.Value.region -eq 'onprem')
        [ordered]@{
            key = $destination.Name; region = $destination.Value.region; private_ip = $destination.Value.private_ip
            expect_reachable = -not ($isolated -or ($Scenario -eq 'both-circuits-down' -and $hybrid))
        }
    }
}

function Assert-LabInspectionRoutes {
    param(
        [Parameter(Mandatory = $true)][string]$ProbeName,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][object[]]$Routes,
        [Parameter(Mandatory = $true)][object]$Inspection
    )

    if ([string]::IsNullOrWhiteSpace($Inspection.firewall_ip) -or
        $null -eq $Inspection.remote_prefixes -or @($Inspection.remote_prefixes).Count -eq 0) {
        throw "Probe $ProbeName has incomplete inspection configuration."
    }
    foreach ($prefix in $Inspection.remote_prefixes) {
        $matching = @($Routes | Where-Object {
            $_.state -eq 'Active' -and $_.source -eq 'User' -and $_.nextHopType -eq 'VirtualAppliance' -and
            $prefix -in @($_.addressPrefix) -and $Inspection.firewall_ip -in @($_.nextHopIpAddress)
        })
        if ($matching.Count -eq 0) { throw "Probe $ProbeName has no active inspection UDR for $prefix." }
    }
}

function Invoke-LabAzJson {
    param([Parameter(Mandatory = $true)][string[]]$Arguments)

    $text = & az @Arguments --only-show-errors --output json
    if ($LASTEXITCODE -ne 0) {
        throw "Azure CLI failed for command '$($Arguments[0]) $($Arguments[1])' (exit $LASTEXITCODE)."
    }
    if ([string]::IsNullOrWhiteSpace(($text -join "`n"))) {
        throw 'Azure CLI returned no JSON evidence.'
    }
    $result = $text -join "`n" | ConvertFrom-Json
    return ,$result
}

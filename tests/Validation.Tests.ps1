$scripts = Join-Path (Split-Path $PSScriptRoot -Parent) 'scripts'
. (Join-Path $scripts 'LabValidation.ps1')
. (Join-Path $scripts 'Invoke-PrivateProbe.ps1')

Describe 'Route Server downstream summary gate' {
    $summaries = @('10.36.0.0/16', '10.37.0.0/16')
    $spokes = @('10.36.20.0/24', '10.37.20.0/24')

    It 'accepts duplicate summary paths and unrelated hub routes' {
        { Assert-LabSummaries -Prefixes @('10.36.0.0/16', '10.36.0.0/16', '10.37.0.0/16', '10.36.0.0/22') -Summaries $summaries -Spokes $spokes } | Should Not Throw
    }

    It 'rejects a missing regional summary' {
        { Assert-LabSummaries -Prefixes @('10.36.0.0/16') -Summaries $summaries -Spokes $spokes } | Should Throw
    }

    It 'rejects a leaked spoke even when both summaries exist' {
        { Assert-LabSummaries -Prefixes @('10.36.0.0/16', '10.37.0.0/16', '10.36.20.0/24') -Summaries $summaries -Spokes $spokes } | Should Throw
    }

    It 'also rejects leaked more-specific and intermediate spoke aggregates' {
        foreach ($leak in @('10.36.20.128/25', '10.36.16.0/20')) {
            { Assert-LabSummaries -Prefixes @('10.36.0.0/16', '10.37.0.0/16', $leak) -Summaries $summaries -Spokes $spokes } | Should Throw
        }
    }

    It 'does not treat an unrecognized learned-route response as success' {
        { Get-LabLearnedPrefixes -Response ([pscustomobject]@{ unexpected = @() }) } | Should Throw
    }

    It 'handles array and value-array learned-route results' {
        @(Get-LabLearnedPrefixes -Response @([pscustomobject]@{ network = '10.36.0.0/16' }))[0] | Should Be '10.36.0.0/16'
        @(Get-LabLearnedPrefixes -Response ([pscustomobject]@{ value = @() })).Count | Should Be 0
    }

    It 'requires both summaries and specifics to be withdrawn for the negative control' {
        { Assert-LabSummaries -Prefixes @('10.100.0.0/22') -Summaries $summaries -Spokes $spokes -ExpectWithdrawn } | Should Not Throw
        { Assert-LabSummaries -Prefixes @('10.36.0.0/16') -Summaries $summaries -Spokes $spokes -ExpectWithdrawn } | Should Throw
    }
}

Describe 'Direct VPN route evidence' {
    $tokens = $null
    $parseErrors = $null
    $validationAst = [System.Management.Automation.Language.Parser]::ParseFile(
        (Join-Path $scripts 'Test-Lab.ps1'), [ref]$tokens, [ref]$parseErrors)
    $routeFunction = $validationAst.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-LabRouteEvidence'
    }, $true)
    . ([scriptblock]::Create($routeFunction.Extent.Text))

    BeforeEach {
        $script:Scenario = 'baseline'
        $script:leakSpoke = $false
        $script:omitOnpremPrefix = $false
        $script:manifest = [pscustomobject]@{
            subscription_id = 'test-subscription'
            onprem_bgp_peer_ip = '10.100.0.132'
            expected_summaries = @('10.36.0.0/16', '10.37.0.0/16')
            spoke_prefixes = @('10.36.20.0/24', '10.37.20.0/24')
            onprem_spoke_prefixes = @('10.100.20.0/24', '10.150.0.0/16')
            learned_route_gateways = [pscustomobject]@{
                onprem = [pscustomobject]@{ name = 'onprem'; resource_group_name = 'onprem-rg' }
                eastus2 = [pscustomobject]@{ name = 'eastus2'; resource_group_name = 'regional-rg'; summary = '10.36.0.0/16' }
                centralus = [pscustomobject]@{ name = 'centralus'; resource_group_name = 'regional-rg'; summary = '10.37.0.0/16' }
            }
        }
        Mock Invoke-LabAzJson {
            param($Arguments)
            $gatewayName = $Arguments[[array]::IndexOf($Arguments, '--name') + 1]
            $prefixes = @(
                if ($gatewayName -eq 'onprem') {
                    foreach ($region in @('eastus2', 'centralus')) {
                        if (-not (Test-LabRegionLinkDown -Region $region -Scenario $script:Scenario)) {
                            $script:manifest.learned_route_gateways.$region.summary
                        }
                    }
                    if ($script:leakSpoke) { '10.36.20.0/24' }
                } elseif ($Arguments[2] -eq 'list-advertised-routes') {
                    $script:manifest.learned_route_gateways.$gatewayName.summary
                } elseif (-not (Test-LabRegionLinkDown -Region $gatewayName -Scenario $script:Scenario)) {
                    '10.100.20.0/24'
                    if (-not $script:omitOnpremPrefix) { '10.150.0.0/16' }
                }
            )
            [pscustomobject]@{ value = @($prefixes | ForEach-Object { [pscustomobject]@{ network = $_ } }) }
        }
    }

    It 'checks both on-premises summaries and each regional advertisement in baseline' {
        @(Get-LabRouteEvidence).Count | Should Be 5
        Assert-MockCalled Invoke-LabAzJson -Times 5 -Exactly -Scope It
    }

    It 'accepts withdrawal of only the disconnected region' {
        foreach ($region in @('eastus2', 'centralus')) {
            $script:Scenario = "$region-link-down"
            @(Get-LabRouteEvidence).Count | Should Be 4
        }
    }

    It 'accepts full hybrid withdrawal without querying disconnected advertisements' {
        $script:Scenario = 'both-links-down'
        @(Get-LabRouteEvidence).Count | Should Be 3
        Assert-MockCalled Invoke-LabAzJson -Times 3 -Exactly -Scope It
    }

    It 'rejects spoke leakage at on-premises' {
        $script:leakSpoke = $true
        { Get-LabRouteEvidence } | Should Throw 'Leaked spoke route'
    }

    It 'requires both on-premises spoke routes at connected regional gateways' {
        $script:omitOnpremPrefix = $true
        { Get-LabRouteEvidence } | Should Throw 'unexpected on-premises route state'
    }
}

Describe 'Fault verification' {
    It 'accepts baseline and a verified regional-link outage' {
        $connections = @(
            foreach ($region in @('eastus2', 'centralus')) {
                foreach ($direction in @('onprem', 'region')) {
                    [pscustomobject]@{ key = "$direction-$region"; region = $region; status = 'Connected' }
                }
            }
        )
        { Assert-LabScenario -Connections $connections -Scenario 'baseline' } | Should Not Throw
        $connections | Where-Object { $_.region -eq 'eastus2' } | ForEach-Object { $_.status = 'NotConnected' }
        { Assert-LabScenario -Connections $connections -Scenario 'eastus2-link-down' } | Should Not Throw
        $connections | ForEach-Object { $_.status = 'NotConnected' }
        { Assert-LabScenario -Connections $connections -Scenario 'both-links-down' } | Should Not Throw
    }

    It 'rejects an outage claim while either end is still connected' {
        $connections = @(
            [pscustomobject]@{ key = 'onprem-eastus2'; region = 'eastus2'; status = 'NotConnected' },
            [pscustomobject]@{ key = 'region-eastus2'; region = 'eastus2'; status = 'Connected' },
            [pscustomobject]@{ key = 'onprem-centralus'; region = 'centralus'; status = 'Connected' },
            [pscustomobject]@{ key = 'region-centralus'; region = 'centralus'; status = 'Connected' }
        )
        { Assert-LabScenario -Connections $connections -Scenario 'eastus2-link-down' } | Should Throw
    }

    It 'rejects missing reciprocal connection evidence' {
        $connections = @(
            [pscustomobject]@{ key = 'onprem-eastus2'; region = 'eastus2'; status = 'Connected' },
            [pscustomobject]@{ key = 'onprem-centralus'; region = 'centralus'; status = 'Connected' }
        )
        { Assert-LabScenario -Connections $connections -Scenario 'baseline' } | Should Throw
    }
}

Describe 'Private data-plane evidence' {
    It 'rejects the wrong endpoint identity rather than counting HTTP 200 as success' {
        $observation = Test-LabProbeReply -ExpectedId 'eastus2-spoke_1' -ExpectedRegion 'eastus2' -Body '{"probe_id":"centralus-spoke_1","region":"centralus"}'
        $observation.reachable | Should Be $false
        $observation.network_failure | Should Be $false
    }

    It 'accepts the expected Windows endpoint identity' {
        $observation = Test-LabProbeReply -ExpectedId 'eastus2-spoke_1' -ExpectedRegion 'eastus2' -Body '{"probe_id":"eastus2-spoke_1","region":"eastus2"}'
        $observation.reachable | Should Be $true
    }

    It 'rejects arrays instead of accepting any matching identity in the body' {
        $observation = Test-LabProbeReply -ExpectedId 'eastus2-spoke_1' -ExpectedRegion 'eastus2' -Body '[{"probe_id":"eastus2-spoke_1","region":"eastus2"},{"probe_id":"wrong","region":"eastus2"}]'
        $observation.reachable | Should Be $false
    }

    It 'records an HTTP connection exception as network failure' {
        Add-Type -AssemblyName System.Net.Http
        $completion = New-Object 'System.Threading.Tasks.TaskCompletionSource[System.Net.Http.HttpResponseMessage]'
        $completion.SetException((New-Object System.Net.Http.HttpRequestException('Connection refused.')))
        $client = [pscustomobject]@{ completion = $completion }
        $client | Add-Member -MemberType ScriptMethod -Name GetAsync -Value { param($uri) $this.completion.Task }
        $observations = @(Invoke-LabEndpointRound -Client $client -Targets @([pscustomobject]@{ key = 'onprem'; region = 'onprem'; private_ip = '10.100.20.10' }))
        $observations.Count | Should Be 1
        $observations[0].network_failure | Should Be $true
        $observations[0].reachable | Should Be $false
    }

    It 'resets consecutive successes after an intermittent failure' {
        $state = @{ consecutive = 12; first_success_utc = [datetime]::UtcNow }
        Update-LabProbeStreak -State $state -Successful $false -ObservedAt ([datetime]::UtcNow)
        $state.consecutive | Should Be 0
        ($null -eq $state.first_success_utc) | Should Be $true
    }

    It 'requires the first success of the stable window to meet the 300 second limit' {
        $origin = [datetime]::Parse('2026-01-01T00:00:00Z').ToUniversalTime()
        $state = @{ consecutive = 29; first_success_utc = $origin.AddSeconds(301) }
        Test-LabProbeThreshold -State $state -Origin $origin -RequiredSamples 30 -LimitSeconds 300 | Should Be $false
        $state.consecutive = 30
        Test-LabProbeThreshold -State $state -Origin $origin -RequiredSamples 30 -LimitSeconds 300 | Should Be $false
        $state.first_success_utc = $origin.AddSeconds(300)
        $state.consecutive = 29
        Test-LabProbeThreshold -State $state -Origin $origin -RequiredSamples 30 -LimitSeconds 300 | Should Be $false
        $state.consecutive = 30
        Test-LabProbeThreshold -State $state -Origin $origin -RequiredSamples 30 -LimitSeconds 300 | Should Be $true
    }
}

Describe 'Isolated on-premises probe targets' {
    $probes = [pscustomobject]@{
        onprem = [pscustomobject]@{ region = 'onprem'; private_ip = '10.100.20.10' }
        'onprem-spoke_2' = [pscustomobject]@{ region = 'onprem'; private_ip = '10.150.0.10' }
        'eastus2-spoke_1' = [pscustomobject]@{ region = 'eastus2'; private_ip = '10.36.20.10' }
        'centralus-spoke_1' = [pscustomobject]@{ region = 'centralus'; private_ip = '10.37.20.10' }
    }

    It 'expects isolation between on-premises spokes while retaining Azure reachability' {
        foreach ($source in @('onprem', 'onprem-spoke_2')) {
            $targets = @(Get-LabProbeTargets -SourceKey $source -Probes $probes -Scenario 'baseline')
            @($targets | Where-Object { $_.key -eq $source }).Count | Should Be 0
            @($targets | Where-Object { $_.region -eq 'onprem' }).Count | Should Be 1
            ($targets | Where-Object { $_.region -eq 'onprem' }).expect_reachable | Should Be $false
            @($targets | Where-Object { $_.region -ne 'onprem' -and -not $_.expect_reachable }).Count | Should Be 0
        }
    }

    It 'allows Azure probes to target both on-premises VMs in the baseline' {
        $targets = @(Get-LabProbeTargets -SourceKey 'eastus2-spoke_1' -Probes $probes -Scenario 'baseline')
        @($targets | Where-Object { $_.region -eq 'onprem' }).Count | Should Be 2
        @($targets | Where-Object { -not $_.expect_reachable }).Count | Should Be 0
        ($targets | Where-Object { $_.key -eq 'onprem-spoke_2' }).private_ip | Should Be '10.150.0.10'
    }

    It 'preserves isolation and the hybrid negative control when both links are down' {
        $onpremTargets = @(Get-LabProbeTargets -SourceKey 'onprem-spoke_2' -Probes $probes -Scenario 'both-links-down')
        @($onpremTargets | Where-Object { $_.expect_reachable }).Count | Should Be 0
        $azureTargets = @(Get-LabProbeTargets -SourceKey 'eastus2-spoke_1' -Probes $probes -Scenario 'both-links-down')
        @($azureTargets | Where-Object { $_.region -eq 'onprem' -and $_.expect_reachable }).Count | Should Be 0
        ($azureTargets | Where-Object { $_.region -eq 'centralus' }).expect_reachable | Should Be $true
    }

    It 'isolates only the affected regional hybrid traffic during a single-link outage' {
        foreach ($region in @('eastus2', 'centralus')) {
            $targets = @(Get-LabProbeTargets -SourceKey 'onprem' -Probes $probes -Scenario "$region-link-down")
            ($targets | Where-Object { $_.region -eq $region }).expect_reachable | Should Be $false
            @($targets | Where-Object { $_.region -notin @('onprem', $region) -and $_.expect_reachable }).Count | Should Be 1
            $reverseTargets = @(Get-LabProbeTargets -SourceKey "$region-spoke_1" -Probes $probes -Scenario "$region-link-down")
            @($reverseTargets | Where-Object { $_.region -eq 'onprem' -and $_.expect_reachable }).Count | Should Be 0
            @($reverseTargets | Where-Object { $_.region -ne 'onprem' -and $_.expect_reachable }).Count | Should Be 1
        }
    }
}

Describe 'On-premises firewall inspection routes' {
    $inspection = [pscustomobject]@{
        firewall_ip = '10.100.0.68'
        remote_prefixes = @('10.36.0.0/16', '10.36.20.0/24', '10.37.0.0/16')
    }

    It 'requires active UDRs to the on-premises firewall for every configured Azure prefix' {
        $routes = @(
            foreach ($prefix in $inspection.remote_prefixes) {
                [pscustomobject]@{
                    state = 'Active'; source = 'User'; nextHopType = 'VirtualAppliance'
                    addressPrefix = @($prefix); nextHopIpAddress = @('10.100.0.68')
                }
            }
        )
        { Assert-LabInspectionRoutes -ProbeName 'onprem' -Routes $routes -Inspection $inspection } | Should Not Throw
        $summaryOnly = @($routes | Where-Object { '10.36.20.0/24' -notin $_.addressPrefix })
        { Assert-LabInspectionRoutes -ProbeName 'onprem' -Routes $summaryOnly -Inspection $inspection } | Should Throw
    }

    It 'rejects inactive routes or routes through a different firewall' {
        $singlePrefix = [pscustomobject]@{ firewall_ip = '10.100.0.68'; remote_prefixes = @('10.36.0.0/16') }
        foreach ($route in @(
            [pscustomobject]@{ state = 'Invalid'; source = 'User'; nextHopType = 'VirtualAppliance'; addressPrefix = @('10.36.0.0/16'); nextHopIpAddress = @('10.100.0.68') },
            [pscustomobject]@{ state = 'Active'; source = 'User'; nextHopType = 'VirtualAppliance'; addressPrefix = @('10.36.0.0/16'); nextHopIpAddress = @('10.36.0.68') }
        )) {
            { Assert-LabInspectionRoutes -ProbeName 'onprem' -Routes @($route) -Inspection $singlePrefix } | Should Throw
        }
    }

    It 'rejects incomplete inspection configuration rather than skipping validation' {
        { Assert-LabInspectionRoutes -ProbeName 'onprem' -Routes @() -Inspection ([pscustomobject]@{}) } | Should Throw
        { Assert-LabInspectionRoutes -ProbeName 'onprem' -Routes @() -Inspection ([pscustomobject]@{ firewall_ip = '10.100.0.68' }) } | Should Throw
    }
}

Describe 'Secure Terraform planning' {
    function terraform {
        param([string]$Command)
        throw 'Terraform must be mocked for secure planning tests.'
    }

    BeforeEach {
        $script:originalPassword = $env:TF_VAR_validation_admin_password
        $script:originalExitCode = $global:LASTEXITCODE
        $script:originalLocation = (Get-Location).Path
        $env:TF_VAR_validation_admin_password = $null

        Mock Read-Host {
            ConvertTo-SecureString 'Test-Only-Not-A-Real-Credential-42!' -AsPlainText -Force
        }
        Mock terraform {
            param($Command)
            $Command | Should Be 'plan'
            $env:TF_VAR_validation_admin_password | Should Be 'Test-Only-Not-A-Real-Credential-42!'
            (Get-Location).Path | Should Be (Split-Path $scripts -Parent)
            $global:LASTEXITCODE = 0
        }
    }

    AfterEach {
        $env:TF_VAR_validation_admin_password = $script:originalPassword
        $global:LASTEXITCODE = $script:originalExitCode
        Set-Location $script:originalLocation
    }

    It 'prompts securely, passes the password to Terraform, and cleans up without printing it' {
        Push-Location $TestDrive
        $callerLocation = (Get-Location).Path
        try {
            $output = & (Join-Path $scripts 'New-LabPlan.ps1') *>&1 | Out-String
            $output | Should Not Match 'Test-Only-Not-A-Real-Credential-42!'
            Assert-MockCalled Read-Host -Times 1 -Exactly -Scope It -ParameterFilter { $AsSecureString }
            Assert-MockCalled terraform -Times 1 -Exactly -Scope It
            [string]::IsNullOrEmpty($env:TF_VAR_validation_admin_password) | Should Be $true
            (Get-Location).Path | Should Be $callerLocation
        }
        finally {
            Pop-Location
        }
    }

    It 'preserves an existing environment password without prompting' {
        $env:TF_VAR_validation_admin_password = 'Existing-Test-Only-Credential-42!'
        Mock terraform {
            $env:TF_VAR_validation_admin_password | Should Be 'Existing-Test-Only-Credential-42!'
            $global:LASTEXITCODE = 0
        }

        & (Join-Path $scripts 'New-LabPlan.ps1')

        Assert-MockCalled Read-Host -Times 0 -Exactly -Scope It
        $env:TF_VAR_validation_admin_password | Should Be 'Existing-Test-Only-Credential-42!'
    }

    It 'clears the prompted password and restores the caller location when planning fails' {
        Mock terraform { $global:LASTEXITCODE = 1 }
        Push-Location $TestDrive
        $callerLocation = (Get-Location).Path
        try {
            { & (Join-Path $scripts 'New-LabPlan.ps1') } | Should Throw 'Terraform plan failed'
            [string]::IsNullOrEmpty($env:TF_VAR_validation_admin_password) | Should Be $true
            (Get-Location).Path | Should Be $callerLocation
        }
        finally {
            Pop-Location
        }
    }

    It 'does not run Terraform when password entry is cancelled' {
        Mock Read-Host { throw 'Password entry cancelled.' }

        { & (Join-Path $scripts 'New-LabPlan.ps1') } | Should Throw 'Password entry cancelled.'

        Assert-MockCalled terraform -Times 0 -Exactly -Scope It
        [string]::IsNullOrEmpty($env:TF_VAR_validation_admin_password) | Should Be $true
        (Get-Location).Path | Should Be $script:originalLocation
    }
}

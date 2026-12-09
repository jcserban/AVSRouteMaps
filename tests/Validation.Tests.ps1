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

Describe 'Fault verification' {
    It 'accepts a verified single-tunnel outage and a separately verified entire-site outage' {
        $connections = @(
            foreach ($site in @('a', 'b')) {
                foreach ($endpoint in @('0', '1')) {
                    [pscustomobject]@{ key = "$site.$endpoint"; circuit = $site; kind = 'customer'; status = 'Connected' }
                }
                foreach ($region in @('eastus2', 'centralus')) {
                    foreach ($direction in @('circuit', 'region')) {
                        [pscustomobject]@{ key = "$direction-$site.$region"; circuit = $site; kind = 'backbone'; status = 'Connected' }
                    }
                }
            }
        )
        ($connections | Where-Object { $_.key -eq 'a.0' }).status = 'NotConnected'
        { Assert-LabScenario -Connections $connections -Scenario 'tunnel-a0-down' } | Should Not Throw
        $connections | Where-Object { $_.circuit -eq 'a' } | ForEach-Object { $_.status = 'NotConnected' }
        { Assert-LabScenario -Connections $connections -Scenario 'site-a-down' } | Should Not Throw
    }

    It 'rejects a circuit-down claim while one of its tunnels is still connected' {
        $connections = @(
            [pscustomobject]@{ key = 'a.0'; circuit = 'a'; kind = 'customer'; status = 'NotConnected' },
            [pscustomobject]@{ key = 'a.1'; circuit = 'a'; kind = 'customer'; status = 'Connected' },
            [pscustomobject]@{ key = 'b.0'; circuit = 'b'; kind = 'customer'; status = 'Connected' },
            [pscustomobject]@{ key = 'b.1'; circuit = 'b'; kind = 'customer'; status = 'Connected' }
        )
        { Assert-LabScenario -Connections $connections -Scenario 'circuit-a-down' } | Should Throw
    }

    It 'does not equate loss of customer tunnels with entire transit-site isolation' {
        $connections = @(
            [pscustomobject]@{ key = 'a.0'; circuit = 'a'; kind = 'customer'; status = 'NotConnected' },
            [pscustomobject]@{ key = 'a.1'; circuit = 'a'; kind = 'customer'; status = 'NotConnected' },
            [pscustomobject]@{ key = 'b.0'; circuit = 'b'; kind = 'customer'; status = 'Connected' },
            [pscustomobject]@{ key = 'b.1'; circuit = 'b'; kind = 'customer'; status = 'Connected' },
            [pscustomobject]@{ key = 'circuit-a.eastus2'; circuit = 'a'; kind = 'backbone'; status = 'Connected' }
        )
        { Assert-LabScenario -Connections $connections -Scenario 'site-a-down' } | Should Throw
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

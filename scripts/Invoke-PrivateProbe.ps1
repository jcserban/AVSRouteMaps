param([string]$ConfigurationBase64)

function Test-LabProbeReply {
    param(
        [Parameter(Mandatory = $true)][string]$ExpectedId,
        [Parameter(Mandatory = $true)][string]$ExpectedRegion,
        [Parameter(Mandatory = $true)][string]$Body
    )

    $reply = $Body | ConvertFrom-Json -ErrorAction Stop
    $matchesIdentity = $reply -is [pscustomobject] -and
        $reply.probe_id -is [string] -and $reply.region -is [string] -and
        $reply.probe_id -ceq $ExpectedId -and $reply.region -ceq $ExpectedRegion
    [pscustomobject]@{
        reachable       = $matchesIdentity
        network_failure = $false
        error           = if ($matchesIdentity) { $null } else { 'Unexpected endpoint identity.' }
    }
}

function Update-LabProbeStreak {
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [Parameter(Mandatory = $true)][bool]$Successful,
        [Parameter(Mandatory = $true)][datetime]$ObservedAt
    )

    if ($Successful) {
        if ($State.consecutive -eq 0) {
            $State.first_success_utc = $ObservedAt
        }
        $State.consecutive++
    } else {
        $State.consecutive = 0
        $State.first_success_utc = $null
    }
}

function Test-LabProbeThreshold {
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [Parameter(Mandatory = $true)][datetime]$Origin,
        [int]$RequiredSamples = 30,
        [int]$LimitSeconds = 300
    )

    $State.consecutive -ge $RequiredSamples -and $null -ne $State.first_success_utc -and
        ($State.first_success_utc - $Origin).TotalSeconds -ge 0 -and
        ($State.first_success_utc - $Origin).TotalSeconds -le $LimitSeconds
}

function Invoke-LabEndpointRound {
    param(
        [Parameter(Mandatory = $true)][object]$Client,
        [Parameter(Mandatory = $true)][object[]]$Targets
    )

    $requests = @(
        foreach ($target in $Targets) {
            [pscustomobject]@{
                target = $target
                task   = $Client.GetAsync("http://$($target.private_ip):8080/health.json")
            }
        }
    )
    foreach ($request in $requests) {
        $response = $null
        try {
            $response = $request.task.GetAwaiter().GetResult()
            if (-not $response.IsSuccessStatusCode) {
                $observation = [pscustomobject]@{
                    reachable = $false; network_failure = $false; error = "HTTP $([int]$response.StatusCode)"
                }
            } else {
                $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                $observation = Test-LabProbeReply -ExpectedId $request.target.key -ExpectedRegion $request.target.region -Body $body
            }
        } catch [System.Threading.Tasks.TaskCanceledException] {
            $observation = [pscustomobject]@{ reachable = $false; network_failure = $true; error = 'Private HTTP request timed out.' }
        } catch [System.Net.Http.HttpRequestException] {
            $observation = [pscustomobject]@{ reachable = $false; network_failure = $true; error = $_.Exception.Message }
        } finally {
            if ($null -ne $response) {
                $response.Dispose()
            }
        }
        [pscustomobject]@{
            key             = $request.target.key
            reachable       = $observation.reachable
            network_failure = $observation.network_failure
            error           = $observation.error
        }
    }
}

function Invoke-LabPrivateProbe {
    param([Parameter(Mandatory = $true)][object]$Configuration)

    Add-Type -AssemblyName System.Net.Http
    $origin = [datetime]::Parse($Configuration.origin_utc).ToUniversalTime()
    $deadline = $origin.AddSeconds(330)
    if ($Configuration.targets.Count -eq 0 -or [datetime]::UtcNow -gt $deadline) {
        throw 'Probe configuration has no targets or its convergence window already expired.'
    }
    $state = @{}
    foreach ($target in $Configuration.targets) {
        $state[$target.key] = @{ consecutive = 0; first_success_utc = $null; last_error = $null; passed = $false }
    }

    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.UseProxy = $false
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromMilliseconds(800)
    try {
        do {
            $roundStart = [datetime]::UtcNow
            $observations = @(Invoke-LabEndpointRound -Client $client -Targets $Configuration.targets)
            foreach ($observation in $observations) {
                $target = @($Configuration.targets | Where-Object { $_.key -eq $observation.key })[0]
                $successful = if ($target.expect_reachable) { $observation.reachable } else { $observation.network_failure }
                $entry = $state[$observation.key]
                Update-LabProbeStreak -State $entry -Successful $successful -ObservedAt ([datetime]::UtcNow)
                $entry.last_error = $observation.error
                $entry.passed = Test-LabProbeThreshold -State $entry -Origin $origin
            }
            if (@($state.Values | Where-Object { -not $_.passed }).Count -eq 0) {
                break
            }
            $remaining = 1000 - ([datetime]::UtcNow - $roundStart).TotalMilliseconds
            if ($remaining -gt 0) {
                Start-Sleep -Milliseconds ([int][Math]::Ceiling($remaining))
            }
        } while ([datetime]::UtcNow -le $deadline)
    } finally {
        $client.Dispose()
        $handler.Dispose()
    }

    [pscustomobject]@{
        source = $Configuration.source
        passed = @($state.Values | Where-Object { -not $_.passed }).Count -eq 0
        targets = @(
            foreach ($target in $Configuration.targets) {
                $entry = $state[$target.key]
                [pscustomobject]@{
                    key                 = $target.key
                    expect_reachable    = $target.expect_reachable
                    passed              = $entry.passed
                    consecutive_samples = $entry.consecutive
                    first_success_utc   = if ($entry.first_success_utc) { $entry.first_success_utc.ToString('o') } else { $null }
                    last_error          = $entry.last_error
                }
            }
        )
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    $ErrorActionPreference = 'Stop'
    if ([string]::IsNullOrWhiteSpace($ConfigurationBase64)) {
        throw 'ConfigurationBase64 is required when executing the private probe.'
    }
    $configuration = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($ConfigurationBase64)) | ConvertFrom-Json
    $result = Invoke-LabPrivateProbe -Configuration $configuration
    'LAB_PROBE_RESULT:' + ($result | ConvertTo-Json -Depth 8 -Compress)
}

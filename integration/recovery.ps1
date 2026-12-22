param([switch] $SkipBuild)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

function Read-MoonForwardLine {
    param([Diagnostics.Process] $Process, [int] $Seconds)
    $read = $Process.StandardOutput.ReadLineAsync()
    if (!$read.Wait(1000 * $Seconds)) { throw "Sender output timed out after $Seconds seconds." }
    $read.GetAwaiter().GetResult()
}

function Wait-MoonForwardMarker {
    param([Diagnostics.Process] $Process, [string] $Expected, [int] $Seconds)
    $line = Read-MoonForwardLine $Process $Seconds
    if ($line -cne $Expected) {
        throw "Expected sender marker '$Expected', got '$line'."
    }
}

function Wait-MoonForwardRecords {
    param([string] $Receiver, [int] $Count)
    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    do {
        $recordIds = @(docker logs $Receiver 2>&1 | ForEach-Object {
            if ("$_" -match '^\[\d+\] moonforward\.recovery: .*"id"=>(\d+)\}\]$') {
                [int] $Matches[1]
            }
        })
        if ($recordIds.Count -ge $Count) { return $recordIds }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Expected $Count Fluent Bit records, received $($recordIds.Count)."
}

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$config = Join-Path $PSScriptRoot 'fluent-bit.conf'
$image = 'moonforward-smoke:local'
$prefix = "moonforward-recovery-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$receiver = "$prefix-receiver"
$sender = "$prefix-sender"
$network = "$prefix-network"
if (!$SkipBuild) { docker build -f (Join-Path $PSScriptRoot 'Dockerfile') -t $image $repo }
docker network create $network | Out-Null
$process = $null
$diagnostic = $null
try {
    docker run -d --name $receiver --network $network --network-alias forward-receiver --mount "type=bind,source=$config,target=/fluent-bit/etc/moonforward.conf,readonly" fluent/fluent-bit:4.2.3 -c /fluent-bit/etc/moonforward.conf | Out-Null
    Start-Sleep -Seconds 2
    $start = [Diagnostics.ProcessStartInfo]::new('docker')
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    foreach ($argument in @(
        'run', '--rm', '-i', '--name', $sender, '--network', $network,
        '--entrypoint', '/work/_build/native/debug/build/cmd/demo/demo.exe',
        $image, '--recovery', 'forward-receiver:24224'
    )) {
        $start.ArgumentList.Add($argument)
    }
    $process = [Diagnostics.Process]::Start($start)
    $diagnostic = $process.StandardError.ReadToEndAsync()
    Wait-MoonForwardMarker $process 'INITIAL_ACK' 15
    $initial = @(Wait-MoonForwardRecords $receiver 1)
    if ($initial.Count -ne 1 -or $initial[0] -ne 1) { throw "Unexpected initial IDs $initial" }

    docker stop --timeout 2 $receiver | Out-Null
    $process.StandardInput.WriteLine('outage')
    $process.StandardInput.Flush()
    Wait-MoonForwardMarker $process 'OUTAGE_RETRY' 15
    $recoveryClock = [Diagnostics.Stopwatch]::StartNew()
    docker start $receiver | Out-Null

    $json = Read-MoonForwardLine $process 45
    if (!$process.WaitForExit(5000) -or $process.ExitCode -ne 0) { throw 'Recovery sender failed' }
    $recoveryClock.Stop()
    $stats = $json | ConvertFrom-Json
    if ($stats.accepted -ne 3 -or $stats.acknowledged -ne 3 -or $stats.rejected -ne 1 -or
        [long]$stats.retries -lt 1 -or $stats.pending -ne 0 -or $stats.failed -ne 0 -or
        $stats.uncertain -ne 0 -or $stats.dropped -ne 0) {
        throw "Unexpected recovery statistics $json"
    }
    [void](Wait-MoonForwardRecords $receiver 3)
    docker stop --timeout 6 $receiver | Out-Null
    $ids = @(Wait-MoonForwardRecords $receiver 3)
    if (($ids -join ',') -ne '1,2,3') { throw "Unexpected receiver IDs $ids" }
    Write-Output "PASS restart recovery, received IDs 1,2,3 and rejected ID 4"
    Write-Output ("Restart to sender exit: {0} ms" -f $recoveryClock.ElapsedMilliseconds)
    Write-Output $json
} catch {
    if ($null -ne $diagnostic -and $diagnostic.IsCompletedSuccessfully -and $diagnostic.Result) {
        Write-Host $diagnostic.Result
    }
    throw
} finally {
    # The sender removes itself on exit. Cleanup may race with its exit.
    $PSNativeCommandUseErrorActionPreference = $false
    if ($null -ne $process) {
        if (!$process.HasExited) { docker rm -f $sender 2>$null | Out-Null }
        $process.Dispose()
    }
    docker rm -f $receiver 2>$null | Out-Null
    docker network rm $network 2>$null | Out-Null
}

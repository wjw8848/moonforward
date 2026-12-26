param(
    [ValidateSet('FluentBit', 'Fluentd', 'Both')]
    [string] $Receiver = 'FluentBit',
    [switch] $IncludeIPv6
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$image = 'moonforward-smoke:local'
$expected = @(
    'moonforward.message|1766000000.123456789|1|request complete'
    'moonforward.forward|1766000000.123456789|1|request complete'
    'moonforward.forward|1766000001.987654321|2|worker complete'
    'moonforward.packed|1766000000.123456789|1|request complete'
    'moonforward.packed|1766000001.987654321|2|worker complete'
)

function Get-MoonForwardDemoEvent {
    param([string] $Line)
    if ($Line -match '^\[\d+\] (moonforward\.(?:message|forward|packed)): \[\[(\d+\.\d+), \{\}\], \{"id"=>(\d+), "message"=>"([^"]+)"\}\]$') {
        "$($Matches[1])|$($Matches[2])|$($Matches[3])|$($Matches[4])"
    } elseif ($Line -match '^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\.(\d{9}) ([+-]\d{4}) (moonforward\.(?:message|forward|packed)): (\{.*\})$') {
        $seconds = [DateTimeOffset]::Parse("$($Matches[1]) $($Matches[3])", [CultureInfo]::InvariantCulture).ToUnixTimeSeconds()
        $record = $Matches[5] | ConvertFrom-Json
        "$($Matches[4])|$seconds.$($Matches[2])|$($record.id)|$($record.message)"
    }
}

function Wait-MoonForwardEventIds {
    param([string] $ReceiverName, [string] $Tag, [int] $Count)
    $deadline = [DateTime]::UtcNow.AddSeconds(12)
    do {
        $eventIds = @(docker logs $ReceiverName 2>&1 | ForEach-Object {
            if ("$_" -match ('^\[\d+\] ' + [regex]::Escape($Tag) + ': .*"id"=>(-?\d+)\}\]$')) {
                [long] $Matches[1]
            }
        })
        if ($eventIds.Count -ge $Count) { return $eventIds }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Expected $Count events for $Tag, received $($eventIds.Count)"
}

function Test-MoonForwardInterrupt {
    param([string] $Network, [string] $ReceiverName, [string] $Cli, [switch] $DrainTimeout)
    $scenario = if ($DrainTimeout) { 'interrupt-timeout' } else { 'interrupt' }
    $senderName = "$ReceiverName-$scenario"
    $tag = "moonforward.$scenario"
    $closeDeadline = if ($DrainTimeout) { '--close-timeout-ms=350' } else { '--close-timeout-ms=5000' }
    $paused = $false
    $start = [Diagnostics.ProcessStartInfo]::new('docker')
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    foreach ($argument in @(
        'run', '--rm', '--init', '-i', '--name', $senderName, '--network', $Network,
        '--entrypoint', $Cli, $image, '--batch-events=2', '--flush-ms=60000',
        $closeDeadline, 'forward-receiver:24224', $tag
    )) {
        $start.ArgumentList.Add($argument)
    }
    $process = [Diagnostics.Process]::Start($start)
    $stdout = $process.StandardOutput.ReadToEndAsync()
    $stderr = $process.StandardError.ReadToEndAsync()
    try {
        # Keep stdin open, so EOF cannot cause the final batch to be sent.
        $process.StandardInput.Write("{`"id`":201}`n{`"id`":202}`n{`"id`":203}`n")
        $process.StandardInput.Flush()
        $before = @(Wait-MoonForwardEventIds $ReceiverName $tag 2)
        if (($before -join ',') -ne '201,202') { throw "Expected a partial batch to remain queued, got $before" }

        if ($DrainTimeout) {
            docker pause $ReceiverName | Out-Null
            $paused = $true
        }
        docker kill --signal=SIGINT $senderName | Out-Null
        if (!$process.WaitForExit(12000)) { throw 'SIGINT did not stop the CLI within its drain deadline' }
        $output = $stdout.GetAwaiter().GetResult()
        $diagnostic = $stderr.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 130 -or $diagnostic -notmatch 'interrupted; draining accepted logs') {
            throw "Unexpected interrupt status $($process.ExitCode). Output: $output. Diagnostics: $diagnostic"
        }
        $stats = $output | ConvertFrom-Json
        if ($DrainTimeout) {
            if ($stats.accepted -ne 3 -or $stats.acknowledged -ne 2 -or $stats.pending -ne 1 -or
                $diagnostic -notmatch 'interrupted before draining finished') {
                throw "Unexpected drain timeout result $output $diagnostic"
            }
            Write-Output 'PASS SIGINT drain deadline reported one unfinished event'
            return
        }
        if ($stats.accepted -ne 3 -or $stats.acknowledged -ne 3 -or $stats.pending -ne 0) {
            throw "Unexpected interrupt statistics $output"
        }
        $after = @(Wait-MoonForwardEventIds $ReceiverName $tag 3)
        if (($after -join ',') -ne '201,202,203') { throw "Unexpected interrupt recipient IDs $after" }
        Write-Output 'PASS SIGINT drained the partial batch and exited with status 130'
    } finally {
        if ($paused) { docker unpause $ReceiverName | Out-Null }
        if (!$process.HasExited) {
            $PSNativeCommandUseErrorActionPreference = $false
            docker rm -f $senderName 2>$null | Out-Null
        }
        $process.Dispose()
    }
}

function Test-MoonForwardQueueOverflow {
    param([string] $Network, [string] $ReceiverName, [string] $Cli)
    foreach ($policy in @('reject', 'drop-oldest')) {
        $tag = "moonforward.queue.$policy"
        $result = & {
            $PSNativeCommandUseErrorActionPreference = $false
            $lines = '{"id":401}', '{"id":402}', '{"id":403}' |
                docker run -i --rm --network $Network --entrypoint $Cli $image "--backpressure=$policy" --queue-events=1 --flush-ms=60000 forward-receiver:24224 $tag 2>&1
            @{ status = $LASTEXITCODE; lines = $lines }
        }
        $json = $result.lines | Where-Object { "$_".StartsWith('{') } | Select-Object -First 1
        $stats = $json | ConvertFrom-Json
        $expected = if ($policy -eq 'reject') {
            @{ id = 401; accepted = 1; rejected = 2; dropped = 0 }
        } else {
            @{ id = 403; accepted = 3; rejected = 0; dropped = 2 }
        }
        if ($result.status -ne 1 -or $null -eq $stats -or $stats.acknowledged -ne 1 -or
            $stats.accepted -ne $expected.accepted -or $stats.rejected -ne $expected.rejected -or
            $stats.dropped -ne $expected.dropped -or $stats.pending -ne 0 -or
            ($result.lines -join ' ') -notmatch 'queue pressure:') {
            throw "Unexpected overflow result for $policy : $($result.status) $($result.lines)"
        }
        $ids = @(Wait-MoonForwardEventIds $ReceiverName $tag 1)
        if ($ids.Count -ne 1 -or $ids[0] -ne $expected.id) { throw "Unexpected IDs for $policy : $ids" }
        Write-Output "PASS CLI backpressure $policy delivered ID $($expected.id) and exited with status 1"
    }
}

function Test-MoonForwardFiles {
    param([string] $Network, [string] $ReceiverName, [string] $Cli)
    $script = @'
cli=$1
"$cli" --help | grep -q 'HOST:PORT'
test "$("$cli" --version)" = "moonforward $2"
"$cli" forward-receiver:24224 moonforward.file.empty /dev/null
# 64 MiB of valid JSONL under a 48 MiB cgroup limit, followed by an unterminated long line.
awk 'BEGIN { for(i=0;i<65536;i++) printf "{\"id\":%d,\"body\":\"%01024d\"}\n",i,0 }' >/tmp/bulk.jsonl
"$cli" forward-receiver:24224 bulk.stream /tmp/bulk.jsonl
awk 'BEGIN { printf "{\"id\":501,\"message\":\""; for (i=0;i<9000;i++) printf "x"; printf "\"}" }' >/tmp/long.jsonl
"$cli" forward-receiver:24224 moonforward.file.long /tmp/long.jsonl
printf '%s\r\n' '{"id":502}' '{invalid}' '{"id":503}' >/tmp/invalid.jsonl
if "$cli" forward-receiver:24224 moonforward.file.invalid /tmp/invalid.jsonl; then
    exit 1
else
    test "$?" -eq 2
fi
'@
    $manifest = Get-Content -LiteralPath (Join-Path $repo 'moon.mod') -Raw
    if ($manifest -notmatch '(?m)^version = "(\d+\.\d+\.\d+)"') { throw 'Missing module version' }
    $cliVersion = $Matches[1]
    $output = docker run --rm --memory=48m --network $Network --entrypoint sh $image -eu -c $script -- $Cli $cliVersion 2>&1
    $stats = @($output | Where-Object { "$_".StartsWith('{') } | ForEach-Object { "$_" | ConvertFrom-Json })
    if ($stats.Count -ne 4 -or $stats[0].accepted -ne 0 -or $stats[0].pending -ne 0 -or
        $stats[1].acknowledged -ne 65536 -or $stats[1].pending -ne 0 -or
        $stats[2].acknowledged -ne 1 -or $stats[3].acknowledged -ne 1 -or
        ($output -join ' ') -notmatch 'line 2:' -or $stats[3].pending -ne 0) {
        throw "Unexpected CLI file results: $output"
    }
    $ids = @(Wait-MoonForwardEventIds $ReceiverName 'moonforward.file.invalid' 1)
    if (($ids -join ',') -ne '502') { throw "Unexpected IDs from malformed input file: $ids" }
    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    do {
        $records = @(docker logs $ReceiverName 2>&1 | Where-Object {
            "$_" -match '^\[\d+\] moonforward\.file\.long: .*\{"id"=>501, "message"=>"x{9000}"\}\]$'
        })
        if ($records.Count -gt 0) { break }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($records.Count -ne 1) { throw 'Missing or truncated long record after EOF' }
    Write-Output 'PASS CLI file records spanning read blocks and drain before a malformed line'
}

function Test-MoonForwardReceiver {
    param([string] $Kind, [string] $ReceiverImage, [string] $Config, [string] $ContainerConfig, [string[]] $Arguments, [switch] $IPv6)
    $name = "moonforward-smoke-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $configPath = Join-Path $PSScriptRoot $Config
    $network = "$name-network"
    $started = $false
    if ($IPv6) {
        docker network create --ipv6 $network | Out-Null
    } else {
        docker network create $network | Out-Null
    }
    try {
        docker run --rm -d --name $name --network $network --network-alias forward-receiver --mount "type=bind,source=$configPath,target=$ContainerConfig,readonly" $ReceiverImage @Arguments | Out-Null
        $started = $true
        Start-Sleep -Seconds 3
        $target = 'forward-receiver:24224'
        if ($IPv6) {
            $literal = (docker inspect --format '{{range .NetworkSettings.Networks}}{{.GlobalIPv6Address}}{{end}}' $name).Trim()
            if (!$literal) { throw 'The receiver did not obtain an IPv6 address.' }
            $target = "[${literal}]:24224"
        }
        $demo = docker run --rm --network $network $image $target
        $demo
        if ($demo -notcontains "Received 3 matching ACKs covering 5 events from $target.") {
            throw "Missing demo ACK summary for $Kind ($demo)"
        }
        $deadline = [DateTime]::UtcNow.AddSeconds(10)
        do {
            $logs = docker logs $name 2>&1
            $events = @($logs | ForEach-Object { Get-MoonForwardDemoEvent "$_" })
            if ($events.Count -ge $expected.Count) { break }
            Start-Sleep -Milliseconds 200
        } while ([DateTime]::UtcNow -lt $deadline)
        if ($events.Count -ne $expected.Count -or (Compare-Object $expected $events -CaseSensitive)) {
            throw ("Unexpected $Kind events:" + [Environment]::NewLine + ($logs -join [Environment]::NewLine))
        }
        $events
        Write-Output "PASS $Kind verified five events and three matching ACKs"
        if ($Kind -in @('FluentBit', 'FluentBitIPv6')) {
            $cli = '/work/_build/native/debug/build/cmd/moonforward/moonforward.exe'
            $json = '{"id":101}', '{"id":102}' | docker run -i --rm --network $network --entrypoint $cli $image --batch-events=1 --batch-bytes=128 --queue-events=1 --queue-bytes=256 --flush-ms=0 --timeout-ms=2000 --retries=0 --close-timeout-ms=5000 $target moonforward.cli
            $stats = $json | ConvertFrom-Json
            if ($stats.accepted -ne 2 -or $stats.acknowledged -ne 2 -or $stats.pending -ne 0) {
                throw "Unexpected CLI delivery totals $json"
            }
            $deadline = [DateTime]::UtcNow.AddSeconds(10)
            do {
                $cliIds = @(docker logs $name 2>&1 | ForEach-Object {
                    if ("$_" -match '^\[\d+\] moonforward\.cli: .*"id"=>(\d+)\}\]$') {
                        [int] $Matches[1]
                    }
                })
                if ($cliIds.Count -ge 2) { break }
                Start-Sleep -Milliseconds 200
            } while ([DateTime]::UtcNow -lt $deadline)
            if (($cliIds -join ',') -ne '101,102') { throw "Unexpected CLI event IDs $cliIds" }
            Write-Output "PASS $Kind JSON Lines CLI $json"
            if ($IPv6) { return }

            $invalid = & {
                $PSNativeCommandUseErrorActionPreference = $false
                $lines = docker run --rm --network none --entrypoint $cli $image --batch-bytes=257 --queue-bytes=256 forward-receiver:24224 moonforward.invalid 2>&1
                @{ status = $LASTEXITCODE; detail = $lines -join [Environment]::NewLine }
            }
            if ($invalid.status -ne 2 -or $invalid.detail -notmatch '--batch-bytes must be at most --queue-bytes') {
                throw "Unexpected invalid CLI result $($invalid.status) $($invalid.detail)"
            }
            Write-Output 'PASS invalid CLI budgets fail with exit code 2'
            Test-MoonForwardInterrupt $network $name $cli
            Test-MoonForwardInterrupt $network $name $cli -DrainTimeout
            Test-MoonForwardQueueOverflow $network $name $cli
            $integerInput = @('{"id":-9223372036854775808}', '{"id":-32769}', '{"id":4294967295}', '{"id":9223372036854775807}')
            $integerStats = $integerInput | docker run -i --rm --network $network --entrypoint $cli $image forward-receiver:24224 moonforward.integer | ConvertFrom-Json
            $integerIds = @(Wait-MoonForwardEventIds $name 'moonforward.integer' 4)
            if ($integerStats.acknowledged -ne 4 -or
                ($integerIds -join ',') -ne '-9223372036854775808,-32769,4294967295,9223372036854775807') {
                throw "Integer values changed at the receiver: $integerIds"
            }
            Write-Output 'PASS signed 64-bit endpoints and compact integer values survived CLI delivery'
            Test-MoonForwardFiles $network $name $cli
        }
    } finally {
        try {
            if ($started) { docker stop $name | Out-Null }
        } finally {
            docker network rm $network | Out-Null
        }
    }
}

docker build -f (Join-Path $PSScriptRoot 'Dockerfile') -t $image $repo
if ($Receiver -in @('FluentBit', 'Both')) {
    Test-MoonForwardReceiver 'FluentBit' 'fluent/fluent-bit:4.2.3' 'fluent-bit.conf' '/fluent-bit/etc/moonforward.conf' @('-c', '/fluent-bit/etc/moonforward.conf')
}
if ($Receiver -in @('Fluentd', 'Both')) {
    Test-MoonForwardReceiver 'Fluentd' 'fluent/fluentd:v1.19-debian-1' 'fluentd.conf' '/fluentd/etc/fluent.conf' @()
}

if ($IncludeIPv6) {
    Test-MoonForwardReceiver 'FluentBitIPv6' 'fluent/fluent-bit:4.2.3' 'fluent-bit-ipv6.conf' '/fluent-bit/etc/moonforward.conf' @('-c', '/fluent-bit/etc/moonforward.conf') -IPv6
}

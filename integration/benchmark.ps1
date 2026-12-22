param([ValidateRange(1, 100000)][int] $Events = 10000)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$config = Join-Path $PSScriptRoot 'fluent-bit.conf'
$image = 'moonforward-smoke:local'
$receiver = "moonforward-bench-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
docker build -f (Join-Path $PSScriptRoot 'Dockerfile') -t $image $repo
docker run --rm -d --name $receiver --mount "type=bind,source=$config,target=/fluent-bit/etc/moonforward.conf,readonly" fluent/fluent-bit:4.2.3 -c /fluent-bit/etc/moonforward.conf | Out-Null
try {
    Start-Sleep -Seconds 2
    $inputLines = @(1..$Events | ForEach-Object { '{"id":' + $_ + ',"message":"benchmark"}' })
    foreach ($mode in @('message', 'packed')) {
        $tag = "moonforward.benchmark.$mode"
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $stats = $inputLines | docker run -i --rm --network "container:$receiver" --entrypoint /work/_build/native/debug/build/cmd/moonforward/moonforward.exe $image "--mode=$mode" 127.0.0.1:24224 $tag | ConvertFrom-Json
        $watch.Stop()
        if ($stats.accepted -ne $Events -or $stats.acknowledged -ne $Events -or $stats.pending -ne 0) {
            throw "Unexpected sender totals in $mode"
        }
        $deadline = [DateTime]::UtcNow.AddSeconds(15)
        do {
            $ids = @(docker logs $receiver 2>&1 | ForEach-Object {
                if ("$_" -match ('^\[\d+\] ' + [regex]::Escape($tag) + ': .*\{"id"=>(\d+), "message"=>"benchmark"\}\]$')) {
                    [int] $Matches[1]
                }
            })
            if ($ids.Count -ge $Events) { break }
            Start-Sleep -Milliseconds 250
        } while ([DateTime]::UtcNow -lt $deadline)
        $unique = [Collections.Generic.HashSet[int]]::new()
        foreach ($id in $ids) {
            if ($id -lt 1 -or $id -gt $Events -or !$unique.Add($id)) { throw "Unexpected ID $id in $mode" }
        }
        if ($unique.Count -ne $Events) { throw "Missing events in $mode. Received $($unique.Count) of $Events" }
        [ordered] @{
            mode = $mode
            seconds = [Math]::Round($watch.Elapsed.TotalSeconds, 3)
            events_per_second = [Math]::Round($Events / $watch.Elapsed.TotalSeconds)
            verified = $unique.Count
            retries = $stats.retries
        } | ConvertTo-Json -Compress
    }
} finally {
    docker stop $receiver | Out-Null
}

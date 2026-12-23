param(
    [ValidateRange(2, 3600)][int] $Rounds = 60,
    [ValidateRange(1, 10000)][int] $EventsPerRound = 1000,
    [ValidateRange(1, 60)][int] $PauseSeconds = 1,
    [switch] $SkipBuild
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$total = $Rounds * $EventsPerRound
if ($total -gt 1000000) { throw 'Choose no more than 1,000,000 events per run.' }
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$config = Join-Path $PSScriptRoot 'fluent-bit.conf'
$driver = Join-Path $PSScriptRoot 'soak-sender.sh'
$image = 'moonforward-smoke:local'
$receiver = "moonforward-soak-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$network = "$receiver-network"
if (!$SkipBuild) {
    docker build -f (Join-Path $PSScriptRoot 'Dockerfile') -t $image $repo
}
docker network create $network | Out-Null
try {
    docker run -d --name $receiver --network $network --network-alias forward-receiver --mount "type=bind,source=$config,target=/fluent-bit/etc/moonforward.conf,readonly" fluent/fluent-bit:4.2.3 -c /fluent-bit/etc/moonforward.conf | Out-Null
    Start-Sleep -Seconds 2
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $output = docker run --rm --network $network --mount "type=bind,source=$driver,target=/tmp/moonforward-soak.sh,readonly" --entrypoint sh $image /tmp/moonforward-soak.sh "$Rounds" "$EventsPerRound" "$PauseSeconds"
    $clock.Stop()
    $statsLine = $output | Where-Object { $_.StartsWith('STATS ') } | Select-Object -First 1
    $rssLine = $output | Where-Object { $_.StartsWith('RSS ') } | Select-Object -First 1
    if (!$statsLine -or !$rssLine) { throw "Missing sender statistics: $output" }
    $stats = $statsLine.Substring(6) | ConvertFrom-Json
    $rss = $rssLine.Substring(4) | ConvertFrom-Json
    if ($stats.accepted -ne $total -or $stats.acknowledged -ne $total -or $stats.pending -ne 0 -or
        $stats.failed -ne 0 -or $stats.uncertain -ne 0 -or $stats.dropped -ne 0 -or $stats.retries -ne 0) {
        throw "Unexpected delivery statistics: $statsLine"
    }

    # Stop to flush receiver output before matching the final set of event IDs.
    docker stop --timeout 8 $receiver | Out-Null
    $seen = [Collections.BitArray]::new($total)
    $count = 0
    docker logs $receiver 2>&1 | ForEach-Object {
        if ("$_" -match '^\[\d+\] moonforward\.soak: .*\{"id"=>(\d+), "message"=>"soak"\}\]$') {
            $id = [int] $Matches[1]
            if ($id -lt 1 -or $id -gt $total -or $seen[$id - 1]) {
                throw "Duplicate or unexpected event ID $id."
            }
            $seen[$id - 1] = $true
            $count++
        }
    }
    if ($count -ne $total) { throw "Fluent Bit received $count out of $total events." }
    [ordered]@{
        rounds = $Rounds
        eventsPerRound = $EventsPerRound
        seconds = [Math]::Round($clock.Elapsed.TotalSeconds, 2)
        confirmed = $count
        senderRssKiB = $rss
    } | ConvertTo-Json -Compress
} finally {
    $PSNativeCommandUseErrorActionPreference = $false
    docker rm -f $receiver 2>$null | Out-Null
    docker network rm $network 2>$null | Out-Null
}

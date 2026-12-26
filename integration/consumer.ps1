param([switch] $SkipBuild, [switch] $SourceOnly)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$config = Join-Path $PSScriptRoot 'fluent-bit.conf'
$example = Join-Path $repo 'examples/request-logging'
$readme = Join-Path $repo 'README.md'
$image = 'moonforward-smoke:local'
$receiver = "moonforward-consumer-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
if (!$SkipBuild) { docker build -f (Join-Path $PSScriptRoot 'Dockerfile') -t $image $repo }
try {
    docker run -d --name $receiver --mount "type=bind,source=$config,target=/fluent-bit/etc/moonforward.conf,readonly" fluent/fluent-bit:4.2.3 -c /fluent-bit/etc/moonforward.conf | Out-Null
    Start-Sleep -Seconds 2
    $script = @'
mode=$1
if [ "$mode" = registry ]; then moon update; fi
mkdir -p /tmp/consumer/request-logging
cp /example/moon.mod /example/moon.pkg /example/main.mbt /tmp/consumer/request-logging/
cd /tmp/consumer/request-logging

if [ "$mode" = local ]; then
    mkdir ../moonforward
    cp /work/moon.mod /work/moon.pkg /work/*.mbt ../moonforward/
    cp -R /work/tcp ../moonforward/
    printf '%s\n' 'members = ["request-logging", "moonforward"]' > ../moon.work
fi
moon fmt --check .
moon check --target native --deny-warn .
moon run --target native . -- 127.0.0.1:24224 "moonforward.consumer.$mode"

# Run the exact quick-start snippet in the same external module.
awk '/^```moonbit$/ { capture=1; next } /^```$/ && capture { exit } capture' /README.md > main.mbt
moon fmt --check .
moon check --target native --deny-warn .
moon run --target native .
'@
    $modes = @('local')
    if (!$SourceOnly) { $modes = @('registry', 'local') }
    foreach ($mode in $modes) {
        $output = docker run --rm --network "container:$receiver" --mount "type=bind,source=$example,target=/example,readonly" --mount "type=bind,source=$readme,target=/README.md,readonly" --entrypoint sh $image -eu -c $script -- $mode
        if ($output -notcontains 'Acknowledged 3/3 request logs') { throw "Failed example for $mode : $output" }
        if ($output -notcontains 'Acknowledged req-42') { throw "Failed README for $mode : $output" }
        Write-Output "PASS external MoonBit module via $mode : acknowledged 3/3 logs"
    }
    $scenarios = @'
version=$1
moon update
if [ "$2" = source ]; then
    export PATH="/tmp:$PATH"
    ln -s /work/_build/native/debug/build/cmd/moonforward/moonforward.exe /tmp/moonforward
else
    moon install "wjw8848/moonforward/cmd/moonforward@$version"
fi
test "$(moonforward --version)" = "moonforward $version"
cd /examples/batch-import
sh run.sh
sh ../ops-alerts/run.sh
cp -r /examples/moonlog /tmp/moonlog
cd /tmp/moonlog
moon run --target native . > /tmp/checkout.jsonl
moonforward 127.0.0.1:24224 moonforward.checkout /tmp/checkout.jsonl
awk 'BEGIN { for(i=1;i<=10000;i++) printf "{\"seq\":%d,\"source\":\"registry\"}\n",i }' >/tmp/events.jsonl
moonforward 127.0.0.1:24224 moonforward.registry /tmp/events.jsonl
'@
    $examples = Join-Path $repo 'examples'
    $module = Get-Content -LiteralPath (Join-Path $example 'moon.mod') -Raw
    if ($module -notmatch '"wjw8848/moonforward@(\d+\.\d+\.\d+)"') { throw 'Expected a pinned Mooncakes dependency' }
    $registryVersion = $Matches[1]
    $cliMode = if ($SourceOnly) { 'source' } else { 'registry' }
    $manifest = Get-Content -LiteralPath (Join-Path $repo 'moon.mod') -Raw
    if (!$manifest.Contains('version = "' + $registryVersion + '"')) { throw 'Consumer and module versions differ' }
    $library = "moon add wjw8848/moonforward@$registryVersion"
    if (!(Get-Content -LiteralPath $readme -Raw).Contains($library)) { throw 'Incorrect README library version' }
    foreach ($file in @('README.md', 'README.en.md', 'examples/moonlog/README.md')) {
        $page = Get-Content -LiteralPath (Join-Path $repo $file) -Raw
        if (!$page.Contains("moon install wjw8848/moonforward/cmd/moonforward@$registryVersion")) { throw "Incorrect CLI version in $file" }
    }
    $outputs = docker run --rm --network "container:$receiver" --mount "type=bind,source=$examples,target=/examples,readonly" --entrypoint sh $image -eu -c $scenarios -- $registryVersion $cliMode
    $totals = @($outputs | Where-Object { "$_".StartsWith('{') } | ForEach-Object { "$_" | ConvertFrom-Json })
    if ($totals.Count -ne 4 -or $totals[0].acknowledged -ne 2 -or $totals[1].acknowledged -ne 2 -or $totals[2].acknowledged -ne 1 -or $totals[3].acknowledged -ne 10000 -or @($totals | Where-Object { $_.pending -ne 0 }).Count) {
        throw "Unexpected scenario totals $outputs"
    }
    docker stop --timeout 8 $receiver | Out-Null
    $logs = @(docker logs $receiver 2>&1)
    $checkout = @($logs | Where-Object { "$_" -match '^\[\d+\] moonforward\.checkout: ' })
    if ($checkout.Count -ne 1 -or $checkout[0] -cnotmatch '"level"=>40, "time"=>1766000000123, "pid"=>0, "hostname"=>"", "elapsed_ms"=>1200, "msg"=>"slow payment"') {
        throw "Unexpected moonlog record: $checkout"
    }
    Write-Output 'PASS moonlog warning preserved level, timestamp, duration and message'
    $seq = 0
    foreach ($line in $logs) {
        if ("$line" -match '^\[\d+\] moonforward\.registry: ') {
            $seq++
            if ("$line" -notmatch '^\[\d+\] moonforward\.registry: \[\[(\d+)\.(\d{9}), \{\}\], \{"seq"=>(\d+), "source"=>"registry"\}\]$' -or
                [long]$Matches[1] -le 0 -or [int]$Matches[3] -ne $seq) {
                throw "Unexpected registry event $seq : $line"
            }
        }
    }
    if ($seq -ne 10000) { throw "Expected 10000 registry events, got $seq" }
    Write-Output "PASS $cliMode CLI delivered 10000 ordered records with timestamps and ACK"
    $scenariosReceived = @($logs | ForEach-Object {
        if ("$_" -match 'moonforward\.orders: .*"order"=>"(ord-\d+)".*"amount_cents"=>(\d+).*"sku"=>"(\w+)", "count"=>(\d+)') {
            "$($Matches[1])|$($Matches[2])|$($Matches[3])|$($Matches[4])"
        } elseif ("$_" -match 'moonforward\.disk: .*"host"=>"worker-2", "severity"=>"(\w+)", "disk_percent"=>(\d+)') {
            "$($Matches[1])|$($Matches[2])"
        }
    })
    if (($scenariosReceived -join ',') -cne 'ord-100|1250|tea|2,ord-101|3200|cup|1,warn|91,info|67') {
        throw "Unexpected order or disk records $scenariosReceived"
    }
    Write-Output "PASS $cliMode CLI confirmed two orders and two disk alerts"
    $events = @($logs | ForEach-Object {
        if ("$_" -match '^\[\d+\] moonforward\.requests: ') {
            "$_" -replace '^\[\d+\] ', ''
        } elseif ("$_" -match '^\[\d+\] moonforward\.consumer\.(registry|local): \[\[1766000000\.(\d+), \{\}\], \{"request_id"=>"(req-\d)", "path"=>"([^"]+)", "status"=>(\d+), "duration_ms"=>(\d+)\}\]$') {
            "$($Matches[1])|$($Matches[2])|$($Matches[3])|$($Matches[4])|$($Matches[5])|$($Matches[6])"
        }
    })
    $expected = @(foreach ($mode in $modes) {
        "$mode|000000100|req-1|/health|200|3"
        "$mode|000000200|req-2|/orders|201|47"
        "$mode|000000300|req-3|/unknown|404|8"
        'moonforward.requests: [[1766000000.123456789, {}], {"request_id"=>"req-42", "status"=>200}]'
    })
    if ($events.Count -ne $expected.Count -or (Compare-Object $expected $events -CaseSensitive)) {
        throw "Expected $($expected.Count) exact consumer logs, got: $events"
    }
    Write-Output "PASS Fluent Bit received $($expected.Count) exact records via $modes"
} finally {
    $PSNativeCommandUseErrorActionPreference = $false
    docker rm -f $receiver 2>$null | Out-Null
}

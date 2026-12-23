param([switch] $SkipBuild)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$config = Join-Path $PSScriptRoot 'fluent-bit.conf'
$example = Join-Path $repo 'examples/request-logging'
$image = 'moonforward-smoke:local'
$receiver = "moonforward-consumer-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
if (!$SkipBuild) { docker build -f (Join-Path $PSScriptRoot 'Dockerfile') -t $image $repo }
try {
    docker run -d --name $receiver --mount "type=bind,source=$config,target=/fluent-bit/etc/moonforward.conf,readonly" fluent/fluent-bit:4.2.3 -c /fluent-bit/etc/moonforward.conf | Out-Null
    Start-Sleep -Seconds 2
    $script = @'
mode=$1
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
'@
    foreach ($mode in @('registry', 'local')) {
        $output = docker run --rm --network "container:$receiver" --mount "type=bind,source=$example,target=/example,readonly" --entrypoint sh $image -eu -c $script -- $mode
        if ($output -notcontains 'Acknowledged 3/3 request logs') { throw "Failed example for $mode : $output" }
        Write-Output "PASS external MoonBit module via $mode : acknowledged 3/3 logs"
    }
    docker stop --timeout 8 $receiver | Out-Null
    $events = @(docker logs $receiver 2>&1 | ForEach-Object {
        if ("$_" -match '^\[\d+\] moonforward\.consumer\.(registry|local): \[\[1766000000\.(\d+), \{\}\], \{"request_id"=>"(req-\d)", "path"=>"([^"]+)", "status"=>(\d+)\}\]$') {
            "$($Matches[1])|$($Matches[2])|$($Matches[3])|$($Matches[4])|$($Matches[5])"
        }
    })
    $expected = @(foreach ($mode in @('registry', 'local')) {
        "$mode|000000100|req-1|/health|200"
        "$mode|000000200|req-2|/orders|201"
        "$mode|000000300|req-3|/unknown|404"
    })
    if ($events.Count -ne $expected.Count -or (Compare-Object $expected $events -CaseSensitive)) {
        throw "Expected 6 exact consumer logs, got: $events"
    }
    Write-Output 'PASS Fluent Bit received 6 exact consumer records'
} finally {
    $PSNativeCommandUseErrorActionPreference = $false
    docker rm -f $receiver 2>$null | Out-Null
}

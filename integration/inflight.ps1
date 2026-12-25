param([switch] $SkipBuild)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$image = 'moonforward-smoke:local'
$net = "moonforward-ack-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$bit = "$net-bit"
$proxy = "$net-proxy"
$sender = "$net-cli"
$config = Join-Path $PSScriptRoot 'fluent-bit.conf'
$bridge = Join-Path $PSScriptRoot 'restart_proxy.rb'
if (!$SkipBuild) { docker build -f (Join-Path $PSScriptRoot 'Dockerfile') -t $image $repo }
function Wait-Log([string] $name, [string] $pattern) {
    $until = [DateTime]::UtcNow.AddSeconds(15)
    do {
        $lines = @(docker logs $name 2>&1 | Where-Object { "$_" -match $pattern })
        if ($lines.Count) { return $lines[0] }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $until)
    throw "Missing $pattern from $name"
}
docker network create $net | Out-Null
try {
    docker run -d --name $bit --network $net --network-alias forward-receiver --mount "type=bind,source=$config,target=/fluent-bit/etc/test.conf,readonly" fluent/fluent-bit:4.2.3 -c /fluent-bit/etc/test.conf | Out-Null
    docker run -d --name $proxy --network $net --mount "type=bind,source=$bridge,target=/proxy.rb,readonly" --entrypoint ruby fluent/fluentd:v1.19-debian-1 /proxy.rb | Out-Null
    Wait-Log $proxy '^READY$' | Out-Null
    $script = @'
echo '{"id":701}' | /work/_build/native/debug/build/cmd/moonforward/moonforward.exe --timeout-ms=45000 --close-timeout-ms=55000 --retries=1 "$1:24225" moonforward.inflight
'@
    docker run -d --name $sender --network $net --entrypoint sh $image -ec $script -- $proxy | Out-Null
    $held = Wait-Log $proxy '^ACK_HELD '
    $pattern = 'moonforward\.inflight: .*"id"=>701\}'
    Wait-Log $bit $pattern | Out-Null
    docker restart --timeout 4 $bit | Out-Null
    docker exec $proxy ruby -rsocket -rtimeout -e 'Timeout.timeout(10) { loop { begin; TCPSocket.new("forward-receiver",24224).close; break; rescue SystemCallError; sleep 0.1; end } }'
    docker exec $proxy touch /tmp/release
    $relayed = Wait-Log $proxy '^ACK_RELAYED '
    if ($held.Split(' ')[1] -cne $relayed.Split(' ')[1]) { throw 'Retry changed chunk' }
    if ((docker wait $sender) -ne '0') { throw 'Sender failed' }
    $stats = docker logs $sender | ConvertFrom-Json
    if ($stats.acknowledged -ne 1 -or $stats.retries -ne 1 -or $stats.pending -ne 0) { throw "Bad stats $stats" }
    docker stop --timeout 6 $bit | Out-Null
    $copies = @(docker logs $bit 2>&1 | Where-Object { "$_" -match $pattern })
    if ($copies.Count -ne 2) { throw "Expected two copies, got $copies" }
    Write-Output "PASS ID 701 twice at Fluent Bit, one retry, same chunk, one ACK, zero pending"
} finally {
    $PSNativeCommandUseErrorActionPreference = $false
    docker logs $proxy 2>&1 | ForEach-Object { Write-Host "$_" }
    docker rm -f $sender $proxy $bit 2>$null | Out-Null
    docker network rm $net | Out-Null
}

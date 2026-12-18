$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$config = Join-Path $PSScriptRoot 'fluent-bit.conf'
$receiver = "moonforward-smoke-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$image = 'moonforward-smoke:local'
$fluentBit = 'fluent/fluent-bit:4.2.3'
$expected = @(
    '[0] moonforward.message: [[1766000000.123456789, {}], {"id"=>1, "message"=>"request complete"}]'
    '[0] moonforward.forward: [[1766000000.123456789, {}], {"id"=>1, "message"=>"request complete"}]'
    '[1] moonforward.forward: [[1766000001.987654321, {}], {"id"=>2, "message"=>"worker complete"}]'
    '[0] moonforward.packed: [[1766000000.123456789, {}], {"id"=>1, "message"=>"request complete"}]'
    '[1] moonforward.packed: [[1766000001.987654321, {}], {"id"=>2, "message"=>"worker complete"}]'
)
docker build -f (Join-Path $PSScriptRoot 'Dockerfile') -t $image $repo
docker run --rm -d --name $receiver --mount "type=bind,source=$config,target=/fluent-bit/etc/moonforward.conf,readonly" $fluentBit -c /fluent-bit/etc/moonforward.conf | Out-Null
try {
    # Give the receiver time to open its container-local listening socket.
    Start-Sleep -Seconds 2
    docker run --rm --network "container:$receiver" $image 127.0.0.1:24224
    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    do {
        $logs = docker logs $receiver 2>&1
        $events = @($logs | ForEach-Object { "$_" } | Where-Object { $_ -match '^\[\d+\] moonforward\.' })
        if ($events.Count -ge $expected.Count) { break }
        Start-Sleep -Milliseconds 200
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($events.Count -ne $expected.Count -or (Compare-Object $expected $events -CaseSensitive)) {
        throw ("Expected exactly five matching Fluent Bit events. Receiver logs:" + [Environment]::NewLine + ($logs -join [Environment]::NewLine))
    }
    $events
    Write-Output 'PASS: Fluent Bit received all five events with the expected tags, fields and nanosecond timestamps.'
} finally {
    docker stop $receiver | Out-Null
}

param([switch] $SkipBuild)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$image = 'moonforward-smoke:local'
$receiver = "moonforward-contract-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$script = Join-Path $PSScriptRoot 'contract.rb'
if (!$SkipBuild) { docker build -f (Join-Path $PSScriptRoot 'Dockerfile') -t $image $repo }
try {
    docker run -d --name $receiver --mount "type=bind,source=$script,target=/contract.rb,readonly" --entrypoint ruby fluent/fluentd:v1.19-debian-1 /contract.rb | Out-Null
    $deadline = [DateTime]::UtcNow.AddSeconds(15)
    while ((docker logs $receiver 2>&1) -notcontains 'READY') {
        if ([DateTime]::UtcNow -gt $deadline) { throw 'Reference decoder did not start' }
        Start-Sleep -Milliseconds 200
    }
    foreach ($scenario in @('ok','missing','wrong')) {
        $run = & {
            $PSNativeCommandUseErrorActionPreference = $false
            $lines = docker run --rm --network "container:$receiver" $image 127.0.0.1:24224 2>&1
            @{ status = $LASTEXITCODE; summary = "$lines" -match 'Received 3 matching ACKs covering 5 events' }
        }
        if ($run.status -in @(125,126,127)) { throw "Docker could not start the demo" }
        if (($scenario -eq 'ok') -ne ($run.status -eq 0) -or ($scenario -eq 'ok') -ne $run.summary) {
            throw "Unexpected demo result for $scenario exit $($run.status)"
        }
    }
    foreach ($mode in @('message','forward','packed')) {
        $count = if ($mode -eq 'message') { 1 } else { 100 }
        $records = 0..($count - 1) | ForEach-Object {
            '{"id":' + $_ + ',"text":"中文🌙\t\"\\","nested":[null,true,{"value":-42}]}'
        }
        $stats = $records | docker run -i --rm --network "container:$receiver" --entrypoint /work/_build/native/debug/build/cmd/moonforward/moonforward.exe $image "--mode=$mode" --flush-ms=60000 --batch-events=100 --retries=0 127.0.0.1:24224 "contract.$mode" | ConvertFrom-Json
        if ($stats.acknowledged -ne $count) { throw "Missing ACK for $mode" }
    }
    if ((docker wait $receiver) -ne '0') { throw 'Reference receiver failed' }
} finally {
    $PSNativeCommandUseErrorActionPreference = $false
    docker logs $receiver 2>&1 | ForEach-Object { Write-Host "$_" }
    docker rm -f $receiver 2>$null | Out-Null
}

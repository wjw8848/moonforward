param([ValidateRange(1, 5000)][int] $Samples = 500, [switch] $SkipBuild)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$config = Join-Path $PSScriptRoot 'fluent-bit.conf'
$image = 'moonforward-smoke:local'
$receiver = "moonforward-latency-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$demo = '/work/_build/native/debug/build/cmd/demo/demo.exe'
if (!$SkipBuild) { docker build -f (Join-Path $PSScriptRoot 'Dockerfile') -t $image $repo }
try {
    docker run -d --name $receiver --mount "type=bind,source=$config,target=/fluent-bit/etc/moonforward.conf,readonly" fluent/fluent-bit:4.2.3 -c /fluent-bit/etc/moonforward.conf | Out-Null
    Start-Sleep -Seconds 2
    foreach ($mode in @('message', 'packed')) {
        $report = docker run --rm --network "container:$receiver" --entrypoint $demo $image --latency 127.0.0.1:24224 $mode "$Samples" | ConvertFrom-Json
        $batchSize = if ($mode -eq 'message') { 1 } else { 64 }
        if ($report.mode -ne $mode -or $report.samples -ne $Samples -or
            $report.batch_events -ne $batchSize -or
            $report.acknowledged -ne (($Samples + $report.warmup_batches) * $batchSize) -or
            $report.p50_us -lt 0 -or $report.p95_us -lt $report.p50_us -or
            $report.p99_us -lt $report.p95_us) {
            throw "Unexpected latency result: $report"
        }
        $report | ConvertTo-Json -Compress
    }
} finally {
    $PSNativeCommandUseErrorActionPreference = $false
    docker rm -f $receiver 2>$null | Out-Null
}

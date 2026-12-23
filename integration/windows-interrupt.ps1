param([switch] $SkipBuild)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if (!$IsWindows) { throw 'This check requires Windows and a Linux-container Docker engine.' }
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$config = Join-Path $PSScriptRoot 'fluent-bit.conf'
$driver = Join-Path $PSScriptRoot 'windows-interrupt.py'
$receiver = "moonforward-win-interrupt-$([guid]::NewGuid().ToString('N').Substring(0,8))"
Push-Location $repo
try {
    if (!$SkipBuild) {
        moon build --target native --target-dir _build/windows-msvc cmd/moonforward
    }
    $cli = (Resolve-Path '_build/windows-msvc/native/debug/build/cmd/moonforward/moonforward.exe').Path
    docker run -d --name $receiver -p '127.0.0.1::24224' --mount "type=bind,source=$config,target=/fluent-bit/etc/moonforward.conf,readonly" fluent/fluent-bit:4.2.3 -c /fluent-bit/etc/moonforward.conf | Out-Null
    $endpoint = (docker port $receiver 24224/tcp | Select-Object -First 1).Trim()
    Start-Sleep -Seconds 2
    python $driver launch $cli $endpoint $receiver drain
    python $driver launch $cli $endpoint $receiver timeout
} finally {
    $PSNativeCommandUseErrorActionPreference = $false
    docker unpause $receiver 2>$null | Out-Null
    docker rm -f $receiver 2>$null | Out-Null
    Pop-Location
}

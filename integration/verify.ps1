param(
    [ValidateSet('FluentBit', 'Fluentd', 'Both')]
    [string] $Receiver = 'FluentBit'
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

function Test-MoonForwardReceiver {
    param([string] $Kind, [string] $ReceiverImage, [string] $Config, [string] $ContainerConfig, [string[]] $Arguments)
    $name = "moonforward-smoke-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $configPath = Join-Path $PSScriptRoot $Config
    $network = "$name-network"
    $started = $false
    docker network create $network | Out-Null
    try {
        docker run --rm -d --name $name --network $network --network-alias forward-receiver --mount "type=bind,source=$configPath,target=$ContainerConfig,readonly" $ReceiverImage @Arguments | Out-Null
        $started = $true
        Start-Sleep -Seconds 3
        docker run --rm --network $network $image forward-receiver:24224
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
        Write-Output "PASS $Kind delivered and acknowledged all five events"
        if ($Kind -eq 'FluentBit') {
            $json = '{"id":101}', '{"id":102}' | docker run -i --rm --network $network --entrypoint moon $image run cmd/moonforward --target native -- forward-receiver:24224 moonforward.cli
            $stats = $json | ConvertFrom-Json
            if ($stats.accepted -ne 2 -or $stats.acknowledged -ne 2 -or $stats.pending -ne 0) {
                throw "Unexpected CLI delivery totals $json"
            }
            Write-Output "PASS JSON Lines CLI $json"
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

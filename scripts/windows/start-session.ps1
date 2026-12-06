[CmdletBinding()]
param(
    [ValidateSet('agent', 'fim')]
    [string]$Role = 'agent',
    [int]$TimeoutSec = 60,
    [int]$Port = 0,
    [string]$WslExe = 'wsl.exe'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($Port -le 0) {
    if ($Role -eq 'fim') { $Port = 9932 } else { $Port = 9931 }
}

$Unit = "local-ai@$Role.service"
$HealthUrl = "http://127.0.0.1:$Port/health"
$KnownPreflightCodes = @(10, 11, 12, 14)

Add-Type -AssemblyName System.Net.Http

function Invoke-Wsl {
    param([string[]]$WslArgs)

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $lines = @(& $WslExe @WslArgs 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    }
    catch {
        return [PSCustomObject]@{
            ExitCode = 14
            Output   = $_.Exception.Message
            NotFound = $true
        }
    }
    finally {
        $ErrorActionPreference = $previous
    }
    if ($null -eq $code) { $code = 0 }
    return [PSCustomObject]@{
        ExitCode = [int]$code
        Output   = ($lines -join "`n")
        NotFound = $false
    }
}

function Test-Health {
    param([System.Net.Http.HttpClient]$Client)

    try {
        $response = $Client.GetAsync($HealthUrl).GetAwaiter().GetResult()
        try {
            if ([int]$response.StatusCode -ne 200) { return $false }
            $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            return ($body -match '"status"\s*:\s*"ok"')
        }
        finally {
            $response.Dispose()
        }
    }
    catch {
        return $false
    }
}

function Get-FailureCode {
    $show = Invoke-Wsl -WslArgs @('-d', 'Ubuntu', '-u', 'root', '--', 'systemctl', 'show', $Unit, '-p', 'Result', '-p', 'ExecMainStatus', '-p', 'ExecStartPre')
    $preStatus = $null
    $mainStatus = $null
    foreach ($line in ($show.Output -split "`n")) {
        if ($line -match '^ExecStartPre=' -and $line -match 'status=(\d+)') {
            if ($null -eq $preStatus) { $preStatus = [int]$Matches[1] }
        }
        elseif ($line -match '^ExecMainStatus=(\d+)') {
            $mainStatus = [int]$Matches[1]
        }
    }

    [Console]::Error.WriteLine("ERROR: $Unit failed. $(($show.Output -replace "`n", ' '))")
    $journal = Invoke-Wsl -WslArgs @('-d', 'Ubuntu', '-u', 'root', '--', 'journalctl', '-u', "local-ai@$Role", '-n', '20', '--no-pager')
    if ($journal.Output) {
        [Console]::Error.WriteLine($journal.Output)
    }

    if ($null -ne $preStatus -and $KnownPreflightCodes -contains $preStatus) { return $preStatus }
    if ($null -ne $mainStatus -and $KnownPreflightCodes -contains $mainStatus) { return $mainStatus }
    return 1
}

$client = New-Object System.Net.Http.HttpClient
$client.Timeout = [TimeSpan]::FromSeconds(2)
$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

try {
    if (Test-Health -Client $client) {
        Write-Output ("OK: $Unit already healthy at $HealthUrl ({0:N1}s)" -f $stopwatch.Elapsed.TotalSeconds)
        exit 0
    }

    $start = Invoke-Wsl -WslArgs @('-d', 'Ubuntu', '-u', 'root', '--', 'systemctl', 'start', $Unit)
    if ($start.ExitCode -ne 0) {
        [Console]::Error.WriteLine("ERROR: systemctl start exited $($start.ExitCode): $($start.Output)")
        if ($start.NotFound) {
            exit 14
        }
        exit (Get-FailureCode)
    }

    while ($true) {
        if (Test-Health -Client $client) {
            Write-Output ("OK: $Unit healthy at $HealthUrl after {0:N1}s" -f $stopwatch.Elapsed.TotalSeconds)
            exit 0
        }

        $active = Invoke-Wsl -WslArgs @('-d', 'Ubuntu', '-u', 'root', '--', 'systemctl', 'is-active', $Unit)
        if ($active.Output.Trim() -eq 'failed') {
            exit (Get-FailureCode)
        }

        if ($stopwatch.Elapsed.TotalSeconds -ge $TimeoutSec) {
            [Console]::Error.WriteLine("ERROR: $HealthUrl not healthy within ${TimeoutSec}s.")
            $journal = Invoke-Wsl -WslArgs @('-d', 'Ubuntu', '-u', 'root', '--', 'journalctl', '-u', "local-ai@$Role", '-n', '20', '--no-pager')
            if ($journal.Output) {
                [Console]::Error.WriteLine($journal.Output)
            }
            $null = Invoke-Wsl -WslArgs @('-d', 'Ubuntu', '-u', 'root', '--', 'systemctl', 'stop', $Unit)
            exit 13
        }

        Start-Sleep -Milliseconds 500
    }
}
catch {
    [Console]::Error.WriteLine("ERROR: $($_.Exception.Message)")
    exit 1
}
finally {
    $client.Dispose()
}

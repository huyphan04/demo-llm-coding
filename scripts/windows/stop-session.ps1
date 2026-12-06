[CmdletBinding()]
param(
    [ValidateSet('agent', 'fim')]
    [string]$Role = 'agent',
    [string]$WslExe = 'wsl.exe',
    [string]$NvidiaSmiExe = 'nvidia-smi.exe'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Unit = "local-ai@$Role.service"
$PidFile = Join-Path $env:LOCALAPPDATA "local-ai\session-$Role.pid"

function Invoke-Native {
    param([string]$Exe, [string[]]$ArgList)

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $lines = @(& $Exe @ArgList 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
    }
    catch {
        return [PSCustomObject]@{ ExitCode = 1; Output = $_.Exception.Message }
    }
    finally {
        $ErrorActionPreference = $previous
    }
    if ($null -eq $code) { $code = 0 }
    return [PSCustomObject]@{ ExitCode = [int]$code; Output = ($lines -join "`n") }
}

function Get-VramUsedMiB {
    $result = Invoke-Native -Exe $NvidiaSmiExe -ArgList @('--query-gpu=memory.used', '--format=csv,noheader,nounits')
    if ($result.ExitCode -ne 0) { return $null }
    $total = 0
    $found = $false
    foreach ($line in ($result.Output -split "`n")) {
        if ($line.Trim() -match '^(\d+)$') {
            $total += [int]$Matches[1]
            $found = $true
        }
    }
    if ($found) { return $total }
    return $null
}

function Test-LlamaServerRunning {
    $result = Invoke-Native -Exe $WslExe -ArgList @('-d', 'Ubuntu', '-u', 'root', '--', 'pgrep', '-f', '/opt/local-ai/current/llama-server')
    return ($result.ExitCode -eq 0 -and $result.Output.Trim().Length -gt 0)
}

try {
    $before = Get-VramUsedMiB

    $stop = Invoke-Native -Exe $WslExe -ArgList @('-d', 'Ubuntu', '-u', 'root', '--', 'systemctl', 'stop', $Unit)
    if ($stop.ExitCode -ne 0) {
        [Console]::Error.WriteLine("WARN: systemctl stop exited $($stop.ExitCode): $($stop.Output)")
    }

    if (Test-Path -LiteralPath $PidFile -PathType Leaf) {
        $raw = (Get-Content -LiteralPath $PidFile -TotalCount 1 -ErrorAction SilentlyContinue)
        if ($raw -and "$raw".Trim() -match '^\d+$') {
            Stop-Process -Id ([int]"$raw".Trim()) -Force -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
    }

    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    $stillRunning = Test-LlamaServerRunning
    while ($stillRunning -and [DateTime]::UtcNow -lt $deadline) {
        Start-Sleep -Milliseconds 500
        $stillRunning = Test-LlamaServerRunning
    }
    if ($stillRunning) {
        [Console]::Error.WriteLine('WARN: llama-server still running after 10s.')
    }

    $after = Get-VramUsedMiB
    if ($null -ne $before -and $null -ne $after) {
        $freed = [Math]::Max(0, $before - $after)
        Write-Output "OK: $Unit stopped. VRAM freed: $freed MiB (before $before, after $after)."
    }
    else {
        Write-Output "OK: $Unit stopped. VRAM freed: unknown (nvidia-smi unavailable)."
    }
    exit 0
}
catch {
    [Console]::Error.WriteLine("ERROR: $($_.Exception.Message)")
    exit 1
}

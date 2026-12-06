<#
.SYNOPSIS
    Offline tests for scripts/windows/{start,stop}-session.ps1 and smoke-test.ps1 (T-304, RFC 3.2/3.3).
.DESCRIPTION
    - AST parse of all PowerShell scripts involved.
    - start-session.ps1 against a local HttpListener on 127.0.0.1 (random port) serving /health,
      with a mock wsl .cmd passed through -WslExe (no real WSL2 or service is touched).
    - Each script runs in a child powershell.exe so the real exit code is captured.
    Exit 0 only when every check passes.
#>
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$StartPs1 = Join-Path $RepoRoot 'scripts\windows\start-session.ps1'
$StopPs1 = Join-Path $RepoRoot 'scripts\windows\stop-session.ps1'
$SmokePs1 = Join-Path $RepoRoot 'scripts\windows\smoke-test.ps1'
$ThisPs1 = $PSCommandPath

$script:Pass = 0
$script:Fail = 0
function Assert-True {
    param([string]$Name, [bool]$Cond, [string]$Detail = '')
    if ($Cond) { $script:Pass++; Write-Host "[PASS] $Name" }
    else { $script:Fail++; Write-Host "[FAIL] $Name $Detail" }
}

$Tmp = Join-Path ([IO.Path]::GetTempPath()) ('local-ai-session-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $Tmp | Out-Null
$MockDir = Join-Path $Tmp 'mockstate'
New-Item -ItemType Directory -Path $MockDir | Out-Null

# ---- mock wsl.exe: handles systemctl start/show/stop/is-active, pgrep, journalctl ----
$MockWsl = Join-Path $Tmp 'mock-wsl.cmd'
$mockLines = @(
    '@echo off',
    'setlocal',
    'set "ALL=%*"',
    'echo %ALL%| findstr /i /c:"systemctl start" >nul && goto do_start',
    'echo %ALL%| findstr /i /c:"systemctl show" >nul && goto do_show',
    'echo %ALL%| findstr /i /c:"systemctl stop" >nul && goto do_stop',
    'echo %ALL%| findstr /i /c:"is-active" >nul && goto do_active',
    'echo %ALL%| findstr /i /c:"pgrep" >nul && goto do_pgrep',
    'echo %ALL%| findstr /i /c:"journalctl" >nul && goto do_journal',
    'echo %ALL%| findstr /i /c:"api.key" >nul && goto do_apikey',
    'exit /b 0',
    ':do_start',
    'del "%MOCK_DIR%\stopped" >nul 2>&1',
    'if exist "%MOCK_DIR%\start.fail" exit /b 1',
    'exit /b 0',
    ':do_show',
    'if exist "%MOCK_DIR%\show.txt" type "%MOCK_DIR%\show.txt"',
    'exit /b 0',
    ':do_stop',
    'if exist "%MOCK_DIR%\stop.fail" (echo Failed to stop unit: Access denied 1>&2 & exit /b 1)',
    'if not exist "%MOCK_DIR%\never-stop" echo.>"%MOCK_DIR%\stopped"',
    'exit /b 0',
    ':do_active',
    'if exist "%MOCK_DIR%\stopped" (echo inactive& exit /b 3)',
    'echo active',
    'exit /b 0',
    ':do_pgrep',
    'echo %ALL%>"%MOCK_DIR%\last-pgrep.txt"',
    'if exist "%MOCK_DIR%\stopped" exit /b 1',
    'if exist "%MOCK_DIR%\no-process" exit /b 1',
    'echo 4242',
    'exit /b 0',
    ':do_journal',
    'echo mock journal line',
    'exit /b 0',
    ':do_apikey',
    'echo 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
    'exit /b 0'
)
[IO.File]::WriteAllText($MockWsl, ($mockLines -join "`r`n") + "`r`n", [Text.Encoding]::ASCII)

$MockSmi = Join-Path $Tmp 'mock-nvidia-smi.cmd'
[IO.File]::WriteAllText($MockSmi, "@echo off`r`necho 12000`r`nexit /b 0`r`n", [Text.Encoding]::ASCII)

function Set-MockStart {
    param([int]$PreStatus = 0, [int]$MainStatus = 0, [bool]$Fail = $false)
    Remove-Item (Join-Path $MockDir '*') -Force -ErrorAction SilentlyContinue
    $result = if ($Fail) { 'exit-code' } else { 'success' }
    $show = @(
        "Result=$result",
        "ExecMainStatus=$MainStatus",
        "ExecStartPre={ path=/opt/local-ai/scripts/preflight.sh ; argv[]=/opt/local-ai/scripts/preflight.sh agent ; ignore_errors=no ; start_time=[n/a] ; stop_time=[n/a] ; pid=0 ; code=exited ; status=$PreStatus }"
    )
    [IO.File]::WriteAllText((Join-Path $MockDir 'show.txt'), ($show -join "`r`n") + "`r`n", [Text.Encoding]::ASCII)
    if ($Fail) { [IO.File]::WriteAllText((Join-Path $MockDir 'start.fail'), 'x') }
}

function Invoke-Child {
    param([string]$Script, [string[]]$ScriptArgs, [int]$TimeoutMs = 60000)
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = 'powershell.exe'
    $quoted = ($ScriptArgs | ForEach-Object { '"' + $_ + '"' }) -join ' '
    $psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Script`" $quoted"
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.EnvironmentVariables['MOCK_DIR'] = $MockDir
    $p = [Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutMs)) { try { $p.Kill() } catch { }; return [pscustomobject]@{ Code = -999; Out = 'TIMEOUT'; Ms = $TimeoutMs } }
    $sw = $p.ExitTime - $p.StartTime
    [void]$outTask.Wait(5000); [void]$errTask.Wait(5000)
    return [pscustomobject]@{ Code = $p.ExitCode; Out = ($outTask.Result + $errTask.Result); Ms = [int]$sw.TotalMilliseconds }
}

# ---- local /health server on 127.0.0.1:<random port> ----
function Get-FreePort {
    $l = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Parse('127.0.0.1')), 0
    $l.Start(); $port = $l.LocalEndpoint.Port; $l.Stop()
    return $port
}

$Port = Get-FreePort
$Shared = [hashtable]::Synchronized(@{ Stop = $false; Ready = $false; Hits = 0; Mode = 'always503'; Flip = 2 })
$serverScript = {
    param($Port, $Shared)
    $h = New-Object Net.HttpListener
    $h.Prefixes.Add("http://127.0.0.1:$Port/")
    $h.Start()
    $Shared.Ready = $true
    $ar = $null
    try {
        while (-not $Shared.Stop) {
            if ($null -eq $ar) { $ar = $h.BeginGetContext($null, $null) }
            if (-not $ar.AsyncWaitHandle.WaitOne(100)) { continue }
            $ctx = $h.EndGetContext($ar)
            $ar = $null
            $Shared.Hits++
            $path = $ctx.Request.Url.AbsolutePath
            $auth = $ctx.Request.Headers['Authorization']
            $validAuth = ($auth -eq 'Bearer 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef')
            if ($path -eq '/health') {
                $ok = ($Shared.Mode -eq 'always200') -or ($Shared.Mode -eq 'flip' -and $Shared.Hits -gt $Shared.Flip)
                if ($ok) { $ctx.Response.StatusCode = 200; $b = [Text.Encoding]::UTF8.GetBytes('{"status":"ok"}'); $ctx.Response.OutputStream.Write($b, 0, $b.Length) }
                else { $ctx.Response.StatusCode = 503; $b = [Text.Encoding]::UTF8.GetBytes('{"error":{"message":"Loading model","code":503}}'); $ctx.Response.OutputStream.Write($b, 0, $b.Length) }
            }
            elseif ($path -eq '/v1/models') {
                if (-not $validAuth) { $ctx.Response.StatusCode = 401; $b = [Text.Encoding]::UTF8.GetBytes('{"error":"unauthorized"}') }
                else { $ctx.Response.StatusCode = 200; $b = [Text.Encoding]::UTF8.GetBytes('{"data":[{"id":"local-coder-agent"}]}') }
                $ctx.Response.OutputStream.Write($b, 0, $b.Length)
            }
            elseif ($path -eq '/v1/chat/completions') {
                if (-not $validAuth) { $ctx.Response.StatusCode = 401; $b = [Text.Encoding]::UTF8.GetBytes('{"error":"unauthorized"}'); $ctx.Response.OutputStream.Write($b, 0, $b.Length) }
                elseif ($Shared.Mode -eq 'smoke-missing-message') { $ctx.Response.StatusCode = 200; $b = [Text.Encoding]::UTF8.GetBytes('{"choices":[{}]}'); $ctx.Response.OutputStream.Write($b, 0, $b.Length) }
                else {
                    $reqReader = New-Object IO.StreamReader ($ctx.Request.InputStream, [Text.Encoding]::UTF8)
                    $reqBody = $reqReader.ReadToEnd()
                    $reqReader.Dispose()
                    if ($reqBody -match '"stream"\s*:\s*true') {
                        $ctx.Response.StatusCode = 200
                        $ctx.Response.ContentType = 'text/event-stream'
                        $sse = "data: {`"id`":1}`n`ndata: {`"id`":2}`n`ndata: {`"id`":3}`n`ndata: {`"id`":4}`n`ndata: {`"id`":5}`n`n"
                        $b = [Text.Encoding]::UTF8.GetBytes($sse)
                        try { $ctx.Response.OutputStream.Write($b, 0, $b.Length); $ctx.Response.OutputStream.Flush() } catch { }
                    }
                    else {
                        $ctx.Response.StatusCode = 200
                        $b = [Text.Encoding]::UTF8.GetBytes('{"choices":[{"message":{"role":"assistant","content":"hi"}}]}')
                        $ctx.Response.OutputStream.Write($b, 0, $b.Length)
                    }
                }
            }
            elseif ($path -eq '/slots') {
                if (-not $validAuth) { $ctx.Response.StatusCode = 401; $b = [Text.Encoding]::UTF8.GetBytes('{"error":"unauthorized"}') }
                else { $ctx.Response.StatusCode = 200; $b = [Text.Encoding]::UTF8.GetBytes('[{"id":0,"is_processing":false}]') }
                $ctx.Response.OutputStream.Write($b, 0, $b.Length)
            }
            else { $ctx.Response.StatusCode = 404 }
            $ctx.Response.Close()
        }
    }
    finally { $h.Stop(); $h.Close() }
}
$ps = [powershell]::Create()
[void]$ps.AddScript($serverScript).AddArgument($Port).AddArgument($Shared)
$serverHandle = $ps.BeginInvoke()
$waitSw = [Diagnostics.Stopwatch]::StartNew()
while (-not $Shared.Ready -and $waitSw.ElapsedMilliseconds -lt 5000 -and -not $serverHandle.IsCompleted) { Start-Sleep -Milliseconds 50 }
if (-not $Shared.Ready) { Write-Host ('[FAIL] /health test server did not start: ' + ($ps.Streams.Error | Out-String)); $script:Fail++ }

try {
    Write-Host '=== Group 1: AST parse ==='
    foreach ($f in @($StartPs1, $StopPs1, $SmokePs1, $ThisPs1)) {
        $rel = $f.Substring($RepoRoot.Length + 1)
        if (-not (Test-Path -LiteralPath $f)) { Assert-True "exists: $rel" $false; continue }
        $tokens = $null; $errors = $null
        [void][Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errors)
        Assert-True "AST parse: $rel" ($errors.Count -eq 0) (($errors | ForEach-Object { $_.Message }) -join '; ')
        $bytes = [IO.File]::ReadAllBytes($f)
        $bareLf = $false
        for ($i = 0; $i -lt $bytes.Length; $i++) { if ($bytes[$i] -eq 10 -and ($i -eq 0 -or $bytes[$i - 1] -ne 13)) { $bareLf = $true; break } }
        Assert-True "CRLF line endings: $rel" (-not $bareLf)
    }

    $haveSession = (Test-Path -LiteralPath $StartPs1) -and (Test-Path -LiteralPath $StopPs1)
    if (-not $haveSession) {
        Assert-True 'start/stop-session.ps1 present for behavior tests' $false
    }
    else {
        Write-Host '=== Group 2: start-session.ps1 health polling ==='
        $startArgs = @('-Role', 'agent', '-TimeoutSec', '3', '-Port', "$Port", '-WslExe', $MockWsl)

        Set-MockStart
        $Shared.Mode = 'always503'; $Shared.Hits = 0
        $r = Invoke-Child $StartPs1 $startArgs
        Assert-True '/health 503 forever -> exit 13' ($r.Code -eq 13) "got $($r.Code): $($r.Out)"
        Assert-True 'timeout run actually polled /health' ($Shared.Hits -ge 1) "hits=$($Shared.Hits)"
        Assert-True 'timeout stops runaway unit before exit 13' (Test-Path -LiteralPath (Join-Path $MockDir 'stopped')) "stopped marker missing"

        $rMissing = Invoke-Child $StartPs1 @('-Role', 'agent', '-TimeoutSec', '2', '-Port', "$Port", '-WslExe', (Join-Path $Tmp 'no-such-wsl.exe'))
        Assert-True 'missing WslExe fails cleanly without raw stack trace' ($rMissing.Code -ne 0 -and ($rMissing.Out -match 'ERROR:') -and ($rMissing.Out -notmatch 'FullyQualifiedErrorId')) "got $($rMissing.Code): $($rMissing.Out)"

        Set-MockStart
        $Shared.Mode = 'flip'; $Shared.Flip = 2; $Shared.Hits = 0
        $r = Invoke-Child $StartPs1 $startArgs
        Assert-True '/health 503 then 200 -> exit 0' ($r.Code -eq 0) "got $($r.Code): $($r.Out)"

        Set-MockStart
        $Shared.Mode = 'always200'; $Shared.Hits = 0
        $r = Invoke-Child $StartPs1 $startArgs
        Assert-True 'already healthy -> exit 0' ($r.Code -eq 0) "got $($r.Code): $($r.Out)"

        Write-Host '=== Group 3: ExecStartPre status mapping ==='
        $Shared.Mode = 'always503'
        foreach ($code in 10, 11, 12, 14) {
            Set-MockStart -PreStatus $code -MainStatus 0 -Fail $true
            $r = Invoke-Child $StartPs1 $startArgs
            Assert-True "start failure ExecStartPre status=$code -> exit $code" ($r.Code -eq $code) "got $($r.Code): $($r.Out)"
        }
        Set-MockStart -PreStatus 0 -MainStatus 203 -Fail $true
        $r = Invoke-Child $StartPs1 $startArgs
        Assert-True 'unknown start failure (status=0, main=203) -> exit 1' ($r.Code -eq 1) "got $($r.Code): $($r.Out)"

        Write-Host '=== Group 4: stop-session.ps1 idempotence ==='
        Set-MockStart
        $stopArgs = @('-Role', 'agent', '-WslExe', $MockWsl, '-NvidiaSmiExe', $MockSmi)
        $r1 = Invoke-Child $StopPs1 $stopArgs
        $r2 = Invoke-Child $StopPs1 $stopArgs
        Assert-True 'stop-session first run -> exit 0' ($r1.Code -eq 0) "got $($r1.Code): $($r1.Out)"
        Assert-True 'stop-session second run -> exit 0' ($r2.Code -eq 0) "got $($r2.Code): $($r2.Out)"

        $pgrepLine = if (Test-Path -LiteralPath (Join-Path $MockDir 'last-pgrep.txt')) { Get-Content -LiteralPath (Join-Path $MockDir 'last-pgrep.txt') -Raw } else { '' }
        Assert-True 'stop-session scopes process check to target role (not global llama-server)' ($pgrepLine -match 'agent') "pgrep args: $pgrepLine"

        $stopSrc = Get-Content -LiteralPath $StopPs1 -Raw
        Assert-True 'stop-session has no dead Stop-Process on PidFile' ($stopSrc -notmatch 'Stop-Process') "found Stop-Process in stop-session.ps1"

        Set-MockStart
        [IO.File]::WriteAllText((Join-Path $MockDir 'stop.fail'), 'x')
        $rFail = Invoke-Child $StopPs1 $stopArgs
        Assert-True 'stop-session fails non-zero when systemctl stop fails' ($rFail.Code -ne 0) "got $($rFail.Code): $($rFail.Out)"

        Set-MockStart
        [IO.File]::WriteAllText((Join-Path $MockDir 'never-stop'), 'x')
        $rStuck = Invoke-Child $StopPs1 $stopArgs
        Assert-True 'stop-session fails non-zero when unit/process never stops' ($rStuck.Code -ne 0) "got $($rStuck.Code): $($rStuck.Out)"

        Write-Host '=== Group 5: smoke-test.ps1 strict-mode property guard & key scrub ==='
        $Shared.Mode = 'smoke-missing-message'
        $rSmoke = Invoke-Child $SmokePs1 @('-Port', "$Port", '-WslExe', $MockWsl)
        Assert-True 'smoke-test missing choices[0].message reports FAIL c2 cleanly (no PropertyNotFoundException)' ($rSmoke.Code -eq 1 -and ($rSmoke.Out -match '\[FAIL\] c2:') -and ($rSmoke.Out -notmatch 'unexpected failure')) "got $($rSmoke.Code): $($rSmoke.Out)"

        $smokeSrc = Get-Content -LiteralPath $SmokePs1 -Raw
        Assert-True 'smoke-test clears script:Key in finally block' ($smokeSrc -match 'finally\s*\{[^}]*\$script:Key\s*=\s*\$null') "missing finally key clear"

        $Shared.Mode = 'smoke-ok'
        $rSmokeOk = Invoke-Child $SmokePs1 @('-Port', "$Port", '-WslExe', $MockWsl)
        Assert-True 'smoke-test full offline SSE cancel + /slots array unwrapping -> exit 0' ($rSmokeOk.Code -eq 0 -and ($rSmokeOk.Out -match 'smoke-test: ALL PASS')) "got $($rSmokeOk.Code): $($rSmokeOk.Out)"
    }
}
finally {
    $Shared.Stop = $true
    try { [void]$ps.EndInvoke($serverHandle) } catch { }
    $ps.Dispose()
    Remove-Item -LiteralPath $Tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Summary ==="
Write-Host "PASS=$($script:Pass) FAIL=$($script:Fail)"
if ($script:Fail -eq 0) { exit 0 } else { exit 1 }

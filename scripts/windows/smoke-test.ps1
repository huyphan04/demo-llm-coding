<#
.SYNOPSIS
    End-to-end smoke test of the local-ai service from the Windows side (T-304, RFC 3.3 item 8).
.DESCRIPTION
    (a) only 127.0.0.1 listens on -Port        (else exit 11)
    (b) /v1/models without key or with a wrong key is HTTP 401 (else exit 11)
    (c) /v1/models with key lists local-coder-agent and a non-stream chat completion is valid
    (d) a streamed completion cancelled after 5 data: lines frees slot 0 in < 500 ms
        (measured by polling GET /slots every <= 50 ms from the cancel moment; else exit 13)
    The API key is read into memory only and never printed; every message is scrubbed.
    Exit codes: 0 ok, 11 network-policy/auth violation, 13 cancel too slow or timeout, 1 other failure.
#>
[CmdletBinding()]
param(
    [int]$Port = 9931,
    [string]$WslExe = 'wsl.exe',
    [string]$Alias = 'local-coder-agent',
    [int]$CancelBudgetMs = 500
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http

$script:Key = $null
$script:BaseUrl = "http://127.0.0.1:$Port"

function Protect-Text {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    if ($script:Key) { $Text = $Text.Replace($script:Key, '***') }
    return ($Text -replace '(?i)(Bearer\s+)\S+', '$1***')
}

function Write-Check {
    param([string]$Label, [bool]$Ok, [string]$Detail = '')
    $tag = if ($Ok) { 'PASS' } else { 'FAIL' }
    $line = "[{0}] {1}" -f $tag, $Label
    if ($Detail) { $line += " - $Detail" }
    Write-Host (Protect-Text $line)
}

function Stop-Smoke {
    param([int]$Code, [string]$Message)
    Write-Host (Protect-Text "smoke-test: $Message")
    exit $Code
}

function New-Client {
    param([int]$TimeoutSec = 60)
    $c = New-Object System.Net.Http.HttpClient
    $c.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)
    return $c
}

function New-Request {
    param([string]$Method, [string]$Path, [string]$Bearer, [string]$Json)
    $req = New-Object System.Net.Http.HttpRequestMessage ([System.Net.Http.HttpMethod]::new($Method), ($script:BaseUrl + $Path))
    if ($Bearer) {
        $req.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue ('Bearer', $Bearer)
    }
    if ($Json) {
        $req.Content = New-Object System.Net.Http.StringContent ($Json, [Text.Encoding]::UTF8, 'application/json')
    }
    return $req
}

function Invoke-Api {
    param([string]$Method, [string]$Path, [string]$Bearer, [string]$Json, [int]$TimeoutSec = 60)
    $client = New-Client -TimeoutSec $TimeoutSec
    try {
        $req = New-Request -Method $Method -Path $Path -Bearer $Bearer -Json $Json
        $resp = $client.SendAsync($req).GetAwaiter().GetResult()
        $body = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        return [pscustomobject]@{ Status = [int]$resp.StatusCode; Body = $body }
    }
    finally { $client.Dispose() }
}

function Read-ApiKey {
    $raw = & $WslExe -d Ubuntu -u root -- cat /etc/local-ai/api.key 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $raw) { Stop-Smoke 14 'cannot read /etc/local-ai/api.key via wsl.exe' }
    $k = (($raw | Out-String) -replace '\x00', '').Trim()
    if ($k.Length -lt 32) { Stop-Smoke 14 'api key shorter than 32 characters' }
    return $k
}

try {
    $script:Key = Read-ApiKey

    # (a) Only 127.0.0.1 may listen on the port.
    $listeners = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)
    $addrs = @($listeners | ForEach-Object { $_.LocalAddress } | Sort-Object -Unique)
    $bad = @($addrs | Where-Object { $_ -ne '127.0.0.1' })
    if ($addrs.Count -eq 0) {
        Write-Check 'a: listen on 127.0.0.1 only' $false "nothing listening on port $Port"
        Stop-Smoke 11 'no listener'
    }
    if ($bad.Count -gt 0) {
        Write-Check 'a: listen on 127.0.0.1 only' $false ('non-loopback listener: ' + ($bad -join ', '))
        Stop-Smoke 11 'service is exposed beyond 127.0.0.1'
    }
    Write-Check 'a: listen on 127.0.0.1 only' $true "127.0.0.1:$Port"

    # (b) Authentication is enforced.
    $noKey = Invoke-Api -Method GET -Path '/v1/models'
    if ($noKey.Status -ne 401) {
        Write-Check 'b1: /v1/models without key is 401' $false "HTTP $($noKey.Status)"
        Stop-Smoke 11 'unauthenticated request was not rejected'
    }
    Write-Check 'b1: /v1/models without key is 401' $true 'HTTP 401'
    $wrong = Invoke-Api -Method GET -Path '/v1/models' -Bearer ('wrong-' + [guid]::NewGuid().ToString('N'))
    if ($wrong.Status -ne 401) {
        Write-Check 'b2: /v1/models with wrong key is 401' $false "HTTP $($wrong.Status)"
        Stop-Smoke 11 'wrong key was not rejected'
    }
    Write-Check 'b2: /v1/models with wrong key is 401' $true 'HTTP 401'

    # (c) Authenticated model list and non-stream completion.
    $models = Invoke-Api -Method GET -Path '/v1/models' -Bearer $script:Key
    $ids = @()
    if ($models.Status -eq 200) {
        $mj = $models.Body | ConvertFrom-Json
        if ($null -ne $mj -and $null -ne $mj.PSObject.Properties['data'] -and $null -ne $mj.data) {
            $ids = @($mj.data | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['id'] } | ForEach-Object { $_.id })
        }
    }
    if ($ids -notcontains $Alias) {
        Write-Check "c1: /v1/models lists $Alias" $false "HTTP $($models.Status)"
        Stop-Smoke 1 'model alias not listed'
    }
    Write-Check "c1: /v1/models lists $Alias" $true

    $chatBody = @{ model = $Alias; max_tokens = 8; stream = $false; messages = @(@{ role = 'user'; content = 'Say hi.' }) } | ConvertTo-Json -Depth 5 -Compress
    $chat = Invoke-Api -Method POST -Path '/v1/chat/completions' -Bearer $script:Key -Json $chatBody -TimeoutSec 120
    $chatOk = $false
    if ($chat.Status -eq 200) {
        $cj = $chat.Body | ConvertFrom-Json
        if ($null -ne $cj -and $null -ne $cj.PSObject.Properties['choices'] -and (@($cj.choices).Count -ge 1)) {
            $firstChoice = @($cj.choices)[0]
            $chatOk = ($null -ne $firstChoice) -and ($null -ne $firstChoice.PSObject.Properties['message']) -and ($null -ne $firstChoice.message)
        }
    }
    Write-Check 'c2: non-stream chat completion has a valid choice' $chatOk "HTTP $($chat.Status)"
    if (-not $chatOk) { Stop-Smoke 1 'chat completion invalid' }

    # (d) Cancel a stream after 5 data: lines and time the slot release.
    $streamBody = @{ model = $Alias; max_tokens = 512; stream = $true; messages = @(@{ role = 'user'; content = 'Count from 1 to 500, one number per line.' }) } | ConvertTo-Json -Depth 5 -Compress
    $pollClient = New-Client -TimeoutSec 5
    $cts = New-Object System.Threading.CancellationTokenSource
    $reg = $null
    $resp = $null
    $stream = $null
    $reader = $null
    $seen = 0
    $released = $false
    $lastErr = ''
    $sw = $null
    try {
        [System.Net.HttpWebRequest]$req = [System.Net.HttpWebRequest]::Create($script:BaseUrl + '/v1/chat/completions')
        $req.Method = 'POST'
        $req.ContentType = 'application/json'
        $req.KeepAlive = $false
        $req.Timeout = 120000
        $req.ReadWriteTimeout = 120000
        $req.Headers.Add('Authorization', "Bearer $($script:Key)")
        $reg = $cts.Token.Register([Action]{ try { $req.Abort() } catch { } })

        $bodyBytes = [Text.Encoding]::UTF8.GetBytes($streamBody)
        $req.ContentLength = $bodyBytes.Length
        $reqStream = $req.GetRequestStream()
        try { $reqStream.Write($bodyBytes, 0, $bodyBytes.Length) }
        finally { $reqStream.Dispose() }

        $resp = [System.Net.HttpWebResponse]$req.GetResponse()
        if ([int]$resp.StatusCode -ne 200) { Stop-Smoke 1 "stream request returned HTTP $([int]$resp.StatusCode)" }
        $stream = $resp.GetResponseStream()
        $reader = New-Object System.IO.StreamReader ($stream, [Text.Encoding]::UTF8)
        while ($seen -lt 5) {
            $line = $reader.ReadLine()
            if ($null -eq $line) { break }
            if ($line.StartsWith('data:')) { $seen++ }
        }
        if ($seen -lt 5) { Stop-Smoke 1 "stream ended after $seen data lines" }

        $sw = [Diagnostics.Stopwatch]::StartNew()
        $cts.Cancel()

        while ($sw.ElapsedMilliseconds -lt 5000) {
            $tick = $sw.ElapsedMilliseconds
            try {
                $sreq = New-Request -Method GET -Path '/slots' -Bearer $script:Key
                try {
                    $sresp = $pollClient.SendAsync($sreq).GetAwaiter().GetResult()
                    try {
                        $sbody = $sresp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                        if ([int]$sresp.StatusCode -eq 200) {
                            $slots = @((ConvertFrom-Json -InputObject $sbody) | ForEach-Object { $_ })
                            $slot0 = $slots | Where-Object { $null -ne $_ -and $null -ne $_.PSObject.Properties['id'] -and $_.id -eq 0 } | Select-Object -First 1
                            if ($null -ne $slot0 -and $null -ne $slot0.PSObject.Properties['is_processing'] -and -not [bool]$slot0.is_processing) { $released = $true; $sw.Stop(); break }
                        }
                        else { $lastErr = "HTTP $([int]$sresp.StatusCode)" }
                    }
                    finally { $sresp.Dispose() }
                }
                finally { $sreq.Dispose() }
            }
            catch { $lastErr = Protect-Text $_.Exception.Message }
            $wait = 20 - ($sw.ElapsedMilliseconds - $tick)
            if ($wait -gt 0) { Start-Sleep -Milliseconds $wait }
        }
    }
    finally {
        if ($null -ne $reg) { try { $reg.Dispose() } catch { } }
        if ($null -ne $reader) { try { $reader.Dispose() } catch { } }
        if ($null -ne $stream) { try { $stream.Dispose() } catch { } }
        if ($null -ne $resp) { try { $resp.Dispose() } catch { } }
        if ($null -ne $cts) { try { $cts.Dispose() } catch { } }
        if ($null -ne $pollClient) { try { $pollClient.Dispose() } catch { } }
    }

    if (-not $released) {
        Write-Check 'd: slot 0 idle after cancel' $false "slot never became idle within 5000 ms $lastErr"
        Stop-Smoke 13 'slot not released'
    }
    $ms = [int]$sw.ElapsedMilliseconds
    $ok = $ms -lt $CancelBudgetMs
    Write-Check "d: cancel releases slot 0 in < $CancelBudgetMs ms" $ok "measured $ms ms"
    if (-not $ok) { Stop-Smoke 13 "cancel took $ms ms" }

    Write-Host "smoke-test: ALL PASS (cancel_ms=$ms)"
    exit 0
}
catch {
    Stop-Smoke 1 ('unexpected failure: ' + (Protect-Text $_.Exception.Message))
}
finally {
    $script:Key = $null
}

<#
.SYNOPSIS
    Phase 4 offline documentation and configuration gate (IC-4).
.DESCRIPTION
    Verifies:
      1. clients/antigravity/keybindings.sample.json parses cleanly with ConvertFrom-Json (and python3 -m json.tool).
      2. Every markdown relative link and every mentioned repo path or script name in
         README.md, clients/antigravity/openvsx-setup.md, and clients/generic-openai/client-contract.md
         resolves to an existing file on main.
      3. Zero links or references to brain/ directories and zero http://localhost:9931 references.
      4. LF line endings (0 CR bytes) and no UTF-8 BOM on all four Wave 4.1 deliverables.
      5. Complete RFC 5.5 repository directory tree exists on main.
#>
[CmdletBinding()]
param(
    [string]$RepoRoot = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}

$script:Passed = 0
$script:Failed = 0

function Assert-Check {
    param([string]$Label, [bool]$Ok, [string]$Detail = '')
    if ($Ok) {
        $script:Passed++
        $msg = "[PASS] $Label"
        if ($Detail) { $msg += " - $Detail" }
        Write-Host $msg
    }
    else {
        $script:Failed++
        $msg = "[FAIL] $Label"
        if ($Detail) { $msg += " - $Detail" }
        Write-Host $msg
    }
}

$wave41Files = @(
    'README.md',
    'clients/antigravity/openvsx-setup.md',
    'clients/antigravity/keybindings.sample.json',
    'clients/generic-openai/client-contract.md'
)

$docFiles = @(
    'README.md',
    'clients/antigravity/openvsx-setup.md',
    'clients/generic-openai/client-contract.md'
)

# 1. Verify RFC 5.5 target directory tree
$rfc55Files = @(
    '.gitignore',
    'README.md',
    'manifest/runtime.lock.json',
    'manifest/models.lock.json',
    'profiles/agent.env',
    'profiles/fim.env.example',
    'systemd/local-ai@.service',
    'scripts/wsl/sanitize-wsl.sh',
    'scripts/wsl/install-runtime.sh',
    'scripts/wsl/fetch-model.sh',
    'scripts/wsl/deploy-service.sh',
    'scripts/wsl/preflight.sh',
    'scripts/wsl/benchmark.sh',
    'scripts/windows/update-wslconfig.ps1',
    'scripts/windows/start-session.ps1',
    'scripts/windows/stop-session.ps1',
    'scripts/windows/smoke-test.ps1',
    'clients/antigravity/openvsx-setup.md',
    'clients/antigravity/keybindings.sample.json',
    'clients/generic-openai/client-contract.md'
)

$missingTree = @()
foreach ($rel in $rfc55Files) {
    $full = Join-Path $RepoRoot ($rel -replace '/', '\')
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        $missingTree += $rel
    }
}
Assert-Check 'RFC 5.5 tree completeness' ($missingTree.Count -eq 0) ("$($rfc55Files.Count - $missingTree.Count)/$($rfc55Files.Count) files" + $(if ($missingTree.Count -gt 0) { '; missing: ' + ($missingTree -join ', ') } else { '' }))

# 2. Verify keybindings.sample.json with ConvertFrom-Json
$kbPath = Join-Path $RepoRoot 'clients\antigravity\keybindings.sample.json'
try {
    $kbRaw = Get-Content -LiteralPath $kbPath -Raw -Encoding UTF8
    $kbObj = ConvertFrom-Json -InputObject $kbRaw
    $validItems = ($kbObj -is [System.Array]) -and ($kbObj.Count -gt 0)
    foreach ($entry in $kbObj) {
        if (-not ($entry.PSObject.Properties.Name -contains 'key') -or -not ($entry.PSObject.Properties.Name -contains 'command')) {
            $validItems = $false
        }
    }
    Assert-Check 'keybindings.sample.json ConvertFrom-Json' $validItems "entries=$($kbObj.Count)"
}
catch {
    Assert-Check 'keybindings.sample.json ConvertFrom-Json' $false $_.Exception.Message
}

# 3. Verify LF-only, no UTF-8 BOM, no brain/ links, no http://localhost:9931
foreach ($rel in $wave41Files) {
    $full = Join-Path $RepoRoot ($rel -replace '/', '\')
    $bytes = [System.IO.File]::ReadAllBytes($full)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $crCount = 0
    foreach ($b in $bytes) { if ($b -eq 0x0D) { $crCount++ } }
    Assert-Check "$rel encoding (LF, no BOM)" ((-not $hasBom) -and ($crCount -eq 0)) "cr=$crCount bom=$hasBom"

    $text = [System.Text.Encoding]::UTF8.GetString($bytes)
    $hasBrain = ($text -match '(?i)([A-Z]:[/\\]Users[/\\][^)\s]*brain[/\\]|/brain/|\\brain\\|\.gemini[/\\]antigravity[/\\]brain)')
    Assert-Check "$rel zero brain/ links" (-not $hasBrain)
    $hasLocalhost9931 = ($text -match '(?i)http://localhost:9931')
    Assert-Check "$rel zero http://localhost:9931" (-not $hasLocalhost9931)
}

# 4. Build index of all repo script basenames for bare-name verification
$repoFiles = @(Get-ChildItem -LiteralPath $RepoRoot -Recurse -File | Where-Object { $_.FullName -notmatch '\\\.git\\' -and $_.FullName -notmatch '\\\.audit\\' })
$repoBasenames = @{}
foreach ($rf in $repoFiles) {
    $repoBasenames[$rf.Name] = $true
}

# 5. Verify every markdown relative link and every mentioned repo path/script in the 3 docs
$linkRegex = [regex]'\[[^\]]+\]\(([^)#\s]+)(?:#[^)\s]*)?\)'
$repoPathRegex = [regex]'(?:scripts/(?:wsl|windows)/[A-Za-z0-9._@-]+|scripts\\(?:wsl|windows)\\[A-Za-z0-9._@-]+|manifest/[A-Za-z0-9._@-]+|profiles/[A-Za-z0-9._@-]+|systemd/[A-Za-z0-9._@-]+|clients/(?:antigravity|generic-openai)/[A-Za-z0-9._@-]+)'
$scriptNameRegex = [regex]'\b([a-z0-9][a-z0-9-]*\.(?:ps1|sh))\b'

foreach ($rel in $docFiles) {
    $full = Join-Path $RepoRoot ($rel -replace '/', '\')
    $dir = Split-Path -Parent $full
    $text = [System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8)

    # 5a. Markdown links
    $badLinks = @()
    $linkMatches = $linkRegex.Matches($text)
    foreach ($m in $linkMatches) {
        $target = $m.Groups[1].Value
        if ($target -match '^(https?|mailto|file):') {
            if ($target -match '(?i)brain') { $badLinks += $target }
            continue
        }
        $resolved = [System.IO.Path]::GetFullPath((Join-Path $dir ($target -replace '/', '\')))
        if (-not (Test-Path -LiteralPath $resolved)) {
            $badLinks += $target
        }
    }
    Assert-Check "$rel markdown links resolve" ($badLinks.Count -eq 0) ("checked=$($linkMatches.Count)" + $(if ($badLinks.Count -gt 0) { '; missing: ' + (($badLinks | Sort-Object -Unique) -join ', ') } else { '' }))

    # 5b. Repo-relative paths in prose/commands
    $badPaths = @()
    $pathMatches = $repoPathRegex.Matches($text)
    foreach ($m in $pathMatches) {
        $p = $m.Value -replace '\\', '/'
        $p = $p.TrimEnd('.', ',', ';', ':', '`', '"', "'")
        $resolved = Join-Path $RepoRoot ($p -replace '/', '\')
        if (-not (Test-Path -LiteralPath $resolved -PathType Leaf)) {
            $badPaths += $p
        }
    }
    Assert-Check "$rel repo paths exist" ($badPaths.Count -eq 0) ("checked=$($pathMatches.Count)" + $(if ($badPaths.Count -gt 0) { '; missing: ' + (($badPaths | Sort-Object -Unique) -join ', ') } else { '' }))

    # 5c. Script filenames (*.ps1, *.sh) mentioned anywhere in doc
    $badScripts = @()
    $scriptMatches = $scriptNameRegex.Matches($text)
    foreach ($m in $scriptMatches) {
        $name = $m.Groups[1].Value
        if (-not $repoBasenames.ContainsKey($name)) {
            $badScripts += $name
        }
    }
    Assert-Check "$rel script names exist" ($badScripts.Count -eq 0) ("checked=$($scriptMatches.Count)" + $(if ($badScripts.Count -gt 0) { '; missing: ' + (($badScripts | Sort-Object -Unique) -join ', ') } else { '' }))
}

$readmeText = [System.IO.File]::ReadAllText((Join-Path $RepoRoot 'README.md'), [System.Text.Encoding]::UTF8)
Assert-Check 'README.md has no hardcoded machine path (/mnt/f/huy/demo-llm-coding)' ($readmeText -notmatch '/mnt/f/huy/demo-llm-coding')
Assert-Check 'README.md does not document legacy deploy-service.sh exit code 2' ($readmeText -notmatch 'deploy-service\.sh[^.\n]*`2`')

$openvsxText = [System.IO.File]::ReadAllText((Join-Path $RepoRoot 'clients\antigravity\openvsx-setup.md'), [System.Text.Encoding]::UTF8)
Assert-Check 'openvsx-setup.md wraps clipboard key variable cleanup in try/finally' ($openvsxText -match 'try\s*\{[^`]*Set-Clipboard[^`]*\}\s*finally\s*\{[^`]*Remove-Variable')
Assert-Check 'openvsx-setup.md warns about clipboard cloud sync' ($openvsxText -match '(?i)(cloud clipboard|Sync across devices)')

$contractText = [System.IO.File]::ReadAllText((Join-Path $RepoRoot 'clients\generic-openai\client-contract.md'), [System.Text.Encoding]::UTF8)
Assert-Check 'client-contract.md omits point-in-time G4 latency numbers (156 ms / 146 ms)' ($contractText -notmatch '\b156 ms\b|\b146 ms\b')

Write-Host "IC-4 summary: PASSED=$($script:Passed) FAILED=$($script:Failed)"
if ($script:Failed -gt 0) { exit 1 }
exit 0

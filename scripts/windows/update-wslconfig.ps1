[CmdletBinding()]
param(
    [switch]$CheckOnly,
    [switch]$Apply,
    [string]$ConfigPath = (Join-Path $env:USERPROFILE '.wslconfig'),
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$UnexpectedArgs = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ForbiddenKeys = @('networkingMode', 'firewall')
$RequiredRules = @(
    [PSCustomObject]@{ Section = 'general'; Key = 'instanceIdleTimeout'; Value = '-1' }
    [PSCustomObject]@{ Section = 'wsl2';    Key = 'memory';              Value = '48GB' }
    [PSCustomObject]@{ Section = 'wsl2';    Key = 'processors';          Value = '12' }
    [PSCustomObject]@{ Section = 'wsl2';    Key = 'swap';                Value = '8GB' }
    [PSCustomObject]@{ Section = 'wsl2';    Key = 'vmIdleTimeout';       Value = '-1' }
    [PSCustomObject]@{ Section = 'wsl2';    Key = 'localhostForwarding'; Value = 'true' }
)

function Resolve-TargetConfigPath {
    param([string]$PathValue)

    if ([string]::IsNullOrWhiteSpace($PathValue)) {
        throw 'ConfigPath cannot be empty.'
    }

    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($PathValue)
    $fullPath = [System.IO.Path]::GetFullPath($resolved)

    if (Test-Path -LiteralPath $fullPath -PathType Container) {
        throw "ConfigPath points to a directory, expected a file: $fullPath"
    }

    $parentDir = [System.IO.Path]::GetDirectoryName($fullPath)
    if ([string]::IsNullOrEmpty($parentDir) -or -not (Test-Path -LiteralPath $parentDir -PathType Container)) {
        throw "Parent directory does not exist: $parentDir"
    }

    return $fullPath
}

function Read-IniFile {
    param([string]$FullPath)

    $bytes = [System.IO.File]::ReadAllBytes($FullPath)
    if ([Array]::IndexOf($bytes, [byte]0) -ge 0) {
        throw "File contains NUL bytes and is not valid UTF-8 text: $FullPath"
    }

    $offset = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $offset = 3
    }

    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $text = $strictUtf8.GetString($bytes, $offset, $bytes.Length - $offset)

    return [PSCustomObject]@{
        Bytes = $bytes
        Text  = $text
    }
}

function Remove-InlineIniComment {
    param([string]$RawValue)

    $inSingle = $false
    $inDouble = $false
    for ($i = 0; $i -lt $RawValue.Length; $i++) {
        $ch = $RawValue[$i]
        if ($ch -eq [char]"'" -and -not $inDouble) {
            $inSingle = -not $inSingle
        }
        elseif ($ch -eq [char]'"' -and -not $inSingle) {
            $inDouble = -not $inDouble
        }
        elseif (($ch -eq [char]'#' -or $ch -eq [char]';') -and -not $inSingle -and -not $inDouble) {
            if ($i -eq 0 -or [char]::IsWhiteSpace($RawValue[$i - 1])) {
                return $RawValue.Substring(0, $i).Trim()
            }
        }
    }
    return $RawValue.Trim()
}

function ConvertFrom-IniText {
    param([string]$Text)

    $lines = @()
    if ($Text.Length -gt 0) {
        $trimmedEnd = $Text
        if ($trimmedEnd.EndsWith("`r`n")) {
            $trimmedEnd = $trimmedEnd.Substring(0, $trimmedEnd.Length - 2)
        }
        elseif ($trimmedEnd.EndsWith("`n")) {
            $trimmedEnd = $trimmedEnd.Substring(0, $trimmedEnd.Length - 1)
        }
        $lines = [regex]::Split($trimmedEnd, '\r?\n')
    }

    $preamble = New-Object 'System.Collections.Generic.List[string]'
    $sections = New-Object 'System.Collections.Generic.List[object]'
    $currentSection = $null

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $lineNum = $i + 1
        $line = $lines[$i]
        if ($line.IndexOf([char]13) -ge 0) {
            throw "Line ${lineNum}: unexpected carriage return."
        }

        $trimmed = $line.Trim()
        if ($trimmed.Length -eq 0) {
            if ($null -eq $currentSection) {
                $preamble.Add($line)
            }
            else {
                $currentSection.Entries.Add([PSCustomObject]@{
                    Kind    = 'Blank'
                    RawLine = $line
                    Key     = ''
                    Value   = ''
                })
            }
            continue
        }

        if ($trimmed.StartsWith('#') -or $trimmed.StartsWith(';')) {
            if ($null -eq $currentSection) {
                $preamble.Add($line)
            }
            else {
                $currentSection.Entries.Add([PSCustomObject]@{
                    Kind    = 'Comment'
                    RawLine = $line
                    Key     = ''
                    Value   = ''
                })
            }
            continue
        }

        if ($trimmed.StartsWith('[')) {
            if ($trimmed -notmatch '^\[([^\[\]]+)\](?:\s*([#;].*)?)?$') {
                throw "Line ${lineNum}: malformed section header '$trimmed'."
            }
            $secName = $Matches[1].Trim()
            if ([string]::IsNullOrWhiteSpace($secName)) {
                throw "Line ${lineNum}: empty section name."
            }
            $currentSection = [PSCustomObject]@{
                Name       = $secName
                HeaderLine = $line
                Entries    = (New-Object 'System.Collections.Generic.List[object]')
            }
            $sections.Add($currentSection)
            continue
        }

        if ($null -eq $currentSection) {
            throw "Line ${lineNum}: entry outside any [section]: '$trimmed'."
        }

        $eqIndex = $line.IndexOf('=')
        if ($eqIndex -lt 0) {
            throw "Line ${lineNum}: expected 'key=value' or '[section]': '$trimmed'."
        }

        $key = $line.Substring(0, $eqIndex).Trim()
        if ([string]::IsNullOrWhiteSpace($key) -or $key -notmatch '^[A-Za-z0-9_.-]+$') {
            throw "Line ${lineNum}: invalid key name '$key'."
        }

        $value = Remove-InlineIniComment -RawValue ($line.Substring($eqIndex + 1))
        $currentSection.Entries.Add([PSCustomObject]@{
            Kind    = 'Pair'
            RawLine = $line
            Key     = $key
            Value   = $value
        })
    }

    return [PSCustomObject]@{
        Preamble = $preamble
        Sections = $sections
    }
}

function Get-WslConfigViolations {
    param(
        [object]$Document,
        [string[]]$ForbiddenKeys,
        [object[]]$RequiredRules
    )

    $violations = New-Object 'System.Collections.Generic.List[string]'

    foreach ($section in $Document.Sections) {
        foreach ($entry in $section.Entries) {
            if ($entry.Kind -ne 'Pair') {
                continue
            }
            foreach ($forbidden in $ForbiddenKeys) {
                if ($entry.Key -ieq $forbidden) {
                    $violations.Add("Forbidden key '$($entry.Key)=$($entry.Value)' found in [$($section.Name)].")
                    break
                }
            }
        }
    }

    foreach ($rule in $RequiredRules) {
        $matchesList = New-Object 'System.Collections.Generic.List[object]'
        foreach ($section in $Document.Sections) {
            if ($section.Name -ine $rule.Section) {
                continue
            }
            foreach ($entry in $section.Entries) {
                if ($entry.Kind -eq 'Pair' -and $entry.Key -ieq $rule.Key) {
                    $matchesList.Add($entry)
                }
            }
        }

        if ($matchesList.Count -eq 0) {
            $violations.Add("Missing [$($rule.Section)] $($rule.Key)=$($rule.Value).")
        }
        elseif ($matchesList.Count -gt 1) {
            $violations.Add("Duplicate [$($rule.Section)] $($rule.Key) entries found ($($matchesList.Count)); expected single $($rule.Key)=$($rule.Value).")
        }
        else {
            $actual = $matchesList[0]
            if ($actual.Key -cne $rule.Key -or $actual.Value -cne $rule.Value) {
                $violations.Add("Expected [$($rule.Section)] $($rule.Key)=$($rule.Value), found $($actual.Key)=$($actual.Value).")
            }
        }
    }

    return , $violations
}

function ConvertTo-NormalizedIniText {
    param(
        [object]$Document,
        [string[]]$ForbiddenKeys,
        [object[]]$RequiredRules
    )

    $removedKeys = New-Object 'System.Collections.Generic.List[string]'
    $updatedKeys = New-Object 'System.Collections.Generic.List[string]'
    $addedKeys = New-Object 'System.Collections.Generic.List[string]'

    $sectionsCopy = New-Object 'System.Collections.Generic.List[object]'
    foreach ($srcSec in $Document.Sections) {
        $kept = New-Object 'System.Collections.Generic.List[object]'
        foreach ($entry in $srcSec.Entries) {
            $isForbidden = $false
            if ($entry.Kind -eq 'Pair') {
                foreach ($forbidden in $ForbiddenKeys) {
                    if ($entry.Key -ieq $forbidden) {
                        $isForbidden = $true
                        $removedKeys.Add("[$($srcSec.Name)] $($entry.Key)=$($entry.Value)")
                        break
                    }
                }
            }
            if (-not $isForbidden) {
                $kept.Add($entry)
            }
        }
        $sectionsCopy.Add([PSCustomObject]@{
            Name       = $srcSec.Name
            HeaderLine = $srcSec.HeaderLine
            Entries    = $kept
        })
    }

    foreach ($rule in $RequiredRules) {
        $targetSections = New-Object 'System.Collections.Generic.List[object]'
        foreach ($section in $sectionsCopy) {
            if ($section.Name -ieq $rule.Section) {
                $targetSections.Add($section)
            }
        }

        if ($targetSections.Count -eq 0) {
            $newSection = [PSCustomObject]@{
                Name       = $rule.Section
                HeaderLine = "[$($rule.Section)]"
                Entries    = (New-Object 'System.Collections.Generic.List[object]')
            }
            $sectionsCopy.Add($newSection)
            $targetSections.Add($newSection)
        }

        $canonicalLine = "$($rule.Key)=$($rule.Value)"
        $keptFirst = $false

        foreach ($sec in $targetSections) {
            $nextEntries = New-Object 'System.Collections.Generic.List[object]'
            foreach ($entry in $sec.Entries) {
                if ($entry.Kind -eq 'Pair' -and $entry.Key -ieq $rule.Key) {
                    if (-not $keptFirst) {
                        $keptFirst = $true
                        if ($entry.Key -cne $rule.Key -or $entry.Value -cne $rule.Value) {
                            $updatedKeys.Add("[$($rule.Section)] $($entry.Key)=$($entry.Value) -> $canonicalLine")
                        }
                        $nextEntries.Add([PSCustomObject]@{
                            Kind    = 'Pair'
                            RawLine = $canonicalLine
                            Key     = $rule.Key
                            Value   = $rule.Value
                        })
                    }
                    else {
                        $removedKeys.Add("[$($sec.Name)] duplicate $($entry.Key)=$($entry.Value)")
                    }
                }
                else {
                    $nextEntries.Add($entry)
                }
            }
            $sec.Entries = $nextEntries
        }

        if (-not $keptFirst) {
            $firstSec = $targetSections[0]
            $insertAt = $firstSec.Entries.Count
            while ($insertAt -gt 0 -and $firstSec.Entries[$insertAt - 1].Kind -eq 'Blank') {
                $insertAt--
            }
            $firstSec.Entries.Insert($insertAt, [PSCustomObject]@{
                Kind    = 'Pair'
                RawLine = $canonicalLine
                Key     = $rule.Key
                Value   = $rule.Value
            })
            $addedKeys.Add("[$($rule.Section)] $canonicalLine")
        }
    }

    $outLines = New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in $Document.Preamble) {
        $outLines.Add($line)
    }

    for ($i = 0; $i -lt $sectionsCopy.Count; $i++) {
        $sec = $sectionsCopy[$i]
        if ($i -gt 0 -and $outLines.Count -gt 0 -and $outLines[$outLines.Count - 1].Trim().Length -ne 0) {
            $outLines.Add('')
        }
        $outLines.Add($sec.HeaderLine)
        foreach ($entry in $sec.Entries) {
            $outLines.Add($entry.RawLine)
        }
    }

    while ($outLines.Count -gt 0 -and $outLines[$outLines.Count - 1].Trim().Length -eq 0) {
        $outLines.RemoveAt($outLines.Count - 1)
    }

    $normalizedText = ([string]::Join("`r`n", $outLines.ToArray())) + "`r`n"
    return [PSCustomObject]@{
        Text        = $normalizedText
        RemovedKeys = $removedKeys
        UpdatedKeys = $updatedKeys
        AddedKeys   = $addedKeys
    }
}

function New-UniqueBackupPath {
    param([string]$TargetPath)

    $timestamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
    $candidate = "$TargetPath.bak.$timestamp"
    if (-not (Test-Path -LiteralPath $candidate)) {
        return $candidate
    }

    $counter = 1
    while ($true) {
        $nextCandidate = "$candidate.$counter"
        if (-not (Test-Path -LiteralPath $nextCandidate)) {
            return $nextCandidate
        }
        $counter++
    }
}

function Write-TextAtomicallyUtf8NoBom {
    param(
        [string]$TargetPath,
        [string]$Text,
        [bool]$TargetExists
    )

    $parentDir = [System.IO.Path]::GetDirectoryName($TargetPath)
    $tempName = '.wslconfig.tmp.' + $PID + '.' + [Guid]::NewGuid().ToString('N') + '.staging'
    $tempPath = Join-Path $parentDir $tempName
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    try {
        $bytes = $utf8NoBom.GetBytes($Text)
        $fs = New-Object System.IO.FileStream($tempPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try {
            $fs.Write($bytes, 0, $bytes.Length)
            $fs.Flush($true)
        }
        finally {
            $fs.Dispose()
        }
        if ($TargetExists) {
            [System.IO.File]::Replace($tempPath, $TargetPath, [NullString]::Value)
        }
        else {
            [System.IO.File]::Move($tempPath, $TargetPath)
        }
    }
    finally {
        if ([System.IO.File]::Exists($tempPath)) {
            try { [System.IO.File]::Delete($tempPath) } catch { }
        }
    }
}

if ($UnexpectedArgs.Count -gt 0) {
    [Console]::Error.WriteLine("ERROR: Unexpected argument(s): $($UnexpectedArgs -join ' ')")
    exit 12
}
if ($CheckOnly -and $Apply) {
    [Console]::Error.WriteLine('ERROR: Specify either -CheckOnly or -Apply, not both.')
    exit 12
}
if (-not $CheckOnly -and -not $Apply) {
    [Console]::Error.WriteLine('ERROR: Specify one of -CheckOnly or -Apply.')
    exit 12
}

try {
    $fullConfigPath = Resolve-TargetConfigPath -PathValue $ConfigPath
    $fileExists = Test-Path -LiteralPath $fullConfigPath -PathType Leaf

    if ($fileExists) {
        $fileData = Read-IniFile -FullPath $fullConfigPath
        $document = ConvertFrom-IniText -Text $fileData.Text
        $violations = Get-WslConfigViolations -Document $document -ForbiddenKeys $ForbiddenKeys -RequiredRules $RequiredRules
    }
    else {
        $fileData = $null
        $document = [PSCustomObject]@{
            Preamble = (New-Object 'System.Collections.Generic.List[string]')
            Sections = (New-Object 'System.Collections.Generic.List[object]')
        }
        $violations = New-Object 'System.Collections.Generic.List[string]'
        $violations.Add("Config file does not exist: $fullConfigPath")
    }

    if ($CheckOnly) {
        if ($violations.Count -gt 0) {
            Write-Output "NONCOMPLIANT: $fullConfigPath ($($violations.Count) violation(s))"
            foreach ($violation in $violations) {
                Write-Output "  - $violation"
            }
            exit 11
        }
        Write-Output "OK: $fullConfigPath complies with Local AI WSL2 policy."
        exit 0
    }

    if ($fileExists -and $violations.Count -eq 0) {
        Write-Output "OK: $fullConfigPath is already compliant; no changes or backup required."
        exit 0
    }

    $normalized = ConvertTo-NormalizedIniText -Document $document -ForbiddenKeys $ForbiddenKeys -RequiredRules $RequiredRules

    $backupPath = $null
    if ($fileExists) {
        $backupPath = New-UniqueBackupPath -TargetPath $fullConfigPath
        [System.IO.File]::WriteAllBytes($backupPath, $fileData.Bytes)
    }

    Write-TextAtomicallyUtf8NoBom -TargetPath $fullConfigPath -Text $normalized.Text -TargetExists $fileExists

    Write-Output "APPLIED: Normalized $fullConfigPath"
    if ($null -ne $backupPath) {
        Write-Output "  Backup: $backupPath"
    }
    else {
        Write-Output '  Backup: none (created new file)'
    }
    foreach ($item in $normalized.RemovedKeys) {
        Write-Output "  Removed: $item"
    }
    foreach ($item in $normalized.UpdatedKeys) {
        Write-Output "  Updated: $item"
    }
    foreach ($item in $normalized.AddedKeys) {
        Write-Output "  Added: $item"
    }
    exit 0
}
catch {
    $ex = $_.Exception
    [Console]::Error.WriteLine("ERROR: $($ex.Message)")
    $cur = $ex
    while ($null -ne $cur) {
        if ($cur -is [System.UnauthorizedAccessException] -or $cur -is [System.Security.SecurityException]) {
            exit 14
        }
        if ($cur -is [System.IO.IOException]) {
            $hr = $cur.HResult
            if ($hr -eq -2147024784 -or $hr -eq -2147024857) {
                exit 10
            }
        }
        $cur = $cur.InnerException
    }
    exit 12
}

#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('init', 'snapshot', 'bump', 'new-run', 'status')]
    [string]$Action,

    [Parameter(Mandatory)]
    [string]$WorkspaceRoot,

    [string]$PackageDirName = 'task-package',
    [string]$TaskId = '',
    [string]$Version = '',
    [ValidateSet('input', 'scoring', 'input+scoring', 'submission', 'major')]
    [string]$ChangeScope = 'input+scoring',
    [string]$Summary = '',
    [string]$Reason = '',
    [string]$ModelSlug = 'doubao-2.1pro',
    [string]$RunTag = '',
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$utf8NoBom = [Text.UTF8Encoding]::new($false, $true)
$wsRoot = (Resolve-Path -LiteralPath $WorkspaceRoot).Path.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
$pkgRoot = Join-Path $wsRoot $PackageDirName
$versionFile = Join-Path $wsRoot 'VERSION'
$changelogFile = Join-Path $wsRoot 'CHANGELOG.md'
$versionsDir = Join-Path $wsRoot 'versions'
$runsDir = Join-Path $wsRoot 'runs'
$reportsDir = Join-Path $wsRoot 'reports'

function Test-VersionTag([string]$Tag) {
    return ($Tag -match '^v\d+\.\d+(?:\.\d+)?$')
}

function Write-Utf8NoBom([string]$Path, [string]$Text) {
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [IO.File]::WriteAllText($Path, $Text, $utf8NoBom)
}

function Get-FileSha256([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Get-InputTreeHash([string]$InputDir) {
    if (-not (Test-Path -LiteralPath $InputDir -PathType Container)) { return $null }
    $items = @(Get-ChildItem -LiteralPath $InputDir -File -Recurse | ForEach-Object {
        $rel = [IO.Path]::GetRelativePath($InputDir, $_.FullName).Replace('\', '/')
        [PSCustomObject]@{ rel = $rel; key = $rel.ToLowerInvariant(); full = $_.FullName }
    } | Sort-Object key)
    if ($items.Count -eq 0) { return $null }
    $sb = [Text.StringBuilder]::new()
    foreach ($item in $items) {
        $h = Get-FileSha256 $item.full
        [void]$sb.Append($item.rel).Append(':').Append($h).Append("`n")
    }
    $bytes = $utf8NoBom.GetBytes($sb.ToString())
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '').ToLowerInvariant())
    } finally {
        $sha.Dispose()
    }
}

function Read-VersionData([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "VERSION file not found at $Path. Run -Action init first."
    }
    $data = [ordered]@{}
    $lines = Get-Content -LiteralPath $Path -Encoding UTF8
    foreach ($line in $lines) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.TrimStart().StartsWith('#')) { continue }
        $m = [regex]::Match($line, '^\s*([a-zA-Z0-9_]+)\s*[:：]\s*(.*?)\s*$')
        if ($m.Success) { $data[$m.Groups[1].Value] = $m.Groups[2].Value }
    }
    return $data
}

function Write-VersionData([string]$Path, [System.Collections.IDictionary]$Data) {
    $orderedKeys = @(
        'task_id', 'current_version', 'lifecycle_state',
        'input_version', 'input_sha256', 'scoring_version',
        'latest_frozen_snapshot', 'latest_clean_run', 'updated_at'
    )
    $lines = [Collections.Generic.List[string]]::new()
    foreach ($k in $orderedKeys) {
        $val = if ($Data.Contains($k)) { [string]$Data[$k] } else { '' }
        $lines.Add("${k}: $val")
    }
    foreach ($k in $Data.Keys) {
        if ($k -notin $orderedKeys) { $lines.Add("${k}: $($Data[$k])") }
    }
    Write-Utf8NoBom $Path (($lines -join "`n") + "`n")
}

function Update-ManifestVersions {
    param(
        [string]$PackagePath,
        [string]$TargetVersion,
        [string]$PreviousVersion,
        [hashtable]$PreviousHashes,
        [switch]$IsInit
    )
    $manifestPath = Join-Path $PackagePath 'manifest.csv'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) { return }
    $rows = @(Import-Csv -LiteralPath $manifestPath -Encoding UTF8)
    if ($rows.Count -eq 0) { return }
    $existingCols = @($rows[0].PSObject.Properties.Name)
    $updated = [Collections.Generic.List[object]]::new()
    foreach ($row in $rows) {
        $rel = $row.relative_path.Replace('\', '/')
        $full = Join-Path $PackagePath $rel
        $curHash = if (Test-Path -LiteralPath $full -PathType Leaf) { Get-FileSha256 $full } else { '' }
        $prevHash = ''
        if ($PreviousHashes -and $PreviousHashes.ContainsKey($rel)) {
            $prevHash = [string]$PreviousHashes[$rel]
        } elseif ($existingCols -contains 'sha256' -and -not [string]::IsNullOrWhiteSpace($row.sha256)) {
            $prevHash = ([string]$row.sha256).Trim().ToLowerInvariant()
        }
        $prevChanged = ''
        if ($existingCols -contains 'last_changed_version' -and -not [string]::IsNullOrWhiteSpace($row.last_changed_version)) {
            $prevChanged = [string]$row.last_changed_version
        } elseif ($PreviousVersion) {
            $prevChanged = $PreviousVersion
        } else {
            $prevChanged = [string]$row.version
        }
        $lastChanged = if ($IsInit) {
            $TargetVersion
        } elseif ($prevHash -and $curHash -and ($prevHash -ceq $curHash)) {
            $prevChanged
        } else {
            $TargetVersion
        }
        $obj = [ordered]@{}
        foreach ($col in $existingCols) {
            if ($col -eq 'version') { $obj[$col] = $TargetVersion }
            elseif ($col -eq 'last_changed_version') { $obj[$col] = $lastChanged }
            elseif ($col -eq 'sha256') { $obj[$col] = $curHash }
            else { $obj[$col] = $row.$col }
        }
        if ($existingCols -notcontains 'last_changed_version') { $obj['last_changed_version'] = $lastChanged }
        if ($existingCols -notcontains 'sha256') { $obj['sha256'] = $curHash }
        $updated.Add([PSCustomObject]$obj)
    }
    $csvLines = @($updated | ConvertTo-Csv -NoTypeInformation)
    Write-Utf8NoBom $manifestPath (($csvLines -join "`n") + "`n")
}

function Copy-PackageSnapshot {
    param(
        [string]$SourcePackage,
        [string]$TargetVersion,
        [string]$SnapshotReason,
        [System.Collections.IDictionary]$VersionData,
        [switch]$AllowOverwrite
    )
    if (-not (Test-VersionTag $TargetVersion)) { throw "Invalid version tag: $TargetVersion. Expected format like v1.0." }
    $targetDir = Join-Path $versionsDir $TargetVersion
    if (Test-Path -LiteralPath $targetDir) {
        if (-not $AllowOverwrite) {
            throw "Frozen snapshot already exists at $targetDir. Frozen snapshots are immutable; pass -Force only when repairing an unreferenced snapshot."
        }
        Remove-Item -LiteralPath $targetDir -Recurse -Force
    }
    New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
    $excludedTop = @('runs', 'backups', 'versions', 'reports')
    $files = @(Get-ChildItem -LiteralPath $SourcePackage -File -Recurse | Sort-Object FullName)
    $fileHashes = [ordered]@{}
    foreach ($f in $files) {
        $rel = [IO.Path]::GetRelativePath($SourcePackage, $f.FullName).Replace('\', '/')
        $top = ($rel -split '/')[0].ToLowerInvariant()
        if ($top -in $excludedTop) { continue }
        $dest = Join-Path $targetDir $rel
        $destParent = Split-Path -Parent $dest
        if (-not (Test-Path -LiteralPath $destParent -PathType Container)) {
            New-Item -ItemType Directory -Path $destParent -Force | Out-Null
        }
        Copy-Item -LiteralPath $f.FullName -Destination $dest -Force
        $fileHashes[$rel] = Get-FileSha256 $dest
    }
    $inputSha = Get-InputTreeHash (Join-Path $targetDir 'input')
    $meta = [ordered]@{
        version = $TargetVersion
        frozen_at = [DateTimeOffset]::Now.ToString('o')
        reason = $(if ([string]::IsNullOrWhiteSpace($SnapshotReason)) { 'Manual version snapshot' } else { $SnapshotReason })
        input_version = $(if ($VersionData.Contains('input_version')) { $VersionData['input_version'] } else { $TargetVersion })
        input_sha256 = $(if ($inputSha) { $inputSha } else { '' })
        scoring_version = $(if ($VersionData.Contains('scoring_version')) { $VersionData['scoring_version'] } else { $TargetVersion })
        file_count = $fileHashes.Count
        files = $fileHashes
    }
    Write-Utf8NoBom (Join-Path $targetDir 'version-meta.json') (($meta | ConvertTo-Json -Depth 6) + "`n")
    return [PSCustomObject]@{ path = $targetDir; input_sha256 = $inputSha; file_hashes = $fileHashes }
}

function Add-ChangelogEntry {
    param(
        [string]$Path,
        [string]$TargetVersion,
        [string]$Scope,
        [string]$InputVer,
        [string]$InputSha,
        [string]$ScoringVer,
        [string]$EntrySummary,
        [string]$FrozenNote
    )
    $dateStr = [DateTimeOffset]::Now.ToString('yyyy-MM-dd')
    $shortSha = if ($InputSha -and $InputSha.Length -ge 12) { $InputSha.Substring(0, 12) } else { 'none' }
    $cleanSummary = if ([string]::IsNullOrWhiteSpace($EntrySummary)) { '版本迭代更新' } else { $EntrySummary.Replace('|', ' / ') }
    $runImpact = switch ($Scope) {
        'scoring' { '输入指纹未变；既有同指纹干净原始输出可按新评分口径复评（另存 evaluation-on-' + $TargetVersion + '.md，保留旧分）' }
        'submission' { '输入与评分标准未变；既有实测继续有效' }
        default { '输入已变动；旧版盲测对新版输入失效，须开新对话重跑干净盲测' }
    }
    $tableRow = "| $TargetVersion | $dateStr | $Scope | $InputVer | ``$shortSha`` | $ScoringVer | $FrozenNote | $cleanSummary |"
    $detailBlock = @(
        "### $TargetVersion（$dateStr）",
        '',
        "- **变更范围**：``$Scope``",
        "- **输入版本与指纹**：``$InputVer`` / ``$InputSha``",
        "- **评分版本**：``$ScoringVer``",
        "- **核心变更**：$cleanSummary",
        "- **实测影响**：$runImpact",
        ''
    ) -join "`n"

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        $text = @(
            '# 题目版本变更日志（CHANGELOG）',
            '',
            '## 版本总览表',
            '',
            '| 版本 | 日期 | 变更范围 | 输入版本 | 输入指纹前12位 | 评分版本 | 冻结快照 | 核心变更摘要 |',
            '| --- | --- | --- | --- | --- | --- | --- | --- |',
            $tableRow,
            '',
            '## 实跑与版本对齐表',
            '',
            '| Run ID | 实际被测版本 | 对应输入版本 | 输入指纹核验 | 评定所用评分版本 | 模型与配置 | 评级/状态 | 原目录名/备注 |',
            '| --- | --- | --- | --- | --- | --- | --- | --- |',
            '| 待实测 | - | - | - | - | - | 待实测 | - |',
            '',
            '## 分版本详细记录',
            '',
            $detailBlock
        ) -join "`n"
        Write-Utf8NoBom $Path $text
        return
    }

    $content = [IO.File]::ReadAllText($Path, $utf8NoBom)
    # Append row at end of 版本总览表 if present
    $overviewMatch = [regex]::Match($content, '(?s)(## 版本总览表\r?\n\r?\n\|[^\r\n]+\r?\n\|[^\r\n]+\r?\n(?:(?:\|[^\r\n]+\r?\n)*))')
    if ($overviewMatch.Success) {
        $insertAt = $overviewMatch.Index + $overviewMatch.Length
        $content = $content.Insert($insertAt, $tableRow + "`n")
    }
    $detailHeaderMatch = [regex]::Match($content, '(?m)^## 分版本详细记录\r?\n')
    if ($detailHeaderMatch.Success) {
        $insertAt = $detailHeaderMatch.Index + $detailHeaderMatch.Length
        $content = $content.Insert($insertAt, "`n" + $detailBlock)
    } else {
        $content = $content.TrimEnd() + "`n`n## 分版本详细记录`n`n" + $detailBlock
    }
    Write-Utf8NoBom $Path $content
}

switch ($Action) {
    'init' {
        if (-not (Test-Path -LiteralPath $pkgRoot -PathType Container)) {
            throw "Active task package directory not found: $pkgRoot"
        }
        $initVer = if ([string]::IsNullOrWhiteSpace($Version)) { 'v1.0' } else { $Version }
        if (-not (Test-VersionTag $initVer)) { throw "Invalid version tag: $initVer. Expected format like v1.0." }
        if ((Test-Path -LiteralPath $versionFile) -and -not $Force) {
            throw "VERSION already exists at $versionFile. Pass -Force to re-initialize."
        }
        $resolvedTaskId = if ([string]::IsNullOrWhiteSpace($TaskId)) { Split-Path -Leaf $wsRoot } else { $TaskId }
        $inputSha = Get-InputTreeHash (Join-Path $pkgRoot 'input')
        if (-not $inputSha) { throw "No input files found under $(Join-Path $pkgRoot 'input')." }

        foreach ($d in @($versionsDir, $runsDir, $reportsDir)) {
            if (-not (Test-Path -LiteralPath $d -PathType Container)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        }
        Update-ManifestVersions -PackagePath $pkgRoot -TargetVersion $initVer -PreviousVersion '' -PreviousHashes @{} -IsInit

        $data = [ordered]@{
            task_id = $resolvedTaskId
            current_version = $initVer
            lifecycle_state = 'working'
            input_version = $initVer
            input_sha256 = $inputSha
            scoring_version = $initVer
            latest_frozen_snapshot = 'none'
            latest_clean_run = 'none'
            updated_at = [DateTimeOffset]::Now.ToString('o')
        }
        Write-VersionData $versionFile $data
        if (-not (Test-Path -LiteralPath $changelogFile) -or $Force) {
            if (Test-Path -LiteralPath $changelogFile) { Remove-Item -LiteralPath $changelogFile -Force }
            Add-ChangelogEntry -Path $changelogFile -TargetVersion $initVer -Scope 'initial' -InputVer $initVer -InputSha $inputSha -ScoringVer $initVer -EntrySummary $(if ($Summary) { $Summary } else { '初始化单主干工作区与初始基线题包' }) -FrozenNote '待冻结'
        }
        Write-Output "Initialized workspace version control at $wsRoot ($initVer, input_sha256=$inputSha)"
    }

    'snapshot' {
        if (-not (Test-Path -LiteralPath $pkgRoot -PathType Container)) {
            throw "Active task package directory not found: $pkgRoot"
        }
        $data = Read-VersionData $versionFile
        $targetVer = if ([string]::IsNullOrWhiteSpace($Version)) { [string]$data['current_version'] } else { $Version }
        if (-not (Test-VersionTag $targetVer)) { throw "Invalid version tag: $targetVer." }
        $snap = Copy-PackageSnapshot -SourcePackage $pkgRoot -TargetVersion $targetVer -SnapshotReason $Reason -VersionData $data -AllowOverwrite:$Force
        $data['lifecycle_state'] = 'frozen'
        $data['input_sha256'] = $(if ($snap.input_sha256) { $snap.input_sha256 } else { $data['input_sha256'] })
        $data['latest_frozen_snapshot'] = "versions/$targetVer"
        $data['updated_at'] = [DateTimeOffset]::Now.ToString('o')
        Write-VersionData $versionFile $data
        Write-Output "Frozen snapshot saved to $($snap.path) (input_sha256=$($snap.input_sha256))"
    }

    'bump' {
        if (-not (Test-Path -LiteralPath $pkgRoot -PathType Container)) {
            throw "Active task package directory not found: $pkgRoot"
        }
        if (-not (Test-VersionTag $Version)) { throw "Specify a valid target -Version (e.g. v1.2)." }
        $data = Read-VersionData $versionFile
        $oldVer = [string]$data['current_version']
        if ($Version -ceq $oldVer) { throw "Target version $Version equals current_version $oldVer." }

        $oldSnapDir = Join-Path $versionsDir $oldVer
        $prevHashes = @{}
        if (-not (Test-Path -LiteralPath $oldSnapDir -PathType Container)) {
            $autoSnap = Copy-PackageSnapshot -SourcePackage $pkgRoot -TargetVersion $oldVer -SnapshotReason "Auto-frozen before bumping to $Version" -VersionData $data
            $prevHashes = $autoSnap.file_hashes
            $data['latest_frozen_snapshot'] = "versions/$oldVer"
        } else {
            $oldMetaPath = Join-Path $oldSnapDir 'version-meta.json'
            if (Test-Path -LiteralPath $oldMetaPath -PathType Leaf) {
                $oldMeta = Get-Content -LiteralPath $oldMetaPath -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($oldMeta.PSObject.Properties.Name -contains 'files' -and $null -ne $oldMeta.files) {
                    foreach ($prop in $oldMeta.files.PSObject.Properties) { $prevHashes[$prop.Name] = [string]$prop.Value }
                }
            }
        }

        $liveInputSha = Get-InputTreeHash (Join-Path $pkgRoot 'input')
        if (-not $liveInputSha) { throw "No input files found under $(Join-Path $pkgRoot 'input')." }
        $oldInputSha = [string]$data['input_sha256']
        $inputChanged = ($liveInputSha -cne $oldInputSha)

        if ($ChangeScope -in @('scoring', 'submission') -and $inputChanged) {
            throw "input/ files changed on disk (recorded=$oldInputSha, live=$liveInputSha), which conflicts with -ChangeScope $ChangeScope. Use -ChangeScope input, input+scoring, or major."
        }

        $newInputVer = if ($ChangeScope -in @('input', 'input+scoring', 'major')) { $Version } else { [string]$data['input_version'] }
        $newScoringVer = if ($ChangeScope -in @('scoring', 'input+scoring', 'major')) { $Version } else { [string]$data['scoring_version'] }

        Update-ManifestVersions -PackagePath $pkgRoot -TargetVersion $Version -PreviousVersion $oldVer -PreviousHashes $prevHashes

        $data['current_version'] = $Version
        $data['lifecycle_state'] = 'working'
        $data['input_version'] = $newInputVer
        $data['input_sha256'] = $liveInputSha
        $data['scoring_version'] = $newScoringVer
        $data['updated_at'] = [DateTimeOffset]::Now.ToString('o')
        Write-VersionData $versionFile $data

        Add-ChangelogEntry -Path $changelogFile -TargetVersion $Version -Scope $ChangeScope -InputVer $newInputVer -InputSha $liveInputSha -ScoringVer $newScoringVer -EntrySummary $Summary -FrozenNote '待冻结（工作中）'
        Write-Output "Bumped $oldVer -> $Version (scope=$ChangeScope, input_version=$newInputVer, scoring_version=$newScoringVer, input_sha256=$liveInputSha)"
    }

    'new-run' {
        $data = Read-VersionData $versionFile
        $curVer = [string]$data['current_version']
        $inputVer = [string]$data['input_version']
        $scoringVer = [string]$data['scoring_version']
        $liveInputSha = Get-InputTreeHash (Join-Path $pkgRoot 'input')
        if (-not $liveInputSha) { throw "No input files found under $(Join-Path $pkgRoot 'input')." }
        if ($liveInputSha -cne [string]$data['input_sha256']) {
            throw "Live input_sha256 ($liveInputSha) differs from VERSION ($($data['input_sha256'])). Run -Action bump or -Action snapshot before creating a new run."
        }
        $cleanModel = ($ModelSlug.Trim().ToLowerInvariant() -replace '[^a-z0-9._-]+', '-').Trim('-')
        if ([string]::IsNullOrWhiteSpace($cleanModel)) { throw 'ModelSlug cannot be empty.' }
        if (-not (Test-Path -LiteralPath $runsDir -PathType Container)) { New-Item -ItemType Directory -Path $runsDir -Force | Out-Null }

        $maxSeq = 0
        $pattern = '^' + [regex]::Escape($curVer) + '-r(\d+)-'
        foreach ($dir in @(Get-ChildItem -LiteralPath $runsDir -Directory)) {
            $m = [regex]::Match($dir.Name, $pattern)
            if ($m.Success) {
                $n = [int]$m.Groups[1].Value
                if ($n -gt $maxSeq) { $maxSeq = $n }
            }
        }
        $seq = ($maxSeq + 1).ToString('00')
        $tagPart = if ([string]::IsNullOrWhiteSpace($RunTag)) { '' } else { '-' + (($RunTag.Trim().ToLowerInvariant() -replace '[^a-z0-9._-]+', '-').Trim('-')) }
        $runId = "${curVer}-r${seq}-${cleanModel}${tagPart}"
        $runPath = Join-Path $runsDir $runId
        if (Test-Path -LiteralPath $runPath) { throw "Run directory already exists: $runPath" }

        New-Item -ItemType Directory -Path (Join-Path $runPath 'attachments') -Force | Out-Null
        $inputFiles = @(Get-ChildItem -LiteralPath (Join-Path $pkgRoot 'input') -File -Recurse | ForEach-Object {
            '- `' + [IO.Path]::GetRelativePath($pkgRoot, $_.FullName).Replace('\', '/') + '`'
        } | Sort-Object)
        $nowIso = [DateTimeOffset]::Now.ToString('o')
        $recordText = @(
            '# 实跑记录（Run Record）',
            '',
            "- run_id: $runId",
            "- tested_package_version: $curVer",
            "- tested_input_version: $inputVer",
            "- tested_input_sha256: $liveInputSha",
            "- evaluated_scoring_version: $scoringVer",
            '- blind_isolation: clean_blind',
            "- model_and_config: $ModelSlug（待补充推理强度与云电脑配置）",
            "- run_at: $nowIso",
            '- elapsed_time: 未采集',
            '- platform_score: 未采集',
            '- platform_steps: 未采集',
            '- answer_share_link: 未提供',
            '- feedback_link: 未提供',
            '- legacy_folder_name: 无',
            '',
            '## 输入清单核验',
            '',
            "以下输入文件已于创建实跑目录时按 ``input_sha256=$liveInputSha`` 锁定：",
            '',
            ($inputFiles -join "`n"),
            '',
            '## 产物索引',
            '',
            '- 原始回复文本：`raw-output.md`（请将模型原始输出逐字粘贴，不润色）',
            '- 模型输出附件：`attachments/`',
            '- 逐项评分记录：`evaluation.md`',
            '- 痛点归因映射：`painpoint-map.md`（提难归因时按需填写）',
            ''
        ) -join "`n"
        Write-Utf8NoBom (Join-Path $runPath 'run-record.md') $recordText
        Write-Output "Created run directory: $runPath (run_id=$runId, tested_package_version=$curVer, input_sha256=$liveInputSha)"
    }

    'status' {
        $hasVersion = Test-Path -LiteralPath $versionFile -PathType Leaf
        $data = if ($hasVersion) { Read-VersionData $versionFile } else { $null }
        $liveInputSha = Get-InputTreeHash (Join-Path $pkgRoot 'input')
        $hashToVersions = @{}
        $versionToHash = @{}
        if ($liveInputSha) {
            $curTag = if ($data -and $data.Contains('current_version')) { [string]$data['current_version'] } else { 'current' }
            $versionToHash[$curTag] = $liveInputSha
            $hashToVersions[$liveInputSha] = [Collections.Generic.List[string]]::new()
            $hashToVersions[$liveInputSha].Add("$curTag(live)")
        }
        $snapshots = [Collections.Generic.List[object]]::new()
        if (Test-Path -LiteralPath $versionsDir -PathType Container) {
            foreach ($vd in @(Get-ChildItem -LiteralPath $versionsDir -Directory | Sort-Object Name)) {
                $vSha = Get-InputTreeHash (Join-Path $vd.FullName 'input')
                $validName = Test-VersionTag $vd.Name
                if ($vSha) {
                    $versionToHash[$vd.Name] = $vSha
                    if (-not $hashToVersions.ContainsKey($vSha)) { $hashToVersions[$vSha] = [Collections.Generic.List[string]]::new() }
                    $hashToVersions[$vSha].Add($vd.Name)
                }
                $snapshots.Add([PSCustomObject]@{ version = $vd.Name; valid_name = $validName; input_sha256 = $vSha })
            }
        }
        $legacyBackups = @()
        $backupsDir = Join-Path $wsRoot 'backups'
        if (Test-Path -LiteralPath $backupsDir -PathType Container) {
            $legacyBackups = @(Get-ChildItem -LiteralPath $backupsDir -Directory | Select-Object -ExpandProperty Name)
        }
        $runAudit = [Collections.Generic.List[object]]::new()
        if (Test-Path -LiteralPath $runsDir -PathType Container) {
            foreach ($rd in @(Get-ChildItem -LiteralPath $runsDir -Directory | Sort-Object Name)) {
                $recPath = Join-Path $rd.FullName 'run-record.md'
                $nameOk = ($rd.Name -match '^v(\d+\.\d+(?:\.\d+)?)-r\d+-[a-z0-9._-]+$')
                $folderVerMatch = [regex]::Match($rd.Name, '(?i)(v\d+\.\d+(?:\.\d+)?)')
                $folderVer = if ($folderVerMatch.Success) { $folderVerMatch.Groups[1].Value.ToLowerInvariant() } else { '' }
                $declaredVer = ''
                $declaredHash = ''
                if (Test-Path -LiteralPath $recPath -PathType Leaf) {
                    $recText = [IO.File]::ReadAllText($recPath, $utf8NoBom)
                    $m1 = [regex]::Match($recText, '(?m)^\s*-?\s*tested_package_version\s*[:：]\s*([^\r\n]+?)\s*$')
                    if ($m1.Success) { $declaredVer = $m1.Groups[1].Value.Trim() }
                    $m2 = [regex]::Match($recText, '(?m)^\s*-?\s*tested_input_sha256\s*[:：]\s*([0-9a-fA-F]{64})\s*$')
                    if ($m2.Success) { $declaredHash = $m2.Groups[1].Value.ToLowerInvariant() }
                }
                $matchedVers = if ($declaredHash -and $hashToVersions.ContainsKey($declaredHash)) { ($hashToVersions[$declaredHash] -join ',') } else { '' }
                $state = if (-not (Test-Path -LiteralPath $recPath -PathType Leaf)) { 'MISSING_RECORD' }
                    elseif (-not $nameOk) { 'NONSTANDARD_NAME' }
                    elseif ($folderVer -and $declaredVer -and ($folderVer -cne $declaredVer)) { 'VERSION_MISMATCH' }
                    elseif ($declaredHash -and $declaredVer -and $versionToHash.ContainsKey($declaredVer) -and ($versionToHash[$declaredVer] -cne $declaredHash)) { 'HASH_MISMATCH' }
                    else { 'ALIGNED' }
                $runAudit.Add([PSCustomObject]@{
                    folder = $rd.Name
                    folder_ver = $folderVer
                    declared_ver = $declaredVer
                    hash_matches = $matchedVers
                    status = $state
                })
            }
        }
        $summaryObj = [PSCustomObject]@{
            workspace = $wsRoot
            has_version_file = $hasVersion
            current_version = $(if ($data) { $data['current_version'] } else { $null })
            lifecycle_state = $(if ($data) { $data['lifecycle_state'] } else { $null })
            input_version = $(if ($data) { $data['input_version'] } else { $null })
            scoring_version = $(if ($data) { $data['scoring_version'] } else { $null })
            recorded_input_sha256 = $(if ($data) { $data['input_sha256'] } else { $null })
            live_input_sha256 = $liveInputSha
            input_sync = $(if (-not $data) { 'NO_VERSION_FILE' } elseif ($liveInputSha -ceq [string]$data['input_sha256']) { 'IN_SYNC' } else { 'DRIFT_DETECTED' })
            snapshots = @($snapshots.ToArray())
            legacy_backups_found = $legacyBackups
            runs = @($runAudit.ToArray())
        }
        $summaryObj | ConvertTo-Json -Depth 6
    }
}

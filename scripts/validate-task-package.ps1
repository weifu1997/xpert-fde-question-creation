#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$PackageRoot,
    [string]$WorkspaceRoot,
    [string]$ManifestName = 'manifest.csv',
    [switch]$StrictManifestValues,
    [switch]$RequireSubmissionFields,
    [switch]$RequireVersionControl,
    [string]$ReportPath
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = (Resolve-Path -LiteralPath $PackageRoot).Path.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
$prefix = $root + [IO.Path]::DirectorySeparatorChar
$checks = [Collections.Generic.List[object]]::new()
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$pendingSubmissionFields = [Collections.Generic.List[object]]::new()
$submissionChecked = $false
$versionControlChecked = $false
$doubaoMeta = @{ status = ''; run_ref = ''; input_ver = '' }

function Add-Result([string]$Id, [bool]$Passed, [object]$Evidence) {
    $checks.Add([PSCustomObject]@{id=$Id; status=if($Passed){'PASS'}else{'FAIL'}; evidence=$Evidence})
}
function Get-Role([string]$Value) {
    if($Value -match '(?i)golden|scoring|evaluator|评分|标准答案'){return 'answer'}
    if($Value -match '(?i)input|prompt|solver|作答|答题|first.turn'){return 'input'}
    if($Value -match '(?i)model.output|raw.output|模型产出'){return 'run'}
    if($Value -match '(?i)author|作者|审计|^none$'){return 'author'}
    if($Value -match '(?i)review|审阅|index|summary|清单'){return 'metadata'}
    return 'unknown'
}
function Resolve-InPackage([string]$Relative) {
    if ([string]::IsNullOrWhiteSpace($Relative) -or [IO.Path]::IsPathRooted($Relative) -or $Relative -match '(^|[\\/])\.\.([\\/]|$)' -or $Relative.Contains(':')) { return $null }
    $candidate = [IO.Path]::GetFullPath((Join-Path $root $Relative))
    if (-not $candidate.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { return $null }
    # Reparse points may redirect a path outside the package despite lexical containment.
    $node = $candidate
    while ($node -ne $root) {
        if (Test-Path -LiteralPath $node) {
            if (((Get-Item -LiteralPath $node -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return $null }
        }
        $node = Split-Path -Parent $node
    }
    return $candidate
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
        $h = (Get-FileHash -LiteralPath $item.full -Algorithm SHA256).Hash.ToLowerInvariant()
        [void]$sb.Append($item.rel).Append(':').Append($h).Append("`n")
    }
    $bytes = $utf8.GetBytes($sb.ToString())
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '').ToLowerInvariant())
    } finally {
        $sha.Dispose()
    }
}
function Read-KeyValueFile([string]$Path) {
    $data = @{}
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $data }
    foreach ($line in (Get-Content -LiteralPath $Path -Encoding UTF8)) {
        if ([string]::IsNullOrWhiteSpace($line) -or $line.TrimStart().StartsWith('#')) { continue }
        $m = [regex]::Match($line, '^\s*-?\s*([a-zA-Z0-9_]+)\s*[:：]\s*(.*?)\s*$')
        if ($m.Success) { $data[$m.Groups[1].Value] = $m.Groups[2].Value.Trim() }
    }
    return $data
}

$manifest = Resolve-InPackage $ManifestName
if (-not $manifest -or -not (Test-Path -LiteralPath $manifest -PathType Leaf)) { throw 'Manifest missing or path outside package.' }
$null = $utf8.GetString([IO.File]::ReadAllBytes($manifest))
$rows = @(Import-Csv -LiteralPath $manifest -Encoding UTF8)
$required = @('relative_path','version','purpose','audience','platform_slot','exists','open_check','content_check','evidence_location')
$columns = if($rows.Count){@($rows[0].PSObject.Properties.Name)}else{@()}
$missing = @($required | Where-Object {$_ -notin $columns})
Add-Result 'P01-manifest-schema' ($rows.Count -gt 0 -and $missing.Count -eq 0) @{rows=$rows.Count; missing_columns=$missing}
if ($missing.Count -eq 0 -and $rows.Count -gt 0) {
    $issues = [Collections.Generic.List[object]]::new()
    $paths = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $inputCount = 0
    $answerCount = 0
    $manual = [Collections.Generic.List[object]]::new()
    $validContents = @('verified','pending','not_applicable')
    $manifestVersions = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $versionHashIssues = [Collections.Generic.List[object]]::new()
    $hasShaCol = ($columns -contains 'sha256')
    $hasLastChangedCol = ($columns -contains 'last_changed_version') -or ($columns -contains 'file_version')

    foreach ($row in $rows) {
        $relative = $row.relative_path.Replace('\','/')
        $errors = [Collections.Generic.List[string]]::new()
        $path = Resolve-InPackage $relative
        if (-not $paths.Add($relative)) { $errors.Add('Duplicate relative_path.') }
        if (-not $path) { $errors.Add('Absolute, parent traversal, stream or reparse path is disallowed.') }
        elseif (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $errors.Add('File missing.') }
        else {
            $file = Get-Item -LiteralPath $path
            if ($file.Length -eq 0) { $errors.Add('Empty file.') }
            if ($file.Extension -in @('.md','.txt','.csv','.json','.yaml','.yml','.ps1','.html')) {
                try { $null = $utf8.GetString([IO.File]::ReadAllBytes($path)) }
                catch [Text.DecoderFallbackException] { $errors.Add('Invalid UTF-8.') }
                if ($file.Extension -eq '.json') {
                    try { $null = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json }
                    catch { $errors.Add('Invalid JSON.') }
                }
                if ($file.Extension -eq '.csv') {
                    try {
                        $data = @(Import-Csv -LiteralPath $path -Encoding UTF8)
                        if ($data.Count -eq 0) {
                            $rawLines = @(Get-Content -LiteralPath $path -Encoding UTF8 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                            if ($rawLines.Count -eq 0) {
                                $errors.Add('CSV contains no records.')
                            } else {
                                $errors.Add('CSV has header row only with no data records.')
                            }
                        }
                    } catch {
                        # Headerless raw data CSVs (e.g., market message streams) can have duplicate values in row 1
                        # that cause Import-Csv to fail; verify rectangular CSV syntax via TextFieldParser instead.
                        $headerlessParsed = $false
                        $colCount = -1
                        $rowCount = 0
                        try {
                            Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction SilentlyContinue
                            $parser = [Microsoft.VisualBasic.FileIO.TextFieldParser]::new($path, $utf8)
                            try {
                                $parser.TextFieldType = [Microsoft.VisualBasic.FileIO.FieldType]::Delimited
                                $parser.SetDelimiters(',')
                                $parser.HasFieldsEnclosedInQuotes = $true
                                while (-not $parser.EndOfData) {
                                    $fields = $parser.ReadFields()
                                    if ($null -eq $fields -or $fields.Count -eq 0) { continue }
                                    if ($colCount -lt 0) { $colCount = $fields.Count }
                                    elseif ($fields.Count -ne $colCount) { throw "Inconsistent column count at row $($rowCount + 1): expected $colCount, got $($fields.Count)." }
                                    $rowCount++
                                }
                                if ($rowCount -gt 0 -and $colCount -gt 0) {
                                    $headerlessParsed = $true
                                    $manual.Add(@{
                                        file = $relative
                                        field = 'csv_schema'
                                        value = "headerless_or_duplicate_row1_cols=$colCount; rows=$rowCount"
                                        reason = 'Headerless or duplicate-row1 CSV parsed cleanly; verify column definitions are documented in input guide.'
                                    })
                                }
                            } finally {
                                $parser.Dispose()
                            }
                        } catch {
                            $headerlessParsed = $false
                        }
                        if (-not $headerlessParsed) { $errors.Add('Unreadable CSV.') }
                    }
                }
            }
            if ($hasShaCol -and -not [string]::IsNullOrWhiteSpace($row.sha256)) {
                $expectedSha = ([string]$row.sha256).Trim().ToLowerInvariant()
                if ($expectedSha -notmatch '^[0-9a-f]{64}$') {
                    $versionHashIssues.Add(@{ file = $relative; error = "Invalid sha256 format: $expectedSha" })
                } else {
                    $actualSha = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
                    if ($actualSha -cne $expectedSha) {
                        $versionHashIssues.Add(@{ file = $relative; error = "sha256 mismatch (manifest=$expectedSha, disk=$actualSha)" })
                    }
                }
            }
        }
        foreach ($field in @('version','purpose','audience','platform_slot','exists','open_check','content_check','evidence_location')) {
            if ([string]::IsNullOrWhiteSpace($row.$field)) { $errors.Add("Missing $field.") }
        }
        $verTrim = ([string]$row.version).Trim()
        if (-not [string]::IsNullOrWhiteSpace($verTrim)) {
            $null = $manifestVersions.Add($verTrim)
            if ($verTrim -match '^(?i:latest|final|new|current|draft|temp|tmp|todo|tbd|最新|最终|定稿)$') {
                $versionHashIssues.Add(@{ file = $relative; error = "Ambiguous version label is disallowed: $verTrim" })
            }
        }
        if ($row.exists -notmatch '^(?i:true|yes|1|是|存在)$') { $errors.Add('exists must truthfully record local existence.') }
        if ($row.open_check -match '(?i)^(?:failed|unreadable|not_opened|未打开|不可读)$') { $errors.Add('open_check records an uncompleted or failed read.') }
        $top = ($relative -split '/')[0]
        $role = switch ($top) { 'input' {'input'} 'answer' {'answer'} 'author' {'author'} 'runs' {'run'} default {'metadata'} }
        $expectedSlot = switch ($role) {
            'input' { $inputCount++; 'prompt' }
            'answer' { $answerCount++; 'golden_response' }
            'author' { 'none' }
            'run' { 'model_output' }
            default { 'none' }
        }
        $isSubmissionRow = $top -eq 'submission' -or ($columns -contains 'submission_field' -and -not [string]::IsNullOrWhiteSpace($row.submission_field))
        if ($role -eq 'metadata' -and -not $isSubmissionRow -and $relative -notin @($ManifestName,'response.md','README.md','VERSION','CHANGELOG.md')) {
            $errors.Add('Non-metadata deliverable must be under input/answer/author/runs/submission.')
        }
        $audienceRole = if($row.audience -in @('input','answer','author','run','metadata')){$row.audience}else{Get-Role $row.audience}
        $slotRole = Get-Role $row.platform_slot
        if ($isSubmissionRow -and ($role -ne 'metadata' -or $audienceRole -ne 'metadata' -or $row.platform_slot -ne 'none')) {
            $errors.Add('Submission field must be outside input/answer/author/runs and use metadata/none.')
        }
        foreach($mapping in @(@{field='audience';value=$audienceRole},@{field='platform_slot';value=$slotRole})) {
            if($mapping.value -eq 'unknown') {$manual.Add(@{file=$relative;field=$mapping.field;value=$row.($mapping.field);reason='Unrecognized wording: confirm role/slot manually.'})}
            elseif($role -ne 'metadata' -and $mapping.value -ne $role) {$errors.Add("$($mapping.field) conflicts with directory role $role.")}
        }
        if($StrictManifestValues) {
            if ($row.open_check -notin @('readable','previewed')) { $errors.Add('Strict open_check must be readable or previewed.') }
            if ($row.content_check -notin $validContents) { $errors.Add('Strict content_check must be verified, pending or not_applicable.') }
            if ($row.platform_slot -ne $expectedSlot -or $row.audience -ne $role) { $errors.Add('Strict audience/slot must use canonical values.') }
        }
        if ($role -eq 'input' -and ($relative -match '(?i)(?:^|/)(?:golden-response|ideal-steps|rubrics|oracle|evidence-map|difficulty-ledger|qa-record|painpoint-map|run-record|raw-output|doubao-response-evaluation|version-meta|changelog|version)(?:\.[^/]+)?$' -or $relative -match '(?i)^input/(?:backups|versions)/')) {
            $errors.Add('Answer/author/versioning filename included in blind input.')
        }
        if ($errors.Count) { $issues.Add([PSCustomObject]@{file=$relative; errors=@($errors.ToArray())}) }
    }
    Add-Result 'P02-files-paths-isolation' ($issues.Count -eq 0) @($issues.ToArray())
    Add-Result 'P03-input-answer-present' ($inputCount -gt 0 -and $answerCount -gt 0) @{input_rows=$inputCount; answer_rows=$answerCount}
    $unlistedInput = @(Get-ChildItem -LiteralPath $root -File -Recurse | Where-Object {
        $rel = [IO.Path]::GetRelativePath($root,$_.FullName).Replace('\','/')
        $rel.StartsWith('input/',[StringComparison]::OrdinalIgnoreCase) -and -not $paths.Contains($rel)
    } | ForEach-Object {[IO.Path]::GetRelativePath($root,$_.FullName)})
    Add-Result 'P04-blind-input-inventory' ($unlistedInput.Count -eq 0) $unlistedInput
    Add-Result 'P05-metadata-review-status' $true @{manual_review=@($manual.ToArray());note='Unrecognized wording is a manual review item, not evidence of incorrect business content.'}

    $boundRows = @($rows | Where-Object { $columns -contains 'submission_field' -and -not [string]::IsNullOrWhiteSpace($_.submission_field) })
    $submissionChecked = $RequireSubmissionFields.IsPresent -or (Test-Path -LiteralPath (Join-Path $root 'submission')) -or $boundRows.Count -gt 0
    if ($submissionChecked) {
        $fieldMapPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'assets/submission/field-map.json'
        $fieldMap = Get-Content -LiteralPath $fieldMapPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $fieldIssues = [Collections.Generic.List[object]]::new()
        $attachmentIssues = [Collections.Generic.List[string]]::new()
        $fieldValues = @{}
        $fieldFiles = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $actualAttachments = @(Get-ChildItem -LiteralPath $root -File -Recurse | ForEach-Object {
            [IO.Path]::GetRelativePath($root,$_.FullName).Replace('\','/')
        } | Where-Object { $_.StartsWith('answer/attachments/',[StringComparison]::OrdinalIgnoreCase) })
        foreach ($field in $fieldMap.fields) {
            $errors = [Collections.Generic.List[string]]::new()
            $matches = @($boundRows | Where-Object { $_.submission_field -in @($field.id,$field.name) })
            if ($matches.Count -eq 0) { $matches = @($rows | Where-Object { $_.relative_path.Replace('\','/') -eq $field.path }) }
            if ($matches.Count -ne 1) {
                $fieldIssues.Add(@{field=$field.name;errors=@('Exactly one manifest row is required for this submission field.');matches=$matches.Count})
                continue
            }
            $relative = $matches[0].relative_path.Replace('\','/')
            if (-not $fieldFiles.Add($relative)) { $errors.Add('A file cannot represent two submission fields.') }
            if ($matches[0].audience -ne 'metadata' -or $matches[0].platform_slot -ne 'none' -or ($relative -split '/')[0] -in @('input','answer','author','runs')) {
                $errors.Add('Submission field must be separate from blind input, answer and raw output, using metadata/none.')
            }
            $path = Resolve-InPackage $relative
            if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { $errors.Add('Submission field file is missing or outside the package.') }
            else {
                try { $text = $utf8.GetString([IO.File]::ReadAllBytes($path)) }
                catch [Text.DecoderFallbackException] { $text = ''; $errors.Add('Submission field must be readable UTF-8 text.') }
                $statusMatches = [regex]::Matches($text,'(?m)^\s*状态\s*[:：]\s*([^\r\n]+?)\s*$')
                $status = if ($statusMatches.Count -eq 1) { $statusMatches[0].Groups[1].Value.Trim() } else { '' }
                $allowed = switch ($field.kind) {
                    'evaluation' { @('已填写','待实测','待确认') }
                    'network' { @('已填写','待确认') }
                    default { @('已填写','不适用','待确认') }
                }
                if ($status -notin $allowed) { $errors.Add('Exactly one valid status line is required; unfilled templates are not deliverables.') }
                if ($status -in @('待实测','待确认')) { $pendingSubmissionFields.Add(@{field=$field.name;file=$relative;status=$status}) }
                $body = [regex]::Replace($text,'(?m)^\s*(?:#+[^\r\n]*|(?:状态|填写值|附件|难度选择|回答评级|依据实测|对应输入版本|对应题包版本)\s*[:：][^\r\n]*)\s*$','').Trim()
                if ([string]::IsNullOrWhiteSpace($body)) { $errors.Add('A field needs an explanation or pending-evidence reason.') }
                if ($text -match '(?m)^\s*(?:状态|填写值|附件|难度选择|回答评级|依据实测|对应输入版本|对应题包版本)\s*[:：]\s*待填写\s*$') { $errors.Add('Unfilled template value remains.') }
                if ($field.kind -eq 'evaluation') {
                    $doubaoMeta['status'] = $status
                    $diffMatches = [regex]::Matches($text,'(?m)^\s*难度选择\s*[:：]\s*([^\r\n]+?)\s*$')
                    if ($diffMatches.Count -gt 1) { $errors.Add('At most one difficulty selection line is expected.') }
                    elseif ($diffMatches.Count -eq 1) {
                        $diffVal = $diffMatches[0].Groups[1].Value.Trim()
                        $allowedDiff = if ($status -eq '已填写') { @('低','中','高') } else { @('低','中','高','待确认') }
                        if ($diffVal -notin $allowedDiff) { $errors.Add("Invalid difficulty selection: $diffVal") }
                    }
                    $ratingMatches = [regex]::Matches($text,'(?m)^\s*回答评级\s*[:：]\s*([^\r\n]+?)\s*$')
                    if ($ratingMatches.Count -gt 1) { $errors.Add('At most one Doubao rating line is expected.') }
                    elseif ($ratingMatches.Count -eq 1) {
                        $ratingVal = $ratingMatches[0].Groups[1].Value.Trim()
                        $allowedRating = if ($status -eq '已填写') { @('不达标','基本达标','优秀') } else { @('不达标','基本达标','优秀','待实测','待确认') }
                        if ($ratingVal -notin $allowedRating) { $errors.Add("Invalid Doubao rating: $ratingVal") }
                    }
                    $runRefMatch = [regex]::Match($text,'(?m)^\s*依据实测\s*[:：]\s*([^\r\n]+?)\s*$')
                    if ($runRefMatch.Success) {
                        $runRefVal = $runRefMatch.Groups[1].Value.Trim().Trim('`')
                        $doubaoMeta['run_ref'] = $runRefVal
                        if ($status -eq '已填写' -and $runRefVal -in @('待实测','待确认','待填写','无','none')) {
                            $errors.Add("Filled evaluation cannot have pending 依据实测: $runRefVal")
                        }
                    }
                    $inputVerMatch = [regex]::Match($text,'(?m)^\s*对应输入版本\s*[:：]\s*([^\r\n]+?)\s*$')
                    if ($inputVerMatch.Success) {
                        $inputVerVal = $inputVerMatch.Groups[1].Value.Trim().Trim('`')
                        $doubaoMeta['input_ver'] = $inputVerVal
                        if ($status -eq '已填写' -and $inputVerVal -notmatch '^v\d+\.\d+(?:\.\d+)?$') {
                            $errors.Add("Filled evaluation 对应输入版本 must be a valid version tag (e.g. v1.1): $inputVerVal")
                        }
                    }
                }
                if ($field.kind -in @('network','network_time')) {
                    $values = [regex]::Matches($text,'(?m)^\s*填写值\s*[:：]\s*([^\r\n]+?)\s*$')
                    $value = if ($values.Count -eq 1) { $values[0].Groups[1].Value.Trim() } else { '' }
                    $allowedValues = if ($field.kind -eq 'network') { @('是','否') } else { @('是','否','不适用') }
                    if ($status -eq '待确认') { $allowedValues += '待确认' }
                    if ($value -notin $allowedValues) { $errors.Add('Exactly one valid network selection is required.') }
                    $fieldValues[$field.id] = $value
                }
                if ($field.kind -eq 'attachments') {
                    $references = @([regex]::Matches($text,'(?m)^\s*附件\s*[:：]\s*([^\r\n]+?)\s*$') | ForEach-Object { $_.Groups[1].Value.Trim().Replace('\','/') })
                    if ($references.Count -eq 0 -and ($status -ne '不适用' -or $actualAttachments.Count -gt 0)) {
                        $attachmentIssues.Add('Answer attachments require real file references; no-attachment tasks must explain not applicable.')
                    }
                    if ($status -eq '不适用' -and ($references.Count -gt 0 -or $actualAttachments.Count -gt 0)) { $attachmentIssues.Add('Answer attachments exist or are referenced but the field says not applicable.') }
                    foreach ($reference in $references) {
                        $attachmentPath = Resolve-InPackage $reference
                        if (-not $reference.StartsWith('answer/attachments/',[StringComparison]::OrdinalIgnoreCase) -or -not $attachmentPath -or -not (Test-Path -LiteralPath $attachmentPath -PathType Leaf) -or -not $paths.Contains($reference)) {
                            $attachmentIssues.Add("Missing, unlisted or incorrectly placed answer attachment: $reference")
                        }
                    }
                    foreach ($attachment in $actualAttachments) {
                        if ($attachment -notin $references) { $attachmentIssues.Add("Answer attachment absent from submission index: $attachment") }
                    }
                }
            }
            if ($errors.Count -gt 0) { $fieldIssues.Add(@{field=$field.name;file=$relative;errors=@($errors.ToArray())}) }
        }
        Add-Result 'P06-submission-fields' ($fieldIssues.Count -eq 0) @($fieldIssues.ToArray())
        Add-Result 'P07-golden-attachment-index' ($attachmentIssues.Count -eq 0) @($attachmentIssues.ToArray())
        $networkIssues = [Collections.Generic.List[string]]::new()
        if ($fieldValues.ContainsKey('network_required') -and $fieldValues.ContainsKey('network_time_limit')) {
            if ($fieldValues['network_required'] -eq '否' -and $fieldValues['network_time_limit'] -eq '是') { $networkIssues.Add('An offline answer cannot require time-limited online information.') }
            if ($fieldValues['network_required'] -eq '是' -and $fieldValues['network_time_limit'] -eq '不适用') { $networkIssues.Add('An online answer must explicitly select whether its information has a time limit.') }
        }
        Add-Result 'P08-network-consistency' ($networkIssues.Count -eq 0) @($networkIssues.ToArray())
    }

    # P09: Package hygiene and single-trunk version isolation
    $hygieneIssues = [Collections.Generic.List[string]]::new()
    foreach ($forbiddenDir in @('backups', 'versions')) {
        if (Test-Path -LiteralPath (Join-Path $root $forbiddenDir) -PathType Container) {
            $hygieneIssues.Add("Prohibited history directory '$forbiddenDir/' found inside active delivery package; move outside into workspace versions/.")
        }
    }
    $unlistedDeliverables = @(Get-ChildItem -LiteralPath $root -File -Recurse | Where-Object {
        $_.Name -notin @('.DS_Store', 'Thumbs.db')
    } | ForEach-Object {
        [IO.Path]::GetRelativePath($root, $_.FullName).Replace('\', '/')
    } | Where-Object {
        ($_.StartsWith('answer/', [StringComparison]::OrdinalIgnoreCase) -or $_.StartsWith('submission/', [StringComparison]::OrdinalIgnoreCase)) -and -not $paths.Contains($_)
    })
    foreach ($u in $unlistedDeliverables) { $hygieneIssues.Add("Unlisted deliverable file inside active package: $u") }
    Add-Result 'P09-package-hygiene-and-version-isolation' ($hygieneIssues.Count -eq 0) @($hygieneIssues.ToArray())

    # P10: Manifest version consistency and file sha256 verification
    $uniqueManifestVers = @($manifestVersions)
    $versionNote = ''
    if ($uniqueManifestVers.Count -gt 1) {
        if ($StrictManifestValues -or $RequireVersionControl) {
            $versionHashIssues.Add(@{ file = $ManifestName; error = "Manifest version column mixes multiple versions ($($uniqueManifestVers -join ', ')); keep version uniform at current package version and use last_changed_version for file history." })
        } else {
            $versionNote = "Multiple version strings in manifest ($($uniqueManifestVers -join ', ')); confirm package_version in workspace VERSION or align version column."
        }
    }
    Add-Result 'P10-manifest-version-and-hash' ($versionHashIssues.Count -eq 0) @{
        manifest_versions = $uniqueManifestVers
        has_sha256_column = $hasShaCol
        has_last_changed_column = $hasLastChangedCol
        manual_note = $versionNote
        issues = @($versionHashIssues.ToArray())
    }

    # Determine workspace version-control scope
    $parentDir = Split-Path -Parent $root
    $wsRoot = $null
    if (-not [string]::IsNullOrWhiteSpace($WorkspaceRoot)) {
        $wsRoot = (Resolve-Path -LiteralPath $WorkspaceRoot).Path.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
    } elseif ($parentDir -and (Test-Path -LiteralPath (Join-Path $parentDir 'VERSION') -PathType Leaf)) {
        $wsRoot = $parentDir
    } elseif ($RequireVersionControl.IsPresent) {
        if (Test-Path -LiteralPath (Join-Path $root 'VERSION') -PathType Leaf) { $wsRoot = $root }
        elseif ($parentDir) { $wsRoot = $parentDir }
        else { $wsRoot = $root }
    }

    $wsVersionData = @{}
    $liveInputSha = Get-InputTreeHash (Join-Path $root 'input')
    $versionToHash = @{}
    $hashToVersions = @{}
    if ($wsRoot) {
        $versionControlChecked = $true
        $wsIssues = [Collections.Generic.List[string]]::new()
        $verPath = Join-Path $wsRoot 'VERSION'
        $clPath = Join-Path $wsRoot 'CHANGELOG.md'
        if (-not (Test-Path -LiteralPath $verPath -PathType Leaf)) {
            $wsIssues.Add("Workspace VERSION file missing at $verPath.")
        } else {
            $wsVersionData = Read-KeyValueFile $verPath
            foreach ($reqKey in @('current_version', 'input_version', 'input_sha256', 'scoring_version')) {
                if (-not $wsVersionData.ContainsKey($reqKey) -or [string]::IsNullOrWhiteSpace($wsVersionData[$reqKey])) {
                    $wsIssues.Add("VERSION missing required key: $reqKey")
                }
            }
            foreach ($verKey in @('current_version', 'input_version', 'scoring_version')) {
                if ($wsVersionData.ContainsKey($verKey) -and $wsVersionData[$verKey] -notmatch '^v\d+\.\d+(?:\.\d+)?$') {
                    $wsIssues.Add("VERSION $verKey must match v<X.Y>: $($wsVersionData[$verKey])")
                }
            }
            if ($wsVersionData.ContainsKey('current_version') -and $uniqueManifestVers.Count -eq 1 -and $uniqueManifestVers[0] -cne $wsVersionData['current_version']) {
                $wsIssues.Add("VERSION current_version ($($wsVersionData['current_version'])) differs from manifest.csv version ($($uniqueManifestVers[0])).")
            }
            if ($wsVersionData.ContainsKey('input_sha256') -and $liveInputSha) {
                $recSha = $wsVersionData['input_sha256'].ToLowerInvariant()
                if ($recSha -cne $liveInputSha) {
                    $wsIssues.Add("VERSION input_sha256 ($recSha) does not match live input/ tree hash ($liveInputSha); bump or snapshot after editing input/.")
                }
            }
            if ($wsVersionData.ContainsKey('current_version') -and $liveInputSha) {
                $versionToHash[$wsVersionData['current_version']] = $liveInputSha
                if (-not $hashToVersions.ContainsKey($liveInputSha)) { $hashToVersions[$liveInputSha] = [Collections.Generic.List[string]]::new() }
                $hashToVersions[$liveInputSha].Add($wsVersionData['current_version'])
            }
            if ($wsVersionData.ContainsKey('input_version') -and $liveInputSha -and -not $versionToHash.ContainsKey($wsVersionData['input_version'])) {
                $versionToHash[$wsVersionData['input_version']] = $liveInputSha
            }
        }
        if (-not (Test-Path -LiteralPath $clPath -PathType Leaf)) {
            $wsIssues.Add("Workspace CHANGELOG.md missing at $clPath.")
        } elseif ($wsVersionData.ContainsKey('current_version') -and -not [string]::IsNullOrWhiteSpace($wsVersionData['current_version'])) {
            $clText = $utf8.GetString([IO.File]::ReadAllBytes($clPath))
            if (-not $clText.Contains($wsVersionData['current_version'])) {
                $wsIssues.Add("CHANGELOG.md does not record current_version $($wsVersionData['current_version']).")
            }
        }
        $versionsDir = Join-Path $wsRoot 'versions'
        if (Test-Path -LiteralPath $versionsDir -PathType Container) {
            foreach ($vd in @(Get-ChildItem -LiteralPath $versionsDir -Directory)) {
                if ($vd.Name -notmatch '^v\d+\.\d+(?:\.\d+)?$') {
                    $wsIssues.Add("Non-canonical directory under versions/: $($vd.Name) (expected v<X.Y>).")
                }
                $snapSha = Get-InputTreeHash (Join-Path $vd.FullName 'input')
                if ($snapSha) {
                    $versionToHash[$vd.Name] = $snapSha
                    if (-not $hashToVersions.ContainsKey($snapSha)) { $hashToVersions[$snapSha] = [Collections.Generic.List[string]]::new() }
                    if ($vd.Name -notin $hashToVersions[$snapSha]) { $hashToVersions[$snapSha].Add($vd.Name) }
                }
            }
        }
        if (Test-Path -LiteralPath (Join-Path $wsRoot 'backups') -PathType Container) {
            $wsIssues.Add("Legacy backups/ directory still exists at $wsRoot; migrate historical snapshots into versions/v<X.Y>/ and record details in CHANGELOG.md.")
        }
        Add-Result 'P11-workspace-version-sync' ($wsIssues.Count -eq 0) @{
            workspace_root = $wsRoot
            current_version = $(if ($wsVersionData.ContainsKey('current_version')) { $wsVersionData['current_version'] } else { $null })
            input_version = $(if ($wsVersionData.ContainsKey('input_version')) { $wsVersionData['input_version'] } else { $null })
            live_input_sha256 = $liveInputSha
            issues = @($wsIssues.ToArray())
        }
    } else {
        if ($uniqueManifestVers.Count -eq 1 -and $liveInputSha) {
            $versionToHash[$uniqueManifestVers[0]] = $liveInputSha
            $hashToVersions[$liveInputSha] = [Collections.Generic.List[string]]::new()
            $hashToVersions[$liveInputSha].Add($uniqueManifestVers[0])
        }
    }

    # P12: Runs version naming, input-hash alignment and Doubao evaluation freshness
    $runRoots = [Collections.Generic.List[string]]::new()
    if ($wsRoot -and (Test-Path -LiteralPath (Join-Path $wsRoot 'runs') -PathType Container)) {
        $runRoots.Add((Join-Path $wsRoot 'runs'))
    }
    $pkgRuns = Join-Path $root 'runs'
    if ((Test-Path -LiteralPath $pkgRuns -PathType Container) -and ($pkgRuns -notin $runRoots)) {
        $runRoots.Add($pkgRuns)
    }
    if ($runRoots.Count -gt 0 -or $RequireVersionControl.IsPresent) {
        $runIssues = [Collections.Generic.List[object]]::new()
        $checkedRuns = 0
        foreach ($rRoot in $runRoots) {
            foreach ($rDir in @(Get-ChildItem -LiteralPath $rRoot -Directory | Sort-Object Name)) {
                $checkedRuns++
                $rErrors = [Collections.Generic.List[string]]::new()
                $canonicalName = ($rDir.Name -match '^(v\d+\.\d+(?:\.\d+)?)-r\d+-[a-z0-9._-]+$')
                $folderVerMatch = [regex]::Match($rDir.Name, '(?i)(v\d+\.\d+(?:\.\d+)?)')
                $folderVer = if ($folderVerMatch.Success) { $folderVerMatch.Groups[1].Value.ToLowerInvariant() } else { '' }
                if (-not $canonicalName) {
                    $rErrors.Add("Run directory name must match v<X.Y>-r<NN>-<model-slug>[-<tag>], got '$($rDir.Name)'.")
                }
                $recPath = Join-Path $rDir.FullName 'run-record.md'
                if (-not (Test-Path -LiteralPath $recPath -PathType Leaf)) {
                    $rErrors.Add('Missing run-record.md.')
                } else {
                    $recData = Read-KeyValueFile $recPath
                    foreach ($rk in @('tested_package_version', 'tested_input_version', 'tested_input_sha256', 'evaluated_scoring_version')) {
                        if (-not $recData.ContainsKey($rk) -or [string]::IsNullOrWhiteSpace($recData[$rk])) {
                            $rErrors.Add("run-record.md missing field: $rk")
                        }
                    }
                    $testedPkg = if ($recData.ContainsKey('tested_package_version')) { $recData['tested_package_version'] } else { '' }
                    $testedInput = if ($recData.ContainsKey('tested_input_version')) { $recData['tested_input_version'] } else { '' }
                    $testedSha = if ($recData.ContainsKey('tested_input_sha256')) { $recData['tested_input_sha256'].ToLowerInvariant() } else { '' }
                    if ($folderVer -and $testedPkg -and ($folderVer -cne $testedPkg)) {
                        $rErrors.Add("Run folder version prefix '$folderVer' conflicts with tested_package_version '$testedPkg'.")
                    }
                    if ($testedSha -match '^[0-9a-f]{64}$') {
                        if ($testedPkg -and $versionToHash.ContainsKey($testedPkg) -and ($versionToHash[$testedPkg] -cne $testedSha)) {
                            $actualMatch = if ($hashToVersions.ContainsKey($testedSha)) { $hashToVersions[$testedSha] -join ', ' } else { 'unknown' }
                            $rErrors.Add("tested_input_sha256 does not match $testedPkg input (actual matched version: $actualMatch).")
                        } elseif ($testedInput -and $versionToHash.ContainsKey($testedInput) -and ($versionToHash[$testedInput] -cne $testedSha)) {
                            $actualMatch = if ($hashToVersions.ContainsKey($testedSha)) { $hashToVersions[$testedSha] -join ', ' } else { 'unknown' }
                            $rErrors.Add("tested_input_sha256 does not match tested_input_version $testedInput (actual matched version: $actualMatch).")
                        }
                    }
                }
                if ($rErrors.Count -gt 0) {
                    $runIssues.Add(@{ run = $rDir.Name; errors = @($rErrors.ToArray()) })
                }
            }
        }
        if ($submissionChecked -and $doubaoMeta['status'] -eq '已填写') {
            $evalErrors = [Collections.Generic.List[string]]::new()
            $runRef = $doubaoMeta['run_ref']
            $evalInputVer = $doubaoMeta['input_ver']
            if ($RequireVersionControl.IsPresent -and ([string]::IsNullOrWhiteSpace($runRef) -or [string]::IsNullOrWhiteSpace($evalInputVer))) {
                $evalErrors.Add('Filled doubao-response-evaluation.md must specify both 依据实测 and 对应输入版本 under -RequireVersionControl.')
            }
            if (-not [string]::IsNullOrWhiteSpace($runRef)) {
                $normRef = $runRef.Replace('\', '/').TrimEnd('/')
                $candidateWs = if ($wsRoot) { Join-Path $wsRoot $normRef } else { $null }
                $candidatePkg = Join-Path $root $normRef
                $existsWs = ($candidateWs -and (Test-Path -LiteralPath $candidateWs))
                $existsPkg = (Test-Path -LiteralPath $candidatePkg)
                if (-not $existsWs -and -not $existsPkg) {
                    $evalErrors.Add("doubao-response-evaluation.md references non-existent run path: $runRef")
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($evalInputVer) -and $wsVersionData.ContainsKey('input_version') -and ($evalInputVer -cne $wsVersionData['input_version'])) {
                $evalErrors.Add("Stale Doubao evaluation: references input version $evalInputVer, but current VERSION input_version is $($wsVersionData['input_version']). Re-run clean blind test on current input.")
            }
            if ($evalErrors.Count -gt 0) {
                $runIssues.Add(@{ run = 'submission/doubao-response-evaluation.md'; errors = @($evalErrors.ToArray()) })
            }
        }
        Add-Result 'P12-runs-version-alignment' ($runIssues.Count -eq 0) @{
            checked_runs = $checkedRuns
            issues = @($runIssues.ToArray())
        }
    }
}
$report = [PSCustomObject]@{
    checked_at=[DateTimeOffset]::Now.ToString('o'); package_root=$root
    validation_level='Manifest/file/isolation, version/run alignment, and optional submission-field/status/attachment/network checks only. No business correctness, actual model evidence, platform upload or binary visual QA.'
    strict_manifest_values=$StrictManifestValues.IsPresent
    submission_fields_checked=$submissionChecked
    version_control_checked=$versionControlChecked
    pending_submission_fields=@($pendingSubmissionFields.ToArray())
    results=@($checks.ToArray())
}
if ($ReportPath) {
    $absolute = [IO.Path]::GetFullPath($ReportPath)
    $parent = Split-Path -Parent $absolute
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    $report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $absolute -Encoding UTF8
}
$checks | Select-Object id,status | Format-Table -AutoSize
if (@($checks | Where-Object status -eq 'FAIL').Count) { throw 'Task package validation failed; inspect report evidence.' }

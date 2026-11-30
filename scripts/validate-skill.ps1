#requires -Version 7.0
[CmdletBinding()]
param(
    [string]$SkillRoot = (Split-Path -Parent $PSScriptRoot),
    [string]$ReportPath
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = (Resolve-Path -LiteralPath $SkillRoot).Path
$results = [Collections.Generic.List[object]]::new()
function Add-Check {
    param([string]$Id, [string]$Name, [bool]$Passed, [object]$Evidence)
    $results.Add([PSCustomObject]@{
        id = $Id
        check = $Name
        status = $(if ($Passed) { 'PASS' } else { 'FAIL' })
        evidence = $Evidence
    })
}
function Read-Utf8 {
    param([string]$RelativePath)
    Get-Content -LiteralPath (Join-Path $root $RelativePath) -Raw -Encoding UTF8
}

$required = @(
    'SKILL.md', 'agents/openai.yaml',
    'references/prompt-rubric-writing.md', 'references/rubric-and-quality.md',
    'references/source-index.md', 'references/submission-rules.md',
    'references/delivery-and-validation.md', 'references/validation-playbook.md',
    'references/version-management.md',
    'references/task-construction.md', 'references/difficulty-design.md',
    'references/quality-audit.md', 'references/case-patterns.md',
    'references/public-source-research.md', 'references/public-to-workflow.md',
    'evals/evals.json', 'evals/coverage.json', 'evals/trigger-evals.json', 'evals/oracles.json',
    'scripts/validate-task-package.ps1', 'scripts/check-eval-fixtures.ps1', 'scripts/manage-task-version.ps1',
    'references/submission-fields.md', 'assets/submission/field-map.json',
    'assets/versioning/VERSION', 'assets/versioning/CHANGELOG.md', 'assets/versioning/run-record.md'
)
$missing = @($required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_) -PathType Leaf) })
Add-Check 'S01' 'Required entry points exist' ($missing.Count -eq 0) $missing
if ($missing.Count -gt 0) { throw "Required files missing: $($missing -join ', ')" }

$files = @(Get-ChildItem -LiteralPath $root -File -Recurse)
$mdFiles = @($files | Where-Object Extension -eq '.md')
$badEncoding = [Collections.Generic.List[string]]::new()
$badFences = [Collections.Generic.List[string]]::new()
$brokenLinks = [Collections.Generic.List[object]]::new()
$linkCount = 0
$strictUtf8 = [Text.UTF8Encoding]::new($false, $true)
foreach ($file in $files | Where-Object Extension -in @('.md', '.yaml', '.json', '.csv', '.ps1')) {
    try { $null = $strictUtf8.GetString([IO.File]::ReadAllBytes($file.FullName)) }
    catch [Text.DecoderFallbackException] { $badEncoding.Add($file.FullName) }
}
foreach ($file in $mdFiles) {
    $text = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
    if (([regex]::Matches($text, '(?m)^\s*```').Count % 2) -ne 0) { $badFences.Add($file.FullName) }
    foreach ($match in [regex]::Matches($text, '\[[^\]]+\]\(([^)]+)\)')) {
        $target = $match.Groups[1].Value
        if ($target -match '^(?:[a-z][a-z0-9+.-]*:|#|<)') { continue }
        $path = ($target -split '#', 2)[0]
        if ([string]::IsNullOrWhiteSpace($path)) { continue }
        $linkCount++
        $resolved = [IO.Path]::GetFullPath((Join-Path $file.DirectoryName $path))
        if (-not (Test-Path -LiteralPath $resolved)) {
            $brokenLinks.Add([PSCustomObject]@{ file = $file.FullName; target = $target })
        }
    }
}
Add-Check 'S02' 'Strict UTF-8 decoding' ($badEncoding.Count -eq 0) @($badEncoding.ToArray())
Add-Check 'S03' 'Paired Markdown fences (lightweight)' ($badFences.Count -eq 0) @($badFences.ToArray())
Add-Check 'S04' 'Local Markdown link targets' ($brokenLinks.Count -eq 0) ([PSCustomObject]@{ count = $linkCount; broken = @($brokenLinks.ToArray()) })

$skill = Read-Utf8 'SKILL.md'
$frontmatterOk = $skill -match '(?s)\A---\r?\nname: xpert-fde-question-creation\r?\ndescription: [^\r\n]+\r?\nmetadata:\r?\n  short-description: [^\r\n]+\r?\n---'
$refs = @([regex]::Matches($skill, 'references/[a-z-]+\.md') | ForEach-Object Value | Sort-Object -Unique)
$missingRefs = @($refs | Where-Object { -not (Test-Path -LiteralPath (Join-Path $root $_) -PathType Leaf) })
Add-Check 'S05' 'SKILL frontmatter and reference routes' ($frontmatterOk -and $missingRefs.Count -eq 0) ([PSCustomObject]@{ reference_count = $refs.Count; missing = $missingRefs })

$agent = Read-Utf8 'agents/openai.yaml'
$defaultMatch = [regex]::Match($agent, '(?m)^  default_prompt: "([^"\r\n]+)"\r?$')
$default = $defaultMatch.Groups[1].Value
$entryOk = $defaultMatch.Success -and $default.Contains('$xpert-fde-question-creation') -and $default.Contains('先判断') -and $default.Contains('优先使用已有材料') -and $default.Contains('仅在') -and $default.Contains('公开补证')
$entryOk = $entryOk -and ($agent -match '(?m)^  allow_implicit_invocation: true\r?$')
Add-Check 'S06' 'Default entry selects mode before conditional research' $entryOk 'Checks the installed entry text, not runtime routing or complete YAML schema.'

$canonical = Read-Utf8 'references/rubric-and-quality.md'
$writing = Read-Utf8 'references/prompt-rubric-writing.md'
$definitionFields = @([regex]::Matches($canonical, '(?m)^\d+\. \*\*(.+?)\*\*（(.+?)）：') | ForEach-Object { "$($_.Groups[1].Value)|$($_.Groups[2].Value)" })
$template = [regex]::Match($writing, '(?s)平台 Rubric（逐条拆分，按当期表单字段填写）：\s*(.*?)```')
$templateFields = @([regex]::Matches($template.Groups[1].Value, '(?m)^- (.+?)（(.+?)）：') | ForEach-Object { "$($_.Groups[1].Value)|$($_.Groups[2].Value)" })
$expected = @(
    'Rubric 类型|必填', '核心判分点|必填', '达标标准|必填',
    '专业判断说明|必填', '依据来源与位置|必填', '数值与容差|条件必填',
    '合理替代或判定边界|按需填写', 'Gate 候选及原因|每条填写'
)
$fieldOk = (($definitionFields -join "`n") -ceq ($expected -join "`n")) -and (($templateFields -join "`n") -ceq ($expected -join "`n"))
Add-Check 'S07' 'Eight Rubric fields and requiredness match definition/template' $fieldOk ([PSCustomObject]@{ expected = $expected; definition = $definitionFields; template = $templateFields })

$source = Read-Utf8 'references/source-index.md'
$submission = Read-Utf8 'references/submission-rules.md'
$scopeOk = $source.Contains('原消息锚点 / 导出 / 内容哈希') -and $source.Contains('未留存') -and $source.Contains('新批次') -and $source.Contains('不重复追问')
$scopeOk = $scopeOk -and $source.Contains('| 平台项目 ID / 批次 ID | 未留存') -and $source.Contains('| 适用范围 |') -and $source.Contains('| 核验状态 |')
$scopeOk = $scopeOk -and $submission.Contains('历史确认摘要 C1') -and $submission.Contains('新项目或新批次') -and (-not $submission.Contains('在本次修复请求中明确确认'))
Add-Check 'S08' 'Historical confirmation provenance and scope are explicit' $scopeOk 'Static presence check only; does not verify the historical message or actual project applicability.'

$spec = Read-Utf8 'evals/evals.json' | ConvertFrom-Json
$evalIssues = [Collections.Generic.List[string]]::new()
$ids = @($spec.evals | ForEach-Object id)
if ($spec.skill_name -ne 'xpert-fde-question-creation' -or $ids.Count -eq 0 -or @($ids | Sort-Object -Unique).Count -ne $ids.Count) {
    $evalIssues.Add('Skill name or case IDs invalid.')
}
foreach ($case in $spec.evals) {
    if ([string]::IsNullOrWhiteSpace($case.name) -or [string]::IsNullOrWhiteSpace($case.prompt) -or [string]::IsNullOrWhiteSpace($case.expected_output) -or @($case.expectations).Count -eq 0) { $evalIssues.Add("Case $($case.id) lacks name/prompt/expected_output/expectations.") }
    foreach ($relative in $case.files) {
        $resolved = [IO.Path]::GetFullPath((Join-Path $root $relative))
        if (-not $resolved.StartsWith($root + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase) -or -not (Test-Path -LiteralPath $resolved -PathType Leaf)) {
            $evalIssues.Add("Case $($case.id) invalid input: $relative")
        }
        if ($relative -match '(?i)(?:oracles|coverage|trigger-evals|evals)\.json$') { $evalIssues.Add("Case $($case.id) leaks grader metadata: $relative") }
    }
}
Add-Check 'S09' 'Regression specifications and fixture paths are valid' ($evalIssues.Count -eq 0) @($evalIssues.ToArray())

$gateMatch = [regex]::Match($skill,'(?s)\*\*项目规则前置门：\*\*.*?(?=\r?\n\r?\n)')
$gateOk = $gateMatch.Success -and $gateMatch.Value.Contains('references/submission-rules.md') -and $gateMatch.Value.Contains('只做选题') -and $gateMatch.Value.Contains('暂不填写 Rubrics')
$gateOk = $gateOk -and $default.Contains('按指定项目工作时先读适用规则') -and $default.Contains('只选题或只准备输入')
$construction = Read-Utf8 'references/task-construction.md'
$gateOk = $gateOk -and $construction.Contains('仅选题或准备输入') -and $construction.Contains('AI 批量限制')
Add-Check 'S10' 'Project applicability loads before early-stage work' $gateOk 'Static instruction consistency only; eval 4 tests actual routing.'

$audit = Read-Utf8 'references/quality-audit.md'
$bonusFiles = @($skill,$canonical,$writing,$audit)
$bonusOk = @($bonusFiles | Where-Object { -not $_.Contains('加分项说明额外价值即可') }).Count -eq 0
Add-Check 'S11' 'Bonus explanation exception is present in all instruction entries' $bonusOk 'Semantic behavior still requires eval 5; extra-value-only explanation is permitted.'

$coverage = Read-Utf8 'evals/coverage.json' | ConvertFrom-Json
$requiredCapabilities = @('existing_review','local_rubric','propagated_error_scoring','difficulty_diagnosis','scope_lock_single_skill','intrinsic_coupling_and_interactive','feasibility_stop_gate','version_and_run_alignment','project_scope','early_project_routing','bonus_exception','complete_packet_files','submission_field_files','non_settlement_judgment','infeasibility_equivalence','leakage_missing_inputs','public_freezing','threshold_boundaries','batch_distinction')
$coverageIssues = [Collections.Generic.List[string]]::new()
foreach($capability in $requiredCapabilities) {
    $entry = @($coverage.coverage | Where-Object capability -eq $capability)
    if($entry.Count -ne 1 -or @($entry[0].eval_ids).Count -eq 0) { $coverageIssues.Add("Missing/duplicate coverage: $capability"); continue }
    foreach($caseId in $entry[0].eval_ids) { if($caseId -notin $ids){$coverageIssues.Add("Unknown case $caseId in $capability")} }
}
Add-Check 'S12' 'Capability matrix refers to executable cases' ($coverageIssues.Count -eq 0) @($coverageIssues.ToArray())

$triggers = @(Read-Utf8 'evals/trigger-evals.json' | ConvertFrom-Json)
$badTriggers = @($triggers | Where-Object { [string]::IsNullOrWhiteSpace($_.query) -or $_.should_trigger -isnot [bool] })
$positive = @($triggers | Where-Object should_trigger -eq $true).Count
$negative = @($triggers | Where-Object should_trigger -eq $false).Count
Add-Check 'S13' 'Trigger examples include positive and near-miss negative requests' ($badTriggers.Count -eq 0 -and $positive -ge 5 -and $negative -ge 5) @{positive=$positive;negative=$negative;validation='Dataset structure only; no runtime trigger rate measured.'}

$parseIssues = [Collections.Generic.List[object]]::new()
foreach($script in $files | Where-Object Extension -eq '.ps1') {
    $tokens=$null;$parseErrors=$null
    $null=[Management.Automation.Language.Parser]::ParseFile($script.FullName,[ref]$tokens,[ref]$parseErrors)
    if(@($parseErrors).Count){$parseIssues.Add(@{file=$script.FullName;errors=@($parseErrors|ForEach-Object Message)})}
    $scriptText=Get-Content -LiteralPath $script.FullName -Raw -Encoding UTF8
    if(-not $scriptText.Contains('$ErrorActionPreference = ''Stop''')){$parseIssues.Add(@{file=$script.FullName;errors=@('Missing Stop error policy.')})}
}
Add-Check 'S14' 'PowerShell scripts parse and stop on errors' ($parseIssues.Count -eq 0) @($parseIssues.ToArray())

$auditText = Read-Utf8 'references/quality-audit.md'
$propagationText = Read-Utf8 'references/rubric-and-quality.md'
$propagationOk = $auditText.Contains('上游错但下游执行忠实') -and $propagationText.Contains('上游结论错误，但保持后续计算/操作对该结论忠实执行')
$propagationCase = @($spec.evals | Where-Object id -eq 13)
$propagationOk = $propagationOk -and $propagationCase.Count -eq 1 -and $coverage.coverage.capability -contains 'propagated_error_scoring'
Add-Check 'S15' 'Rubric guidance and propagated-error regression stay linked' $propagationOk 'Static coverage link only; actual case score is stored separately.'

$difficulty = Read-Utf8 'references/difficulty-design.md'
$submissionText = Read-Utf8 'references/submission-rules.md'
$difficultyCoverage = @($coverage.coverage | Where-Object capability -eq 'difficulty_diagnosis')
$difficultyCaseCount = if ($difficultyCoverage.Count -eq 1) { @($difficultyCoverage[0].eval_ids | Where-Object { $_ -in $ids }).Count } else { 0 }
$scopeMappingOk = $construction.Contains('作者侧范围卡和覆盖表') -and $construction.Contains('申报 Skill → 核心工作动作')
$difficultyOk = $skill.Contains('申报 Skill') -and $scopeMappingOk
$difficultyOk = $difficultyOk -and $difficulty.Contains('可选的难度诊断方法') -and $difficulty.Contains('没有通用模型分数线')
$difficultyOk = $difficultyOk -and $submissionText.Contains('本地诊断') -and $submissionText.Contains('正式门槛分开记录')
$difficultyOk = $difficultyOk -and ($difficultyCaseCount -ge 1)
Add-Check 'S16' 'Difficulty diagnosis separates skill scope, local evidence and platform gates' $difficultyOk ([PSCustomObject]@{coverage_cases=@($difficultyCoverage | ForEach-Object eval_ids);scope_mapping=$scopeMappingOk;static_only=$true})

$scopeCoverage = @($coverage.coverage | Where-Object capability -eq 'scope_lock_single_skill')
$scopeCaseCount = if ($scopeCoverage.Count -eq 1) { @($scopeCoverage[0].eval_ids | Where-Object { $_ -in $ids }).Count } else { 0 }
$scopeGuide = Read-Utf8 'references/task-construction.md'
$scopeRubric = Read-Utf8 'references/rubric-and-quality.md'
$scopeAudit = Read-Utf8 'references/quality-audit.md'
$scopeLockOk = $scopeGuide.Contains('范围卡至少填写') -and $scopeGuide.Contains('移除测试')
$scopeLockOk = $scopeLockOk -and $scopeRubric.Contains('Rubric 与目标能力对齐') -and $scopeRubric.Contains('必要前置')
$scopeLockOk = $scopeLockOk -and $scopeAudit.Contains('范围对齐') -and $scopeAudit.Contains('独立相邻能力')
$scopeLockOk = $scopeLockOk -and $scopeGuide.Contains('仅因多个环节汇入同一决定，不足以把相邻能力纳入单项 Skill')
$scopeLockOk = $scopeLockOk -and $scopeGuide.Contains('仅声称它与最终结果有关不算证据') -and $scopeGuide.Contains('从作答输入中移除')
$scopeLockOk = $scopeLockOk -and ($scopeCaseCount -ge 2)
Add-Check 'S17' 'Single-skill scope lock resists expansion and transfers across domains' $scopeLockOk ([PSCustomObject]@{coverage_cases=@($scopeCoverage | ForEach-Object eval_ids);static_only=$true})

$casePatterns = Read-Utf8 'references/case-patterns.md'
$deliveryText = Read-Utf8 'references/delivery-and-validation.md'
$pkgScript = Read-Utf8 'scripts/validate-task-package.ps1'
$intrinsicOk = $skill.Contains('区分内置耦合维度与独立相邻任务') -and $scopeGuide.Contains('内置耦合分析维度') -and $scopeRubric.Contains('高阶权衡与仿真类题目的判分边界') -and $casePatterns.Contains('交互式只读仿真与渐进式诊断')
$stopGateOk = $skill.Contains('可行性与任务形态止损门') -and $difficulty.Contains('早期可行性止损检查') -and $submissionText.Contains('并存模板冲突')
$headerlessOk = $deliveryText.Contains('无表头原始 CSV') -and $pkgScript.Contains('TextFieldParser') -and $pkgScript.Contains('headerless_or_duplicate_row1')
$s18Cases = (@($coverage.coverage | Where-Object capability -in @('intrinsic_coupling_and_interactive','feasibility_stop_gate') | ForEach-Object eval_ids) | Where-Object { $_ -in $ids }).Count
Add-Check 'S18' 'Intrinsic coupling, interactive simulation, stop-gate and headerless CSV support stay aligned' ($intrinsicOk -and $stopGateOk -and $headerlessOk -and $s18Cases -ge 2) ([PSCustomObject]@{intrinsic=$intrinsicOk;stop_gate=$stopGateOk;headerless_csv=$headerlessOk;eval_count=$s18Cases;static_only=$true})

$submissionGuide = Read-Utf8 'references/submission-fields.md'
$fieldMap = Read-Utf8 'assets/submission/field-map.json' | ConvertFrom-Json
$fieldMapIssues = [Collections.Generic.List[string]]::new()
$expectedNames = @('提示词附件长附件必要性说明1','理想回复附件','理想回复附件长附件必要性说明2','豆包工作任务模式（2.1 Pro）回答评价','是否需要联网','联网信息是否有时间限制')
if (@($fieldMap.fields).Count -ne 6 -or @($fieldMap.fields.id | Sort-Object -Unique).Count -ne 6 -or @($fieldMap.fields.path | Sort-Object -Unique).Count -ne 6 -or ($fieldMap.fields.name -join '|') -cne ($expectedNames -join '|')) { $fieldMapIssues.Add('Six unique field IDs, file paths and canonical names are required.') }
foreach ($field in $fieldMap.fields) {
    $templateRelative = 'assets/' + $field.path
    $templatePath = Join-Path $root $templateRelative
    if ($field.path -notmatch '^submission/[a-z-]+\.md$' -or $field.kind -notin @('necessity','attachments','evaluation','network','network_time') -or -not (Test-Path -LiteralPath $templatePath -PathType Leaf)) {
        $fieldMapIssues.Add("Invalid or missing template: $templateRelative")
        continue
    }
    $templateText = Read-Utf8 $templateRelative
    if (-not $templateText.StartsWith('# ' + $field.name) -or -not $submissionGuide.Contains($field.name) -or -not $submissionGuide.Contains($field.path) -or -not $skill.Contains($field.name) -or -not $submission.Contains($field.name)) { $fieldMapIssues.Add("Field name or file route is inconsistent: $($field.id)") }
}
if (-not $deliveryText.Contains('submission-fields.md') -or -not $auditText.Contains('submission-fields.md') -or -not $construction.Contains('submission-fields.md') -or -not $pkgScript.Contains('RequireSubmissionFields') -or -not $pkgScript.Contains('field-map.json')) { $fieldMapIssues.Add('Submission field generation, audit and package validation must share the field routes.') }
Add-Check 'S19' 'Submission fields have matching entry routes, real templates and package checks' ($fieldMapIssues.Count -eq 0) @($fieldMapIssues.ToArray())

$expectedSections = @('作业内容栏','理想执行与理想回复栏','评分标准栏','豆包工作任务模式（2.1 Pro）栏','补充要求栏')
$expectedPlatformFields = @(
    '提示词', '提示词附件', '提示词附件长附件必要性说明1',
    '理想执行步骤（Ideal Steps）', '理想回复文本（golden response）', '理想回复附件', '理想回复附件长附件必要性说明2',
    '评分标准（rubrics）', '难度选择', '豆包工作任务模式（2.1 Pro）回答评级', '豆包工作任务模式（2.1 Pro）回答评价',
    '是否需要联网', '联网信息是否有时间限制'
)
$disallowedPlatformFields = @(
    '本 Task 对应的 Skill 能力（多选）', '提示词长附件必要性说明1',
    '豆包工作任务模式（2.1 Pro）输出文本', '豆包工作任务模式（2.1 Pro）回答分享链接',
    '豆包工作任务模式（2.1 Pro）回答反馈链接', '豆包工作任务模式（2.1 Pro）输出附件',
    '难度说明', '本题是否需要联网'
)
$mappedSections = @($fieldMap.platform_sections | ForEach-Object name)
$mappedPlatformFields = @($fieldMap.platform_sections | ForEach-Object { $_.fields | ForEach-Object name })
$rubricFieldObj = @($fieldMap.platform_sections | ForEach-Object { $_.fields | Where-Object id -eq 'rubrics' })[0]
$rubricFields = @($rubricFieldObj.subfields)
$rubricTypeOptions = @($rubricFieldObj.rubric_type_options)
$difficultyOptions = @($fieldMap.platform_sections | ForEach-Object { $_.fields | Where-Object id -eq 'difficulty_level' | ForEach-Object options })
$ratingOptions = @($fieldMap.platform_sections | ForEach-Object { $_.fields | Where-Object id -eq 'doubao_rating' | ForEach-Object options })
$presentDisallowed = @($disallowedPlatformFields | Where-Object { $_ -in $mappedPlatformFields })
$platformMapOk = ($mappedSections -join '|' -ceq ($expectedSections -join '|'))
$platformMapOk = $platformMapOk -and (($mappedPlatformFields -join '|') -ceq ($expectedPlatformFields -join '|'))
$platformMapOk = $platformMapOk -and ($presentDisallowed.Count -eq 0)
$platformMapOk = $platformMapOk -and ($rubricFields -join '|' -ceq 'Rubric 类型|核心判分点|达标标准|专业判断说明|依据来源与位置|数值与容差|合理替代或判定边界|Gate 候选及原因')
$platformMapOk = $platformMapOk -and ($rubricTypeOptions -join '|' -ceq '必需项|负向项|加分项')
$platformMapOk = $platformMapOk -and ($difficultyOptions -join '|' -ceq '低|中|高')
$platformMapOk = $platformMapOk -and ($ratingOptions -join '|' -ceq '不达标|基本达标|优秀')
$platformMapOk = $platformMapOk -and $submissionGuide.Contains('xpert-high-economic-task') -and $submissionGuide.Contains('由用户提供的值') -and $submissionGuide.Contains('示例 URL 补位')
$platformMapOk = $platformMapOk -and $submissionGuide.Contains('存在关键事实、计算或专业判断错误，遗漏核心要求，无法直接用于真实工作')
$platformMapOk = $platformMapOk -and $submissionGuide.Contains('主要任务基本完成，核心结论大体正确，但存在非关键遗漏、表达或底稿问题，需要修改后使用')
$platformMapOk = $platformMapOk -and $submissionGuide.Contains('结果完整正确、逻辑清晰、证据充分且可复核，接近或达到真实工作中的 GT 水平')
Add-Check 'S20' 'Platform field map covers exact five submission sections, options and rating criteria' $platformMapOk ([PSCustomObject]@{sections=$mappedSections;fields=$mappedPlatformFields;disallowed_present=$presentDisallowed;rubric_fields=$rubricFields;difficulty_options=$difficultyOptions;rating_options=$ratingOptions})

$versionGuide = Read-Utf8 'references/version-management.md'
$versionScript = Read-Utf8 'scripts/manage-task-version.ps1'
$doubaoTemplate = Read-Utf8 'assets/submission/doubao-response-evaluation.md'
$versionCoverage = @($coverage.coverage | Where-Object capability -eq 'version_and_run_alignment')
$versionCaseCount = if ($versionCoverage.Count -eq 1) { @($versionCoverage[0].eval_ids | Where-Object { $_ -in $ids }).Count } else { 0 }
$s21DocsOk = $skill.Contains('references/version-management.md') -and $skill.Contains('versions/v1.0/') -and $skill.Contains('input_sha256')
$s21DocsOk = $s21DocsOk -and $versionGuide.Contains('versions/v1.0/') -and $versionGuide.Contains('tested_package_version') -and $versionGuide.Contains('legacy_folder_name') -and $versionGuide.Contains('manage-task-version.ps1')
$s21DocsOk = $s21DocsOk -and $deliveryText.Contains('version-management.md') -and $deliveryText.Contains('manage-task-version.ps1') -and $deliveryText.Contains('P12')
$s21DocsOk = $s21DocsOk -and $difficulty.Contains('version-management.md') -and $difficulty.Contains('run-record.md') -and $difficulty.Contains('raw-output.md') -and (-not $difficulty.Contains('runs/<轮次>/'))
$s21DocsOk = $s21DocsOk -and $submissionGuide.Contains('依据实测') -and $submissionGuide.Contains('对应输入版本') -and $doubaoTemplate.Contains('依据实测：待实测') -and $doubaoTemplate.Contains('对应输入版本：待实测')
$s21ScriptsOk = $pkgScript.Contains('P09-package-hygiene-and-version-isolation') -and $pkgScript.Contains('P10-manifest-version-and-hash') -and $pkgScript.Contains('P11-workspace-version-sync') -and $pkgScript.Contains('P12-runs-version-alignment') -and $pkgScript.Contains('RequireVersionControl')
$s21ScriptsOk = $s21ScriptsOk -and $versionScript.Contains("'init'") -and $versionScript.Contains("'snapshot'") -and $versionScript.Contains("'bump'") -and $versionScript.Contains("'new-run'") -and $versionScript.Contains("'status'")
Add-Check 'S21' 'Task version management, unified runs schema, CLI and validator checks stay aligned' ($s21DocsOk -and $s21ScriptsOk -and $versionCaseCount -ge 1) ([PSCustomObject]@{docs_aligned=$s21DocsOk;scripts_aligned=$s21ScriptsOk;coverage_cases=@($versionCoverage | ForEach-Object eval_ids);static_only=$true})

$report = [PSCustomObject]@{
    checked_at = [DateTimeOffset]::Now.ToString('o')
    skill_root = $root
    validation_level = 'Static structure and field consistency only; no professional-answer, model-behavior or platform validation.'
    files_checked = $files.Count
    results = @($results.ToArray())
}
if ($ReportPath) {
    $absoluteReport = [IO.Path]::GetFullPath($ReportPath)
    $parent = Split-Path -Parent $absoluteReport
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    $report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $absoluteReport -Encoding UTF8
}
$results | Select-Object id, status, check | Format-Table -AutoSize
if (@($results | Where-Object status -eq 'FAIL').Count -gt 0) { throw 'Skill static validation failed; inspect the report evidence.' }

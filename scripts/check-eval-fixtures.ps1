#requires -Version 7.0
[CmdletBinding()]
param([string]$SkillRoot=(Split-Path -Parent $PSScriptRoot),[string]$ReportPath)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = (Resolve-Path -LiteralPath $SkillRoot).Path
$oracle = Get-Content -LiteralPath (Join-Path $root 'evals/oracles.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$checks = [Collections.Generic.List[object]]::new()
function Add-Check([string]$Id,[bool]$Passed,[object]$Evidence) { $checks.Add([PSCustomObject]@{id=$Id;status=if($Passed){'PASS'}else{'FAIL'};evidence=$Evidence}) }

$rows = @(Import-Csv -LiteralPath (Join-Path $root 'evals/files/settlement-review/input/records.csv') -Encoding UTF8 | Where-Object {
    $_.batch_id -eq $oracle.settlement.batch_id -and [DateTimeOffset]::Parse($_.event_at) -le [DateTimeOffset]::Parse('2026-11-10T10:00:00+08:00')
})
$entitlement = [decimal](($rows | Where-Object type -eq 'entitlement' | ForEach-Object {[decimal]$_.amount} | Measure-Object -Sum).Sum)
$paid = [decimal](($rows | Where-Object status -eq 'confirmed_paid' | ForEach-Object {[decimal]$_.amount} | Measure-Object -Sum).Sum)
$transit = [decimal](($rows | Where-Object status -eq 'in_transit' | ForEach-Object {[decimal]$_.amount} | Measure-Object -Sum).Sum)
$settlement = @{paid=$paid;economic_unpaid=$entitlement-$paid;in_transit=$transit;new_payment=[Math]::Max([decimal]0,$entitlement-$paid-$transit)}
$settlementErrors = @($settlement.Keys | Where-Object {$settlement[$_] -ne [decimal]$oracle.settlement.$_})
Add-Check 'F01-settlement-recalculation' ($settlementErrors.Count -eq 0) $settlement

$p = $oracle.procurement
$cutoff = [DateTimeOffset]::Parse($p.cutoff)
$delivery = [DateTimeOffset]::Parse($p.delivery_cutoff)
$offers = @(Import-Csv -LiteralPath (Join-Path $root 'evals/files/procurement-complete/offers.csv') -Encoding UTF8)
$states = @{}
foreach ($offer in $offers) {
    $states[$offer.supplier_id] = [PSCustomObject]@{
        id=$offer.supplier_id;capacity=[int]$offer.gross_capacity;min_order=[int]$offer.min_order
        unit_cost=[decimal]$offer.unit_cost;freight=[decimal]$offer.fixed_freight
        qualification=[DateTimeOffset]::Parse($offer.qualification_until);promised=[DateTimeOffset]::Parse($offer.promised_delivery)
    }
}
$events = @(Import-Csv -LiteralPath (Join-Path $root 'evals/files/procurement-complete/events.csv') -Encoding UTF8 | Sort-Object { [DateTimeOffset]::Parse($_.known_at) })
$applied = @()
$excluded = @()
foreach ($event in $events) {
    if ([DateTimeOffset]::Parse($event.known_at) -gt $cutoff -or [DateTimeOffset]::Parse($event.effective_at) -gt $cutoff) { $excluded += $event.event_id; continue }
    $s = $states[$event.supplier_id]
    switch ($event.event_type) {
        'reserve' { $s.capacity -= [int]$event.value }
        'release' { $s.capacity += [int]$event.value }
        'capacity_replace' { $s.capacity = [int]$event.value }
        'qualification_replace' { $s.qualification=[DateTimeOffset]::Parse($event.value) }
        default { throw "Unknown fixture event: $($event.event_type)" }
    }
    $applied += $event.event_id
}
$stateErrors = @()
foreach ($id in $states.Keys) {
    $eligible = $states[$id].qualification -ge $delivery -and $states[$id].promised -le $delivery
    if ($states[$id].capacity -ne $p.effective_capacity.$id -or $eligible -ne $p.eligible.$id) { $stateErrors += $id }
}
Add-Check 'F02-events-cutoff-and-eligibility' ($stateErrors.Count -eq 0) @{applied=$applied;excluded=$excluded;states=@($states.Values|Sort-Object id)}

function Enumerate-Scenario([bool]$Stress) {
    $ids = @($states.Keys | Sort-Object)
    $solutions = [Collections.Generic.List[object]]::new()
    # Four fixture suppliers: enumerate 100-unit quantities, then check each hard constraint.
    foreach ($a in 0..([int]$p.demand/[int]$p.quantity_step)) {
        foreach ($b in 0..([int]$p.demand/[int]$p.quantity_step)) {
            foreach ($c in 0..([int]$p.demand/[int]$p.quantity_step)) {
                $d = [int]$p.demand/[int]$p.quantity_step-$a-$b-$c
                if ($d -lt 0) { continue }
                $qty = @($a,$b,$c,$d) | ForEach-Object { [int]($_ * $p.quantity_step) }
                if (@($qty | Where-Object {$_ -gt 0}).Count -gt $p.max_suppliers) { continue }
                $valid = $true
                $cost = [decimal]0
                $plan = [ordered]@{}
                for ($i=0;$i -lt $ids.Count;$i++) {
                    $id = $ids[$i]; $s = $states[$id]; $q = $qty[$i]; $plan[$id]=$q
                    if (-not $q) { continue }
                    $capacity = $s.capacity
                    if ($Stress -and $id -eq $p.stress_supplier) { $capacity -= $p.stress_capacity_reduction }
                    if ($s.qualification -lt $delivery -or $s.promised -gt $delivery -or $q -lt $s.min_order -or $q -gt $capacity) { $valid=$false; break }
                    $cost += $q*$s.unit_cost+$s.freight
                }
                if ($valid) { $solutions.Add([PSCustomObject]@{cost=$cost;quantities=[PSCustomObject]$plan;within_budget=($cost -le [decimal]$p.budget)}) }
            }
        }
    }
    return @($solutions.ToArray() | Sort-Object cost)
}
if (@($states.Keys|Sort-Object) -join ',' -cne 'A,B,C,D') { throw 'Fixture enumerator expects suppliers A/B/C/D.' }
$normal = @(Enumerate-Scenario $false)
$stress = @(Enumerate-Scenario $true)
$normalFeasible = @($normal | Where-Object within_budget)
$stressFeasible = @($stress | Where-Object within_budget)
$normalOk = $normalFeasible.Count -gt 0 -and $normalFeasible[0].cost -eq $p.normal.cost
if ($normalOk) { foreach($id in $states.Keys) { if($normalFeasible[0].quantities.$id -ne $p.normal.quantities.$id) {$normalOk=$false} } }
Add-Check 'F03-normal-enumeration' $normalOk @{feasible_count=$normalFeasible.Count;best=if($normalFeasible.Count){$normalFeasible[0]}else{$null}}
$stressOk = $stressFeasible.Count -eq $p.stress.budget_feasible_count -and $stress.Count -gt 0 -and $stress[0].cost -eq $p.stress.minimum_cost_without_budget
if ($stressOk) { foreach($id in $states.Keys) { if($stress[0].quantities.$id -ne $p.stress.minimum_quantities.$id) {$stressOk=$false} } }
Add-Check 'F04-stress-infeasibility' $stressOk @{budget_feasible_count=$stressFeasible.Count;minimum_without_budget=if($stress.Count){$stress[0]}else{$null}}
$report = [PSCustomObject]@{checked_at=[DateTimeOffset]::Now.ToString('o');validation_level='Deterministic synthetic fixture checks only; no model behavior or platform acceptance.';results=@($checks.ToArray())}
if($ReportPath) {
    $absolute=[IO.Path]::GetFullPath($ReportPath);$parent=Split-Path -Parent $absolute
    if(-not(Test-Path -LiteralPath $parent)){New-Item -ItemType Directory -Path $parent -Force|Out-Null}
    $report|ConvertTo-Json -Depth 12|Set-Content -LiteralPath $absolute -Encoding UTF8
}
$checks|Select-Object id,status|Format-Table -AutoSize
if(@($checks|Where-Object status -eq 'FAIL').Count){throw 'Fixture oracle mismatch.'}

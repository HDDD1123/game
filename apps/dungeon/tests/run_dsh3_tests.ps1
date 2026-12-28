param(
    [string]$Godot = "",
    [string]$Filter = ""
)
# DSH3 个人测试入口：逐个运行 tests/dsh3_*.gd，汇总检查数/失败数/退出码。
# 用法：pwsh -File apps/dungeon/tests/run_dsh3_tests.ps1 -Godot "C:\path\to\Godot_v4.6.3-stable_win64_console.exe"
# 仅控制台运行，不需要显示服务器、不需要窗口；不接触真实玩家存档。
$ErrorActionPreference = "Continue"
$dungeon = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$workspace = (Resolve-Path (Join-Path $dungeon "..\..")).Path
if ($Godot -eq "") {
    if ($env:GODOT_BIN) { $Godot = $env:GODOT_BIN } else { $Godot = "godot" }
}
$appdata = Join-Path $workspace "gd_appdata_ws"
if (-not (Test-Path $appdata)) { New-Item -ItemType Directory -Force -Path $appdata | Out-Null }
$oldAppData = $env:APPDATA
$env:APPDATA = $appdata
$suites = Get-ChildItem (Join-Path $PSScriptRoot "dsh3_*.gd") | Sort-Object Name
$totalChecks = 0; $totalFailures = 0; $badCount = 0; $count = 0
foreach ($t in $suites) {
    if ($Filter -ne "" -and $t.Name -notlike $Filter) { continue }
    $lines = & $Godot --headless --path $dungeon --script ("res://tests/" + $t.Name) 2>&1 | ForEach-Object { "$_" }
    $exit = $LASTEXITCODE
    $summary = $lines | Where-Object { $_ -match "checks, \d+ failures" } | Select-Object -Last 1
    $checks = 0; $failures = 0
    if ($summary -match "(\d+) checks, (\d+) failures") { $checks = [int]$Matches[1]; $failures = [int]$Matches[2] }
    $errs = ($lines | Where-Object { $_ -match "SCRIPT ERROR|Parse Error|FAIL:" }).Count
    if ($errs -gt 0) { $lines | Where-Object { $_ -match "SCRIPT ERROR|Parse Error|FAIL:" } | ForEach-Object { Write-Output ("    " + $_) } }
    $ok = ($exit -eq 0 -and $failures -eq 0 -and $checks -gt 0)
    if (-not $ok) { $badCount += 1 }
    $totalChecks += $checks; $totalFailures += $failures; $count += 1
    Write-Output ("{0} | exit={1} | {2} checks, {3} failures | {4}" -f $t.Name, $exit, $checks, $failures, $(if ($ok) { "ok" } else { "FAIL" }))
}
$env:APPDATA = $oldAppData
Write-Output ("===== DSH3 TOTAL: {0} suites, {1} checks, {2} failures, {3} bad suites =====" -f $count, $totalChecks, $totalFailures, $badCount)
if ($badCount -gt 0 -or $count -eq 0) { exit 1 }

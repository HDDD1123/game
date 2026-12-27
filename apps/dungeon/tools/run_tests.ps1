param(
    [string]$Godot = "",
    [string]$Filter = ""
)
# DSH6 地下城测试入口：逐个运行 tests/test_*.gd，汇总检查数/失败数/退出码。
# 用法（在任意目录）: pwsh -File apps/dungeon/tools/run_tests.ps1
# 注意：本机使用工作区内隔离的 APPDATA（user:// 数据不与 2.1/真实玩家混用）。
$ErrorActionPreference = "Continue"
$dungeon = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$repo = (Resolve-Path (Join-Path $dungeon "..\..")).Path
$workspace = (Resolve-Path (Join-Path $repo "..")).Path
if ($Godot -eq "") {
    $candidate = Join-Path $workspace "godot-tools\godot\Godot_v4.6.3-stable_win64_console.exe"
    if (Test-Path $candidate) { $Godot = $candidate } else { $Godot = "godot" }
}
$appdata = Join-Path $workspace "gd_appdata_ws"
if (-not (Test-Path $appdata)) { New-Item -ItemType Directory -Force -Path $appdata | Out-Null }
$oldAppData = $env:APPDATA
$env:APPDATA = $appdata
$tests = Get-ChildItem (Join-Path $dungeon "tests") -Filter "test_*.gd" | Sort-Object Name
$totalChecks = 0; $totalFailures = 0; $badCount = 0; $count = 0
foreach ($t in $tests) {
    if ($Filter -ne "" -and $t.Name -notlike $Filter) { continue }
    $log = Join-Path $env:TEMP ("dungeon_test_" + $t.BaseName + ".log")
    & $Godot --headless --path $dungeon --script ("res://tests/" + $t.Name) *> $log
    $exit = $LASTEXITCODE
    $summary = Get-Content $log -ErrorAction SilentlyContinue | Where-Object { $_ -match "checks, \d+ failures" } | Select-Object -Last 1
    $checks = 0; $failures = 0
    if ($summary -match "(\d+) checks, (\d+) failures") { $checks = [int]$Matches[1]; $failures = [int]$Matches[2] }
    $totalChecks += $checks; $totalFailures += $failures; $count += 1
    $errs = (Select-String -Path $log -Pattern "SCRIPT ERROR|Parse Error" -ErrorAction SilentlyContinue | Measure-Object).Count
    $flag = if ($exit -ne 0 -or $failures -gt 0 -or $checks -eq 0) { "FAIL" } else { "ok" }
    if ($flag -eq "FAIL") { $badCount += 1 }
    Write-Output ("{0} | exit={1} | {2} checks, {3} failures | script_errors={4} | {5}" -f $t.Name, $exit, $checks, $failures, $errs, $flag)
}
$env:APPDATA = $oldAppData
Write-Output ("===== DUNGEON TOTAL: {0} suites, {1} checks, {2} failures, {3} bad suites =====" -f $count, $totalChecks, $totalFailures, $badCount)
if ($badCount -gt 0) { exit 1 }

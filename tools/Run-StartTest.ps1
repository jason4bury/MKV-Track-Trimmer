<#
    Starts MKV Track Trimmer with tools\Test-Start.ps1 on made-up MKVs (made with ffmpeg in a new %TEMP% folder),
    once in the light look and once in the dark, and prints the TEST lines from its log. Never touches real films.
    -Pictures copies the main window pictures to docs\screenshots (and -CopyTo, such as E:\Downloads).
    Not in the release.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'A console test: coloured pass and fail lines')]
param([switch]$Pictures, [string]$CopyTo = '', [switch]$Keep)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$app = Join-Path (Split-Path -Parent $here) 'src\MKV-Track-Trimmer.ps1'
$failed = 0
foreach ($look in 'Light', 'Dark') {
    $root = Join-Path (Join-Path $env:LOCALAPPDATA 'Temp') ("MttStart-$look-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
    $films = Join-Path $root 'Films'; $data = Join-Path $root 'Data'
    New-Item -ItemType Directory -Path $films, $data | Out-Null
    & (Join-Path $here 'New-TestMkv.ps1') -Root $films | Out-Null
    [ordered]@{ Folder = $films; Look = $look; KeepLanguages = @('eng') } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $data 'settings.json') -Encoding UTF8
    $env:MTT_DATA_DIR = $data; $env:MTT_SELFTEST = Join-Path $here 'Test-Start.ps1'; $env:MTT_LOOK = $look; $env:MTT_AUTO_ANSWER = 'yes'
    $env:MTT_TEST_KEEP = $(if ($Keep) { '1' } else { '' }); $env:MTT_TEST_SHOWPATH = $(if ($Pictures) { 'D:\Films' } else { '' })
    Write-Host "MKV Track Trimmer start test ($look)" -ForegroundColor Cyan
    $p = Start-Process powershell.exe -ArgumentList '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', "`"$app`"" -PassThru
    if (-not $p.WaitForExit(240000)) { Stop-Process -Id $p.Id -Force; Write-Host '  FAIL  It did not finish in 4 minutes' -ForegroundColor Red; $failed++ }
    $log = Join-Path $data 'MKV Track Trimmer.log'
    $lines = if (Test-Path -LiteralPath $log) { @(Get-Content -LiteralPath $log -Encoding UTF8 | Where-Object { $_ -match '  TEST (PASS|FAIL|DONE)' }) } else { @() }
    foreach ($l in $lines) {
        $t = ($l -split '  TEST ', 2)[1]
        Write-Host "  $t" -ForegroundColor $(if ($t -like 'FAIL*') { 'Red' } elseif ($t -like 'DONE*') { 'Cyan' } else { 'Green' })
    }
    $done = $lines | Where-Object { $_ -match 'TEST DONE: (\d+) failed' } | Select-Object -Last 1
    if (-not $done) { Write-Host '  FAIL  The test did not reach its end' -ForegroundColor Red; $failed++; if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 15 } }
    elseif ($done -match 'DONE: (\d+)') { $failed += [int]$Matches[1] }
    if ($Pictures) {
        $shots = Join-Path (Split-Path -Parent $here) 'docs\screenshots'
        $low = $look.ToLower()
        Copy-Item -LiteralPath (Join-Path $data 'shot-main.png') -Destination (Join-Path $shots "main-window-$low.png") -Force
        if ($CopyTo) { Copy-Item -LiteralPath (Join-Path $data 'shot-main.png') -Destination (Join-Path $CopyTo "MKV-Track-Trimmer-$low.png") -Force }
    }
    # This test's own originals from the Recycle Bin, then its folder (pictures and log stay with -Keep).
    $bin = (New-Object -ComObject Shell.Application).Namespace(10)
    foreach ($i in @($bin.Items())) {
        if ([string]$i.ExtendedProperty('System.Recycle.DeletedFrom') -like "$films*") {
            $ip = $i.Path
            Remove-Item -LiteralPath $ip -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath (Join-Path (Split-Path -Parent $ip) ('$I' + (Split-Path -Leaf $ip).Substring(2))) -Force -ErrorAction SilentlyContinue
        }
    }
    if ($Keep) { Write-Host "  (pictures and log in $data)" } else { Remove-Item -LiteralPath $films -Recurse -Force -ErrorAction SilentlyContinue; Write-Host "  (pictures and log in $data)" }
}
foreach ($v in 'MTT_DATA_DIR', 'MTT_SELFTEST', 'MTT_LOOK', 'MTT_AUTO_ANSWER', 'MTT_TEST_KEEP', 'MTT_TEST_SHOWPATH') { Remove-Item "Env:$v" -ErrorAction SilentlyContinue }
Write-Host $(if ($failed) { "$failed failed" } else { 'All passed' }) -ForegroundColor $(if ($failed) { 'Red' } else { 'Green' })
exit $failed

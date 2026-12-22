<#
    Engine tests (not in the release): reading tracks, Quick keep, size maths (over 2 GB, with made-up numbers),
    trimming real made-up MKVs (made by New-TestMkv.ps1 in %TEMP%), the Recycle Bin, Save as a new file,
    a drive with no Recycle Bin, Cancel, files with nothing to remove, and a missing mkvmerge.
        powershell -NoProfile -STA -ExecutionPolicy Bypass -File .\tools\Test-Engine.ps1
    Never touches real films: everything happens in a new folder in %TEMP%.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'A console test: coloured pass and fail lines')]
param([switch]$Keep)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Join-Path (Join-Path $env:LOCALAPPDATA 'Temp') ('MttEngine-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
$env:MTT_DATA_DIR = Join-Path $root 'Data'
$env:MTT_NO_SHOW = '1'
. (Join-Path (Split-Path -Parent $here) 'src\MKV-Track-Trimmer.ps1')
$ErrorActionPreference = 'Stop'

$script:Fails = 0; $script:Passes = 0
function Test-Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { $script:Passes++; Write-Host "  PASS  $What" -ForegroundColor Green }
    else { $script:Fails++; Write-Host "  FAIL  $What  ($Detail)" -ForegroundColor Red }
}
function Read-TestFile([string]$Path) {
    $f = New-Object MkvTrim.MkvFile
    $f.Path = $Path; $f.Name = [IO.Path]::GetFileName($Path); $f.Folder = [IO.Path]::GetDirectoryName($Path); $f.Size = [double](Get-Item -LiteralPath $Path).Length
    $ok = ConvertFrom-MkvJson $f ([MkvTrim.Mkv]::Identify($script:TestExe, $Path, 60000))
    $f.Ready = $ok
    if ($ok) { Set-QuickKeep $f }
    return $f
}
function Invoke-TestTrim($File) {
    $job = Start-TrimFile -File $File -Exe $script:TestExe
    if ($job -is [string]) { return [pscustomobject]@{ Ok = $false; Text = $job; Path = $File.Path } }
    [void]$job.Runner.Wait(120000)
    return (Complete-TrimFile $job)
}
function Find-InRecycleBin([string]$Folder, [string]$Name) {
    $bin = (New-Object -ComObject Shell.Application).Namespace(10)
    foreach ($i in @($bin.Items())) {
        if ($i.Name -like "$([IO.Path]::GetFileNameWithoutExtension($Name))*" -and [string]$i.ExtendedProperty('System.Recycle.DeletedFrom') -eq $Folder) { return $i }
    }
    return $null
}

Write-Host "MKV Track Trimmer engine test in $root" -ForegroundColor Cyan
$script:TestExe = Find-Mkvmerge
Test-Check 'mkvmerge found on this PC' ([bool]$script:TestExe) 'install MKVToolNix'
if (-not $script:TestExe) { exit 1 }
Write-Host "  (mkvmerge $(Get-MkvmergeVersion $script:TestExe))"

# --- Missing mkvmerge -------------------------------------------------------
Test-Check 'Missing mkvmerge gives $null' ($null -eq (Find-Mkvmerge -SettingPath 'Q:\nowhere\mkvmerge.exe' -Places @() -NoPath)) ''
Test-Check 'Settings path to the folder works' ((Find-Mkvmerge -SettingPath (Split-Path -Parent $script:TestExe) -Places @() -NoPath) -eq $script:TestExe) ''
$fake = New-Object MkvTrim.MkvFile; $fake.Path = 'Q:\x.mkv'
Test-Check 'Trimming without mkvmerge says so' ((Start-TrimFile -File $fake -Exe '') -like '*MKVToolNix*') ''
$r = New-Object MkvTrim.Reader; $r.Start('', [string[]]@('Q:\x.mkv'), $true, $false); [void]$r.Finished
for ($i = 0; $i -lt 50 -and -not $r.Finished; $i++) { Start-Sleep -Milliseconds 50 }
$res = @($r.TakeResults())
Test-Check 'Reader without mkvmerge marks files' ($res.Count -eq 1 -and $res[0][2] -eq 'needs MKVToolNix') "$($res | ForEach-Object { $_[2] })"

# --- Size maths over 2 GB (made-up numbers) ---------------------------------
$big = New-Object MkvTrim.MkvFile
$big.Size = 8.5 * 1GB; $big.Seconds = 7200; $big.Ready = $true
foreach ($t in @(@(0, 'video', 'und', 7.0), @(1, 'audio', 'eng', 0.9), @(2, 'audio', 'fre', 0.45), @(3, 'subtitles', 'eng', 0.001), @(4, 'subtitles', 'ger', 0.001))) {
    $tr = New-Object MkvTrim.Track; $tr.Id = $t[0]; $tr.Kind = $t[1]; $tr.Lang = $t[2]; $tr.Bytes = [double]$t[3] * 1GB; $tr.BytesKnown = $true
    $big.Tracks.Add($tr)
}
$big.Tracks[1].WasDefault = $true; $big.Tracks[1].IsDefault = $true
Set-QuickKeep $big
$plan = Get-TrimPlan $big
Test-Check '8.5 GB file: removes French audio and German subs' ($plan.Removed.Count -eq 2 -and -not $big.Tracks[2].Keep -and -not $big.Tracks[4].Keep) "$($plan.Removed.Count)"
Test-Check '8.5 GB file: saves 0.451 GB' ([Math]::Abs($plan.Saved - 0.451 * 1GB) -lt 1) "$($plan.Saved)"
Test-Check '8.5 GB file: new size 8.05 GB' ((Format-Size $plan.NewSize) -eq '8.05 GB') (Format-Size $plan.NewSize)
Test-Check 'Sizes are doubles (no overflow past 4 GB)' ($plan.NewSize -is [double] -and $plan.NewSize -gt [int]::MaxValue * 3.5) "$($plan.NewSize.GetType().Name)"
# A 2.2 GB file whose video size is worked out (no sizes in the file): the sum must not be squeezed into a 32-bit number.
$odd = New-Object MkvTrim.MkvFile; $odd.Size = 2271869762 + 2 * 192000 / 8 * 60
$json = '{"container":{"recognized":true,"type":"Matroska","properties":{"duration":60000000000}},"tracks":[' +
    '{"id":0,"type":"video","codec":"AVC/H.264/MPEG-4p10","properties":{"language":"und","codec_id":"V_MPEG4/ISO/AVC"}},' +
    '{"id":1,"type":"audio","codec":"AAC","properties":{"language":"eng","codec_id":"A_AAC","audio_channels":2,"track_name":"main track AAC 2.0","default_track":true}},' +
    '{"id":2,"type":"audio","codec":"AAC","properties":{"language":"eng","codec_id":"A_AAC","audio_channels":2,"track_name":"commenatary AAC 2.0"}}]}'
$err = ''; try { $ok = ConvertFrom-MkvJson $odd $json } catch { $err = $_.Exception.Message }
Test-Check 'Video size worked out past 2 GB with no error' (-not $err -and $ok -and $odd.Tracks[0].Bytes -gt [int]::MaxValue) "$err $($odd.Tracks[0].Bytes)"
Test-Check 'Misspelt "commenatary" track is a commentary' ($odd.Tracks[2].Commentary -and -not $odd.Tracks[1].Commentary) ''
$odd.Ready = $true; Set-QuickKeep $odd
Test-Check 'Drop commentary removes it' (-not $odd.Tracks[2].Keep -and $odd.Tracks[1].Keep -and (Get-TrimPlan $odd).Needed) ''
$bad = ''
foreach ($n in 'commentary', 'Director''s Commentary', 'commenatary AAC 2.0', 'AAC 2.0  comentary 1', 'Kommentar', 'alt. commentary') { if ($n -notmatch $script:CommentaryNames) { $bad = $n } }
Test-Check 'Misspelt commentary names count as commentary' (-not $bad -and 'Main track' -notmatch $script:CommentaryNames -and 'Community' -notmatch $script:CommentaryNames -and 'Commander' -notmatch $script:CommentaryNames) "$bad"
Test-Check 'Format-Size of 5 GB' ((Format-Size 5368709120) -eq '5.00 GB') (Format-Size 5368709120)
Test-Check 'Format-Size of 25 TB-ish' ((Format-Size (25.5 * 1TB)) -eq '25.50 TB') ''
Test-Check 'Format-Duration 1:52:10' ((Format-Duration 6730) -eq '1:52:10') (Format-Duration 6730)

# --- Language codes ---------------------------------------------------------
Test-Check 'fra counts as fre' ((Get-LangCode 'fra' '') -eq 'fre') ''
Test-Check 'und with ietf en-GB is eng' ((Get-LangCode 'und' 'en-GB') -eq 'eng') ''
Test-Check 'Rule name English only' ((Get-LanguageRuleName) -eq 'English only') (Get-LanguageRuleName)

# --- Real files -------------------------------------------------------------
& (Join-Path $here 'New-TestMkv.ps1') -Root $root -Big | Out-Null
$one = Read-TestFile (Join-Path $root 'Film One (2020).mkv')
Test-Check 'Film One: 7 tracks read' ($one.Tracks.Count -eq 7) "$($one.Tracks.Count)"
Test-Check 'Film One: length about 6 s' ([Math]::Abs($one.Seconds - 6) -lt 0.5) "$($one.Seconds)"
$a = @($one.Tracks | Where-Object Kind -eq 'audio')
Test-Check 'Film One: Japanese is 5.1 and was the default' ($a[0].Lang -eq 'jpn' -and $a[0].CodecText -like '*5.1*' -and $a[0].WasDefault) "$($a[0].Lang) $($a[0].CodecText) $($a[0].WasDefault)"
Test-Check 'Film One: commentary spotted' ($a[2].Commentary -and -not $a[0].Commentary) ''
Test-Check 'English only + drop commentary: keeps video, English audio, English subs' ((@($one.Tracks | Where-Object Keep | ForEach-Object { "$($_.Kind[0])$($_.Lang)" }) -join ',') -eq 'vund,aeng,seng') ((@($one.Tracks | Where-Object Keep | ForEach-Object { "$($_.Kind[0])$($_.Lang)" }) -join ','))
Test-Check 'Default moves to the English audio' ($a[1].IsDefault -and -not $a[0].IsDefault) ''
$script:Settings.RuleOriginal = $true; Set-QuickKeep $one
Test-Check '+ Original language keeps the Japanese audio too' ($a[0].Keep -and $a[1].Keep -and -not $a[2].Keep) ''
$script:Settings.RuleOriginal = $false; $script:Settings.RuleCommentary = $false; Set-QuickKeep $one
Test-Check 'Commentary kept when that chip is off' ($a[2].Keep) ''
$script:Settings.RuleLanguage = $false; Set-QuickKeep $one
Test-Check 'Every chip off keeps everything' (-not (Get-TrimPlan $one).Removed.Count) ''
$script:Settings.RuleLanguage = $true; $script:Settings.RuleCommentary = $true; Set-QuickKeep $one
$args1 = (Get-TrimArgument $one 'X:\out.mkv') -join ' '
Test-Check 'mkvmerge options' ($args1 -like '--gui-mode -o X:\out.mkv --audio-tracks 2 --subtitle-tracks 4 --default-track-flag 2:1 --default-track-flag 4:0 *') $args1

$two = Read-TestFile (Join-Path $root 'Sub\Film Two.mkv')
$ta = @($two.Tracks | Where-Object Kind -eq 'audio')
Test-Check 'Film Two (no English audio): one audio kept anyway' (@($ta | Where-Object Keep).Count -eq 1 -and $ta[0].Keep) ''
Test-Check 'Film Two: forced English subs kept' (@($two.Tracks | Where-Object { $_.Kind -eq 'subtitles' -and $_.Keep -and $_.Forced }).Count -eq 1) ''
$broken = New-Object MkvTrim.MkvFile; $broken.Path = Join-Path $root 'Broken.mkv'
Test-Check 'Broken file is not read' (-not (ConvertFrom-MkvJson $broken ([MkvTrim.Mkv]::Identify($script:TestExe, $broken.Path, 30000))) -and $broken.Error) $broken.Error

$same = Read-TestFile (Join-Path $root 'Already Trimmed.mkv')
Test-Check 'Already trimmed: nothing to remove, skipped' (-not (Get-TrimPlan $same).Needed -and (Start-TrimFile -File $same -Exe $script:TestExe) -eq 'skip') ''

# Folder reader finds the files (and the folder inside), not the work files.
New-Item -ItemType File -Path (Join-Path $root 'Leftover.mkvtrim-partial.mkv') | Out-Null
$rd = New-Object MkvTrim.Reader; $rd.Start($script:TestExe, [string[]]@($root), $false, $true)
for ($i = 0; $i -lt 400 -and -not $rd.Finished; $i++) { Start-Sleep -Milliseconds 50 }
$found = @($rd.TakeFound())
Test-Check 'Reader finds 6 MKV files, in subfolders too, not work files' ($found.Count -eq 6 -and ($found -match 'Film Two') -and -not ($found -match 'partial')) ($found -join '; ')
Remove-Item -LiteralPath (Join-Path $root 'Leftover.mkvtrim-partial.mkv')

# --- Trimming: Recycle Bin ----------------------------------------------------
$before = $one.Size
$res = Invoke-TestTrim $one
Test-Check 'Film One trimmed' ($res.Ok -and $res.Path -eq $one.Path) $res.Text
$after = Read-TestFile $one.Path
Test-Check 'Film One now has 3 tracks' ($after.Tracks.Count -eq 3) "$($after.Tracks.Count)"
Test-Check 'Film One is smaller' ($after.Size -lt $before) "$before -> $($after.Size)"
Test-Check 'Film One: English audio is the default' (@($after.Tracks | Where-Object { $_.Kind -eq 'audio' -and $_.IsDefault -and $_.Lang -eq 'eng' }).Count -eq 1) ''
Test-Check 'Film One now has nothing to remove' (-not (Get-TrimPlan $after).Needed) ''
Test-Check 'No work file left behind' (-not (Get-ChildItem -LiteralPath $root -Filter '*partial*')) ''
Test-Check 'The original went to the Recycle Bin' ([bool](Find-InRecycleBin $root 'Film One (2020).mkv')) 'not in the Recycle Bin'

# Odd names (quotes, &) work through the options file.
$odd = Read-TestFile (Join-Path $root "Odd 'name' & more.mkv")
$res = Invoke-TestTrim $odd
Test-Check "Odd 'name' & more trimmed" ($res.Ok) $res.Text

# --- Save as a new file -------------------------------------------------------
$script:Settings.SaveAsNew = $true
$two = Read-TestFile (Join-Path $root 'Sub\Film Two.mkv')
$res = Invoke-TestTrim $two
Test-Check 'Save as a new file: "(trimmed)" made, original kept' ($res.Ok -and (Test-Path -LiteralPath (Join-Path $root 'Sub\Film Two (trimmed).mkv')) -and (Test-Path -LiteralPath $two.Path)) $res.Text
$script:Settings.SaveAsNew = $false

# --- No Recycle Bin (as on a network drive): the original stays ---------------
$env:MTT_TEST_NO_RECYCLE = '1'
$two = Read-TestFile (Join-Path $root 'Sub\Film Two.mkv')
$res = Invoke-TestTrim $two
Test-Check 'No Recycle Bin: original kept, copy saved' ($res.Ok -and (Test-Path -LiteralPath $two.Path) -and $res.Path -like '*Film Two (trimmed) (2).mkv') $res.Text
Remove-Item Env:MTT_TEST_NO_RECYCLE

# --- Cancel --------------------------------------------------------------------
$bigFile = Read-TestFile (Join-Path $root 'Big One.mkv')
$bigBefore = (Get-Item -LiteralPath $bigFile.Path).Length
$job = Start-TrimFile -File $bigFile -Exe $script:TestExe
Start-Sleep -Milliseconds 150
$job.Runner.Cancel()
[void]$job.Runner.Wait(30000)
$res = Complete-TrimFile $job
Test-Check 'Cancel: says cancelled' (-not $res.Ok -and $res.Text -like 'Cancelled*') $res.Text
Test-Check 'Cancel: original untouched, work file gone' ((Get-Item -LiteralPath $bigFile.Path).Length -eq $bigBefore -and -not (Test-Path -LiteralPath $job.Temp)) ''
# And a full trim of the big file, with progress.
$job = Start-TrimFile -File $bigFile -Exe $script:TestExe
$seen = 0.0
while (-not $job.Runner.Finished) { Start-Sleep -Milliseconds 30; if ($job.Runner.Percent -gt $seen) { $seen = $job.Runner.Percent } }
$res = Complete-TrimFile $job
Test-Check 'Big One trimmed, progress reached 100%' ($res.Ok -and $seen -ge 100) "$($res.Text) / $seen%"

# --- Remove from list: remembered by path, put back --------------------------
$script:Settings.Removed = @()
Add-RemovedFile ([string[]]@('X:\Films\One.mkv', 'X:\Films\Two.mkv', 'x:\films\one.MKV'))
Test-Check 'Removed files remembered once each (any case)' (@($script:Settings.Removed).Count -eq 2 -and (Test-RemovedFile 'x:\FILMS\two.mkv') -and -not (Test-RemovedFile 'X:\Films\Three.mkv')) "$(@($script:Settings.Removed).Count)"
$again = Get-AppSetting
Test-Check 'Removed list kept in settings.json' (@($again.Removed).Count -eq 2) "$(@($again.Removed).Count)"
Restore-RemovedFile ([string[]]@('x:\films\ONE.mkv'))
Test-Check 'Put back takes it off the removed list' (@($script:Settings.Removed).Count -eq 1 -and -not (Test-RemovedFile 'X:\Films\One.mkv') -and @((Get-AppSetting).Removed).Count -eq 1) "$(@($script:Settings.Removed) -join ', ')"
Restore-RemovedFile ([string[]]@($script:Settings.Removed))
Test-Check 'Put all back empties it' (@($script:Settings.Removed).Count -eq 0) ''

# --- The log ------------------------------------------------------------------
$log = Get-Content -LiteralPath $script:LogPath -Raw
Test-Check 'Log says what was trimmed' ($log -match 'Trimmed .*Film One' -and $log -match 'Cancelled') ''

# Tidy up: the test folder and this test's own files in the Recycle Bin.
if (-not $Keep) {
    $bin = (New-Object -ComObject Shell.Application).Namespace(10)
    foreach ($i in @($bin.Items())) {
        if ([string]$i.ExtendedProperty('System.Recycle.DeletedFrom') -like "$root*") {
            $p = $i.Path
            Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath (Join-Path (Split-Path -Parent $p) ('$I' + (Split-Path -Leaf $p).Substring(2))) -Force -ErrorAction SilentlyContinue
        }
    }
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host $(if ($script:Fails) { "$script:Fails failed, $script:Passes passed" } else { "All $script:Passes passed" }) -ForegroundColor $(if ($script:Fails) { 'Red' } else { 'Green' })
exit $script:Fails

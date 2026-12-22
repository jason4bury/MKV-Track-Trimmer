<#
    Makes small made-up MKV files for the tests (not in the release), with ffmpeg: a few seconds of test
    picture and tones, with audio and subtitle tracks in several languages. Never touches real films.
        .\tools\New-TestMkv.ps1 -Root "$env:TEMP\MttTest"
    -Big also makes Big One.mkv (about 200 MB of uncompressed picture), so a trim takes long enough to cancel.
#>
param([Parameter(Mandatory)][string]$Root, [switch]$Big)
$ErrorActionPreference = 'Stop'
$ffmpeg = (Get-Command ffmpeg.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $ffmpeg) { throw 'ffmpeg is needed to make the test files (winget install Gyan.FFmpeg).' }
New-Item -ItemType Directory -Path (Join-Path $Root 'Sub') -Force | Out-Null
$srt = Join-Path $Root 'subs.srt'
Set-Content -LiteralPath $srt -Value "1`r`n00:00:00,500 --> 00:00:02,000`r`nHello`r`n" -Encoding ASCII

function New-TestFile {
    <# Audio: @(@(lang, title, channels, default)...); Subs: @(@(lang, title, forced)...). #>
    param([string]$Path, [double]$Seconds = 6, [object[]]$Audio, [object[]]$Subs, [string]$Video = 'testsrc=size=320x180:rate=25', [string]$VideoCodec = 'libx264')
    $a = New-Object System.Collections.Generic.List[string]
    $a.AddRange([string[]]@('-v', 'error', '-y', '-f', 'lavfi', '-i', "$($Video):duration=$Seconds"))
    $i = 0
    foreach ($t in $Audio) { $a.AddRange([string[]]@('-f', 'lavfi', '-i', "sine=f=$(300 + 100 * $i):d=$Seconds")); $i++ }
    foreach ($s in $Subs) { $a.AddRange([string[]]@('-i', $srt)) }
    $a.AddRange([string[]]@('-map', '0'))
    for ($k = 1; $k -le $Audio.Count + $Subs.Count; $k++) { $a.AddRange([string[]]@('-map', "$k")) }
    $a.AddRange([string[]]@('-c:v', $VideoCodec))
    if ($VideoCodec -eq 'libx264') { $a.AddRange([string[]]@('-preset', 'ultrafast')) } else { $a.AddRange([string[]]@('-pix_fmt', 'yuv420p')) }
    $a.AddRange([string[]]@('-c:a', 'aac', '-c:s', 'srt'))
    for ($k = 0; $k -lt $Audio.Count; $k++) {
        $t = $Audio[$k]
        $a.AddRange([string[]]@("-ac:a:$k", "$($t[2])", "-metadata:s:a:$k", "language=$($t[0])", "-metadata:s:a:$k", "title=$($t[1])", "-disposition:a:$k", $(if ($t[3]) { 'default' } else { '0' })))
    }
    for ($k = 0; $k -lt $Subs.Count; $k++) {
        $s = $Subs[$k]
        $a.AddRange([string[]]@("-metadata:s:s:$k", "language=$($s[0])", "-metadata:s:s:$k", "title=$($s[1])", "-disposition:s:$k", $(if ($s[2]) { 'forced' } else { '0' })))
    }
    $a.Add($Path)
    & $ffmpeg @a
    if ($LASTEXITCODE) { throw "ffmpeg couldn't make $Path" }
}

New-TestFile (Join-Path $Root 'Film One (2020).mkv') -Audio @(@('jpn', 'Japanese 5.1', 6, $true), @('eng', 'English', 2, $false), @('eng', "Director's commentary", 2, $false)) `
    -Subs @(@('eng', 'English', $false), @('spa', 'Spanish', $false), @('fre', 'French', $false))
New-TestFile (Join-Path $Root 'Sub\Film Two.mkv') -Audio @(@('fre', 'French', 2, $true), @('ger', 'German', 2, $false)) -Subs @(@('eng', 'English forced', $true), @('ger', 'German', $false))
New-TestFile (Join-Path $Root 'Already Trimmed.mkv') -Audio @(, @('eng', 'English', 2, $true)) -Subs @(, @('eng', 'English', $false))
New-TestFile (Join-Path $Root "Odd 'name' & more.mkv") -Audio @(@('eng', 'English', 2, $true), @('ita', 'Italian', 2, $false)) -Subs @()
Set-Content -LiteralPath (Join-Path $Root 'Broken.mkv') -Value 'this is not a film' -Encoding ASCII
if ($Big) {
    New-TestFile (Join-Path $Root 'Big One.mkv') -Seconds 40 -Video 'testsrc=size=640x360:rate=25' -VideoCodec 'rawvideo' `
        -Audio @(@('eng', 'English', 2, $true), @('ger', 'German', 2, $false)) -Subs @(, @('ger', 'German', $false))
}
Remove-Item -LiteralPath $srt
Get-ChildItem -LiteralPath $Root -Recurse -Filter *.mkv | ForEach-Object { '{0,-40} {1,12:N0} bytes' -f $_.Name, $_.Length }

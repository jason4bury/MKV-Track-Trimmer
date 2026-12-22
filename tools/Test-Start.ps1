<#
    Start test (not in the release). Run it with tools\Run-StartTest.ps1, which makes made-up MKVs and a data folder.
    Dot-sourced by the app just before its window shows (MTT_SELFTEST). Checks the folder is read, the files and
    tracks, Quick keep, hand picks, the Default buttons, search, every window (saving pictures of them to the data
    folder), then trims every ticked file through the buttons and closes. TEST lines go to the log.
#>
$script:TestStep = 0
$script:TestFails = 0
$script:TestWait = 0
function Save-TestShot([string]$Name, $Visual = $script:Window) {
    if ($Visual -is [Windows.Window]) { $Visual = [Windows.Media.VisualTreeHelper]::GetChild($Visual, 0) }
    $Visual.UpdateLayout()
    $w = [int]$Visual.ActualWidth; $h = [int]$Visual.ActualHeight
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $w, $h, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($Visual)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path $script:DataDir $Name)); $enc.Save($fs); $fs.Close()
    Write-AppLog "TEST picture saved: $Name"
}
function Test-Check([string]$What, [bool]$Ok, [string]$Detail = '') {
    $script:TestFails += [int](-not $Ok)
    Write-AppLog ("TEST {0}: {1}{2}" -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $What, $(if ($Detail) { " ($Detail)" } else { '' }))
}
function Show-TestDialog([scriptblock]$Open, [string]$Name) {
    <# Opens a dialog, saves a picture of it a moment later and closes it. #>
    $script:TestShotName = $Name
    $dt = New-Object Windows.Threading.DispatcherTimer
    $dt.Interval = [TimeSpan]::FromMilliseconds(900)
    $dt.Add_Tick({
            $this.Stop()
            try {
                $w = @($script:Window.OwnedWindows)[-1]
                Save-TestShot $script:TestShotName $w
                Test-Check "Window opens: $script:TestShotName" $true $w.Title
                $w.Close()
            } catch { Test-Check "Window opens: $script:TestShotName" $false $_.Exception.Message }
        })
    $dt.Start()
    try { & $Open } catch { Test-Check "Window opens: $Name" $false $_.Exception.Message }
}
function Find-TestFile([string]$Like) { return @($script:Files) | Where-Object { $_.Name -like $Like } | Select-Object -First 1 }
function Get-KeptText($File) { return (@($File.Tracks | Where-Object Keep | ForEach-Object { "$($_.Kind[0])$($_.Lang)" }) -join ',') }

$script:Window.Add_ContentRendered({
        Test-Check 'Title bar shows the version' ($script:Window.Title -eq "$script:AppName v$script:AppVersion") $script:Window.Title
        Test-Check 'Window icon has every size' ($script:Window.Icon -and $script:Window.Icon.Decoder.Frames.Count -ge 8) "$($script:Window.Icon.Decoder.Frames.Count) frames"
        Test-Check 'mkvmerge found, no Install note' ($script:Exe -and $script:UI.PanelMissing.Visibility -ne 'Visible') "$script:Exe"
        $script:TestWant = 5   # files the list should have before the next step (it waits while the folder is read)
        $t = New-Object Windows.Threading.DispatcherTimer
        $t.Interval = [TimeSpan]::FromMilliseconds(300)
        $t.Add_Tick({
                $script:TestStep++
                try {
                    $ui = $script:UI
                    switch ($script:TestStep) {
                        { $_ -ge 2 -and $_ -lt 200 -and ($script:Readers.Count -or @($script:Files).Count -lt $script:TestWant) } { $script:TestStep--; return }   # wait, then this step again
                        3 {
                            Test-Check 'Five MKV files listed (one in a folder inside)' (@($script:Files).Count -eq 5) "$(@($script:Files).Count)"
                            $one = Find-TestFile 'Film One*'
                            Test-Check 'Film One: 7 tracks, ticked, saves something' ($one.Tracks.Count -eq 7 -and $one.Ticked -and $one.SavedText -like 'saves about*') "$($one.Tracks.Count) $($one.Ticked) $($one.SavedText)"
                            $same = Find-TestFile 'Already*'
                            Test-Check 'Already Trimmed: nothing to remove, not ticked' ($same.SavedText -eq 'nothing to remove' -and -not $same.Ticked) $same.SavedText
                            $bad = Find-TestFile 'Broken*'
                            Test-Check 'Broken file: says it can''t be trimmed' ($bad.Error -and $bad.SavedText -eq "can't trim" -and -not $bad.Ticked) $bad.Info
                            Test-Check 'Chip named English only' ($ui.ChipLang.Content -eq 'English only') "$($ui.ChipLang.Content)"
                            Test-Check 'Counts line' ($ui.TxtCounts.Text -like '5 files*3 ticked*') $ui.TxtCounts.Text
                            $ui.LstFiles.SelectedItem = $one
                        }
                        4 {
                            $one = Find-TestFile 'Film One*'
                            Test-Check 'Tracks shown on the right' ($ui.LstTracks.Items.Count -eq 7 -and $ui.PanelTracks.Visibility -eq 'Visible') "$($ui.LstTracks.Items.Count)"
                            Test-Check 'Plan line: Keep 3 of 7 tracks, new size' ($ui.TxtPlan.Text -like 'Keep 3 of 7 tracks. New size about * (was *).') $ui.TxtPlan.Text
                            Test-Check 'Trim buttons on' ($ui.BtnTrimOne.IsEnabled -and $ui.BtnTrimAll.IsEnabled) ''
                            if ($env:MTT_TEST_SHOWPATH) {
                                # Pictures for the README: show a plain folder name, not this PC's temp folder.
                                $real = $script:Settings.Folder
                                $ui.TxtFolder.Text = $env:MTT_TEST_SHOWPATH
                                $ui.TxtFileLine.Text = $ui.TxtFileLine.Text.Replace($real, $env:MTT_TEST_SHOWPATH)
                            }
                            Save-TestShot 'shot-main.png'
                            # Untick the only kept audio track: it must come back, with a warning.
                            $eng = $one.Tracks | Where-Object { $_.Kind -eq 'audio' -and $_.Keep } | Select-Object -First 1
                            $eng.Keep = $false; Set-TrackKeep $eng
                            Test-Check 'The last audio track can''t be unticked' ($eng.Keep) ''
                            # Keep the Spanish subtitles by hand and make them the default.
                            $spa = $one.Tracks | Where-Object { $_.Lang -eq 'spa' }
                            $spa.Keep = $true; Set-TrackKeep $spa
                            Set-TrackDefault $spa
                            Test-Check 'Hand pick: Spanish subs kept and default' ($spa.Keep -and $spa.IsDefault -and $one.HandPicked -and $one.Info -like '*your picks*') $one.Info
                            Test-Check 'Use quick keep shows' ($ui.BtnQuickKeep.Visibility -eq 'Visible') ''
                            Save-TestShot 'shot-picks.png'
                            $ui.BtnQuickKeep.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                            Test-Check 'Use quick keep puts the chips back' (-not $one.HandPicked -and -not $spa.Keep -and (Get-KeptText $one) -eq 'vund,aeng,seng') (Get-KeptText $one)
                        }
                        5 {
                            $ui.ChipOriginal.IsChecked = $true
                            $ui.ChipOriginal.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                            $one = Find-TestFile 'Film One*'
                            Test-Check '+ Original language chip keeps the Japanese audio' ((Get-KeptText $one) -eq 'vund,ajpn,aeng,seng' -and $script:Settings.RuleOriginal) (Get-KeptText $one)
                            $ui.ChipOriginal.IsChecked = $false
                            $ui.ChipOriginal.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                            Test-Check 'Chip off again' ((Get-KeptText $one) -eq 'vund,aeng,seng') (Get-KeptText $one)
                            $ui.TxtSearch.Text = 'film two'
                        }
                        6 {
                            Test-Check 'Search: one file shown' (@(Get-ShownFile).Count -eq 1 -and $ui.BtnClearSearch.IsEnabled) "$(@(Get-ShownFile).Count)"
                            $ui.BtnClearSearch.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                            Test-Check 'Clear: all five back' (@(Get-ShownFile).Count -eq 5 -and -not $ui.TxtSearch.Text) ''
                            # Remove from list: two files chosen together; the files themselves must stay on disk.
                            $same = Find-TestFile 'Already Trimmed*'; $bad = Find-TestFile 'Broken*'
                            $script:TestRemoved = @($same.Path, $bad.Path)
                            $ui.LstFiles.SelectedItems.Clear(); [void]$ui.LstFiles.SelectedItems.Add($same); [void]$ui.LstFiles.SelectedItems.Add($bad)
                            Test-Check 'Remove button on for chosen files' ($ui.BtnRemoveFile.IsEnabled) ''
                            $ui.BtnRemoveFile.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                            $saved = Get-Content -LiteralPath (Join-Path $script:DataDir 'settings.json') -Raw | ConvertFrom-Json
                            Test-Check 'Remove from list: 3 files left, both remembered in settings' (@($script:Files).Count -eq 3 -and @($saved.Removed).Count -eq 2) "$(@($script:Files).Count) files, $(@($saved.Removed).Count) remembered"
                            Test-Check 'Removed files are still on disk' ((Test-Path -LiteralPath $same.Path) -and (Test-Path -LiteralPath $bad.Path)) ''
                            $script:TestWant = 3
                            Open-MkvFolder $script:Settings.Folder   # read the folder again: they must stay off the list
                        }
                        7 { Show-TestDialog { Show-Settings } 'shot-settings.png' }
                        12 {
                            Test-Check 'Folder read again: removed files stay off the list' (@($script:Files).Count -eq 3 -and -not (Find-TestFile 'Already Trimmed*') -and -not (Find-TestFile 'Broken*')) "$(@($script:Files).Count) files"
                            $script:TestWant = 4
                            Restore-ListedFile ([string[]]@($script:TestRemoved[0]))   # Settings, Put back (Already Trimmed.mkv)
                            Show-TestDialog { Show-Help } 'shot-help.png'
                        }
                        17 {
                            Test-Check 'Put back: Already Trimmed listed again, one still removed' (@($script:Files).Count -eq 4 -and (Find-TestFile 'Already Trimmed*') -and @($script:Settings.Removed).Count -eq 1) "$(@($script:Files).Count) files, $(@($script:Settings.Removed).Count) removed"
                            # A file chosen while its tracks are still being read (as after Add files...): the rows must show once read.
                            $same = Find-TestFile 'Already Trimmed*'
                            $same.Ready = $false; $same.Tracks = New-Object 'System.Collections.Generic.List[MkvTrim.Track]'
                            $ui.LstFiles.SelectedItems.Clear(); $ui.LstFiles.SelectedItem = $same; Show-FileTracks
                            Set-FileResult $same ([MkvTrim.Mkv]::Identify([string]$script:Exe, $same.Path, 60000)) ''
                            Show-FileTracks; $ui.LstTracks.UpdateLayout()
                            $row = $ui.LstTracks.ItemContainerGenerator.ContainerFromIndex(0)
                            Test-Check 'Tracks show once a chosen file has been read' ($ui.LstTracks.Items.Count -eq 3 -and $row -and $row.ActualHeight -gt 0) "$($ui.LstTracks.Items.Count) rows"
                            $ui.LstFiles.SelectedItem = Find-TestFile 'Film One*'
                            Show-TestDialog { Show-About -Owner $script:Window } 'shot-about.png'
                        }
                        22 {
                            $script:TestTrimmed = @()
                            $script:TestOnTrimmed = { param($r) $script:TestTrimmed += $r }
                            $ui.BtnTrimAll.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
                            Test-Check 'Trim all ticked started' (Test-Busy) ''
                        }
                        { $_ -ge 23 -and $_ -lt 400 -and (Test-Busy) } { $script:TestStep = 23; return }
                        24 {
                            Test-Check 'Three files trimmed' (@($script:TestTrimmed | Where-Object Ok).Count -eq 3) (($script:TestTrimmed | ForEach-Object { $_.Text }) -join ' | ')
                            $one = Find-TestFile 'Film One*'
                            Test-Check 'Film One read again: 3 tracks, nothing to remove' ($one.Tracks.Count -eq 3 -and $one.SavedText -eq 'trimmed' -and -not $one.Ticked) "$($one.Tracks.Count) $($one.SavedText)"
                            Test-Check 'Status says done' ($ui.TxtStatus.Text -like 'Done. 3 files trimmed*') $ui.TxtStatus.Text
                            Test-Check 'Busy bar hidden again' ($ui.PanelBusy.Visibility -ne 'Visible') ''
                            Save-TestShot 'shot-done.png'
                        }
                        25 {
                            $this.Stop()
                            Write-AppLog "TEST DONE: $script:TestFails failed"
                            if (-not $env:MTT_TEST_KEEP) { $script:Window.Close() }
                        }
                    }
                } catch {
                    Test-Check "Step $script:TestStep" $false "$($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
                    $this.Stop(); Write-AppLog "TEST DONE: $script:TestFails failed"; $script:Window.Close()
                }
            })
        $t.Start()
    })

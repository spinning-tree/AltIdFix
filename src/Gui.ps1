#Requires -Version 5.1
# WPF window. The scan runs in a background runspace; a DispatcherTimer polls a
# synchronized hashtable, so the UI never blocks and no cross-thread calls are needed.

function Show-AifWindow {
    param([Parameter(Mandatory)][string]$SrcPath)

    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

    $corePath = Join-Path $SrcPath 'Core.psm1'
    Import-Module $corePath -Force

    $xaml = [xml](Get-Content -LiteralPath (Join-Path $SrcPath 'Gui.xaml') -Raw)
    $window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))

    # Window icon taken from Windows itself (the one of Active Directory Users and Computers),
    # so the repo doesn't ship any .ico. If it can't be read, the window keeps the default icon.
    try {
        Add-Type -AssemblyName System.Drawing
        $icon = [System.Drawing.Icon]::ExtractAssociatedIcon("$env:SystemRoot\System32\dsa.msc")
        $window.Icon = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon(
            $icon.Handle, [System.Windows.Int32Rect]::Empty,
            [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
    }
    catch { }

    $ui = @{}
    foreach ($name in 'OuCombo', 'EnabledOnly', 'ScanBtn', 'ExportBtn', 'Progress', 'ErrorsGrid',
        'CenterMsg', 'WarnPanel', 'WarnText', 'ShowListBtn', 'NoMailGrid', 'StatusText') {
        $ui[$name] = $window.FindName($name)
    }

    # OU list, loaded once when the window opens
    try {
        $ui.OuCombo.ItemsSource = @(Get-AifOu)
        $ui.OuCombo.SelectedIndex = 0
    }
    catch {
        $ui.StatusText.Text = "Can't read the domain: $($_.Exception.Message)"
        $ui.ScanBtn.IsEnabled = $false
    }

    $sync = [hashtable]::Synchronized(@{ Pct = 0; Msg = ''; Done = $true; Result = $null; Error = $null })
    $state = @{ Ps = $null; Handle = $null }

    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)

    $timer.Add_Tick({
            $ui.Progress.Value = $sync.Pct
            if ($sync.Msg) { $ui.StatusText.Text = $sync.Msg }
            if (-not $sync.Done) { return }

            $timer.Stop()
            try { $state.Ps.EndInvoke($state.Handle) | Out-Null } catch { }
            $state.Ps.Runspace.Dispose(); $state.Ps.Dispose()
            $ui.ScanBtn.IsEnabled = $true
            $ui.ScanBtn.Content = 'Scan'

            if ($sync.Error) {
                $ui.CenterMsg.Text = 'The scan failed'
                $ui.CenterMsg.Visibility = 'Visible'
                $ui.StatusText.Text = $sync.Error
                return
            }

            $r = $sync.Result
            $ui.ErrorsGrid.ItemsSource = @($r.Errors)
            $ui.NoMailGrid.ItemsSource = @($r.NoMail)

            if ($r.UserCount -eq 0) {
                $ui.CenterMsg.Text = 'No users found in this OU. Pick another one or uncheck "Enabled only".'
                $ui.CenterMsg.Visibility = 'Visible'
            }
            elseif ($r.Errors.Count -eq 0) {
                $ui.CenterMsg.Text = 'OK - no errors found'
                $ui.CenterMsg.Visibility = 'Visible'
            }
            else { $ui.CenterMsg.Visibility = 'Collapsed' }

            if ($r.NoMail.Count -gt 0) {
                $ui.WarnText.Text = "$($r.NoMail.Count) users have no mail address"
                $ui.WarnPanel.Visibility = 'Visible'
            }
            $ui.ExportBtn.IsEnabled = ($r.Errors.Count -gt 0)
            $ui.StatusText.Text = "Scanned $($r.UserCount) users - $($r.Errors.Count) errors - $($r.NoMail.Count) warnings"
        }.GetNewClosure())

    $ui.ScanBtn.Add_Click({
            if (-not $ui.OuCombo.SelectedItem) { return }
            $ou = $ui.OuCombo.SelectedItem.DistinguishedName
            $enabledOnly = [bool]$ui.EnabledOnly.IsChecked

            # reset the screen
            $ui.ErrorsGrid.ItemsSource = $null
            $ui.NoMailGrid.ItemsSource = $null
            $ui.WarnPanel.Visibility = 'Collapsed'
            $ui.NoMailGrid.Visibility = 'Collapsed'
            $ui.ShowListBtn.Content = 'Show list'
            $ui.ExportBtn.IsEnabled = $false
            $ui.CenterMsg.Text = 'Scanning...'
            $ui.CenterMsg.Visibility = 'Visible'
            $ui.ScanBtn.IsEnabled = $false
            $ui.ScanBtn.Content = 'Scanning...'

            $sync.Pct = 0; $sync.Msg = 'Reading users from AD...'; $sync.Done = $false
            $sync.Result = $null; $sync.Error = $null

            $rs = [runspacefactory]::CreateRunspace()
            $rs.Open()
            $ps = [powershell]::Create()
            $ps.Runspace = $rs
            $null = $ps.AddScript({
                    param($corePath, $ou, $enabledOnly, $sync)
                    try {
                        Import-Module $corePath -Force
                        $users = @(Get-AifUser -SearchBase $ou -EnabledOnly $enabledOnly)
                        $sync.Pct = 10
                        $sync.Result = Invoke-AifScan -Users $users -OnProgress {
                            param($p, $m) $sync.Pct = $p; $sync.Msg = $m
                        }
                    }
                    catch { $sync.Error = $_.Exception.Message }
                    finally { $sync.Done = $true }
                }).AddArgument($corePath).AddArgument($ou).AddArgument($enabledOnly).AddArgument($sync)

            $state.Ps = $ps
            $state.Handle = $ps.BeginInvoke()
            $timer.Start()
        }.GetNewClosure())

    $ui.ShowListBtn.Add_Click({
            if ($ui.NoMailGrid.Visibility -eq 'Visible') {
                $ui.NoMailGrid.Visibility = 'Collapsed'; $ui.ShowListBtn.Content = 'Show list'
            }
            else {
                $ui.NoMailGrid.Visibility = 'Visible'; $ui.ShowListBtn.Content = 'Hide list'
            }
        }.GetNewClosure())

    $ui.ExportBtn.Add_Click({
            $dlg = New-Object Microsoft.Win32.SaveFileDialog
            $dlg.Filter = 'CSV (*.csv)|*.csv'
            $dlg.FileName = 'AltIdFix-{0:yyyy-MM-dd}.csv' -f (Get-Date)
            if ($dlg.ShowDialog()) {
                @($ui.ErrorsGrid.ItemsSource) |
                    Export-Csv -LiteralPath $dlg.FileName -NoTypeInformation -Encoding UTF8
                $ui.StatusText.Text = "Exported to $($dlg.FileName)"
            }
        }.GetNewClosure())

    [void]$window.ShowDialog()
}

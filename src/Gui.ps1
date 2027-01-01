# WPF interface for LocalAI Kit
$script:LaiXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="LocalAI Kit" Width="1040" Height="720" MinWidth="900" MinHeight="620"
        WindowStartupLocation="CenterScreen" Background="#0F1115" Foreground="#E6E6E6" FontFamily="Segoe UI" FontSize="13">
  <Window.Resources>
    <SolidColorBrush x:Key="Panel" Color="#171A21"/>
    <SolidColorBrush x:Key="Accent" Color="#7C5CFF"/>
    <SolidColorBrush x:Key="Muted" Color="#9AA0AA"/>
    <Style TargetType="Button">
      <Setter Property="Background" Value="#262A35"/><Setter Property="Foreground" Value="#E6E6E6"/>
      <Setter Property="BorderBrush" Value="#333846"/><Setter Property="Padding" Value="14,7"/><Setter Property="Margin" Value="0,0,8,8"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#323747"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#7C5CFF"/><Setter Property="BorderBrush" Value="#7C5CFF"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style TargetType="CheckBox"><Setter Property="Foreground" Value="#E6E6E6"/><Setter Property="Margin" Value="0,4,0,4"/></Style>
    <Style TargetType="RadioButton"><Setter Property="Foreground" Value="#E6E6E6"/><Setter Property="Margin" Value="0,3,16,3"/></Style>
    <Style TargetType="TabItem">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="tb" Padding="18,10" Margin="0,0,4,0" CornerRadius="6,6,0,0" Background="Transparent">
              <ContentPresenter ContentSource="Header"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="tb" Property="Background" Value="#171A21"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Setter Property="Foreground" Value="#E6E6E6"/>
    </Style>
  </Window.Resources>
  <DockPanel Margin="18">
    <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="0,0,0,12">
      <TextBlock Text="LocalAI Kit" FontSize="24" FontWeight="SemiBold"/>
      <TextBlock Text="   your own AI agent, running on this PC" FontSize="14" Foreground="{StaticResource Muted}" VerticalAlignment="Bottom" Margin="0,0,0,4"/>
    </StackPanel>
    <TextBlock x:Name="StatusBar" DockPanel.Dock="Bottom" Foreground="{StaticResource Muted}" Margin="0,8,0,0" Text="Ready."/>
    <TabControl x:Name="Tabs" Background="{StaticResource Panel}" BorderThickness="0">

      <TabItem Header="1  Hardware &amp; model">
        <Grid Margin="16">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <Border Grid.Row="0" Background="#11141A" CornerRadius="8" Padding="12" Margin="0,0,0,12">
            <TextBox x:Name="HwText" Background="Transparent" Foreground="#E6E6E6" BorderThickness="0" IsReadOnly="True" FontFamily="Consolas" FontSize="12.5" TextWrapping="Wrap" Text="Scanning hardware ..."/>
          </Border>
          <StackPanel Grid.Row="1" Margin="0,0,0,10">
            <TextBlock Text="What will you use it for?" FontWeight="SemiBold" Margin="0,0,0,4"/>
            <WrapPanel>
              <RadioButton x:Name="UseAgent" GroupName="use" IsChecked="True" Content="Agent: control the PC, devices, web, files + coding"/>
              <RadioButton x:Name="UseGeneral" GroupName="use" Content="General assistant"/>
              <RadioButton x:Name="UseFast" GroupName="use" Content="Light and fast"/>
            </WrapPanel>
            <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
              <TextBlock Text="Priority:" VerticalAlignment="Center" Margin="0,0,10,0" FontWeight="SemiBold"/>
              <RadioButton x:Name="PrioBalanced" GroupName="prio" IsChecked="True" Content="Balanced"/>
              <RadioButton x:Name="PrioQuality" GroupName="prio" Content="Best quality"/>
              <RadioButton x:Name="PrioSpeed" GroupName="prio" Content="Speed"/>
              <Button x:Name="BtnRecommend" Content="Recommend" Margin="12,0,0,0"/>
            </StackPanel>
          </StackPanel>
          <ListView x:Name="RecList" Grid.Row="2" Background="#11141A" Foreground="#E6E6E6" BorderThickness="0">
            <ListView.View>
              <GridView>
                <GridViewColumn Header="Model" Width="150" DisplayMemberBinding="{Binding name}"/>
                <GridViewColumn Header="Quant" Width="100" DisplayMemberBinding="{Binding quant}"/>
                <GridViewColumn Header="Size GB" Width="65" DisplayMemberBinding="{Binding sizeGB}"/>
                <GridViewColumn Header="Runs on" Width="175" DisplayMemberBinding="{Binding mode}"/>
                <GridViewColumn Header="~tok/s" Width="60" DisplayMemberBinding="{Binding estTps}"/>
                <GridViewColumn Header="Score" Width="55" DisplayMemberBinding="{Binding score}"/>
                <GridViewColumn Header="Notes" Width="380" DisplayMemberBinding="{Binding why}"/>
              </GridView>
            </ListView.View>
          </ListView>
          <StackPanel Grid.Row="3" Orientation="Horizontal" Margin="0,12,0,0">
            <Button x:Name="BtnNext1" Style="{StaticResource Primary}" Content="Next: choose components"/>
            <TextBlock x:Name="PickText" VerticalAlignment="Center" Foreground="{StaticResource Muted}" Margin="6,0,0,8"/>
          </StackPanel>
        </Grid>
      </TabItem>

      <TabItem Header="2  Components">
        <Grid Margin="16">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <StackPanel Grid.Row="0" Orientation="Horizontal">
            <Button x:Name="BtnFull" Content="Everything (recommended)"/>
            <Button x:Name="BtnMinimal" Content="Minimal"/>
            <TextBlock Text="Install folder:" VerticalAlignment="Center" Margin="16,0,8,8"/>
            <TextBox x:Name="RootBox" Width="260" Text="C:\LocalAI" Background="#11141A" Foreground="#E6E6E6" BorderBrush="#333846" Padding="6,4" Margin="0,0,0,8"/>
          </StackPanel>
          <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,8,0,0">
            <StackPanel x:Name="CompPanel"/>
          </ScrollViewer>
          <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,12,0,0">
            <Button x:Name="BtnInstall" Style="{StaticResource Primary}" Content="Install"/>
            <TextBlock x:Name="SummaryText" VerticalAlignment="Center" Foreground="{StaticResource Muted}" Margin="6,0,0,8" TextWrapping="Wrap"/>
          </StackPanel>
        </Grid>
      </TabItem>

      <TabItem Header="3  Install">
        <Grid Margin="16">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <TextBlock x:Name="StepText" Grid.Row="0" FontSize="15" FontWeight="SemiBold" Text="Not started"/>
          <ProgressBar x:Name="Progress" Grid.Row="1" Height="8" Margin="0,10,0,12" Minimum="0" Maximum="100" Foreground="#7C5CFF" Background="#262A35" BorderThickness="0"/>
          <TextBox x:Name="LogBox" Grid.Row="2" Background="#0B0D11" Foreground="#C8CCD4" FontFamily="Consolas" FontSize="12" IsReadOnly="True" VerticalScrollBarVisibility="Auto" TextWrapping="NoWrap" HorizontalScrollBarVisibility="Auto" BorderThickness="0" Padding="8"/>
          <StackPanel Grid.Row="3" Orientation="Horizontal" Margin="0,12,0,0">
            <Button x:Name="BtnOpenLog" Content="Open log file"/>
            <Button x:Name="BtnToManage" Content="Go to Manage" IsEnabled="False"/>
          </StackPanel>
        </Grid>
      </TabItem>

      <TabItem Header="4  Manage">
        <Grid Margin="16">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
          <WrapPanel Grid.Row="0">
            <Button x:Name="BtnStatus" Content="Status"/>
            <Button x:Name="BtnOpenWork" Style="{StaticResource Primary}" Content="Open desktop app"/>
            <Button x:Name="BtnClaude" Content="Open claude-local"/>
            <Button x:Name="BtnStart" Content="Start model"/>
            <Button x:Name="BtnStop" Content="Stop model"/>
            <Button x:Name="BtnTune" Content="Re-tune speed"/>
            <Button x:Name="BtnChrome" Content="Sign in to sites (agent Chrome)"/>
            <Button x:Name="BtnTelegram" Content="Telegram phone bridge"/>
            <Button x:Name="BtnTests" Content="Run agent tests"/>
            <Button x:Name="BtnFolder" Content="Open folder"/>
            <Button x:Name="BtnUninstall" Content="Uninstall"/>
          </WrapPanel>
          <TextBox x:Name="ManageBox" Grid.Row="1" Margin="0,8,0,0" Background="#0B0D11" Foreground="#C8CCD4" FontFamily="Consolas" FontSize="12" IsReadOnly="True" VerticalScrollBarVisibility="Auto" TextWrapping="Wrap" BorderThickness="0" Padding="8"/>
        </Grid>
      </TabItem>
    </TabControl>
  </DockPanel>
</Window>
'@

function Save-LaiWindowPng($win, [string]$Path) {
  $win.UpdateLayout()
  $el = $win.Content
  $scale = 1.5
  $w = [int]([math]::Ceiling($el.ActualWidth * $scale)); $h = [int]([math]::Ceiling($el.ActualHeight * $scale))
  $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, (96 * $scale), (96 * $scale), [System.Windows.Media.PixelFormats]::Pbgra32)
  $dv = New-Object System.Windows.Media.DrawingVisual
  $ctx = $dv.RenderOpen(); $ctx.DrawRectangle($win.Background, $null, (New-Object System.Windows.Rect(0, 0, $el.ActualWidth, $el.ActualHeight))); $ctx.Close()
  $rtb.Render($dv); $rtb.Render($el)
  $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
  $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
  New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
  $fs = [IO.File]::Create($Path); try { $enc.Save($fs) } finally { $fs.Close() }
}

function Start-LaiGui([string]$ScreenshotDir, [switch]$Preview) {
  Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
  $reader = New-Object System.Xml.XmlNodeReader ([xml]$script:LaiXaml)
  $win = [Windows.Markup.XamlReader]::Load($reader)
  $ui = @{}
  foreach ($n in 'Tabs', 'StatusBar', 'HwText', 'UseAgent', 'UseGeneral', 'UseFast', 'PrioBalanced', 'PrioQuality', 'PrioSpeed', 'BtnRecommend', 'RecList', 'BtnNext1', 'PickText',
    'BtnFull', 'BtnMinimal', 'RootBox', 'CompPanel', 'BtnInstall', 'SummaryText', 'StepText', 'Progress', 'LogBox', 'BtnOpenLog', 'BtnToManage',
    'BtnStatus', 'BtnOpenWork', 'BtnClaude', 'BtnStart', 'BtnStop', 'BtnTune', 'BtnChrome', 'BtnTelegram', 'BtnTests', 'BtnFolder', 'BtnUninstall', 'ManageBox') { $ui[$n] = $win.FindName($n) }
  $state = @{ hw = $null; recs = @(); checks = @{}; logFile = $null; proc = $null; pos = 0 }

  # components checkboxes
  foreach ($k in $script:LaiComponents.Keys) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $script:LaiComponents[$k]; $cb.Tag = $k
    $ui.CompPanel.Children.Add($cb) | Out-Null
    $state.checks[$k] = $cb
  }
  $applyPreset = { param($p) $d = Get-LaiDefaultComponents $p; foreach ($k in $d.Keys) { $state.checks[$k].IsChecked = [bool]$d[$k] } }
  & $applyPreset 'full'

  $recommend = {
    $use = 'agent'; if ($ui.UseGeneral.IsChecked) { $use = 'general' } elseif ($ui.UseFast.IsChecked) { $use = 'fast' }
    $prio = 'balanced'; if ($ui.PrioQuality.IsChecked) { $prio = 'quality' } elseif ($ui.PrioSpeed.IsChecked) { $prio = 'speed' }
    $state.recs = @(Get-LaiRecommendations $state.hw $use $prio)
    $ui.RecList.ItemsSource = $state.recs
    if ($state.recs.Count) { $ui.RecList.SelectedIndex = 0 } else { $ui.PickText.Text = 'No catalog model fits this PC.' }
  }
  $ui.RecList.Add_SelectionChanged({ $r = $ui.RecList.SelectedItem; if ($r) { $ui.PickText.Text = "Selected: $($r.name) $($r.quant) - $($r.mode)" } })
  $ui.BtnRecommend.Add_Click({ & $recommend })
  $ui.BtnNext1.Add_Click({ $ui.Tabs.SelectedIndex = 1 })
  $ui.BtnFull.Add_Click({ & $applyPreset 'full' })
  $ui.BtnMinimal.Add_Click({ & $applyPreset 'minimal' })

  # install: run in a child process, follow its log
  $timer = New-Object System.Windows.Threading.DispatcherTimer
  $timer.Interval = [TimeSpan]::FromMilliseconds(600)
  $timer.Add_Tick({
      if (-not $state.logFile -or -not (Test-Path $state.logFile)) { return }
      $fs = [IO.File]::Open($state.logFile, 'Open', 'Read', 'ReadWrite')
      try {
        if ($fs.Length -gt $state.pos) {
          $fs.Seek($state.pos, 'Begin') | Out-Null
          $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
          $new = $sr.ReadToEnd(); $state.pos = $fs.Length
          $ui.LogBox.AppendText($new); $ui.LogBox.ScrollToEnd()
          foreach ($m in [regex]::Matches($new, '\[STEP (\d+)/(\d+)\] ([^\r\n]+)')) {
            $ui.Progress.Value = [math]::Round(100 * ([int]$m.Groups[1].Value - 1) / [int]$m.Groups[2].Value)
            $ui.StepText.Text = "Step $($m.Groups[1].Value) of $($m.Groups[2].Value): $($m.Groups[3].Value)"
          }
          if ($new -match '\[DONE\] ([^\r\n]+)') { $ui.Progress.Value = 100; $ui.StepText.Text = "Finished: $($Matches[1])" }
        }
      } finally { $fs.Close() }
      if ($state.proc -and $state.proc.HasExited) {
        $timer.Stop(); $ui.BtnInstall.IsEnabled = $true; $ui.BtnToManage.IsEnabled = $true
        $ui.StatusBar.Text = 'Install finished. See Manage to start using it.'
      }
    })

  $ui.BtnInstall.Add_Click({
      if ($Preview) { [System.Windows.MessageBox]::Show('Preview mode. Start LocalAI Kit normally (as administrator) to install.', 'LocalAI Kit') | Out-Null; return }
      $r = $ui.RecList.SelectedItem
      if (-not $r) { [System.Windows.MessageBox]::Show('Pick a model on tab 1 first.', 'LocalAI Kit') | Out-Null; $ui.Tabs.SelectedIndex = 0; return }
      $comps = [ordered]@{}; foreach ($k in $state.checks.Keys) { $comps[$k] = [bool]$state.checks[$k].IsChecked }
      $root = $ui.RootBox.Text.Trim(); if (-not $root) { $root = 'C:\LocalAI' }
      $plan = New-LaiPlan $r $comps $root
      $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
      $planFile = Join-Path $env:TEMP "localai-plan-$stamp.json"
      $state.logFile = Join-Path $root "logs\kit-install-$stamp.log"
      New-Item -ItemType Directory -Force -Path (Split-Path $state.logFile) | Out-Null
      [IO.File]::WriteAllText($planFile, ($plan | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding($false)))
      $state.pos = 0; $ui.LogBox.Clear(); $ui.Progress.Value = 0
      $kit = Join-Path $script:LaiKitRoot 'LocalAIKit.ps1'
      $state.proc = Start-Process powershell -PassThru -WindowStyle Minimized -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$kit`"", '-RunPlan', "`"$planFile`"", '-LogFile', "`"$($state.logFile)`"")
      $null = $state.proc.Handle
      $ui.BtnInstall.IsEnabled = $false; $ui.Tabs.SelectedIndex = 2
      $ui.StatusBar.Text = "Installing $($r.name) to $root ... (a minimized window does the work; keep it open)"
      $timer.Start()
    })
  $ui.BtnOpenLog.Add_Click({ if ($state.logFile -and (Test-Path $state.logFile)) { Start-Process notepad.exe $state.logFile } })
  $ui.BtnToManage.Add_Click({ $ui.Tabs.SelectedIndex = 3 })

  # manage tab
  $root = { $r = $ui.RootBox.Text.Trim(); if (-not $r) { $r = [Environment]::GetEnvironmentVariable('LOCALAI_ROOT', 'User') }; if (-not $r) { $r = 'C:\LocalAI' }; $r }
  $runTool = {
    param([string]$Script, [string[]]$ToolArgs, [switch]$NewWindow)
    $r = & $root; $p = Join-Path $r "bin\$Script"
    if (-not (Test-Path $p)) { $ui.ManageBox.Text = "Not installed yet: $p"; return }
    if ($NewWindow) { Start-Process powershell -ArgumentList (@('-NoExit', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$p`"") + $ToolArgs); return }
    $ui.ManageBox.Text = "Running $Script ..."; $win.Dispatcher.Invoke([action] {}, 'Render')
    $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $p @ToolArgs 2>&1 | Out-String
    $ui.ManageBox.Text = $o
  }
  $ui.BtnStatus.Add_Click({ & $runTool 'llm-status.ps1' @() })
  $ui.BtnStart.Add_Click({ & $runTool 'start-llm.ps1' @('-Background', '-IfNotRunning') })
  $ui.BtnStop.Add_Click({ Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force; $ui.ManageBox.Text = 'Model stopped (it wakes again on the next request if seamless mode is on).' })
  $ui.BtnTune.Add_Click({ & $runTool 'tune-llm.ps1' @() -NewWindow })
  $ui.BtnChrome.Add_Click({ & $runTool 'chrome-agent.ps1' @() })
  $ui.BtnTelegram.Add_Click({ & $runTool 'telegram-setup.ps1' @() -NewWindow })
  $ui.BtnTests.Add_Click({ & $runTool 'agent-test.ps1' @() -NewWindow })
  $ui.BtnOpenWork.Add_Click({ & $runTool 'cowork.ps1' @() })
  $ui.BtnClaude.Add_Click({ $r = & $root; Start-Process cmd.exe -ArgumentList '/k', "`"$r\bin\claude-local.cmd`"" -WorkingDirectory (Join-Path $r 'workspace') })
  $ui.BtnFolder.Add_Click({ Start-Process explorer.exe (& $root) })
  $ui.BtnUninstall.Add_Click({
      $r = & $root
      $a = [System.Windows.MessageBox]::Show("Remove LocalAI from $r ?`n`nThis stops the model, removes the LocalAI scheduled tasks, shortcuts and PATH entry, and DELETES the folder $r (models included).`nApps installed with winget (Git, Node, Chrome, Docker, OpenWork, Claude Code) are kept.", 'Uninstall LocalAI', 'YesNo', 'Warning')
      if ($a -eq 'Yes') { $ui.ManageBox.Text = (Uninstall-Lai $r | Out-String) }
    })

  $win.Add_ContentRendered({
      $ui.StatusBar.Text = 'Scanning hardware ...'
      $state.hw = Get-LaiFullScan -NoDiskTest
      $ui.HwText.Text = Format-LaiHardware $state.hw
      if ($ScreenshotDir) { $ui.HwText.Text = $ui.HwText.Text.Replace($env:COMPUTERNAME, 'MY-PC') }
      & $recommend
      $ui.StatusBar.Text = 'Pick a model, then choose components.'
      $existing = [Environment]::GetEnvironmentVariable('LOCALAI_ROOT', 'User'); if ($existing) { $ui.RootBox.Text = $existing }
      if ($ScreenshotDir) {
        $pump = { $win.Dispatcher.Invoke([action] {}, [System.Windows.Threading.DispatcherPriority]::Background); $win.UpdateLayout() }
        $ui.Tabs.SelectedIndex = 0; & $pump; Save-LaiWindowPng $win (Join-Path $ScreenshotDir '1-hardware-and-model.png')
        $ui.Tabs.SelectedIndex = 1; & $pump; Save-LaiWindowPng $win (Join-Path $ScreenshotDir '2-components.png')
        $ui.Tabs.SelectedIndex = 2
        $r = $ui.RecList.SelectedItem; $mn = 'model'; if ($r) { $mn = "$($r.name) $($r.quant)" }
        $ui.StepText.Text = "Step 6 of 11: Claude Code agent"; $ui.Progress.Value = 50
        $ui.LogBox.Text = (@('[22:31:02] [STEP] [STEP 1/11] Prerequisites (Git, Node.js, tools)', '[22:31:09] [OK] Git.Git already available (git)', '[22:31:10] [STEP] [STEP 2/11] Kit files, skills and helpers', '[22:31:11] [OK] Copied 73 files to C:\LocalAI; added bin to PATH', "[22:31:12] [STEP] [STEP 3/11] llama.cpp engine ($($state.hw.backend))", '[22:31:20] [OK] Engine installed', "[22:31:21] [STEP] [STEP 4/11] Model: $mn", '[22:35:02] [OK] Model downloaded', '[22:35:03] [STEP] [STEP 5/11] Connectors (browser, desktop, search, office)', '[22:36:40] [OK] Office/PDF Python libraries installed', '[22:36:41] [STEP] [STEP 6/11] Claude Code agent') -join "`r`n")
        & $pump; Save-LaiWindowPng $win (Join-Path $ScreenshotDir '3-install.png')
        $ui.Tabs.SelectedIndex = 3
        $st = Join-Path (& $root) 'bin\llm-status.ps1'
        if (Test-Path $st) { $ui.ManageBox.Text = (& powershell -NoProfile -ExecutionPolicy Bypass -File $st 2>&1 | Out-String) } else { $ui.ManageBox.Text = 'gate: UP on 8089, model running: True' }
        & $pump; Save-LaiWindowPng $win (Join-Path $ScreenshotDir '4-manage.png')
        $win.Close()
      }
    })
  $win.ShowDialog() | Out-Null
}

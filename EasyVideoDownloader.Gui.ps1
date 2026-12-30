[CmdletBinding()]
param(
    [switch]$SelfTest,

    # Prepares the window without showing it, for automated checks.
    [switch]$NoWindow
)

# Loading the engine also loads the terminal script, whose parameters would
# overwrite variables with the same names, so these are copied first.
$runSelfTest = [bool]$SelfTest
$skipWindow = [bool]$NoWindow
$script:EnginePath = Join-Path $PSScriptRoot 'EasyVideoDownloader.Engine.ps1'
. $script:EnginePath

if ($runSelfTest) {
    Invoke-EngineSelfTest
    return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

# The launcher hides the console, so a startup problem needs its own message.
trap {
    if (-not $skipWindow -and -not $runSelfTest) {
        $null = [Windows.MessageBox]::Show("The app could not start: $($_.Exception.Message)", 'Easy Video Downloader', 'OK', 'Error')
        [Environment]::Exit(1)
    }
    break
}

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Easy Video Downloader" Width="720" Height="810" MinWidth="560" MinHeight="480"
        WindowStartupLocation="CenterScreen" Background="#F4F6F8"
        FontFamily="Segoe UI" FontSize="14" Foreground="#1B2430" UseLayoutRounding="True">
  <Window.Resources>
    <Style TargetType="Button">
      <Setter Property="Background" Value="White"/>
      <Setter Property="Foreground" Value="#1B2430"/>
      <Setter Property="BorderBrush" Value="#C3CCD6"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="14,7"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Frame" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Frame" Property="Opacity" Value="0.85"/></Trigger>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Frame" Property="BorderBrush" Value="#0B1F33"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Frame" Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#0F6CBD"/>
      <Setter Property="BorderBrush" Value="#0F6CBD"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="White"/>
      <Setter Property="BorderBrush" Value="#DDE3EA"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="8"/>
      <Setter Property="Padding" Value="16"/>
      <Setter Property="Margin" Value="0,0,0,12"/>
    </Style>
    <Style x:Key="Muted" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#566372"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
  </Window.Resources>
  <DockPanel>
    <Border DockPanel.Dock="Bottom" Background="White" BorderBrush="#DDE3EA" BorderThickness="0,1,0,0" Padding="20,10">
      <DockPanel>
        <Button x:Name="UpdateButton" DockPanel.Dock="Right" Content="Check now" Padding="10,4" FontSize="12"/>
        <CheckBox x:Name="AutoUpdateBox" DockPanel.Dock="Right" Content="Update tools automatically" VerticalAlignment="Center" FontSize="12" Margin="12,0"/>
        <TextBlock x:Name="ToolStatus" Style="{StaticResource Muted}" FontSize="12" VerticalAlignment="Center" AutomationProperties.LiveSetting="Polite"/>
      </DockPanel>
    </Border>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel Margin="20,12,20,20">
        <ComboBox x:Name="LanguageBox" DisplayMemberPath="Name" HorizontalAlignment="Right" MinWidth="120" Padding="8,4" FontSize="12"
                  Margin="0,0,0,10" AutomationProperties.Name="Language"/>
        <Border x:Name="SetupPanel" Style="{StaticResource Card}" Visibility="Collapsed">
          <StackPanel>
            <TextBlock Text="One-time setup" FontSize="18" FontWeight="SemiBold"/>
            <TextBlock x:Name="SetupText" Style="{StaticResource Muted}" Margin="0,6,0,14"/>
            <WrapPanel>
              <Button x:Name="InstallButton" Style="{StaticResource Primary}" Content="Install automatically" Margin="0,0,8,0"/>
              <Button x:Name="LocateButton" Content="I already have them..."/>
            </WrapPanel>
          </StackPanel>
        </Border>

        <Border x:Name="LinkPanel" Style="{StaticResource Card}">
          <StackPanel>
            <Label Content="Video link" Target="{Binding ElementName=UrlBox}" Padding="0" Margin="0,0,0,6" FontWeight="SemiBold"/>
            <DockPanel>
              <Button x:Name="FindButton" DockPanel.Dock="Right" Style="{StaticResource Primary}" Content="Find video" Margin="8,0,0,0"/>
              <Button x:Name="PasteButton" DockPanel.Dock="Right" Content="Paste" Margin="8,0,0,0"/>
              <TextBox x:Name="UrlBox" Padding="8,7" VerticalContentAlignment="Center" BorderBrush="#8A97A5" AutomationProperties.Name="Video link"/>
            </DockPanel>
          </StackPanel>
        </Border>

        <Border x:Name="MessagePanel" CornerRadius="8" Padding="14,10" Margin="0,0,0,12" Visibility="Collapsed">
          <TextBlock x:Name="MessageText" TextWrapping="Wrap" AutomationProperties.LiveSetting="Assertive"/>
        </Border>

        <Border x:Name="VideoPanel" Style="{StaticResource Card}" Visibility="Collapsed">
          <StackPanel>
            <DockPanel Margin="0,0,0,16">
              <Border x:Name="ThumbnailFrame" DockPanel.Dock="Left" Width="176" Height="99" Background="#E6EBF0" Margin="0,0,14,0" VerticalAlignment="Top">
                <Image x:Name="Thumbnail" Stretch="Uniform"/>
              </Border>
              <StackPanel>
                <TextBlock x:Name="VideoTitle" FontSize="16" FontWeight="SemiBold" TextWrapping="Wrap" MaxHeight="66" TextTrimming="CharacterEllipsis"/>
                <TextBlock x:Name="VideoDetail" Style="{StaticResource Muted}" Margin="0,4,0,0"/>
              </StackPanel>
            </DockPanel>
            <Label Content="Quality" Target="{Binding ElementName=QualityBox}" Padding="0" Margin="0,0,0,6" FontWeight="SemiBold"/>
            <ComboBox x:Name="QualityBox" DisplayMemberPath="Label" Padding="8,7" AutomationProperties.Name="Quality"/>
            <Expander x:Name="FormatExpander" Header="Choose an exact format instead" Margin="0,10,0,0">
              <ListView x:Name="FormatList" Height="190" Margin="0,8,0,0" SelectionMode="Single" FontSize="12" AutomationProperties.Name="Exact formats">
                <ListView.View>
                  <GridView>
                    <GridViewColumn Header="Type" Width="88" DisplayMemberBinding="{Binding Type}"/>
                    <GridViewColumn Header="Resolution" Width="84" DisplayMemberBinding="{Binding Resolution}"/>
                    <GridViewColumn Header="FPS" Width="44" DisplayMemberBinding="{Binding Fps}"/>
                    <GridViewColumn Header="File" Width="50" DisplayMemberBinding="{Binding Container}"/>
                    <GridViewColumn Header="Size" Width="72" DisplayMemberBinding="{Binding Size}"/>
                    <GridViewColumn Header="Video codec" Width="96" DisplayMemberBinding="{Binding VideoCodec}"/>
                    <GridViewColumn Header="Notes" Width="260" DisplayMemberBinding="{Binding Note}"/>
                  </GridView>
                </ListView.View>
              </ListView>
            </Expander>
            <TextBlock Text="Save to" FontWeight="SemiBold" Margin="0,16,0,6"/>
            <DockPanel>
              <Button x:Name="FolderButton" DockPanel.Dock="Right" Content="Change..." Padding="12,5" Margin="8,0,0,0"/>
              <TextBlock x:Name="FolderText" Style="{StaticResource Muted}" TextWrapping="NoWrap" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
            </DockPanel>
            <Button x:Name="DownloadButton" Style="{StaticResource Primary}" Content="Download" FontSize="16" Padding="14,10" Margin="0,18,0,0"/>
          </StackPanel>
        </Border>

        <Border x:Name="ProgressPanel" Style="{StaticResource Card}" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="CancelButton" DockPanel.Dock="Right" Content="Cancel" Margin="14,0,0,0" VerticalAlignment="Center"/>
            <StackPanel>
              <TextBlock x:Name="ProgressStatus" FontWeight="SemiBold" TextWrapping="Wrap"/>
              <ProgressBar x:Name="ProgressBar" Height="8" Margin="0,8" Foreground="#0F6CBD" Background="#E6EBF0" BorderThickness="0" AutomationProperties.Name="Progress"/>
              <TextBlock x:Name="ProgressDetail" Style="{StaticResource Muted}" FontSize="12"/>
            </StackPanel>
          </DockPanel>
        </Border>

        <Border x:Name="DonePanel" CornerRadius="8" Padding="16" Background="#E7F5EC" BorderBrush="#A9D8B8" BorderThickness="1" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="ShowFileButton" DockPanel.Dock="Right" Content="Show in folder" Margin="14,0,0,0" VerticalAlignment="Center"/>
            <StackPanel>
              <TextBlock Text="Download complete" FontWeight="SemiBold" Foreground="#0E5A2C"/>
              <TextBlock x:Name="DoneText" TextWrapping="Wrap" Margin="0,4,0,0"/>
            </StackPanel>
          </DockPanel>
        </Border>

        <Border Style="{StaticResource Card}" Padding="16,10" Margin="0,0,0,8">
          <Expander x:Name="NetworkExpander" Header="Network settings">
            <StackPanel Margin="0,12,0,6">
              <Label Content="Connection" Target="{Binding ElementName=ProxyModeBox}" Padding="0" Margin="0,0,0,6" FontWeight="SemiBold"/>
              <ComboBox x:Name="ProxyModeBox" DisplayMemberPath="Label" Padding="8,7" AutomationProperties.Name="Connection"/>
              <StackPanel x:Name="ProxyFields" Margin="0,12,0,0">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="110"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="100"/>
                  </Grid.ColumnDefinitions>
                  <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                  </Grid.RowDefinitions>
                  <Label Content="Type" Target="{Binding ElementName=ProxyTypeBox}" Padding="0" Margin="0,0,0,6" FontWeight="SemiBold"/>
                  <Label Content="Address" Target="{Binding ElementName=ProxyAddressBox}" Grid.Column="1" Padding="0" Margin="8,0,0,6" FontWeight="SemiBold"/>
                  <Label Content="Port" Target="{Binding ElementName=ProxyPortBox}" Grid.Column="2" Padding="0" Margin="8,0,0,6" FontWeight="SemiBold"/>
                  <ComboBox x:Name="ProxyTypeBox" Grid.Row="1" Padding="8,7" AutomationProperties.Name="Type"/>
                  <TextBox x:Name="ProxyAddressBox" Grid.Row="1" Grid.Column="1" Padding="8,7" Margin="8,0,0,0" BorderBrush="#8A97A5" AutomationProperties.Name="Address"/>
                  <TextBox x:Name="ProxyPortBox" Grid.Row="1" Grid.Column="2" Padding="8,7" Margin="8,0,0,0" BorderBrush="#8A97A5" AutomationProperties.Name="Port"/>
                </Grid>
                <TextBlock x:Name="ProxyNote" Style="{StaticResource Muted}" FontSize="12" Margin="0,8,0,0"/>
              </StackPanel>
              <DockPanel Margin="0,14,0,0">
                <Button x:Name="ProxyTestButton" DockPanel.Dock="Left" Content="Test connection" Margin="0,0,12,0" VerticalAlignment="Top"/>
                <TextBlock x:Name="ProxyMessage" TextWrapping="Wrap" VerticalAlignment="Center" AutomationProperties.LiveSetting="Polite"/>
              </DockPanel>
            </StackPanel>
          </Expander>
        </Border>

        <TextBlock Style="{StaticResource Muted}" FontSize="12" Margin="2,4,0,0" Text="Only download media you have permission to save."/>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@

$script:Window = [Windows.Markup.XamlReader]::Load((New-Object Xml.XmlNodeReader $xaml))
$script:Window.Height = [math]::Min($script:Window.Height, [Windows.SystemParameters]::WorkArea.Height)
$script:Ui = @{}
foreach ($node in $xaml.SelectNodes('//*[@*[local-name()="Name" and namespace-uri()="http://schemas.microsoft.com/winfx/2006/xaml"]]')) {
    $name = $node.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
    $control = $script:Window.FindName($name)
    if ($control) { $script:Ui[$name] = $control }
}

$script:Shared = [hashtable]::Synchronized(@{
    ToolLock  = (New-Object Threading.SemaphoreSlim(1, 1))
    Replacing = $false
})
$script:Tasks = New-Object System.Collections.ArrayList
$script:Setup = $null
$script:Video = $null
$script:VideoUrl = ''
$script:LastFile = ''
$script:Preferences = Get-Preferences
$script:Qualities = @()
$script:ExactFormats = @()
$script:MessageSource = @{ Text = ''; Kind = 'Info'; Values = @() }
$script:ToolStatusSource = { '' }
$script:UpdateResults = @()
$script:UpdateError = ''
$script:ProxyMessageSource = @{ Text = ''; Kind = 'Info'; Values = @() }

# ---------------------------------------------------------- Background tasks

function Start-BackgroundTask {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Body,
        [hashtable]$Arguments = @{},
        [Parameter(Mandatory = $true)][scriptblock]$OnSuccess,
        [Parameter(Mandatory = $true)][scriptblock]$OnFailure
    )

    if (@('update', 'proxytest') -notcontains $Name) {
        # Do not briefly show what the previous task last reported.
        $Ui.ProgressStatus.Text = ''
        $Ui.ProgressDetail.Text = ''
        $Ui.ProgressBar.IsIndeterminate = $true
    }
    $state = New-TaskState
    $runspace = [runspacefactory]::CreateRunspace()
    $runspace.Open()
    $shell = [powershell]::Create()
    $shell.Runspace = $runspace
    $null = $shell.AddScript({
        param($EnginePath, $Shared, $State, $Arguments, $BodyText)
        . $EnginePath
        # Messages meant for the terminal become the status shown in the window.
        function Write-Status { param([string]$Text, [string]$Kind) $State.Status = $Text }
        & ([scriptblock]::Create($BodyText)) @Arguments
    }.ToString()).AddArgument($script:EnginePath).AddArgument($script:Shared).AddArgument($state).AddArgument($Arguments).AddArgument($Body.ToString())

    $null = $script:Tasks.Add([pscustomobject]@{
        Name = $Name; Shell = $shell; Runspace = $runspace; State = $state
        Handle = $shell.BeginInvoke(); OnSuccess = $OnSuccess; OnFailure = $OnFailure
    })
    Update-Controls
}

function Get-RunningTask {
    param([string[]]$Name)
    return ($script:Tasks | Where-Object { $Name -contains $_.Name } | Select-Object -First 1)
}

function Update-Tasks {
    foreach ($task in @($script:Tasks)) {
        if (-not $task.Handle.IsCompleted) { continue }
        $script:Tasks.Remove($task)
        $result = $null
        $failure = $null
        try {
            $result = @($task.Shell.EndInvoke($task.Handle))
        } catch {
            $exception = $_.Exception
            while ($exception.InnerException) { $exception = $exception.InnerException }
            $failure = $exception.Message
            # yt-dlp explains the real reason in its own error output.
            $reported = Get-FriendlyError (@($task.Shell.Streams.Error | ForEach-Object { [string]$_ }) -join "`n")
            if ($reported) { $failure = $reported }
            $failure = ConvertTo-WindowMessage $failure
        }
        $task.Shell.Dispose()
        $task.Runspace.Dispose()
        if ($null -ne $failure) { & $task.OnFailure $failure $task.State } else { & $task.OnSuccess $result $task.State }
        Update-Controls
    }

    $working = Get-RunningTask @('find', 'download', 'setup')
    if ($working) {
        $Ui.ProgressStatus.Text = if ($working.State.Cancel) { Get-LocalText 'Cancelling...' } else { Get-LocalText $working.State.Status }
        $Ui.ProgressDetail.Text = Get-LocalDetail $working.State.Detail
        $Ui.ProgressBar.IsIndeterminate = $working.State.Percent -lt 0
        if ($working.State.Percent -ge 0) { $Ui.ProgressBar.Value = $working.State.Percent }
    }
    $updating = Get-RunningTask @('update')
    if ($updating -and $updating.State.Status) { $Ui.ToolStatus.Text = Get-LocalText $updating.State.Status }
}

# ------------------------------------------------------------------ Display

function Set-Visible {
    param($Control, [bool]$Visible)
    $Control.Visibility = if ($Visible) { 'Visible' } else { 'Collapsed' }
}

function Show-Message {
    param([string]$Text, [ValidateSet('Info', 'Error')][string]$Kind = 'Info', [string[]]$Values = @())

    # Kept in English so that it can be shown again in another language.
    $script:MessageSource = @{ Text = $Text; Kind = $Kind; Values = $Values }
    Set-Visible $Ui.MessagePanel ([bool]$Text)
    $Ui.MessageText.Text = Get-LocalText $Text @($Values | ForEach-Object { Get-LocalText $_ })
    $Ui.MessagePanel.Background = if ($Kind -eq 'Error') { '#FCE9E8' } else { '#E8F1FA' }
    $Ui.MessageText.Foreground = if ($Kind -eq 'Error') { '#8E1B16' } else { '#0B3E6F' }
}

function Set-ToolStatus {
    param([Parameter(Mandatory = $true)][scriptblock]$Source)

    $script:ToolStatusSource = $Source
    $Ui.ToolStatus.Text = [string](& $Source)
}

function Get-StaticTexts {
    param($Element)

    # Collects the English texts written in the window layout.
    if ($Element -isnot [Windows.DependencyObject]) { return }
    foreach ($property in @('Text', 'Content', 'Header')) {
        if (($property -eq 'Text') -and ($Element -isnot [Windows.Controls.TextBlock])) { continue }
        $member = $Element.PSObject.Properties[$property]
        if ($member -and ($member.Value -is [string]) -and $member.Value) {
            [pscustomobject]@{ Element = $Element; Property = $property; Text = $member.Value }
        }
    }
    $accessibleName = [Windows.Automation.AutomationProperties]::GetName($Element)
    if ($accessibleName) { [pscustomobject]@{ Element = $Element; Property = 'AccessibleName'; Text = $accessibleName } }
    foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($Element)) { Get-StaticTexts $child }
}

function Update-ChoiceTexts {
    # The lists hold translated copies, so the originals stay in English.
    $quality = $Ui.QualityBox.SelectedIndex
    $Ui.QualityBox.ItemsSource = @(foreach ($item in $script:Qualities) {
        $copy = $item | Select-Object *
        $copy.Label = Get-LocalText $item.Label
        $copy
    })
    $Ui.QualityBox.SelectedIndex = $quality

    $exact = $Ui.FormatList.SelectedIndex
    $Ui.FormatList.ItemsSource = @(foreach ($item in $script:ExactFormats) {
        $copy = $item | Select-Object *
        $copy.Type = Get-LocalText $item.Type
        $copy.Note = @([string]$item.Note -split ', ' | ForEach-Object { Get-LocalText $_ }) -join ', '
        $copy
    })
    $Ui.FormatList.SelectedIndex = $exact
}

function Update-SetupText {
    if (-not $script:Setup) { return }
    $missing = @(Get-MissingTools $script:Setup)
    $Ui.SetupText.Text = Get-LocalText 'To download videos, this app uses free, well-known tools. Still needed: {0}. Automatic setup downloads them from their official sources and checks each download. This can take a few minutes.' @($missing -join ', ')
}

function Set-WindowLanguage {
    param([string]$Code)

    Select-Language $Code
    $script:Window.Language = [Windows.Markup.XmlLanguage]::GetLanguage($script:LanguageCode)
    foreach ($item in $script:StaticTexts) {
        $translated = Get-LocalText $item.Text
        if ($item.Property -eq 'AccessibleName') {
            [Windows.Automation.AutomationProperties]::SetName($item.Element, $translated)
        } else {
            $item.Element.($item.Property) = $translated
        }
    }
    Update-ChoiceTexts
    Update-SetupText
    Update-ProxyTexts
    Show-Message $script:MessageSource.Text $script:MessageSource.Kind $script:MessageSource.Values
    Set-ToolStatus $script:ToolStatusSource
}

function Test-SetupReady {
    return ($script:Setup -and (@(Get-MissingTools $script:Setup).Count -eq 0))
}

function Update-Controls {
    $working = Get-RunningTask @('find', 'download', 'setup')
    $idle = -not $working
    $ready = [bool](Test-SetupReady)
    Set-Visible $Ui.ProgressPanel ([bool]$working)
    Set-Visible $Ui.CancelButton ([bool]($working -and ($working.Name -eq 'download')))
    Set-Visible $Ui.SetupPanel ([bool]($script:Setup -and -not $ready))
    Set-Visible $Ui.LinkPanel $ready
    Set-Visible $Ui.VideoPanel ([bool]($ready -and $script:Video))
    foreach ($name in @('FindButton', 'PasteButton', 'UrlBox', 'QualityBox', 'FormatExpander', 'FolderButton', 'DownloadButton', 'InstallButton', 'LocateButton', 'ProxyModeBox', 'ProxyFields')) {
        $Ui[$name].IsEnabled = $idle
    }
    $Ui.ProxyTestButton.IsEnabled = $idle -and -not (Get-RunningTask @('proxytest'))
    $Ui.UpdateButton.IsEnabled = $ready -and -not (Get-RunningTask @('update'))
    if ($script:Setup) { $Ui.FolderText.Text = $script:Setup.DownloadDirectory }
}

# -------------------------------------------------------------------- Proxy

function Get-SelectedProxyMode {
    if ($Ui.ProxyModeBox.SelectedItem) { return $Ui.ProxyModeBox.SelectedItem.Code }
    return $script:Preferences.ProxyMode
}

function Get-ProxyFromForm {
    return (ConvertTo-ProxyAddress ([string]$Ui.ProxyTypeBox.SelectedItem).ToLowerInvariant() $Ui.ProxyAddressBox.Text $Ui.ProxyPortBox.Text)
}

function Show-ProxyMessage {
    param([string]$Text, [ValidateSet('Info', 'Success', 'Error')][string]$Kind = 'Info', [string[]]$Values = @())

    $script:ProxyMessageSource = @{ Text = $Text; Kind = $Kind; Values = $Values }
    $Ui.ProxyMessage.Text = Get-LocalText $Text $Values
    $Ui.ProxyMessage.Foreground = switch ($Kind) { 'Error' { '#8E1B16' } 'Success' { '#0E5A2C' } default { '#566372' } }
}

function Update-ProxyTexts {
    $mode = Get-SelectedProxyMode
    $modes = @(
        [pscustomobject]@{ Code = 'system'; Label = (Get-LocalText 'Use Windows settings (recommended)') }
        [pscustomobject]@{ Code = 'manual'; Label = (Get-LocalText 'Use this proxy') }
        [pscustomobject]@{ Code = 'none'; Label = (Get-LocalText 'No proxy') }
    )
    $Ui.ProxyModeBox.ItemsSource = $modes
    $Ui.ProxyModeBox.SelectedItem = @($modes | Where-Object { $_.Code -eq $mode })[0]
    Update-ProxyFields
    Show-ProxyMessage $script:ProxyMessageSource.Text $script:ProxyMessageSource.Kind $script:ProxyMessageSource.Values
}

function Update-ProxyFields {
    Set-Visible $Ui.ProxyFields ((Get-SelectedProxyMode) -eq 'manual')
    $Ui.ProxyNote.Text = if ($Ui.ProxyTypeBox.SelectedItem -eq 'SOCKS5') {
        Get-LocalText 'SOCKS5 is used for videos and yt-dlp updates. Installing tools and updating Deno and FFmpeg use the Windows settings instead, and preview pictures are not shown. Choose HTTP if your proxy app offers it.'
    } else {
        Get-LocalText 'Your proxy app must already be running. This app only connects to it.'
    }
}

function Sync-Proxy {
    param([switch]$Quiet)

    # Applies what the form shows. An incomplete proxy stops the action instead
    # of silently connecting some other way.
    $mode = Get-SelectedProxyMode
    $proxy = $null
    if ($mode -eq 'manual') {
        $proxy = Get-ProxyFromForm
        if (-not $proxy) {
            if (-not $Quiet) {
                $Ui.NetworkExpander.IsExpanded = $true
                Show-ProxyMessage 'Enter the proxy address and a port from 1 to 65535. You can find both in your proxy app.' 'Error'
                $Ui.ProxyTestButton.BringIntoView()
            }
            return $false
        }
        # A pasted full address is split into the separate fields.
        $Ui.ProxyTypeBox.SelectedItem = $proxy.Type.ToUpperInvariant()
        $Ui.ProxyAddressBox.Text = $proxy.Address
        $Ui.ProxyPortBox.Text = $proxy.Port
        $script:Preferences.ProxyType = $proxy.Type
        $script:Preferences.ProxyAddress = $proxy.Address
        $script:Preferences.ProxyPort = $proxy.Port
    }
    $script:Preferences.ProxyMode = $mode
    Save-Preferences $script:Preferences
    Set-ProcessProxy $mode $proxy
    return $true
}

function Get-TaskConfiguration {
    $configuration = $script:Setup | Select-Object *
    $argument = Get-ProxyArgument $script:Preferences.ProxyMode (Get-ProxyFromForm)
    $configuration | Add-Member -NotePropertyName ProxyArgument -NotePropertyValue $argument -Force
    return $configuration
}

function Start-ProxyTest {
    if ((Get-RunningTask @('proxytest')) -or -not (Sync-Proxy)) { return }
    Show-ProxyMessage 'Testing the connection...'
    Start-BackgroundTask -Name 'proxytest' -Arguments @{ Mode = $script:Preferences.ProxyMode; Proxy = (Get-ProxyFromForm) } `
        -Body { param($Mode, $Proxy) Test-ProxyConnection $Mode $Proxy } `
        -OnSuccess {
            param($Result)
            $answer = $Result[-1]
            Show-ProxyMessage $answer.Text $(if ($answer.Success) { 'Success' } else { 'Error' }) $answer.Values
        } `
        -OnFailure { param($Message) Show-ProxyMessage 'YouTube could not be reached: {0}' 'Error' @($Message) }
}

# -------------------------------------------------------------------- Setup

function Save-Setup {
    try {
        Save-Configuration -YtDlpPath $script:Setup.YtDlpPath -FfmpegPath $script:Setup.FfmpegPath `
            -DenoPath $script:Setup.DenoPath -DownloadDirectory $script:Setup.DownloadDirectory
    } catch {
        Show-Message 'Your settings could not be saved: {0}' 'Error' @($_.Exception.Message)
    }
}

function Complete-Setup {
    param($Setup)

    $script:Setup = $Setup
    if (-not $Setup.DownloadDirectory -or -not (Test-Path -LiteralPath $Setup.DownloadDirectory -PathType Container)) {
        $Setup.DownloadDirectory = Get-DefaultDownloadDirectory
    }
    $missing = @(Get-MissingTools $Setup)
    if ($missing.Count -gt 0) {
        Update-SetupText
        Set-ToolStatus { Get-LocalText 'Setup is needed.' }
        return
    }
    Save-Setup
    Set-ToolStatus { Get-LocalText 'Tools are ready.' }
    $null = $Ui.UrlBox.Focus()
    if (Test-UpdateDue $script:Preferences) { Start-ToolUpdate }
}

function Start-Setup {
    param([scriptblock]$Body, [hashtable]$Arguments = @{})

    Show-Message ''
    Start-BackgroundTask -Name 'setup' -Body $Body -Arguments $Arguments `
        -OnSuccess {
            param($Result)
            Complete-Setup $Result[-1]
            if (-not (Test-SetupReady) -and $script:SetupMessage) { Show-Message $script:SetupMessage 'Error' }
        } `
        -OnFailure {
            param($Message)
            if (-not $script:Setup) {
                $script:Setup = [pscustomobject]@{ YtDlpPath = ''; FfmpegPath = ''; DenoPath = ''; DownloadDirectory = '' }
                Complete-Setup $script:Setup
            }
            Show-Message 'Setup did not finish: {0}' 'Error' @($Message)
        }
}

function Start-ToolUpdate {
    if ((Get-RunningTask @('update')) -or -not (Sync-Proxy)) { return }
    Start-BackgroundTask -Name 'update' -Arguments @{ Configuration = (Get-TaskConfiguration) } `
        -Body { param($Configuration) Update-AllTools $Configuration $Shared $State } `
        -OnSuccess {
            param($Result)
            $script:UpdateResults = @($Result)
            Set-ToolStatus {
                $Ui.ToolStatus.ToolTip = @($script:UpdateResults | ForEach-Object { "$($_.Tool): $(Get-LocalText $_.Result) ($(Get-LocalText $_.Detail))" }) -join "`n"
                Format-UpdateSummary $script:UpdateResults
            }
            # After a failure, the next start tries again.
            if (@($Result | Where-Object { $_.Result -eq 'failed' }).Count -eq 0) {
                $script:Preferences.LastUpdateCheck = [datetime]::UtcNow.ToString('yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
                Save-Preferences $script:Preferences
            }
        } `
        -OnFailure { param($Message) $script:UpdateError = $Message; Set-ToolStatus { Get-LocalText 'Updates could not be checked: {0}' @(Get-LocalText $script:UpdateError) } }
}

# ------------------------------------------------------------ Find a video

function Start-FindVideo {
    $url = $Ui.UrlBox.Text.Trim()
    if (-not (Test-SetupReady) -or (Get-RunningTask @('find', 'download', 'setup'))) { return }
    $script:Video = $null
    Set-Visible $Ui.DonePanel $false
    if (-not (Test-VideoUrl $url)) {
        Show-Message 'Paste a complete video link that starts with https:// or http://.' 'Error'
        Update-Controls
        return
    }
    Show-Message ''
    if (-not (Sync-Proxy)) { Update-Controls; return }
    $script:VideoUrl = $url
    Start-BackgroundTask -Name 'find' -Arguments @{ Configuration = (Get-TaskConfiguration); Url = $url } `
        -Body {
            param($Configuration, $Url)
            # The terminal app asks before using the first video of a playlist.
            # Here the window explains it, and the user decides by downloading.
            function Read-Host { $State.IsPlaylist = $true; return 'y' }
            Enter-ToolLock $Shared $State
            try { Get-VideoInformation -Configuration $Configuration -Url $Url } finally { $null = $Shared.ToolLock.Release() }
        } `
        -OnSuccess { param($Result, $State) Show-Video $Result[-1] $State.IsPlaylist } `
        -OnFailure { param($Message) Show-Message $Message 'Error' }
}

function Show-Video {
    param($Information, [bool]$IsPlaylist)

    if (Get-PropertyValue $Information 'is_live') {
        Show-Message 'This is a live stream that is still running. Try again after it has ended.' 'Error'
        return
    }
    $script:Video = $Information
    $title = Get-PropertyValue $Information 'title'
    $Ui.VideoTitle.Text = if ($title) { [string]$title } else { Get-LocalText 'Untitled video' }
    $Ui.VideoDetail.Text = (@((Get-PropertyValue $Information 'uploader'), (Format-Duration (Get-PropertyValue $Information 'duration'))) |
        Where-Object { $_ }) -join '  -  '

    $Ui.Thumbnail.Source = $null
    # Windows cannot fetch pictures through SOCKS, and going around the proxy
    # would reveal what is being watched.
    $usesSocks = ($script:Preferences.ProxyMode -eq 'manual') -and ($script:Preferences.ProxyType -eq 'socks5')
    $thumbnail = if ($usesSocks) { $null } else { Get-ThumbnailUrl $Information }
    Set-Visible $Ui.ThumbnailFrame ([bool]$thumbnail)
    if ($thumbnail) {
        try {
            $image = New-Object Windows.Media.Imaging.BitmapImage
            $image.BeginInit()
            $image.UriSource = New-Object Uri $thumbnail
            $image.DecodePixelWidth = 352
            $image.EndInit()
            $Ui.Thumbnail.Source = $image
        } catch {
            # The picture is only decoration.
        }
    }

    $choices = @(Get-QualityChoices $Information)
    $script:Qualities = $choices
    $preferred = 0
    for ($i = 0; $i -lt $choices.Count; $i++) {
        if ($choices[$i].Label -like '*MP4*') { $preferred = $i; break }
    }

    # The first two entries are the terminal app's own shortcuts. yt-dlp lists
    # the best formats last, so the order is reversed.
    $exactFormats = @(Get-FormatChoices $Information | Select-Object -Skip 2)
    [array]::Reverse($exactFormats)
    $script:ExactFormats = $exactFormats
    Update-ChoiceTexts
    $Ui.QualityBox.SelectedIndex = $preferred
    $Ui.FormatList.SelectedIndex = -1
    $Ui.FormatExpander.IsExpanded = $false

    if ($IsPlaylist) {
        Show-Message 'This link contains several videos. Only the first one, shown below, will be downloaded.'
    }
}

# ----------------------------------------------------------------- Download

function Start-Download {
    if (-not $script:Video -or (Get-RunningTask @('find', 'download', 'setup'))) { return }

    $choice = $Ui.QualityBox.SelectedItem
    $exact = $Ui.FormatList.SelectedItem
    if ($Ui.FormatExpander.IsExpanded -and $exact) {
        $choice = [pscustomobject]@{ Selector = $exact.Selector; Extra = @() }
    }
    if (-not $choice -or -not (Sync-Proxy)) { return }

    Show-Message ''
    Set-Visible $Ui.DonePanel $false
    Start-BackgroundTask -Name 'download' `
        -Arguments @{
            Configuration = Get-TaskConfiguration
            Url           = $script:VideoUrl
            Choice        = $choice
            AllParts      = ((Get-PropertyValue $script:Video '_type') -eq 'multi_video')
        } `
        -Body {
            param($Configuration, $Url, $Choice, $AllParts)
            Enter-ToolLock $Shared $State
            try { Invoke-WindowDownload $Configuration $Url $Choice $AllParts $State } finally { $null = $Shared.ToolLock.Release() }
        } `
        -OnSuccess {
            param($Result, $State)
            $script:LastFile = $State.FilePath
            $Ui.DoneText.Text = if ($State.FilePath) { [IO.Path]::GetFileName($State.FilePath) } else { Get-LocalText 'Saved in {0}' @($script:Setup.DownloadDirectory) }
            Set-Visible $Ui.DonePanel $true
            $Ui.DonePanel.BringIntoView()
        } `
        -OnFailure {
            param($Message, $State)
            if ($State.Cancel) {
                Show-Message 'The download was cancelled. Download the same video again to continue where it stopped.'
            } else {
                Show-Message $Message 'Error'
            }
        }
    $Ui.ProgressPanel.BringIntoView()
}

function Stop-Download {
    $task = Get-RunningTask @('download')
    if (-not $task) { return }
    $task.State.Cancel = $true
    Stop-ProcessTree $task.State.ProcessId
}

function Select-Folder {
    param([string]$Description, [string]$Start)

    $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
    try {
        $dialog.Description = $Description
        if ($Start) { $dialog.SelectedPath = $Start }
        if ($dialog.ShowDialog() -eq 'OK') { return $dialog.SelectedPath }
        return $null
    } finally {
        $dialog.Dispose()
    }
}

# ------------------------------------------------------------------- Events

$script:StaticTexts = @(Get-StaticTexts $script:Window | Where-Object { $_.Element -ne $script:Window })
$script:StaticTexts += @($Ui.FormatList.View.Columns | ForEach-Object { [pscustomobject]@{ Element = $_; Property = 'Header'; Text = [string]$_.Header } })

$Ui.ProxyTypeBox.ItemsSource = @('HTTP', 'SOCKS5')
$Ui.ProxyTypeBox.SelectedItem = $script:Preferences.ProxyType.ToUpperInvariant()
$Ui.ProxyAddressBox.Text = $script:Preferences.ProxyAddress
$Ui.ProxyPortBox.Text = $script:Preferences.ProxyPort

# The first start follows Windows; after that, the user's own choice is kept.
$startLanguage = if ($script:Preferences.Language) { $script:Preferences.Language } else { (Get-UICulture).Name }
Set-WindowLanguage $startLanguage
$Ui.LanguageBox.ItemsSource = @((Get-LanguageCatalog).Values)
$Ui.LanguageBox.SelectedItem = (Get-LanguageCatalog)[$script:LanguageCode]
$Ui.LanguageBox.Add_SelectionChanged({
    if (-not $Ui.LanguageBox.SelectedItem) { return }
    Set-WindowLanguage $Ui.LanguageBox.SelectedItem.Code
    $script:Preferences.Language = $script:LanguageCode
    Save-Preferences $script:Preferences
})

$null = Sync-Proxy -Quiet
$Ui.ProxyModeBox.Add_DropDownClosed({ Update-ProxyFields; Show-ProxyMessage ''; $null = Sync-Proxy -Quiet })
$Ui.ProxyModeBox.Add_SelectionChanged({ Update-ProxyFields })
$Ui.ProxyTypeBox.Add_SelectionChanged({ Update-ProxyFields })
foreach ($name in @('ProxyModeBox', 'ProxyTypeBox', 'ProxyAddressBox', 'ProxyPortBox')) {
    $Ui[$name].Add_LostKeyboardFocus({ $null = Sync-Proxy -Quiet })
}
$Ui.ProxyTestButton.Add_Click({ Start-ProxyTest })

$Ui.AutoUpdateBox.IsChecked = $script:Preferences.AutoUpdate
$Ui.AutoUpdateBox.Add_Click({
    $script:Preferences.AutoUpdate = [bool]$Ui.AutoUpdateBox.IsChecked
    Save-Preferences $script:Preferences
})
$Ui.UpdateButton.Add_Click({ Start-ToolUpdate })
$Ui.FindButton.Add_Click({ Start-FindVideo })
$Ui.UrlBox.Add_KeyDown({
    param($Source, $EventInfo)
    if ($EventInfo.Key -eq 'Return') { $EventInfo.Handled = $true; Start-FindVideo }
})
$Ui.PasteButton.Add_Click({
    try { $text = [Windows.Clipboard]::GetText().Trim() } catch { $text = '' }
    if ($text) {
        $Ui.UrlBox.Text = $text
        Start-FindVideo
    } else {
        Show-Message 'Copy a video link first, then select Paste.'
    }
})
$Ui.DownloadButton.Add_Click({ Start-Download })
$Ui.CancelButton.Add_Click({ Stop-Download })
$Ui.FolderButton.Add_Click({
    $folder = Select-Folder (Get-LocalText 'Choose where to save your videos') $script:Setup.DownloadDirectory
    if ($folder) {
        $script:Setup.DownloadDirectory = $folder
        Save-Setup
        Update-Controls
    }
})
$Ui.ShowFileButton.Add_Click({
    if ($script:LastFile -and (Test-Path -LiteralPath $script:LastFile)) {
        Start-Process explorer.exe -ArgumentList ('/select,"' + $script:LastFile + '"')
    } else {
        Start-Process explorer.exe -ArgumentList ('"' + $script:Setup.DownloadDirectory + '"')
    }
})
$Ui.InstallButton.Add_Click({
    if (-not (Sync-Proxy)) { return }
    $script:SetupMessage = ''
    Start-Setup -Body { param($Setup) Install-MissingTools $Setup } -Arguments @{ Setup = $script:Setup }
})
$Ui.LocateButton.Add_Click({
    $folder = Select-Folder (Get-LocalText 'Choose the folder that contains yt-dlp, FFmpeg and Deno') ''
    if ($folder) {
        $script:SetupMessage = 'Some tools were not found in that folder. Choose another folder, or let the app install the rest.'
        Start-Setup -Body { param($Setup, $Directory) $State.Status = 'Looking for the tools...'; Find-ToolsInDirectory $Setup $Directory } `
            -Arguments @{ Setup = $script:Setup; Directory = $folder }
    }
})

$script:Window.Add_Closing({
    param($Source, $EventInfo)
    if ($script:Shared.Replacing) {
        $EventInfo.Cancel = $true
        Show-Message 'A tool is being updated. Please close the app in a few seconds.'
        return
    }
    if (Get-RunningTask @('download')) {
        $answer = [Windows.MessageBox]::Show($script:Window, (Get-LocalText 'A download is still running. Stop it and close the app?'), 'Easy Video Downloader', 'YesNo', 'Question')
        if ($answer -ne 'Yes') { $EventInfo.Cancel = $true; return }
        Stop-Download
    }
})
$script:Window.Dispatcher.Add_UnhandledException({
    param($Source, $EventInfo)
    $EventInfo.Handled = $true
    Show-Message 'Something went wrong: {0}' 'Error' @($EventInfo.Exception.Message)
})

$script:Timer = New-Object Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromMilliseconds(150)
$script:Timer.Add_Tick({ Update-Tasks })
$script:Window.Add_Loaded({
    $script:Timer.Start()
    $script:SetupMessage = ''
    Set-ToolStatus { Get-LocalText 'Checking tools...' }
    Start-Setup -Body { $State.Status = 'Getting ready...'; Get-ToolSetup }
})

if (-not $skipWindow) {
    $null = $script:Window.ShowDialog()
    $script:Timer.Stop()
    # Ends any background check that is still waiting on the network.
    [Environment]::Exit(0)
}

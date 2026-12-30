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
              <TextBox x:Name="UrlBox" Padding="8,7" VerticalContentAlignment="Center" BorderBrush="#8A97A5" AutomationProperties.Name="Video link"
                       AcceptsReturn="True" MaxLines="5" VerticalScrollBarVisibility="Auto"/>
            </DockPanel>
            <TextBlock Style="{StaticResource Muted}" FontSize="12" Margin="0,6,0,0" Text="Paste one link, a playlist or channel, or several links on separate lines."/>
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
                <Button x:Name="PlaylistButton" Content="Show the whole playlist" HorizontalAlignment="Left" Padding="10,4" FontSize="12" Margin="0,8,0,0"/>
              </StackPanel>
            </DockPanel>
            <StackPanel x:Name="ListPanel" Margin="0,0,0,16">
              <CheckBox x:Name="SelectAllBox" Content="Select all" IsChecked="True" Margin="6,0,0,6"/>
              <ListBox x:Name="VideoList" Height="210" ScrollViewer.HorizontalScrollBarVisibility="Disabled" HorizontalContentAlignment="Stretch" AutomationProperties.LabeledBy="{Binding ElementName=VideoTitle}">
                <ListBox.ItemTemplate>
                  <DataTemplate>
                    <DockPanel>
                      <TextBlock DockPanel.Dock="Right" Text="{Binding Duration}" Foreground="#566372" Margin="10,0,4,0"/>
                      <CheckBox IsChecked="{Binding Selected}" VerticalContentAlignment="Center">
                        <TextBlock Text="{Binding Title}" TextTrimming="CharacterEllipsis"/>
                      </CheckBox>
                    </DockPanel>
                  </DataTemplate>
                </ListBox.ItemTemplate>
              </ListBox>
            </StackPanel>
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
            <Expander x:Name="OptionsExpander" Header="More options" Margin="0,10,0,0">
              <StackPanel Margin="26,10,0,0">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>
                  <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                  </Grid.RowDefinitions>
                  <Label Content="Subtitles" Target="{Binding ElementName=SubtitleBox}" Padding="0" Margin="0,0,0,6" FontWeight="SemiBold"/>
                  <Label Content="Save subtitles" Target="{Binding ElementName=SubtitleModeBox}" Grid.Column="1" Padding="0" Margin="8,0,0,6" FontWeight="SemiBold"/>
                  <ComboBox x:Name="SubtitleBox" Grid.Row="1" DisplayMemberPath="Label" Padding="8,7" AutomationProperties.Name="Subtitles"/>
                  <ComboBox x:Name="SubtitleModeBox" Grid.Row="1" Grid.Column="1" DisplayMemberPath="Label" Padding="8,7" Margin="8,0,0,0" AutomationProperties.Name="Save subtitles"/>
                </Grid>
                <CheckBox x:Name="DetailsBox" Content="Add title, artist and cover picture" Margin="0,14,0,0"/>
                <CheckBox x:Name="DanmakuBox" Content="Save danmaku (Bilibili's scrolling comments)" Margin="0,10,0,0"/>
                <StackPanel x:Name="PartPanel" Margin="0,14,0,0">
                  <TextBlock Text="Only download a part (optional)" FontWeight="SemiBold" Margin="0,0,0,6"/>
                  <WrapPanel>
                    <Label Content="From" Target="{Binding ElementName=PartFromBox}" Padding="0" VerticalAlignment="Center"/>
                    <TextBox x:Name="PartFromBox" Width="90" Padding="8,6" Margin="8,0,16,0" BorderBrush="#8A97A5" AutomationProperties.Name="From"/>
                    <Label Content="To" Target="{Binding ElementName=PartToBox}" Padding="0" VerticalAlignment="Center"/>
                    <TextBox x:Name="PartToBox" Width="90" Padding="8,6" Margin="8,0,0,0" BorderBrush="#8A97A5" AutomationProperties.Name="To"/>
                  </WrapPanel>
                  <TextBlock Style="{StaticResource Muted}" FontSize="12" Margin="0,6,0,0" Text="For example 1:30 to 3:00. The part may start a few seconds early."/>
                </StackPanel>
              </StackPanel>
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
            <StackPanel>
              <TextBlock x:Name="ProgressStatus" FontWeight="SemiBold" TextWrapping="Wrap"/>
              <ProgressBar x:Name="ProgressBar" Height="8" Margin="0,8" Foreground="#0F6CBD" Background="#E6EBF0" BorderThickness="0" AutomationProperties.Name="Progress"/>
              <TextBlock x:Name="ProgressDetail" Style="{StaticResource Muted}" FontSize="12"/>
            </StackPanel>
          </DockPanel>
        </Border>

        <Border x:Name="QueuePanel" Style="{StaticResource Card}" Visibility="Collapsed">
          <StackPanel>
            <DockPanel Margin="0,0,0,8">
              <Button x:Name="ClearQueueButton" DockPanel.Dock="Right" Content="Clear finished" Padding="10,4" FontSize="12" Margin="8,0,0,0"/>
              <Button x:Name="CancelAllButton" DockPanel.Dock="Right" Content="Cancel all" Padding="10,4" FontSize="12" Margin="8,0,0,0"/>
              <TextBlock Text="Downloads" FontWeight="SemiBold" VerticalAlignment="Center"/>
              <TextBlock x:Name="QueueSummary" Style="{StaticResource Muted}" FontSize="12" Margin="12,0,0,0" VerticalAlignment="Center" AutomationProperties.LiveSetting="Polite"/>
            </DockPanel>
            <ListBox x:Name="QueueList" MaxHeight="300" BorderThickness="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled" HorizontalContentAlignment="Stretch" AutomationProperties.Name="Downloads">
              <ListBox.ItemTemplate>
                <DataTemplate>
                  <DockPanel Margin="0,6">
                    <Button DockPanel.Dock="Right" Tag="remove" Content="{Binding Remove}" Visibility="{Binding RemoveVisible}" Padding="10,4" FontSize="12" Margin="8,0,0,0" VerticalAlignment="Center"/>
                    <Button DockPanel.Dock="Right" Tag="action" Content="{Binding Action}" Visibility="{Binding ActionVisible}" Padding="10,4" FontSize="12" Margin="8,0,0,0" VerticalAlignment="Center"/>
                    <StackPanel>
                      <TextBlock Text="{Binding Title}" TextTrimming="CharacterEllipsis" FontWeight="SemiBold"/>
                      <ProgressBar Value="{Binding Percent, Mode=OneWay}" IsIndeterminate="{Binding Waiting}" Visibility="{Binding BarVisible}" Height="6" Margin="0,6,0,4" Foreground="#0F6CBD" Background="#E6EBF0" BorderThickness="0"/>
                      <TextBlock Text="{Binding Detail}" Foreground="#566372" FontSize="12" TextWrapping="Wrap"/>
                    </StackPanel>
                  </DockPanel>
                </DataTemplate>
              </ListBox.ItemTemplate>
            </ListBox>
          </StackPanel>
        </Border>
        <Border Style="{StaticResource Card}" Padding="16,10" Margin="0,0,0,8">
          <Expander x:Name="SignInExpander" Header="Account sign-in">
            <StackPanel Margin="0,12,0,6">
              <Label Content="Use my account from" Target="{Binding ElementName=SignInBox}" Padding="0" Margin="0,0,0,6" FontWeight="SemiBold"/>
              <ComboBox x:Name="SignInBox" DisplayMemberPath="Label" Padding="8,7" AutomationProperties.Name="Use my account from"/>
              <StackPanel x:Name="AccountPanel" Margin="0,6,0,0">

                <DockPanel Margin="0,6,0,0">
                  <Button x:Name="BilibiliButton" DockPanel.Dock="Right" Padding="12,5" MinWidth="110"/>
                  <TextBlock Text="Bilibili" Width="90" VerticalAlignment="Center"/>
                  <TextBlock x:Name="BilibiliText" Style="{StaticResource Muted}" VerticalAlignment="Center"/>
                </DockPanel>
                <TextBlock x:Name="AccountMessage" TextWrapping="Wrap" Margin="0,8,0,0" AutomationProperties.LiveSetting="Polite"/>
                <TextBlock Style="{StaticResource Muted}" FontSize="12" Margin="0,8,0,0" Text="This app never sees your password. Your sign-in is stored encrypted on this computer only."/>
              </StackPanel>
              <DockPanel x:Name="CookiePanel" Margin="0,10,0,0">
                <Button x:Name="CookieButton" DockPanel.Dock="Right" Content="Choose file..." Padding="12,5" Margin="8,0,0,0"/>
                <TextBlock x:Name="CookieText" Style="{StaticResource Muted}" TextWrapping="NoWrap" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
              </DockPanel>
              <TextBlock Style="{StaticResource Muted}" FontSize="12" Margin="0,10,0,0" Text="Only use this for videos your account may watch. It gives yt-dlp access to your signed-in sessions, and sites may restrict accounts that download a lot. For Firefox, sign in to the site there first."/>
            </StackPanel>
          </Expander>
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
    ToolLock       = (New-Object Threading.SemaphoreSlim(8, 8))
    ToolUsers      = 8
    Replacing      = $false
    PrivateFolders = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
    Accounts       = [hashtable]::Synchronized(@{})
})
$script:Tasks = New-Object System.Collections.ArrayList
$script:Setup = $null
$script:Video = $null
$script:VideoUrl = ''
$script:VideoIndex = 1
$script:List = $null
$script:SubtitleItems = @()
$script:QueueItems = New-Object System.Collections.ArrayList
$script:CurrentItem = $null
$script:NextItemId = 1

# Rows of a DataTable tell the window about their changes by themselves.
$script:ListTable = New-Object Data.DataTable
foreach ($column in @(@('Selected', [bool]), @('Title', [string]), @('Duration', [string]), @('Position', [int]))) { $null = $script:ListTable.Columns.Add($column[0], $column[1]) }
$script:QueueTable = New-Object Data.DataTable
foreach ($column in @(@('Id', [int]), @('Title', [string]), @('Detail', [string]), @('Percent', [double]), @('Waiting', [bool]), @('BarVisible', [string]),
        @('Action', [string]), @('ActionVisible', [string]), @('Remove', [string]), @('RemoveVisible', [string]))) { $null = $script:QueueTable.Columns.Add($column[0], $column[1]) }
$script:Preferences = Get-Preferences
$script:Qualities = @()
$script:ExactFormats = @()
$script:MessageSource = @{ Text = ''; Kind = 'Info'; Values = @() }
$script:ToolStatusSource = { '' }
$script:UpdateResults = @()
$script:UpdateError = ''
$script:ProxyMessageSource = @{ Text = ''; Kind = 'Info'; Values = @() }
$script:AccountMessageSource = @{ Text = ''; Kind = 'Info' }

# ---------------------------------------------------------- Background tasks

function Start-BackgroundTask {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Body,
        [hashtable]$Arguments = @{},
        [Parameter(Mandatory = $true)][scriptblock]$OnSuccess,
        [Parameter(Mandatory = $true)][scriptblock]$OnFailure
    )

    if (@('find', 'setup') -contains $Name) {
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

    $working = Get-RunningTask @('find', 'setup')
    if ($working) { $Ui.ProgressStatus.Text = Get-LocalText $working.State.Status }
    $signingIn = Get-RunningTask @('signin')
    if ($signingIn -and ($signingIn.State.Status -ne $script:AccountMessageSource.Text)) { Show-AccountMessage $signingIn.State.Status }
    if ($script:CurrentItem) { Update-QueueRow $script:CurrentItem }
    Start-NextDownload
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
    Update-OptionTexts
    Update-ListTexts
    Update-SetupText
    Update-SignInTexts
    Update-ProxyTexts
    foreach ($item in @($script:QueueItems)) { Update-QueueRow $item }
    Update-QueueSummary
    Show-Message $script:MessageSource.Text $script:MessageSource.Kind $script:MessageSource.Values
    Set-ToolStatus $script:ToolStatusSource
}

function Test-SetupReady {
    return ($script:Setup -and (@(Get-MissingTools $script:Setup).Count -eq 0))
}

function Update-Controls {
    # Videos can be looked up while others are downloading.
    $working = Get-RunningTask @('find', 'setup')
    $idle = -not $working
    $ready = [bool](Test-SetupReady)
    Set-Visible $Ui.ProgressPanel ([bool]$working)
    Set-Visible $Ui.QueuePanel ($script:QueueItems.Count -gt 0)
    Set-Visible $Ui.SetupPanel ([bool]($script:Setup -and -not $ready))
    Set-Visible $Ui.LinkPanel $ready
    Set-Visible $Ui.VideoPanel ([bool]($ready -and ($script:Video -or $script:List)))
    Set-Visible $Ui.ListPanel ([bool]$script:List)
    Set-Visible $Ui.PartPanel (-not $script:List)
    $addresses = if ($script:List) { @($script:List.Items | ForEach-Object { $_.Url }) } else { @($script:VideoUrl) }
    Set-Visible $Ui.DanmakuBox (@($addresses | Where-Object { Test-DanmakuSite $_ }).Count -gt 0)
    $Ui.BilibiliButton.IsEnabled = $idle -and -not (Get-RunningTask @('signin'))
    Set-Visible $Ui.FormatExpander (-not $script:List)
    Set-Visible $Ui.PlaylistButton ([bool]($script:Video -and (Get-PlaylistLink $script:VideoUrl)))
    foreach ($name in @('FindButton', 'PasteButton', 'UrlBox', 'QualityBox', 'FormatExpander', 'FolderButton', 'DownloadButton', 'InstallButton', 'LocateButton', 'ProxyModeBox', 'ProxyFields', 'SignInBox', 'CookiePanel', 'PlaylistButton', 'ListPanel', 'OptionsExpander')) {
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
    # The form may be half edited while the queue moves on, so the saved values
    # are used.
    $proxy = ConvertTo-ProxyAddress $script:Preferences.ProxyType $script:Preferences.ProxyAddress $script:Preferences.ProxyPort
    $configuration | Add-Member -NotePropertyName ProxyArgument -NotePropertyValue (Get-ProxyArgument $script:Preferences.ProxyMode $proxy) -Force
    $configuration | Add-Member -NotePropertyName SignIn -NotePropertyValue $script:Preferences.SignIn -Force
    $configuration | Add-Member -NotePropertyName CookieFile -NotePropertyValue $script:Preferences.CookieFile -Force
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

# ------------------------------------------------------------------ Sign-in

function Update-SignInTexts {
    $choices = @(
        [pscustomobject]@{ Code = 'off'; Label = (Get-LocalText 'Nowhere (not signed in)') }
        [pscustomobject]@{ Code = 'app'; Label = (Get-LocalText 'My Bilibili sign-in') }
        [pscustomobject]@{ Code = 'firefox'; Label = (Get-LocalText 'Firefox (YouTube and other sites)') }
        [pscustomobject]@{ Code = 'file'; Label = (Get-LocalText 'Cookies file (cookies.txt)') }
    )
    $selected = $script:Preferences.SignIn
    $Ui.SignInBox.ItemsSource = $choices
    $Ui.SignInBox.SelectedItem = @($choices | Where-Object { $_.Code -eq $selected })[0]
    $Ui.CookieText.Text = if ($script:Preferences.CookieFile) { $script:Preferences.CookieFile } else { Get-LocalText 'No file chosen' }
    foreach ($site in $script:AccountSites) {
        $signedIn = Test-Account $site.Code
        $Ui["$($site.Name)Text"].Text = if ($signedIn) { Get-LocalText 'Signed in' } else { Get-LocalText 'Not signed in' }
        $Ui["$($site.Name)Button"].Content = if ($signedIn) { Get-LocalText 'Sign out' } else { Get-LocalText 'Sign in' }
        [Windows.Automation.AutomationProperties]::SetName($Ui["$($site.Name)Button"], "$($site.Name): $($Ui["$($site.Name)Button"].Content)")
    }
    Show-AccountMessage $script:AccountMessageSource.Text $script:AccountMessageSource.Kind
    Update-SignInPanels
}

function Update-SignInPanels {
    # The sign-in buttons also show while nothing is chosen, so they are found.
    Set-Visible $Ui.AccountPanel (@('off', 'app') -contains $script:Preferences.SignIn)
    Set-Visible $Ui.CookiePanel ($script:Preferences.SignIn -eq 'file')
}

function Show-AccountMessage {
    param([string]$Text, [ValidateSet('Info', 'Error')][string]$Kind = 'Info')

    $script:AccountMessageSource = @{ Text = $Text; Kind = $Kind }
    Set-Visible $Ui.AccountMessage ([bool]$Text)
    $Ui.AccountMessage.Text = Get-LocalText $Text
    $Ui.AccountMessage.Foreground = if ($Kind -eq 'Error') { '#8E1B16' } else { '#0B3E6F' }
}

function Set-SignInMode {
    param([string]$Mode)

    $script:Preferences.SignIn = $Mode
    Save-Preferences $script:Preferences
    Update-SignInTexts
}

function Invoke-AccountButton {
    param([string]$Code)

    if (Test-Account $Code) {
        Remove-Account $Code
        Show-AccountMessage ''
        $left = @($script:AccountSites | Where-Object { Test-Account $_.Code }).Count
        Set-SignInMode $(if ($left -eq 0) { 'off' } else { $script:Preferences.SignIn })
        return
    }
    if ((Get-RunningTask @('signin')) -or -not (Sync-Proxy)) { return }
    $configuration = Get-TaskConfiguration
    Start-BackgroundTask -Name 'signin' -Arguments @{ Code = $Code; ProxyArgument = $configuration.ProxyArgument } `
        -Body { param($Code, $ProxyArgument) Invoke-AccountSignIn $Code $ProxyArgument $Shared $State } `
        -OnSuccess { Show-Message ''; Show-AccountMessage ''; Set-SignInMode 'app' } `
        -OnFailure { param($Message) Show-AccountMessage $Message 'Error'; Update-SignInTexts }
}

function Test-SignIn {
    # Stops with an explanation instead of continuing without the account.
    $problem = ''
    if (($script:Preferences.SignIn -eq 'firefox') -and -not (Test-FirefoxProfile)) {
        $problem = 'Firefox was not found on this computer. Install it and sign in to the site there, or use a cookies file.'
    } elseif (($script:Preferences.SignIn -eq 'file') -and
        (-not $script:Preferences.CookieFile -or -not (Test-Path -LiteralPath $script:Preferences.CookieFile -PathType Leaf))) {
        $problem = 'Choose a cookies.txt file first.'
    } elseif (($script:Preferences.SignIn -eq 'app') -and -not @($script:AccountSites | Where-Object { Test-Account $_.Code }).Count) {
        $problem = 'Sign in to Bilibili first.'
    }
    if (-not $problem) { return $true }
    $Ui.SignInExpander.IsExpanded = $true
    Show-Message $problem 'Error'
    return $false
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
    if (-not (Test-SetupReady) -or (Get-RunningTask @('find', 'setup'))) { return }
    $script:Video = $null
    $script:List = $null
    $links = @(Get-LinksFromText $Ui.UrlBox.Text)
    if ($links.Count -eq 0) {
        Show-Message 'Paste a complete video link that starts with https:// or http://.' 'Error'
        Update-Controls
        return
    }
    Show-Message ''
    if (-not (Test-SignIn) -or -not (Sync-Proxy)) { Update-Controls; return }
    if ($links.Count -gt 1) {
        $items = @($links | ForEach-Object { [pscustomobject]@{ Title = $_; Url = $_; Index = 1; Duration = '' } })
        Show-VideoList ([pscustomobject]@{ Title = ''; Items = $items; Limited = $false })
        Update-Controls
        return
    }
    Find-Link $links[0]
}

function Find-Link {
    param([string]$Url)

    Start-BackgroundTask -Name 'find' -Arguments @{ Configuration = (Get-TaskConfiguration); Url = $Url } `
        -Body {
            param($Configuration, $Url)
            Enter-ToolLock $Shared $State
            $private = ''
            try {
                $private = Enter-SignIn $Configuration $Shared
                Get-LinkInformation $Configuration $Url
            } finally {
                Exit-SignIn $private $Shared
                $null = $Shared.ToolLock.Release()
            }
        } `
        -OnSuccess {
            param($Result)
            $found = $Result[-1]
            if ($found.Kind -eq 'list') {
                Show-VideoList $found
            } else {
                Show-Video $found.Information $found.Url $found.Index
            }
        } `
        -OnFailure { param($Message) Show-Message $Message 'Error' }
}

function Set-PreferredQuality {
    $preferred = 0
    for ($i = 0; $i -lt $script:Qualities.Count; $i++) {
        if ($script:Qualities[$i].Label -like '*MP4*') { $preferred = $i; break }
    }
    $Ui.QualityBox.SelectedIndex = $preferred
}

function Show-Video {
    param($Information, [string]$Url, [int]$Index = 1)

    if (Get-PropertyValue $Information 'is_live') {
        Show-Message 'This is a live stream that is still running. Try again after it has ended.' 'Error'
        return
    }
    $script:Video = $Information
    $script:VideoUrl = $Url
    $script:VideoIndex = $Index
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

    # The first two entries are the terminal app's own shortcuts. yt-dlp lists
    # the best formats last, so the order is reversed.
    $exactFormats = @(Get-FormatChoices $Information | Select-Object -Skip 2)
    [array]::Reverse($exactFormats)
    $script:ExactFormats = $exactFormats
    $script:Qualities = @(Get-QualityChoices $Information)
    $script:SubtitleItems = @(Get-SubtitleChoices $Information $script:LanguageCode)
    Update-ChoiceTexts
    Update-OptionTexts
    Set-PreferredQuality
    $Ui.FormatList.SelectedIndex = -1
    $Ui.FormatExpander.IsExpanded = $false
    $Ui.PartFromBox.Text = ''
    $Ui.PartToBox.Text = ''
    Update-ListTexts
}

function Show-VideoList {
    param($Found)

    $script:List = $Found
    $Ui.Thumbnail.Source = $null
    Set-Visible $Ui.ThumbnailFrame $false
    $Ui.VideoList.ItemsSource = $null
    $script:ListTable.Clear()
    for ($i = 0; $i -lt $Found.Items.Count; $i++) {
        $null = $script:ListTable.Rows.Add($true, $Found.Items[$i].Title, $Found.Items[$i].Duration, $i)
    }
    $Ui.VideoList.ItemsSource = $script:ListTable.DefaultView
    $Ui.SelectAllBox.IsChecked = $true

    $script:ExactFormats = @()
    $script:Qualities = @(Get-ListQualityChoices)
    $script:SubtitleItems = @(Get-SubtitleChoices $null '')
    Update-ChoiceTexts
    Update-OptionTexts
    Set-PreferredQuality
    Update-ListTexts
    if ($Found.Limited) { Show-Message 'Only the first {0} videos are listed.' 'Info' @([string]$script:PlaylistLimit) }
}

function Update-ListTexts {
    if ($script:List) {
        $Ui.VideoTitle.Text = if ($script:List.Title) { $script:List.Title } else { Get-LocalText 'Several links' }
        $Ui.VideoDetail.Text = Get-LocalText 'Videos: {0}' @($script:List.Items.Count)
        $Ui.DownloadButton.Content = Get-LocalText 'Download selected ({0})' @(@($script:ListTable.Select('Selected = true')).Count)
    } else {
        $Ui.DownloadButton.Content = Get-LocalText 'Download'
    }
}

# ----------------------------------------------------------------- Options

function Update-OptionTexts {
    $language = $script:Preferences.SubtitleLanguage
    $choices = @([pscustomobject]@{ Code = ''; Label = (Get-LocalText 'No subtitles') })
    $choices += @(foreach ($item in $script:SubtitleItems) {
        [pscustomobject]@{ Code = $item.Code; Label = $(if ($item.Automatic) { Get-LocalText '{0} (automatic)' @($item.Name) } else { $item.Name }) }
    })
    # A remembered "en" also fits a video that offers "en-GB" or "en-orig".
    $family = ($language -split '[-,]')[0]
    $match = @($choices | Where-Object { $_.Code -eq $language }) + @($choices | Where-Object { $_.Code -and $family -and (($_.Code -split '[-,]')[0] -eq $family) })
    $Ui.SubtitleBox.ItemsSource = $choices
    $Ui.SubtitleBox.SelectedItem = if ($match.Count -gt 0) { $match[0] } else { $choices[0] }

    $mode = $script:Preferences.SubtitleMode
    $modes = @(
        [pscustomobject]@{ Code = 'embed'; Label = (Get-LocalText 'Inside the video') }
        [pscustomobject]@{ Code = 'file'; Label = (Get-LocalText 'As a separate .srt file') }
    )
    $Ui.SubtitleModeBox.ItemsSource = $modes
    $Ui.SubtitleModeBox.SelectedItem = @($modes | Where-Object { $_.Code -eq $mode })[0]
}

function Save-Options {
    if ($Ui.SubtitleBox.SelectedItem) { $script:Preferences.SubtitleLanguage = $Ui.SubtitleBox.SelectedItem.Code }
    if ($Ui.SubtitleModeBox.SelectedItem) { $script:Preferences.SubtitleMode = $Ui.SubtitleModeBox.SelectedItem.Code }
    $script:Preferences.AddDetails = [bool]$Ui.DetailsBox.IsChecked
    $script:Preferences.Danmaku = [bool]$Ui.DanmakuBox.IsChecked
    Save-Preferences $script:Preferences
}

# --------------------------------------------------------------- Downloads

function Start-Download {
    if ((-not $script:Video -and -not $script:List) -or (Get-RunningTask @('find', 'setup'))) { return }

    $choice = $Ui.QualityBox.SelectedItem
    $exact = $Ui.FormatList.SelectedItem
    if (-not $script:List -and $Ui.FormatExpander.IsExpanded -and $exact) {
        $choice = [pscustomobject]@{ Selector = $exact.Selector; Extra = @(); Kind = 'exact'; Container = $exact.Container; Tag = $exact.Id }
    }
    if (-not $choice -or -not (Test-SignIn) -or -not (Sync-Proxy)) { return }

    $section = $null
    if (-not $script:List) {
        try {
            $section = Get-DownloadSection $Ui.PartFromBox.Text $Ui.PartToBox.Text
        } catch {
            $Ui.OptionsExpander.IsExpanded = $true
            Show-Message $_.Exception.Message 'Error'
            return
        }
    }
    Save-Options
    $options = [pscustomobject]@{
        Subtitles    = $script:Preferences.SubtitleLanguage
        SubtitleMode = $script:Preferences.SubtitleMode
        AddDetails   = $script:Preferences.AddDetails
        Danmaku      = $script:Preferences.Danmaku
        Section      = $section
    }

    if ($script:List) {
        $rows = @($script:ListTable.Select('Selected = true'))
        if ($rows.Count -eq 0) { Show-Message 'Select at least one video.' 'Error'; return }
        foreach ($row in $rows) {
            $entry = $script:List.Items[$row['Position']]
            Add-QueueItem $entry.Title $entry.Url $entry.Index $choice $options $false
        }
    } else {
        Add-QueueItem $Ui.VideoTitle.Text $script:VideoUrl $script:VideoIndex $choice $options ((Get-PropertyValue $script:Video '_type') -eq 'multi_video')
    }

    # Ready for the next link while this one downloads.
    Show-Message ''
    $script:Video = $null
    $script:List = $null
    $Ui.UrlBox.Text = ''
    Update-QueueSummary
    Start-NextDownload
    Update-Controls
    $Ui.QueuePanel.BringIntoView()
}

function Add-QueueItem {
    param([string]$Title, [string]$Url, [int]$Index, $Choice, $Options, [bool]$AllParts)

    $item = [pscustomobject]@{
        Id = $script:NextItemId; Title = $Title; Url = $Url; Index = $Index; Choice = $Choice; Options = $Options; AllParts = $AllParts
        Directory = $script:Setup.DownloadDirectory; Status = 'waiting'; Error = ''; Note = ''; FilePath = ''; State = $null; Row = $null
    }
    $script:NextItemId++
    $item.Row = $script:QueueTable.Rows.Add($item.Id, $Title, '', 0, $false, 'Collapsed', '', 'Collapsed', '', 'Collapsed')
    $null = $script:QueueItems.Add($item)
    Update-QueueRow $item
}

function Update-QueueRow {
    param($Item)

    $detail = ''
    $action = ''
    $canRemove = $true
    $percent = -1
    switch ($Item.Status) {
        'waiting' { $detail = Get-LocalText 'Waiting' }
        'running' {
            $canRemove = $false
            $action = 'Cancel'
            if ($Item.State.Title) { $Item.Title = $Item.State.Title }
            $percent = $Item.State.Percent
            $status = if ($Item.State.Cancel) { 'Cancelling...' } else { $Item.State.Status }
            $detail = @((Get-LocalText $status), (Get-LocalDetail $Item.State.Detail) | Where-Object { $_ }) -join '  -  '
        }
        'done' {
            $action = 'Show in folder'
            $detail = @((Get-LocalText 'Download complete'), [IO.Path]::GetFileName($Item.FilePath), (Get-LocalText $Item.Note) | Where-Object { $_ }) -join '  -  '
        }
        'failed' { $action = 'Retry'; $detail = Get-LocalText $Item.Error }
        'cancelled' { $action = 'Retry'; $detail = Get-LocalText 'Cancelled' }
    }
    $values = @{
        Title         = $Item.Title
        Detail        = $detail
        Percent       = [double][math]::Max(0, $percent)
        Waiting       = [bool](($Item.Status -eq 'running') -and ($percent -lt 0))
        BarVisible    = $(if ($Item.Status -eq 'running') { 'Visible' } else { 'Collapsed' })
        Action        = $(if ($action) { Get-LocalText $action } else { '' })
        ActionVisible = $(if ($action) { 'Visible' } else { 'Collapsed' })
        Remove        = Get-LocalText 'Remove'
        RemoveVisible = $(if ($canRemove) { 'Visible' } else { 'Collapsed' })
    }
    # Unchanged values are left alone, so the list does not flicker.
    foreach ($name in $values.Keys) {
        if ($Item.Row[$name] -ne $values[$name]) { $Item.Row[$name] = $values[$name] }
    }
}

function Update-QueueSummary {
    $done = @($script:QueueItems | Where-Object { $_.Status -eq 'done' }).Count
    $open = @($script:QueueItems | Where-Object { @('waiting', 'running') -contains $_.Status }).Count
    $Ui.QueueSummary.Text = Get-LocalText 'Finished: {0} of {1}' @($done, $script:QueueItems.Count)
    Set-Visible $Ui.CancelAllButton ($open -gt 0)
    Set-Visible $Ui.ClearQueueButton ($script:QueueItems.Count -gt $open)
}

function Start-NextDownload {
    if ($script:CurrentItem -or -not (Test-SetupReady)) { return }
    $item = @($script:QueueItems | Where-Object { $_.Status -eq 'waiting' } | Select-Object -First 1)
    if ($item.Count -eq 0) { return }
    $item = $item[0]

    $configuration = Get-TaskConfiguration
    $configuration.DownloadDirectory = $item.Directory
    $work = $item | Select-Object Url, Index, Choice, Options, AllParts
    $script:CurrentItem = $item
    Start-BackgroundTask -Name 'download' -Arguments @{ Configuration = $configuration; Item = $work } `
        -Body {
            param($Configuration, $Item)
            Enter-ToolLock $Shared $State
            $private = ''
            try {
                $private = Enter-SignIn $Configuration $Shared
                Invoke-WindowDownload $Configuration $Item $State
            } finally {
                Exit-SignIn $private $Shared
                $null = $Shared.ToolLock.Release()
            }
        } `
        -OnSuccess {
            param($Result, $State)
            $script:CurrentItem.FilePath = $State.FilePath
            $script:CurrentItem.Note = $State.Note
            Complete-QueueItem 'done'
        } `
        -OnFailure {
            param($Message, $State)
            $script:CurrentItem.Error = $Message
            Complete-QueueItem $(if ($State.Cancel) { 'cancelled' } else { 'failed' })
        }
    $item.State = (Get-RunningTask @('download')).State
    $item.Status = 'running'
    Update-QueueRow $item
    Update-QueueSummary
}

function Complete-QueueItem {
    param([string]$Status)

    $item = $script:CurrentItem
    if ($item.State.Title) { $item.Title = $item.State.Title }
    $item.Status = $Status
    $script:CurrentItem = $null
    Update-QueueRow $item
    Update-QueueSummary
}

function Stop-Download {
    $task = Get-RunningTask @('download')
    if (-not $task) { return }
    $task.State.Cancel = $true
    Stop-ProcessTree $task.State.ProcessId
}

function Stop-AllDownloads {
    foreach ($item in @($script:QueueItems | Where-Object { $_.Status -eq 'waiting' })) {
        $item.Status = 'cancelled'
        Update-QueueRow $item
    }
    Stop-Download
    Update-QueueSummary
}

function Remove-QueueItem {
    param($Item)

    $script:QueueItems.Remove($Item)
    $script:QueueTable.Rows.Remove($Item.Row)
}

function Invoke-QueueButton {
    param([int]$Id, [string]$Button)

    $item = @($script:QueueItems | Where-Object { $_.Id -eq $Id })
    if ($item.Count -eq 0) { return }
    $item = $item[0]
    if ($Button -eq 'remove') {
        if ($item.Status -ne 'running') { Remove-QueueItem $item }
    } elseif ($item.Status -eq 'running') {
        Stop-Download
    } elseif ($item.Status -eq 'done') {
        if (Test-Path -LiteralPath $item.FilePath) {
            Start-Process explorer.exe -ArgumentList ('/select,"' + $item.FilePath + '"')
        } else {
            Start-Process explorer.exe -ArgumentList ('"' + $item.Directory + '"')
        }
    } elseif (@('failed', 'cancelled') -contains $item.Status) {
        $item.Status = 'waiting'
        Update-QueueRow $item
        Start-NextDownload
    }
    Update-QueueSummary
    Update-Controls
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

# The download button's text depends on what was found.
$script:StaticTexts = @(Get-StaticTexts $script:Window | Where-Object { ($_.Element -ne $script:Window) -and ($_.Element -ne $Ui.DownloadButton) })
$script:StaticTexts += @($Ui.FormatList.View.Columns | ForEach-Object { [pscustomobject]@{ Element = $_; Property = 'Header'; Text = [string]$_.Header } })

$Ui.DetailsBox.IsChecked = $script:Preferences.AddDetails
$Ui.DanmakuBox.IsChecked = $script:Preferences.Danmaku
$Ui.QueueList.ItemsSource = $script:QueueTable.DefaultView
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
$Ui.UrlBox.Add_PreviewKeyDown({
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
$Ui.PlaylistButton.Add_Click({
    $link = Get-PlaylistLink $script:VideoUrl
    if (-not $link) { return }
    $Ui.UrlBox.Text = $link
    Start-FindVideo
})
$Ui.SelectAllBox.Add_Click({
    foreach ($row in $script:ListTable.Rows) { $row['Selected'] = [bool]$Ui.SelectAllBox.IsChecked }
    Update-ListTexts
})
$Ui.VideoList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    Update-ListTexts
    $Ui.SelectAllBox.IsChecked = (@($script:ListTable.Select('Selected = false')).Count -eq 0)
})
$Ui.QueueList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
    param($Source, $EventInfo)
    $button = $EventInfo.OriginalSource
    if (($button -is [Windows.Controls.Button]) -and $button.Tag) { Invoke-QueueButton $button.DataContext['Id'] $button.Tag }
})
$Ui.CancelAllButton.Add_Click({ Stop-AllDownloads })
$Ui.ClearQueueButton.Add_Click({
    foreach ($item in @($script:QueueItems | Where-Object { @('waiting', 'running') -notcontains $_.Status })) { Remove-QueueItem $item }
    Update-QueueSummary
    Update-Controls
})
$Ui.SignInBox.Add_SelectionChanged({
    if (-not $Ui.SignInBox.SelectedItem) { return }
    $script:Preferences.SignIn = $Ui.SignInBox.SelectedItem.Code
    Update-SignInPanels
    Save-Preferences $script:Preferences
})

$Ui.BilibiliButton.Add_Click({ Invoke-AccountButton 'bilibili' })
$Ui.CookieButton.Add_Click({
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Filter = 'cookies.txt|*.txt'
    if ($dialog.ShowDialog($script:Window)) {
        $script:Preferences.CookieFile = $dialog.FileName
        Save-Preferences $script:Preferences
        Update-SignInTexts
    }
})
$Ui.FolderButton.Add_Click({
    $folder = Select-Folder (Get-LocalText 'Choose where to save your videos') $script:Setup.DownloadDirectory
    if ($folder) {
        $script:Setup.DownloadDirectory = $folder
        Save-Setup
        Update-Controls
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
        Stop-AllDownloads
    }
    $signingIn = Get-RunningTask @('signin')
    if ($signingIn) { Stop-ProcessTree $signingIn.State.ProcessId }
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
    # Copies of a cookies file must not be left behind.
    $end = [datetime]::UtcNow.AddSeconds(5)
    while ($script:Shared.PrivateFolders.Count -and ([datetime]::UtcNow -lt $end)) { Start-Sleep -Milliseconds 100 }
    foreach ($folder in @($script:Shared.PrivateFolders)) { Remove-AppTempDirectoryQuietly $folder }
    # Ends any background check that is still waiting on the network.
    [Environment]::Exit(0)
}

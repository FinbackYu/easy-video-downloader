# Work done behind the window: settings, quality choices, downloads and tool
# updates. Nothing here touches the user interface. It is loaded by the window
# itself and by each background task.

. (Join-Path $PSScriptRoot 'EasyVideoDownloader.ps1') -LoadOnly

$script:PreferencesPath = Join-Path $script:ConfigDirectory 'gui-settings.json'
$script:FfmpegVersionUrl = 'https://www.gyan.dev/ffmpeg/builds/release-version'
$script:DenoVersionUrl = 'https://dl.deno.land/release-latest.txt'

# ----------------------------------------------------------------- Languages

# The code is written in English, and each English text is also the key of its
# translations. Background tasks report in English; the window translates.
$script:LanguagePath = Join-Path $PSScriptRoot 'EasyVideoDownloader.Languages.json'
$script:LanguageCatalog = $null
$script:LanguageCode = 'en'
$script:LanguageStrings = $null
$script:LanguagePatterns = @()

function Get-LanguageCatalog {
    if ($null -ne $script:LanguageCatalog) { return $script:LanguageCatalog }

    $catalog = New-Object System.Collections.Specialized.OrderedDictionary
    $catalog['en'] = [pscustomobject]@{ Code = 'en'; Name = 'English'; Strings = $null }
    try {
        # Read as UTF-8 explicitly, because Windows PowerShell assumes otherwise.
        $data = [IO.File]::ReadAllText($script:LanguagePath, [Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($language in $data.PSObject.Properties) {
            $strings = New-Object 'System.Collections.Generic.Dictionary[string,string]'
            foreach ($entry in $language.Value.strings.PSObject.Properties) { $strings[$entry.Name] = [string]$entry.Value }
            $catalog[$language.Name] = [pscustomobject]@{ Code = $language.Name; Name = [string]$language.Value.name; Strings = $strings }
        }
    } catch {
        # Without a readable translation file the app still works in English.
    }
    $script:LanguageCatalog = $catalog
    return $catalog
}

function Resolve-Language {
    param([string]$Code)

    # "es-MX" uses "es", and every kind of Chinese uses the one available.
    $codes = @((Get-LanguageCatalog).Keys)
    $family = ($Code -split '-')[0]
    foreach ($candidate in $codes) { if ($candidate -eq $Code) { return $candidate } }
    foreach ($candidate in $codes) { if ($family -and (($candidate -split '-')[0] -eq $family)) { return $candidate } }
    return 'en'
}

function Select-Language {
    param([string]$Code)

    $script:LanguageCode = Resolve-Language $Code
    $script:LanguageStrings = (Get-LanguageCatalog)[$script:LanguageCode].Strings
    $script:LanguagePatterns = @()
    if ($script:LanguageStrings) {
        # Finished messages such as "Updating Deno to 2.9.10..." are recognised
        # by their template. The two shortest templates would match too much.
        $script:LanguagePatterns = @(foreach ($key in $script:LanguageStrings.Keys) {
            if (($key -match '\{\d\}') -and (@('{0} of {1}', '{0} left') -notcontains $key)) {
                [pscustomobject]@{
                    Key   = $key
                    Regex = New-Object regex ('^' + ([regex]::Escape($key) -replace '\\\{(\d)\}', '(?<v$1>.+?)') + '$'), 'Singleline'
                }
            }
        })
    }
}

function Get-LocalText {
    param([string]$Text, [object[]]$Values = @())

    $result = $Text
    if ($script:LanguageStrings -and $Text) {
        if ($script:LanguageStrings.ContainsKey($Text)) {
            $result = $script:LanguageStrings[$Text]
        } elseif ($Values.Count -eq 0) {
            foreach ($pattern in $script:LanguagePatterns) {
                $match = $pattern.Regex.Match($Text)
                if ($match.Success) {
                    $found = @(for ($i = 0; $match.Groups["v$i"].Success; $i++) { Get-LocalText $match.Groups["v$i"].Value })
                    return (Get-LocalText $pattern.Key $found)
                }
            }
            if ($Text.Contains("`n")) {
                return (@($Text -split "`n" | ForEach-Object { Get-LocalText $_ }) -join "`n")
            }
        }
    }
    for ($i = 0; $i -lt $Values.Count; $i++) { $result = $result.Replace("{$i}", [string]$Values[$i]) }
    return $result
}

function Get-LocalDetail {
    param([string]$Detail)

    # "1.0 MB of 6.2 MB  -  410 KB/s  -  0:12 left"
    return (@($Detail -split '  -  ' | ForEach-Object {
        if ($_ -match '^(.+) of (.+)$') { Get-LocalText '{0} of {1}' @($Matches[1], $Matches[2]) }
        elseif ($_ -match '^(.+) left$') { Get-LocalText '{0} left' @($Matches[1]) }
        else { $_ }
    }) -join '  -  ')
}

# ------------------------------------------------------------- Shared state

function New-TaskState {
    # Shared between a background task and the window that shows its progress.
    return [hashtable]::Synchronized(@{
        Status     = ''
        Percent    = -1
        Detail     = ''
        ProcessId  = 0
        Cancel     = $false
        IsPlaylist = $false
        FilePath   = ''
    })
}

function Enter-ToolLock {
    param($Shared, $State)

    # The tools must not be replaced while they are being used.
    if (-not $Shared.ToolLock.Wait(0)) {
        $State.Status = 'Waiting for the tools to be ready...'
        while (-not $Shared.ToolLock.Wait(200)) {
            if ($State.Cancel) { throw 'Cancelled.' }
        }
    }
}

# ---------------------------------------------------------------- Preferences

function Get-Preferences {
    $preferences = [pscustomobject]@{ AutoUpdate = $true; LastUpdateCheck = ''; Language = ''
        ProxyMode = 'system'; ProxyType = 'http'; ProxyAddress = ''; ProxyPort = '' }
    try {
        if (Test-Path -LiteralPath $script:PreferencesPath -PathType Leaf) {
            $saved = Get-Content -LiteralPath $script:PreferencesPath -Raw | ConvertFrom-Json
            $autoUpdate = Get-PropertyValue $saved 'AutoUpdate'
            if ($null -ne $autoUpdate) { $preferences.AutoUpdate = [bool]$autoUpdate }
            $lastCheck = Get-PropertyValue $saved 'LastUpdateCheck'
            if ($lastCheck) { $preferences.LastUpdateCheck = [string]$lastCheck }
            $language = Get-PropertyValue $saved 'Language'
            if ($language) { $preferences.Language = [string]$language }
            $mode = Get-PropertyValue $saved 'ProxyMode'
            if (@('system', 'manual', 'none') -contains $mode) { $preferences.ProxyMode = $mode }
            $type = Get-PropertyValue $saved 'ProxyType'
            if (@('http', 'socks5') -contains $type) { $preferences.ProxyType = $type }
            foreach ($name in @('ProxyAddress', 'ProxyPort')) { $preferences.$name = [string](Get-PropertyValue $saved $name) }
        }
    } catch {
        # Unreadable preferences fall back to the defaults.
    }
    return $preferences
}

function Save-Preferences {
    param([Parameter(Mandatory = $true)]$Preferences)

    try {
        $null = [IO.Directory]::CreateDirectory($script:ConfigDirectory)
        $Preferences | ConvertTo-Json | Set-Content -LiteralPath $script:PreferencesPath -Encoding UTF8
    } catch {
        # Preferences are a convenience; failing to save them is not an error.
    }
}

function Test-UpdateDue {
    param([Parameter(Mandatory = $true)]$Preferences, [datetime]$Now = [datetime]::UtcNow)

    if (-not $Preferences.AutoUpdate) { return $false }
    $last = [datetime]::MinValue
    $styles = [Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'
    if (-not [datetime]::TryParseExact($Preferences.LastUpdateCheck, 'yyyy-MM-dd HH:mm:ss',
            [Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$last)) {
        return $true
    }
    # A date in the future means the clock changed, so check again.
    return (($last -gt $Now) -or (($Now - $last).TotalHours -ge 24))
}

# --------------------------------------------------------------------- Proxy

$script:ConnectionTestUrl = 'https://www.youtube.com/generate_204'
$script:OriginalProxy = $null

function ConvertTo-ProxyAddress {
    param([string]$Type, [string]$Address, [string]$Port)

    # People often paste a whole address such as http://127.0.0.1:7890.
    $match = [regex]::Match($Address.Trim(), '^(?:(?<type>https?|socks5h?)://)?(?<host>\[[0-9A-Fa-f:.]+\]|[A-Za-z0-9._-]+)(?::(?<port>\d{1,5}))?/?$', 'IgnoreCase')
    if (-not $match.Success) { return $null }
    if ($match.Groups['type'].Success) { $Type = if ($match.Groups['type'].Value -like 'socks*') { 'socks5' } else { 'http' } }
    if ($match.Groups['port'].Success) { $Port = $match.Groups['port'].Value }

    $number = 0
    if (($Port.Trim() -notmatch '^\d{1,5}$') -or -not [int]::TryParse($Port.Trim(), [ref]$number) -or ($number -lt 1) -or ($number -gt 65535)) { return $null }
    $name = $match.Groups['host'].Value
    # "socks5h" lets the proxy look up site names, which matters where local
    # name lookups are blocked.
    $scheme = if ($Type -eq 'socks5') { 'socks5h' } else { 'http' }
    return [pscustomobject]@{ Type = $Type; Address = $name; Port = [string]$number; Url = "${scheme}://${name}:$number" }
}

function Get-ProxyArgument {
    param([string]$Mode, $Proxy)

    if ($Mode -eq 'none') { return '--proxy=' }
    if ($Mode -eq 'manual') { return "--proxy=$($Proxy.Url)" }
    return ''
}

function Set-ProcessProxy {
    param([string]$Mode, $Proxy)

    # Covers what yt-dlp's own option does not: this app's downloads, and the
    # programs yt-dlp starts, such as FFmpeg. Only this app is affected.
    $names = @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'NO_PROXY')
    if ($null -eq $script:OriginalProxy) {
        $script:OriginalProxy = @{ Web = [Net.WebRequest]::DefaultWebProxy }
        foreach ($name in $names) { $script:OriginalProxy[$name] = [Environment]::GetEnvironmentVariable($name) }
    }

    $values = @{}
    foreach ($name in $names) { $values[$name] = if ($Mode -eq 'system') { $script:OriginalProxy[$name] } else { $null } }
    $web = $script:OriginalProxy.Web
    if ($Mode -eq 'none') {
        $web = New-Object Net.WebProxy
        $values['NO_PROXY'] = '*'
    } elseif (($Mode -eq 'manual') -and ($Proxy.Type -eq 'http')) {
        $web = New-Object Net.WebProxy $Proxy.Url
        $values['HTTP_PROXY'] = $Proxy.Url
        $values['HTTPS_PROXY'] = $Proxy.Url
    } elseif ($Mode -eq 'manual') {
        # Windows PowerShell cannot download through SOCKS.
        $values['ALL_PROXY'] = $Proxy.Url
    }
    [Net.WebRequest]::DefaultWebProxy = $web
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $values[$name]) }
}

function Test-ProxyConnection {
    param([string]$Mode, $Proxy)

    $failure = 'YouTube could not be reached: {0}'
    if ($Mode -eq 'manual') {
        $client = New-Object Net.Sockets.TcpClient
        try {
            $answered = $client.ConnectAsync($Proxy.Address.Trim('[', ']'), [int]$Proxy.Port).Wait(5000)
        } catch {
            $answered = $false
        } finally {
            $client.Close()
        }
        if (-not $answered) {
            return [pscustomobject]@{ Success = $false; Text = 'Nothing answered at {0}. Check the address and port, and that your proxy app is running.'; Values = @("$($Proxy.Address):$($Proxy.Port)") }
        }
        $failure = 'The proxy answered, but YouTube could not be reached through it: {0}'
    }

    try {
        if (($Mode -eq 'manual') -and ($Proxy.Type -eq 'socks5')) {
            # curl is part of Windows 10 and 11 and supports SOCKS. Certificates
            # are still checked, but their revocation lists would be fetched
            # without the proxy.
            $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
            $output = @(Get-ProgramOutput $curl @('--silent', '--show-error', '--stderr', '-', '--ssl-no-revoke', '--max-time', '20', '--output', 'NUL', '--proxy', $Proxy.Url, $script:ConnectionTestUrl))
            if ($LASTEXITCODE -ne 0) { throw ($output -join ' ') }
        } else {
            Enable-ModernTls
            $request = [Net.WebRequest]::Create($script:ConnectionTestUrl)
            $request.Timeout = 20000
            $request.GetResponse().Close()
        }
        return [pscustomobject]@{ Success = $true; Text = 'Connected. YouTube can be reached.'; Values = @() }
    } catch {
        $exception = $_.Exception
        while ($exception.InnerException) { $exception = $exception.InnerException }
        return [pscustomobject]@{ Success = $false; Text = $failure; Values = @($exception.Message) }
    }
}

# --------------------------------------------------------------------- Setup

function Get-ToolSetup {
    # Reports which tools are ready, without asking anything.
    $saved = Get-SavedConfiguration
    $result = [pscustomobject]@{ YtDlpPath = ''; FfmpegPath = ''; DenoPath = ''; DownloadDirectory = '' }
    $ownTools = Join-Path $script:ConfigDirectory 'tools'

    foreach ($tool in @(
            @{ Name = 'YtDlpPath'; File = 'yt-dlp.exe'; Arguments = @('--version') },
            @{ Name = 'FfmpegPath'; File = 'ffmpeg.exe'; Arguments = @('-version') })) {
        $candidates = @()
        if ($saved) { $candidates += Get-PropertyValue $saved $tool.Name }
        $candidates += Join-Path $ownTools $tool.File
        foreach ($candidate in $candidates) {
            if ($candidate -and (Test-Executable $candidate -Arguments $tool.Arguments)) {
                $result.($tool.Name) = $candidate
                break
            }
        }
    }

    $savedDeno = if ($saved) { Get-PropertyValue $saved 'DenoPath' } else { $null }
    if ($savedDeno -and (Test-JavaScriptRuntime $savedDeno)) {
        $result.DenoPath = $savedDeno
    } else {
        $directories = @($ownTools)
        if ($result.YtDlpPath) { $directories += @(Get-DenoSearchDirectories $result.YtDlpPath) }
        $found = Find-JavaScriptRuntime -Directories $directories
        if ($found) { $result.DenoPath = $found }
    }

    if ($saved) { $result.DownloadDirectory = [string](Get-PropertyValue $saved 'DownloadDirectory') }
    return $result
}

function Get-MissingTools {
    param([Parameter(Mandatory = $true)]$Setup)

    $missing = @()
    if (-not $Setup.YtDlpPath) { $missing += 'yt-dlp' }
    if (-not $Setup.FfmpegPath) { $missing += 'FFmpeg' }
    if (-not $Setup.DenoPath) { $missing += 'Deno' }
    return $missing
}

function Install-MissingTools {
    param([Parameter(Mandatory = $true)]$Setup)

    $directory = Join-Path $script:ConfigDirectory 'tools'
    if (-not $Setup.YtDlpPath -or -not $Setup.FfmpegPath) {
        $installed = Install-ToolsTo $directory
        if (-not $Setup.YtDlpPath) { $Setup.YtDlpPath = $installed.YtDlpPath }
        if (-not $Setup.FfmpegPath) { $Setup.FfmpegPath = $installed.FfmpegPath }
        if (-not $Setup.DenoPath) { $Setup.DenoPath = [string]$installed.DenoPath }
    }
    if (-not $Setup.DenoPath) {
        $Setup.DenoPath = Install-JavaScriptRuntime -InstallDirectory $directory
    }
    return $Setup
}

function Find-ToolsInDirectory {
    param([Parameter(Mandatory = $true)]$Setup, [Parameter(Mandatory = $true)][string]$Directory)

    $ytDlp = Find-Executable -StartPath $Directory -FileName 'yt-dlp.exe'
    if ($ytDlp -and (Test-Executable $ytDlp)) { $Setup.YtDlpPath = $ytDlp }
    $ffmpeg = Find-Executable -StartPath $Directory -FileName 'ffmpeg.exe'
    if ($ffmpeg -and (Test-Executable $ffmpeg -Arguments @('-version'))) { $Setup.FfmpegPath = $ffmpeg }
    $deno = Find-JavaScriptRuntime -Directories @($Directory)
    if ($deno) { $Setup.DenoPath = $deno }
    return $Setup
}

# ------------------------------------------------------------ Quality choices

function Get-QualityChoices {
    param([Parameter(Mandatory = $true)]$VideoInformation)

    # A portrait video of 1080x1920 is "1080p" too, so the short side counts.
    $tallest = 0
    $hasVideo = $false
    $formats = @(Get-PropertyValue $VideoInformation 'formats' | Where-Object { $null -ne $_ })
    foreach ($format in $formats) {
        if ((Get-PropertyValue $format 'ext') -eq 'mhtml') { continue }
        if ((Get-CodecState (Get-PropertyValue $format 'vcodec')) -eq 'none') { continue }
        $hasVideo = $true
        $sides = @((Get-PropertyValue $format 'width'), (Get-PropertyValue $format 'height') | Where-Object { $_ })
        if ($sides.Count -gt 0) {
            $side = ($sides | Measure-Object -Minimum).Minimum
            if ($side -gt $tallest) { $tallest = $side }
        }
    }
    if ($formats.Count -eq 0) { $hasVideo = $true }

    $choices = @()
    if ($hasVideo) {
        $best = if ($tallest -gt 0) { "Best quality (${tallest}p, file type may vary)" } else { 'Best quality (file type may vary)' }
        $choices += [pscustomobject]@{ Label = $best; Selector = 'bestvideo+bestaudio/best'; Extra = @() }

        $mp4 = @('--merge-output-format', 'mp4', '--remux-video', 'mp4')
        $tiers = @(1080, 720, 480 | Where-Object { $_ -le $tallest })
        foreach ($tier in $tiers) {
            $choices += [pscustomobject]@{
                Label    = "${tier}p MP4 (plays almost anywhere)"
                Selector = 'bestvideo*+bestaudio/best'
                Extra    = @('--format-sort', "res:$tier,vcodec:h264,fps,acodec:aac") + $mp4
            }
        }
        if ($tiers.Count -eq 0) {
            $choices += [pscustomobject]@{
                Label    = 'MP4 (plays almost anywhere)'
                Selector = 'bestvideo*+bestaudio/best'
                Extra    = @('--format-sort', 'res,vcodec:h264,fps,acodec:aac') + $mp4
            }
        }
    }
    $choices += [pscustomobject]@{
        Label    = 'Audio only (MP3)'
        Selector = 'bestaudio/best'
        Extra    = @('--extract-audio', '--audio-format', 'mp3', '--audio-quality', '0')
    }
    return $choices
}

function Get-ThumbnailUrl {
    param([Parameter(Mandatory = $true)]$VideoInformation)

    # Windows cannot always show WebP pictures, so the best JPEG or PNG is used.
    $urls = @(Get-PropertyValue $VideoInformation 'thumbnails' | Where-Object { $null -ne $_ } |
        ForEach-Object { Get-PropertyValue $_ 'url' })
    # yt-dlp's own choice is known to exist, but the listed ones may not, so it
    # goes last, where it is preferred.
    $urls = $urls + @(Get-PropertyValue $VideoInformation 'thumbnail')
    $usable = @($urls | Where-Object { $_ -and ($_ -match '^https?://[^?#]+\.(jpe?g|png)([?#]|$)') })
    if ($usable.Count -gt 0) { return $usable[-1] }
    return $null
}

function Format-Duration {
    param($Seconds)

    if (-not $Seconds) { return '' }
    $time = [TimeSpan]::FromSeconds([math]::Round([double]$Seconds))
    if ($time.TotalHours -ge 1) { return ('{0}:{1:00}:{2:00}' -f [math]::Floor($time.TotalHours), $time.Minutes, $time.Seconds) }
    return ('{0}:{1:00}' -f $time.Minutes, $time.Seconds)
}

function Get-FriendlyError {
    param([string]$Text)

    # Keeps the last "ERROR:" line from yt-dlp, without its bug-report advice.
    $lines = @($Text -split "`r?`n" | Where-Object { $_ -match '^\s*ERROR:' })
    if ($lines.Count -eq 0) { return '' }
    $message = $lines[-1] -replace '^\s*ERROR:\s*', '' -replace '^\[[^\]]+\]\s*([^\s:]+:\s*)?', ''
    $message = ($message -replace ';?\s*please report this issue on.*$', '' -replace '\s*\(caused by .*$', '').Trim()
    if ($message -match '(?i)sign in|log ?in|cookies|age-restricted|private video') {
        $message += "`nVideos that need an account are not supported yet."
    }
    return $message
}

function ConvertTo-WindowMessage {
    param([string]$Text)

    # The terminal app's advice mentions a key that the window does not have.
    return ($Text -replace 'enter U at the video URL prompt to update yt-dlp', 'select "Check now" below to update the tools')
}

# ----------------------------------------------------------------- Downloads

function ConvertTo-ProcessArgument {
    param([string]$Value)

    # Quotes one argument the way Windows programs expect.
    if ($Value -and ($Value -notmatch '[\s"]')) { return $Value }
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return '"' + $escaped + '"'
}

function ConvertFrom-ProgressLine {
    param([string]$Line)

    # EVD|downloaded|total|estimated total|speed|seconds left|video codec
    $parts = $Line.Split('|')
    if (($parts.Count -ne 7) -or ($parts[0] -ne 'EVD')) { return $null }

    $numbers = @(foreach ($part in $parts[1..5]) {
        $number = 0.0
        if ([double]::TryParse($part, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$number)) { $number } else { 0.0 }
    })
    $total = if ($numbers[1] -gt 0) { $numbers[1] } else { $numbers[2] }
    $percent = if ($total -gt 0) { [math]::Min(100, 100 * $numbers[0] / $total) } else { -1 }

    $details = @()
    if ($total -gt 0) {
        $details += "$(Format-ByteSize $numbers[0]) of $(Format-ByteSize $total)"
    } elseif ($numbers[0] -gt 0) {
        $details += Format-ByteSize $numbers[0]
    }
    if ($numbers[3] -gt 0) { $details += "$(Format-ByteSize $numbers[3])/s" }
    if ($numbers[4] -gt 0) { $details += "$(Format-Duration $numbers[4]) left" }

    return [pscustomobject]@{
        Percent = $percent
        Detail  = $details -join '  -  '
        Status  = if ($parts[6] -eq 'none') { 'Downloading audio...' } else { 'Downloading video...' }
    }
}

function Get-WindowDownloadArguments {
    param($Configuration, [string]$Url, $Choice, [bool]$AllParts)

    $arguments = @(
        '--encoding', 'utf-8',
        '--newline',
        '--progress',
        '--progress-template', 'download:EVD|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s|%(info.vcodec)s',
        '--progress-template', 'postprocess:EVDPOST',
        '--no-simulate',
        '--print', 'after_move:EVDFILE|%(filepath)s'
    )
    $arguments += @($Choice.Extra)
    # The shared arguments end with "--" and the address, so they come last.
    $arguments += @(Get-DownloadArguments -Configuration $Configuration -Url $Url -FormatChoice $Choice -AllParts:$AllParts)
    return $arguments
}

function Invoke-WindowDownload {
    param($Configuration, [string]$Url, $Choice, [bool]$AllParts, $State)

    $null = [IO.Directory]::CreateDirectory($Configuration.DownloadDirectory)
    $arguments = @(Get-WindowDownloadArguments $Configuration $Url $Choice $AllParts)

    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $Configuration.YtDlpPath
    $start.Arguments = (@($arguments | ForEach-Object { ConvertTo-ProcessArgument $_ }) -join ' ')
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
    $start.StandardErrorEncoding = New-Object Text.UTF8Encoding($false)

    if ($State.Cancel) { throw 'Cancelled.' }
    $State.Status = 'Starting the download...'
    $process = [Diagnostics.Process]::Start($start)
    try {
        $State.ProcessId = $process.Id
        if ($State.Cancel) { Stop-ProcessTree $process.Id }
        $errorText = $process.StandardError.ReadToEndAsync()
        while ($null -ne ($line = $process.StandardOutput.ReadLine())) {
            if ($line.StartsWith('EVDFILE|')) {
                $State.FilePath = $line.Substring(8)
            } elseif ($line.StartsWith('EVDPOST')) {
                $State.Status = 'Finishing the file...'
                $State.Percent = -1
                $State.Detail = ''
            } else {
                $progress = ConvertFrom-ProgressLine $line
                if ($progress) {
                    $State.Status = $progress.Status
                    $State.Percent = $progress.Percent
                    $State.Detail = $progress.Detail
                }
            }
        }
        $process.WaitForExit()
        if ($State.Cancel) { throw 'Cancelled.' }
        if ($process.ExitCode -ne 0) {
            $message = Get-FriendlyError $errorText.Result
            if (-not $message) { $message = "The download did not finish (yt-dlp exit code $($process.ExitCode))." }
            throw $message
        }
        return $State.FilePath
    } finally {
        $State.ProcessId = 0
        $process.Dispose()
    }
}

function Stop-ProcessTree {
    param([int]$ProcessId)

    # yt-dlp starts helper processes, so the whole tree has to be stopped.
    if ($ProcessId -le 0) { return }
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = Join-Path $env:SystemRoot 'System32\taskkill.exe'
    $start.Arguments = "/T /F /PID $ProcessId"
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $killer = [Diagnostics.Process]::Start($start)
    $null = $killer.WaitForExit(5000)
    $killer.Dispose()
}

# -------------------------------------------------------------- Tool updates

function Test-PackageManagedPath {
    param([string]$Path)

    return ($Path -match '(?i)\\(scoop|WinGet|chocolatey)\\')
}

function Get-RemoteVersion {
    param([Parameter(Mandatory = $true)][string]$Url)

    $content = (Invoke-WebRequest -UseBasicParsing -Uri $Url -TimeoutSec 30).Content
    if ($content -is [byte[]]) { $content = [Text.Encoding]::ASCII.GetString($content) }
    $match = [regex]::Match($content, '^\s*v?(\d+(\.\d+){1,3})\s*$')
    if (-not $match.Success) { throw 'The latest version could not be read.' }
    return [version]$match.Groups[1].Value
}

function Get-FfmpegReleaseVersion {
    param([string]$BannerLine)

    # Only the standard build this app installs is updated. Replacing a full,
    # nightly or self-made build could remove features its owner wants.
    $match = [regex]::Match($BannerLine, '^ffmpeg version (\d+(\.\d+){1,3})-essentials_build-www\.gyan\.dev')
    if (-not $match.Success) { return $null }
    return [version]$match.Groups[1].Value
}

function Get-ProgramOutput {
    param([string]$Path, [string[]]$Arguments)

    $oldPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        return @(& $Path @Arguments 2>$null | ForEach-Object { [string]$_ })
    } finally {
        $ErrorActionPreference = $oldPreference
    }
}

function Install-ToolReplacement {
    param(
        [Parameter(Mandatory = $true)][string]$NewFile,
        [Parameter(Mandatory = $true)][string]$Target,
        [string[]]$TestArguments = @()
    )

    # The old program is put back if the new one does not start.
    $backup = $Target + '.old'
    if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Force }
    Move-Item -LiteralPath $Target -Destination $backup
    try {
        Copy-Item -LiteralPath $NewFile -Destination $Target
        if (-not (Test-Executable $Target -Arguments $TestArguments)) { throw 'The new version did not start.' }
    } catch {
        if (Test-Path -LiteralPath $Target) { Remove-Item -LiteralPath $Target -Force }
        Move-Item -LiteralPath $backup -Destination $Target
        throw
    }
    try { Remove-Item -LiteralPath $backup -Force } catch { }
}

function Update-DownloadedTool {
    param($Shared, $State, [string]$Url, [string]$ChecksumUrl, [string]$Label, [string]$ToolPath, [string[]]$FileNames, [string[]]$TestArguments)

    $temp = New-AppTempDirectory
    try {
        $archive = Join-Path $temp 'tool.zip'
        $extracted = Join-Path $temp 'tool'
        Save-VerifiedDownload -Url $Url -ChecksumUrl $ChecksumUrl -OutFile $archive -ChecksumPattern '(?i)\b([0-9a-f]{64})\b' -Label $Label
        Expand-Archive -LiteralPath $archive -DestinationPath $extracted -Force

        # Downloads can continue until this point; only the swap needs the lock.
        Enter-ToolLock $Shared $State
        try {
            $Shared.Replacing = $true
            foreach ($name in $FileNames) {
                $target = Join-Path (Split-Path -Parent $ToolPath) $name
                $new = Get-ChildItem -LiteralPath $extracted -Filter $name -File -Recurse | Select-Object -First 1
                if (-not $new) { throw "$name was not present in the download." }
                if (Test-Path -LiteralPath $target -PathType Leaf) {
                    Install-ToolReplacement -NewFile $new.FullName -Target $target -TestArguments $TestArguments
                }
            }
        } finally {
            $Shared.Replacing = $false
            $null = $Shared.ToolLock.Release()
        }
    } finally {
        Remove-AppTempDirectoryQuietly $temp
    }
}

function Update-YtDlpProgram {
    param($Configuration, $Shared, $State)

    Enter-ToolLock $Shared $State
    try {
        $Shared.Replacing = $true
        $before = [string]@(Get-ProgramOutput $Configuration.YtDlpPath @('--ignore-config', '--version'))[0]
        $null = Get-ProgramOutput $Configuration.YtDlpPath (@('--ignore-config') + @(Get-ProxyArguments $Configuration) + @('--update'))
        if ($LASTEXITCODE -ne 0) { throw 'yt-dlp could not update itself.' }
        $after = [string]@(Get-ProgramOutput $Configuration.YtDlpPath @('--ignore-config', '--version'))[0]
        return [pscustomobject]@{ Tool = 'yt-dlp'; Result = $(if ($before -eq $after) { 'current' } else { 'updated' }); Detail = $after }
    } finally {
        $Shared.Replacing = $false
        $null = $Shared.ToolLock.Release()
    }
}

function Update-DenoProgram {
    param($Configuration, $Shared, $State)

    $current = ConvertFrom-DenoVersionText (Get-ProgramOutput $Configuration.DenoPath @('--version'))
    $latest = Get-RemoteVersion $script:DenoVersionUrl
    if ($current -and ($current -ge $latest)) {
        return [pscustomobject]@{ Tool = 'Deno'; Result = 'current'; Detail = [string]$current }
    }
    $State.Status = "Updating Deno to $latest..."
    Update-DownloadedTool -Shared $Shared -State $State -Url $script:DenoDownloadUrl -ChecksumUrl $script:DenoChecksumUrl -Label 'Deno' `
        -ToolPath $Configuration.DenoPath -FileNames @((Split-Path -Leaf $Configuration.DenoPath)) -TestArguments @('--version')
    return [pscustomobject]@{ Tool = 'Deno'; Result = 'updated'; Detail = [string]$latest }
}

function Update-FfmpegProgram {
    param($Configuration, $Shared, $State)

    $banner = [string]@(Get-ProgramOutput $Configuration.FfmpegPath @('-version'))[0]
    $current = Get-FfmpegReleaseVersion $banner
    if (-not $current) {
        return [pscustomobject]@{ Tool = 'FFmpeg'; Result = 'skipped'; Detail = 'your own build, left unchanged' }
    }
    $latest = Get-RemoteVersion $script:FfmpegVersionUrl
    if ($current -ge $latest) {
        return [pscustomobject]@{ Tool = 'FFmpeg'; Result = 'current'; Detail = [string]$current }
    }
    $State.Status = "Updating FFmpeg to $latest..."
    Update-DownloadedTool -Shared $Shared -State $State -Url $script:FfmpegDownloadUrl -ChecksumUrl $script:FfmpegChecksumUrl -Label 'FFmpeg' `
        -ToolPath $Configuration.FfmpegPath -FileNames @('ffmpeg.exe', 'ffprobe.exe') -TestArguments @('-version')
    return [pscustomobject]@{ Tool = 'FFmpeg'; Result = 'updated'; Detail = [string]$latest }
}

function Update-AllTools {
    param($Configuration, $Shared, $State)

    Enable-ModernTls
    $ProgressPreference = 'SilentlyContinue'
    $State.Status = 'Checking for tool updates...'

    # yt-dlp matters most, so it goes first. One failure does not stop the rest.
    foreach ($tool in @(
            @{ Name = 'yt-dlp'; Path = $Configuration.YtDlpPath; Command = 'Update-YtDlpProgram' },
            @{ Name = 'Deno'; Path = $Configuration.DenoPath; Command = 'Update-DenoProgram' },
            @{ Name = 'FFmpeg'; Path = $Configuration.FfmpegPath; Command = 'Update-FfmpegProgram' })) {
        if (-not $tool.Path) { continue }
        if (Test-PackageManagedPath $tool.Path) {
            [pscustomobject]@{ Tool = $tool.Name; Result = 'skipped'; Detail = 'managed by your package manager' }
            continue
        }
        try {
            & $tool.Command $Configuration $Shared $State
        } catch {
            [pscustomobject]@{ Tool = $tool.Name; Result = 'failed'; Detail = $_.Exception.Message }
        }
    }
}

function Format-UpdateSummary {
    param([array]$Results)

    $updated = @($Results | Where-Object { $_.Result -eq 'updated' } | ForEach-Object { "$($_.Tool) $($_.Detail)" })
    $failed = @($Results | Where-Object { $_.Result -eq 'failed' } | ForEach-Object { $_.Tool })
    $parts = @()
    if ($updated.Count -gt 0) { $parts += Get-LocalText 'Updated: {0}.' @($updated -join ', ') }
    if ($failed.Count -gt 0) { $parts += Get-LocalText 'Could not update: {0}.' @($failed -join ', ') }
    if ($parts.Count -eq 0) { $parts += Get-LocalText 'Tools are up to date.' }
    return ($parts -join ' ')
}

# ---------------------------------------------------------------- Self-tests

function Assert-Equal {
    param($Actual, $Expected, [string]$What)
    if ([string]$Actual -cne [string]$Expected) { throw "Self-test failed: $What - expected '$Expected', got '$Actual'." }
}

function Get-ReportedTexts {
    param([string]$Path, [scriptblock]$Include)

    # Finds the texts that functions report: thrown errors, statuses, and texts
    # passed to the translating functions. Variables are replaced by "X1".
    $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$null)
    foreach ($node in $ast.FindAll({ param($n) ($n -is [Management.Automation.Language.StringConstantExpressionAst]) -or ($n -is [Management.Automation.Language.ExpandableStringExpressionAst]) }, $true)) {
        $function = $node.Parent
        while ($function -and ($function -isnot [Management.Automation.Language.FunctionDefinitionAst])) { $function = $function.Parent }
        if (-not (& $Include $(if ($function) { $function.Name } else { '' }))) { continue }

        $reported = $false
        if ($node.Parent -is [Management.Automation.Language.CommandAst]) {
            $elements = $node.Parent.CommandElements
            $reported = (@('Write-Status', 'Get-LocalText', 'Show-Message') -contains $node.Parent.GetCommandName()) -and ($elements[1] -eq $node)
        } elseif ($node.Parent -is [Management.Automation.Language.CommandExpressionAst]) {
            $statement = $node.Parent.Parent
            if ($statement -is [Management.Automation.Language.PipelineAst]) { $statement = $statement.Parent }
            $reported = ($statement -is [Management.Automation.Language.ThrowStatementAst]) -or
                (($statement -is [Management.Automation.Language.AssignmentStatementAst]) -and ($statement.Left.Extent.Text -eq '$State.Status'))
        }
        if (-not $reported -or -not $node.Value -or ($node.Value -eq 'Cancelled.')) { continue }

        $text = $node.Value
        if ($node -is [Management.Automation.Language.ExpandableStringExpressionAst]) {
            foreach ($nested in $node.NestedExpressions) { $text = $text.Replace($nested.Extent.Text, 'X1') }
        }
        ConvertTo-WindowMessage $text
    }
}

function Invoke-LanguageSelfTest {
    $catalog = Get-LanguageCatalog
    Assert-Equal (@($catalog.Keys) -join ',') 'en,zh-CN,es,ru,fr' 'available languages'

    # Every language has the same texts with the same placeholders.
    $reference = $catalog['es'].Strings
    foreach ($language in @($catalog.Values | Where-Object { $_.Strings })) {
        Assert-Equal $language.Strings.Count $reference.Count "number of texts in $($language.Code)"
        foreach ($key in $reference.Keys) {
            if (-not $language.Strings.ContainsKey($key) -or -not $language.Strings[$key].Trim()) { throw "Self-test failed: '$key' is not translated in $($language.Code)." }
            $placeholders = { param($value) (@([regex]::Matches($value, '\{\d\}') | ForEach-Object { $_.Value } | Sort-Object) -join '') }
            Assert-Equal (& $placeholders $language.Strings[$key]) (& $placeholders $key) "placeholders of '$key' in $($language.Code)"
        }
    }

    # Every text the window can show is in the translation file.
    $guiPath = Join-Path $PSScriptRoot 'EasyVideoDownloader.Gui.ps1'
    $shared = @('Test-DownloadedFileHash', 'Remove-AppTempDirectoryQuietly', 'Save-VerifiedDownload', 'Install-JavaScriptRuntime',
        'Install-ToolsTo', 'Invoke-YtDlpInformation', 'Get-VideoInformation')
    $texts = @(Get-ReportedTexts (Join-Path $PSScriptRoot 'EasyVideoDownloader.ps1') { param($name) $shared -contains $name })
    $texts += @(Get-ReportedTexts $PSCommandPath { param($name) $name -and ($name -notmatch 'SelfTest|^Assert-') })
    $texts += @(Get-ReportedTexts $guiPath { $true })
    $source = [IO.File]::ReadAllText($guiPath)
    $texts += @([regex]::Matches($source, '(?m)\s(?:Text|Content|Header|AutomationProperties\.Name)="([^"{]+)"') | ForEach-Object { $_.Groups[1].Value })
    if ($texts.Count -lt 80) { throw "Self-test failed: only $($texts.Count) window texts were found." }
    Select-Language 'ru'
    foreach ($text in $texts) {
        if (-not $reference.ContainsKey($text) -and ((Get-LocalText $text) -ceq $text)) { throw "Self-test failed: '$text' has no translations." }
    }

    # Choosing and using a language
    foreach ($case in @(@('es-MX', 'es'), @('zh-TW', 'zh-CN'), @('fr', 'fr'), @('de-DE', 'en'), @('', 'en'))) {
        Assert-Equal (Resolve-Language $case[0]) $case[1] "language for '$($case[0])'"
    }
    Select-Language 'es'
    Assert-Equal (Get-LocalText 'Cancel') 'Cancelar' 'plain translation'
    Assert-Equal (Get-LocalText 'Updating Deno to 2.9.10...') 'Actualizando Deno a 2.9.10...' 'finished message'
    Assert-Equal (Get-LocalText 'Site message') 'Site message' 'unknown text'
    Assert-Equal (Get-LocalText "Site message`nVideos that need an account are not supported yet.").Split("`n")[1] $reference['Videos that need an account are not supported yet.'] 'second line'
    Assert-Equal (Get-LocalDetail '1.0 MB of 2.0 MB  -  1.0 MB/s  -  0:12 left') '1.0 MB de 2.0 MB  -  1.0 MB/s  -  quedan 0:12' 'progress detail'
    Select-Language 'en'
    Assert-Equal (Get-LocalText 'Saved in {0}' @('C:\{1}')) 'Saved in C:\{1}' 'English text'
}

function Invoke-EngineSelfTest {
    Invoke-LanguageSelfTest

    # Quality choices follow the short side, and never offer more than exists.
    $video = { param($w, $h) [pscustomobject]@{ format_id = "$h"; ext = 'mp4'; vcodec = 'avc1'; acodec = 'none'; width = $w; height = $h } }
    $labels = { param($information) (@(Get-QualityChoices $information) | ForEach-Object { ($_.Label -split ' \(')[0] }) -join ',' }
    Assert-Equal (& $labels ([pscustomobject]@{ formats = @((& $video 1280 720)) })) 'Best quality,720p MP4,480p MP4,Audio only' '720p choices'
    Assert-Equal (& $labels ([pscustomobject]@{ formats = @((& $video 1080 1920)) })) 'Best quality,1080p MP4,720p MP4,480p MP4,Audio only' 'portrait choices'
    Assert-Equal (& $labels ([pscustomobject]@{ title = 'x' })) 'Best quality,MP4,Audio only' 'unknown formats'
    Assert-Equal (& $labels ([pscustomobject]@{ formats = @([pscustomobject]@{ format_id = 'a'; ext = 'm4a'; vcodec = 'none'; acodec = 'aac' }) })) 'Audio only' 'audio-only source'

    # Progress lines
    $progress = ConvertFrom-ProgressLine 'EVD|524288|1048576|NA|1048576.5|65|avc1'
    Assert-Equal $progress.Percent 50 'percentage'
    Assert-Equal $progress.Status 'Downloading video...' 'video status'
    Assert-Equal $progress.Detail '512.0 KB of 1.0 MB  -  1.0 MB/s  -  1:05 left' 'progress detail'
    Assert-Equal (ConvertFrom-ProgressLine 'EVD|10|NA|NA|NA|NA|none').Percent -1 'unknown size'
    if ($null -ne (ConvertFrom-ProgressLine '[info] something')) { throw 'Self-test failed: an unrelated line was read as progress.' }

    # Arguments
    Assert-Equal (ConvertTo-ProcessArgument 'plain') 'plain' 'plain argument'
    Assert-Equal (ConvertTo-ProcessArgument 'C:\My Videos\') '"C:\My Videos\\"' 'trailing backslash'
    Assert-Equal (ConvertTo-ProcessArgument 'a "b"') '"a \"b\""' 'embedded quotes'
    $configuration = [pscustomobject]@{ FfmpegPath = 'C:\t\ffmpeg.exe'; DenoPath = 'C:\t\deno.exe'; DownloadDirectory = 'C:\v' }
    $arguments = @(Get-WindowDownloadArguments $configuration 'https://example.com/v' @(Get-QualityChoices ([pscustomobject]@{ title = 'x' }))[-1] $false)
    Assert-Equal ($arguments[-2..-1] -join ' ') '-- https://example.com/v' 'address position'
    if ($arguments -notcontains 'mp3') { throw 'Self-test failed: MP3 conversion was not requested.' }

    # Proxy settings
    Assert-Equal (ConvertTo-ProxyAddress 'http' '127.0.0.1' '7890').Url 'http://127.0.0.1:7890' 'HTTP proxy'
    Assert-Equal (ConvertTo-ProxyAddress 'socks5' 'proxy.local' ' 1080 ').Url 'socks5h://proxy.local:1080' 'SOCKS proxy'
    Assert-Equal (ConvertTo-ProxyAddress 'http' 'socks5://127.0.0.1:7891/' '').Url 'socks5h://127.0.0.1:7891' 'pasted proxy address'
    Assert-Equal (ConvertTo-ProxyAddress 'http' '[::1]' '8080').Url 'http://[::1]:8080' 'IPv6 proxy'
    foreach ($case in @(@('', '80'), @('127.0.0.1', ''), @('127.0.0.1', '0'), @('127.0.0.1', '65536'), @('127.0.0.1', '80a'), @('a b', '80'), @('user:secret@host', '80'), @('host" --exec x', '80'))) {
        if ($null -ne (ConvertTo-ProxyAddress 'http' $case[0] $case[1])) { throw "Self-test failed: proxy '$($case[0])' port '$($case[1])' was accepted." }
    }
    $proxy = ConvertTo-ProxyAddress 'http' '127.0.0.1' '7890'
    foreach ($case in @(@('system', ''), @('none', '--proxy='), @('manual', '--proxy=http://127.0.0.1:7890'))) {
        $argument = Get-ProxyArgument $case[0] $proxy
        Assert-Equal $argument $case[1] "proxy argument for $($case[0])"
        $configuration = [pscustomobject]@{ FfmpegPath = 'C:\t\ffmpeg.exe'; DenoPath = ''; DownloadDirectory = 'C:\v'; ProxyArgument = $argument }
        $found = @(Get-WindowDownloadArguments $configuration 'https://example.com/v' @(Get-QualityChoices ([pscustomobject]@{ title = 'x' }))[-1] $false | Where-Object { $_ -like '--proxy*' })
        Assert-Equal ($found -join ',') $case[1] "download proxy for $($case[0])"
    }
    $before = $env:HTTP_PROXY
    try {
        Set-ProcessProxy 'manual' $proxy
        Assert-Equal $env:HTTPS_PROXY 'http://127.0.0.1:7890' 'proxy for helper programs'
        Assert-Equal ([Net.WebRequest]::DefaultWebProxy.GetProxy([uri]'https://example.com/').Port) 7890 'proxy for tool downloads'
        Set-ProcessProxy 'none'
        Assert-Equal "$env:HTTP_PROXY|$env:NO_PROXY" '|*' 'direct connection'
    } finally {
        Set-ProcessProxy 'system'
    }
    Assert-Equal $env:HTTP_PROXY $before 'restored proxy'

    # Text helpers
    Assert-Equal (Format-Duration 3725) '1:02:05' 'long duration'
    Assert-Equal (Format-Duration 59.6) '1:00' 'short duration'
    Assert-Equal (Get-FriendlyError "WARNING: x`nERROR: [youtube] abc123: Video unavailable") 'Video unavailable' 'error text'
    Assert-Equal (Get-FriendlyError 'no error here') '' 'missing error text'
    Assert-Equal (Get-ThumbnailUrl ([pscustomobject]@{ thumbnail = 'https://i.test/a.webp'; thumbnails = @([pscustomobject]@{ url = 'https://i.test/b.jpg?x=1' }) })) 'https://i.test/b.jpg?x=1' 'thumbnail'
    Assert-Equal (Get-ThumbnailUrl ([pscustomobject]@{ thumbnail = 'https://i.test/good.jpg'; thumbnails = @([pscustomobject]@{ url = 'https://i.test/missing.jpg' }) })) 'https://i.test/good.jpg' 'preferred thumbnail'

    # Update rules
    Assert-Equal (Get-FfmpegReleaseVersion 'ffmpeg version 8.0.1-essentials_build-www.gyan.dev Copyright') '8.0.1' 'standard FFmpeg'
    if (Get-FfmpegReleaseVersion 'ffmpeg version 2026-08-09-git-6bbc22dc09-full_build-www.gyan.dev') { throw 'Self-test failed: a custom FFmpeg would be replaced.' }
    if (-not (Test-PackageManagedPath 'C:\Users\x\scoop\apps\deno\deno.exe')) { throw 'Self-test failed: a package-managed tool was not recognised.' }
    $now = [datetime]::SpecifyKind([datetime]'2030-01-02 12:00:00', 'Utc')
    foreach ($case in @(@('', $true, $true), @('2030-01-02 01:00:00', $true, $false), @('2030-01-01 11:00:00', $true, $true), @('2031-01-01 00:00:00', $true, $true), @('', $false, $false))) {
        $due = Test-UpdateDue ([pscustomobject]@{ LastUpdateCheck = $case[0]; AutoUpdate = $case[1] }) $now
        Assert-Equal $due $case[2] "update due for '$($case[0])'"
    }

    # A broken new version is rolled back; a working one replaces the old file.
    $temp = New-AppTempDirectory
    try {
        $where = Join-Path $env:SystemRoot 'System32\where.exe'
        $hostname = Join-Path $env:SystemRoot 'System32\hostname.exe'
        $target = Join-Path $temp 'tool.exe'
        $broken = Join-Path $temp 'broken.exe'
        Copy-Item -LiteralPath $where -Destination $target
        Set-Content -LiteralPath $broken -Value 'not a program'
        $failed = $false
        try { Install-ToolReplacement -NewFile $broken -Target $target -TestArguments @('/?') } catch { $failed = $true }
        if (-not $failed) { throw 'Self-test failed: a broken update was accepted.' }
        Assert-Equal (Get-FileHash -LiteralPath $target).Hash (Get-FileHash -LiteralPath $where).Hash 'rolled-back tool'
        Install-ToolReplacement -NewFile $hostname -Target $target -TestArguments @()
        Assert-Equal (Get-FileHash -LiteralPath $target).Hash (Get-FileHash -LiteralPath $hostname).Hash 'replaced tool'
        if (Test-Path -LiteralPath ($target + '.old')) { throw 'Self-test failed: the old tool was left behind.' }
    } finally {
        Remove-AppTempDirectoryQuietly $temp
    }

    Write-Status 'All engine self-tests passed.' 'Success'
}

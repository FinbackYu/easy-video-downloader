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
        FilePath   = ''
        Title      = ''
        Note       = ''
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

function Enter-ToolReplacement {
    param($Shared, $State)

    # Replacing a tool needs every place, so that nothing else is using it. All
    # are given back while waiting, so a long download never blocks other work.
    while ($true) {
        $taken = 0
        while (($taken -lt $Shared.ToolUsers) -and $Shared.ToolLock.Wait(0)) { $taken++ }
        if ($taken -eq $Shared.ToolUsers) { break }
        if ($taken -gt 0) { $null = $Shared.ToolLock.Release($taken) }
        if ($State.Cancel) { throw 'Cancelled.' }
        Start-Sleep -Milliseconds 300
    }
    $Shared.Replacing = $true
}

function Exit-ToolReplacement {
    param($Shared)

    $Shared.Replacing = $false
    $null = $Shared.ToolLock.Release($Shared.ToolUsers)
}

# ---------------------------------------------------------------- Preferences

function Get-Preferences {
    $preferences = [pscustomobject]@{ AutoUpdate = $true; LastUpdateCheck = ''; Language = ''
        ProxyMode = 'system'; ProxyType = 'http'; ProxyAddress = ''; ProxyPort = ''
        SignIn = 'off'; CookieFile = ''; AddDetails = $true; SubtitleLanguage = ''; SubtitleMode = 'embed'; Danmaku = $false }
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
            foreach ($name in @('ProxyAddress', 'ProxyPort', 'CookieFile', 'SubtitleLanguage')) { $preferences.$name = [string](Get-PropertyValue $saved $name) }
            $signIn = Get-PropertyValue $saved 'SignIn'
            if (@('off', 'app', 'firefox', 'file') -contains $signIn) { $preferences.SignIn = $signIn }
            $subtitleMode = Get-PropertyValue $saved 'SubtitleMode'
            if (@('embed', 'file') -contains $subtitleMode) { $preferences.SubtitleMode = $subtitleMode }
            $addDetails = Get-PropertyValue $saved 'AddDetails'
            if ($null -ne $addDetails) { $preferences.AddDetails = [bool]$addDetails }
            $preferences.Danmaku = [bool](Get-PropertyValue $saved 'Danmaku')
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

# ------------------------------------------------------------------- Sign-in

# Only the cookies of the site itself are kept. YouTube is not listed because
# Google refuses sign-ins in a browser that another program is connected to.
# For YouTube, yt-dlp can use Firefox or a cookies file instead.
$script:AccountSites = @(
    [pscustomobject]@{
        Code = 'bilibili'; Name = 'Bilibili'; Domain = 'bilibili.com'; Marker = 'SESSDATA'
        Url = 'https://passport.bilibili.com/login'
    }
)
$script:SignInBrowserOptions = @('--no-first-run', '--no-default-browser-check', '--disable-sync', '--disable-background-mode', '--new-window')

function Get-AccountPath {
    param([string]$Code)
    return (Join-Path $script:ConfigDirectory "account-$Code.dat")
}

function Test-Account {
    param([string]$Code)
    return (Test-Path -LiteralPath (Get-AccountPath $Code) -PathType Leaf)
}

function Get-AccountCookies {
    param([string]$Code)

    # Windows encrypts the file for this user account on this computer.
    Add-Type -AssemblyName System.Security
    try {
        $bytes = [Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes((Get-AccountPath $Code)), $null, 'CurrentUser')
        return [Text.Encoding]::UTF8.GetString($bytes)
    } catch {
        return ''
    }
}

function Save-AccountCookies {
    param([string]$Code, [string]$Cookies)

    Add-Type -AssemblyName System.Security
    $null = [IO.Directory]::CreateDirectory($script:ConfigDirectory)
    $bytes = [Security.Cryptography.ProtectedData]::Protect([Text.Encoding]::UTF8.GetBytes($Cookies), $null, 'CurrentUser')
    [IO.File]::WriteAllBytes((Get-AccountPath $Code), $bytes)
}

function Remove-Account {
    param([string]$Code)

    if (Test-Account $Code) { Remove-Item -LiteralPath (Get-AccountPath $Code) -Force }
}

function Select-SiteCookies {
    param([string]$Cookies, $Site)

    # Picks one site's lines from a cookies.txt text. Returns nothing unless
    # they include the cookie that means "signed in".
    $pattern = '^(#HttpOnly_)?\.?([^\t]+\.)?' + [regex]::Escape($Site.Domain) + '\t'
    $lines = @($Cookies -split "`r?`n" | Where-Object { $_ -match $pattern })
    if (-not @($lines | Where-Object { ($_ -split "`t").Count -ge 7 -and (($_ -split "`t")[5] -eq $Site.Marker) -and ($_ -split "`t")[6] }).Count) { return '' }
    return ($lines -join "`n")
}

function ConvertTo-CookieText {
    param($Cookies)

    # From the browser's description to the cookies.txt format.
    return (@(foreach ($cookie in @($Cookies)) {
        $expires = if ($cookie.expires -gt 0) { [string][long][math]::Floor($cookie.expires) } else { '0' }
        @($cookie.domain, $(if ($cookie.domain.StartsWith('.')) { 'TRUE' } else { 'FALSE' }), $cookie.path,
            $(if ($cookie.secure) { 'TRUE' } else { 'FALSE' }), $expires, $cookie.name, $cookie.value) -join "`t"
    }) -join "`n")
}

function Get-SignInBrowser {
    foreach ($name in @('msedge.exe', 'chrome.exe')) {
        foreach ($hive in @('HKLM:', 'HKCU:')) {
            $key = Get-Item -LiteralPath "$hive\SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\$name" -ErrorAction SilentlyContinue
            $path = if ($key) { [string]$key.GetValue('') } else { '' }
            if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) { return $path }
        }
    }
    throw 'Microsoft Edge or Google Chrome is needed to sign in.'
}

function Invoke-BrowserCommand {
    param([string]$Address, [string]$Method)

    # One question to the sign-in browser, which listens on this computer only.
    $socket = New-Object Net.WebSockets.ClientWebSocket
    $limit = New-Object Threading.CancellationTokenSource 10000
    try {
        $socket.ConnectAsync([uri]$Address, $limit.Token).Wait()
        $request = [Text.Encoding]::UTF8.GetBytes("{`"id`":1,`"method`":`"$Method`"}")
        $socket.SendAsync((New-Object ArraySegment[byte] (, $request)), 'Text', $true, $limit.Token).Wait()
        $answer = New-Object IO.MemoryStream
        $buffer = New-Object byte[] 65536
        do {
            $part = $socket.ReceiveAsync((New-Object ArraySegment[byte] (, $buffer)), $limit.Token).Result
            $answer.Write($buffer, 0, $part.Count)
        } until ($part.EndOfMessage)
        return ([Text.Encoding]::UTF8.GetString($answer.ToArray()) | ConvertFrom-Json)
    } finally {
        $socket.Dispose()
        $limit.Dispose()
    }
}

function Get-BrowserProxyOption {
    param([string]$ProxyArgument)

    if (-not $ProxyArgument) { return @() }
    $address = $ProxyArgument -replace '^--proxy=', '' -replace '^socks5h:', 'socks5:'
    if (-not $address) { return @('--no-proxy-server') }
    return @("--proxy-server=$address")
}

function Invoke-AccountSignIn {
    param([string]$Code, [string]$ProxyArgument, $Shared, $State)

    # The user signs in to the real site in a real browser window. It has its
    # own temporary profile, so their usual browser is not touched.
    $site = @($script:AccountSites | Where-Object { $_.Code -eq $Code })[0]
    $State.Status = 'Opening the browser...'
    $browser = Get-SignInBrowser
    $folder = New-AppTempDirectory
    $null = $Shared.PrivateFolders.Add($folder)
    $process = $null
    try {
        $options = @('--remote-debugging-port=0', "--user-data-dir=$folder") + $script:SignInBrowserOptions + @(Get-BrowserProxyOption $ProxyArgument) + @($site.Url)
        $process = Start-Process -FilePath $browser -PassThru -ArgumentList (@($options | ForEach-Object { ConvertTo-ProcessArgument $_ }) -join ' ')
        $State.ProcessId = $process.Id

        $portFile = Join-Path $folder 'DevToolsActivePort'
        $end = [datetime]::UtcNow.AddSeconds(30)
        while (-not (Test-Path -LiteralPath $portFile)) {
            if ($process.HasExited -or ([datetime]::UtcNow -gt $end)) { throw 'The browser could not be used for signing in.' }
            Start-Sleep -Milliseconds 200
        }
        Start-Sleep -Milliseconds 300
        $lines = @(Get-Content -LiteralPath $portFile)
        $address = "ws://127.0.0.1:$($lines[0])$($lines[1])"
        $State.Status = 'Sign in using the browser window that opened. It looks plain because it does not use your bookmarks or saved logins, and it closes by itself when you are done.'

        $end = [datetime]::UtcNow.AddMinutes(15)
        $signedIn = $false
        while ($true) {
            Start-Sleep -Milliseconds 1000
            if ($process.HasExited) { throw 'The browser window was closed before you were signed in.' }
            if ([datetime]::UtcNow -gt $end) { throw 'Signing in took too long. Please try again.' }
            try {
                $answer = Invoke-BrowserCommand $address 'Storage.getCookies'
            } catch {
                if ($process.HasExited -or $process.WaitForExit(2000)) { throw 'The browser window was closed before you were signed in.' }
                throw 'The browser could not be used for signing in.'
            }
            $cookies = Select-SiteCookies (ConvertTo-CookieText $answer.result.cookies) $site
            if (-not $cookies) { continue }
            # One more round lets the site finish setting its cookies.
            if ($signedIn) { break }
            $signedIn = $true
            Start-Sleep -Milliseconds 2000
        }
        Save-AccountCookies $Code $cookies
        try { $null = Invoke-BrowserCommand $address 'Browser.close' } catch { }
        return $Code
    } finally {
        if ($process -and -not $process.WaitForExit(5000)) { Stop-ProcessTree $process.Id }
        $State.ProcessId = 0
        # The browser needs a moment to let go of its files.
        for ($try = 0; $try -lt 20; $try++) {
            try { Remove-AppTempDirectory $folder; $Shared.PrivateFolders.Remove($folder); break } catch { Start-Sleep -Milliseconds 300 }
        }
    }
}

function Test-FirefoxProfile {
    return [bool](Get-ChildItem -Path (Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles\*\cookies.sqlite') -ErrorAction SilentlyContinue | Select-Object -First 1)
}

function Enter-SignIn {
    param($Configuration, $Shared)

    # Returns a temporary folder that Exit-SignIn must remove, or nothing.
    $signIn = Get-PropertyValue $Configuration 'SignIn'
    $arguments = @()
    $temp = ''
    if ($signIn -eq 'firefox') {
        $arguments = @('--cookies-from-browser', 'firefox')
    } elseif ($signIn -eq 'app') {
        $accounts = @{}
        foreach ($site in $script:AccountSites) {
            $saved = if (Test-Account $site.Code) { Get-AccountCookies $site.Code } else { '' }
            if ($saved) { $accounts[$site.Code] = $saved }
        }
        if ($accounts.Count -eq 0) { throw 'Sign in to Bilibili first.' }
        $temp = New-AppTempDirectory
        $null = $Shared.PrivateFolders.Add($temp)
        $Shared.Accounts[$temp] = $accounts
        $copy = Join-Path $temp 'cookies.txt'
        [IO.File]::WriteAllText($copy, "# Netscape HTTP Cookie File`n" + (@($accounts.Values) -join "`n") + "`n")
        $arguments = @('--cookies', $copy)
    } elseif ($signIn -eq 'file') {
        if (-not (Test-Path -LiteralPath $Configuration.CookieFile -PathType Leaf)) { throw 'Choose a cookies.txt file first.' }
        # yt-dlp rewrites the file it is given, so it gets a short-lived copy.
        $temp = New-AppTempDirectory
        $null = $Shared.PrivateFolders.Add($temp)
        $copy = Join-Path $temp 'cookies.txt'
        Copy-Item -LiteralPath $Configuration.CookieFile -Destination $copy
        $arguments = @('--cookies', $copy)
    }
    $Configuration | Add-Member -NotePropertyName SignInArguments -NotePropertyValue $arguments -Force
    return $temp
}

function Exit-SignIn {
    param([string]$Folder, $Shared)

    if (-not $Folder) { return }
    if ($Shared.Accounts.ContainsKey($Folder)) {
        # Sites renew their cookies now and then. The new ones are kept, unless
        # the user signed out or in again in the meantime.
        $before = $Shared.Accounts[$Folder]
        $Shared.Accounts.Remove($Folder)
        [Threading.Monitor]::Enter($Shared.SyncRoot)
        try {
            $current = [IO.File]::ReadAllText((Join-Path $Folder 'cookies.txt'))
            foreach ($site in $script:AccountSites) {
                if (-not $before.ContainsKey($site.Code) -or -not (Test-Account $site.Code)) { continue }
                $renewed = Select-SiteCookies $current $site
                if ($renewed -and ($renewed -ne $before[$site.Code]) -and ((Get-AccountCookies $site.Code) -eq $before[$site.Code])) {
                    Save-AccountCookies $site.Code $renewed
                }
            }
        } catch {
            # The earlier sign-in simply stays in use.
        } finally {
            [Threading.Monitor]::Exit($Shared.SyncRoot)
        }
    }
    Remove-AppTempDirectoryQuietly $Folder
    if (-not (Test-Path -LiteralPath $Folder)) { $Shared.PrivateFolders.Remove($Folder) }
}

# --------------------------------------------------------------------- Links

$script:PlaylistLimit = 500
# Some sites, such as Bilibili, only list their subtitles when asked. Nothing is
# written while a video is only being looked up.
$script:SubtitleListArguments = @('--write-subs', '--write-auto-subs')

function Get-LinksFromText {
    param([string]$Text)

    $links = @($Text -split '\s+' | Where-Object { $_ -and (Test-VideoUrl $_) })
    return @($links | Select-Object -Unique)
}

function Get-PlaylistLink {
    param([string]$Url)

    # A YouTube video opened from a playlist names both. Automatic mixes (RD...)
    # have no page of their own.
    $match = [regex]::Match($Url, '^https?://(?:www\.|m\.|music\.)?(?:youtube\.com/watch|youtu\.be/).*[?&]list=((?!RD)[A-Za-z0-9_-]+)')
    if (-not $match.Success) { return '' }
    return 'https://www.youtube.com/playlist?list=' + $match.Groups[1].Value
}

function Get-PlaylistItems {
    param($Information, [string]$PageUrl)

    # Channels contain nested playlists such as Videos, Live and Shorts.
    $index = 0
    foreach ($entry in @(Get-PropertyValue $Information 'entries')) {
        $index++
        if ($null -eq $entry) { continue }
        if (Get-PropertyValue $entry 'entries') {
            Get-PlaylistItems $entry ''
            continue
        }
        $url = [string](Get-PropertyValue $entry 'url')
        $position = 1
        if (((Get-PropertyValue $entry '_type') -ne 'url') -or -not (Test-VideoUrl $url)) {
            # Several videos on one page have no address of their own, so they
            # are taken by their position.
            if (-not $PageUrl) { continue }
            $url = $PageUrl
            $position = $index
        }
        $title = [string](Get-PropertyValue $entry 'title')
        [pscustomobject]@{
            Title    = if ($title) { $title } else { $url }
            Url      = $url
            Index    = $position
            Duration = Format-Duration (Get-PropertyValue $entry 'duration')
        }
    }
}

function Get-LinkInformation {
    param($Configuration, [string]$Url)

    Write-Status 'Checking the video and detecting available formats...' 'Info'
    $information = Invoke-YtDlpInformation -Configuration $Configuration -Url $Url `
        -PlaylistArguments (@('--flat-playlist', '--playlist-items', "1:$script:PlaylistLimit") + $script:SubtitleListArguments)
    if ((Get-PropertyValue $information '_type') -ne 'playlist') {
        return [pscustomobject]@{ Kind = 'video'; Information = $information; Url = $Url; Index = 1 }
    }

    $items = @(Get-PlaylistItems $information $Url)
    if ($items.Count -eq 0) { throw 'No videos were found at this address.' }
    if ($items.Count -gt 1) {
        return [pscustomobject]@{
            Kind    = 'list'
            Title   = [string](Get-PropertyValue $information 'title')
            Items   = @($items | Select-Object -First $script:PlaylistLimit)
            Limited = ($items.Count -ge $script:PlaylistLimit)
        }
    }

    # Some sites wrap a single video in a playlist.
    Write-Status 'Reading the first video...' 'Info'
    $information = Invoke-YtDlpInformation -Configuration $Configuration -Url $items[0].Url -PlaylistArguments (@('--playlist-items', [string]$items[0].Index) + $script:SubtitleListArguments)
    while (@('playlist', 'multi_video') -contains (Get-PropertyValue $information '_type')) {
        $entries = @(Get-PropertyValue $information 'entries' | Where-Object { $null -ne $_ })
        if ($entries.Count -eq 0) { throw 'The first video at this address could not be read.' }
        $information = $entries[0]
    }
    return [pscustomobject]@{ Kind = 'video'; Information = $information; Url = $items[0].Url; Index = $items[0].Index }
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
        $choices += [pscustomobject]@{ Label = $best; Selector = 'bestvideo+bestaudio/best'; Extra = @(); Kind = 'video'; Container = ''; Tag = 'best' }

        $mp4 = @('--merge-output-format', 'mp4', '--remux-video', 'mp4')
        $tiers = @(1080, 720, 480 | Where-Object { $_ -le $tallest })
        foreach ($tier in $tiers) {
            $choices += [pscustomobject]@{
                Label    = "${tier}p MP4 (plays almost anywhere)"
                Selector = 'bestvideo*+bestaudio/best'
                Extra    = @('--format-sort', "res:$tier,vcodec:h264,fps,acodec:aac") + $mp4
                Kind = 'video'; Container = 'mp4'; Tag = 'size'
            }
        }
        if ($tiers.Count -eq 0) {
            $choices += [pscustomobject]@{
                Label    = 'MP4 (plays almost anywhere)'
                Selector = 'bestvideo*+bestaudio/best'
                Extra    = @('--format-sort', 'res,vcodec:h264,fps,acodec:aac') + $mp4
                Kind = 'video'; Container = 'mp4'
            }
        }
    }
    foreach ($audio in @(
            @('mp3', 'Audio only (MP3)', 'bestaudio/best'),
            @('m4a', 'Audio only (M4A)', 'bestaudio[ext=m4a]/bestaudio/best'),
            @('opus', 'Audio only (Opus)', 'bestaudio[acodec=opus]/bestaudio/best'),
            @('flac', 'Audio only (FLAC, large file)', 'bestaudio/best'),
            @('wav', 'Audio only (WAV, large file)', 'bestaudio/best'))) {
        $choices += [pscustomobject]@{
            Label    = $audio[1]
            Selector = $audio[2]
            Extra    = @('--extract-audio', '--audio-format', $audio[0], '--audio-quality', '0')
            Kind = 'audio'; Container = $audio[0]
        }
    }
    return $choices
}

function Get-ListQualityChoices {
    # The videos in a list differ, so the usual sizes are offered. yt-dlp takes
    # the next best one where a size does not exist.
    $choices = @(Get-QualityChoices ([pscustomobject]@{ formats = @([pscustomobject]@{ ext = 'mp4'; vcodec = 'h264'; width = 1920; height = 1080 }) }))
    $choices[0].Label = 'Best quality (file type may vary)'
    return $choices
}

# ----------------------------------------------------------- Download options

function Get-LanguageName {
    param([string]$Code)

    try {
        $culture = [Globalization.CultureInfo]::GetCultureInfo(($Code -replace '-orig$', ''))
        $name = $culture.NativeName
        if ($name) { return $name.Substring(0, 1).ToUpper($culture) + $name.Substring(1) }
    } catch {
        # Sites also use codes that Windows does not know.
    }
    return $Code
}

function Get-SubtitleChoices {
    param($Information, [string]$PreferredLanguage)

    if ($null -eq $Information) {
        # For lists, whose videos have not been read.
        foreach ($code in @('en', 'zh-Hans,zh-CN,zh', 'es', 'ru', 'fr', 'de', 'pt', 'ja', 'ko', 'ar', 'hi')) {
            [pscustomobject]@{ Code = $code; Name = (Get-LanguageName ($code -split ',')[0]); Automatic = $false }
        }
        return
    }

    $seen = @{}
    $names = { param($property) $value = Get-PropertyValue $Information $property; if ($value) { @($value.PSObject.Properties | ForEach-Object { $_.Name }) } }
    foreach ($code in @(& $names 'subtitles')) {
        if (-not $code -or (@('live_chat', 'danmaku') -contains $code)) { continue }
        $seen[$code] = $true
        [pscustomobject]@{ Code = $code; Name = (Get-LanguageName $code); Automatic = $false }
    }

    # YouTube offers machine translations into over a hundred languages. Only
    # the spoken language and the user's own are useful.
    $automatic = @(& $names 'automatic_captions' | Where-Object { $_ })
    $spoken = [string](Get-PropertyValue $Information 'language')
    $family = ($PreferredLanguage -split '-')[0]
    foreach ($code in (@($automatic -like '*-orig') + @($automatic -notlike '*-orig'))) {
        $base = $code -replace '-orig$', ''
        if ($seen.ContainsKey($base)) { continue }
        $useful = ($automatic.Count -le 5) -or ($code -like '*-orig') -or ($base -eq $spoken) -or ($base -eq 'en') -or
            ($family -and (($base -eq $family) -or (($family -eq 'zh') -and ($base -eq 'zh-Hans'))))
        if (-not $useful) { continue }
        $seen[$base] = $true
        [pscustomobject]@{ Code = $code; Name = (Get-LanguageName $code); Automatic = $true }
    }
}

function ConvertTo-Seconds {
    param([string]$Text)

    # Accepts 90, 1:30 and 1:02:03. Returns -1 for anything else.
    if ($Text.Trim() -notmatch '^(?:(?:(\d{1,3}):)?(\d{1,3}):)?(\d{1,5})$') { return -1 }
    $hours = if ($Matches.ContainsKey(1)) { [int]$Matches[1] } else { 0 }
    $minutes = if ($Matches.ContainsKey(2)) { [int]$Matches[2] } else { 0 }
    $seconds = [int]$Matches[3]
    if ($Matches.ContainsKey(2) -and ($seconds -gt 59)) { return -1 }
    if ($Matches.ContainsKey(1) -and ($minutes -gt 59)) { return -1 }
    return (3600 * $hours + 60 * $minutes + $seconds)
}

function Get-DownloadSection {
    param([string]$From, [string]$To)

    # Returns nothing for the whole video, and throws for unusable times.
    if (-not $From.Trim() -and -not $To.Trim()) { return $null }
    $start = if ($From.Trim()) { ConvertTo-Seconds $From } else { 0 }
    $end = if ($To.Trim()) { ConvertTo-Seconds $To } else { [int]::MaxValue }
    if (($start -lt 0) -or ($end -le $start)) { throw 'Enter times such as 1:30, with the end after the start.' }
    $endText = if ($To.Trim()) { [string]$end } else { 'inf' }
    $name = { param($seconds) (Format-Duration $seconds) -replace ':', '.' }
    $startName = if ($start -gt 0) { & $name $start } else { '0.00' }
    $endName = if ($To.Trim()) { & $name $end } else { 'end' }
    return [pscustomobject]@{ Range = "*$start-$endText"; Suffix = " ($startName-$endName)"; Start = $start; End = $end }
}

function Get-OptionArguments {
    param($Choice, $Options)

    $arguments = @()
    if (-not $Options) { return $arguments }
    $isVideo = $Choice.Kind -ne 'audio'
    $embedSubtitles = $Options.Subtitles -and $isVideo -and ($Options.SubtitleMode -eq 'embed')

    if ($Options.Subtitles) {
        # Without --ignore-errors, a missing subtitle would stop the video.
        $arguments += @('--write-subs', '--write-auto-subs', '--sub-langs', $Options.Subtitles, '--convert-subs', 'srt', '--ignore-errors')
        if ($embedSubtitles) { $arguments += @('--embed-subs', '--compat-options', 'no-keep-subs') }
    }

    # An exact format is kept as it is, apart from its title and artist.
    $addCover = $Options.AddDetails -and ($Choice.Kind -ne 'exact') -and ($Choice.Container -ne 'wav')
    if ($Options.AddDetails) { $arguments += '--embed-metadata' }
    if ($addCover) { $arguments += @('--embed-thumbnail', '--convert-thumbnails', 'jpg') }

    # WebM cannot hold a cover or ordinary subtitles; MKV can.
    if ($isVideo -and ($embedSubtitles -or $addCover) -and ($Choice.Container -ne 'mp4')) {
        $arguments += @('--merge-output-format', 'mkv', '--remux-video', 'mkv')
    }
    if ($Options.Section) { $arguments += @('--download-sections', $Options.Section.Range) }
    return $arguments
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
    if ($message -match '(?i)sign in|log ?in|cookies|age-restricted|private video|members|join this channel|premium') {
        # yt-dlp's own advice is about command-line options.
        $message = ($message -replace '\s*(Use|See) (--cookies|https?://).*$', '').Trim()
        $message += "`n" + 'This video needs an account. You can use yours under "Account sign-in" below.'
    }
    return $message
}

function ConvertTo-WindowMessage {
    param([string]$Text)

    # The terminal app's advice mentions a key that the window does not have.
    return ($Text -replace 'enter U at the video URL prompt to update yt-dlp', 'select "Check now" below to update the tools')
}

# ------------------------------------------------------------------- Danmaku

function Test-DanmakuSite {
    param([string]$Url)
    return ($Url -match '^https?://([^/]+\.)?(bilibili\.com|b23\.tv)/')
}

function ConvertFrom-Danmaku {
    param([string]$Xml, [int]$Width, [int]$Height, [double]$Start = 0, [double]$End = [double]::MaxValue)

    # Players cannot show Bilibili's comment file, so the comments become
    # subtitles that move. The picture is always treated as 1080 lines high.
    $lines = 1080
    $columns = if (($Width -gt 0) -and ($Height -gt 0)) { [int][math]::Round($lines * $Width / $Height) } else { 1920 }
    $rowHeight = 54
    $rows = [int][math]::Floor($lines * 0.75 / $rowHeight)
    $scrollTime = 12.0
    $fixedTime = 4.0
    $culture = [Globalization.CultureInfo]::InvariantCulture

    $comments = @(foreach ($match in [regex]::Matches($Xml, '<d p="([^"]+)"[^>]*>([^<]*)</d>')) {
        $fields = $match.Groups[1].Value.Split(',')
        if ($fields.Count -lt 4) { continue }
        $time = 0.0; $mode = 0; $size = 0; $color = 0
        if (-not [double]::TryParse($fields[0], 'Float', $culture, [ref]$time) -or -not [int]::TryParse($fields[1], [ref]$mode)) { continue }
        $null = [int]::TryParse($fields[2], [ref]$size)
        $null = [int]::TryParse($fields[3], [ref]$color)
        # 1-3 scroll, 4 and 5 stay at the bottom and top, 6 scrolls backwards.
        # The others are small programs that subtitles cannot imitate.
        if (($mode -lt 1) -or ($mode -gt 6) -or ($time -lt $Start) -or ($time -ge $End)) { continue }
        $text = ([Net.WebUtility]::HtmlDecode($match.Groups[2].Value) -replace '\s+', ' ' -replace '\\', '/' -replace '\{', '(' -replace '\}', ')').Trim()
        if (-not $text) { continue }
        [pscustomobject]@{ Time = $time - $Start; Order = $match.Index; Mode = $mode; Size = [math]::Min(80, [math]::Max(30, 2 * $size)); Color = $color -band 0xFFFFFF; Text = $text }
    })
    if ($comments.Count -eq 0) { return '' }

    $stamp = {
        param([double]$seconds)
        $hundredths = [long][math]::Round($seconds * 100)
        '{0}:{1:00}:{2:00}.{3:00}' -f [math]::Floor($hundredths / 360000), ([math]::Floor($hundredths / 6000) % 60), ([math]::Floor($hundredths / 100) % 60), ($hundredths % 100)
    }
    $output = New-Object Text.StringBuilder
    $null = $output.Append("[Script Info]`nScriptType: v4.00+`nPlayResX: $columns`nPlayResY: $lines`nWrapStyle: 2`nScaledBorderAndShadow: yes`n`n")
    $null = $output.Append("[V4+ Styles]`nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding`n")
    $null = $output.Append("Style: Danmaku,Microsoft YaHei,50,&H33FFFFFF,&H33FFFFFF,&H66000000,&H66000000,0,0,0,0,100,100,0,0,1,2,0,7,0,0,0,1`n`n[Events]`nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text`n")

    # For every row: when the last comment has fully appeared, and when it is gone.
    $appeared = @{}
    $gone = @{}
    foreach ($group in @('scroll', 'back', 'top', 'bottom')) {
        $appeared[$group] = New-Object double[] $rows
        $gone[$group] = New-Object double[] $rows
    }
    foreach ($comment in ($comments | Sort-Object Time, Order)) {
        $time = $comment.Time
        $group = switch ($comment.Mode) { 4 { 'bottom' } 5 { 'top' } 6 { 'back' } default { 'scroll' } }
        $moving = ($group -eq 'scroll') -or ($group -eq 'back')
        $wide = [regex]::Matches($comment.Text, '[^\x00-\xFF]').Count
        $length = [int]($comment.Size * ($wide + 0.55 * ($comment.Text.Length - $wide)))
        $duration = if ($moving) { $scrollTime } else { $fixedTime }
        # A longer comment moves faster. It must not catch up with the one before.
        $reaches = $time + $duration * $columns / ($columns + $length)
        $row = -1
        for ($i = 0; $i -lt $rows; $i++) {
            if ($moving) { $free = ($time -ge $appeared[$group][$i]) -and ($reaches -ge $gone[$group][$i]) } else { $free = $time -ge $gone[$group][$i] }
            if ($free) { $row = $i; break }
        }
        # Where the screen is full, further comments are left out.
        if ($row -lt 0) { continue }
        $appeared[$group][$row] = $time + $duration * $length / ($columns + $length) + 0.2
        $gone[$group][$row] = $time + $duration

        $y = $row * $rowHeight
        $place = switch ($group) {
            'scroll' { "\move($columns,$y,-$length,$y)" }
            'back' { "\move(-$length,$y,$columns,$y)" }
            'top' { "\an8\pos($([int]($columns / 2)),$y)" }
            'bottom' { "\an2\pos($([int]($columns / 2)),$($lines - $y))" }
        }
        if ($comment.Size -ne 50) { $place += "\fs$($comment.Size)" }
        if ($comment.Color -ne 0xFFFFFF) {
            $place += '\c&H{0:X2}{1:X2}{2:X2}&' -f ($comment.Color -band 0xFF), (($comment.Color -shr 8) -band 0xFF), (($comment.Color -shr 16) -band 0xFF)
        }
        $null = $output.Append("Dialogue: 0,$(& $stamp $time),$(& $stamp ($time + $duration)),Danmaku,,0,0,0,,{$place}$($comment.Text)`n")
    }
    return $output.ToString()
}

function Save-Danmaku {
    param($Configuration, $Item, [string]$VideoPath, [int]$Width, [int]$Height)

    # Fetched separately, so that a problem never costs the video.
    $folder = New-AppTempDirectory
    try {
        $arguments = @(Get-UserConfigurationArguments $Configuration)
        $arguments += @('--no-playlist', '--playlist-items', [string]$Item.Index, '--skip-download', '--write-subs', '--sub-langs', 'danmaku', '--output', (Join-Path $folder 'comments.%(ext)s'))
        $arguments += @(Get-ProxyArguments $Configuration)
        $arguments += @(Get-SignInArguments $Configuration)
        $arguments += @('--', $Item.Url)
        $null = Get-ProgramOutput $Configuration.YtDlpPath $arguments
        $file = @(Get-ChildItem -LiteralPath $folder -Filter '*.xml' -File | Select-Object -First 1)
        if ($file.Count -eq 0) { return $false }

        $section = $Item.Options.Section
        $range = if ($section) { @{ Start = $section.Start; End = $section.End } } else { @{} }
        $subtitles = ConvertFrom-Danmaku -Xml ([IO.File]::ReadAllText($file[0].FullName, [Text.Encoding]::UTF8)) -Width $Width -Height $Height @range
        if (-not $subtitles) { return $false }
        [IO.File]::WriteAllText([IO.Path]::ChangeExtension($VideoPath, '.danmaku.ass'), $subtitles, (New-Object Text.UTF8Encoding($true)))
        return $true
    } catch {
        return $false
    } finally {
        Remove-AppTempDirectoryQuietly $folder
    }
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
    param($Configuration, [string]$Url, $Choice, [bool]$AllParts, $Options = $null, [int]$Index = 1)

    $arguments = @(
        '--encoding', 'utf-8',
        '--newline',
        '--progress',
        '--progress-template', 'download:EVD|%(progress.downloaded_bytes)s|%(progress.total_bytes)s|%(progress.total_bytes_estimate)s|%(progress.speed)s|%(progress.eta)s|%(info.vcodec)s',
        '--progress-template', 'postprocess:EVDPOST',
        '--no-simulate',
        '--print', 'before_dl:EVDTITLE|%(title)s',
        '--print', 'before_dl:EVDSUBS|%(requested_subtitles|)s',
        '--print', 'after_move:EVDSIZE|%(width)s|%(height)s',
        '--print', 'after_move:EVDFILE|%(filepath)s',
        # A running live stream would never finish.
        '--match-filters', '!is_live'
    )
    $arguments += @($Choice.Extra)
    $arguments += @(Get-OptionArguments $Choice $Options)
    # Two qualities of one video must not share a name, or yt-dlp would take the
    # first file for the second. The real size is used, because a video may not
    # exist in the size that was asked for.
    $tag = [string](Get-PropertyValue $Choice 'Tag')
    $suffix = if ($tag -eq 'size') { ' (%(resolution|video)s)' } elseif ($tag) { " ($($tag -replace '[^A-Za-z0-9 ._+-]', '_'))" } else { '' }
    if ($Options -and $Options.Section) { $suffix += $Options.Section.Suffix }
    # The shared arguments end with "--" and the address, so they come last.
    $arguments += @(Get-DownloadArguments -Configuration $Configuration -Url $Url -FormatChoice $Choice -AllParts:$AllParts -Index $Index -NameSuffix $suffix)
    return $arguments
}

function Invoke-WindowDownload {
    param($Configuration, $Item, $State)

    $null = [IO.Directory]::CreateDirectory($Configuration.DownloadDirectory)
    $arguments = @(Get-WindowDownloadArguments $Configuration $Item.Url $Item.Choice $Item.AllParts $Item.Options $Item.Index)
    $hasSubtitles = $false
    $size = @(0, 0)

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
    $State.Status = if ($Item.Options.Section) { 'Downloading part of the video...' } else { 'Starting the download...' }
    $process = [Diagnostics.Process]::Start($start)
    try {
        $State.ProcessId = $process.Id
        if ($State.Cancel) { Stop-ProcessTree $process.Id }
        $errorText = $process.StandardError.ReadToEndAsync()
        while ($null -ne ($line = $process.StandardOutput.ReadLine())) {
            if ($line.StartsWith('EVDFILE|')) {
                $State.FilePath = $line.Substring(8)
            } elseif ($line -match '^EVDSIZE\|(\d+)\|(\d+)$') {
                $size = @([int]$Matches[1], [int]$Matches[2])
            } elseif ($line.StartsWith('EVDTITLE|')) {
                $State.Title = $line.Substring(9)
            } elseif ($line.StartsWith('EVDSUBS|')) {
                $hasSubtitles = $line.Length -gt 8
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
        if (-not $State.FilePath) { throw 'This is a live stream that is still running. Try again after it has ended.' }
        if ($Item.Options.Subtitles -and (-not $hasSubtitles -or ($errorText.Result -match 'Unable to download video subtitles'))) {
            $State.Note = 'Saved without subtitles, because none were available in this language.'
        }
        if ($Item.Options.Danmaku -and ($Item.Choice.Kind -ne 'audio') -and (Test-DanmakuSite $Item.Url)) {
            $State.Status = 'Downloading danmaku...'
            $State.Percent = -1
            $State.Detail = ''
            if (-not (Save-Danmaku $Configuration $Item $State.FilePath $size[0] $size[1])) {
                $State.Note = (@($State.Note, 'Saved without danmaku, because none could be downloaded.') | Where-Object { $_ }) -join "`n"
            }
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

        # Downloads can continue until this point; only the swap has to wait.
        Enter-ToolReplacement $Shared $State
        try {
            foreach ($name in $FileNames) {
                $target = Join-Path (Split-Path -Parent $ToolPath) $name
                $new = Get-ChildItem -LiteralPath $extracted -Filter $name -File -Recurse | Select-Object -First 1
                if (-not $new) { throw "$name was not present in the download." }
                if (Test-Path -LiteralPath $target -PathType Leaf) {
                    Install-ToolReplacement -NewFile $new.FullName -Target $target -TestArguments $TestArguments
                }
            }
        } finally {
            Exit-ToolReplacement $Shared
        }
    } finally {
        Remove-AppTempDirectoryQuietly $temp
    }
}

function Update-YtDlpProgram {
    param($Configuration, $Shared, $State)

    Enter-ToolReplacement $Shared $State
    try {
        $before = [string]@(Get-ProgramOutput $Configuration.YtDlpPath @('--ignore-config', '--version'))[0]
        $null = Get-ProgramOutput $Configuration.YtDlpPath (@('--ignore-config') + @(Get-ProxyArguments $Configuration) + @('--update'))
        if ($LASTEXITCODE -ne 0) { throw 'yt-dlp could not update itself.' }
        $after = [string]@(Get-ProgramOutput $Configuration.YtDlpPath @('--ignore-config', '--version'))[0]
        return [pscustomobject]@{ Tool = 'yt-dlp'; Result = $(if ($before -eq $after) { 'current' } else { 'updated' }); Detail = $after }
    } finally {
        Exit-ToolReplacement $Shared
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
    $texts = @($texts | Where-Object { @($script:AccountSites | ForEach-Object { $_.Name }) -notcontains $_ })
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
    Assert-Equal (Get-LocalText "Site message`nTools are ready.").Split("`n")[1] $reference['Tools are ready.'] 'second line'
    Assert-Equal (Get-LocalDetail '1.0 MB of 2.0 MB  -  1.0 MB/s  -  0:12 left') '1.0 MB de 2.0 MB  -  1.0 MB/s  -  quedan 0:12' 'progress detail'
    Select-Language 'en'
    Assert-Equal (Get-LocalText 'Installation complete: {0}' @('C:\{1}')) 'Installation complete: C:\{1}' 'English text'
}

function Invoke-EngineSelfTest {
    Invoke-LanguageSelfTest

    # Quality choices follow the short side, and never offer more than exists.
    $video = { param($w, $h) [pscustomobject]@{ format_id = "$h"; ext = 'mp4'; vcodec = 'avc1'; acodec = 'none'; width = $w; height = $h } }
    $labels = { param($information) (@(Get-QualityChoices $information) | ForEach-Object { ($_.Label -split ' \(')[0] } | Select-Object -Unique) -join ',' }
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
    $arguments = @(Get-WindowDownloadArguments $configuration 'https://example.com/v' @(Get-QualityChoices ([pscustomobject]@{ title = 'x' }) | Where-Object { $_.Container -eq 'mp3' })[0] $false)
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

    # Links and playlists
    Assert-Equal (@(Get-LinksFromText "https://a.test/1`r`n https://a.test/2 nonsense https://a.test/1") -join ',') 'https://a.test/1,https://a.test/2' 'several links'
    Assert-Equal (Get-PlaylistLink 'https://www.youtube.com/watch?v=abc&list=PL123_-x&index=2') 'https://www.youtube.com/playlist?list=PL123_-x' 'playlist of a video'
    Assert-Equal (Get-PlaylistLink 'https://www.youtube.com/watch?v=abc&list=RDabc') '' 'automatic mix'
    $channel = '{"_type":"playlist","entries":[{"_type":"playlist","entries":[{"_type":"url","url":"https://a.test/v1","title":"One","duration":61}]},null,{"title":"On page"}]}' | ConvertFrom-Json
    Assert-Equal (@(Get-PlaylistItems $channel 'https://a.test/page' | ForEach-Object { "$($_.Title)|$($_.Url)|$($_.Index)|$($_.Duration)" }) -join ';') 'One|https://a.test/v1|1|1:01;On page|https://a.test/page|3|' 'playlist items'

    # Download options
    foreach ($case in @(@('90', 90), @('1:30', 90), @('1:02:03', 3723), @('1:75', -1), @('x', -1), @('', -1))) { Assert-Equal (ConvertTo-Seconds $case[0]) $case[1] "time '$($case[0])'" }
    $section = Get-DownloadSection '1:30' '3:00'
    Assert-Equal "$($section.Range)$($section.Suffix)" '*90-180 (1.30-3.00)' 'part of a video'
    if ($null -ne (Get-DownloadSection '' '')) { throw 'Self-test failed: the whole video was cut.' }
    $rejected = $false
    try { $null = Get-DownloadSection '3:00' '1:30' } catch { $rejected = $true }
    if (-not $rejected) { throw 'Self-test failed: an end before the start was accepted.' }
    $allChoices = @(Get-ListQualityChoices)
    $options = [pscustomobject]@{ Subtitles = 'en'; SubtitleMode = 'embed'; AddDetails = $true; Section = $null }
    $names = @($allChoices | Where-Object { $_.Kind -eq 'video' } | ForEach-Object { $list = @(Get-WindowDownloadArguments $configuration 'https://a.test' $_ $false); $list[[array]::IndexOf($list, '--output') + 1] })
    Assert-Equal @($names | Select-Object -Unique).Count 2 'file names for different qualities'
    $optionText = { param($container) (Get-OptionArguments @($allChoices | Where-Object { $_.Container -eq $container })[0] $options) -join ' ' }
    if ((& $optionText 'mp4') -notmatch '--embed-subs .*--embed-thumbnail' -or (& $optionText 'mp4') -match 'mkv') { throw 'Self-test failed: MP4 options are wrong.' }
    if ((& $optionText '') -notmatch '--remux-video mkv') { throw 'Self-test failed: a WebM file would have to hold a cover.' }
    if ((& $optionText 'mp3') -match '--embed-subs|mkv') { throw 'Self-test failed: subtitles would be embedded in audio.' }
    if ((& $optionText 'wav') -match '--embed-thumbnail') { throw 'Self-test failed: a WAV file would have to hold a cover.' }
    $subtitles = '{"language":"de","subtitles":{"fr":[],"live_chat":[]},"automatic_captions":{"de-orig":[],"de":[],"en":[],"es":[],"fr":[],"ja":[],"zh-Hans":[]}}' | ConvertFrom-Json
    Assert-Equal (@(Get-SubtitleChoices $subtitles 'zh-CN' | ForEach-Object { "$($_.Code)$(if ($_.Automatic) { '*' })" }) -join ',') 'fr,de-orig*,en*,zh-Hans*' 'subtitle choices'
    Assert-Equal @(Get-SubtitleChoices ([pscustomobject]@{ title = 'x' }) 'en').Count 0 'no subtitles'
    $accountError = Get-FriendlyError "ERROR: [youtube] abc: Sign in to confirm your age. Use --cookies-from-browser or --cookies for the authentication. See  https://github.com/x"
    Assert-Equal $accountError.Split("`n")[0] 'Sign in to confirm your age.' 'account error'

    # A cookies file is copied, used, and the copy is removed.
    $private = [hashtable]::Synchronized(@{ PrivateFolders = (New-Object System.Collections.ArrayList); Accounts = @{} })
    $cookieFolder = New-AppTempDirectory
    try {
        $cookieFile = Join-Path $cookieFolder 'cookies.txt'
        Set-Content -LiteralPath $cookieFile -Value 'x'
        $account = [pscustomobject]@{ SignIn = 'file'; CookieFile = $cookieFile }
        $folder = Enter-SignIn $account $private
        $signIn = @(Get-SignInArguments $account)
        if (($signIn[0] -ne '--cookies') -or ($signIn[1] -eq $cookieFile) -or -not (Test-Path -LiteralPath $signIn[1])) { throw 'Self-test failed: the cookies file was not copied.' }
        Exit-SignIn $folder $private
        if ((Test-Path -LiteralPath $folder) -or $private.PrivateFolders.Count) { throw 'Self-test failed: the cookies copy was left behind.' }
        Assert-Equal @(Get-SignInArguments ([pscustomobject]@{ SignIn = 'off' })).Count 0 'signed out'
    } finally {
        Remove-AppTempDirectoryQuietly $cookieFolder
    }

    # Sign-in: only the site's own cookies are kept, and only when signed in.
    $browserCookies = '[{"domain":".bilibili.com","path":"/","secure":true,"expires":1900000000.5,"name":"SESSDATA","value":"a"},{"domain":".google.com","path":"/","secure":true,"expires":-1,"name":"SID","value":"b"},{"domain":"notbilibili.com","path":"/","secure":false,"expires":-1,"name":"x","value":"c"},{"domain":"www.bilibili.com","path":"/","secure":false,"expires":-1,"name":"y","value":"d"}]' | ConvertFrom-Json
    $cookieText = ConvertTo-CookieText $browserCookies
    Assert-Equal (Select-SiteCookies $cookieText $script:AccountSites[0]) ".bilibili.com`tTRUE`t/`tTRUE`t1900000000`tSESSDATA`ta`nwww.bilibili.com`tFALSE`t/`tFALSE`t0`ty`td" 'Bilibili cookies'
    Assert-Equal (Select-SiteCookies $cookieText.Replace('SESSDATA', 'other') $script:AccountSites[0]) '' 'not signed in to Bilibili'
    Assert-Equal (@(Get-BrowserProxyOption '--proxy=socks5h://127.0.0.1:1080') -join ' ') '--proxy-server=socks5://127.0.0.1:1080' 'browser proxy'
    Assert-Equal (@(Get-BrowserProxyOption '--proxy=') -join ' ') '--no-proxy-server' 'browser without proxy'

    # A renewed sign-in is kept, stored encrypted, and not restored after signing out.
    $realDirectory = $script:ConfigDirectory
    $script:ConfigDirectory = New-AppTempDirectory
    try {
        $renew = { param($code) $setup = [pscustomobject]@{ SignIn = 'app' }; $folder = Enter-SignIn $setup $private; $copy = @(Get-SignInArguments $setup)[1]
            [IO.File]::WriteAllText($copy, [IO.File]::ReadAllText($copy).Replace('SESSDATA' + "`t" + 'a', 'SESSDATA' + "`t" + 'new')); if ($code) { Remove-Account $code }; Exit-SignIn $folder $private }
        Save-AccountCookies 'bilibili' (Select-SiteCookies $cookieText $script:AccountSites[0])
        if ([Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes((Get-AccountPath 'bilibili'))) -match 'SESSDATA') { throw 'Self-test failed: the sign-in was not encrypted.' }
        & $renew ''
        if ((Get-AccountCookies 'bilibili') -notmatch "SESSDATA`tnew") { throw 'Self-test failed: renewed cookies were not kept.' }
        Save-AccountCookies 'bilibili' (Select-SiteCookies $cookieText $script:AccountSites[0])
        & $renew 'bilibili'
        if (Test-Account 'bilibili') { throw 'Self-test failed: signing out was undone.' }
        if ($private.PrivateFolders.Count -or $private.Accounts.Count) { throw 'Self-test failed: a sign-in copy was left behind.' }
    } finally {
        Remove-AppTempDirectoryQuietly $script:ConfigDirectory
        $script:ConfigDirectory = $realDirectory
    }

    # Danmaku
    if (-not (Test-DanmakuSite 'https://www.bilibili.com/video/BV1') -or (Test-DanmakuSite 'https://example.com/bilibili.com/')) { throw 'Self-test failed: Bilibili was not recognised.' }
    $comments = '<i><d p="70.5,1,25,16777215,1,0,a,1">Hello &amp; {bye}</d><d p="70.5,1,25,16711680,1,0,a,2">Second</d><d p="71,5,18,255,1,0,a,3">Top</d><d p="71,8,25,1,1,0,a,4">code</d><d p="5,1,25,1,1,0,a,5">early</d></i>'
    $events = @((ConvertFrom-Danmaku $comments 1280 720 60 90) -split "`n" | Where-Object { $_ -like 'Dialogue:*' })
    Assert-Equal $events.Count 3 'number of danmaku'
    Assert-Equal $events[0] 'Dialogue: 0,0:00:10.50,0:00:22.50,Danmaku,,0,0,0,,{\move(1920,0,-358,0)}Hello & (bye)' 'scrolling danmaku'
    if ($events[1] -notmatch '\\move\(1920,54,.*\\c&H0000FF&\}Second') { throw "Self-test failed: danmaku row or colour is wrong: $($events[1])" }
    if ($events[2] -notmatch '\\an8\\pos\(960,0\)\\fs36\\c&HFF0000&\}Top') { throw "Self-test failed: fixed danmaku is wrong: $($events[2])" }
    Assert-Equal (ConvertFrom-Danmaku '<i></i>' 0 0) '' 'no danmaku'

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

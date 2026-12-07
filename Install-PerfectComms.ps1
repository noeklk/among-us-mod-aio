<#
.SYNOPSIS
    Installs or updates Perfect Comms (proximity voice chat) into Among Us on Windows.

.DESCRIPTION
    - Finds Among Us installations automatically: Steam (all libraries), Epic Games, uninstall
      registry entries, a running game, and modded copies on the Desktop/Documents/Downloads or
      near the root of any fixed drive.
    - Downloads the latest PerfectComms.dll from GitHub Releases and verifies its SHA-256 digest.
    - Keeps an existing BepInEx (modpacks such as TOU-Mira ship their own). If BepInEx is missing,
      offers to install BepInEx 6 Unity IL2CPP win-x64 be.735 (pinned + SHA-256 verified).
    - Backs up the previous PerfectComms.dll and moves duplicate copies out of BepInEx\plugins.

    Double-click Install-PerfectComms.cmd, or run in PowerShell:
        & ([scriptblock]::Create((irm https://raw.githubusercontent.com/noeklk/among-us-vc-installer/main/Install-PerfectComms.ps1)))

.PARAMETER GamePath
    One or more Among Us folders (or paths to "Among Us.exe"). Skips automatic detection.
.PARAMETER All
    Install into every detected supported installation without asking which one.
.PARAMETER Yes
    Answer yes to every prompt (non-interactive). Needs -GamePath or -All when several installs are found.
.PARAMETER Force
    Reinstall even when the installed PerfectComms.dll is already the latest release.
.PARAMETER SkipBepInEx
    Never install BepInEx; skip installations that do not have it.
.PARAMETER PauseAtEnd
    Wait for Enter before exiting (used by the .cmd launcher so the window stays open).
#>
[CmdletBinding()]
param(
    [string[]]$GamePath,
    [switch]$All,
    [switch]$Yes,
    [switch]$Force,
    [switch]$SkipBepInEx,
    [switch]$PauseAtEnd
)

# NOTE: keep this file ASCII-only. Windows PowerShell 5.1 reads BOM-less scripts as ANSI.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is extremely slow with a progress bar on 5.1
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

# ---------------------------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------------------------
$Repo               = 'artriy/Perfect-Comms'
$LatestReleaseApi   = "https://api.github.com/repos/$Repo/releases/latest"
$LatestDllFallback  = "https://github.com/$Repo/releases/latest/download/PerfectComms.dll"
$SelfRawUrl         = "https://raw.githubusercontent.com/noeklk/among-us-vc-installer/main/Install-PerfectComms.ps1"
$DllName            = 'PerfectComms.dll'
$ProductName        = 'Perfect Comms'
$UserAgent          = 'PerfectComms-Installer'
$SteamAppId         = '945360'

# Perfect Comms is compiled against BepInEx 6.0.0-be.735; pin the matching runtime for fresh installs.
$BepInExVersion     = '6.0.0-be.735'
$BepInExUrl         = 'https://builds.bepinex.dev/projects/bepinex_be/735/BepInEx-Unity.IL2CPP-win-x64-6.0.0-be.735%2B5fef357.zip'
$BepInExSha256      = 'badef8112853a00939a0df6ca143bc0a4e3dc02bd4d21b873302731bfa0e4df4'

$SelfText = $null
try { $SelfText = $MyInvocation.MyCommand.ScriptBlock.ToString() } catch { }
$SelfPath = $PSCommandPath

$WorkDir = Join-Path ([IO.Path]::GetTempPath()) ('PerfectComms-Installer-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))

# ---------------------------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------------------------
function Write-Step([string]$Message) { Write-Host ''; Write-Host "==> $Message" -ForegroundColor Cyan }
function Write-Info([string]$Message) { Write-Host "    $Message" }
function Write-Ok([string]$Message)   { Write-Host "    [OK] $Message" -ForegroundColor Green }
function Write-Warn([string]$Message) { Write-Host "    [!] $Message" -ForegroundColor Yellow }
function Write-Err([string]$Message)  { Write-Host "    [X] $Message" -ForegroundColor Red }

function Confirm-Action([string]$Question, [bool]$Default = $true) {
    if ($Yes) { return $true }
    $suffix = if ($Default) { '[Y/n]' } else { '[y/N]' }
    while ($true) {
        $answer = Read-Host "    $Question $suffix"
        if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
        switch -Regex ($answer.Trim()) {
            '^(y|yes|o|oui)$' { return $true }
            '^(n|no|non)$'    { return $false }
        }
    }
}


# ---------------------------------------------------------------------------------------------
# Path helpers
# ---------------------------------------------------------------------------------------------
function Get-NormalizedPath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $p = $Path.Trim().Trim('"').Trim()
    $p = [Environment]::ExpandEnvironmentVariables($p) -replace '/', '\'
    if ($p -match '(?i)\\Among Us\.exe$' -or $p -match '(?i)^Among Us\.exe$') { $p = Split-Path -Parent $p }
    try { $p = [IO.Path]::GetFullPath($p) } catch { return $null }
    if ($p.Length -gt 3) { $p = $p.TrimEnd('\') }
    return $p
}

function Test-AmongUsFolder([string]$Path) {
    if (-not $Path) { return $false }
    return (Test-Path -LiteralPath (Join-Path $Path 'Among Us.exe') -PathType Leaf)
}

function Test-UnsupportedStoreBuild([string]$Path) {
    return ($Path -match '(?i)\\WindowsApps\\' -or $Path -match '(?i)\\XboxGames\\' -or $Path -match '(?i)\\ModifiableWindowsApps\\')
}

# Returns 'x64', 'x86', or 'unknown' from a PE file's COFF machine field.
function Get-PeArchitecture([string]$File) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return 'unknown' }
    $fs = $null
    try {
        $fs = [IO.File]::Open($File, 'Open', 'Read', 'ReadWrite')
        $br = New-Object IO.BinaryReader($fs)
        $fs.Position = 0x3C
        $peOffset = $br.ReadInt32()
        $fs.Position = $peOffset + 4
        $machine = $br.ReadUInt16()
        switch ($machine) { 0x8664 { return 'x64' } 0x14C { return 'x86' } default { return 'unknown' } }
    } catch { return 'unknown' }
    finally { if ($fs) { $fs.Dispose() } }
}

function Test-DirectoryWritable([string]$Dir) {
    try {
        if (-not (Test-Path -LiteralPath $Dir)) { New-Item -ItemType Directory -Path $Dir -Force | Out-Null }
        $probe = Join-Path $Dir ('.pc-write-test-' + [Guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllText($probe, 'x')
        Remove-Item -LiteralPath $probe -Force
        return $true
    } catch { return $false }
}

function Test-IsAdministrator {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ---------------------------------------------------------------------------------------------
# Detection
# ---------------------------------------------------------------------------------------------
function Get-SteamRoots {
    $roots = New-Object System.Collections.Generic.List[string]
    foreach ($key in @(
        @{ Path = 'HKCU:\Software\Valve\Steam'; Name = 'SteamPath' },
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam'; Name = 'InstallPath' },
        @{ Path = 'HKLM:\SOFTWARE\Valve\Steam'; Name = 'InstallPath' })) {
        try {
            $value = (Get-ItemProperty -LiteralPath $key.Path -Name $key.Name -ErrorAction Stop).($key.Name)
            $n = Get-NormalizedPath $value
            if ($n -and (Test-Path -LiteralPath $n)) { $roots.Add($n) }
        } catch { }
    }
    foreach ($guess in @("${env:ProgramFiles(x86)}\Steam", "$env:ProgramFiles\Steam")) {
        if ($guess -and (Test-Path -LiteralPath $guess)) { $roots.Add((Get-NormalizedPath $guess)) }
    }
    return $roots | Select-Object -Unique
}

function Get-SteamLibraries {
    $libs = New-Object System.Collections.Generic.List[string]
    foreach ($root in Get-SteamRoots) {
        $libs.Add($root)
        foreach ($vdf in @((Join-Path $root 'steamapps\libraryfolders.vdf'), (Join-Path $root 'config\libraryfolders.vdf'))) {
            if (-not (Test-Path -LiteralPath $vdf)) { continue }
            try {
                $text = Get-Content -LiteralPath $vdf -Raw
                foreach ($m in [regex]::Matches($text, '"path"\s+"([^"]+)"')) {
                    $p = Get-NormalizedPath ($m.Groups[1].Value -replace '\\\\', '\')
                    if ($p) { $libs.Add($p) }
                }
                # Very old format: "1"  "D:\\SteamLibrary"
                foreach ($m in [regex]::Matches($text, '(?m)^\s*"\d+"\s+"([A-Za-z]:[^"]+)"')) {
                    $p = Get-NormalizedPath ($m.Groups[1].Value -replace '\\\\', '\')
                    if ($p) { $libs.Add($p) }
                }
            } catch { }
        }
    }
    return $libs | Select-Object -Unique
}

function Get-SteamInstalls {
    foreach ($lib in Get-SteamLibraries) {
        $installDir = 'Among Us'
        $manifest = Join-Path $lib "steamapps\appmanifest_$SteamAppId.acf"
        if (Test-Path -LiteralPath $manifest) {
            try {
                $m = [regex]::Match((Get-Content -LiteralPath $manifest -Raw), '"installdir"\s+"([^"]+)"')
                if ($m.Success) { $installDir = $m.Groups[1].Value }
            } catch { }
        }
        $p = Join-Path $lib "steamapps\common\$installDir"
        if (Test-AmongUsFolder $p) { [pscustomobject]@{ Path = (Get-NormalizedPath $p); Source = 'Steam' } }
    }
}

function Get-EpicInstalls {
    $dirs = @()
    if ($env:ProgramData) { $dirs += (Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests') }
    foreach ($dir in $dirs) {
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($item in Get-ChildItem -LiteralPath $dir -Filter '*.item' -ErrorAction SilentlyContinue) {
            try {
                $json = Get-Content -LiteralPath $item.FullName -Raw | ConvertFrom-Json
                if ($json.DisplayName -like 'Among Us*' -or $json.LaunchExecutable -like '*Among Us.exe') {
                    $p = Get-NormalizedPath $json.InstallLocation
                    if (Test-AmongUsFolder $p) { [pscustomobject]@{ Path = $p; Source = 'Epic Games' } }
                }
            } catch { }
        }
    }
}

function Get-RegistryInstalls {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')
    foreach ($k in $keys) {
        foreach ($entry in Get-ItemProperty -Path $k -ErrorAction SilentlyContinue) {
            try {
                if ($entry.DisplayName -like 'Among Us*' -and $entry.InstallLocation) {
                    $p = Get-NormalizedPath $entry.InstallLocation
                    if (Test-AmongUsFolder $p) { [pscustomobject]@{ Path = $p; Source = 'Registry' } }
                }
            } catch { }
        }
    }
}

function Get-RunningInstalls {
    foreach ($proc in Get-Process -Name 'Among Us' -ErrorAction SilentlyContinue) {
        try {
            if ($proc.Path) {
                $p = Get-NormalizedPath (Split-Path -Parent $proc.Path)
                if (Test-AmongUsFolder $p) { [pscustomobject]@{ Path = $p; Source = 'Running game' } }
            }
        } catch { }
    }
}

$ScanSkipNames = @('Windows', '$Recycle.Bin', 'System Volume Information', 'ProgramData', 'Users', 'Recovery',
    'PerfLogs', '$WinREAgent', 'Config.Msi', 'MSOCache', 'node_modules', '.git', 'AppData', 'BepInEx',
    'Among Us_Data', 'dotnet', 'WinSxS', 'Program Files', 'Program Files (x86)')

function Search-AmongUs([string]$Root, [int]$Depth, [System.Collections.Generic.List[string]]$Found) {
    if (Test-AmongUsFolder $Root) { $Found.Add($Root); return }
    if ($Depth -le 0) { return }
    $subs = $null
    try { $subs = [IO.Directory]::GetDirectories($Root) } catch { return }
    foreach ($s in $subs) {
        $name = [IO.Path]::GetFileName($s)
        if ($ScanSkipNames -contains $name) { continue }
        try { if ([IO.File]::GetAttributes($s) -band [IO.FileAttributes]::ReparsePoint) { continue } } catch { continue }
        Search-AmongUs $s ($Depth - 1) $Found
    }
}

function Get-ScannedInstalls {
    $found = New-Object System.Collections.Generic.List[string]
    $userRoots = @(
        [Environment]::GetFolderPath('Desktop'),
        [Environment]::GetFolderPath('MyDocuments'),
        (Join-Path $env:USERPROFILE 'Downloads'),
        (Join-Path $env:USERPROFILE 'Games'),
        $env:OneDrive) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique
    foreach ($r in $userRoots) { Search-AmongUs $r 3 $found }

    foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ } | Select-Object -Unique) {
        foreach ($sub in @('Among Us', 'Epic Games', 'Steam\steamapps\common', 'Innersloth')) {
            $r = Join-Path $pf $sub
            if (Test-Path -LiteralPath $r) { Search-AmongUs $r 2 $found }
        }
    }

    foreach ($drive in [IO.DriveInfo]::GetDrives()) {
        try {
            if ($drive.DriveType -ne 'Fixed' -or -not $drive.IsReady) { continue }
            Search-AmongUs $drive.RootDirectory.FullName 3 $found
        } catch { }
    }
    foreach ($p in $found) { [pscustomobject]@{ Path = (Get-NormalizedPath $p); Source = 'Found on disk' } }
}

function Get-BepInExInfo([string]$Game) {
    $bep = Join-Path $Game 'BepInEx'
    $core = Join-Path $bep 'core'
    $info = [pscustomobject]@{ State = 'None'; Version = '' }
    if (-not (Test-Path -LiteralPath $bep)) { return $info }
    $il2cpp = Join-Path $core 'BepInEx.Unity.IL2CPP.dll'
    $legacy = Join-Path $core 'BepInEx.IL2CPP.dll'
    $coreDll = Join-Path $core 'BepInEx.Core.dll'
    if (Test-Path -LiteralPath $il2cpp) {
        $info.State = 'IL2CPP6'
        try {
            $v = (Get-Item -LiteralPath $coreDll -ErrorAction Stop).VersionInfo.ProductVersion
            if ($v) { $info.Version = ($v -split '\+')[0] }
        } catch { }
    } elseif (Test-Path -LiteralPath $legacy) {
        $info.State = 'Legacy'
    } else {
        $info.State = 'Broken'
    }
    return $info
}

function Get-InstalledPerfectComms([string]$Game) {
    $dll = Join-Path $Game "BepInEx\plugins\$DllName"
    if (-not (Test-Path -LiteralPath $dll)) { return $null }
    try { return ((Get-Item -LiteralPath $dll).VersionInfo.ProductVersion -split '\+')[0] } catch { return '?' }
}

function Get-AllCandidates {
    $seen = @{}
    $list = New-Object System.Collections.Generic.List[object]
    $sources = @(
        { Get-RunningInstalls },
        { Get-SteamInstalls },
        { Get-EpicInstalls },
        { Get-RegistryInstalls },
        { Get-ScannedInstalls })
    foreach ($src in $sources) {
        foreach ($c in @(& $src)) {
            if (-not $c -or -not $c.Path) { continue }
            $key = $c.Path.ToLowerInvariant()
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            $list.Add($c)
        }
    }
    return $list
}

function Describe-Install($Candidate) {
    $bep = Get-BepInExInfo $Candidate.Path
    $pc = Get-InstalledPerfectComms $Candidate.Path
    $bepText = switch ($bep.State) {
        'IL2CPP6' { if ($bep.Version) { "BepInEx $($bep.Version)" } else { 'BepInEx 6' } }
        'Legacy'  { 'old BepInEx (incompatible)' }
        'Broken'  { 'incomplete BepInEx' }
        default   { 'no BepInEx' }
    }
    $pcText = if ($pc) { "Perfect Comms $pc" } else { 'Perfect Comms not installed' }
    $extra = ''
    if (Test-UnsupportedStoreBuild $Candidate.Path) { $extra = ' - Microsoft Store/Xbox build, NOT supported' }
    elseif ((Get-PeArchitecture (Join-Path $Candidate.Path 'GameAssembly.dll')) -eq 'x86') { $extra = ' - 32-bit game, NOT supported' }
    return "$($Candidate.Path)`n         [$($Candidate.Source)] $bepText, $pcText$extra"
}

# ---------------------------------------------------------------------------------------------
# Selection
# ---------------------------------------------------------------------------------------------
function Read-ManualPath {
    while ($true) {
        $answer = Read-Host '    Paste the folder that contains "Among Us.exe" (or leave empty to cancel)'
        if ([string]::IsNullOrWhiteSpace($answer)) { return $null }
        $p = Get-NormalizedPath $answer
        if (Test-AmongUsFolder $p) { return [pscustomobject]@{ Path = $p; Source = 'Manual' } }
        Write-Warn "No 'Among Us.exe' in: $p"
    }
}

function Select-Targets {
    if ($GamePath) {
        $targets = New-Object System.Collections.Generic.List[object]
        foreach ($raw in ($GamePath | ForEach-Object { $_ -split '\|' })) {
            if ([string]::IsNullOrWhiteSpace($raw)) { continue }
            $p = Get-NormalizedPath $raw
            if (Test-AmongUsFolder $p) { $targets.Add([pscustomobject]@{ Path = $p; Source = 'Command line' }) }
            else { Write-Err "No 'Among Us.exe' in: $p" }
        }
        return $targets
    }

    Write-Step 'Looking for Among Us installations (this can take a few seconds)'
    $candidates = @(Get-AllCandidates)

    if ($candidates.Count -eq 0) {
        Write-Warn 'No Among Us installation was found automatically.'
        if ($Yes) { Write-Err 'Run again with -GamePath "<folder containing Among Us.exe>".'; return @() }
        $manual = Read-ManualPath
        if ($manual) { return @($manual) } else { return @() }
    }

    for ($i = 0; $i -lt $candidates.Count; $i++) {
        Write-Host ("    {0,2}) {1}" -f ($i + 1), (Describe-Install $candidates[$i]))
    }
    $supported = @($candidates | Where-Object { -not (Test-UnsupportedStoreBuild $_.Path) })

    if ($All) { return $supported }
    if ($candidates.Count -eq 1) {
        if (Confirm-Action "Install Perfect Comms into this installation?") { return $candidates }
        if ($Yes) { return @() }
        $manual = Read-ManualPath
        if ($manual) { return @($manual) } else { return @() }
    }
    if ($Yes) {
        Write-Err 'Several installations were found. Re-run with -All or -GamePath "<folder>".'
        return @()
    }

    while ($true) {
        Write-Host ''
        $answer = Read-Host '    Choose: number(s) like 1 or 1,3 - A = all - P = paste another path - Q = quit'
        if ([string]::IsNullOrWhiteSpace($answer)) { continue }
        $answer = $answer.Trim()
        if ($answer -match '^(?i)q$') { return @() }
        if ($answer -match '^(?i)a$') { return $supported }
        if ($answer -match '^(?i)p$') { $m = Read-ManualPath; if ($m) { return @($m) } else { continue } }
        $picked = New-Object System.Collections.Generic.List[object]
        $valid = $true
        foreach ($part in ($answer -split '[,; ]+' | Where-Object { $_ })) {
            $n = 0
            if ([int]::TryParse($part, [ref]$n) -and $n -ge 1 -and $n -le $candidates.Count) {
                if (-not $picked.Contains($candidates[$n - 1])) { $picked.Add($candidates[$n - 1]) }
            } else { $valid = $false }
        }
        if ($valid -and $picked.Count -gt 0) { return $picked }
        Write-Warn 'Invalid choice.'
    }
}

# ---------------------------------------------------------------------------------------------
# Downloads
# ---------------------------------------------------------------------------------------------
function Save-Url([string]$Url, [string]$OutFile) {
    $attempt = 0
    while ($true) {
        $attempt++
        try {
            Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -Headers @{ 'User-Agent' = $UserAgent } -TimeoutSec 300
            return
        } catch {
            if ($attempt -ge 3) { throw }
            Write-Warn "Download failed ($($_.Exception.Message)); retrying..."
            Start-Sleep -Seconds (2 * $attempt)
        }
    }
}

# .NET instead of Get-FileHash/Expand-Archive: those come from modules that fail to load when
# Windows PowerShell inherits a PowerShell 7 PSModulePath.
function Get-Sha256([string]$File) {
    $sha = [Security.Cryptography.SHA256]::Create()
    $fs = [IO.File]::OpenRead($File)
    try { return ([BitConverter]::ToString($sha.ComputeHash($fs)) -replace '-', '').ToLowerInvariant() }
    finally { $fs.Dispose(); $sha.Dispose() }
}

function Expand-Zip([string]$Zip, [string]$Destination) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $Destination)
}

function Get-LatestReleaseInfo {
    Write-Step 'Checking the latest Perfect Comms release'
    $tag = 'latest'
    $url = $LatestDllFallback
    $digest = $null
    try {
        $release = Invoke-RestMethod -Uri $LatestReleaseApi -UseBasicParsing -TimeoutSec 30 -Headers @{
            'User-Agent' = $UserAgent; 'Accept' = 'application/vnd.github+json' }
        $asset = $release.assets | Where-Object { $_.name -eq $DllName } | Select-Object -First 1
        if (-not $asset) { throw "The latest release ($($release.tag_name)) has no $DllName asset." }
        $tag = $release.tag_name
        $url = $asset.browser_download_url
        if ($asset.PSObject.Properties['digest'] -and $asset.digest -match '^sha256:([0-9a-fA-F]{64})$') {
            $digest = $Matches[1].ToLowerInvariant()
        }
    } catch {
        Write-Warn "Could not read release information from GitHub ($($_.Exception.Message))."
        Write-Warn 'Falling back to the direct latest-release download link.'
    }

    Write-Info "Latest release: $tag"
    return [pscustomobject]@{ Tag = $tag; Url = $url; Digest = $digest; Path = $null; Version = $null; Sha256 = $digest }
}

# Downloads the release DLL once (lazily, so up-to-date installs skip the download).
function Get-ReleaseFile($Release) {
    if ($Release.Path) { return }
    Write-Info "Downloading $DllName ($($Release.Tag))..."
    $out = Join-Path $WorkDir $DllName
    Save-Url $Release.Url $out

    $actual = Get-Sha256 $out
    if ($Release.Digest) {
        if ($actual -ne $Release.Digest) { throw "SHA-256 mismatch for $DllName (expected $($Release.Digest), got $actual). Download aborted." }
        Write-Ok 'Download verified (SHA-256 matches the GitHub release).'
    }
    $vi = (Get-Item -LiteralPath $out).VersionInfo
    if ($vi.ProductName -ne $ProductName) {
        throw "The downloaded file does not look like $DllName (product '$($vi.ProductName)')."
    }
    $Release.Version = ($vi.ProductVersion -split '\+')[0]
    $Release.Sha256 = $actual
    $Release.Path = $out
    Write-Ok "Downloaded Perfect Comms $($Release.Version)"
}

$script:BepInExZip = $null
function Get-BepInExZip {
    if ($script:BepInExZip) { return $script:BepInExZip }
    Write-Info "Downloading BepInEx $BepInExVersion (Unity IL2CPP, win-x64)..."
    $zip = Join-Path $WorkDir 'BepInEx.zip'
    Save-Url $BepInExUrl $zip
    $actual = Get-Sha256 $zip
    if ($actual -ne $BepInExSha256) { throw "SHA-256 mismatch for BepInEx (expected $BepInExSha256, got $actual)." }
    Write-Ok 'BepInEx download verified.'
    $script:BepInExZip = $zip
    return $zip
}

# ---------------------------------------------------------------------------------------------
# Installation
# ---------------------------------------------------------------------------------------------
# Only a game running from one of the target folders (or from an unknown location) blocks the
# install; a different copy of Among Us may keep running.
function Get-BlockingGameProcesses($Targets) {
    $blocking = @()
    foreach ($proc in @(Get-Process -Name 'Among Us' -ErrorAction SilentlyContinue)) {
        $dir = $null
        try { if ($proc.Path) { $dir = Get-NormalizedPath (Split-Path -Parent $proc.Path) } } catch { }
        if (-not $dir) { $blocking += $proc; continue }
        foreach ($t in $Targets) {
            if ($dir -ieq $t.Path) { $blocking += $proc; break }
        }
    }
    return $blocking
}

function Wait-GameClosed($Targets) {
    while ($true) {
        $running = @(Get-BlockingGameProcesses $Targets)
        if ($running.Count -eq 0) { return $true }
        Write-Warn 'Among Us is running from the folder being installed into. Close the game to continue.'
        if ($Yes) {
            Write-Info 'Waiting up to 60 seconds for the game to close...'
            for ($i = 0; $i -lt 60; $i++) {
                Start-Sleep -Seconds 1
                if (@(Get-BlockingGameProcesses $Targets).Count -eq 0) { return $true }
            }
            return $false
        }
        $answer = Read-Host '    Press Enter once the game is closed (or type Q to cancel)'
        if ($answer -match '^(?i)q') { return $false }
    }
}

function Install-BepInEx([string]$Game) {
    $zip = Get-BepInExZip
    $extract = Join-Path $WorkDir 'bepinex-extract'
    if (-not (Test-Path -LiteralPath $extract)) { Expand-Zip $zip $extract }
    Get-ChildItem -LiteralPath $extract -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $Game -Recurse -Force
    }
    Write-Ok "Installed BepInEx $BepInExVersion"
}

function Move-ToBackup([string]$Game, [string]$File, [string]$Label) {
    $backupDir = Join-Path $Game 'BepInEx\PerfectComms-backup'
    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dest = Join-Path $backupDir ("{0}-{1}-{2}" -f $stamp, $Label, [IO.Path]::GetFileName($File))
    Move-Item -LiteralPath $File -Destination $dest -Force
    return $dest
}

function Install-Into($Target, $Release) {
    $game = $Target.Path
    Write-Step "Installing into $game"

    if (Test-UnsupportedStoreBuild $game) {
        Write-Err 'This is the Microsoft Store / Xbox version of Among Us. Perfect Comms needs the Steam or Epic Games version.'
        return 'failed'
    }
    $arch = Get-PeArchitecture (Join-Path $game 'GameAssembly.dll')
    if ($arch -eq 'x86') {
        Write-Err 'This is a 32-bit (x86) game build. Perfect Comms only supports the 64-bit game. Update Among Us and try again.'
        return 'failed'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $game 'GameAssembly.dll'))) {
        Write-Err 'GameAssembly.dll is missing; this does not look like a complete Among Us installation.'
        return 'failed'
    }

    if (-not (Test-DirectoryWritable $game)) { return 'needs-admin' }

    # --- BepInEx ---------------------------------------------------------------------------------
    $bep = Get-BepInExInfo $game
    $freshBepInEx = $false
    switch ($bep.State) {
        'IL2CPP6' {
            $v = if ($bep.Version) { $bep.Version } else { 'version unknown' }
            Write-Ok "BepInEx already installed ($v) - keeping it."
        }
        'Legacy' {
            Write-Warn 'This installation uses an old BepInEx build (BepInEx.IL2CPP.dll) that Perfect Comms cannot run on.'
            Write-Warn 'Update your modpack, or delete its BepInEx folder and run this installer again.'
            if (-not (Confirm-Action 'Install the DLL anyway?' $false)) { return 'skipped' }
        }
        'Broken' {
            Write-Warn 'A BepInEx folder exists but BepInEx\core is incomplete.'
            if ($SkipBepInEx) { Write-Warn 'Skipping (-SkipBepInEx).'; return 'skipped' }
            if (Confirm-Action "Repair it by installing BepInEx $BepInExVersion? (existing plugins and configs are kept)") {
                Install-BepInEx $game; $freshBepInEx = $true
            } elseif (-not (Confirm-Action 'Install the DLL anyway?' $false)) { return 'skipped' }
        }
        default {
            Write-Info 'BepInEx (the mod loader) is not installed here. It is required.'
            if ($SkipBepInEx) { Write-Warn 'Skipping (-SkipBepInEx).'; return 'skipped' }
            if (-not (Confirm-Action "Install BepInEx $BepInExVersion now?")) { return 'skipped' }
            Install-BepInEx $game
            $freshBepInEx = $true
        }
    }

    # --- Perfect Comms -------------------------------------------------------------------------
    $plugins = Join-Path $game 'BepInEx\plugins'
    New-Item -ItemType Directory -Path $plugins -Force | Out-Null
    $dest = Join-Path $plugins $DllName

    # Duplicate copies (other names / subfolders) would make BepInEx load the plugin twice.
    $duplicates = @(Get-ChildItem -LiteralPath $plugins -Filter '*.dll' -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
        $_.FullName -ne $dest -and (
            $_.Name -like 'PerfectComms*.dll' -or
            ($(try { $_.VersionInfo.ProductName } catch { '' }) -eq $ProductName))
    })
    foreach ($d in $duplicates) {
        $moved = Move-ToBackup $game $d.FullName 'duplicate'
        Write-Warn "Moved duplicate copy out of plugins: $($d.FullName) -> $moved"
    }

    if (Test-Path -LiteralPath $dest) {
        $current = Get-InstalledPerfectComms $game
        if (-not $Force -and $Release.Sha256 -and (Get-Sha256 $dest) -eq $Release.Sha256) {
            Write-Ok "Perfect Comms $current is already the latest version."
            return 'up-to-date'
        }
        Get-ReleaseFile $Release
        if (-not $Force -and (Get-Sha256 $dest) -eq $Release.Sha256) {
            Write-Ok "Perfect Comms $current is already the latest version."
            return 'up-to-date'
        }
        $moved = Move-ToBackup $game $dest ("v" + $current)
        Write-Info "Previous version $current backed up to $moved"
    }

    Get-ReleaseFile $Release
    Copy-Item -LiteralPath $Release.Path -Destination $dest -Force
    try { Unblock-File -LiteralPath $dest -ErrorAction SilentlyContinue } catch { }
    if ((Get-Sha256 $dest) -ne $Release.Sha256) { throw "Copy verification failed for $dest" }
    Write-Ok "Perfect Comms $($Release.Version) installed: $dest"
    if ($freshBepInEx) {
        Write-Info 'First launch with BepInEx takes 1-3 minutes while it prepares the game (needs internet). This is normal.'
    }
    return 'installed'
}

function Start-ElevatedRetry([string[]]$Paths) {
    $scriptFile = $SelfPath
    if (-not $scriptFile) {
        $scriptFile = Join-Path ([IO.Path]::GetTempPath()) 'Install-PerfectComms.ps1'
        if ($SelfText -and $SelfText.Length -gt 1000) {
            Set-Content -LiteralPath $scriptFile -Value $SelfText -Encoding UTF8
        } else {
            Save-Url $SelfRawUrl $scriptFile
        }
    }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$scriptFile`"",
        '-GamePath', ('"' + ($Paths -join '|') + '"'), '-PauseAtEnd')
    if ($Yes)         { $argList += '-Yes' }
    if ($Force)       { $argList += '-Force' }
    if ($SkipBepInEx) { $argList += '-SkipBepInEx' }
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs | Out-Null
}

# ---------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------
function Invoke-Installer {
    if ($PSVersionTable.PSVersion.Major -lt 5) {
        Write-Err 'PowerShell 5 or newer is required (included with Windows 10 and 11).'
        return 1
    }

    $targets = @(Select-Targets)
    if ($targets.Count -eq 0) {
        Write-Warn 'Nothing to install.'
        return 1
    }

    if (-not (Wait-GameClosed $targets)) { Write-Err 'Installation cancelled: Among Us is still running.'; return 1 }

    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
    $release = Get-LatestReleaseInfo

    $results = @()
    $needsAdmin = New-Object System.Collections.Generic.List[string]
    foreach ($t in $targets) {
        try {
            $r = Install-Into $t $release
        } catch {
            Write-Err $_.Exception.Message
            $r = 'failed'
        }
        if ($r -eq 'needs-admin') {
            Write-Warn "No write permission for $($t.Path)."
            $needsAdmin.Add($t.Path)
        }
        $results += [pscustomobject]@{ Path = $t.Path; Result = $r }
    }

    if ($needsAdmin.Count -gt 0) {
        if (Test-IsAdministrator) {
            Write-Err 'Writing failed even with administrator rights. Check that the folder is not read-only or blocked by antivirus.'
        } elseif (Confirm-Action 'Administrator rights are needed for the folder(s) above. Retry as administrator?') {
            Start-ElevatedRetry $needsAdmin.ToArray()
            Write-Info 'An administrator window was opened to finish the installation.'
            foreach ($r in $results) { if ($r.Result -eq 'needs-admin') { $r.Result = 'continued as admin' } }
        }
    }

    Write-Step 'Summary'
    foreach ($r in $results) {
        $color = switch ($r.Result) { 'installed' { 'Green' } 'up-to-date' { 'Green' } 'continued as admin' { 'Cyan' } default { 'Yellow' } }
        Write-Host ("    {0,-20} {1}" -f $r.Result, $r.Path) -ForegroundColor $color
    }
    if (@($results | Where-Object { $_.Result -eq 'installed' }).Count -gt 0) {
        Write-Host ''
        Write-Info 'Launch Among Us: the Perfect Comms first-time setup opens automatically.'
        Write-Info 'Voice settings: F10 in game. Help: https://artriy.github.io/Perfect-Comms/troubleshooting'
    }
    if (@($results | Where-Object { $_.Result -in @('failed', 'needs-admin', 'skipped') }).Count -gt 0) { return 1 }
    return 0
}

Write-Host ''
Write-Host '  Perfect Comms installer' -ForegroundColor Magenta
Write-Host "  https://github.com/$Repo" -ForegroundColor DarkGray

$exitCode = 1
try {
    $exitCode = Invoke-Installer
} catch {
    Write-Err $_.Exception.Message
    $exitCode = 1
} finally {
    if (Test-Path -LiteralPath $WorkDir) {
        Remove-Item -LiteralPath $WorkDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($PauseAtEnd) {
    Write-Host ''
    Read-Host 'Press Enter to close' | Out-Null
}

# 'exit' would close an interactive PowerShell window when the script runs as a scriptblock
# (the irm one-liner), so only use it when running from a file.
if ($SelfPath) { exit $exitCode } else { $global:LASTEXITCODE = $exitCode }

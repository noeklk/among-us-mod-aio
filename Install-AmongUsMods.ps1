<#
.SYNOPSIS
    All-in-one installer for Among Us mods on Windows (Perfect Comms, Town of Us: Mira, ...).

.DESCRIPTION
    Finds Among Us automatically (Steam libraries, Epic Games, installed programs, the running game,
    and modded copies on the Desktop/Documents/Downloads or near the root of any fixed drive), then
    installs or updates the mods you pick from the catalog below. Every download is checked
    against the SHA-256 digest that GitHub publishes for the release asset.

    Two kinds of mods:
    - Plugin: one BepInEx plugin DLL added to an installation (e.g. Perfect Comms). If BepInEx is
      missing it offers to install BepInEx 6 Unity IL2CPP be.735 (pinned + SHA-256 verified).
      Existing BepInEx installs (from modpacks) are always kept.
    - Pack: a complete modpack (e.g. Town of Us: Mira). Following the pack's official guide, it
      is installed into a separate copy of the game (e.g. "Among Us - TOU Mira") so the normal
      game stays vanilla. Re-running updates the pack, keeps your configs, and refreshes the
      copy's game files after a Steam/Epic game update. Plugins you pick are added to the copy.

    Double-click Install-AmongUsMods.cmd, or run in PowerShell:
        & ([scriptblock]::Create((irm https://raw.githubusercontent.com/noeklk/among-us-mod-aio/main/Install-AmongUsMods.ps1)))

    By default it runs without asking anything: it installs/updates Town of Us: Mira + Perfect
    Comms, picks the Steam (then Epic) game to copy, updates existing copies and refreshes the
    desktop shortcut. Questions get their default answer. Use -Interactive to choose yourself.

.PARAMETER Mods
    Mods to install, by id: PerfectComms, TouMira (comma-separated or repeated). Default: both.
.PARAMETER Interactive
    Show the mod menu and ask before each step instead of using the defaults.
.PARAMETER GamePath
    Among Us folders (or paths to "Among Us.exe") to use instead of searching. For a pack, this is
    either an existing pack copy to update or the game to copy from.
.PARAMETER CopyPath
    Pack only: folder to create the modded copy in (default: next to the Steam game, or
    %USERPROFILE%\Games for other stores).
.PARAMETER All
    Plugins: install into every detected installation. Packs: update every existing copy.
.PARAMETER Yes
    Answer yes to every question, even those whose default is no (for scripts).
.PARAMETER Force
    Reinstall even when already up to date.
.PARAMETER SkipBepInEx
    Never install BepInEx for plugins; skip installations that do not have it.
.PARAMETER NoShortcut
    Do not create or refresh the desktop shortcut of a pack copy.
.PARAMETER SkipProfileCheck
    Install even if the normal game has never been started (no Among Us profile on this PC yet).
.PARAMETER NoFirstLaunch
    Do not start a new pack copy once after installing it. By default the installer does the
    first launch itself (BepInEx setup, 1-3 minutes) and closes the game, because the game's
    Steam login often fails on that very first launch.
.PARAMETER PauseAtEnd
    Wait for Enter before exiting (used by the .cmd launcher so the window stays open).
#>
[CmdletBinding()]
param(
    [string[]]$Mods,
    [string[]]$GamePath,
    [string]$CopyPath,
    [switch]$All,
    [switch]$Interactive,
    [switch]$Yes,
    [switch]$Force,
    [switch]$SkipBepInEx,
    [switch]$NoShortcut,
    [switch]$SkipProfileCheck,
    [switch]$NoFirstLaunch,
    [switch]$PauseAtEnd
)

# NOTE: keep this file ASCII-only. Windows PowerShell 5.1 reads BOM-less scripts as ANSI.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # Invoke-WebRequest is extremely slow with a progress bar on 5.1
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

# ---------------------------------------------------------------------------------------------
# Mod catalog. To add a mod, add an entry here.
#   Default = $true: installed when no -Mods is given (no menu without -Interactive).
#   Plugin: Repo + Asset (exact .dll asset name) + ProductName (DLL product, used to find copies).
#   Pack:   Repo + AssetPattern (x64 zip laid out like the game folder) + MarkerDll (plugin that
#           identifies an installed copy) + FolderName (name of the game copy).
# ---------------------------------------------------------------------------------------------
$Catalog = @(
    [pscustomobject]@{
        Id = 'PerfectComms'; Kind = 'Plugin'; Name = 'Perfect Comms'; Default = $true
        Summary = 'proximity voice chat (adds to any install, works with packs)'
        Repo = 'artriy/Perfect-Comms'; Asset = 'PerfectComms.dll'; ProductName = 'Perfect Comms'
        Help = 'https://artriy.github.io/Perfect-Comms/troubleshooting'
        Notes = 'Perfect Comms: the first-time setup opens automatically; voice settings are on F10.'
    },
    [pscustomobject]@{
        Id = 'TouMira'; Kind = 'Pack'; Name = 'Town of Us: Mira'; Default = $true
        Summary = 'roles modpack (creates a separate "Among Us - TOU Mira" copy)'
        Repo = 'AU-Avengers/TOU-Mira'; AssetPattern = 'TouMira*x64*.zip'; MarkerDll = 'TownOfUsMira.dll'
        FolderName = 'Among Us - TOU Mira'
        # TOU 1.7.9-beta2 shipped a 9-byte "Not Found" page instead of this patcher (wrong version
        # variable in their build workflow). Without it the GC frees objects the game still uses,
        # e.g. the Steam manager ("no connection to Steam servers").
        RequiredFiles = @(
            [pscustomobject]@{ Path = 'BepInEx\patchers\Il2CppInteropGcFix.dll'; Repo = 'AU-Avengers/Il2CppInteropGcFix'; Asset = 'Il2CppInteropGcFix.dll' }
        )
        Help ='https://au-avengers.github.io/docs.toum.gg/docs/install/intro'
        Notes = 'Town of Us: Mira: launch it from its own folder or the desktop shortcut; the TOU Mira logo shows in the top-left when it works.'
    }
)

# ---------------------------------------------------------------------------------------------
# Constants
# ---------------------------------------------------------------------------------------------
$InstallerRepo      = 'noeklk/among-us-mod-aio'
$SelfRawUrl         = "https://raw.githubusercontent.com/$InstallerRepo/main/Install-AmongUsMods.ps1"
$UserAgent          = 'AmongUs-Mod-AIO-Installer'
$SteamAppId         = '945360'

# Plugins without their own BepInEx get the build Perfect Comms is compiled against.
$BepInExVersion     = '6.0.0-be.735'
$BepInExUrl         = 'https://builds.bepinex.dev/projects/bepinex_be/735/BepInEx-Unity.IL2CPP-win-x64-6.0.0-be.735%2B5fef357.zip'
$BepInExSha256      = 'badef8112853a00939a0df6ca143bc0a4e3dc02bd4d21b873302731bfa0e4df4'

# Epic games refuse to start from a copied folder without this launcher-auth helper (per the TOU guide).
$EpicStarterRepo    = 'whichtwix/EpicGamesStarter'
$EpicStarterAsset   = 'EpicGamesStarter.exe.zip'
$EpicStarterExe     = 'EpicGamesStarter.exe'

# Mod/loader content that must never be copied from the original game into a pack copy.
$ModDirectoryNames  = @('BepInEx', 'dotnet', 'cache', 'CorsacCosmetics', 'TOHE-DATA', '.thunderstoremm', 'mono', 'PerfectComms-backup')
$ModFileNames       = @('winhttp.dll', 'version.dll', 'doorstop_config.ini', '.doorstop_version', 'changelog.txt', $EpicStarterExe)

$SelfText = $null
try { $SelfText = $MyInvocation.MyCommand.ScriptBlock.ToString() } catch { }
$SelfPath = $PSCommandPath

$WorkDir = Join-Path ([IO.Path]::GetTempPath()) ('AmongUsMods-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$script:Results = New-Object System.Collections.Generic.List[object]
$script:Candidates = $null

# ---------------------------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------------------------
function Write-Step([string]$Message) { Write-Host ''; Write-Host "==> $Message" -ForegroundColor Cyan }
function Write-Info([string]$Message) { Write-Host "    $Message" }
function Write-Ok([string]$Message)   { Write-Host "    [OK] $Message" -ForegroundColor Green }
function Write-Warn([string]$Message) { Write-Host "    [!] $Message" -ForegroundColor Yellow }
function Write-Err([string]$Message)  { Write-Host "    [X] $Message" -ForegroundColor Red }

# Without -Interactive nothing is asked: every question takes its default answer.
$script:NoPrompt = [bool]($Yes -or -not $Interactive)

function Confirm-Action([string]$Question, [bool]$Default = $true) {
    if ($Yes) { return $true }
    if (-not $Interactive) { return $Default }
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

function Add-Result([string]$Target, [string]$Item, [string]$Result) {
    $script:Results.Add([pscustomobject]@{ Target = $Target; Item = $Item; Result = $Result })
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

function Get-GamePlatform([string]$Path) {
    if (Test-Path -LiteralPath (Join-Path $Path '.egstore')) { return 'Epic' }
    if ($Path -match '(?i)\\steamapps\\common\\' -or (Test-Path -LiteralPath (Join-Path $Path 'steam_appid.txt'))) { return 'Steam' }
    if (Test-Path -LiteralPath (Join-Path $Path 'Among Us_Data\Plugins\x86_64\steam_api64.dll')) { return 'Steam' }
    return 'Other'
}

function Test-DirectoryWritable([string]$Dir) {
    try {
        if (-not (Test-Path -LiteralPath $Dir)) { New-Item -ItemType Directory -Path $Dir -Force | Out-Null }
        $probe = Join-Path $Dir ('.aio-write-test-' + [Guid]::NewGuid().ToString('N'))
        [IO.File]::WriteAllText($probe, 'x')
        Remove-Item -LiteralPath $probe -Force
        return $true
    } catch { return $false }
}

function Test-IsAdministrator {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-CleanVersion([string]$Version) {
    if (-not $Version) { return '' }
    return (($Version -split '\+')[0]).Trim().TrimStart('v', 'V')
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
    if (-not $env:ProgramData) { return }
    $dir = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    if (-not (Test-Path -LiteralPath $dir)) { return }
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

function Get-AllCandidates {
    if ($script:Candidates) { return $script:Candidates }
    Write-Step 'Looking for Among Us installations (this can take a few seconds)'
    $seen = @{}
    $list = New-Object System.Collections.Generic.List[object]
    $sources = @({ Get-RunningInstalls }, { Get-SteamInstalls }, { Get-EpicInstalls }, { Get-RegistryInstalls }, { Get-ScannedInstalls })
    foreach ($src in $sources) {
        foreach ($c in @(& $src)) {
            if (-not $c -or -not $c.Path) { continue }
            $key = $c.Path.ToLowerInvariant()
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            $list.Add($c)
        }
    }
    $script:Candidates = $list
    return $list
}

function Get-BepInExInfo([string]$Game) {
    $bep = Join-Path $Game 'BepInEx'
    $core = Join-Path $bep 'core'
    $info = [pscustomobject]@{ State = 'None'; Version = '' }
    if (-not (Test-Path -LiteralPath $bep)) { return $info }
    if (Test-Path -LiteralPath (Join-Path $core 'BepInEx.Unity.IL2CPP.dll')) {
        $info.State = 'IL2CPP6'
        try {
            $v = (Get-Item -LiteralPath (Join-Path $core 'BepInEx.Core.dll') -ErrorAction Stop).VersionInfo.ProductVersion
            if ($v) { $info.Version = Get-CleanVersion $v }
        } catch { }
    } elseif (Test-Path -LiteralPath (Join-Path $core 'BepInEx.IL2CPP.dll')) {
        $info.State = 'Legacy'
    } else {
        $info.State = 'Broken'
    }
    return $info
}

function Get-DllVersion([string]$File) {
    if (-not (Test-Path -LiteralPath $File)) { return $null }
    try { return Get-CleanVersion (Get-Item -LiteralPath $File).VersionInfo.ProductVersion } catch { return '?' }
}

function Get-PluginVersion([string]$Game, $Mod) { return Get-DllVersion (Join-Path $Game "BepInEx\plugins\$($Mod.Asset)") }

function Get-InstalledPack([string]$Game) {
    foreach ($m in $Catalog | Where-Object { $_.Kind -eq 'Pack' }) {
        $marker = Join-Path $Game "BepInEx\plugins\$($m.MarkerDll)"
        if (Test-Path -LiteralPath $marker) { return [pscustomobject]@{ Mod = $m; Version = (Get-DllVersion $marker) } }
    }
    return $null
}

function Describe-Install($Candidate) {
    $parts = New-Object System.Collections.Generic.List[string]
    $pack = Get-InstalledPack $Candidate.Path
    if ($pack) { $parts.Add("$($pack.Mod.Name) $($pack.Version)") }
    $bep = Get-BepInExInfo $Candidate.Path
    switch ($bep.State) {
        'IL2CPP6' { $parts.Add($(if ($bep.Version) { "BepInEx $($bep.Version)" } else { 'BepInEx 6' })) }
        'Legacy'  { $parts.Add('old BepInEx (incompatible)') }
        'Broken'  { $parts.Add('incomplete BepInEx') }
        default   { $parts.Add('vanilla (no BepInEx)') }
    }
    foreach ($m in $Catalog | Where-Object { $_.Kind -eq 'Plugin' }) {
        $v = Get-PluginVersion $Candidate.Path $m
        if ($v) { $parts.Add("$($m.Name) $v") }
    }
    if (Test-UnsupportedStoreBuild $Candidate.Path) { $parts.Add('Microsoft Store/Xbox build, NOT supported') }
    elseif ((Get-PeArchitecture (Join-Path $Candidate.Path 'GameAssembly.dll')) -eq 'x86') { $parts.Add('32-bit game, NOT supported') }
    return "$($Candidate.Path)`n         [$($Candidate.Source)] $($parts -join ', ')"
}

function Test-SupportedGame([string]$Game) {
    return (-not (Test-UnsupportedStoreBuild $Game)) -and
        ((Get-PeArchitecture (Join-Path $Game 'GameAssembly.dll')) -eq 'x64')
}

# ---------------------------------------------------------------------------------------------
# Selection
# ---------------------------------------------------------------------------------------------
function Read-ManualPath([string]$Prompt = 'Paste the folder that contains "Among Us.exe" (or leave empty to cancel)') {
    while ($true) {
        $answer = Read-Host "    $Prompt"
        if ([string]::IsNullOrWhiteSpace($answer)) { return $null }
        $p = Get-NormalizedPath $answer
        if (Test-AmongUsFolder $p) { return [pscustomobject]@{ Path = $p; Source = 'Manual' } }
        Write-Warn "No 'Among Us.exe' in: $p"
    }
}

function Get-CommandLineTargets {
    $targets = New-Object System.Collections.Generic.List[object]
    foreach ($raw in ($GamePath | ForEach-Object { $_ -split '\|' })) {
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        $p = Get-NormalizedPath $raw
        if (Test-AmongUsFolder $p) { $targets.Add([pscustomobject]@{ Path = $p; Source = 'Command line' }) }
        else { Write-Err "No 'Among Us.exe' in: $p" }
    }
    return $targets
}

# Generic numbered menu. Returns the chosen items (array), or $null for quit.
function Read-Choice($Items, [string]$Prompt, [bool]$AllowMany, [bool]$AllowPaste) {
    while ($true) {
        Write-Host ''
        $answer = Read-Host "    $Prompt"
        if ([string]::IsNullOrWhiteSpace($answer)) { continue }
        $answer = $answer.Trim()
        if ($answer -match '^(?i)q$') { return $null }
        if ($AllowMany -and $answer -match '^(?i)a$') { return @($Items) }
        if ($AllowPaste -and $answer -match '^(?i)p$') {
            $m = Read-ManualPath
            if ($m) { return @($m) } else { continue }
        }
        $picked = New-Object System.Collections.Generic.List[object]
        $valid = $true
        foreach ($part in ($answer -split '[,; ]+' | Where-Object { $_ })) {
            $n = 0
            if ([int]::TryParse($part, [ref]$n) -and $n -ge 1 -and $n -le @($Items).Count) {
                $item = @($Items)[$n - 1]
                if (-not $picked.Contains($item)) { $picked.Add($item) }
            } else { $valid = $false }
        }
        if ($valid -and $picked.Count -gt 0 -and ($AllowMany -or $picked.Count -eq 1)) { return $picked.ToArray() }
        Write-Warn 'Invalid choice.'
    }
}

function Select-Mods {
    if ($Mods) {
        $ids = @($Mods | ForEach-Object { $_ -split '[,;| ]+' } | Where-Object { $_ })
        $chosen = @()
        foreach ($id in $ids) {
            $m = $Catalog | Where-Object { $_.Id -ieq $id } | Select-Object -First 1
            if (-not $m) { throw "Unknown mod '$id'. Available: $(($Catalog | ForEach-Object { $_.Id }) -join ', ')" }
            if ($chosen -notcontains $m) { $chosen += $m }
        }
        return $chosen
    }
    if ($script:NoPrompt) { return @($Catalog | Where-Object { $_.Default }) }

    Write-Step 'What do you want to install?'
    for ($i = 0; $i -lt $Catalog.Count; $i++) {
        Write-Host ("    {0,2}) {1} - {2}" -f ($i + 1), $Catalog[$i].Name, $Catalog[$i].Summary)
    }
    while ($true) {
        $picked = Read-Choice $Catalog 'Choose number(s), e.g. 1 or 1,2 - Q = quit' $true $false
        if ($null -eq $picked) { return @() }
        if (@($picked | Where-Object { $_.Kind -eq 'Pack' }).Count -gt 1) {
            Write-Warn 'Modpacks cannot be combined; pick only one pack.'
            continue
        }
        return @($picked)
    }
}

function Select-PluginTargets {
    if ($GamePath) { return @(Get-CommandLineTargets) }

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
    $supported = @($candidates | Where-Object { Test-SupportedGame $_.Path })

    if ($All) { return $supported }
    if ($candidates.Count -eq 1) {
        if (Confirm-Action 'Install into this installation?') { return $candidates }
        if ($Yes) { return @() }
        $manual = Read-ManualPath
        if ($manual) { return @($manual) } else { return @() }
    }
    if ($script:NoPrompt) {
        Write-Err 'Several installations were found. Re-run with -All, -GamePath "<folder>" or -Interactive.'
        return @()
    }
    $picked = Read-Choice $candidates 'Choose: number(s) like 1 or 1,3 - A = all - P = paste another path - Q = quit' $true $true
    if ($null -eq $picked) { return @() }
    return @($picked)
}

# ---------------------------------------------------------------------------------------------
# Downloads
# ---------------------------------------------------------------------------------------------
function Save-Url([string]$Url, [string]$OutFile) {
    $attempt = 0
    while ($true) {
        $attempt++
        try {
            Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -Headers @{ 'User-Agent' = $UserAgent } -TimeoutSec 600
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

# Latest GitHub release asset (exact name or wildcard). Returns Tag/Url/Digest/Name.
function Get-LatestAsset([string]$Repo, [string]$NamePattern) {
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -UseBasicParsing -TimeoutSec 30 -Headers @{
        'User-Agent' = $UserAgent; 'Accept' = 'application/vnd.github+json' }
    $asset = $release.assets | Where-Object { $_.name -like $NamePattern } | Select-Object -First 1
    if (-not $asset) { throw "The latest $Repo release ($($release.tag_name)) has no asset matching '$NamePattern'." }
    $digest = $null
    if ($asset.PSObject.Properties['digest'] -and $asset.digest -match '^sha256:([0-9a-fA-F]{64})$') { $digest = $Matches[1].ToLowerInvariant() }
    return [pscustomobject]@{ Tag = $release.tag_name; Name = $asset.name; Url = $asset.browser_download_url; Digest = $digest; Path = $null; Sha256 = $digest; Version = (Get-CleanVersion $release.tag_name) }
}

function Get-ModRelease($Mod) {
    if ($Mod.PSObject.Properties['Release'] -and $Mod.Release) { return $Mod.Release }
    $rel = $null
    try {
        if ($Mod.Kind -eq 'Plugin') { $rel = Get-LatestAsset $Mod.Repo $Mod.Asset }
        else { $rel = Get-LatestAsset $Mod.Repo $Mod.AssetPattern }
    } catch {
        if ($Mod.Kind -ne 'Plugin') { throw "Could not read the latest $($Mod.Name) release from GitHub: $($_.Exception.Message)" }
        Write-Warn "Could not read the latest $($Mod.Name) release from GitHub ($($_.Exception.Message)); using the direct download link."
        $rel = [pscustomobject]@{ Tag = 'latest'; Name = $Mod.Asset; Url = "https://github.com/$($Mod.Repo)/releases/latest/download/$($Mod.Asset)"; Digest = $null; Path = $null; Sha256 = $null; Version = '' }
    }
    Write-Info "$($Mod.Name): latest release $($rel.Tag)"
    $Mod | Add-Member -NotePropertyName Release -NotePropertyValue $rel -Force
    return $rel
}

# Downloads a release asset once and verifies it against the GitHub digest.
function Get-AssetFile($Release, [string]$Label, [string]$ExpectedProduct) {
    if ($Release.Path) { return $Release.Path }
    Write-Info "Downloading $($Release.Name) ($Label $($Release.Tag))..."
    $out = Join-Path $WorkDir ([Guid]::NewGuid().ToString('N').Substring(0, 6) + '-' + $Release.Name)
    Save-Url $Release.Url $out
    $actual = Get-Sha256 $out
    if ($Release.Digest) {
        if ($actual -ne $Release.Digest) { throw "SHA-256 mismatch for $($Release.Name) (expected $($Release.Digest), got $actual). Download aborted." }
        Write-Ok "$($Release.Name) verified (SHA-256 matches the GitHub release)."
    } else {
        Write-Warn "GitHub published no digest for $($Release.Name); it could not be verified."
    }
    if ($ExpectedProduct) {
        $vi = (Get-Item -LiteralPath $out).VersionInfo
        if ($vi.ProductName -ne $ExpectedProduct) { throw "$($Release.Name) does not look like $ExpectedProduct (product '$($vi.ProductName)')." }
        $Release.Version = Get-CleanVersion $vi.ProductVersion
    }
    $Release.Sha256 = $actual
    $Release.Path = $out
    return $out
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

# Extracts a zip once and returns the folder that holds the game-root content (skips a single
# wrapper folder such as "TouMira-x64-Steam-Epic-MsStore\").
$script:Extracted = @{}
function Get-ExtractedRoot([string]$Zip) {
    if ($script:Extracted.ContainsKey($Zip)) { return $script:Extracted[$Zip] }
    $dest = Join-Path $WorkDir ('x-' + [Guid]::NewGuid().ToString('N').Substring(0, 6))
    Expand-Zip $Zip $dest
    $root = $dest
    while ($true) {
        $dirs = @(Get-ChildItem -LiteralPath $root -Directory -Force)
        $files = @(Get-ChildItem -LiteralPath $root -File -Force)
        if ($dirs.Count -eq 1 -and $files.Count -eq 0 -and $dirs[0].Name -ne 'BepInEx') { $root = $dirs[0].FullName } else { break }
    }
    $script:Extracted[$Zip] = $root
    return $root
}

# ---------------------------------------------------------------------------------------------
# Installation helpers
# ---------------------------------------------------------------------------------------------
# Only a game running from one of the target folders (or from an unknown location) blocks the
# install; a different copy of Among Us may keep running.
function Get-BlockingGameProcesses([string[]]$Paths) {
    $blocking = @()
    foreach ($proc in @(Get-Process -Name 'Among Us' -ErrorAction SilentlyContinue)) {
        $dir = $null
        try { if ($proc.Path) { $dir = Get-NormalizedPath (Split-Path -Parent $proc.Path) } } catch { }
        if (-not $dir) { $blocking += $proc; continue }
        foreach ($p in $Paths) { if ($dir -ieq $p) { $blocking += $proc; break } }
    }
    return $blocking
}

function Wait-GameClosed([string[]]$Paths) {
    while ($true) {
        if (@(Get-BlockingGameProcesses $Paths).Count -eq 0) { return $true }
        Write-Warn 'Among Us is running from a folder being modified. Close the game to continue.'
        if ($script:NoPrompt) {
            Write-Info 'Waiting for the game to close (up to 10 minutes)...'
            for ($i = 0; $i -lt 600; $i++) {
                Start-Sleep -Seconds 1
                if (@(Get-BlockingGameProcesses $Paths).Count -eq 0) { return $true }
            }
            return $false
        }
        $answer = Read-Host '    Press Enter once the game is closed (or type Q to cancel)'
        if ($answer -match '^(?i)q') { return $false }
    }
}

# Copies a folder tree into a game folder. Existing files under BepInEx\config are kept so
# updates never reset the user's settings.
function Copy-ContentTree([string]$SourceRoot, [string]$Game) {
    $copied = 0; $kept = 0
    $prefix = $SourceRoot.TrimEnd('\').Length + 1
    foreach ($f in Get-ChildItem -LiteralPath $SourceRoot -Recurse -File -Force) {
        $rel = $f.FullName.Substring($prefix)
        $dest = Join-Path $Game $rel
        if ($rel -like 'BepInEx\config\*' -and (Test-Path -LiteralPath $dest)) { $kept++; continue }
        $dir = Split-Path -Parent $dest
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Copy-Item -LiteralPath $f.FullName -Destination $dest -Force
        $copied++
    }
    return [pscustomobject]@{ Copied = $copied; KeptConfigs = $kept }
}

function Install-BepInEx([string]$Game) {
    $root = Get-ExtractedRoot (Get-BepInExZip)
    Copy-ContentTree $root $Game | Out-Null
    Write-Ok "Installed BepInEx $BepInExVersion"
}

function Move-ToBackup([string]$Game, [string]$File, [string]$Label) {
    $backupDir = Join-Path $Game 'BepInEx\backup'
    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dest = Join-Path $backupDir ("{0}-{1}-{2}" -f $stamp, $Label, [IO.Path]::GetFileName($File))
    Move-Item -LiteralPath $File -Destination $dest -Force
    return $dest
}

# Checks store/arch/permissions and makes sure BepInEx is usable. Returns 'ok', 'fresh' (BepInEx
# was just installed), 'needs-admin', 'skipped' or 'failed'.
function Initialize-PluginTarget([string]$Game) {
    if (Test-UnsupportedStoreBuild $Game) {
        Write-Err 'This is the Microsoft Store / Xbox version of Among Us, which this installer does not support. Use the Steam or Epic Games version.'
        return 'failed'
    }
    if (-not (Test-Path -LiteralPath (Join-Path $Game 'GameAssembly.dll'))) {
        Write-Err 'GameAssembly.dll is missing; this does not look like a complete Among Us installation.'
        return 'failed'
    }
    if ((Get-PeArchitecture (Join-Path $Game 'GameAssembly.dll')) -eq 'x86') {
        Write-Err 'This is a 32-bit (x86) game build. Only the 64-bit game is supported. Update Among Us and try again.'
        return 'failed'
    }
    if (-not (Test-DirectoryWritable $Game)) { return 'needs-admin' }

    $bep = Get-BepInExInfo $Game
    switch ($bep.State) {
        'IL2CPP6' {
            Write-Ok "BepInEx already installed ($(if ($bep.Version) { $bep.Version } else { 'version unknown' })) - keeping it."
            return 'ok'
        }
        'Legacy' {
            Write-Warn 'This installation uses an old BepInEx build (BepInEx.IL2CPP.dll) that current mods cannot run on.'
            Write-Warn 'Update your modpack, or delete its BepInEx folder and run this installer again.'
            if (Confirm-Action 'Install anyway?' $false) { return 'ok' } else { return 'skipped' }
        }
        'Broken' {
            Write-Warn 'A BepInEx folder exists but BepInEx\core is incomplete.'
            if ($SkipBepInEx) { Write-Warn 'Skipping (-SkipBepInEx).'; return 'skipped' }
            if (Confirm-Action "Repair it by installing BepInEx $BepInExVersion? (plugins and configs are kept)") {
                Install-BepInEx $Game; return 'fresh'
            }
            if (Confirm-Action 'Install anyway?' $false) { return 'ok' } else { return 'skipped' }
        }
        default {
            Write-Info 'BepInEx (the mod loader) is not installed here. It is required.'
            if ($SkipBepInEx) { Write-Warn 'Skipping (-SkipBepInEx).'; return 'skipped' }
            if (-not (Confirm-Action "Install BepInEx $BepInExVersion now?")) { return 'skipped' }
            Install-BepInEx $Game
            return 'fresh'
        }
    }
}

# Installs or updates one plugin DLL. Returns 'installed', 'up-to-date' or throws.
function Install-Plugin([string]$Game, $Mod) {
    $release = Get-ModRelease $Mod
    $plugins = Join-Path $Game 'BepInEx\plugins'
    New-Item -ItemType Directory -Path $plugins -Force | Out-Null
    $dest = Join-Path $plugins $Mod.Asset

    # Copies under other names or in subfolders would make BepInEx load the plugin twice.
    # The main file is identified through the same listing API, so 8.3 short paths
    # (C:\PROGRA~2) and long paths can't make it look like a duplicate of itself.
    $baseName = [IO.Path]::GetFileNameWithoutExtension($Mod.Asset)
    $main = Get-ChildItem -LiteralPath $plugins -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ieq $Mod.Asset } | Select-Object -First 1
    $mainPath = if ($main) { $main.FullName } else { '' }
    $duplicates = @(Get-ChildItem -LiteralPath $plugins -Filter '*.dll' -Recurse -File -ErrorAction SilentlyContinue | Where-Object {
        $_.FullName -ine $mainPath -and (
            $_.Name -like "$baseName*.dll" -or
            ($(try { $_.VersionInfo.ProductName } catch { '' }) -eq $Mod.ProductName))
    })
    foreach ($d in $duplicates) {
        $moved = Move-ToBackup $Game $d.FullName 'duplicate'
        Write-Warn "Moved duplicate $($Mod.Name) out of plugins: $($d.FullName) -> $moved"
    }

    if (Test-Path -LiteralPath $dest) {
        $current = Get-PluginVersion $Game $Mod
        if (-not $Force -and $release.Sha256 -and (Get-Sha256 $dest) -eq $release.Sha256) {
            Write-Ok "$($Mod.Name) $current is already the latest version."
            return 'up-to-date'
        }
        Get-AssetFile $release $Mod.Name $Mod.ProductName | Out-Null
        if (-not $Force -and (Get-Sha256 $dest) -eq $release.Sha256) {
            Write-Ok "$($Mod.Name) $current is already the latest version."
            return 'up-to-date'
        }
        $moved = Move-ToBackup $Game $dest ("v" + $current)
        Write-Info "Previous $($Mod.Name) $current backed up to $moved"
    }

    $file = Get-AssetFile $release $Mod.Name $Mod.ProductName
    Copy-Item -LiteralPath $file -Destination $dest -Force
    try { Unblock-File -LiteralPath $dest -ErrorAction SilentlyContinue } catch { }
    if ((Get-Sha256 $dest) -ne $release.Sha256) { throw "Copy verification failed for $dest" }
    Write-Ok "$($Mod.Name) $($release.Version) installed: $dest"
    return 'installed'
}

# Copies the original game into (or over) a pack copy, leaving out every mod/loader file.
function Copy-GameFiles([string]$Source, [string]$Dest) {
    $xd = @($ModDirectoryNames | ForEach-Object { Join-Path $Source $_ })
    $argList = @($Source, $Dest, '/E', '/R:1', '/W:1', '/MT:16', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/XD') + $xd + @('/XF') + $ModFileNames
    & robocopy.exe @argList | Out-Null
    $code = $LASTEXITCODE
    $global:LASTEXITCODE = 0
    if ($code -ge 8) { throw "Copying the game files failed (robocopy exit code $code)." }
}

function Get-FolderSize([string]$Path) {
    $sum = 0L
    foreach ($f in Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue) { $sum += $f.Length }
    return $sum
}

function Test-PeFile([string]$File) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $false }
    $fs = $null
    try {
        $fs = [IO.File]::OpenRead($File)
        if ($fs.Length -lt 512) { return $false }
        return ($fs.ReadByte() -eq 0x4D -and $fs.ReadByte() -eq 0x5A)   # 'MZ'
    } catch { return $false }
    finally { if ($fs) { $fs.Dispose() } }
}

# Restores pack files that are missing or are not real DLLs (e.g. a saved "Not Found" page), and
# warns about any other broken DLL the pack loads.
function Repair-PackFiles($Pack, [string]$Game) {
    if ($Pack.PSObject.Properties['RequiredFiles']) {
        foreach ($rf in $Pack.RequiredFiles) {
            $target = Join-Path $Game $rf.Path
            if (Test-PeFile $target) { continue }
            # Expected with TOU 1.7.9-beta2 (its zip ships a broken file): informational, not a warning.
            $what = if (Test-Path -LiteralPath $target) { 'ships a broken' } else { 'is missing' }
            Write-Info "Known issue: this $($Pack.Name) release $what $(Split-Path -Leaf $rf.Path); adding the official one from $($rf.Repo)..."
            try {
                $rel = Get-LatestAsset $rf.Repo $rf.Asset
                $file = Get-AssetFile $rel $rf.Asset $null
                if (-not (Test-PeFile $file)) { throw "$($rf.Asset) from $($rf.Repo) is not a valid DLL." }
                $dir = Split-Path -Parent $target
                if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                Copy-Item -LiteralPath $file -Destination $target -Force
                Write-Ok "Repaired $($rf.Path) ($($rf.Repo) $($rel.Tag))."
                Add-Result $Game "fix $($rf.Asset)" 'installed'
            } catch {
                Write-Err "Could not repair $($rf.Path): $($_.Exception.Message)"
                Add-Result $Game "fix $($rf.Asset)" 'failed'
            }
        }
    }
    foreach ($sub in @('BepInEx\plugins', 'BepInEx\patchers')) {
        $dir = Join-Path $Game $sub
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($dll in Get-ChildItem -LiteralPath $dir -Filter '*.dll' -Recurse -File -ErrorAction SilentlyContinue) {
            if (-not (Test-PeFile $dll.FullName)) { Write-Warn "$($dll.FullName) is not a valid DLL ($($dll.Length) bytes); BepInEx cannot load it." }
        }
    }
}

function Install-EpicStarter([string]$Game) {
    if (Test-Path -LiteralPath (Join-Path $Game $EpicStarterExe)) { Write-Ok "$EpicStarterExe already present."; return }
    Write-Info "Epic Games copies need $EpicStarterExe to log in through the Epic launcher (from the TOU install guide)."
    $rel = Get-LatestAsset $EpicStarterRepo $EpicStarterAsset
    $zip = Get-AssetFile $rel 'EpicGamesStarter' $null
    $root = Get-ExtractedRoot $zip
    $exe = Get-ChildItem -LiteralPath $root -Recurse -File -Filter $EpicStarterExe | Select-Object -First 1
    if (-not $exe) { throw "$EpicStarterAsset does not contain $EpicStarterExe." }
    Copy-Item -LiteralPath $exe.FullName -Destination (Join-Path $Game $EpicStarterExe) -Force
    Write-Ok "Installed $EpicStarterExe (some antivirus tools flag it as uncommon; the TOU guide says this is a false positive)."
}

function New-GameShortcut([string]$Name, [string]$Game, [string]$Target) {
    try {
        $desktop = [Environment]::GetFolderPath('Desktop')
        $lnk = Join-Path $desktop "$Name.lnk"
        $shell = New-Object -ComObject WScript.Shell
        $s = $shell.CreateShortcut($lnk)
        $s.TargetPath = $Target
        $s.WorkingDirectory = $Game
        $s.IconLocation = (Join-Path $Game 'Among Us.exe') + ',0'
        $s.Save()
        Write-Ok "Desktop shortcut created: $lnk"
    } catch {
        Write-Warn "Could not create a desktop shortcut: $($_.Exception.Message)"
    }
}

# ---------------------------------------------------------------------------------------------
# Plugin flow (no pack selected)
# ---------------------------------------------------------------------------------------------
function Invoke-PluginFlow($Plugins) {
    $targets = @(Select-PluginTargets)
    if ($targets.Count -eq 0) { Write-Warn 'Nothing to install.'; return }
    if (-not (Wait-GameClosed @($targets | ForEach-Object { $_.Path }))) { throw 'Installation cancelled: Among Us is still running.' }

    Write-Step 'Checking the latest releases'
    foreach ($m in $Plugins) { Get-ModRelease $m | Out-Null }

    $needsAdmin = New-Object System.Collections.Generic.List[string]
    foreach ($t in $targets) {
        Write-Step "Installing into $($t.Path)"
        $state = 'failed'
        try { $state = Initialize-PluginTarget $t.Path } catch { Write-Err $_.Exception.Message }
        if ($state -eq 'needs-admin') {
            Write-Warn "No write permission for $($t.Path)."
            $needsAdmin.Add($t.Path)
            Add-Result $t.Path 'all' 'needs-admin'
            continue
        }
        if ($state -in @('failed', 'skipped')) { Add-Result $t.Path 'all' $state; continue }
        foreach ($m in $Plugins) {
            $r = 'failed'
            try { $r = Install-Plugin $t.Path $m } catch { Write-Err "$($m.Name): $($_.Exception.Message)" }
            Add-Result $t.Path $m.Name $r
        }
        if ($state -eq 'fresh') {
            Write-Info 'First launch with a new BepInEx takes 1-3 minutes while it prepares the game (needs internet). This is normal.'
        }
    }
    if ($needsAdmin.Count -gt 0) { Request-Elevation $needsAdmin.ToArray() $Plugins }
}

# ---------------------------------------------------------------------------------------------
# Pack flow
# ---------------------------------------------------------------------------------------------
function Get-PackDestination($Pack, $Source) {
    if ($CopyPath) { return (Get-NormalizedPath $CopyPath) }
    $platform = Get-GamePlatform $Source.Path
    $parent = Split-Path -Parent $Source.Path
    $base = $null
    if ($platform -eq 'Steam' -and (Test-DirectoryWritable $parent)) {
        $base = Join-Path $parent $Pack.FolderName           # next to the Steam game (TOU guide)
    } else {
        $base = Join-Path $env:USERPROFILE "Games\$($Pack.FolderName)"   # outside Program Files (TOU guide)
    }
    $dest = $base
    $n = 2
    while ((Test-Path -LiteralPath $dest) -and -not (Test-AmongUsFolder $dest) -and
           @(Get-ChildItem -LiteralPath $dest -Force -ErrorAction SilentlyContinue).Count -gt 0) {
        $dest = "$base ($n)"; $n++
    }
    return $dest
}

function Select-PackSource($Pack, $Candidates) {
    $sources = @($Candidates | Where-Object { -not (Get-InstalledPack $_.Path) -and (Test-SupportedGame $_.Path) })
    if ($sources.Count -eq 0) {
        Write-Warn "No unmodded Steam/Epic installation of Among Us was found to copy for $($Pack.Name)."
        if ($Yes) { return $null }
        return Read-ManualPath 'Paste the folder of your Steam/Epic Among Us (or leave empty to cancel)'
    }
    if ($sources.Count -eq 1) { return $sources[0] }
    if ($script:NoPrompt) {
        # Prefer the store installs: Steam, then Epic, then anything else that was found.
        $rank = @{ 'Steam' = 0; 'Epic Games' = 1; 'Registry' = 2; 'Running game' = 3; 'Command line' = 4; 'Found on disk' = 5 }
        $best = $sources | Sort-Object { if ($rank.ContainsKey($_.Source)) { $rank[$_.Source] } else { 9 } } | Select-Object -First 1
        Write-Info "Using $($best.Path) [$($best.Source)] as the game to copy."
        return $best
    }
    Write-Info "Which Among Us should be copied for $($Pack.Name)? (pick your normal Steam/Epic game)"
    for ($i = 0; $i -lt $sources.Count; $i++) { Write-Host ("    {0,2}) {1}" -f ($i + 1), (Describe-Install $sources[$i])) }
    $picked = Read-Choice $sources 'Choose one number - P = paste another path - Q = quit' $false $true
    if ($null -eq $picked) { return $null }
    return @($picked)[0]
}

# Returns a list of plan entries: Action (Create/Update), Path, Source.
function Get-PackPlan($Pack) {
    $plan = New-Object System.Collections.Generic.List[object]
    $candidates = if ($GamePath) { @(Get-CommandLineTargets) } else { @(Get-AllCandidates) }
    $existing = @($candidates | Where-Object { $p = Get-InstalledPack $_.Path; $p -and $p.Mod.Id -eq $Pack.Id })

    if (-not $GamePath -and $candidates.Count -gt 0) {
        for ($i = 0; $i -lt $candidates.Count; $i++) { Write-Host ("    {0,2}) {1}" -f ($i + 1), (Describe-Install $candidates[$i])) }
    }

    if ($existing.Count -gt 0) {
        # Existing copies are deleted and rebuilt from scratch from the original game (fresh game
        # files, pack, plugins, shortcut). A pack installed straight into a store game folder, or a
        # copy whose original game cannot be found, is only updated in place: never deleted.
        $targets = $existing
        if ($existing.Count -gt 1 -and -not ($All -or $script:NoPrompt -or $GamePath)) {
            Write-Host ''
            Write-Info "$($Pack.Name) copies found:"
            for ($i = 0; $i -lt $existing.Count; $i++) { Write-Host ("    {0,2}) {1}" -f ($i + 1), $existing[$i].Path) }
            $targets = Read-Choice $existing 'Reinstall which? number(s) - A = all - Q = quit' $true $false
            if ($null -eq $targets) { return $plan }
        }
        $all = @(Get-AllCandidates)
        $storePaths = @($all | Where-Object { $_.Source -in @('Steam', 'Epic Games', 'Registry') } | ForEach-Object { $_.Path })
        foreach ($e in @($targets)) {
            Write-Host ''
            Write-Info "$($Pack.Name) is already installed in: $($e.Path)"
            $isStore = ($storePaths -icontains $e.Path) -or ((Split-Path -Leaf $e.Path) -ieq 'Among Us')
            $source = $null
            if ($isStore) {
                Write-Warn 'This is a Steam/Epic game folder, not a copy: it is updated in place, never deleted.'
            } else {
                $source = Find-OriginalGame $e.Path
                if (-not $source) { $s = Select-PackSource $Pack $all; if ($s) { $source = $s.Path } }
                if (-not $source) { Write-Warn 'Original game not found: the copy is updated in place instead of being rebuilt.' }
                elseif (-not (Confirm-Action 'Delete this copy and reinstall everything from scratch?')) { $source = $null }
            }
            if ($source) {
                Write-Info "It will be deleted and rebuilt from: $source"
                $plan.Add([pscustomobject]@{ Action = 'Recreate'; Path = $e.Path; Source = $source })
            } else {
                $plan.Add([pscustomobject]@{ Action = 'Update'; Path = $e.Path; Source = $null })
            }
        }
        return $plan
    }

    $source = Select-PackSource $Pack $candidates
    if (-not $source) { return $plan }
    $dest = Get-PackDestination $Pack $source
    Write-Host ''
    Write-Info "A separate copy of the game will be created for $($Pack.Name):"
    Write-Info "  from: $($source.Path)"
    Write-Info "  to:   $dest"
    Write-Info 'Your normal game is not modified.'
    if (-not (Confirm-Action 'Continue?')) { return $plan }
    $plan.Add([pscustomobject]@{ Action = 'Create'; Path = $dest; Source = $source.Path })
    return $plan
}

# Finds the original game a pack copy came from (same store), for refreshing game files.
function Find-OriginalGame([string]$Copy) {
    $platform = Get-GamePlatform $Copy
    $originals = @(@(Get-AllCandidates) | Where-Object {
        $_.Path -ine $Copy -and -not (Get-InstalledPack $_.Path) -and (Test-SupportedGame $_.Path) -and
        (Get-GamePlatform $_.Path) -eq $platform -and $_.Source -in @('Steam', 'Epic Games', 'Registry') })
    if ($originals.Count -eq 1) { return $originals[0].Path }
    return $null
}

function Read-SharedText([string]$File) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return '' }
    $fs = $null; $sr = $null
    try {
        $fs = New-Object IO.FileStream($File, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        $sr = New-Object IO.StreamReader($fs)
        return $sr.ReadToEnd()
    } catch { return '' }
    finally { if ($sr) { $sr.Dispose() } elseif ($fs) { $fs.Dispose() } }
}

# The very first launch of a new copy is special: BepInEx generates its interop assemblies
# (1-3 minutes) and the mods set themselves up, and on that launch the game's Steam/EOS login
# often fails ("Steamworks auth" / "no connection to Steam servers") while the second launch
# works. So the installer does that first launch itself: it starts the copy, waits until BepInEx
# has loaded every mod and the game's login step has finished, then closes the game. Settings
# that need the player (e.g. the Perfect Comms setup) are only saved by the player, so they still
# appear on the real first launch. Never throws.
# Only processes whose exe is in $Game (never a game whose path cannot be read).
function Get-CopyProcesses([string]$Game) {
    $want = (Get-NormalizedPath $Game).TrimEnd('\')
    return @(Get-Process -Name 'Among Us' -ErrorAction SilentlyContinue | Where-Object {
        $dir = $null
        try { if ($_.Path) { $dir = (Get-NormalizedPath (Split-Path -Parent $_.Path)).TrimEnd('\') } } catch { }
        $dir -and $dir -ieq $want
    })
}

function Invoke-FirstLaunch([string]$Game, [string]$Platform) {
    try {
        if ($NoFirstLaunch) { return }
        $interop = Join-Path $Game 'BepInEx\interop'
        if ((Test-Path -LiteralPath $interop) -and @(Get-ChildItem -LiteralPath $interop -Filter '*.dll' -ErrorAction SilentlyContinue).Count -gt 0) { return }
        $exe = Join-Path $Game 'Among Us.exe'
        if (-not (Test-Path -LiteralPath $exe)) { return }
        if (Test-IsAdministrator) { Write-Info 'Running as administrator: skipping the automatic first launch.'; return }
        if (@(Get-Process -Name 'Among Us' -ErrorAction SilentlyContinue).Count -gt 0) {
            Write-Info 'Among Us is already running: skipping the automatic first launch.'
            return
        }

        Write-Step 'Preparing the game (automatic first launch)'
        Write-Info 'Among Us will open by itself and close again when it is ready (usually 1-3 minutes).'
        Write-Info 'Please do not touch or close it.'
        $bepLog = Join-Path $Game 'BepInEx\LogOutput.log'
        $playerLog = Join-Path $env:USERPROFILE 'AppData\LocalLow\Innersloth\Among Us\Player.log'
        Remove-Item -LiteralPath $bepLog -Force -ErrorAction SilentlyContinue
        $started = Get-Date
        Start-Process -FilePath $exe -WorkingDirectory $Game | Out-Null

        $deadline = $started.AddMinutes(10)
        $loadedAt = $null
        $state = 'timeout'
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 2
            $running = @(Get-CopyProcesses $Game).Count -gt 0
            if (-not $loadedAt -and (Read-SharedText $bepLog) -match 'Chainloader startup complete') {
                $loadedAt = Get-Date
                Write-Info 'Mods loaded; waiting for the game to finish starting...'
            }
            if ($loadedAt) {
                $loginDone = (Test-Path -LiteralPath $playerLog) -and (Get-Item -LiteralPath $playerLog).LastWriteTime -gt $started -and
                    (Read-SharedText $playerLog) -match 'finishing (generic )?flow, login status'
                if ($loginDone) { Start-Sleep -Seconds 5; $state = 'ready'; break }
                if (((Get-Date) - $loadedAt).TotalSeconds -gt 120) { $state = 'ready'; break }
            }
            if (-not $running -and ((Get-Date) - $started).TotalSeconds -gt 20) { $state = 'exited'; break }
        }

        foreach ($p in @(Get-CopyProcesses $Game)) { try { [void]$p.CloseMainWindow() } catch { } }
        for ($i = 0; $i -lt 15 -and @(Get-CopyProcesses $Game).Count -gt 0; $i++) { Start-Sleep -Seconds 1 }
        foreach ($p in @(Get-CopyProcesses $Game)) { try { $p.Kill() } catch { } }

        switch ($state) {
            'ready'  { Write-Ok 'Game prepared: the next launch starts normally.' }
            'exited' { Write-Warn 'The game closed during its first launch. It is prepared as far as it got; if the next launch fails, start it once more.' }
            default  { Write-Warn 'The first launch took more than 10 minutes and was stopped. The next launch may take a little longer.' }
        }
    } catch {
        Write-Warn "Automatic first launch skipped: $($_.Exception.Message)"
    }
}

# Deletes a folder tree. rd /s /q removes read-only files, and removes junctions/symlinks without
# following them, so nothing outside the folder is touched.
function Remove-FolderTree([string]$Path) {
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($full.Length -le 3) { throw "Refusing to delete $Path." }
    if (Test-Path -LiteralPath $full) { & cmd.exe /d /c "rd /s /q `"$full`"" 2>&1 | Out-Null; $global:LASTEXITCODE = 0 }
    return (-not (Test-Path -LiteralPath $full))
}

# Rebuilds a pack copy from scratch. The old copy is moved aside first and only deleted once the
# new one is complete; on any failure the old copy is put back, so the user never loses a working
# copy. Only a folder holding the pack's marker DLL is ever moved or deleted.
function Invoke-PackRecreate($Pack, $Entry, $Plugins) {
    $game = [IO.Path]::GetFullPath($Entry.Path).TrimEnd('\')
    Write-Step "Reinstalling $($Pack.Name) from scratch: $game"
    if (-not (Test-Path -LiteralPath (Join-Path $game "BepInEx\plugins\$($Pack.MarkerDll)"))) { throw "$game does not contain $($Pack.MarkerDll); it was not deleted." }
    if (-not (Test-DirectoryWritable $game)) { Write-Warn "No write permission for $game."; Add-Result $game $Pack.Name 'needs-admin'; return }

    # Download first, so a failed download changes nothing.
    $release = Get-ModRelease $Pack
    $zip = Get-AssetFile $release $Pack.Name $null

    $old = "$game.old-" + [Guid]::NewGuid().ToString('N').Substring(0, 8)
    try { [IO.Directory]::Move($game, $old) }
    catch { throw "Could not replace $game (a file in it may be in use; close the game and any open BepInEx window): $($_.Exception.Message)" }
    Write-Info 'Old copy moved aside; building a fresh one...'

    $before = $script:Results.Count
    $ok = $false
    try {
        Install-PackInto $Pack ([pscustomobject]@{ Action = 'Create'; Path = $game; Source = $Entry.Source }) $Plugins $zip $true
        $ok = -not @($script:Results | Select-Object -Skip $before | Where-Object { $_.Item -eq $Pack.Name -and $_.Result -ne 'installed' }).Count
    } catch {
        Write-Err $_.Exception.Message
    }
    if ($ok) {
        if (Remove-FolderTree $old) { Write-Ok 'Old copy deleted.' }
        else { Write-Warn "The old copy could not be fully deleted; you can delete it yourself: $old" }
        return
    }
    Write-Warn 'Rebuilding failed; restoring the old copy.'
    if ((Remove-FolderTree $game) -and $(try { [IO.Directory]::Move($old, $game); $true } catch { $false })) {
        Write-Ok "Old copy restored: $game"
    } else {
        Write-Err "Could not restore the old copy automatically. It is in: $old"
    }
    if (-not @($script:Results | Select-Object -Skip $before | Where-Object { $_.Item -eq $Pack.Name }).Count) { Add-Result $game $Pack.Name 'failed' }
}

function Install-PackInto($Pack, $Entry, $Plugins, $Zip = $null, [bool]$Quiet = $false) {
    if ($Entry.Action -eq 'Recreate') { Invoke-PackRecreate $Pack $Entry $Plugins; return }
    $game = $Entry.Path
    if (-not $Quiet) { Write-Step "$(if ($Entry.Action -eq 'Create') { 'Creating' } else { 'Updating' }) $($Pack.Name): $game" }
    $release = Get-ModRelease $Pack
    $zip = $Zip

    if ($Entry.Action -eq 'Create') {
        $parent = Split-Path -Parent $game
        if (-not (Test-DirectoryWritable $parent)) { Write-Err "No write permission for $parent. Use -CopyPath to choose another folder."; Add-Result $game $Pack.Name 'failed'; return }
        $needed = Get-FolderSize $Entry.Source
        $drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($game))
        if ($drive.AvailableFreeSpace -lt ($needed + 400MB)) {
            Write-Err ("Not enough disk space on {0}: about {1:N1} GB needed." -f $drive.Name, (($needed + 400MB) / 1GB))
            Add-Result $game $Pack.Name 'failed'; return
        }
        Write-Info ("Copying the game files ({0:N1} GB)..." -f ($needed / 1GB))
        Copy-GameFiles $Entry.Source $game
        Write-Ok 'Game files copied.'
    } else {
        if (-not (Test-DirectoryWritable $game)) { Write-Warn "No write permission for $game."; Add-Result $game $Pack.Name 'needs-admin'; return }
        $original = Find-OriginalGame $game
        if ($original) {
            $a = Join-Path $original 'GameAssembly.dll'; $b = Join-Path $game 'GameAssembly.dll'
            if ((Get-Sha256 $a) -ne (Get-Sha256 $b)) {
                Write-Info "Among Us was updated since this copy was made (original: $original)."
                if (Confirm-Action 'Refresh the game files of this copy? (mods and settings are kept)') {
                    Copy-GameFiles $original $game
                    Write-Ok 'Game files refreshed.'
                }
            }
        } else {
            Write-Info 'Original game not identified; game files of this copy were not refreshed.'
        }
    }

    # Pack content
    $installed = Get-InstalledPack $game
    if (-not $Force -and $installed -and $installed.Mod.Id -eq $Pack.Id -and $release.Version -and
        (Get-CleanVersion $installed.Version) -eq $release.Version) {
        Write-Ok "$($Pack.Name) $($installed.Version) is already the latest version."
        Add-Result $game $Pack.Name 'up-to-date'
    } else {
        if (-not $zip) { $zip = Get-AssetFile $release $Pack.Name $null }
        $root = Get-ExtractedRoot $zip
        if (-not (Test-Path -LiteralPath (Join-Path $root "BepInEx\plugins\$($Pack.MarkerDll)"))) {
            throw "$($release.Name) does not contain BepInEx\plugins\$($Pack.MarkerDll); the release layout changed."
        }
        $r = Copy-ContentTree $root $game
        $from = if ($installed) { " (was $($installed.Version))" } else { '' }
        Write-Ok "$($Pack.Name) $($release.Tag) installed$from. $($r.Copied) files written$(if ($r.KeptConfigs) { ", $($r.KeptConfigs) existing config file(s) kept" })."
        Add-Result $game $Pack.Name 'installed'
    }

    Repair-PackFiles $Pack $game

    $platform = Get-GamePlatform $game
    if ($platform -eq 'Epic') {
        try { Install-EpicStarter $game } catch { Write-Err $_.Exception.Message; Add-Result $game 'EpicGamesStarter' 'failed' }
    }

    foreach ($m in $Plugins) {
        $r = 'failed'
        try { $r = Install-Plugin $game $m } catch { Write-Err "$($m.Name): $($_.Exception.Message)" }
        Add-Result $game $m.Name $r
    }

    # Created on install and refreshed on every update, so a deleted or moved shortcut comes back.
    if (-not $NoShortcut) {
        $target = if ($platform -eq 'Epic') { Join-Path $game $EpicStarterExe } else { Join-Path $game 'Among Us.exe' }
        New-GameShortcut (Split-Path -Leaf $game) $game $target
    }
    Invoke-FirstLaunch $game $platform
    if ($platform -eq 'Steam') { Write-Info 'Steam must be running when you start this copy.' }
    if (-not (Test-Path -LiteralPath (Join-Path $game 'BepInEx\interop'))) { Write-Info 'The first launch takes 1-3 minutes while BepInEx prepares the game. This is normal.' }
}

function Invoke-PackFlow($Pack, $Plugins) {
    $plan = @(Get-PackPlan $Pack)
    if ($plan.Count -eq 0) { Write-Warn 'Nothing to install.'; return }
    if (-not (Wait-GameClosed @($plan | ForEach-Object { $_.Path }))) { throw 'Installation cancelled: Among Us is still running.' }

    Write-Step 'Checking the latest releases'
    Get-ModRelease $Pack | Out-Null
    foreach ($m in $Plugins) { Get-ModRelease $m | Out-Null }

    foreach ($entry in $plan) {
        try { Install-PackInto $Pack $entry $Plugins }
        catch { Write-Err $_.Exception.Message; Add-Result $entry.Path $Pack.Name 'failed' }
    }
}

# ---------------------------------------------------------------------------------------------
# Elevation
# ---------------------------------------------------------------------------------------------
function Request-Elevation([string[]]$Paths, $Plugins) {
    if (Test-IsAdministrator) {
        Write-Err 'Writing failed even with administrator rights. Check that the folder is not read-only or blocked by antivirus.'
        return
    }
    if (-not (Confirm-Action 'Administrator rights are needed for the folder(s) above. Retry as administrator?')) { return }
    $scriptFile = $SelfPath
    if (-not $scriptFile) {
        $scriptFile = Join-Path ([IO.Path]::GetTempPath()) 'Install-AmongUsMods.ps1'
        if ($SelfText -and $SelfText.Length -gt 1000) { Set-Content -LiteralPath $scriptFile -Value $SelfText -Encoding UTF8 }
        else { Save-Url $SelfRawUrl $scriptFile }
    }
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$scriptFile`"",
        '-Mods', (($Plugins | ForEach-Object { $_.Id }) -join ','),
        '-GamePath', ('"' + ($Paths -join '|') + '"'), '-PauseAtEnd')
    if ($Yes)         { $argList += '-Yes' }
    if ($Interactive) { $argList += '-Interactive' }
    # The admin window may run as another account, whose profile folder is different.
    $argList += '-SkipProfileCheck'
    if ($Force)       { $argList += '-Force' }
    if ($SkipBepInEx) { $argList += '-SkipBepInEx' }
    if ($NoFirstLaunch) { $argList += '-NoFirstLaunch' }
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb RunAs | Out-Null
    Write-Info 'An administrator window was opened to finish the installation.'
    foreach ($r in $script:Results) { if ($r.Result -eq 'needs-admin') { $r.Result = 'continued as admin' } }
}

# ---------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------
# The normal game creates its profile on first launch (name, age, terms accepted) in
# LocalLow\Innersloth\Among Us\player.amogus, for both Steam and Epic. A modded game started
# before that has no profile, and the online login (Steamworks/EOS) can fail.
function Test-GameProfile {
    $file = Join-Path $env:USERPROFILE 'AppData\LocalLow\Innersloth\Among Us\player.amogus'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $false }
    try { $data = [IO.File]::ReadAllText($file) | ConvertFrom-Json } catch { return $true }   # unknown format: don't block
    if (-not $data -or -not $data.PSObject.Properties['onboarding']) { return $true }
    return ([int]$data.onboarding.privacyPolicyVersion -gt 0)
}

function Invoke-Installer {
    if ($PSVersionTable.PSVersion.Major -lt 5) {
        Write-Err 'PowerShell 5 or newer is required (included with Windows 10 and 11).'
        return 1
    }
    if (-not $SkipProfileCheck -and -not (Test-GameProfile)) {
        Write-Step 'Start the normal Among Us first'
        Write-Err 'Among Us has never been set up on this PC (no player profile found).'
        Write-Info '1. Start the normal Among Us from Steam or Epic Games.'
        Write-Info '2. Create your profile: accept the terms, enter your age and name.'
        Write-Info '3. Close the game, then run this installer again.'
        Write-Info ''
        Write-Info 'FR: Lance d''abord Among Us normalement (Steam/Epic), cree ton profil'
        Write-Info '    (conditions, age, pseudo), ferme le jeu, puis relance cet installateur.'
        return 1
    }
    $selected = @(Select-Mods)
    if ($selected.Count -eq 0) { Write-Warn 'Nothing selected.'; return 1 }
    $packs = @($selected | Where-Object { $_.Kind -eq 'Pack' })
    $plugins = @($selected | Where-Object { $_.Kind -eq 'Plugin' })
    if ($packs.Count -gt 1) { Write-Err 'Modpacks cannot be combined; pick only one pack.'; return 1 }
    Write-Info ("Selected: " + (($selected | ForEach-Object { $_.Name }) -join ', '))

    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
    if ($packs.Count -eq 1) { Invoke-PackFlow $packs[0] $plugins } else { Invoke-PluginFlow $plugins }

    if ($script:Results.Count -eq 0) { return 1 }
    Write-Step 'Summary'
    foreach ($r in $script:Results) {
        $color = switch ($r.Result) { 'installed' { 'Green' } 'up-to-date' { 'Green' } 'continued as admin' { 'Cyan' } default { 'Yellow' } }
        Write-Host ("    {0,-20} {1,-18} {2}" -f $r.Result, $r.Item, $r.Target) -ForegroundColor $color
    }
    if (@($script:Results | Where-Object { $_.Result -eq 'installed' }).Count -gt 0) {
        Write-Host ''
        foreach ($m in $selected) { Write-Info $m.Notes }
        Write-Info ('Help: ' + (($selected | ForEach-Object { $_.Help }) -join '  '))
    }
    if (@($script:Results | Where-Object { $_.Result -in @('failed', 'needs-admin', 'skipped') }).Count -gt 0) { return 1 }
    return 0
}

Write-Host ''
Write-Host '  Among Us Mod AIO installer' -ForegroundColor Magenta
Write-Host "  https://github.com/$InstallerRepo" -ForegroundColor DarkGray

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

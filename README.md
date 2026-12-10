# Among Us Mod AIO

All-in-one Windows installer for Among Us mods. Double-click it and everything installs by itself: no questions. It finds your game, installs Town of Us: Mira with Perfect Comms voice chat, creates a desktop shortcut, and updates everything when you run it again.

| Mod | Type | What you get |
|---|---|---|
| [Perfect Comms](https://github.com/artriy/Perfect-Comms) | Plugin | Proximity voice chat. Can be added to any install, including modpacks. |
| [Town of Us: Mira](https://github.com/AU-Avengers/TOU-Mira) | Modpack | Roles modpack. Installed into a separate `Among Us - TOU Mira` copy, so your normal game stays vanilla. |

Both are installed by default. Use `-Interactive` to pick only one.

## Install

**Before installing:** install Among Us (Steam or Epic Games), start it once and create your profile (accept the terms, enter your age and name), then close it. The installer checks this and stops if the game has never been set up, because a modded game without a profile can fail to log in (Steamworks/EOS).

### Option 1: Double-click (easiest)

Download [`Install-AmongUsMods.cmd`](https://github.com/noeklk/among-us-mod-aio/releases/latest/download/Install-AmongUsMods.cmd) and double-click it.
If your browser blocks the download, choose **Keep**. If Windows shows a security warning, click **More info → Run anyway**.

### Option 2: PowerShell

Open PowerShell (Start menu → type `PowerShell`) and paste:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/noeklk/among-us-mod-aio/main/Install-AmongUsMods.ps1)))
```

Run it again any time to update.

## What it does

- **Finds Among Us automatically.** It checks Steam (every library), Epic Games, installed programs, and the game if it's running. It also searches modded copies on your Desktop, Documents, Downloads, or near the root of any drive. If it finds more than one, it copies the Steam game (then Epic).
- **Verifies every download.** Mods come from each project's official GitHub releases and are checked against the SHA-256 digest GitHub publishes.
- **Plugins** (Perfect Comms) go into `BepInEx\plugins`. An existing BepInEx from a modpack is always kept. If BepInEx is missing, the installer offers BepInEx 6 Unity IL2CPP `be.735`, pinned and SHA-256 checked. The previous version is backed up to `BepInEx\backup\`, and duplicate copies are moved there too.
- **Modpacks** (Town of Us: Mira) follow the pack's [official guide](https://au-avengers.github.io/docs.toum.gg/docs/install/intro).
  - **New copy:** your game is copied, without any mod files, to `Among Us - TOU Mira`. For Steam that's next to the game; for Epic it's `%USERPROFILE%\Games`. The pack is extracted into the copy and a desktop shortcut is created (and recreated on every run if you delete it).
  - **Repairs broken pack files:** TOU-Mira 1.7.9-beta2 shipped a broken `Il2CppInteropGcFix.dll` patcher (the cause of "no connection to Steam servers"); the official file is downloaded in its place.
  - **First launch:** the installer starts the new copy once by itself, waits until BepInEx has set everything up and the game has finished starting (usually 1-3 minutes), then closes it. On that very first launch the game's Steam login often fails, so players would otherwise have to launch twice. Skipped if Among Us is already running, or with `-NoFirstLaunch`.
  - **Epic:** `EpicGamesStarter.exe` is added, which an Epic copy needs to start.
  - **Re-running:** the copy is deleted and rebuilt from scratch from your Steam/Epic game (fresh game files, latest pack, plugins and shortcut), which also fixes a broken copy. The new copy is built before the old one is deleted, and the old one is put back if anything fails. Your Among Us profile and TOU presets are kept (they live in `AppData\LocalLow`), but edits to the copy's `BepInEx\config` files are reset. A pack installed directly into a Steam/Epic game folder is never deleted, only updated.
- **Leaves a running game alone.** It only waits for Among Us to close when the game is running from the folder being changed.

The Microsoft Store / Xbox version of Among Us is not supported. Use Steam or Epic Games.

## Options

```powershell
.\Install-AmongUsMods.ps1 [-Interactive] [-Mods PerfectComms,TouMira] [-GamePath <folder>] [-CopyPath <folder>] [-All] [-Yes] [-Force] [-SkipBepInEx] [-NoShortcut] [-SkipProfileCheck] [-NoFirstLaunch]
```

| Option | Effect |
|---|---|
| `-Interactive` | Show the mod menu and ask before each step instead of using the defaults |
| `-Mods` | Mods to install (`PerfectComms`, `TouMira`); default: both |
| `-GamePath` | Use these game folders instead of searching. For a modpack: an existing copy to update, or the game to copy from |
| `-CopyPath` | Modpack only: where to create the game copy |
| `-All` | Plugins: every installation found. Modpacks: update every existing copy |
| `-Yes` | Answer yes even to questions whose default is no (for scripts) |
| `-Force` | Reinstall even if already up to date |
| `-SkipBepInEx` | Never install BepInEx; skip installs that don't have it |
| `-NoShortcut` | Don't create or refresh the modpack's desktop shortcut |
| `-NoFirstLaunch` | Don't start the new modpack copy once after installing it |
| `-SkipProfileCheck` | Install even if the normal game has never been started on this PC |

## Adding a mod

Mods are entries in the `$Catalog` list at the top of [`Install-AmongUsMods.ps1`](Install-AmongUsMods.ps1).

Set `Default = $true` to install it when no `-Mods` is given.

- **Plugin:** needs the GitHub repo, the release `.dll` asset name, and the DLL's product name.
- **Modpack:** needs the GitHub repo, a pattern for its x64 `.zip` asset (laid out like the game folder), a marker plugin DLL that identifies an installed copy, and the copy's folder name.

## After installing

Launch the game (for a modpack, use its own folder or the desktop shortcut; Steam must be running). The first launch with a new BepInEx takes 1–3 minutes.

- Perfect Comms: the first-time setup opens automatically; voice settings are on `F10`. [Troubleshooting](https://artriy.github.io/Perfect-Comms/troubleshooting)
- Town of Us: Mira: the TOU Mira logo shows in the top-left when it works. [Docs](https://au-avengers.github.io/docs.toum.gg/)

---

Unofficial installer. Not affiliated with Innersloth, Among Us, or the mods' authors.

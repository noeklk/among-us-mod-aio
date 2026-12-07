# Among Us Mod AIO

All-in-one Windows installer for Among Us mods. Pick the mods you want; it finds your game, installs everything in the right place, and updates it when you run it again.

| Mod | Type | What you get |
|---|---|---|
| [Perfect Comms](https://github.com/artriy/Perfect-Comms) | Plugin | Proximity voice chat. Can be added to any install, including modpacks. |
| [Town of Us: Mira](https://github.com/AU-Avengers/TOU-Mira) | Modpack | Roles modpack. Installed into a separate `Among Us - TOU Mira` copy, so your normal game stays vanilla. |

Pick both to get Town of Us: Mira with voice chat.

## Install

**Close Among Us first.**

### Option 1: PowerShell (recommended)

Open PowerShell (Start menu → type `PowerShell`) and paste:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/noeklk/among-us-mod-aio/main/Install-AmongUsMods.ps1)))
```

### Option 2: Double-click

Download [`Install-AmongUsMods.cmd`](https://github.com/noeklk/among-us-mod-aio/raw/main/Install-AmongUsMods.cmd) and double-click it.
If Windows shows a security warning, click **More info → Run anyway**.

Run it again any time to update.

## What it does

- **Finds Among Us automatically.** It checks Steam (every library), Epic Games, installed programs, and the game if it's running. It also searches modded copies on your Desktop, Documents, Downloads, or near the root of any drive. If it finds more than one, you choose.
- **Verifies every download.** Mods come from each project's official GitHub releases and are checked against the SHA-256 digest GitHub publishes.
- **Plugins** (Perfect Comms) go into `BepInEx\plugins`. An existing BepInEx from a modpack is always kept. If BepInEx is missing, the installer offers BepInEx 6 Unity IL2CPP `be.735`, pinned and SHA-256 checked. The previous version is backed up to `BepInEx\backup\`, and duplicate copies are moved there too.
- **Modpacks** (Town of Us: Mira) follow the pack's [official guide](https://au-avengers.github.io/docs.toum.gg/docs/install/intro).
  - **New copy:** your game is copied, without any mod files, to `Among Us - TOU Mira`. For Steam that's next to the game; for Epic it's `%USERPROFILE%\Games`. The pack is extracted into the copy and a desktop shortcut is created.
  - **Epic:** `EpicGamesStarter.exe` is added, which an Epic copy needs to start.
  - **Updates:** running it again updates the pack and keeps your `BepInEx\config` settings. If Steam or Epic has updated Among Us, it refreshes the copy's game files.
- **Leaves a running game alone.** It only waits for Among Us to close when the game is running from the folder being changed.

The Microsoft Store / Xbox version of Among Us is not supported. Use Steam or Epic Games.

## Options

```powershell
.\Install-AmongUsMods.ps1 [-Mods PerfectComms,TouMira] [-GamePath <folder>] [-CopyPath <folder>] [-All] [-Yes] [-Force] [-SkipBepInEx] [-NoShortcut]
```

| Option | Effect |
|---|---|
| `-Mods` | Mods to install (`PerfectComms`, `TouMira`) instead of the menu |
| `-GamePath` | Use these game folders instead of searching. For a modpack: an existing copy to update, or the game to copy from |
| `-CopyPath` | Modpack only: where to create the game copy |
| `-All` | Plugins: every installation found. Modpacks: update every existing copy |
| `-Yes` | Answer yes to every prompt (with no `-Mods`, installs Perfect Comms) |
| `-Force` | Reinstall even if already up to date |
| `-SkipBepInEx` | Never install BepInEx; skip installs that don't have it |
| `-NoShortcut` | Don't create a desktop shortcut for a new modpack copy |

## Adding a mod

Mods are entries in the `$Catalog` list at the top of [`Install-AmongUsMods.ps1`](Install-AmongUsMods.ps1).

- **Plugin:** needs the GitHub repo, the release `.dll` asset name, and the DLL's product name.
- **Modpack:** needs the GitHub repo, a pattern for its x64 `.zip` asset (laid out like the game folder), a marker plugin DLL that identifies an installed copy, and the copy's folder name.

## After installing

Launch the game (for a modpack, use its own folder or the desktop shortcut; Steam must be running). The first launch with a new BepInEx takes 1–3 minutes.

- Perfect Comms: the first-time setup opens automatically; voice settings are on `F10`. [Troubleshooting](https://artriy.github.io/Perfect-Comms/troubleshooting)
- Town of Us: Mira: the TOU Mira logo shows in the top-left when it works. [Docs](https://au-avengers.github.io/docs.toum.gg/)

`Install-PerfectComms.ps1` / `.cmd` are the old names and still work: they run this installer.

---

Unofficial installer. Not affiliated with Innersloth, Among Us, or the mods' authors.

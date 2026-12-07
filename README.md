# Among Us VC Installer

One-click Windows installer for [Perfect Comms](https://github.com/artriy/Perfect-Comms), the proximity voice chat mod for Among Us.

It finds your Among Us installation, installs BepInEx if it's missing, and installs or updates Perfect Comms to the latest release.

## Install

**Close Among Us first.**

### Option 1: PowerShell (recommended)

Open PowerShell (Start menu → type `PowerShell`) and paste:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/noeklk/among-us-vc-installer/main/Install-PerfectComms.ps1)))
```

### Option 2: Double-click

Download [`Install-PerfectComms.cmd`](https://github.com/noeklk/among-us-vc-installer/raw/main/Install-PerfectComms.cmd) and double-click it.
If Windows shows a security warning, click **More info → Run anyway**.

Run it again any time to update Perfect Comms.

## What it does

- **Finds Among Us automatically.** It checks Steam (every library), Epic Games, installed programs, and the game if it's running. It also searches modded copies on your Desktop, Documents, Downloads, or near the root of any drive. If it finds more than one, you choose.
- **Downloads the latest `PerfectComms.dll`** from the [official releases](https://github.com/artriy/Perfect-Comms/releases/latest) and checks its SHA-256 against GitHub.
- **Keeps your BepInEx.** Modpacks such as TOU-Mira ship their own, and it is never overwritten. If BepInEx is missing, it offers to install BepInEx 6 Unity IL2CPP `be.735` (checked against a fixed SHA-256).
- **Backs up the previous version** and moves duplicate copies to `BepInEx\PerfectComms-backup\`.
- Skips the download if you're already on the latest version, and offers to restart as administrator if the game folder needs it.

The Microsoft Store / Xbox version of Among Us is not supported; use Steam or Epic Games.

## Options

```powershell
.\Install-PerfectComms.ps1 [-GamePath <folder>[,<folder>]] [-All] [-Yes] [-Force] [-SkipBepInEx]
```

| Option | Effect |
|---|---|
| `-GamePath` | Install into these folders (or paths to `Among Us.exe`) instead of searching |
| `-All` | Install into every installation found, without asking |
| `-Yes` | Answer yes to every prompt |
| `-Force` | Reinstall even if already up to date |
| `-SkipBepInEx` | Never install BepInEx; skip installs that don't have it |

## After installing

Launch Among Us. The first launch with a new BepInEx takes 1–3 minutes. The Perfect Comms first-time setup then opens automatically. Voice settings are on `F10`.

Problems? See the [Perfect Comms troubleshooting guide](https://artriy.github.io/Perfect-Comms/troubleshooting).

---

Unofficial installer. Not affiliated with Innersloth or Among Us.

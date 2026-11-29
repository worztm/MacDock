# Mac Dock

**A macOS-style dock for Windows 11.** Frosted glass, icons that magnify under your mouse,
running-app indicators, and a built-in system tray. It replaces the Windows taskbar while it
runs and gives it back when it quits.

![Mac Dock with the system tray on the right](docs/screenshots/dock-and-tray.png)

- Single small `.exe`. No installer, no admin rights, nothing to download: it builds with
  the C# compiler that already ships with Windows.
- Nothing is installed or changed permanently. Delete the folder and it's gone.

---

## Features

- **Magnification:** icons grow smoothly as the mouse passes over them, pushing their
  neighbours aside, with the app's name shown above.
- **Frosted glass:** the dock and tray show a blurred copy of your wallpaper, tinted dark.
- **Running indicators:** a gray dash under apps that are open, a blue pill under the app
  you're using.
- **Click to open, switch or minimise.** Apps bounce while they launch. If an app has
  several windows, clicking cycles through them.
- **Right-click an app** for its list of open windows, **New window** and **Close**.
- **Other open apps** that aren't in your list appear after a thin divider.
- **Auto-hide:** the dock slides away and comes back when you push the mouse to the bottom
  edge of the screen.
- **System tray:** Wi-Fi, volume, battery, clock and notifications (see below).
- **Stays out of the way** of full-screen video and games.

---

## Requirements

- Windows 11 (this is what it was built and tested on)
- .NET Framework 4, which is included with Windows

That's all. There are no packages to install.

---

## Getting started

**1. Get the code**

```powershell
gh repo clone worztm/MacDock
cd MacDock
```

**2. Build it.** This creates `MacDock.exe` in the same folder and takes a few seconds:

```powershell
powershell -ExecutionPolicy Bypass -File build.ps1
```

**3. Run it.** Double-click `MacDock.exe`. The dock appears for a moment and then tucks
away. Push the mouse to the bottom edge of the screen to bring it back.

---

## Using the dock

![The dock with an icon magnified and its name shown](docs/screenshots/dock.png)

| Do this                               | What happens                                              |
|---------------------------------------|-----------------------------------------------------------|
| Push the mouse to the bottom edge     | The dock slides up                                        |
| Click an app that isn't open          | It opens (the icon bounces while it starts)               |
| Click an app that's open              | Switches to it, or minimises it if it's already in front  |
| Right-click an app                    | Its open windows, **New window**, **Close window**        |
| Right-click anywhere on the dock      | Options: auto-hide, hide the Windows taskbar, **Quit Dock** |
| Click the Windows logo                | Opens the Start menu                                      |

### System tray

![The system tray: Wi-Fi, volume, battery, clock and notifications](docs/screenshots/tray.png)

| Item                     | Shows                                     | Click / scroll                    |
|--------------------------|-------------------------------------------|-----------------------------------|
| Wi-Fi / Ethernet         | Whether you're connected                  | Click: Quick Settings             |
| Volume                   | Current level, or muted                   | Scroll: change volume. Click: Quick Settings |
| Battery                  | Charge level; green with a bolt when charging | Click: Quick Settings         |
| Clock                    | Time and date, in your Windows format     | Click: notifications and calendar |
| Bell                     | Notifications                             | Click: Notification Center        |

Hover over any item for details, such as the network name or the battery time left.

---

## Configuration

Everything is set in **`MacDock.ini`**, next to the exe. Edit it in Notepad, save, and run
`MacDock.exe` again. Starting it while it's already running restarts it with the new
settings.

### Choosing your apps

List one app per line under `[Apps]`, in the order you want them:

```ini
[Apps]
File Explorer
Microsoft Store
Telegram
Visual Studio Code
C:\Tools\SomeApp.exe
```

Each line is either:

- the app's name **exactly as it appears in the Start menu**, or
- a full path to an `.exe` or `.lnk` file.

To see the exact names of every app installed, run this in PowerShell:

```powershell
Get-StartApps | Sort-Object Name
```

### Settings

| Setting           | Default | What it does                                                        |
|-------------------|---------|---------------------------------------------------------------------|
| `IconSize`        | `44`    | Icon size in pixels when not magnified                              |
| `Magnification`   | `1.6`   | How much the hovered icon grows. `1` turns magnification off        |
| `BottomGap`       | `6`     | Space between the dock and the bottom of the screen                 |
| `AutoHideDock`    | `true`  | Hide the dock until the mouse touches the bottom edge               |
| `HideTaskbar`     | `true`  | Hide the Windows taskbar while the dock runs                        |
| `ShowSystemTray`  | `true`  | Show Wi-Fi, volume, battery, clock and notifications on the right   |
| `ShowStartButton` | `true`  | Show the Windows logo tile that opens Start                         |
| `ShowRunningApps` | `true`  | Show open apps that aren't in your list, after a divider            |
| `FrostedGlass`    | `true`  | Blurred wallpaper behind the dock. `false` uses plain dark glass    |
| `ReserveSpace`    | `false` | Only when `AutoHideDock=false`: maximised windows stop above the dock |

---

## Start it automatically when you sign in

1. Press **Win + R**, type `shell:startup` and press Enter.
2. Right-click `MacDock.exe` > **Show more options** > **Create shortcut**, then move the
   shortcut into the folder that opened.

To stop it starting automatically, delete that shortcut.

---

## Quitting and removing

- **Quit:** right-click the dock > **Quit Dock**, or run `MacDock.exe --quit`.
  The Windows taskbar comes back exactly as it was before the dock started.
- **Remove:** quit it, delete the startup shortcut if you made one, and delete the folder.
  Mac Dock doesn't install anything or leave files elsewhere.

### Command-line options

| Option             | What it does                                     |
|--------------------|--------------------------------------------------|
| *(none)*           | Start the dock, or restart it if already running |
| `--quit`           | Close the running dock                           |
| `--config <file>`  | Use a different settings file                    |

---

## Troubleshooting

**The Windows taskbar didn't come back.** This can happen if the dock was force-closed
(for example from Task Manager) instead of quit. Run `MacDock.exe --quit`, which shows the
taskbar again. If it's still auto-hiding, turn that off in **Settings > Personalization >
Taskbar > Taskbar behaviors > Automatically hide the taskbar**.

**An app is missing from the dock.** Its name in `MacDock.ini` probably doesn't match the
Start menu. Check `MacDock.log` next to the exe, which lists any names it couldn't find,
and compare with `Get-StartApps`.

**The build fails.** `build.ps1` uses
`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`, which is part of Windows.
Close any running copy of the dock first; the build tries to do this for you.

---

## Known limitations

- Other apps' tray icons (such as Telegram's) aren't shown. Windows 11 doesn't let other
  programs display them.
- Wi-Fi shows connected or not, but not signal strength, because Windows only gives that to
  apps with location permission.
- The dock appears on the main monitor only.

---

## How it works

For anyone reading the code:

- **Window:** a borderless, transparent WPF window across the bottom of the screen. Fully
  transparent areas let clicks pass through to the windows behind, and clicking the dock
  never takes focus away from your current app.
- **Magnification:** each icon's size comes from its distance to the cursor (a cosine
  falloff), measured against the dock's resting layout so it never jitters. The dock is
  shifted so the point under the cursor stays under the cursor as it grows.
- **Apps and windows:** open windows are found with `EnumWindows` and matched to your apps
  by executable path or AppUserModelID, the same ID the Windows taskbar uses to group
  windows.
- **Icons:** loaded at 256 px through the Windows shell (`IShellItemImageFactory`), so they
  stay sharp when magnified.
- **Frosted glass:** the wallpaper is drawn, blurred and tinted once, then clipped to the
  dock's shape every frame.
- **Taskbar:** hidden with `ShowWindow` and set to auto-hide with `SHAppBarMessage` so apps
  get the full screen. The original state is recorded and restored on quit.
- **Tray:** battery from `GetSystemPowerStatus`, volume through Windows Core Audio, network
  status from the network adapters and Network List Manager.

### Project structure

```
MacDock/
├── MacDock.exe          compiled dock (created by build.ps1, not stored in git)
├── MacDock.ini          your apps and settings
├── build.ps1            compiles src\ into MacDock.exe
├── src/
│   ├── MacDock.cs       the dock: window, animation, app tracking, tray
│   ├── Program.cs       startup: reads MacDock.ini and finds the apps
│   └── MacDock.ico      app icon
├── docs/screenshots/    images used in this README
└── old/                 earlier PowerShell versions of the dock
```

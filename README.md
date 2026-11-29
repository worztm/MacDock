# Mac Dock

A macOS-style dock for Windows 11: frosted glass, magnifying icons, running-app indicators,
and a tray on the right with Wi-Fi, volume, battery, clock and notifications.

It is **not installed**. Nothing runs until you start `MacDock.exe` yourself.

`MacDock.exe` isn't stored in the repository. After cloning, build it once (see [Rebuild](#rebuild)).

## Use it

| To...                         | Do this                                                        |
|-------------------------------|----------------------------------------------------------------|
| Start the dock                | Double-click `MacDock.exe`                                     |
| Show it                       | Push the mouse to the bottom edge of the screen                |
| Quit                          | Right-click the dock > **Quit Dock**, or run `MacDock.exe --quit` |
| Change apps or settings       | Edit `MacDock.ini`, then start `MacDock.exe` again (it restarts) |
| Start it every time you sign in | Press Win+R, type `shell:startup`, and put a shortcut to `MacDock.exe` in that folder |

While it runs it hides the Windows taskbar. When it quits, the taskbar comes back exactly
as it was before the dock started.

In the dock: click an app to open it, switch to it, or minimise it; right-click for its
windows, **New window** and **Close**. In the tray: click Wi-Fi, volume or battery for
Quick Settings, the clock or bell for notifications, and scroll on the volume icon to
change the volume.

## Files

| File               | What it is                                                         |
|--------------------|--------------------------------------------------------------------|
| `MacDock.exe`      | The compiled dock                                                  |
| `MacDock.ini`      | Your apps and settings                                             |
| `MacDock.log`      | Errors, if any (created only when something goes wrong)           |
| `src\MacDock.cs`   | The dock itself: window, animation, app tracking, tray             |
| `src\Program.cs`   | Startup: reads `MacDock.ini` and finds the apps                    |
| `src\MacDock.ico`  | App icon                                                           |
| `build.ps1`        | Rebuilds `MacDock.exe` from `src`                                  |
| `old\`             | The earlier PowerShell versions of the dock                        |

## Rebuild

Needs nothing extra: it uses the C# compiler that ships with Windows.

```
powershell -ExecutionPolicy Bypass -File build.ps1
```

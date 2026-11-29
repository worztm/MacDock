# mac-dock.ps1 - a macOS-style dock for Windows 11
#
#   Start   : run with -Start   (runs in the background, no window)
#   Quit    : right-click the dock > Quit Dock        (or run this script with -Quit)
#   Startup : run with -Install to start the dock every time you sign in (no window)
#   Undo    : run with -Uninstall to remove it from startup, close it and bring the taskbar back
#
#   The dock hides itself; push the mouse to the bottom edge of the screen to show it.
#   Click an app to open it, switch to it, or minimise it. Right-click for windows and options.
#   On the right: Wi-Fi, volume (scroll to change), battery, clock and notifications.
#   Running the script again restarts the dock with your new settings.

param([switch]$Quit, [switch]$Install, [switch]$Uninstall, [switch]$Start)

# =============================== YOUR APPS ===============================
# Add, remove or reorder. Use the app name exactly as it appears in the
# Start menu, or a full path to an .exe or .lnk file, e.g. 'C:\Tools\App.exe'
$DockApps = @(
    'File Explorer'
    'Microsoft Store'
    'Terminal'
    'Telegram'
    'Visual Studio Code'
    'Helium'
    'WPS Office'
    'Discord'
)

# ============================= LOOK AND FEEL =============================
$IconSize        = 44      # icon tile size at rest (pixels)
$Magnification   = 1.6     # how much the hovered icon grows (1 = off)
$BottomGap       = 6       # space between the dock and the bottom of the screen
$AutoHideDock    = $true   # hide the dock until the mouse touches the bottom edge
$HideTaskbar     = $true   # hide the Windows taskbar completely (apps get the full screen)
$ShowSystemTray  = $true   # Wi-Fi, volume, battery, clock and notifications on the right
$ShowStartButton = $true   # Windows logo tile that opens the Start menu
$ShowRunningApps = $true   # open apps that aren't in the list appear after a divider
$FrostedGlass    = $true   # blurred wallpaper behind the dock
$ReserveSpace    = $false  # only when AutoHideDock is off: maximised windows stop above the dock

# =========================================================================

$psExe = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'

# WPF needs Windows PowerShell in STA mode - relaunch if we're in something else
if ($PSVersionTable.PSEdition -eq 'Core' -or [Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $argList = @('-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
    foreach ($s in 'Quit', 'Install', 'Uninstall', 'Start') { if ((Get-Variable $s -ValueOnly).IsPresent) { $argList += "-$s" } }
    & $psExe @argList
    return
}

$ErrorActionPreference = 'Stop'
$dataDir     = Join-Path $env:LOCALAPPDATA 'MacDock'
$logFile     = Join-Path $dataDir 'dock.log'
$launcherExe = Join-Path $dataDir 'MacDockLauncher.exe'
$startupLnk  = Join-Path ([Environment]::GetFolderPath('Startup')) 'Mac Dock.lnk'
New-Item -ItemType Directory -Force -Path $dataDir | Out-Null

function Write-DockLog([string]$Message) {
    try { "{0} {1}" -f (Get-Date -Format s), $Message | Out-File -FilePath $logFile -Append -Encoding utf8 } catch { }
}

# ------------------------------------------------------------------------
# The dock itself (compiled once and cached in %LOCALAPPDATA%\MacDock)
# ------------------------------------------------------------------------
$source = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;

namespace MacDock
{
    public class AppSpec
    {
        public string Name;
        public string Launch;   // path, or shell:AppsFolder\<AppID>
        public string Icon;     // shell parsing name used for the icon
        public string Exe;      // exe used to spot the app's windows
        public string Aumid;    // AppUserModelID used to spot the app's windows
    }

    public class DockSettings
    {
        public double IconSize = 44;
        public double Magnification = 1.6;
        public double Spread = 2.5;
        public double BottomGap = 6;
        public bool AutoHideDock = true;
        public bool HideTaskbar = true;
        public bool ShowTray = true;
        public bool ReserveSpace = false;
        public bool ShowStartButton = true;
        public bool ShowRunningApps = true;
        public bool FrostedGlass = true;
        public AppSpec[] Apps = new AppSpec[0];
        public string LogFile;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    [StructLayout(LayoutKind.Sequential)]
    public struct APPBARDATA { public int cbSize; public IntPtr hWnd; public uint uCallbackMessage; public uint uEdge; public RECT rc; public IntPtr lParam; }

    [StructLayout(LayoutKind.Sequential)]
    public struct SIZE { public int cx, cy; }

    [StructLayout(LayoutKind.Sequential)]
    public struct POINT { public int X, Y; }

    [StructLayout(LayoutKind.Sequential)]
    public struct BITMAP { public int bmType, bmWidth, bmHeight, bmWidthBytes; public ushort bmPlanes, bmBitsPixel; public IntPtr bmBits; }

    [StructLayout(LayoutKind.Sequential)]
    public struct BITMAPINFOHEADER { public int biSize, biWidth, biHeight; public ushort biPlanes, biBitCount; public int biCompression, biSizeImage, biXPelsPerMeter, biYPelsPerMeter, biClrUsed, biClrImportant; }

    [StructLayout(LayoutKind.Sequential)]
    public struct DIBSECTION { public BITMAP dsBm; public BITMAPINFOHEADER dsBmih; public uint dsBitfields0, dsBitfields1, dsBitfields2; public IntPtr dshSection; public uint dsOffset; }

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    public struct PROPERTYKEY { public Guid fmtid; public uint pid; }

    [StructLayout(LayoutKind.Explicit)]
    public struct PROPVARIANT { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; [FieldOffset(16)] public IntPtr p2; }

    [StructLayout(LayoutKind.Sequential)]
    public struct SYSTEM_POWER_STATUS { public byte ACLineStatus, BatteryFlag, BatteryLifePercent, SystemStatusFlag; public int BatteryLifeTime, BatteryFullLifeTime; }

    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IShellItemImageFactory
    {
        [PreserveSig] int GetImage(SIZE size, int flags, out IntPtr phbm);
    }

    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IShellItem
    {
        void BindToHandler(IntPtr pbc, [In] ref Guid bhid, [In] ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, out IntPtr ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IPropertyStore
    {
        [PreserveSig] int GetCount(out uint cProps);
        [PreserveSig] int GetAt(uint iProp, out PROPERTYKEY pkey);
        [PreserveSig] int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
        [PreserveSig] int SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
        [PreserveSig] int Commit();
    }

    // ---- Core Audio (master volume) ----
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    internal class MMDeviceEnumeratorCo { }

    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(int dataFlow, int stateMask, out IntPtr devices);
        [PreserveSig] int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IMMDevice
    {
        [PreserveSig] int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object iface);
    }

    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IAudioEndpointVolume
    {
        [PreserveSig] int RegisterControlChangeNotify(IntPtr notify);
        [PreserveSig] int UnregisterControlChangeNotify(IntPtr notify);
        [PreserveSig] int GetChannelCount(out uint count);
        [PreserveSig] int SetMasterVolumeLevel(float level, ref Guid ctx);
        [PreserveSig] int SetMasterVolumeLevelScalar(float level, ref Guid ctx);
        [PreserveSig] int GetMasterVolumeLevel(out float level);
        [PreserveSig] int GetMasterVolumeLevelScalar(out float level);
        [PreserveSig] int SetChannelVolumeLevel(uint ch, float level, ref Guid ctx);
        [PreserveSig] int SetChannelVolumeLevelScalar(uint ch, float level, ref Guid ctx);
        [PreserveSig] int GetChannelVolumeLevel(uint ch, out float level);
        [PreserveSig] int GetChannelVolumeLevelScalar(uint ch, out float level);
        [PreserveSig] int SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, ref Guid ctx);
        [PreserveSig] int GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }

    internal static class Audio
    {
        static IAudioEndpointVolume _vol;
        static DateTime _acquired;

        static IAudioEndpointVolume Get()
        {
            if (_vol != null && (DateTime.Now - _acquired).TotalSeconds < 5) return _vol;
            try
            {
                if (_vol != null) { Marshal.ReleaseComObject(_vol); _vol = null; }
                var en = (IMMDeviceEnumerator)new MMDeviceEnumeratorCo();
                IMMDevice dev;
                if (en.GetDefaultAudioEndpoint(0 /* render */, 1 /* multimedia */, out dev) != 0 || dev == null) { Marshal.ReleaseComObject(en); return null; }
                Guid iid = typeof(IAudioEndpointVolume).GUID;
                object o;
                int hr = dev.Activate(ref iid, 23 /* CLSCTX_ALL */, IntPtr.Zero, out o);
                Marshal.ReleaseComObject(dev);
                Marshal.ReleaseComObject(en);
                if (hr != 0 || o == null) return null;
                _vol = (IAudioEndpointVolume)o;
                _acquired = DateTime.Now;
                return _vol;
            }
            catch { _vol = null; return null; }
        }

        public static bool TryGet(out float level, out bool muted)
        {
            level = 0; muted = false;
            try
            {
                IAudioEndpointVolume v = Get();
                if (v == null) return false;
                if (v.GetMasterVolumeLevelScalar(out level) != 0) return false;
                v.GetMute(out muted);
                return true;
            }
            catch { _vol = null; return false; }
        }

        public static void Nudge(float delta)
        {
            try
            {
                IAudioEndpointVolume v = Get();
                if (v == null) return;
                float l;
                v.GetMasterVolumeLevelScalar(out l);
                l = Math.Max(0f, Math.Min(1f, l + delta));
                Guid g = Guid.Empty;
                v.SetMasterVolumeLevelScalar(l, ref g);
                v.SetMute(l <= 0f, ref g);
            }
            catch { _vol = null; }
        }
    }

    public static class Native
    {
        public const int GWL_STYLE = -16, GWL_EXSTYLE = -20;
        public const long WS_EX_NOACTIVATE = 0x08000000, WS_EX_TOOLWINDOW = 0x80, WS_EX_APPWINDOW = 0x40000, WS_CAPTION = 0x00C00000;
        public const uint ABM_NEW = 0, ABM_REMOVE = 1, ABM_QUERYPOS = 2, ABM_SETPOS = 3, ABM_GETSTATE = 4, ABM_SETSTATE = 10, ABE_BOTTOM = 3;
        public static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);

        public delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);

        [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
        [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
        [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h, uint cmd);
        [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint flags);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern IntPtr GetWindowLongPtr64(IntPtr h, int i);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] static extern IntPtr GetWindowLong32(IntPtr h, int i);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] static extern IntPtr SetWindowLongPtr64(IntPtr h, int i, IntPtr v);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongW")] static extern IntPtr SetWindowLong32(IntPtr h, int i, IntPtr v);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextLength(IntPtr h);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder sb, int max);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder sb, int max);
        [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
        [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
        [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
        [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
        [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
        [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
        [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern uint RegisterWindowMessage(string s);
        [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
        [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
        [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
        [DllImport("kernel32.dll")] public static extern bool GetSystemPowerStatus(out SYSTEM_POWER_STATUS s);
        [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int val, int size);
        [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
        [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool QueryFullProcessImageName(IntPtr h, uint flags, StringBuilder sb, ref uint size);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern int GetApplicationUserModelId(IntPtr h, ref uint len, StringBuilder sb);
        [DllImport("shell32.dll")] public static extern int SHGetPropertyStoreForWindow(IntPtr h, ref Guid iid, out IPropertyStore store);
        [DllImport("shell32.dll")] public static extern UIntPtr SHAppBarMessage(uint msg, ref APPBARDATA data);
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, EntryPoint = "SHCreateItemFromParsingName")]
        public static extern int CreateImageFactory(string path, IntPtr pbc, [In] ref Guid riid, out IShellItemImageFactory ppv);
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, EntryPoint = "SHCreateItemFromParsingName")]
        public static extern int CreateShellItem(string path, IntPtr pbc, [In] ref Guid riid, out IShellItem ppv);
        [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr h);
        [DllImport("gdi32.dll")] public static extern int GetObject(IntPtr h, int size, out DIBSECTION ds);
        [DllImport("ole32.dll")] public static extern int PropVariantClear(ref PROPVARIANT pv);

        public static long GetWindowLong(IntPtr h, int i)
        {
            return IntPtr.Size == 8 ? GetWindowLongPtr64(h, i).ToInt64() : GetWindowLong32(h, i).ToInt64();
        }

        public static void SetWindowLong(IntPtr h, int i, long v)
        {
            if (IntPtr.Size == 8) SetWindowLongPtr64(h, i, new IntPtr(v)); else SetWindowLong32(h, i, new IntPtr((int)v));
        }

        public static string GetTitle(IntPtr h)
        {
            var sb = new StringBuilder(512);
            GetWindowText(h, sb, sb.Capacity);
            return sb.ToString();
        }

        public static string GetClass(IntPtr h)
        {
            var sb = new StringBuilder(128);
            GetClassName(h, sb, sb.Capacity);
            return sb.ToString();
        }

        public static string ProcessPath(uint pid)
        {
            IntPtr hp = OpenProcess(0x1000, false, pid);
            if (hp == IntPtr.Zero) return null;
            try
            {
                var sb = new StringBuilder(1024);
                uint n = (uint)sb.Capacity;
                return QueryFullProcessImageName(hp, 0, sb, ref n) ? sb.ToString() : null;
            }
            finally { CloseHandle(hp); }
        }

        public static string ProcessAumid(uint pid)
        {
            IntPtr hp = OpenProcess(0x1000, false, pid);
            if (hp == IntPtr.Zero) return null;
            try
            {
                var sb = new StringBuilder(512);
                uint n = (uint)sb.Capacity;
                return GetApplicationUserModelId(hp, ref n, sb) == 0 ? sb.ToString() : null;
            }
            catch { return null; }
            finally { CloseHandle(hp); }
        }

        public static string WindowAumid(IntPtr h)
        {
            IPropertyStore ps = null;
            try
            {
                Guid iid = typeof(IPropertyStore).GUID;
                if (SHGetPropertyStoreForWindow(h, ref iid, out ps) != 0 || ps == null) return null;
                var key = new PROPERTYKEY { fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"), pid = 5 };
                PROPVARIANT v;
                if (ps.GetValue(ref key, out v) != 0) return null;
                string s = v.vt == 31 ? Marshal.PtrToStringUni(v.p) : null;
                PropVariantClear(ref v);
                return string.IsNullOrEmpty(s) ? null : s;
            }
            catch { return null; }
            finally { if (ps != null) Marshal.ReleaseComObject(ps); }
        }

        public static string DisplayName(string parsingName)
        {
            IShellItem si = null;
            try
            {
                Guid iid = typeof(IShellItem).GUID;
                if (CreateShellItem(parsingName, IntPtr.Zero, ref iid, out si) != 0 || si == null) return null;
                IntPtr p;
                si.GetDisplayName(0, out p);
                string s = Marshal.PtrToStringUni(p);
                Marshal.FreeCoTaskMem(p);
                return s;
            }
            catch { return null; }
            finally { if (si != null) Marshal.ReleaseComObject(si); }
        }

        // High-resolution icon for any shell item (exe, lnk, shell:AppsFolder\..., folder)
        public static BitmapSource LoadIcon(string parsingName, int size)
        {
            if (string.IsNullOrEmpty(parsingName)) return null;
            IShellItemImageFactory f = null;
            IntPtr hbm = IntPtr.Zero;
            try
            {
                Guid iid = typeof(IShellItemImageFactory).GUID;
                if (CreateImageFactory(parsingName, IntPtr.Zero, ref iid, out f) != 0 || f == null) return null;
                SIZE sz; sz.cx = size; sz.cy = size;
                if (f.GetImage(sz, 0x4 /* SIIGBF_ICONONLY */, out hbm) != 0 || hbm == IntPtr.Zero) return null;

                DIBSECTION ds;
                if (GetObject(hbm, Marshal.SizeOf(typeof(DIBSECTION)), out ds) == 0 || ds.dsBm.bmBits == IntPtr.Zero || ds.dsBm.bmBitsPixel != 32)
                {
                    BitmapSource b = Imaging.CreateBitmapSourceFromHBitmap(hbm, IntPtr.Zero, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
                    b.Freeze();
                    return b;
                }

                int w = ds.dsBm.bmWidth, h = Math.Abs(ds.dsBm.bmHeight), stride = ds.dsBm.bmWidthBytes;
                byte[] px = new byte[stride * h];
                Marshal.Copy(ds.dsBm.bmBits, px, 0, px.Length);
                if (ds.dsBmih.biHeight > 0)
                {
                    byte[] row = new byte[stride];
                    for (int y = 0; y < h / 2; y++)
                    {
                        Buffer.BlockCopy(px, y * stride, row, 0, stride);
                        Buffer.BlockCopy(px, (h - 1 - y) * stride, px, y * stride, stride);
                        Buffer.BlockCopy(row, 0, px, (h - 1 - y) * stride, stride);
                    }
                }

                bool anyAlpha = false, straight = false;
                for (int i = 0; i < px.Length; i += 4)
                {
                    byte a = px[i + 3];
                    if (a != 0) anyAlpha = true;
                    if (px[i] > a || px[i + 1] > a || px[i + 2] > a) straight = true;
                }
                if (!anyAlpha) { for (int i = 3; i < px.Length; i += 4) px[i] = 255; straight = false; }

                BitmapSource src = BitmapSource.Create(w, h, 96, 96, straight ? PixelFormats.Bgra32 : PixelFormats.Pbgra32, null, px, stride);

                // Old apps only ship small icons and the shell centres them in a big empty canvas: crop to the artwork.
                int minX = w, minY = h, maxX = -1, maxY = -1;
                for (int y = 0; y < h; y++)
                    for (int x = 0; x < w; x++)
                        if (px[y * stride + x * 4 + 3] > 12)
                        {
                            if (x < minX) minX = x; if (x > maxX) maxX = x;
                            if (y < minY) minY = y; if (y > maxY) maxY = y;
                        }
                if (maxX >= 0)
                {
                    int side = Math.Max(maxX - minX + 1, maxY - minY + 1);
                    if (side < w * 0.7)
                    {
                        side = side + (int)(side * 0.08) + 2;
                        int cx = (minX + maxX + 1) / 2, cy = (minY + maxY + 1) / 2;
                        int x0 = Math.Max(0, cx - side / 2), y0 = Math.Max(0, cy - side / 2);
                        int cw = Math.Min(side, w - x0), ch = Math.Min(side, h - y0);
                        src = new CroppedBitmap(src, new Int32Rect(x0, y0, cw, ch));
                    }
                }
                src.Freeze();
                return src;
            }
            catch { return null; }
            finally
            {
                if (hbm != IntPtr.Zero) DeleteObject(hbm);
                if (f != null) Marshal.ReleaseComObject(f);
            }
        }

        public static bool GetTaskbarAutoHide()
        {
            var d = new APPBARDATA();
            d.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
            return (SHAppBarMessage(ABM_GETSTATE, ref d).ToUInt64() & 1) != 0;
        }

        public static void SetTaskbarAutoHide(bool on)
        {
            var d = new APPBARDATA();
            d.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
            d.hWnd = FindWindow("Shell_TrayWnd", null);
            d.lParam = new IntPtr(on ? 3 : 2); // ABS_AUTOHIDE | ABS_ALWAYSONTOP
            SHAppBarMessage(ABM_SETSTATE, ref d);
        }

        // Show or hide the Windows taskbar on every monitor
        public static void SetTaskbarsVisible(bool show)
        {
            ToggleWindow(FindWindow("Shell_TrayWnd", null), show);
            IntPtr s = IntPtr.Zero;
            while ((s = FindWindowEx(IntPtr.Zero, s, "Shell_SecondaryTrayWnd", null)) != IntPtr.Zero) ToggleWindow(s, show);
        }

        static void ToggleWindow(IntPtr h, bool show)
        {
            if (h == IntPtr.Zero) return;
            bool visible = IsWindowVisible(h);
            if (show && !visible) ShowWindow(h, 8 /* SW_SHOWNA */);
            else if (!show && visible) ShowWindow(h, 0 /* SW_HIDE */);
        }

        public static void Focus(IntPtr h)
        {
            if (IsIconic(h)) ShowWindow(h, 9 /* SW_RESTORE */);
            if (SetForegroundWindow(h)) return;
            uint pid;
            uint fgThread = GetWindowThreadProcessId(GetForegroundWindow(), out pid);
            uint me = GetCurrentThreadId();
            AttachThreadInput(me, fgThread, true);
            BringWindowToTop(h);
            SetForegroundWindow(h);
            AttachThreadInput(me, fgThread, false);
        }

        public static void TapKeys(params byte[] keys)
        {
            foreach (byte k in keys) keybd_event(k, 0, 0, UIntPtr.Zero);
            for (int i = keys.Length - 1; i >= 0; i--) keybd_event(keys[i], 0, 2, UIntPtr.Zero);
        }
    }

    internal class WinInfo
    {
        public IntPtr Hwnd;
        public uint Pid;
        public string Exe;
        public string Aumid;
        public bool Packaged;
    }

    internal class DockItem
    {
        public AppSpec Spec;
        public string Key;
        public bool IsStart, IsDivider, IsPinned;
        public ImageSource IconSource;
        public List<IntPtr> Windows = new List<IntPtr>();
        public bool Running, Active;
        public DateTime LaunchUntil = DateTime.MinValue;
        public Grid Host;
        public ScaleTransform Scale;
        public TranslateTransform Move, Bounce;
        public Border Press, Indicator;
        public SolidColorBrush IndicatorBrush;
        public Rectangle Line;
        public double S = 1, Appear = 1, TargetAppear = 1, Run, Act;
        public double BaseW, RestW, MagW, Center, SlotL, SlotR;
        public string Name { get { return Spec != null && Spec.Name != null ? Spec.Name : ""; } }
    }

    public class Dock
    {
        const string MutexName = "Local\\MacDock.Instance";
        const string QuitName = "Local\\MacDock.Quit";
        const string IconFont = "Segoe Fluent Icons, Segoe MDL2 Assets";
        const string TextFont = "Segoe UI Variable Text, Segoe UI";

        readonly DockSettings _cfg;
        Window _win;
        Canvas _root;
        IntPtr _hwnd;
        readonly List<DockItem> _items = new List<DockItem>();
        DockItem _divider;
        double _T, _TM, _pitch, _padX, _padTop, _padBottom, _barH, _barR;
        double _winW, _winH, _screenH, _barTop, _barBottom, _baseline, _hideDist;
        double _dpi = 1;
        Border _shadow, _bar, _ring, _label;
        Image _frostImg;
        RectangleGeometry _frostClip, _trayClip;
        Rectangle _hoverZone, _bottomZone, _trigger;
        TranslateTransform _slide;
        TextBlock _labelText;
        object _labelKey;
        DockItem _hovered, _pressed;
        double _labelOp, _labelCx, _labelBottom, _mouseX, _showT, _barLeft, _barWidth;
        bool _hover, _anchor, _animating, _menuOpen, _fullscreen, _abRegistered, _quitting;
        DateTime _holdUntil = DateTime.MinValue, _lastInside = DateTime.MinValue;
        DispatcherTimer _hoverTimer;
        TimeSpan _lastRender;
        uint _abMsg, _tbCreatedMsg;
        Color _accent, _gray;
        Brush _tileBg, _tileBorder;
        DispatcherTimer _poll, _topmost;
        int _pollCount;
        readonly Dictionary<IntPtr, WinInfo> _cache = new Dictionary<IntPtr, WinInfo>();
        static int _logCount;

        // system tray pill
        Border _trayBar, _trayShadow, _trayRing, _batCell;
        Rectangle _trayZone;
        Rect _trayRect = Rect.Empty;
        TextBlock _netGlyph, _volGlyph, _batBolt, _batText, _timeText, _dateText;
        Border _batFill;
        FrameworkElement _trayHoverEl;
        Func<string> _trayHoverFunc;
        readonly List<KeyValuePair<FrameworkElement, Action>> _trayGroups = new List<KeyValuePair<FrameworkElement, Action>>();
        bool _trayPress;
        string _netTip = "Network", _batTip = "Battery", _fmtTime, _fmtDate, _fmtLong;
        float _volLevel;
        bool _volMute, _volOk;
        object _nlm;
        static readonly Brush TrayFg = Freeze(new SolidColorBrush(Color.FromRgb(0xF4, 0xF4, 0xF6)));
        static readonly Brush TrayDim = Freeze(new SolidColorBrush(Color.FromArgb(0xB8, 0xFF, 0xFF, 0xFF)));
        static readonly Brush HoverBg = Freeze(new SolidColorBrush(Color.FromArgb(0x22, 0xFF, 0xFF, 0xFF)));
        static readonly Brush PressBg = Freeze(new SolidColorBrush(Color.FromArgb(0x38, 0xFF, 0xFF, 0xFF)));
        static readonly Brush BatGreen = Freeze(new SolidColorBrush(Color.FromRgb(0x34, 0xC7, 0x59)));
        static readonly Brush BatRed = Freeze(new SolidColorBrush(Color.FromRgb(0xFF, 0x45, 0x3A)));

        Dock(DockSettings cfg) { _cfg = cfg; }

        // ------------------------------------------------------------------ entry points

        public static void Run(DockSettings cfg)
        {
            var mutex = new Mutex(false, MutexName);
            var quit = new EventWaitHandle(false, EventResetMode.AutoReset, QuitName);
            bool owned = Take(mutex, 0);
            if (!owned) { quit.Set(); owned = Take(mutex, 10000); }   // ask the running dock to close, then take over
            if (!owned) throw new InvalidOperationException("Another Mac Dock is running and did not close.");
            quit.Reset();
            try
            {
                Application app = Application.Current ?? new Application();
                app.ShutdownMode = ShutdownMode.OnExplicitShutdown;
                app.DispatcherUnhandledException += delegate(object s, DispatcherUnhandledExceptionEventArgs e)
                {
                    Log(cfg, e.Exception.ToString());
                    e.Handled = true;
                };
                var dock = new Dock(cfg);
                AppDomain.CurrentDomain.ProcessExit += delegate
                {
                    dock.UnregisterAppBar();
                    if (cfg.HideTaskbar) Native.SetTaskbarsVisible(true);
                };
                var waiter = new Thread(delegate()
                {
                    quit.WaitOne();
                    try { app.Dispatcher.BeginInvoke(new Action(dock.Quit)); } catch { }
                });
                waiter.IsBackground = true;
                waiter.Start();
                dock.Start();
                app.Run();
            }
            finally
            {
                try { mutex.ReleaseMutex(); } catch { }
            }
        }

        public static bool SignalQuit()
        {
            EventWaitHandle e;
            if (!EventWaitHandle.TryOpenExisting(QuitName, out e)) return false;
            e.Set();
            return true;
        }

        static bool Take(Mutex m, int ms)
        {
            try { return m.WaitOne(ms); } catch (AbandonedMutexException) { return true; }
        }

        static void Log(DockSettings cfg, string msg)
        {
            if (cfg == null || cfg.LogFile == null || _logCount > 200) return;
            _logCount++;
            try { File.AppendAllText(cfg.LogFile, DateTime.Now.ToString("s") + " " + msg + Environment.NewLine); } catch { }
        }

        // ------------------------------------------------------------------ setup

        void Start()
        {
            _T = Math.Max(24, _cfg.IconSize);
            _TM = Math.Ceiling(_T * Math.Max(1, _cfg.Magnification));
            _pitch = Math.Round(_T * 1.27);
            _padX = Math.Round(_T * 0.32);
            _padTop = Math.Round(_T * 0.22);
            _padBottom = Math.Round(_T * 0.30);
            _barH = _padTop + _T + _padBottom;
            _barR = Math.Round(_barH * 0.32);
            _accent = ReadAccent();
            _gray = Color.FromArgb(0xA0, 0xFF, 0xFF, 0xFF);
            _tileBg = Freeze(Vertical(Color.FromRgb(0xFD, 0xFD, 0xFE), Color.FromRgb(0xE4, 0xE4, 0xEA)));
            _tileBorder = Freeze(Vertical(Color.FromArgb(0xFF, 0xFF, 0xFF, 0xFF), Color.FromArgb(0x38, 0x00, 0x00, 0x00)));
            _slide = new TranslateTransform();

            LoadStyles();
            BuildWindow();
            if (_cfg.ShowTray) BuildTray();
            if (_cfg.ShowStartButton) AddItem(MakeStart());
            if (_cfg.Apps != null)
                foreach (AppSpec spec in _cfg.Apps)
                    if (spec != null) AddItem(MakePinned(spec));
            _divider = new DockItem();
            _divider.IsDivider = true;
            _divider.IsPinned = true;
            _divider.Appear = 0;
            _divider.TargetAppear = 0;
            _divider.BaseW = Math.Round(_T * 0.45);
            AddItem(_divider);

            Relayout();
            _showT = _cfg.AutoHideDock ? 0 : 1;
            _holdUntil = DateTime.Now.AddSeconds(2.5);   // show briefly at start, then tuck away
            _win.Show();
            Poll();
            RefreshTray(true);
            _poll = new DispatcherTimer(TimeSpan.FromMilliseconds(400), DispatcherPriority.Background, delegate { Poll(); }, _win.Dispatcher);
            _topmost = new DispatcherTimer(TimeSpan.FromMilliseconds(1200), DispatcherPriority.Background, delegate { KeepOnTop(); }, _win.Dispatcher);
            Later(2600, Kick);
            Kick();
        }

        void BuildWindow()
        {
            _win = new Window();
            _win.Title = "Mac Dock";
            _win.WindowStyle = WindowStyle.None;
            _win.AllowsTransparency = true;
            _win.Background = Brushes.Transparent;
            _win.Topmost = true;
            _win.ShowInTaskbar = false;
            _win.ShowActivated = false;
            _win.ResizeMode = ResizeMode.NoResize;
            _win.Focusable = false;
            _win.WindowStartupLocation = WindowStartupLocation.Manual;
            TextOptions.SetTextRenderingMode(_win, TextRenderingMode.Grayscale);

            _root = new Canvas();
            _win.Content = _root;

            var zone = Freeze(new SolidColorBrush(Color.FromArgb(1, 0, 0, 0)));   // invisible but catches the mouse
            _trigger = new Rectangle();
            _trigger.Fill = zone;
            Panel.SetZIndex(_trigger, 0);
            _root.Children.Add(_trigger);
            _bottomZone = new Rectangle();
            _bottomZone.Fill = zone;
            _bottomZone.RenderTransform = _slide;
            Panel.SetZIndex(_bottomZone, 0);
            _root.Children.Add(_bottomZone);
            _hoverZone = new Rectangle();
            _hoverZone.Fill = zone;
            _hoverZone.Visibility = Visibility.Collapsed;
            _hoverZone.RenderTransform = _slide;
            Panel.SetZIndex(_hoverZone, 0);
            _root.Children.Add(_hoverZone);

            _shadow = MakeShadow();
            _root.Children.Add(_shadow);

            _frostImg = new Image();
            _frostImg.Stretch = Stretch.Fill;
            _frostClip = new RectangleGeometry(Rect.Empty, _barR, _barR);
            _trayClip = new RectangleGeometry(Rect.Empty, _barR, _barR);
            var clip = new GeometryGroup();
            clip.Children.Add(_frostClip);
            clip.Children.Add(_trayClip);
            var frostHost = new Canvas();
            frostHost.IsHitTestVisible = false;
            frostHost.Clip = clip;
            frostHost.Children.Add(_frostImg);
            Panel.SetZIndex(frostHost, 2);
            _root.Children.Add(frostHost);

            _bar = MakeGlass(null);
            _root.Children.Add(_bar);
            _ring = MakeRing();
            _root.Children.Add(_ring);

            _labelText = new TextBlock();
            _labelText.FontFamily = new FontFamily(TextFont);
            _labelText.FontSize = 12.5;
            _labelText.Foreground = TrayFg;
            _label = new Border();
            _label.Child = _labelText;
            _label.Padding = new Thickness(10, 4, 10, 5);
            _label.CornerRadius = new CornerRadius(7);
            _label.Background = Freeze(new SolidColorBrush(Color.FromArgb(0xF0, 0x28, 0x28, 0x2D)));
            _label.BorderBrush = Freeze(new SolidColorBrush(Color.FromArgb(0x33, 0xFF, 0xFF, 0xFF)));
            _label.BorderThickness = new Thickness(1);
            _label.Effect = new DropShadowEffect { BlurRadius = 12, ShadowDepth = 3, Direction = 270, Opacity = 0.4, Color = Colors.Black };
            _label.Opacity = 0;
            _label.IsHitTestVisible = false;
            Panel.SetZIndex(_label, 100);
            _root.Children.Add(_label);

            _win.SourceInitialized += OnSourceInitialized;
            _win.MouseMove += OnMouseMove;
            _win.MouseLeave += OnMouseLeave;
            _win.MouseLeftButtonDown += OnLeftDown;
            _win.MouseLeftButtonUp += OnLeftUp;
            _win.MouseRightButtonUp += OnRightUp;
            _win.Closed += delegate { Cleanup(); };
        }

        Border MakeShadow()
        {
            var b = new Border();
            b.CornerRadius = new CornerRadius(_barR);
            b.IsHitTestVisible = false;
            b.RenderTransform = _slide;
            b.Effect = new DropShadowEffect { BlurRadius = 34, ShadowDepth = 8, Direction = 270, Opacity = 0.55, Color = Colors.Black };
            Panel.SetZIndex(b, 1);
            return b;
        }

        Border MakeGlass(UIElement content)
        {
            var b = new Border();
            b.CornerRadius = new CornerRadius(_barR);
            b.BorderThickness = new Thickness(1);
            b.BorderBrush = Freeze(Vertical(Color.FromArgb(0x50, 0xFF, 0xFF, 0xFF), Color.FromArgb(0x16, 0xFF, 0xFF, 0xFF)));
            b.RenderTransform = _slide;
            var grid = new Grid();
            var sheen = new Border();
            sheen.CornerRadius = new CornerRadius(Math.Max(0, _barR - 1));
            sheen.IsHitTestVisible = false;
            sheen.Background = Freeze(new LinearGradientBrush(new GradientStopCollection {
                new GradientStop(Color.FromArgb(0x1C, 0xFF, 0xFF, 0xFF), 0),
                new GradientStop(Color.FromArgb(0x00, 0xFF, 0xFF, 0xFF), 0.6) }, 90));
            grid.Children.Add(sheen);
            if (content != null) grid.Children.Add(content);
            b.Child = grid;
            Panel.SetZIndex(b, 3);
            return b;
        }

        Border MakeRing()
        {
            var b = new Border();
            b.CornerRadius = new CornerRadius(_barR + 1);
            b.BorderThickness = new Thickness(1);
            b.BorderBrush = Freeze(new SolidColorBrush(Color.FromArgb(0x5A, 0, 0, 0)));
            b.IsHitTestVisible = false;
            b.RenderTransform = _slide;
            Panel.SetZIndex(b, 4);
            return b;
        }

        void LoadStyles()
        {
            const string xaml = @"<ResourceDictionary xmlns='http://schemas.microsoft.com/winfx/2006/xaml/presentation' xmlns:x='http://schemas.microsoft.com/winfx/2006/xaml'>
  <Style TargetType='ContextMenu'>
    <Setter Property='OverridesDefaultStyle' Value='True'/>
    <Setter Property='HasDropShadow' Value='False'/>
    <Setter Property='Template'>
      <Setter.Value>
        <ControlTemplate TargetType='ContextMenu'>
          <Border Margin='12' Padding='5' CornerRadius='10' Background='#F5242428' BorderBrush='#38FFFFFF' BorderThickness='1'>
            <Border.Effect><DropShadowEffect BlurRadius='20' ShadowDepth='6' Direction='270' Opacity='0.5'/></Border.Effect>
            <StackPanel IsItemsHost='True' KeyboardNavigation.DirectionalNavigation='Cycle'/>
          </Border>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style TargetType='MenuItem'>
    <Setter Property='OverridesDefaultStyle' Value='True'/>
    <Setter Property='Foreground' Value='#F2F2F4'/>
    <Setter Property='FontFamily' Value='Segoe UI Variable Text, Segoe UI'/>
    <Setter Property='FontSize' Value='13'/>
    <Setter Property='Template'>
      <Setter.Value>
        <ControlTemplate TargetType='MenuItem'>
          <Border x:Name='Bd' Background='Transparent' CornerRadius='6' Padding='8,6,20,6' MinWidth='210'>
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width='22'/><ColumnDefinition Width='*'/></Grid.ColumnDefinitions>
              <TextBlock x:Name='Check' Text='&#xE73E;' FontFamily='Segoe Fluent Icons, Segoe MDL2 Assets' FontSize='11' VerticalAlignment='Center' Visibility='Hidden'/>
              <ContentPresenter Grid.Column='1' ContentSource='Header' RecognizesAccessKey='False' VerticalAlignment='Center'/>
            </Grid>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property='IsHighlighted' Value='True'><Setter TargetName='Bd' Property='Background' Value='#26FFFFFF'/></Trigger>
            <Trigger Property='IsChecked' Value='True'><Setter TargetName='Check' Property='Visibility' Value='Visible'/></Trigger>
            <Trigger Property='IsEnabled' Value='False'><Setter Property='Foreground' Value='#80FFFFFF'/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
  <Style x:Key='{x:Static MenuItem.SeparatorStyleKey}' TargetType='Separator'>
    <Setter Property='OverridesDefaultStyle' Value='True'/>
    <Setter Property='Template'>
      <Setter.Value>
        <ControlTemplate TargetType='Separator'><Border Height='1' Margin='10,5' Background='#26FFFFFF'/></ControlTemplate>
      </Setter.Value>
    </Setter>
  </Style>
</ResourceDictionary>";
            try
            {
                var dict = (ResourceDictionary)XamlReader.Parse(xaml);
                Application.Current.Resources.MergedDictionaries.Add(dict);
            }
            catch (Exception ex) { Log(_cfg, "Menu style failed: " + ex.Message); }
        }

        void Relayout()
        {
            _winW = SystemParameters.PrimaryScreenWidth;
            _screenH = SystemParameters.PrimaryScreenHeight;
            _winH = Math.Ceiling(_cfg.BottomGap + _barH + (_TM - _T) + 56);
            _win.Left = 0;
            _win.Top = _screenH - _winH;
            _win.Width = _winW;
            _win.Height = _winH;
            _root.Width = _winW;
            _root.Height = _winH;
            _barBottom = _winH - _cfg.BottomGap;
            _barTop = _barBottom - _barH;
            _baseline = _barTop + _padTop + _T;
            _hideDist = (_winH - _barTop) + 44;

            foreach (DockItem it in _items) PlaceStatic(it);
            Canvas.SetTop(_shadow, _barTop); _shadow.Height = _barH;
            Canvas.SetTop(_bar, _barTop); _bar.Height = _barH;
            Canvas.SetTop(_ring, _barTop - 1); _ring.Height = _barH + 2;
            double zoneTop = _baseline - _TM - 8;
            Canvas.SetTop(_hoverZone, zoneTop); _hoverZone.Height = _winH - zoneTop;
            Canvas.SetTop(_bottomZone, _barBottom); _bottomZone.Height = Math.Max(0, _winH - _barBottom);
            Canvas.SetLeft(_trigger, 0); Canvas.SetTop(_trigger, _winH - 2);
            _trigger.Width = _winW; _trigger.Height = 2;
            _trigger.Visibility = _cfg.AutoHideDock ? Visibility.Visible : Visibility.Collapsed;
            _frostImg.Width = _winW;
            _frostImg.Height = _winH;
            PlaceTray();
            if (_hwnd != IntPtr.Zero && Reserving) PositionAppBar();
            BuildFrost();
            Kick();
        }

        bool Reserving { get { return _cfg.ReserveSpace && !_cfg.AutoHideDock; } }

        void PlaceStatic(DockItem it)
        {
            if (it.IsDivider)
            {
                it.Line.Height = Math.Round(_T * 0.62);
                Canvas.SetTop(it.Line, Math.Round(_barTop + _padTop + (_T - it.Line.Height) / 2));
                return;
            }
            Canvas.SetTop(it.Host, _baseline - _TM);
            Canvas.SetTop(it.Indicator, Math.Round(_barBottom - _padBottom / 2 - 2));
        }

        // Frosted glass: the wallpaper behind the dock, blurred once and clipped to the bars
        void BuildFrost()
        {
            BitmapSource result = null;
            if (_cfg.FrostedGlass)
            {
                try
                {
                    string path = null;
                    int style = 10;
                    bool tile = false;
                    Color bg = Colors.Black;
                    using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop"))
                    {
                        if (k != null)
                        {
                            path = k.GetValue("WallPaper") as string;
                            int.TryParse(Convert.ToString(k.GetValue("WallpaperStyle", "10")), out style);
                            tile = Convert.ToString(k.GetValue("TileWallpaper", "0")) == "1";
                        }
                    }
                    using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Control Panel\Colors"))
                    {
                        string s = k == null ? null : k.GetValue("Background") as string;
                        if (s != null)
                        {
                            string[] p = s.Split(' ');
                            byte r, g, b;
                            if (p.Length == 3 && byte.TryParse(p[0], out r) && byte.TryParse(p[1], out g) && byte.TryParse(p[2], out b)) bg = Color.FromRgb(r, g, b);
                        }
                    }
                    int bgType = 0;
                    using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers"))
                    {
                        if (k != null) int.TryParse(Convert.ToString(k.GetValue("BackgroundType", "0")), out bgType);
                    }
                    if (bgType == 1) path = null;   // solid colour
                    else if (string.IsNullOrEmpty(path) || !File.Exists(path))
                    {
                        string t = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"Microsoft\Windows\Themes\TranscodedWallpaper");
                        path = File.Exists(t) ? t : null;
                    }

                    BitmapImage img = null;
                    if (path != null)
                    {
                        img = new BitmapImage();
                        using (FileStream fs = File.OpenRead(path))
                        {
                            img.BeginInit();
                            img.CacheOption = BitmapCacheOption.OnLoad;
                            img.StreamSource = fs;
                            if (style != 0) img.DecodePixelWidth = (int)Math.Min(4096, Math.Ceiling(_winW * _dpi));
                            img.EndInit();
                        }
                        img.Freeze();
                    }

                    double m = 64, sw = _winW, sh = _screenH, winTop = _screenH - _winH;
                    var canvas = new Canvas();
                    canvas.Width = sw + 2 * m;
                    canvas.Height = _winH + 2 * m;
                    canvas.Background = new SolidColorBrush(bg);
                    if (img != null)
                    {
                        double iw = img.PixelWidth, ih = img.PixelHeight;
                        Rect r;
                        if (style == 2) r = new Rect(0, 0, sw, sh);
                        else if (style == 0 && !tile) r = new Rect((sw - iw / _dpi) / 2, (sh - ih / _dpi) / 2, iw / _dpi, ih / _dpi);
                        else
                        {
                            double s = style == 6 ? Math.Min(sw / iw, sh / ih) : Math.Max(sw / iw, sh / ih);
                            r = new Rect((sw - iw * s) / 2, (sh - ih * s) / 2, iw * s, ih * s);
                        }
                        var im = new Image();
                        im.Source = img;
                        im.Stretch = Stretch.Fill;
                        im.Width = r.Width;
                        im.Height = r.Height;
                        Canvas.SetLeft(im, r.X + m);
                        Canvas.SetTop(im, r.Y + m - winTop);
                        canvas.Children.Add(im);
                    }
                    canvas.Effect = new BlurEffect { Radius = 40, KernelType = KernelType.Gaussian, RenderingBias = RenderingBias.Quality };
                    var holder = new Grid();
                    holder.Children.Add(canvas);
                    var size = new Size(canvas.Width, canvas.Height);
                    holder.Measure(size);
                    holder.Arrange(new Rect(size));
                    holder.UpdateLayout();
                    var rtb = new RenderTargetBitmap((int)Math.Ceiling(size.Width * _dpi), (int)Math.Ceiling(size.Height * _dpi), 96 * _dpi, 96 * _dpi, PixelFormats.Pbgra32);
                    rtb.Render(holder);
                    var crop = new CroppedBitmap(rtb, new Int32Rect((int)(m * _dpi), (int)(m * _dpi), (int)(sw * _dpi), (int)(_winH * _dpi)));
                    crop.Freeze();
                    result = crop;
                }
                catch (Exception ex)
                {
                    Log(_cfg, "Frosted glass unavailable: " + ex.Message);
                    result = null;
                }
            }
            _frostImg.Source = result;
            bool frost = result != null;
            Brush shadowBody = Freeze(new SolidColorBrush(Color.FromArgb((byte)(frost ? 255 : 50), 0, 0, 0)));
            Brush tint = frost
                ? Freeze(Vertical(Color.FromArgb(0x60, 0x30, 0x30, 0x36), Color.FromArgb(0x90, 0x18, 0x18, 0x1C)))
                : Freeze(Vertical(Color.FromArgb(0xA8, 0x2A, 0x2A, 0x30), Color.FromArgb(0xC8, 0x16, 0x16, 0x1A)));
            _shadow.Background = shadowBody;
            _bar.Background = tint;
            if (_trayBar != null) { _trayShadow.Background = shadowBody; _trayBar.Background = tint; }
        }

        // ------------------------------------------------------------------ system tray pill

        void BuildTray()
        {
            var content = new StackPanel();
            content.Orientation = Orientation.Horizontal;
            content.VerticalAlignment = VerticalAlignment.Center;
            content.HorizontalAlignment = HorizontalAlignment.Center;
            content.Margin = new Thickness(7, 0, 7, 0);

            // Quick settings: network, volume, battery
            var quick = TrayGroup(delegate { Native.TapKeys(0x5B, 0x41); });   // Win+A
            var quickRow = new StackPanel();
            quickRow.Orientation = Orientation.Horizontal;
            _netGlyph = Glyph("\uE701", 15);
            quickRow.Children.Add(TrayCell(_netGlyph, delegate { return _netTip; }));
            _volGlyph = Glyph("\uE995", 15);
            Border volCell = TrayCell(_volGlyph, delegate
            {
                if (!_volOk) return "No audio device";
                return _volMute ? "Muted  (scroll to change)" : "Volume " + Math.Round(_volLevel * 100) + "%  (scroll to change)";
            });
            volCell.MouseWheel += delegate(object s, MouseWheelEventArgs e)
            {
                Audio.Nudge(e.Delta > 0 ? 0.02f : -0.02f);
                RefreshTray(false);
                e.Handled = true;
                Kick();
            };
            quickRow.Children.Add(volCell);

            var bat = new StackPanel();
            bat.Orientation = Orientation.Horizontal;
            _batBolt = Glyph("\uE945", 11);
            _batBolt.Margin = new Thickness(0, 0, 3, 0);
            _batBolt.Visibility = Visibility.Collapsed;
            bat.Children.Add(_batBolt);
            var batIcon = new Grid();
            batIcon.Width = 25;
            batIcon.Height = 12;
            batIcon.VerticalAlignment = VerticalAlignment.Center;
            var body = new Border();
            body.Width = 22.5;
            body.Height = 12;
            body.HorizontalAlignment = HorizontalAlignment.Left;
            body.CornerRadius = new CornerRadius(3.5);
            body.BorderThickness = new Thickness(1.2);
            body.BorderBrush = TrayDim;
            body.Padding = new Thickness(1.5);
            _batFill = new Border();
            _batFill.HorizontalAlignment = HorizontalAlignment.Left;
            _batFill.CornerRadius = new CornerRadius(1.8);
            _batFill.Background = TrayFg;
            _batFill.Width = 10;
            body.Child = _batFill;
            var tip = new Border();
            tip.Width = 2;
            tip.Height = 4.5;
            tip.HorizontalAlignment = HorizontalAlignment.Right;
            tip.VerticalAlignment = VerticalAlignment.Center;
            tip.CornerRadius = new CornerRadius(0, 1.5, 1.5, 0);
            tip.Background = TrayDim;
            batIcon.Children.Add(body);
            batIcon.Children.Add(tip);
            bat.Children.Add(batIcon);
            _batText = Text(12.5, TrayFg);
            _batText.Margin = new Thickness(5, 0, 0, 1);
            bat.Children.Add(_batText);
            _batCell = TrayCell(bat, delegate { return _batTip; });
            quickRow.Children.Add(_batCell);
            quick.Child = quickRow;
            content.Children.Add(quick);

            // Notification centre: clock and bell
            var notes = TrayGroup(delegate { Native.TapKeys(0x5B, 0x4E); });   // Win+N
            var notesRow = new StackPanel();
            notesRow.Orientation = Orientation.Horizontal;
            var clock = new StackPanel();
            clock.VerticalAlignment = VerticalAlignment.Center;
            _timeText = Text(12.5, TrayFg);
            _timeText.HorizontalAlignment = HorizontalAlignment.Right;
            _dateText = Text(11, TrayDim);
            _dateText.HorizontalAlignment = HorizontalAlignment.Right;
            clock.Children.Add(_timeText);
            clock.Children.Add(_dateText);
            notesRow.Children.Add(TrayCell(clock, delegate { return DateTime.Now.ToString(_fmtLong ?? "D", CultureInfo.InvariantCulture); }));
            notesRow.Children.Add(TrayCell(Glyph("\uEA8F", 15), delegate { return "Notifications"; }));
            notes.Child = notesRow;
            content.Children.Add(notes);

            _trayShadow = MakeShadow();
            _root.Children.Add(_trayShadow);
            _trayBar = MakeGlass(content);
            _trayBar.Height = _barH;
            _trayBar.SizeChanged += delegate { PlaceTray(); };
            _root.Children.Add(_trayBar);
            _trayRing = MakeRing();
            _root.Children.Add(_trayRing);
            _trayZone = new Rectangle();
            _trayZone.Fill = _bottomZone.Fill;
            _trayZone.RenderTransform = _slide;
            Panel.SetZIndex(_trayZone, 0);
            _root.Children.Add(_trayZone);
        }

        Border TrayGroup(Action click)
        {
            var b = new Border();
            b.CornerRadius = new CornerRadius(11);
            b.Background = Brushes.Transparent;
            b.Padding = new Thickness(4, 7, 4, 7);
            b.Margin = new Thickness(1, 0, 1, 0);
            b.VerticalAlignment = VerticalAlignment.Center;
            b.MouseEnter += delegate { b.Background = HoverBg; };
            b.MouseLeave += delegate { b.Background = Brushes.Transparent; };
            b.MouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e) { e.Handled = true; b.Background = PressBg; };
            b.MouseLeftButtonUp += delegate(object s, MouseButtonEventArgs e)
            {
                e.Handled = true;
                b.Background = HoverBg;
                if (_showT >= 0.85) click();
            };
            _trayGroups.Add(new KeyValuePair<FrameworkElement, Action>(b, click));
            return b;
        }

        Border TrayCell(UIElement child, Func<string> tip)
        {
            var b = new Border();
            b.Background = Brushes.Transparent;
            b.Padding = new Thickness(6, 2, 6, 2);
            b.VerticalAlignment = VerticalAlignment.Center;
            b.Child = child;
            b.MouseEnter += delegate { _trayHoverEl = b; _trayHoverFunc = tip; Kick(); };
            b.MouseLeave += delegate { if (_trayHoverEl == b) { _trayHoverEl = null; Kick(); } };
            return b;
        }

        static TextBlock Glyph(string g, double size)
        {
            var t = new TextBlock();
            t.Text = g;
            t.FontFamily = new FontFamily(IconFont);
            t.FontSize = size;
            t.Foreground = TrayFg;
            t.VerticalAlignment = VerticalAlignment.Center;
            t.HorizontalAlignment = HorizontalAlignment.Center;
            return t;
        }

        static TextBlock Text(double size, Brush fg)
        {
            var t = new TextBlock();
            t.FontFamily = new FontFamily(TextFont);
            t.FontSize = size;
            t.Foreground = fg;
            t.VerticalAlignment = VerticalAlignment.Center;
            return t;
        }

        void PlaceTray()
        {
            if (_trayBar == null || _winW <= 0) return;
            double w = _trayBar.ActualWidth;
            if (w <= 0)
            {
                _trayBar.Measure(new Size(double.PositiveInfinity, _barH));
                w = Math.Ceiling(_trayBar.DesiredSize.Width);
            }
            double margin = Math.Max(8, _cfg.BottomGap + 4);
            double x = Math.Round(_winW - margin - w);
            _trayRect = new Rect(x, _barTop, w, _barH);
            Canvas.SetLeft(_trayBar, x); Canvas.SetTop(_trayBar, _barTop);
            Canvas.SetLeft(_trayShadow, x); Canvas.SetTop(_trayShadow, _barTop);
            _trayShadow.Width = w; _trayShadow.Height = _barH;
            Canvas.SetLeft(_trayRing, x - 1); Canvas.SetTop(_trayRing, _barTop - 1);
            _trayRing.Width = w + 2; _trayRing.Height = _barH + 2;
            Canvas.SetLeft(_trayZone, x); Canvas.SetTop(_trayZone, _barBottom);
            _trayZone.Width = w; _trayZone.Height = Math.Max(0, _winH - _barBottom);
            Kick();
        }

        // Use the formats from Windows' Region settings (.NET can fall back to en-US for some locales)
        void ReadFormats()
        {
            DateTimeFormatInfo dtf = CultureInfo.CurrentCulture.DateTimeFormat;
            _fmtTime = dtf.ShortTimePattern;
            _fmtDate = dtf.ShortDatePattern;
            _fmtLong = dtf.LongDatePattern;
            try
            {
                using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Control Panel\International"))
                {
                    if (k != null)
                    {
                        _fmtTime = ValidFormat(k.GetValue("sShortTime") as string, _fmtTime);
                        _fmtDate = ValidFormat(k.GetValue("sShortDate") as string, _fmtDate);
                        _fmtLong = ValidFormat(k.GetValue("sLongDate") as string, _fmtLong);
                    }
                }
            }
            catch { }
        }

        static string ValidFormat(string f, string fallback)
        {
            if (string.IsNullOrEmpty(f)) return fallback;
            try { DateTime.Now.ToString(f, CultureInfo.InvariantCulture); return f; } catch { return fallback; }
        }

        void RefreshTray(bool slow)
        {
            if (_trayBar == null) return;
            if (_fmtTime == null) ReadFormats();
            DateTime now = DateTime.Now;
            SetText(_timeText, now.ToString(_fmtTime, CultureInfo.InvariantCulture));
            SetText(_dateText, now.ToString(_fmtDate, CultureInfo.InvariantCulture));

            float lvl; bool mute;
            _volOk = Audio.TryGet(out lvl, out mute);
            _volLevel = lvl; _volMute = mute;
            string vg = !_volOk || mute ? "\uE74F" : lvl <= 0.005f ? "\uE992" : lvl < 0.34f ? "\uE993" : lvl < 0.67f ? "\uE994" : "\uE995";
            SetText(_volGlyph, vg);

            if (slow) { RefreshBattery(); RefreshNetwork(); }
        }

        void RefreshBattery()
        {
            SYSTEM_POWER_STATUS ps;
            if (!Native.GetSystemPowerStatus(out ps) || ps.BatteryFlag == 128 || ps.BatteryFlag == 255 || ps.BatteryLifePercent > 100)
            {
                _batCell.Visibility = Visibility.Collapsed;
                return;
            }
            _batCell.Visibility = Visibility.Visible;
            int pct = ps.BatteryLifePercent;
            bool plugged = ps.ACLineStatus == 1, charging = (ps.BatteryFlag & 8) != 0;
            _batFill.Width = Math.Max(1.5, 17.1 * pct / 100.0);
            _batFill.Background = plugged ? BatGreen : pct <= 20 ? BatRed : TrayFg;
            _batBolt.Visibility = plugged ? Visibility.Visible : Visibility.Collapsed;
            SetText(_batText, pct + "%");
            string tip = "Battery " + pct + "%";
            if (charging) tip += " - charging";
            else if (plugged) tip += " - plugged in";
            else if (ps.BatteryLifeTime > 0)
            {
                TimeSpan left = TimeSpan.FromSeconds(ps.BatteryLifeTime);
                tip += " - " + (left.TotalHours >= 1 ? (int)left.TotalHours + " h " : "") + left.Minutes + " min left";
            }
            _batTip = tip;
        }

        void RefreshNetwork()
        {
            bool wifi = false, eth = false;
            try
            {
                foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (ni.OperationalStatus != OperationalStatus.Up) continue;
                    NetworkInterfaceType t = ni.NetworkInterfaceType;
                    if (t == NetworkInterfaceType.Loopback || t == NetworkInterfaceType.Tunnel) continue;
                    string d = (ni.Description ?? "").ToLowerInvariant();
                    if (d.Contains("virtual") || d.Contains("hyper-v") || d.Contains("vpn") || d.Contains("vmware") || d.Contains("virtualbox") || d.Contains("wan miniport")) continue;
                    bool gateway = false;
                    foreach (GatewayIPAddressInformation g in ni.GetIPProperties().GatewayAddresses)
                    {
                        string a = g.Address.ToString();
                        if (a != "0.0.0.0" && a != "::") { gateway = true; break; }
                    }
                    if (!gateway) continue;
                    if (t == NetworkInterfaceType.Wireless80211) wifi = true;
                    else eth = true;
                }
            }
            catch { }

            string name = null;
            bool internet = true;
            try
            {
                if (_nlm == null) _nlm = Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("DCB00C01-570F-4A9B-8D69-199FDBA5723B")));
                internet = (bool)_nlm.GetType().InvokeMember("IsConnectedToInternet", BindingFlags.GetProperty, null, _nlm, null);
                object nets = _nlm.GetType().InvokeMember("GetNetworks", BindingFlags.InvokeMethod, null, _nlm, new object[] { 1 });
                var list = nets as System.Collections.IEnumerable;
                if (list != null)
                    foreach (object n in list)
                    {
                        name = n.GetType().InvokeMember("GetName", BindingFlags.InvokeMethod, null, n, null) as string;
                        if (!string.IsNullOrEmpty(name)) break;
                    }
            }
            catch { }

            SetText(_netGlyph, wifi ? "\uE701" : eth ? "\uE839" : "\uF384");
            _netGlyph.Opacity = (wifi || eth) && !internet ? 0.55 : 1;
            string tip = wifi ? "Wi-Fi" : eth ? "Ethernet" : "Not connected";
            if ((wifi || eth) && !string.IsNullOrEmpty(name)) tip += ": " + name;
            if ((wifi || eth) && !internet) tip += " (no internet)";
            _netTip = tip;
        }

        static void SetText(TextBlock t, string s)
        {
            if (t != null && t.Text != s) t.Text = s;
        }

        // ------------------------------------------------------------------ items

        DockItem MakeStart()
        {
            var it = new DockItem();
            it.IsStart = true;
            it.IsPinned = true;
            it.Spec = new AppSpec();
            it.Spec.Name = "Start";
            it.IconSource = WindowsLogo();
            return it;
        }

        DockItem MakePinned(AppSpec s)
        {
            var it = new DockItem();
            it.IsPinned = true;
            it.Spec = s;
            it.IconSource = Native.LoadIcon(s.Icon, 256);
            if (it.IconSource == null && s.Exe != null) it.IconSource = Native.LoadIcon(s.Exe, 256);
            return it;
        }

        DockItem MakeRunning(string key, WinInfo w)
        {
            var s = new AppSpec();
            bool packaged = w.Packaged && w.Aumid != null;
            string shellId = packaged ? "shell:AppsFolder\\" + w.Aumid : null;
            s.Aumid = w.Aumid;
            s.Exe = w.Exe;
            s.Launch = packaged ? shellId : w.Exe;
            s.Name = packaged ? Native.DisplayName(shellId) : null;
            if (s.Name == null && w.Exe != null)
            {
                try
                {
                    string d = FileVersionInfo.GetVersionInfo(w.Exe).FileDescription;
                    if (!string.IsNullOrWhiteSpace(d)) s.Name = d.Trim();
                }
                catch { }
            }
            if (s.Name == null) s.Name = w.Exe != null ? System.IO.Path.GetFileNameWithoutExtension(w.Exe) : Native.GetTitle(w.Hwnd);

            var it = new DockItem();
            it.Spec = s;
            it.Key = key;
            it.Appear = 0;
            it.TargetAppear = 1;
            it.IconSource = packaged ? Native.LoadIcon(shellId, 256) : null;
            if (it.IconSource == null && w.Exe != null) it.IconSource = Native.LoadIcon(w.Exe, 256);
            AddItem(it);
            return it;
        }

        void AddItem(DockItem it)
        {
            if (!it.IsDivider) it.BaseW = _pitch;
            BuildVisuals(it);
            _items.Add(it);
            if (_barTop > 0) PlaceStatic(it);
        }

        void BuildVisuals(DockItem it)
        {
            if (it.IsDivider)
            {
                it.Line = new Rectangle();
                it.Line.Width = 1;
                it.Line.Fill = Freeze(new SolidColorBrush(Color.FromArgb(0x48, 0xFF, 0xFF, 0xFF)));
                it.Line.IsHitTestVisible = false;
                it.Line.Opacity = 0;
                it.Line.RenderTransform = _slide;
                Panel.SetZIndex(it.Line, 5);
                _root.Children.Add(it.Line);
                return;
            }

            double r = Math.Round(_TM * 0.235);
            var host = new Grid();
            host.Width = _TM;
            host.Height = _TM;
            host.IsHitTestVisible = false;

            var tile = new Border();
            tile.CornerRadius = new CornerRadius(r);
            tile.Background = _tileBg;
            tile.BorderBrush = _tileBorder;
            tile.BorderThickness = new Thickness(Math.Max(1, _TM / 70));
            tile.Effect = new DropShadowEffect { BlurRadius = _TM * 0.2, ShadowDepth = _TM * 0.035, Direction = 270, Opacity = 0.35, Color = Colors.Black };
            host.Children.Add(tile);

            if (it.IconSource != null)
            {
                var img = new Image();
                img.Source = it.IconSource;
                img.Stretch = Stretch.Uniform;
                double f = it.IsStart ? 0.52 : 0.64;
                img.Width = _TM * f;
                img.Height = _TM * f;
                img.HorizontalAlignment = HorizontalAlignment.Center;
                img.VerticalAlignment = VerticalAlignment.Center;
                RenderOptions.SetBitmapScalingMode(img, BitmapScalingMode.HighQuality);
                host.Children.Add(img);
            }
            else
            {
                var tb = new TextBlock();
                tb.Text = it.Name.Length > 0 ? it.Name.Substring(0, 1).ToUpperInvariant() : "?";
                tb.FontFamily = new FontFamily("Segoe UI Variable Display, Segoe UI");
                tb.FontSize = _TM * 0.42;
                tb.FontWeight = FontWeights.SemiBold;
                tb.Foreground = Freeze(new SolidColorBrush(Color.FromRgb(0x3A, 0x3A, 0x42)));
                tb.HorizontalAlignment = HorizontalAlignment.Center;
                tb.VerticalAlignment = VerticalAlignment.Center;
                host.Children.Add(tb);
            }

            it.Press = new Border();
            it.Press.CornerRadius = new CornerRadius(r);
            it.Press.Background = Brushes.Black;
            it.Press.Opacity = 0;
            host.Children.Add(it.Press);

            double sc = _T / _TM;
            it.Scale = new ScaleTransform(sc, sc, _TM / 2, _TM);
            it.Move = new TranslateTransform();
            it.Bounce = new TranslateTransform();
            var g = new TransformGroup();
            g.Children.Add(it.Scale);
            g.Children.Add(it.Move);
            g.Children.Add(it.Bounce);
            g.Children.Add(_slide);
            host.RenderTransform = g;
            Canvas.SetLeft(host, 0);
            Panel.SetZIndex(host, 10);
            it.Host = host;
            _root.Children.Add(host);

            it.IndicatorBrush = new SolidColorBrush(_gray);
            it.Indicator = new Border();
            it.Indicator.Height = 3;
            it.Indicator.Width = 6;
            it.Indicator.CornerRadius = new CornerRadius(1.5);
            it.Indicator.Background = it.IndicatorBrush;
            it.Indicator.Opacity = 0;
            it.Indicator.IsHitTestVisible = false;
            it.Indicator.RenderTransform = _slide;
            Panel.SetZIndex(it.Indicator, 11);
            _root.Children.Add(it.Indicator);
        }

        void RemoveVisuals(DockItem it)
        {
            if (it.Host != null) _root.Children.Remove(it.Host);
            if (it.Indicator != null) _root.Children.Remove(it.Indicator);
            if (it.Line != null) _root.Children.Remove(it.Line);
        }

        static ImageSource WindowsLogo()
        {
            var g = new GeometryGroup();
            double s = 10, gap = 1.2, r = 0.9;
            g.Children.Add(new RectangleGeometry(new Rect(0, 0, s, s), r, r));
            g.Children.Add(new RectangleGeometry(new Rect(s + gap, 0, s, s), r, r));
            g.Children.Add(new RectangleGeometry(new Rect(0, s + gap, s, s), r, r));
            g.Children.Add(new RectangleGeometry(new Rect(s + gap, s + gap, s, s), r, r));
            var br = new LinearGradientBrush(Color.FromRgb(0x6C, 0xD6, 0xFF), Color.FromRgb(0x0B, 0x6F, 0xD6), new Point(0, 0), new Point(1, 1));
            var d = new DrawingImage(new GeometryDrawing(br, null, g));
            d.Freeze();
            return d;
        }

        // ------------------------------------------------------------------ animation

        void Kick()
        {
            if (_animating || _win == null) return;
            _animating = true;
            _lastRender = TimeSpan.Zero;
            CompositionTarget.Rendering += OnRendering;
        }

        void StopAnim()
        {
            if (!_animating) return;
            _animating = false;
            CompositionTarget.Rendering -= OnRendering;
        }

        void OnRendering(object sender, EventArgs e)
        {
            var re = e as RenderingEventArgs;
            TimeSpan now = re != null ? re.RenderingTime : TimeSpan.FromMilliseconds(Environment.TickCount);
            if (now == _lastRender) return;
            double dt = _lastRender == TimeSpan.Zero ? 1.0 / 60 : Math.Min(0.05, (now - _lastRender).TotalSeconds);
            _lastRender = now;
            if (!Step(dt)) StopAnim();
        }

        static double Approach(double v, double target, double k, double eps, ref bool moving)
        {
            double d = target - v;
            if (Math.Abs(d) <= eps) return target;
            moving = true;
            return v + d * k;
        }

        bool Step(double dt)
        {
            bool moving = false;
            double kS = 1 - Math.Exp(-dt * 16), kA = 1 - Math.Exp(-dt * 10), kI = 1 - Math.Exp(-dt * 12), kL = 1 - Math.Exp(-dt * 20), kH = 1 - Math.Exp(-dt * 12);
            double mag = Math.Max(1, _cfg.Magnification), spread = Math.Max(0.5, _cfg.Spread);

            // slide in / out
            bool show = !_fullscreen && (!_cfg.AutoHideDock || _hover || _menuOpen || DateTime.Now < _holdUntil);
            _showT = Approach(_showT, show ? 1 : 0, kH, 0.002, ref moving);
            double e = _showT * _showT * (3 - 2 * _showT);
            double slideY = Math.Round((1 - e) * _hideDist, 2);
            _slide.Y = slideY;

            // resting layout
            double sumRest = 0;
            foreach (DockItem it in _items)
            {
                it.Appear = Approach(it.Appear, it.TargetAppear, kA, 0.003, ref moving);
                it.RestW = it.BaseW * it.Appear;
                sumRest += it.RestW;
            }
            double cx = Math.Round(_winW / 2), restLeft = cx - sumRest / 2;

            // magnification, measured against the resting layout so it never jitters
            double acc = restLeft, sumMag = 0;
            foreach (DockItem it in _items)
            {
                double c = acc + it.RestW / 2;
                acc += it.RestW;
                double target = 1;
                if (_hover && !it.IsDivider && mag > 1)
                {
                    double d = Math.Abs(_mouseX - c) / _pitch;
                    if (d < spread) target = 1 + (mag - 1) * (Math.Cos(Math.PI * d / spread) + 1) / 2;
                }
                it.S = Approach(it.S, target, kS, 0.002, ref moving);
                it.MagW = it.IsDivider ? it.RestW : it.RestW * it.S;
                sumMag += it.MagW;
            }

            // keep the point under the cursor under the cursor while the dock grows
            double left;
            if (_anchor)
            {
                double r = _mouseX - restLeft, pos;
                if (r <= 0) pos = r;
                else if (r >= sumRest) pos = sumMag + (r - sumRest);
                else
                {
                    pos = 0;
                    double ra = 0, ma = 0;
                    foreach (DockItem it in _items)
                    {
                        if (r <= ra + it.RestW) { pos = ma + (it.RestW > 0 ? (r - ra) / it.RestW : 0) * it.MagW; break; }
                        ra += it.RestW;
                        ma += it.MagW;
                    }
                }
                left = _mouseX - pos;
                if (!_hover && !moving) _anchor = false;
            }
            else left = cx - sumMag / 2;

            double x = left;
            _hovered = null;
            foreach (DockItem it in _items)
            {
                it.SlotL = x;
                it.SlotR = x + it.MagW;
                it.Center = x + it.MagW / 2;
                x = it.SlotR;
                if (it.IsDivider)
                {
                    Canvas.SetLeft(it.Line, Math.Round(it.Center));
                    it.Line.Opacity = it.Appear;
                    continue;
                }
                if (_hover && it.Appear > 0.5 && _mouseX >= it.SlotL && _mouseX < it.SlotR) _hovered = it;

                double sc = _T * it.S * it.Appear / _TM;
                it.Scale.ScaleX = sc;
                it.Scale.ScaleY = sc;
                it.Move.X = it.Center - _TM / 2;
                it.Host.Opacity = it.Appear;

                it.Run = Approach(it.Run, it.Running ? 1 : 0, kI, 0.005, ref moving);
                it.Act = Approach(it.Act, it.Active ? 1 : 0, kI, 0.005, ref moving);
                double iw = 6 + 10 * it.Act;
                it.Indicator.Width = iw;
                Canvas.SetLeft(it.Indicator, it.Center - iw / 2);
                it.Indicator.Opacity = it.Run * it.Appear;
                it.IndicatorBrush.Color = Mix(_gray, _accent, it.Act);
            }

            double barL = left - _padX, barW = (x - left) + 2 * _padX;
            _barLeft = barL; _barWidth = barW;
            Canvas.SetLeft(_bar, barL); _bar.Width = barW;
            Canvas.SetLeft(_shadow, barL); _shadow.Width = barW;
            Canvas.SetLeft(_ring, barL - 1); _ring.Width = barW + 2;
            _frostClip.Rect = new Rect(barL, _barTop + slideY, barW, _barH);
            _trayClip.Rect = _trayRect.IsEmpty ? Rect.Empty : new Rect(_trayRect.X, _trayRect.Y + slideY, _trayRect.Width, _trayRect.Height);
            Canvas.SetLeft(_hoverZone, barL); _hoverZone.Width = barW;
            Canvas.SetLeft(_bottomZone, barL); _bottomZone.Width = barW;

            // label: the hovered app's name, or details of the hovered tray item
            object key = null;
            string text = null;
            double lcx = 0, lbottom = 0;
            if (_hover && !_menuOpen && _showT > 0.6)
            {
                if (_trayHoverEl != null && _trayHoverFunc != null)
                {
                    key = _trayHoverEl;
                    text = _trayHoverFunc();
                    lcx = _trayHoverEl.TranslatePoint(new Point(_trayHoverEl.ActualWidth / 2, 0), _root).X;
                    lbottom = _barTop + slideY - 10;
                }
                else if (_hovered != null)
                {
                    key = _hovered;
                    text = _hovered.Name;
                    lcx = _hovered.Center;
                    lbottom = _baseline - _T * _hovered.S - 12 + slideY;
                }
            }
            if (key != null)
            {
                if (text != _labelText.Text)
                {
                    _labelText.Text = text;
                    _label.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                }
                _labelKey = key;
                _labelCx = lcx;
                _labelBottom = lbottom;
            }
            _labelOp = Approach(_labelOp, key != null ? 1 : 0, kL, 0.01, ref moving);
            if (_labelKey != null)
            {
                Size ls = _label.DesiredSize;
                double lx = Math.Max(6, Math.Min(_winW - ls.Width - 6, _labelCx - ls.Width / 2));
                Canvas.SetLeft(_label, Math.Round(lx));
                Canvas.SetTop(_label, Math.Round(_labelBottom - ls.Height));
            }
            _label.Opacity = _labelOp;
            if (_labelOp <= 0) _labelKey = null;

            // drop running apps that have closed once they've shrunk away
            for (int i = _items.Count - 1; i >= 0; i--)
            {
                DockItem it = _items[i];
                if (!it.IsPinned && it.TargetAppear == 0 && it.Appear == 0)
                {
                    RemoveVisuals(it);
                    _items.RemoveAt(i);
                    if (_labelKey == it) _labelKey = null;
                }
            }
            return moving;
        }

        // ------------------------------------------------------------------ mouse

        DockItem HitItem(double x)
        {
            foreach (DockItem it in _items)
                if (!it.IsDivider && it.Appear > 0.5 && x >= it.SlotL && x < it.SlotR) return it;
            return null;
        }

        void OnMouseMove(object sender, MouseEventArgs e)
        {
            if (_fullscreen) return;
            _mouseX = e.GetPosition(_root).X;
            _lastInside = DateTime.Now;
            SetHover(true);
            _anchor = true;
            Kick();
        }

        void OnMouseLeave(object sender, MouseEventArgs e)
        {
            // Don't trust a single leave event (the dock may still be sliding up under the cursor):
            // the hover timer decides from the real cursor position.
            StartHoverTimer();
        }

        void SetHover(bool on)
        {
            if (on == _hover) { if (on) StartHoverTimer(); return; }
            _hover = on;
            _hoverZone.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            if (on) { KeepOnTop(); StartHoverTimer(); }
            else { _trayHoverEl = null; ClearPress(); HideSoon(); }
            Kick();
        }

        void StartHoverTimer()
        {
            if (_hoverTimer == null)
            {
                _hoverTimer = new DispatcherTimer(DispatcherPriority.Input, _win.Dispatcher);
                _hoverTimer.Interval = TimeSpan.FromMilliseconds(90);
                _hoverTimer.Tick += delegate { HoverTick(); };
            }
            if (!_hoverTimer.IsEnabled) _hoverTimer.Start();
        }

        void HoverTick()
        {
            if (_menuOpen) { _lastInside = DateTime.Now; return; }
            double x = 0, y = 0;
            bool inside = !_fullscreen && CursorInDockArea(out x, out y);
            if (inside)
            {
                _lastInside = DateTime.Now;
                if (Math.Abs(x - _mouseX) > 0.5) { _mouseX = x; _anchor = true; Kick(); }
                SetHover(true);
                try { Mouse.Synchronize(); } catch { }   // refresh hover state if the dock slid under a still cursor
            }
            else if (_hover && (DateTime.Now - _lastInside).TotalMilliseconds > 300)
            {
                SetHover(false);
            }
            if (!_hover && _showT <= 0) _hoverTimer.Stop();
        }

        // Is the cursor over the dock, the tray, the space under them, or the bottom edge of the screen?
        bool CursorInDockArea(out double x, out double y)
        {
            POINT p;
            x = y = -1;
            if (!Native.GetCursorPos(out p)) return false;
            x = p.X / _dpi - _win.Left;
            y = p.Y / _dpi - _win.Top;
            if (x < 0 || x > _winW || y > _winH + 1) return false;
            if (_cfg.AutoHideDock && y >= _winH - 3) return true;
            double top = _hover ? _baseline - _TM - 8 : _barTop - 2;
            if (x >= _barLeft && x <= _barLeft + _barWidth && y >= top) return true;
            if (!_trayRect.IsEmpty && x >= _trayRect.Left && x <= _trayRect.Right && y >= _barTop - 2) return true;
            return false;
        }

        void HideSoon()
        {
            if (_cfg.AutoHideDock)
            {
                _holdUntil = DateTime.Now.AddMilliseconds(450);
                Later(480, Kick);
            }
            Kick();
        }

        void ClearPress()
        {
            if (_pressed != null && _pressed.Press != null) _pressed.Press.Opacity = 0;
            _pressed = null;
        }

        void OnLeftDown(object sender, MouseButtonEventArgs e)
        {
            e.Handled = true;
            ClearPress();
            _trayPress = false;
            if (_showT < 0.9) return;
            double x = e.GetPosition(_root).X;
            _pressed = HitItem(x);
            if (_pressed != null && _pressed.Press != null) _pressed.Press.Opacity = 0.22;
            if (_pressed == null && TrayGroupAt(x) != null) _trayPress = true;
        }

        void OnLeftUp(object sender, MouseButtonEventArgs e)
        {
            e.Handled = true;
            double x = e.GetPosition(_root).X;
            DockItem it = _pressed;
            ClearPress();
            if (it != null && it == HitItem(x)) { Activate(it); return; }
            if (_trayPress)
            {
                // a click under the tray (bottom edge) or one WPF routed to the window itself
                _trayPress = false;
                Action a = TrayGroupAt(x);
                if (a != null && _showT >= 0.85) a();
            }
        }

        Action TrayGroupAt(double x)
        {
            if (_trayRect.IsEmpty || x < _trayRect.Left || x > _trayRect.Right) return null;
            foreach (KeyValuePair<FrameworkElement, Action> g in _trayGroups)
            {
                double gx = g.Key.TranslatePoint(new Point(0, 0), _root).X;
                if (x >= gx - 2 && x <= gx + g.Key.ActualWidth + 2) return g.Value;
            }
            return null;
        }

        void OnRightUp(object sender, MouseButtonEventArgs e)
        {
            e.Handled = true;
            if (_showT < 0.9) return;
            Point p = e.GetPosition(_root);
            DockItem it = (_trayRect.IsEmpty || p.X < _trayRect.Left) ? HitItem(p.X) : null;
            var menu = new ContextMenu();
            if (it != null && !it.IsStart)
            {
                var head = new MenuItem();
                head.Header = it.Name;
                head.FontWeight = FontWeights.SemiBold;
                head.IsHitTestVisible = false;
                menu.Items.Add(head);
                if (it.Windows.Count > 0)
                {
                    int n = 0;
                    foreach (IntPtr h in it.Windows.ToArray())
                    {
                        if (++n > 10) break;
                        IntPtr hw = h;
                        string title = Native.GetTitle(hw);
                        if (title.Length > 52) title = title.Substring(0, 50) + "...";
                        menu.Items.Add(MenuItemFor(title, delegate { Native.Focus(hw); Later(150, Poll); }));
                    }
                    menu.Items.Add(new Separator());
                    menu.Items.Add(MenuItemFor("New window", delegate { Launch(it, false); }));
                    menu.Items.Add(MenuItemFor(it.Windows.Count > 1 ? "Close all windows" : "Close window", delegate
                    {
                        foreach (IntPtr h in it.Windows.ToArray()) Native.PostMessage(h, 0x0010 /* WM_CLOSE */, IntPtr.Zero, IntPtr.Zero);
                    }));
                }
                else menu.Items.Add(MenuItemFor("Open", delegate { Launch(it, true); }));
                menu.Items.Add(new Separator());
            }

            var autoHide = MenuItemFor("Auto-hide dock", delegate
            {
                _cfg.AutoHideDock = !_cfg.AutoHideDock;
                _trigger.Visibility = _cfg.AutoHideDock ? Visibility.Visible : Visibility.Collapsed;
                UnregisterAppBar();
                RegisterAppBar();
                HideSoon();
            });
            autoHide.IsChecked = _cfg.AutoHideDock;
            menu.Items.Add(autoHide);

            var hideTaskbar = MenuItemFor("Hide Windows taskbar", delegate
            {
                _cfg.HideTaskbar = !_cfg.HideTaskbar;
                if (_cfg.HideTaskbar) { Native.SetTaskbarAutoHide(true); Native.SetTaskbarsVisible(false); }
                else Native.SetTaskbarsVisible(true);
            });
            hideTaskbar.IsChecked = _cfg.HideTaskbar;
            menu.Items.Add(hideTaskbar);

            var reserve = MenuItemFor("Keep windows above the dock", delegate
            {
                _cfg.ReserveSpace = !_cfg.ReserveSpace;
                UnregisterAppBar();
                RegisterAppBar();
            });
            reserve.IsChecked = _cfg.ReserveSpace && !_cfg.AutoHideDock;
            reserve.IsEnabled = !_cfg.AutoHideDock;
            menu.Items.Add(reserve);
            menu.Items.Add(new Separator());
            menu.Items.Add(MenuItemFor("Quit Dock", delegate { Quit(); }));

            menu.Placement = PlacementMode.MousePoint;
            menu.PlacementTarget = _root;
            menu.Closed += delegate { _menuOpen = false; HideSoon(); };
            _menuOpen = true;
            menu.IsOpen = true;
        }

        static MenuItem MenuItemFor(string text, Action click)
        {
            var mi = new MenuItem();
            mi.Header = text;
            mi.Click += delegate { click(); };
            return mi;
        }

        void Later(int ms, Action a)
        {
            var t = new DispatcherTimer(DispatcherPriority.Background, _win.Dispatcher);
            t.Interval = TimeSpan.FromMilliseconds(ms);
            t.Tick += delegate { t.Stop(); a(); };
            t.Start();
        }

        // ------------------------------------------------------------------ actions

        void Activate(DockItem it)
        {
            if (it.IsStart) { Native.TapKeys(0x5B /* Windows key */); return; }
            if (it.Windows.Count == 0) { Launch(it, true); return; }
            IntPtr fg = Native.GetAncestor(Native.GetForegroundWindow(), 3);
            if (it.Windows.Contains(fg) && !Native.IsIconic(fg))
            {
                if (it.Windows.Count == 1) Native.ShowWindow(fg, 6 /* SW_MINIMIZE */);
                else Native.Focus(it.Windows[it.Windows.Count - 1]);   // cycle through the app's windows
            }
            else Native.Focus(it.Windows[0]);
            Later(150, Poll);
        }

        void Launch(DockItem it, bool bounce)
        {
            AppSpec s = it.Spec;
            if (s == null || string.IsNullOrEmpty(s.Launch)) return;
            try
            {
                ProcessStartInfo psi;
                if (s.Launch.StartsWith("shell:", StringComparison.OrdinalIgnoreCase))
                    psi = new ProcessStartInfo("explorer.exe", "\"" + s.Launch + "\"");
                else
                {
                    psi = new ProcessStartInfo(s.Launch);
                    psi.UseShellExecute = true;
                    if (s.Launch.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) psi.WorkingDirectory = System.IO.Path.GetDirectoryName(s.Launch);
                }
                Process.Start(psi);
            }
            catch (Exception ex)
            {
                Log(_cfg, "Could not open " + s.Name + ": " + ex.Message);
                return;
            }
            if (bounce)
            {
                it.LaunchUntil = DateTime.Now.AddSeconds(8);
                it.Running = true;
                Kick();
                var a = new DoubleAnimationUsingKeyFrames();
                double h = -Math.Round(_T * 0.5);
                a.KeyFrames.Add(new EasingDoubleKeyFrame(0, KeyTime.FromTimeSpan(TimeSpan.Zero)));
                a.KeyFrames.Add(new EasingDoubleKeyFrame(h, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(280)), new QuadraticEase { EasingMode = EasingMode.EaseOut }));
                a.KeyFrames.Add(new EasingDoubleKeyFrame(0, KeyTime.FromTimeSpan(TimeSpan.FromMilliseconds(560)), new QuadraticEase { EasingMode = EasingMode.EaseIn }));
                a.RepeatBehavior = new RepeatBehavior(3);
                it.Bounce.BeginAnimation(TranslateTransform.YProperty, a);
            }
        }

        void Quit()
        {
            if (_quitting) return;
            _quitting = true;
            Cleanup();
            try { _win.Close(); } catch { }
            Application.Current.Shutdown();
        }

        void Cleanup()
        {
            UnregisterAppBar();
            if (_cfg.HideTaskbar) Native.SetTaskbarsVisible(true);   // never leave the user without a taskbar
            if (_poll != null) _poll.Stop();
            if (_topmost != null) _topmost.Stop();
            StopAnim();
        }

        // ------------------------------------------------------------------ windows / running apps

        void Poll()
        {
            if (_quitting) return;
            if (_cfg.HideTaskbar) Native.SetTaskbarsVisible(false);   // Explorer sometimes brings it back
            List<WinInfo> wins = EnumTaskWindows();
            IntPtr fg = Native.GetForegroundWindow();
            IntPtr fgRoot = fg == IntPtr.Zero ? IntPtr.Zero : Native.GetAncestor(fg, 3);
            foreach (DockItem it in _items) it.Windows.Clear();

            foreach (WinInfo w in wins)
            {
                DockItem owner = null;
                foreach (DockItem it in _items)
                    if (it.IsPinned && !it.IsStart && !it.IsDivider && Matches(it.Spec, w)) { owner = it; break; }
                if (owner == null && _cfg.ShowRunningApps)
                {
                    string key = (w.Packaged && w.Aumid != null) ? "aumid:" + w.Aumid.ToLowerInvariant()
                               : (w.Exe != null ? w.Exe.ToLowerInvariant() : "pid:" + w.Pid);
                    foreach (DockItem it in _items)
                        if (!it.IsPinned && it.Key == key) { owner = it; break; }
                    if (owner == null) owner = MakeRunning(key, w);
                }
                if (owner != null) owner.Windows.Add(w.Hwnd);
            }

            bool changed = false, anyRunning = false;
            DateTime now = DateTime.Now;
            foreach (DockItem it in _items)
            {
                if (it.IsStart || it.IsDivider) continue;
                if (it.Windows.Count > 0) it.LaunchUntil = DateTime.MinValue;
                bool running = it.Windows.Count > 0 || now < it.LaunchUntil;
                bool active = fgRoot != IntPtr.Zero && it.Windows.Contains(fgRoot);
                if (running != it.Running || active != it.Active) changed = true;
                it.Running = running;
                it.Active = active;
                if (!it.IsPinned)
                {
                    double ta = it.Windows.Count > 0 ? 1 : 0;
                    if (ta != it.TargetAppear) { it.TargetAppear = ta; changed = true; }
                    if (ta > 0) anyRunning = true;
                }
            }
            double dta = anyRunning ? 1 : 0;
            if (_divider != null && _divider.TargetAppear != dta) { _divider.TargetAppear = dta; changed = true; }

            CheckFullscreen(fg);
            try { RefreshTray(++_pollCount % 8 == 0); } catch (Exception ex) { Log(_cfg, "Tray: " + ex.Message); }
            if (changed) Kick();
        }

        static bool Matches(AppSpec s, WinInfo w)
        {
            if (s == null) return false;
            if (s.Aumid != null && w.Aumid != null && string.Equals(s.Aumid, w.Aumid, StringComparison.OrdinalIgnoreCase)) return true;
            if (s.Exe != null && w.Exe != null)
            {
                if (string.Equals(s.Exe, w.Exe, StringComparison.OrdinalIgnoreCase)) return true;
                string dir = System.IO.Path.GetDirectoryName(s.Exe);
                if (!string.IsNullOrEmpty(dir)
                    && string.Equals(System.IO.Path.GetFileName(s.Exe), System.IO.Path.GetFileName(w.Exe), StringComparison.OrdinalIgnoreCase)
                    && w.Exe.StartsWith(dir + "\\", StringComparison.OrdinalIgnoreCase)) return true;
            }
            return false;
        }

        List<WinInfo> EnumTaskWindows()
        {
            var list = new List<WinInfo>();
            var seen = new HashSet<IntPtr>();
            Native.EnumWindows(delegate(IntPtr h, IntPtr l)
            {
                if (!IsTaskWindow(h)) return true;
                seen.Add(h);
                uint pid;
                Native.GetWindowThreadProcessId(h, out pid);
                WinInfo wi;
                if (!_cache.TryGetValue(h, out wi) || wi.Pid != pid)
                {
                    wi = new WinInfo();
                    wi.Hwnd = h;
                    wi.Pid = pid;
                    wi.Exe = Native.ProcessPath(pid);
                    string lower = wi.Exe == null ? "" : wi.Exe.ToLowerInvariant();
                    bool frame = lower.EndsWith("\\applicationframehost.exe");
                    wi.Packaged = frame || lower.Contains("\\windowsapps\\") || lower.Contains("\\systemapps\\");
                    wi.Aumid = Native.WindowAumid(h);
                    if (wi.Aumid == null && wi.Packaged) wi.Aumid = Native.ProcessAumid(pid);
                    if (wi.Aumid == null && frame)
                    {
                        IntPtr core = Native.FindWindowEx(h, IntPtr.Zero, "Windows.UI.Core.CoreWindow", null);
                        if (core != IntPtr.Zero)
                        {
                            uint cpid;
                            Native.GetWindowThreadProcessId(core, out cpid);
                            wi.Aumid = Native.ProcessAumid(cpid);
                        }
                    }
                    if (!(wi.Packaged && wi.Aumid == null)) _cache[h] = wi;   // retry packaged windows until their AUMID shows up
                }
                list.Add(wi);
                return true;
            }, IntPtr.Zero);

            if (_cache.Count > seen.Count + 40)
            {
                var stale = new List<IntPtr>();
                foreach (IntPtr k in _cache.Keys) if (!seen.Contains(k)) stale.Add(k);
                foreach (IntPtr k in stale) _cache.Remove(k);
            }
            return list;
        }

        bool IsTaskWindow(IntPtr h)
        {
            if (h == _hwnd || !Native.IsWindowVisible(h)) return false;
            long ex = Native.GetWindowLong(h, Native.GWL_EXSTYLE);
            bool appWindow = (ex & Native.WS_EX_APPWINDOW) != 0;
            if (!appWindow)
            {
                if (Native.GetWindow(h, 4 /* GW_OWNER */) != IntPtr.Zero) return false;
                if ((ex & Native.WS_EX_TOOLWINDOW) != 0) return false;
                if ((ex & Native.WS_EX_NOACTIVATE) != 0) return false;
            }
            if (Native.GetWindowTextLength(h) == 0) return false;
            int cloaked;
            if (Native.DwmGetWindowAttribute(h, 14 /* DWMWA_CLOAKED */, out cloaked, 4) == 0 && cloaked != 0) return false;
            string cls = Native.GetClass(h);
            if (cls == "Progman" || cls == "WorkerW" || cls == "Shell_TrayWnd" || cls == "Shell_SecondaryTrayWnd" || cls == "Windows.UI.Core.CoreWindow") return false;
            return true;
        }

        // Stay out of the way while a full-screen app (video, game, F11 browser) is in front
        void CheckFullscreen(IntPtr fg)
        {
            bool fs = false;
            if (fg != IntPtr.Zero && fg != _hwnd && !Native.IsZoomed(fg))
            {
                string cls = Native.GetClass(fg);
                if (cls != "Progman" && cls != "WorkerW" && cls != "Shell_TrayWnd" && cls != "Shell_SecondaryTrayWnd")
                {
                    RECT r;
                    if (Native.GetWindowRect(fg, out r))
                    {
                        int sw = Native.GetSystemMetrics(0), sh = Native.GetSystemMetrics(1);
                        long style = Native.GetWindowLong(fg, Native.GWL_STYLE);
                        fs = r.Left <= 0 && r.Top <= 0 && r.Right >= sw && r.Bottom >= sh && (style & Native.WS_CAPTION) != Native.WS_CAPTION;
                    }
                }
            }
            if (fs == _fullscreen) return;
            _fullscreen = fs;
            _root.Visibility = fs ? Visibility.Hidden : Visibility.Visible;
            _win.Topmost = !fs;
            if (fs) { _hover = false; _hoverZone.Visibility = Visibility.Collapsed; }
            else KeepOnTop();
            Kick();
        }

        // ------------------------------------------------------------------ shell integration

        void OnSourceInitialized(object sender, EventArgs e)
        {
            _hwnd = new WindowInteropHelper(_win).Handle;
            long ex = Native.GetWindowLong(_hwnd, Native.GWL_EXSTYLE);
            Native.SetWindowLong(_hwnd, Native.GWL_EXSTYLE, ex | Native.WS_EX_NOACTIVATE | Native.WS_EX_TOOLWINDOW);
            HwndSource src = HwndSource.FromHwnd(_hwnd);
            src.AddHook(WndProc);
            if (src.CompositionTarget != null)
            {
                double dpi = src.CompositionTarget.TransformToDevice.M11;
                if (Math.Abs(dpi - _dpi) > 0.01) { _dpi = dpi; BuildFrost(); }
            }
            _abMsg = Native.RegisterWindowMessage("MacDock.AppBarMessage");
            _tbCreatedMsg = Native.RegisterWindowMessage("TaskbarCreated");
            if (_cfg.HideTaskbar)
            {
                Native.SetTaskbarAutoHide(true);   // frees the space the taskbar used
                Native.SetTaskbarsVisible(false);
            }
            RegisterAppBar();
        }

        IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            if (_abMsg != 0 && msg == (int)_abMsg)
            {
                if (wParam.ToInt64() == 1 /* ABN_POSCHANGED */ && Reserving) PositionAppBar();
            }
            else if (_tbCreatedMsg != 0 && msg == (int)_tbCreatedMsg)
            {
                // Explorer restarted: register again and hide the new taskbar
                _abRegistered = false;
                _win.Dispatcher.BeginInvoke(new Action(delegate
                {
                    if (_cfg.HideTaskbar) { Native.SetTaskbarAutoHide(true); Native.SetTaskbarsVisible(false); }
                    RegisterAppBar();
                }), DispatcherPriority.Background);
            }
            else if (msg == 0x007E /* WM_DISPLAYCHANGE */)
            {
                _win.Dispatcher.BeginInvoke(new Action(Relayout), DispatcherPriority.Background);
            }
            else if (msg == 0x001A /* WM_SETTINGCHANGE */ && wParam.ToInt64() == 0x14 /* SPI_SETDESKWALLPAPER */)
            {
                _win.Dispatcher.BeginInvoke(new Action(BuildFrost), DispatcherPriority.Background);
            }
            else if (msg == 0x001A && lParam != IntPtr.Zero)
            {
                string area = null;
                try { area = Marshal.PtrToStringUni(lParam); } catch { }
                if (area == "intl") _win.Dispatcher.BeginInvoke(new Action(delegate { ReadFormats(); RefreshTray(false); }), DispatcherPriority.Background);
            }
            return IntPtr.Zero;
        }

        APPBARDATA NewAbd()
        {
            var d = new APPBARDATA();
            d.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
            d.hWnd = _hwnd;
            return d;
        }

        void RegisterAppBar()
        {
            if (_abRegistered || _hwnd == IntPtr.Zero) return;
            APPBARDATA d = NewAbd();
            d.uCallbackMessage = _abMsg;
            _abRegistered = Native.SHAppBarMessage(Native.ABM_NEW, ref d) != UIntPtr.Zero;
            if (_abRegistered && Reserving) PositionAppBar();
        }

        // Reserve a strip at the bottom of the screen so maximised windows stop above the dock
        void PositionAppBar()
        {
            if (!_abRegistered) return;
            APPBARDATA d = NewAbd();
            d.uEdge = Native.ABE_BOTTOM;
            int sw = (int)Math.Round(_winW * _dpi), sh = (int)Math.Round(_screenH * _dpi);
            int reserve = (int)Math.Ceiling((_barH + _cfg.BottomGap) * _dpi);
            d.rc.Left = 0;
            d.rc.Right = sw;
            d.rc.Bottom = sh;
            d.rc.Top = sh - reserve;
            Native.SHAppBarMessage(Native.ABM_QUERYPOS, ref d);
            d.rc.Top = d.rc.Bottom - reserve;
            Native.SHAppBarMessage(Native.ABM_SETPOS, ref d);
        }

        public void UnregisterAppBar()
        {
            if (!_abRegistered) return;
            APPBARDATA d = NewAbd();
            Native.SHAppBarMessage(Native.ABM_REMOVE, ref d);
            _abRegistered = false;
        }

        void KeepOnTop()
        {
            if (_fullscreen || _menuOpen || _hwnd == IntPtr.Zero) return;
            Native.SetWindowPos(_hwnd, Native.HWND_TOPMOST, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010 | 0x0200);
        }

        // ------------------------------------------------------------------ helpers

        static Color ReadAccent()
        {
            try
            {
                using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer\Accent"))
                {
                    byte[] p = k == null ? null : k.GetValue("AccentPalette") as byte[];
                    if (p != null && p.Length >= 8) return Color.FromRgb(p[4], p[5], p[6]);
                }
            }
            catch { }
            return Color.FromRgb(0x4C, 0xC2, 0xFF);
        }

        static Color Mix(Color a, Color b, double t)
        {
            return Color.FromArgb(
                (byte)(a.A + (b.A - a.A) * t), (byte)(a.R + (b.R - a.R) * t),
                (byte)(a.G + (b.G - a.G) * t), (byte)(a.B + (b.B - a.B) * t));
        }

        static LinearGradientBrush Vertical(Color top, Color bottom)
        {
            return new LinearGradientBrush(top, bottom, 90);
        }

        static T Freeze<T>(T f) where T : Freezable
        {
            f.Freeze();
            return f;
        }
    }
}
'@

# Tiny windowless launcher so the dock starts with no PowerShell window at all
$launcherSource = @'
using System;
using System.Diagnostics;
using System.IO;

static class MacDockLauncher
{
    [STAThread]
    static void Main(string[] args)
    {
        string script = args.Length > 0 ? args[0] : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "mac-dock.ps1");
        string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
        var psi = new ProcessStartInfo(ps, "-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File \"" + script + "\"");
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.WindowStyle = ProcessWindowStyle.Hidden;
        Process.Start(psi);
    }
}
'@

function Import-DockEngine {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
    if ('MacDock.Dock' -as [type]) { return }
    $sha  = [Security.Cryptography.SHA256]::Create()
    $hash = -join ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($source))[0..7] | ForEach-Object { $_.ToString('x2') })
    $dll  = Join-Path $dataDir "MacDock-$hash.dll"
    if (-not (Test-Path -LiteralPath $dll)) {
        Get-ChildItem -Path $dataDir -Filter 'MacDock-*.dll' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        $refs = @(
            [System.Windows.Window].Assembly.Location
            [System.Windows.Media.Visual].Assembly.Location
            [System.Windows.DependencyObject].Assembly.Location
            [System.Xaml.XamlSchemaContext].Assembly.Location
            [System.Uri].Assembly.Location
        )
        Add-Type -TypeDefinition $source -ReferencedAssemblies $refs -OutputAssembly $dll -OutputType Library
    }
    if (-not ('MacDock.Dock' -as [type])) { Add-Type -LiteralPath $dll }
}

function Get-DockLauncher {
    if (-not (Test-Path -LiteralPath $launcherExe)) {
        Add-Type -TypeDefinition $launcherSource -OutputAssembly $launcherExe -OutputType WindowsApplication
    }
    return $launcherExe
}

function Resolve-DockApp([string]$Entry) {
    $spec = New-Object MacDock.AppSpec
    $path = [Environment]::ExpandEnvironmentVariables($Entry.Trim().Trim('"'))

    # A path to an .exe or .lnk
    if ([IO.Path]::IsPathRooted($path) -and (Test-Path -LiteralPath $path)) {
        $spec.Launch = $path
        $spec.Icon   = $path
        $spec.Name   = [IO.Path]::GetFileNameWithoutExtension($path)
        $target = $path
        if ($path -like '*.lnk') { $target = $script:wsh.CreateShortcut($path).TargetPath }
        if ($target -like '*.exe' -and (Test-Path -LiteralPath $target)) {
            $spec.Exe = $target
            if ($path -like '*.exe') {
                $desc = (Get-Item -LiteralPath $target).VersionInfo.FileDescription
                if ($desc) { $spec.Name = $desc.Trim() }
            }
        }
        return $spec
    }

    # An app name from the Start menu
    if (-not $script:startApps) { $script:startApps = @(Get-StartApps) }
    $app = $script:startApps | Where-Object { $_.Name -eq $Entry } | Select-Object -First 1
    if (-not $app) { $app = $script:startApps | Where-Object { $_.Name -like "*$Entry*" } | Select-Object -First 1 }
    if (-not $app) {
        $msg = "Mac Dock: no app called '$Entry' in the Start menu - skipped."
        Write-Warning $msg; Write-DockLog $msg
        return $null
    }
    $spec.Name   = $app.Name
    $spec.Aumid  = $app.AppID
    $spec.Launch = "shell:AppsFolder\$($app.AppID)"
    $spec.Icon   = $spec.Launch
    try {
        $item = $script:appsFolder.ParseName($app.AppID)
        if ($item) {
            $t = [string]$item.ExtendedProperty('System.Link.TargetParsingPath')
            if ($t -like '*.exe') { $spec.Exe = $t }
        }
    } catch { }
    if ($app.AppID -eq 'Microsoft.Windows.Explorer') { $spec.Exe = Join-Path $env:WINDIR 'explorer.exe' }
    return $spec
}

# ------------------------------------------------------------------------
# Main
# ------------------------------------------------------------------------
try { Import-DockEngine }
catch { Write-DockLog "Could not build the dock: $($_ | Out-String)"; throw }

if ($Quit) {
    if ([MacDock.Dock]::SignalQuit()) { 'Mac Dock is closing.' }
    else { [MacDock.Native]::SetTaskbarsVisible($true); 'Mac Dock is not running.' }
    return
}

if ($Uninstall) {
    Remove-Item -LiteralPath $startupLnk -ErrorAction SilentlyContinue
    [void][MacDock.Dock]::SignalQuit()
    Start-Sleep -Milliseconds 800
    [MacDock.Native]::SetTaskbarsVisible($true)
    [MacDock.Native]::SetTaskbarAutoHide($false)
    'Mac Dock removed from startup and closed. The Windows taskbar is back.'
    return
}

if ($Install -or $Start) {
    $exe = Get-DockLauncher
    if ($Install) {
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($startupLnk)
        $lnk.TargetPath       = $exe
        $lnk.Arguments        = '"{0}"' -f $PSCommandPath
        $lnk.WorkingDirectory = $dataDir
        $lnk.Description      = 'Mac Dock'
        $lnk.Save()
    }
    Start-Process -FilePath $exe -ArgumentList ('"{0}"' -f $PSCommandPath)
    if ($Install) { 'Mac Dock will start in the background every time you sign in, and is starting now.' }
    else { 'Mac Dock is starting in the background.' }
    return
}

$script:wsh        = New-Object -ComObject WScript.Shell
$script:appsFolder = (New-Object -ComObject Shell.Application).Namespace('shell:AppsFolder')

$settings = New-Object MacDock.DockSettings
$settings.IconSize        = [double]$IconSize
$settings.Magnification   = [double]$Magnification
$settings.BottomGap       = [double]$BottomGap
$settings.AutoHideDock    = [bool]$AutoHideDock
$settings.HideTaskbar     = [bool]$HideTaskbar
$settings.ShowTray        = [bool]$ShowSystemTray
$settings.ShowStartButton = [bool]$ShowStartButton
$settings.ShowRunningApps = [bool]$ShowRunningApps
$settings.FrostedGlass    = [bool]$FrostedGlass
$settings.ReserveSpace    = [bool]$ReserveSpace
$settings.LogFile         = $logFile
$settings.Apps            = [MacDock.AppSpec[]]@($DockApps | ForEach-Object { Resolve-DockApp $_ } | Where-Object { $_ })

try { [MacDock.Dock]::Run($settings) }
catch { Write-DockLog "Dock stopped: $($_ | Out-String)"; throw }

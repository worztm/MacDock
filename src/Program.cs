// Mac Dock - entry point for MacDock.exe.
// Reads MacDock.ini (next to the exe), finds the listed apps and starts the dock.
//
//   MacDock.exe                  start the dock (restarts it if it's already running)
//   MacDock.exe --quit           close the running dock
//   MacDock.exe --config <file>  use a different settings file

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Text;
using System.Windows;

namespace MacDock
{
    static class Program
    {
        const string DefaultIni =
@"; Mac Dock settings. Edit this file, save it, then run MacDock.exe again
; (starting it while it's running restarts it with the new settings).

[Apps]
; One per line, in order: the app name exactly as it appears in the Start menu,
; or a full path to an .exe or .lnk file, e.g. C:\Tools\App.exe
File Explorer
Microsoft Store
Terminal
Telegram
Visual Studio Code
Helium
WPS Office
Discord

[Settings]
; icon tile size at rest, in pixels
IconSize=44
; how much the hovered icon grows (1 = off)
Magnification=1.6
; space between the dock and the bottom of the screen
BottomGap=6
; hide the dock until the mouse touches the bottom edge of the screen
AutoHideDock=true
; hide the Windows taskbar while the dock runs (it comes back when the dock quits)
HideTaskbar=true
; Wi-Fi, volume, battery, clock and notifications on the right
ShowSystemTray=true
; Windows logo tile that opens the Start menu
ShowStartButton=true
; open apps that aren't in the list appear after a divider
ShowRunningApps=true
; blurred wallpaper behind the dock
FrostedGlass=true
; only when AutoHideDock=false: maximised windows stop above the dock
ReserveSpace=false
";

        static string _log;

        [STAThread]
        static int Main(string[] args)
        {
            string exeDir = AppDomain.CurrentDomain.BaseDirectory;
            string config = Path.Combine(exeDir, "MacDock.ini");
            _log = Path.Combine(exeDir, "MacDock.log");
            bool quit = false;
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i].TrimStart('-', '/').ToLowerInvariant();
                if (a == "quit") quit = true;
                else if (a == "config" && i + 1 < args.Length) config = Path.GetFullPath(args[++i]);
            }

            if (quit)
            {
                if (!Dock.SignalQuit()) Native.SetTaskbarsVisible(true);
                return 0;
            }

            try
            {
                if (!File.Exists(config)) File.WriteAllText(config, DefaultIni, Encoding.UTF8);
                DockSettings settings = LoadSettings(config);
                settings.LogFile = _log;
                Dock.Run(settings);
                return 0;
            }
            catch (Exception ex)
            {
                Log(ex.ToString());
                MessageBox.Show("Mac Dock could not start:\n\n" + ex.Message, "Mac Dock", MessageBoxButton.OK, MessageBoxImage.Error);
                return 1;
            }
        }

        static void Log(string msg)
        {
            try { File.AppendAllText(_log, DateTime.Now.ToString("s") + " " + msg + Environment.NewLine); } catch { }
        }

        // ------------------------------------------------------------------ settings file

        static DockSettings LoadSettings(string path)
        {
            var s = new DockSettings();
            var entries = new List<string>();
            string section = "";
            foreach (string raw in File.ReadAllLines(path))
            {
                string line = raw.Trim();
                if (line.Length == 0 || line.StartsWith(";") || line.StartsWith("#")) continue;
                if (line.StartsWith("[") && line.EndsWith("]")) { section = line.Substring(1, line.Length - 2).Trim().ToLowerInvariant(); continue; }
                if (section == "apps") { entries.Add(line); continue; }
                if (section != "settings") continue;
                int eq = line.IndexOf('=');
                if (eq <= 0) continue;
                string key = line.Substring(0, eq).Trim().ToLowerInvariant();
                string val = line.Substring(eq + 1).Trim();
                switch (key)
                {
                    case "iconsize": s.IconSize = Num(val, s.IconSize); break;
                    case "magnification": s.Magnification = Num(val, s.Magnification); break;
                    case "spread": s.Spread = Num(val, s.Spread); break;
                    case "bottomgap": s.BottomGap = Num(val, s.BottomGap); break;
                    case "autohidedock": s.AutoHideDock = Flag(val, s.AutoHideDock); break;
                    case "hidetaskbar": s.HideTaskbar = Flag(val, s.HideTaskbar); break;
                    case "showsystemtray": s.ShowTray = Flag(val, s.ShowTray); break;
                    case "showstartbutton": s.ShowStartButton = Flag(val, s.ShowStartButton); break;
                    case "showrunningapps": s.ShowRunningApps = Flag(val, s.ShowRunningApps); break;
                    case "frostedglass": s.FrostedGlass = Flag(val, s.FrostedGlass); break;
                    case "reservespace": s.ReserveSpace = Flag(val, s.ReserveSpace); break;
                    default: Log("Unknown setting ignored: " + key); break;
                }
            }

            var apps = new List<AppSpec>();
            var finder = new AppFinder();
            foreach (string e in entries)
            {
                AppSpec spec = finder.Resolve(e);
                if (spec != null) apps.Add(spec);
                else Log("No app called '" + e + "' in the Start menu - skipped.");
            }
            s.Apps = apps.ToArray();
            return s;
        }

        static double Num(string v, double fallback)
        {
            double d;
            return double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out d) ? d : fallback;
        }

        static bool Flag(string v, bool fallback)
        {
            switch (v.ToLowerInvariant())
            {
                case "true": case "yes": case "on": case "1": return true;
                case "false": case "no": case "off": case "0": return false;
                default: return fallback;
            }
        }
    }

    // Turns "Telegram" or "C:\Tools\App.exe" into what the dock needs to launch the app and spot its windows
    class AppFinder
    {
        object _shell, _appsFolder, _wsh;
        List<KeyValuePair<string, string>> _startApps;   // name -> AppID, like Get-StartApps

        public AppSpec Resolve(string entry)
        {
            string path = Environment.ExpandEnvironmentVariables(entry.Trim().Trim('"'));
            try
            {
                if (Path.IsPathRooted(path) && File.Exists(path)) return FromPath(path);
            }
            catch (ArgumentException) { }

            LoadStartApps();
            string id = null, name = null;
            foreach (KeyValuePair<string, string> a in _startApps)
                if (string.Equals(a.Key, entry, StringComparison.OrdinalIgnoreCase)) { name = a.Key; id = a.Value; break; }
            if (id == null)
                foreach (KeyValuePair<string, string> a in _startApps)
                    if (a.Key.IndexOf(entry, StringComparison.OrdinalIgnoreCase) >= 0) { name = a.Key; id = a.Value; break; }
            if (id == null) return null;

            var spec = new AppSpec();
            spec.Name = name;
            spec.Aumid = id;
            spec.Launch = "shell:AppsFolder\\" + id;
            spec.Icon = spec.Launch;
            try
            {
                object item = Call(_appsFolder, "ParseName", id);
                if (item != null)
                {
                    string target = Call(item, "ExtendedProperty", "System.Link.TargetParsingPath") as string;
                    if (target != null && target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) spec.Exe = target;
                }
            }
            catch { }
            if (id == "Microsoft.Windows.Explorer") spec.Exe = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe");
            return spec;
        }

        AppSpec FromPath(string path)
        {
            var spec = new AppSpec();
            spec.Launch = path;
            spec.Icon = path;
            spec.Name = Path.GetFileNameWithoutExtension(path);
            string target = path;
            if (path.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase))
            {
                try
                {
                    if (_wsh == null) _wsh = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
                    object lnk = Call(_wsh, "CreateShortcut", path);
                    target = Get(lnk, "TargetPath") as string;
                }
                catch { target = null; }
            }
            if (target != null && target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) && File.Exists(target))
            {
                spec.Exe = target;
                if (path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                {
                    try
                    {
                        string d = FileVersionInfo.GetVersionInfo(target).FileDescription;
                        if (!string.IsNullOrWhiteSpace(d)) spec.Name = d.Trim();
                    }
                    catch { }
                }
            }
            return spec;
        }

        void LoadStartApps()
        {
            if (_startApps != null) return;
            _startApps = new List<KeyValuePair<string, string>>();
            _shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application"));
            _appsFolder = Call(_shell, "NameSpace", "shell:AppsFolder");
            object items = Call(_appsFolder, "Items");
            int count = (int)Get(items, "Count");
            for (int i = 0; i < count; i++)
            {
                try
                {
                    object item = Call(items, "Item", i);
                    string name = Get(item, "Name") as string;
                    string id = Get(item, "Path") as string;
                    if (!string.IsNullOrEmpty(name) && !string.IsNullOrEmpty(id)) _startApps.Add(new KeyValuePair<string, string>(name, id));
                }
                catch { }
            }
        }

        static object Call(object o, string method, params object[] args)
        {
            return o.GetType().InvokeMember(method, BindingFlags.InvokeMethod, null, o, args);
        }

        static object Get(object o, string prop)
        {
            return o.GetType().InvokeMember(prop, BindingFlags.GetProperty, null, o, null);
        }
    }
}

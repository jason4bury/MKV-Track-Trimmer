<#
.SYNOPSIS
    MKV Track Trimmer - Take unwanted audio and subtitle tracks out of MKV files, without re-encoding.

.DESCRIPTION
    PowerShell/WPF tool for removing unwanted audio and subtitle tracks from MKV files without re-encoding.
    It uses mkvmerge from the free MKVToolNix: the tracks you keep are copied as they are into a new file
    beside the original, the new file is checked, then the original goes to the Recycle Bin and the new
    file takes its name (or, with "Save as a new file instead", the original is kept).

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "MKV Track Trimmer v<version>\" release folders, their zips and
                                        "MKV Track Trimmer.lnk", made by Build.cmd (no exe)
    Settings and log: %APPDATA%\MKV Track Trimmer

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
    Test switches (environment, not in Settings): MTT_DATA_DIR, MTT_LOOK, MTT_SELFTEST, MTT_NO_SHOW, MTT_AUTO_ANSWER.
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
$script:AppName     = 'MKV Track Trimmer'
$script:AppVersion  = '1.05'
$script:Description = 'PowerShell/WPF tool for removing unwanted audio and subtitle tracks from MKV files without re-encoding'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/MKV-Track-Trimmer'
$script:IsPrivate   = $false
$script:AppId       = 'jason4bury.MKV-Track-Trimmer'   # taskbar ID; New-MKVTrackTrimmerShortcut.ps1 uses the same one
$script:WingetId    = 'MoritzBunkus.MKVToolNix'

# The main colour (moss), picked at build time: there is no colour setting.
$script:AccentColour = '#6B8E23'
$script:FillColour   = '#55721C'   # a little deeper, so white text on buttons stays easy to read

# ---------------------------------------------------------------------------
#  Where is everything?
# ---------------------------------------------------------------------------
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

try {
    if (-not ('HomeTool.Shell' -as [type])) {
        Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    }
    if (-not $env:MTT_NO_SHOW) { [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId) }
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# %APPDATA%\MKV Track Trimmer (never inside Source\ or a release folder). MTT_DATA_DIR overrides it (for tests). #>
    if ($env:MTT_DATA_DIR) { return $env:MTT_DATA_DIR }
    return (Join-Path $env:APPDATA $script:AppName)
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00): Windows' own Explorer-style
#  "Select Folder" box. Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}

# ---------------------------------------------------------------------------
#  The engine: files and tracks for the lists, mkvmerge runs on their own
#  threads (reading tracks, trimming with progress), and the Recycle Bin.
# ---------------------------------------------------------------------------
if (-not ('MkvTrim.Runner' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace MkvTrim {
    public class Notifier : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        protected void Raise(string name) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) { h(this, new PropertyChangedEventArgs(name)); } }
    }

    public class Track : Notifier {
        public int Id { get; set; }
        public string Kind { get; set; }          // video, audio, subtitles, or another type mkvmerge reports
        public string KindText { get; set; }
        public string KindColour { get; set; }
        public string Lang { get; set; }          // ISO 639-2 code (eng, fre ...) or und
        public string LangText { get; set; }
        public string CodecId { get; set; }
        public string CodecText { get; set; }
        public string Name { get; set; }
        public int Channels { get; set; }
        public bool WasDefault { get; set; }
        public bool Forced { get; set; }
        public bool Commentary { get; set; }
        public bool Original { get; set; }
        public double Bytes { get; set; }
        public bool BytesKnown { get; set; }
        public string SizeText { get; set; }
        public bool CanUntick { get { return Kind == "audio" || Kind == "subtitles"; } }
        private bool keep = true;
        public bool Keep { get { return keep; } set { if (keep != value) { keep = value; Raise("Keep"); Raise("CanBeDefault"); } } }
        private bool isDefault;
        public bool IsDefault { get { return isDefault; } set { if (isDefault != value) { isDefault = value; Raise("IsDefault"); Raise("DefaultText"); } } }
        public bool CanBeDefault { get { return keep && CanUntick; } }
        public string DefaultText { get { return isDefault ? "Default" : "Make default"; } }
    }

    public class MkvFile : Notifier {
        public MkvFile() { Tracks = new List<Track>(); }
        public string Path { get; set; }
        public string Name { get; set; }
        public string Folder { get; set; }
        public double Size { get; set; }
        public double Seconds { get; set; }
        public List<Track> Tracks { get; set; }
        public bool HandPicked { get; set; }
        public string Error { get; set; }
        private bool ready;
        public bool Ready { get { return ready; } set { ready = value; Raise("Ready"); } }
        private bool ticked;
        public bool Ticked { get { return ticked; } set { if (ticked != value) { ticked = value; Raise("Ticked"); } } }
        private string info = "Reading...";
        public string Info { get { return info; } set { info = value; Raise("Info"); } }
        private string savedText = "";
        public string SavedText { get { return savedText; } set { savedText = value; Raise("SavedText"); } }
        private string savedColour = "#808080";
        public string SavedColour { get { return savedColour; } set { savedColour = value; Raise("SavedColour"); } }
    }

    public static class Mkv {
        public static string JsonText(string s) {
            StringBuilder b = new StringBuilder("\"");
            foreach (char c in s) {
                if (c == '\\') { b.Append("\\\\"); }
                else if (c == '"') { b.Append("\\\""); }
                else if (c < ' ') { b.Append("\\u").Append(((int)c).ToString("x4")); }
                else { b.Append(c); }
            }
            return b.Append('"').ToString();
        }

        // mkvmerge reads its options from a UTF-8 JSON file (mkvmerge @file.json), so odd file names need no quoting.
        public static string WriteOptions(string[] args) {
            string f = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "mkvtrim-" + Guid.NewGuid().ToString("N") + ".json");
            StringBuilder b = new StringBuilder("[");
            for (int i = 0; i < args.Length; i++) { if (i > 0) { b.Append(','); } b.Append(JsonText(args[i])); }
            b.Append(']');
            File.WriteAllText(f, b.ToString(), new UTF8Encoding(false));
            return f;
        }

        public static ProcessStartInfo StartInfo(string exe, string optFile) {
            ProcessStartInfo psi = new ProcessStartInfo(exe, "\"@" + optFile + "\"");
            psi.UseShellExecute = false; psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true; psi.RedirectStandardError = true;
            psi.StandardOutputEncoding = Encoding.UTF8; psi.StandardErrorEncoding = Encoding.UTF8;
            return psi;
        }

        // mkvmerge -J: the file's tracks as JSON.
        public static string Identify(string exe, string path, int timeoutMs) {
            string opt = WriteOptions(new string[] { "--identification-format", "json", "--identify", path });
            try {
                using (Process p = Process.Start(StartInfo(exe, opt))) {
                    string output = null;
                    Thread t = new Thread(delegate () { try { output = p.StandardOutput.ReadToEnd(); } catch (Exception) { /* deliberate: mkvmerge closed its output; an empty answer is reported by the caller */ } });
                    t.IsBackground = true; t.Start();
                    Thread e = new Thread(delegate () { try { p.StandardError.ReadToEnd(); } catch (Exception) { /* deliberate: only drains mkvmerge error output so it cannot stall */ } });
                    e.IsBackground = true; e.Start();
                    if (!p.WaitForExit(timeoutMs)) { try { p.Kill(); } catch (Exception) { /* best effort: mkvmerge may have ended by itself */ } throw new TimeoutException("mkvmerge took too long to read the file"); }
                    t.Join(10000);
                    return output ?? "";
                }
            } finally { try { File.Delete(opt); } catch (Exception) { /* best effort: the options file may already be gone */ } }
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct SHFILEOPSTRUCT {
            public IntPtr hwnd; public uint wFunc; public string pFrom; public string pTo; public ushort fFlags;
            [MarshalAs(UnmanagedType.Bool)] public bool fAnyOperationsAborted; public IntPtr hNameMappings; public string lpszProgressTitle;
        }
        [DllImport("shell32.dll", CharSet = CharSet.Unicode)] private static extern int SHFileOperation(ref SHFILEOPSTRUCT op);

        // Sends one file to the Recycle Bin. If Windows would delete it for good instead (too big for the
        // Recycle Bin), it asks first (FOF_WANTNUKEWARNING), and No leaves the file where it is.
        public static string Recycle(string path, IntPtr owner) {
            SHFILEOPSTRUCT op = new SHFILEOPSTRUCT();
            op.hwnd = owner; op.wFunc = 3;                  // FO_DELETE
            op.pFrom = path + "\0\0";
            op.fFlags = 0x40 | 0x10 | 0x4 | 0x400 | 0x4000; // ALLOWUNDO, NOCONFIRMATION, SILENT, NOERRORUI, WANTNUKEWARNING
            int r = SHFileOperation(ref op);
            if (op.fAnyOperationsAborted) { return "aborted"; }
            if (r != 0) { return "error " + r.ToString("X"); }
            if (File.Exists(path)) { return "still there"; }
            return "ok";
        }
    }

    // Lists the MKV files in folders (or takes a list of files), then reads each one's tracks, one at a time.
    public class Reader {
        public string Exe;
        public volatile bool Cancel;
        public volatile bool Finished;
        public int Total;
        public int Done;
        private readonly List<string> found = new List<string>();
        private readonly List<string[]> results = new List<string[]>();
        private readonly object gate = new object();
        private string[] paths; private bool filesOnly; private bool recurse;

        public void Start(string exe, string[] paths, bool filesOnly, bool recurse) {
            Exe = exe; this.paths = paths; this.filesOnly = filesOnly; this.recurse = recurse;
            Thread t = new Thread(Run); t.IsBackground = true; t.Start();
        }

        public static bool IsPartial(string f) { return f.EndsWith(".mkvtrim-partial.mkv", StringComparison.OrdinalIgnoreCase); }

        private void Walk(string dir, List<string> files) {
            if (Cancel) { return; }
            try {
                string[] here = Directory.GetFiles(dir, "*.mkv");
                Array.Sort(here, StringComparer.OrdinalIgnoreCase);
                foreach (string f in here) { if (f.EndsWith(".mkv", StringComparison.OrdinalIgnoreCase) && !IsPartial(f)) { files.Add(f); } }
            } catch (Exception) { /* deliberate: a folder we may not open is skipped */ }
            if (!recurse) { return; }
            try {
                string[] dirs = Directory.GetDirectories(dir);
                Array.Sort(dirs, StringComparer.OrdinalIgnoreCase);
                foreach (string d in dirs) {
                    try { if ((File.GetAttributes(d) & (FileAttributes.System | FileAttributes.ReparsePoint)) != 0) { continue; } } catch (Exception) { continue; }
                    Walk(d, files);
                }
            } catch (Exception) { /* deliberate: a folder we may not open is skipped */ }
        }

        private void Run() {
            try {
                List<string> files = new List<string>();
                if (filesOnly) { files.AddRange(paths); } else { foreach (string p in paths) { Walk(p, files); } }
                lock (gate) { found.AddRange(files); Total = files.Count; }
                foreach (string f in files) {
                    if (Cancel) { break; }
                    string json = ""; string err = "";
                    if (string.IsNullOrEmpty(Exe)) { err = "needs MKVToolNix"; }
                    else { try { json = Mkv.Identify(Exe, f, 180000); } catch (Exception e) { err = e.Message; } }
                    lock (gate) { results.Add(new string[] { f, json, err }); Done++; }
                }
            } catch (Exception e) { lock (gate) { results.Add(new string[] { "", "", e.Message }); } }
            finally { Finished = true; }
        }

        public string[] TakeFound() { lock (gate) { string[] a = found.ToArray(); found.Clear(); return a; } }
        public object[] TakeResults() { lock (gate) { object[] a = results.ToArray(); results.Clear(); return a; } }
    }

    // One mkvmerge run with --gui-mode: progress, messages and the exit code; Cancel stops it.
    public class Runner {
        public volatile bool Finished;
        public volatile bool Cancelled;
        public int ExitCode = -1;
        public double Percent;
        public string LastError = "";
        private readonly List<string> lines = new List<string>();
        private readonly object gate = new object();
        private Process p;
        private string opt;

        public void Start(string exe, string[] args) {
            opt = Mkv.WriteOptions(args);
            p = Process.Start(Mkv.StartInfo(exe, opt));
            Thread e = new Thread(delegate () {
                try { string s = p.StandardError.ReadToEnd(); if (s.Trim().Length > 0) { lock (gate) { lines.Add(s.Trim()); } LastError = s.Trim(); } } catch (Exception) { /* deliberate: the error output closed; ExitCode still tells how it went */ }
            });
            e.IsBackground = true; e.Start();
            Thread t = new Thread(ReadOut); t.IsBackground = true; t.Start();
        }

        private void ReadOut() {
            try {
                string line;
                while ((line = p.StandardOutput.ReadLine()) != null) {
                    if (line.StartsWith("#GUI#progress ")) {
                        double v;
                        if (double.TryParse(line.Substring(14).Trim().TrimEnd('%'), NumberStyles.Float, CultureInfo.InvariantCulture, out v)) { Percent = v; }
                        continue;
                    }
                    string clean = line.Replace("#GUI#error ", "").Replace("#GUI#warning ", "");
                    lock (gate) { lines.Add(clean); }
                    if (line.StartsWith("#GUI#error") || line.StartsWith("Error")) { LastError = clean; }
                }
                p.WaitForExit();
                ExitCode = p.ExitCode;
            } catch (Exception ex) { LastError = ex.Message; }
            finally { try { File.Delete(opt); } catch (Exception) { /* best effort: the options file may already be gone */ } Finished = true; }
        }

        public void Cancel() { Cancelled = true; try { if (p != null && !p.HasExited) { p.Kill(); } } catch (Exception) { /* best effort: mkvmerge may have ended by itself */ } }

        public bool Wait(int ms) {
            DateTime end = DateTime.Now.AddMilliseconds(ms);
            while (!Finished && DateTime.Now < end) { Thread.Sleep(40); }
            return Finished;
        }

        public string Log() { lock (gate) { return string.Join(Environment.NewLine, lines.ToArray()); } }
    }
}
'@
}

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
$script:Dot = [string][char]0x00B7

function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar gets a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look           = 'System'    # Light, Dark or System (the same as Windows)
        Mkvmerge       = ''          # mkvmerge.exe, when it isn't in the usual places
        Folder         = ''          # the folder last opened; none to begin with
        Recurse        = $true       # look in the folders inside it too
        KeepLanguages  = @('eng')    # the languages "English only" keeps
        RuleLanguage   = $true       # Quick keep: English only (the languages above)
        RuleOriginal   = $false      # Quick keep: + Original language
        RuleCommentary = $true       # Quick keep: Drop commentary
        SaveAsNew      = $false      # keep the original and save "<name> (trimmed).mkv"
        Removed        = @()         # files taken off the list (full paths); they stay off it until put back
        Window         = ''          # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                switch ($p.Name) {
                    'KeepLanguages' { $s.KeepLanguages = @($p.Value | Where-Object { $_ } | ForEach-Object { ([string]$_).ToLower() }) }
                    'Removed' { $s.Removed = @($p.Value | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                    { $_ -in 'Recurse', 'RuleLanguage', 'RuleOriginal', 'RuleCommentary', 'SaveAsNew' } { $s[$p.Name] = [bool]$p.Value }
                    default { $s[$p.Name] = [string]$p.Value }
                }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    if (-not @($s.KeepLanguages).Count) { $s.KeepLanguages = @('eng') }
    return $s
}

function Save-AppSetting {
    try {
        ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
    } catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

function Format-Size([double]$Bytes) {
    <# Sizes are doubles throughout, so files over 2 GB (and 4 GB) add up correctly. #>
    if ($Bytes -lt 0) { $Bytes = 0 }
    if ($Bytes -ge 1TB) { return ('{0:N2} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N0} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N0} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} bytes' -f $Bytes)
}

function Format-Duration([double]$Seconds) {
    if ($Seconds -le 0) { return '' }
    $t = [TimeSpan]::FromSeconds([Math]::Round($Seconds))
    if ($t.TotalHours -ge 1) { return ('{0}:{1:D2}:{2:D2}' -f [int][Math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds) }
    return ('{0}:{1:D2}' -f $t.Minutes, $t.Seconds)
}

function Get-Plural([int]$Count, [string]$One, [string]$Many) {
    if ($Count -eq 1) { return "1 $One" }
    return ('{0:N0} {1}' -f $Count, $Many)
}

# ---------------------------------------------------------------------------
#  Languages
# ---------------------------------------------------------------------------
$script:Languages = [ordered]@{
    eng = 'English'; fre = 'French'; ger = 'German'; spa = 'Spanish'; ita = 'Italian'; por = 'Portuguese'; dut = 'Dutch'
    swe = 'Swedish'; nor = 'Norwegian'; dan = 'Danish'; fin = 'Finnish'; pol = 'Polish'; rus = 'Russian'; jpn = 'Japanese'
    kor = 'Korean'; chi = 'Chinese'; hin = 'Hindi'; ara = 'Arabic'; tur = 'Turkish'; gre = 'Greek'; heb = 'Hebrew'
    cze = 'Czech'; hun = 'Hungarian'; tha = 'Thai'; wel = 'Welsh'; gle = 'Irish'
}
$script:LangAlias = @{ fra = 'fre'; deu = 'ger'; nld = 'dut'; zho = 'chi'; ces = 'cze'; ell = 'gre'; cym = 'wel'; ron = 'rum'; slk = 'slo'; fas = 'per'; isl = 'ice'; msa = 'may' }
$script:LangTwo = @{ en = 'eng'; fr = 'fre'; de = 'ger'; es = 'spa'; it = 'ita'; pt = 'por'; nl = 'dut'; sv = 'swe'; no = 'nor'; nb = 'nor'; nn = 'nor'; da = 'dan'
                     fi = 'fin'; pl = 'pol'; ru = 'rus'; ja = 'jpn'; ko = 'kor'; zh = 'chi'; hi = 'hin'; ar = 'ara'; tr = 'tur'; el = 'gre'; he = 'heb'
                     cs = 'cze'; hu = 'hun'; th = 'tha'; cy = 'wel'; ga = 'gle' }

function Get-LangCode([string]$Code, [string]$Ietf) {
    <# A track's language as one ISO 639-2 code (fre for fra, and so on); und when it isn't set. #>
    $c = ([string]$Code).Trim().ToLower()
    if ($script:LangAlias.ContainsKey($c)) { $c = $script:LangAlias[$c] }
    if ((-not $c -or $c -eq 'und') -and $Ietf) {
        $two = ($Ietf -split '-')[0].ToLower()
        if ($script:LangTwo.ContainsKey($two)) { $c = $script:LangTwo[$two] }
    }
    if (-not $c) { $c = 'und' }
    return $c
}

function Get-LangName([string]$Code) {
    if ($Code -eq 'und') { return 'Unknown' }
    if ($script:Languages.Contains($Code)) { return $script:Languages[$Code] }
    return $Code.ToUpper()
}

function Get-LanguageRuleName {
    <# The first Quick keep chip: "English only", or "English + French only". #>
    $names = @($script:Settings.KeepLanguages | ForEach-Object { Get-LangName $_ })
    if (-not $names.Count) { $names = @('English') }
    return (($names -join ' + ') + ' only')
}

# ---------------------------------------------------------------------------
#  mkvmerge: where it is, the tracks it reads, and what each track weighs
# ---------------------------------------------------------------------------
function Find-Mkvmerge {
    <# mkvmerge.exe: the Settings path, then PATH, then where MKVToolNix installs itself. $null if it isn't anywhere. #>
    param([string]$SettingPath = $script:Settings.Mkvmerge, [string[]]$Places, [switch]$NoPath)
    if ($SettingPath) {
        $p = $SettingPath.Trim().Trim('"')
        if ((Test-Path -LiteralPath $p -PathType Container)) { $p = Join-Path $p 'mkvmerge.exe' }
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    }
    if (-not $NoPath) {
        $c = Get-Command mkvmerge.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($c) { return $c.Source }
    }
    if ($null -eq $Places) {
        $Places = @((Join-Path $env:ProgramFiles 'MKVToolNix'), (Join-Path ${env:ProgramFiles(x86)} 'MKVToolNix'), (Join-Path $env:LOCALAPPDATA 'Programs\MKVToolNix'))
    }
    foreach ($d in $Places) {
        if (-not $d) { continue }
        $p = Join-Path $d 'mkvmerge.exe'
        if (Test-Path -LiteralPath $p -PathType Leaf) { return $p }
    }
    return $null
}

function Get-MkvmergeVersion([string]$Exe) {
    try { return ((& $Exe --version 2>$null) | Select-Object -First 1) -replace '^mkvmerge\s+', '' } catch { Write-AppLog "Couldn't read the mkvmerge version: $($_.Exception.Message)"; return '' }
}

function Get-TrackGuessKbps($Track, [string]$CodecName, $Props) {
    <# A typical bit rate when the file doesn't say how big a track is (files not made by mkvmerge). #>
    $ch = [Math]::Max(1, $Track.Channels)
    switch -regex ($Track.CodecId) {
        '^A_TRUEHD' { if ($CodecName -match 'Atmos') { return 5000 } return 3500 }
        '^A_DTS' { if ($CodecName -match 'Master|MA') { return 3500 } if ($CodecName -match 'High Res|HRA') { return 2000 } if ($CodecName -match 'Express') { return 500 } return 1509 }
        '^A_EAC3' { if ($ch -le 2) { return 224 } return 640 }
        '^A_AC3' { if ($ch -le 2) { return 192 } return 448 }
        '^A_AAC' { return [Math]::Max(96, 64 * $ch) }
        '^A_OPUS' { return 48 * $ch }
        '^A_VORBIS' { return 64 * $ch }
        '^A_FLAC' { return 450 * $ch }
        '^A_PCM' { $bits = [double]$Props.audio_bits_per_sample; if (-not $bits) { $bits = 16 }; $rate = [double]$Props.audio_sampling_frequency; if (-not $rate) { $rate = 48000 }; return $rate * $bits * $ch / 1000 }
        '^A_MPEG' { return 192 }
        '^S_HDMV|^S_PGS' { return 40 }
        '^S_VOBSUB' { return 12 }
        '^S_' { return 0.3 }
        '^A_' { return 64 * $ch }
    }
    return 0
}

function Get-CodecText($Track, [string]$Codec, $Props) {
    $c = $Codec -replace '^AVC/H\.264/MPEG-4p10$', 'H.264' -replace '^HEVC/H\.265/MPEG-H$', 'HEVC' -replace '^SubRip/SRT$', 'SRT' -replace '^HDMV PGS$', 'PGS' -replace '^SubStationAlpha$', 'ASS'
    switch ($Track.Kind) {
        'video' { if ($Props.pixel_dimensions) { $c += "  $($Props.pixel_dimensions)" } }
        'audio' {
            $ch = switch ($Track.Channels) { 0 { '' } 1 { 'mono' } 2 { 'stereo' } 6 { '5.1' } 7 { '6.1' } 8 { '7.1' } default { "$_ ch" } }
            if ($ch) { $c += "  $ch" }
        }
    }
    return $c
}

# Track names that mean a commentary, misspellings included (commenatary, comentary, Kommentar).
$script:CommentaryNames = 'comment|com+e?n+a?t[ae]?r|kommentar'

function ConvertFrom-MkvJson {
    <# Fills a MkvTrim.MkvFile from mkvmerge -J. Returns $false (with .Error set) when the file can't be read. #>
    param([MkvTrim.MkvFile]$File, [string]$Json)
    try { $j = $Json | ConvertFrom-Json } catch { $File.Error = "mkvmerge's answer couldn't be read"; return $false }
    if (-not $j -or -not $j.container -or -not $j.container.recognized) {
        $File.Error = if ($j -and @($j.errors).Count) { [string]@($j.errors)[0] } else { "Not an MKV file mkvmerge can read" }
        return $false
    }
    if ($j.container.type -and $j.container.type -ne 'Matroska') { $File.Error = "It's a $($j.container.type) file, not MKV"; return $false }
    $File.Seconds = [double]$j.container.properties.duration / 1e9
    $list = New-Object 'System.Collections.Generic.List[MkvTrim.Track]'
    foreach ($t in @($j.tracks)) {
        $p = $t.properties
        $tr = New-Object MkvTrim.Track
        $tr.Id = [int]$t.id
        $tr.Kind = [string]$t.type
        $tr.KindText = switch ($tr.Kind) { 'video' { 'Video' } 'audio' { 'Audio' } 'subtitles' { 'Subs' } default { (Get-Culture).TextInfo.ToTitleCase($tr.Kind) } }
        $tr.KindColour = switch ($tr.Kind) { 'video' { '#5E6B6C' } 'audio' { $script:FillColour } 'subtitles' { '#3F6E9E' } default { '#7A6248' } }
        $tr.Lang = Get-LangCode ([string]$p.language) ([string]$p.language_ietf)
        $tr.LangText = Get-LangName $tr.Lang
        $tr.CodecId = [string]$p.codec_id
        $tr.Channels = [int]$p.audio_channels
        $tr.Name = [string]$p.track_name
        $tr.WasDefault = [bool]$p.default_track
        $tr.Forced = [bool]$p.forced_track
        $tr.Original = [bool]$p.flag_original
        $tr.Commentary = [bool]$p.flag_commentary -or ($tr.Name -match $script:CommentaryNames)
        $tr.CodecText = Get-CodecText $tr ([string]$t.codec) $p
        if ($p.tag_number_of_bytes) { $tr.Bytes = [double]$p.tag_number_of_bytes; $tr.BytesKnown = $true }
        elseif ($p.tag_bps -and $File.Seconds) { $tr.Bytes = [double]$p.tag_bps / 8 * $File.Seconds; $tr.BytesKnown = $true }
        elseif ($tr.Kind -ne 'video') { $tr.Bytes = (Get-TrackGuessKbps $tr ([string]$t.codec) $p) * 1000 / 8 * $File.Seconds }
        $list.Add($tr)
    }
    # Guessed sizes can't add up to more than the file: if they would (short or low-bit-rate files), scale them down.
    $known = 0.0; $guessed = 0.0
    foreach ($tr in $list) { if ($tr.BytesKnown) { $known += $tr.Bytes } elseif ($tr.Kind -ne 'video') { $guessed += $tr.Bytes } }
    $room = [Math]::Max(0.0, $File.Size - $known) * $(if (@($list | Where-Object { $_.Kind -eq 'video' -and -not $_.BytesKnown }).Count) { 0.5 } else { 0.98 })
    if ($guessed -gt $room -and $guessed -gt 0) { foreach ($tr in $list) { if (-not $tr.BytesKnown -and $tr.Kind -ne 'video') { $tr.Bytes = $tr.Bytes * $room / $guessed } } }
    # Video (and anything the file didn't size) gets what's left of the file.
    $others = 0.0; foreach ($tr in $list) { if ($tr.Kind -ne 'video' -or $tr.BytesKnown) { $others += $tr.Bytes } }
    $videos = @($list | Where-Object { $_.Kind -eq 'video' -and -not $_.BytesKnown })
    if ($videos.Count) { foreach ($v in $videos) { $v.Bytes = [Math]::Max(0.0, ([double]$File.Size - $others) / $videos.Count) } }
    foreach ($tr in $list) { $tr.SizeText = $(if ($tr.Bytes -gt 0) { $(if ($tr.BytesKnown) { '' } else { 'about ' }) + (Format-Size $tr.Bytes) } else { '' }) }
    # One default per kind to begin with: the first track the file marks as default.
    foreach ($kind in 'audio', 'subtitles') {
        $first = $list | Where-Object { $_.Kind -eq $kind -and $_.WasDefault } | Select-Object -First 1
        foreach ($tr in $list) { if ($tr.Kind -eq $kind) { $tr.IsDefault = ($tr -eq $first) } }
    }
    $File.Tracks = $list
    $File.Error = ''
    return $true
}

# ---------------------------------------------------------------------------
#  Which tracks to keep
# ---------------------------------------------------------------------------
function Get-OriginalLanguage([MkvTrim.MkvFile]$File) {
    <# The film's own language: the audio track marked "original", else the first audio track's language. #>
    $audio = @($File.Tracks | Where-Object { $_.Kind -eq 'audio' })
    $o = $audio | Where-Object { $_.Original -and $_.Lang -ne 'und' } | Select-Object -First 1
    if (-not $o) { $o = $audio | Where-Object { -not $_.Commentary } | Select-Object -First 1 }
    if ($o) { return $o.Lang }
    return ''
}

function Set-DefaultChoice([MkvTrim.MkvFile]$File) {
    <# Keeps one default audio track (and at most one default subtitle) among the tracks being kept. #>
    foreach ($kind in 'audio', 'subtitles') {
        $kept = @($File.Tracks | Where-Object { $_.Kind -eq $kind -and $_.Keep })
        foreach ($t in $File.Tracks) { if ($t.Kind -eq $kind -and -not $t.Keep) { $t.IsDefault = $false } }
        $cur = @($kept | Where-Object { $_.IsDefault })
        if ($cur.Count -gt 1) { foreach ($t in $cur[1..($cur.Count - 1)]) { $t.IsDefault = $false } }
        if (-not $cur.Count -and $kind -eq 'audio' -and $kept.Count) {
            $pick = $kept | Where-Object { $_.WasDefault } | Select-Object -First 1
            if (-not $pick) { $pick = $kept | Where-Object { -not $_.Commentary } | Select-Object -First 1 }
            if (-not $pick) { $pick = $kept[0] }
            $pick.IsDefault = $true
        }
    }
}

function Set-QuickKeep([MkvTrim.MkvFile]$File) {
    <# Ticks the tracks the Quick keep chips keep. Video is always kept, and so is at least one audio track. #>
    $s = $script:Settings
    $langs = @($s.KeepLanguages)
    $orig = if ($s.RuleOriginal) { Get-OriginalLanguage $File } else { '' }
    foreach ($t in $File.Tracks) {
        if (-not $t.CanUntick) { $t.Keep = $true; continue }
        $k = $true
        if ($s.RuleLanguage) {
            $k = ($langs -contains $t.Lang) -or $t.Lang -eq 'und'
            if (-not $k -and $orig -and $t.Kind -eq 'audio' -and $t.Lang -eq $orig) { $k = $true }
        }
        if ($s.RuleCommentary -and $t.Commentary) { $k = $false }
        $t.Keep = $k
    }
    $audio = @($File.Tracks | Where-Object { $_.Kind -eq 'audio' })
    if ($audio.Count -and -not ($audio | Where-Object { $_.Keep })) {
        $first = $audio | Where-Object { -not $_.Commentary } | Select-Object -First 1
        if (-not $first) { $first = $audio[0] }
        $first.Keep = $true
    }
    $File.HandPicked = $false
    Set-DefaultChoice $File
}

function Get-TrimPlan([MkvTrim.MkvFile]$File) {
    <# What trimming would do: tracks kept and removed, the new size and whether anything changes at all. #>
    $kept = @($File.Tracks | Where-Object { $_.Keep })
    $removed = @($File.Tracks | Where-Object { -not $_.Keep })
    $saved = 0.0; foreach ($t in $removed) { $saved += [double]$t.Bytes }
    $flags = @($kept | Where-Object { $_.CanUntick -and ($_.IsDefault -ne $_.WasDefault) })
    return [pscustomobject]@{
        Kept = $kept; Removed = $removed; Total = $File.Tracks.Count
        Saved = $saved; NewSize = [Math]::Max(0.0, [double]$File.Size - $saved)
        FlagsChange = [bool]$flags.Count
        Needed = [bool]($removed.Count -or $flags.Count)
        Estimated = [bool]($removed | Where-Object { -not $_.BytesKnown })
    }
}

function Update-FileInfo([MkvTrim.MkvFile]$File) {
    <# The second line and the right-hand note of a file in the list. #>
    if ($File.Error) {
        $File.Info = $File.Error; $File.SavedText = "can't trim"; $File.SavedColour = $script:Palette.Bad; return
    }
    if (-not $File.Ready) { return }
    $plan = Get-TrimPlan $File
    $line = "$(Get-Plural $plan.Total 'track' 'tracks') $script:Dot $(Format-Size $File.Size)"
    if ($File.Seconds) { $line += " $script:Dot $(Format-Duration $File.Seconds)" }
    if ($File.HandPicked) { $line += " $script:Dot your picks" }
    $File.Info = $line
    if ($plan.Removed.Count) {
        $File.SavedText = $(if ($plan.Estimated) { 'saves about ' } else { 'saves ' }) + (Format-Size $plan.Saved)
        $File.SavedColour = $script:Palette.Accent
    } elseif ($plan.FlagsChange) {
        $File.SavedText = 'default changes'; $File.SavedColour = $script:Palette.Accent
    } else {
        $File.SavedText = 'nothing to remove'; $File.SavedColour = $script:Palette.Soft
    }
}

# ---------------------------------------------------------------------------
#  Trimming: mkvmerge copies the kept tracks to a work file beside the original,
#  the work file is checked, then the original goes to the Recycle Bin.
# ---------------------------------------------------------------------------
function Test-RecycleBin([string]$Path) {
    <# Only files on fixed drives of this PC can go to the Recycle Bin (network and USB-stick files would be deleted for good). #>
    if ($env:MTT_TEST_NO_RECYCLE) { return $false }
    if ($Path.StartsWith('\\')) { return $false }
    try { return ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($Path)).DriveType -eq 'Fixed') } catch { Write-AppLog "Couldn't tell what kind of drive $Path is on, so no Recycle Bin: $($_.Exception.Message)"; return $false }
}

function Send-ToRecycleBin([string]$Path) {
    <# 'ok', or why not. Never deletes for good. #>
    if (-not (Test-RecycleBin $Path)) { return 'no Recycle Bin on that drive' }
    $h = [IntPtr]::Zero
    try { if ($script:Window) { $h = (New-Object Windows.Interop.WindowInteropHelper $script:Window).Handle } } catch { $h = [IntPtr]::Zero }  # deliberate: no window yet, so the Recycle Bin question has no owner window
    return [MkvTrim.Mkv]::Recycle($Path, $h)
}

function Get-FreeName([string]$Path) {
    <# The path, or "name (2).mkv" and so on when it's taken. #>
    if (-not (Test-Path -LiteralPath $Path)) { return $Path }
    $dir = [IO.Path]::GetDirectoryName($Path); $base = [IO.Path]::GetFileNameWithoutExtension($Path); $ext = [IO.Path]::GetExtension($Path)
    for ($i = 2; $i -lt 1000; $i++) {
        $p = Join-Path $dir "$base ($i)$ext"
        if (-not (Test-Path -LiteralPath $p)) { return $p }
    }
    throw "No free name for $Path"
}

function Get-TrimArgument([MkvTrim.MkvFile]$File, [string]$OutPath) {
    <# mkvmerge's options: the kept audio and subtitle tracks, their default flags, the output and the source. #>
    $a = New-Object 'System.Collections.Generic.List[string]'
    $a.AddRange([string[]]@('--gui-mode', '-o', $OutPath))
    $audio = @($File.Tracks | Where-Object { $_.Kind -eq 'audio' })
    $subs = @($File.Tracks | Where-Object { $_.Kind -eq 'subtitles' })
    $keptA = @($audio | Where-Object { $_.Keep }); $keptS = @($subs | Where-Object { $_.Keep })
    if ($keptA.Count -lt $audio.Count) { $a.Add('--audio-tracks'); $a.Add((($keptA | ForEach-Object { $_.Id }) -join ',')) }
    if ($subs.Count -and -not $keptS.Count) { $a.Add('--no-subtitles') }
    elseif ($keptS.Count -lt $subs.Count) { $a.Add('--subtitle-tracks'); $a.Add((($keptS | ForEach-Object { $_.Id }) -join ',')) }
    foreach ($t in @($keptA) + @($keptS)) { $a.Add('--default-track-flag'); $a.Add("$($t.Id):$(if ($t.IsDefault) { 1 } else { 0 })") }
    $a.Add($File.Path)
    return , $a.ToArray()
}

function Start-TrimFile {
    <# Starts mkvmerge for one file. Returns the job, or a string saying why it can't start. #>
    param([MkvTrim.MkvFile]$File, [string]$Exe)
    if (-not $Exe) { return 'MKVToolNix (mkvmerge) isn''t installed.' }
    if (-not (Test-Path -LiteralPath $File.Path)) { return 'The file isn''t there any more.' }
    $plan = Get-TrimPlan $File
    if (-not $plan.Needed) { return 'skip' }
    $audio = @($File.Tracks | Where-Object { $_.Kind -eq 'audio' })
    if ($audio.Count -and -not ($audio | Where-Object { $_.Keep })) { return 'At least one audio track has to be kept.' }
    $dir = [IO.Path]::GetDirectoryName($File.Path)
    $temp = Join-Path $dir ([IO.Path]::GetFileNameWithoutExtension($File.Path) + '.mkvtrim-partial.mkv')
    if (Test-Path -LiteralPath $temp) {
        # Left by a run that was stopped (a power cut, say): the Recycle Bin, or a new work name.
        if ((Send-ToRecycleBin $temp) -ne 'ok') { $temp = Get-FreeName $temp }
    }
    # Room for the new file beside the old one?
    if (-not $dir.StartsWith('\\')) {
        try {
            $free = [double]([IO.DriveInfo]::new([IO.Path]::GetPathRoot($dir)).AvailableFreeSpace)
            if ($free -lt $plan.NewSize * 1.02 + 50MB) { return "Not enough free space: it needs about $(Format-Size ($plan.NewSize + 50MB)) and the drive has $(Format-Size $free)." }
        } catch { Write-AppLog "Free space not known for $dir" }
    }
    $runner = New-Object MkvTrim.Runner
    $runner.Start($Exe, (Get-TrimArgument $File $temp))
    Write-AppLog "Trimming $($File.Path): keeping $(($plan.Kept | ForEach-Object { $_.Id }) -join ','), removing $(($plan.Removed | ForEach-Object { "$($_.Id) $($_.Kind) $($_.Lang)" }) -join '; ')"
    return [pscustomobject]@{ File = $File; Runner = $runner; Temp = $temp; Plan = $plan; Exe = $Exe }
}

function Complete-TrimFile {
    <# After mkvmerge: checks the new file, then swaps it in. Returns @{ Ok; Text; Path }. #>
    param($Job)
    $f = $Job.File; $r = $Job.Runner; $temp = $Job.Temp
    $fail = {
        param([string]$Why)
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue }   # the unfinished work file (never the original)
        Write-AppLog "Not trimmed: $($f.Path): $Why"
        return [pscustomobject]@{ Ok = $false; Text = $Why; Path = $f.Path }
    }
    if ($r.Cancelled) { return (& $fail 'Cancelled: the file is unchanged.') }
    if ($r.ExitCode -ge 2 -or $r.ExitCode -lt 0) {
        $why = if ($r.LastError) { $r.LastError } else { "mkvmerge stopped (code $($r.ExitCode))" }
        Write-AppLog "mkvmerge said: $($r.Log())"
        return (& $fail $why)
    }
    if (-not (Test-Path -LiteralPath $temp)) { return (& $fail 'mkvmerge made no file.') }
    # Check the new file: mkvmerge must read it, with the tracks kept and the same length.
    $check = New-Object MkvTrim.MkvFile
    $check.Path = $temp; $check.Size = [double](Get-Item -LiteralPath $temp).Length
    try { $ok = ConvertFrom-MkvJson $check ([MkvTrim.Mkv]::Identify($Job.Exe, $temp, 180000)) } catch { $ok = $false; $check.Error = $_.Exception.Message }
    if (-not $ok) { return (& $fail "The new file didn't check out: $($check.Error)") }
    if ($check.Tracks.Count -ne $Job.Plan.Kept.Count) { return (& $fail "The new file has $($check.Tracks.Count) tracks, not $($Job.Plan.Kept.Count).") }
    $tolerance = [Math]::Max(2.0, $f.Seconds * 0.005)
    if ($f.Seconds -gt 0 -and [Math]::Abs($check.Seconds - $f.Seconds) -gt $tolerance) {
        return (& $fail "The new file is $(Format-Duration $check.Seconds) long, not $(Format-Duration $f.Seconds).")
    }
    $created = (Get-Item -LiteralPath $f.Path).CreationTime; $written = (Get-Item -LiteralPath $f.Path).LastWriteTime
    $dir = [IO.Path]::GetDirectoryName($f.Path)
    $newName = Get-FreeName (Join-Path $dir ([IO.Path]::GetFileNameWithoutExtension($f.Path) + ' (trimmed).mkv'))
    $saved = Format-Size ([double]$f.Size - $check.Size)
    if ($script:Settings.SaveAsNew) {
        [IO.File]::Move($temp, $newName)
        Write-AppLog "Saved $newName ($(Format-Size $f.Size) -> $(Format-Size $check.Size)); the original is kept"
        return [pscustomobject]@{ Ok = $true; Text = "Saved as $([IO.Path]::GetFileName($newName)), $saved smaller. The original is kept."; Path = $newName }
    }
    $bin = Send-ToRecycleBin $f.Path
    if ($bin -ne 'ok') {
        [IO.File]::Move($temp, $newName)
        Write-AppLog "Original kept ($bin); saved $newName"
        return [pscustomobject]@{ Ok = $true; Text = "The original couldn't go to the Recycle Bin ($bin), so it's kept and the trimmed copy is $([IO.Path]::GetFileName($newName))."; Path = $newName }
    }
    [IO.File]::Move($temp, $f.Path)
    try { $fi = Get-Item -LiteralPath $f.Path; $fi.CreationTime = $created; $fi.LastWriteTime = $written } catch { Write-AppLog 'Dates not copied' }
    Write-AppLog "Trimmed $($f.Path): $(Format-Size $f.Size) -> $(Format-Size $check.Size); original in the Recycle Bin"
    return [pscustomobject]@{ Ok = $true; Text = "Trimmed: $saved saved. The original is in the Recycle Bin."; Path = $f.Path }
}

function Test-RemovedFile([string]$Path) {
    <# Was this file taken off the list (Remove from list)? #>
    foreach ($r in @($script:Settings.Removed)) { if ([string]$r -ieq $Path) { return $true } }
    return $false
}

function Add-RemovedFile([string[]]$Paths) {
    <# Remembers files taken off the list, so they stay off it after the folder is read again or a restart. #>
    $keep = @(@($script:Settings.Removed) | Where-Object { $_ })
    foreach ($p in $Paths) { if ($p -and -not ($keep | Where-Object { $_ -ieq $p })) { $keep += $p } }
    $script:Settings.Removed = @($keep)
    Save-AppSetting
}

function Restore-RemovedFile([string[]]$Paths) {
    <# Put back: takes files off the Removed list (the caller lists them again). #>
    $script:Settings.Removed = @(@($script:Settings.Removed) | Where-Object { $x = [string]$_; -not ($Paths | Where-Object { $_ -ieq $x }) })
    Save-AppSetting
}

if ($env:MTT_NO_SHOW) { $script:Settings = Get-AppSetting; $script:Palette = @{ Accent = '#55721C'; Soft = '#4F5648'; Bad = '#B3261E'; Good = '#2F7A2F' }; return }   # tests of the engine only

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows, the default), used from the next start.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # deliberate: the Windows light/dark setting cannot be read, so the light look
        }
    }
}
$script:Dark = Test-DarkLook
if ($env:MTT_LOOK -eq 'Dark') { $script:Dark = $true } elseif ($env:MTT_LOOK -eq 'Light') { $script:Dark = $false }   # only for tests and screenshots
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#121610'; Card = '#1A2017'; Line = '#2F3A2A'; ScrollThumb = '#2F3A2A'; Ink = '#F1F4EC'; Soft = '#C3CBB8'; AccentInk = '#FFFFFF'
       Field = '#0E120C'; Good = '#7FCB7F'; Warn = '#E8B04A'; Bad = '#F07A72'; Accent = '#A9CB62'
       Select = (Get-Mix $script:AccentColour '#121610' 0.48); Hover = (Get-Mix $script:AccentColour '#121610' 0.18); Band = (Get-Mix $script:AccentColour '#121610' 0.07) }
} else {
    @{ Page = '#F2F5EC'; Card = '#FFFFFF'; Line = '#D6DFC8'; ScrollThumb = '#858D7B'; Ink = '#161B10'; Soft = '#4F5648'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#2F7A2F'; Warn = '#9A5B00'; Bad = '#B3261E'; Accent = $script:FillColour
       Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.30); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.10); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.04) }
}
$script:Palette['Fill'] = $script:FillColour
$script:Palette['FillHover'] = Get-Mix $script:FillColour '#FFFFFF' 0.86
$script:Palette['FillPress'] = Get-Mix $script:FillColour '#000000' 0.80
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('MttDwm' -as [type])) { Add-Type -Namespace '' -Name 'MttDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][MttDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'MKV-Track-Trimmer.ico'

# Shared styles: rounded buttons, the Home Launcher's slim scroll bars, text boxes, tick boxes, chips, lists, progress.
$script:Styles = @'
    <BooleanToVisibilityConverter x:Key="B2V"/>
    <SolidColorBrush x:Key="{x:Static SystemColors.ControlBrushKey}" Color="Transparent"/>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{FillHover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{FillPress}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="10,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="6"/><Setter Property="Minimum" Value="0"/><Setter Property="Maximum" Value="100"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid>
          <Border x:Name="PART_Track" CornerRadius="3" Background="{Line}"/>
          <Border x:Name="PART_Indicator" CornerRadius="3" Background="{Accent}" HorizontalAlignment="Left"/>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="Height" Value="34"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBox"><Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/></Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,8" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Fill}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Soft}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter x:Name="CP" Margin="10,0,0,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="Content" Value="{x:Null}"><Setter TargetName="CP" Property="Margin" Value="0"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Box" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Chip" TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <Border x:Name="B" Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="16" Padding="12,6,14,6">
          <StackPanel Orientation="Horizontal">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Margin="0,1,7,0" VerticalAlignment="Center" Visibility="Collapsed" Foreground="{AccentInk}"/>
            <ContentPresenter VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}"/>
          </StackPanel>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Fill}"/><Setter TargetName="B" Property="BorderBrush" Value="{Fill}"/>
            <Setter Property="Foreground" Value="{AccentInk}"/><Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Padding="12,6"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Separator">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Separator"><Border Height="1" Background="{Line}" Margin="6,4"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13.5"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="IconText" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Margin" Value="0,1,8,0"/>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
    </Style>
    <Style x:Key="Pill" TargetType="Border">
      <Setter Property="CornerRadius" Value="10"/><Setter Property="Padding" Value="8,2,8,3"/><Setter Property="HorizontalAlignment" Value="Left"/><Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style x:Key="PillText" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#FFFFFF"/><Setter Property="FontSize" Value="12"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
'@

#region MESSAGES
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="580" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). MTT_AUTO_ANSWER answers it in tests. #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    if ($env:MTT_AUTO_ANSWER) { Write-AppLog "TEST message: $Text"; return ($env:MTT_AUTO_ANSWER -eq 'yes') }
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="24" MaxWidth="600">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutWhat" TextWrapping="Wrap" Margin="0,10,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'MKV-Track-Trimmer.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = "$script:Description."
    $w.FindName('AboutWhat').Text         = 'It lists the MKV files in a folder, shows each one''s video, audio and subtitle tracks, and takes out the ones you don''t want (other languages, commentaries) with mkvmerge from the free MKVToolNix. The tracks you keep are copied exactly as they are, so nothing is re-encoded and nothing loses quality. Originals go to the Recycle Bin, never deleted for good.'
    $w.FindName('AboutData').Text         = "Settings and log: $script:DataDir`nIt never uses the internet (Install in Settings runs winget, Windows' own installer, only when you click it)."
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  $script:Dot  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
MKV Track Trimmer takes unwanted audio and subtitle tracks out of MKV films and episodes: the dubbed languages you never listen to, director's commentaries, subtitles in languages you don't read.
The tracks you keep are copied exactly as they are (no re-encoding, no loss of quality), so it's quick and the picture and sound are untouched. Trimmed files are smaller and your TV or media server picks the right language by itself.
## What you need
mkvmerge, part of the free MKVToolNix (mkvtoolnix.download). MKV Track Trimmer finds it by itself in the usual places.
- If it isn't installed, a note at the top has an Install button: it opens winget (Windows' own installer) in its own window to install MKVToolNix (package MoritzBunkus.MKVToolNix).
- Settings shows what was found and lets you point at mkvmerge.exe yourself.
## First time
1. Click Folder... and pick a folder of MKV files (Windows' own folder picker). The folders inside it are read too (Settings can turn that off). You can also type or paste a folder into the box and press Enter, or click Add files... to pick single files. Clear empties the box and the list.
2. Each file's tracks are read (it takes a moment for a big folder; nothing is changed). The list shows how many tracks each file has and how much space trimming would save.
3. Click a file to see its tracks on the right. Ticked tracks are kept; unticked ones say "remove".
4. Click Trim this file, or tick files on the left and click Trim all ticked.

=== Choosing tracks
## Quick keep
The chips above the lists pick the tracks to keep in every file, so you don't have to tick them one by one:
- English only: keeps audio and subtitles in English (or the languages chosen in Settings, and then the chip is named after them). Tracks with no language set are kept, to be safe.
- + Original language: also keeps the film's own audio language (the track marked "original", or the first audio track), so a Japanese film keeps its Japanese sound as well as English.
- Drop commentary: takes out commentary tracks (marked as one, or named "commentary", common misspellings such as "comentary" and "commenatary" included).
With every chip off, everything is kept. Changing a chip changes every file except those whose ticks you changed by hand (they say "your picks"; Use quick keep puts them back on the chips).
## The tracks
- Video is always kept. At least one audio track is always kept: if the chips would take them all out, the first one stays, and you're told if you try to untick the last one.
- Make default: the audio track (and subtitle track, if you like) that players start with. Click it on the track you want; click Default on a subtitle track again for no default subtitles.
- Forced, Commentary and Original are what the file says about each track.
- Sizes are what the file says, or "about" when the file doesn't say and the size is worked out from the track's kind.
The line under the tracks says how many are kept and the new size, such as "Keep 3 of 6 tracks. New size about 3.21 GB (was 4.08 GB)."

=== Trimming
## How it trims
1. mkvmerge copies the tracks you keep into a work file beside the original (name.mkvtrim-partial.mkv). The bar shows how far it has got; Cancel stops it and removes the unfinished work file, leaving the original as it was.
2. Then the work file is checked: mkvmerge must read it, with the right number of tracks, and it must be the same length as the original.
3. Only then does the original go to the Recycle Bin, and the new file takes its name (and keeps its dates, so your media library doesn't see it as new).
## Your originals are safe
- The original is never deleted for good. If it can't go to the Recycle Bin (a network drive or USB stick has none, or Windows says it's too big for it and you say No), the original stays and the trimmed copy is saved as "name (trimmed).mkv".
- Settings has "Save as a new file instead": then the original always stays and the trimmed copy is "name (trimmed).mkv".
- Files with nothing to remove are skipped. It checks there's room on the drive for the new file first.
- Chapters, attachments (such as subtitle fonts) and tags are kept.

=== The file list
## Search and ticks
Type in the search box to show only files whose name or folder has those words; Clear (or Esc) empties it. Tick all and Untick all work on the files shown.
## Removing from the list
- Remove from list (above the files), the Delete key or right-click, Remove from list takes the chosen files off the list; hold Ctrl or Shift to choose several.
- Right-click, Remove all ticked from list does the same for every ticked file.
- The files themselves are never touched. They stay off the list, even when the folder is read again or the app restarts, until you put them back in Settings (Removed from the list: Put back or Put all back), or pick them with Add files... again.
- A file being trimmed (or waiting its turn) stays on the list until it's done.
- Right-click, Open its folder shows the file in File Explorer.

=== More
## Settings
- mkvmerge (found, or pick it, or Install). Install MKVToolNix with winget does the same as the Install MKVToolNix button at the top. Look again looks for mkvmerge once more (for example after winget has finished) and says what it found.
- The languages English only keeps, and look in folders inside the folder.
- Save as a new file instead.
- The files removed from the list (Put back, Put all back).
- The look (Light, Dark or the same as Windows, used from the next start).
- The log: Open log opens the log in Notepad.
- Settings stays open after Save; Close shuts it.
## Keyboard
- F1: this Help.
- Ctrl+F: the search box. Esc in a box: clear it.
- Enter in the folder box: open that folder.
- Delete in the list of files: take the chosen files off the list.
## Where things are kept
Settings and the log (every trim, with what was kept and removed) are in %APPDATA%\MKV Track Trimmer. About shows the full path. Nothing is sent anywhere.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

# ---------------------------------------------------------------------------
#  Installing MKVToolNix with winget
# ---------------------------------------------------------------------------
function Install-MkvToolNix([Windows.Window]$Owner = $script:Window) {
    <# Opens winget in its own window to install MKVToolNix (you see and answer its questions). #>
    $winget = (Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $winget) {
        if (Show-AppMessage "winget (Windows' own installer) isn't on this PC, so MKVToolNix can't be installed from here. Open MKVToolNix's download page?" -YesText 'Open the page' -NoText 'Not now' -Owner $Owner) { Start-Process 'https://mkvtoolnix.download/downloads.html' }
        return
    }
    if (-not (Show-AppMessage "Install MKVToolNix (free) with winget? A window opens where winget installs it (package $script:WingetId); answer its questions there. MKV Track Trimmer finds it once it's done." -YesText 'Install it' -NoText 'Cancel' -Owner $Owner)) { return }
    Write-AppLog 'Installing MKVToolNix with winget'
    $script:InstallProc = Start-Process -FilePath $winget -ArgumentList @('install', '--id', $script:WingetId, '-e') -PassThru
    Set-Status 'Installing MKVToolNix in winget''s window...'
}

#region SETTINGS
function Show-Settings {
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="820" Height="820" MinWidth="640" MinHeight="560" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,14,22,16">
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
        <Button x:Name="BtnClose" Content="Close" MinWidth="84" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="TxtSaved" Foreground="{Good}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
    <ScrollViewer VerticalScrollBarVisibility="Auto">
      <StackPanel Margin="0,0,10,0">
        <TextBlock Text="MKVToolNix (mkvmerge)" Style="{StaticResource Section}" Margin="0,4,0,6"/>
        <TextBlock x:Name="TxtFound" TextWrapping="Wrap" Margin="0,0,0,8"/>
        <DockPanel>
          <Button x:Name="BtnBrowseExe" DockPanel.Dock="Right" Content="Browse..." Style="{StaticResource Small}" Margin="6,0,0,0"/>
          <Button x:Name="BtnClearExe" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Empty the box (use the usual places)"/>
          <Grid>
            <TextBox x:Name="TxtExe"/>
            <TextBlock x:Name="TxtExeHint" Text="Leave empty to use the usual places" Foreground="{Soft}" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          </Grid>
        </DockPanel>
        <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
          <Button x:Name="BtnInstall" Content="Install MKVToolNix with winget" Style="{StaticResource Small}"/>
          <Button x:Name="BtnFindAgain" Content="Look again" Style="{StaticResource Small}"/>
        </StackPanel>

        <TextBlock Text="Languages to keep" Style="{StaticResource Section}"/>
        <TextBlock TextWrapping="Wrap" Foreground="{Soft}" FontSize="12.5" Margin="0,0,0,8" Text="The Quick keep chip keeps audio and subtitles in these languages (tracks with no language set are kept too)."/>
        <WrapPanel x:Name="PanelLangs"/>

        <TextBlock Text="Folders and saving" Style="{StaticResource Section}"/>
        <CheckBox x:Name="ChkRecurse" Content="Look in the folders inside the folder too"/>
        <CheckBox x:Name="ChkSaveAsNew" Content="Save as a new file instead: keep the original and save &quot;name (trimmed).mkv&quot;" Margin="0,10,0,0"/>

        <TextBlock x:Name="TxtRemovedHead" Text="Removed from the list" Style="{StaticResource Section}"/>
        <TextBlock TextWrapping="Wrap" Foreground="{Soft}" FontSize="12.5" Margin="0,0,0,6" Text="Files you took off the list stay off it, even when the folder is read again. The files themselves were never touched. Put back lists them again."/>
        <Border Style="{StaticResource Card}" Background="{Field}" Padding="4" Height="130">
          <Grid>
            <ListBox x:Name="LstRemoved" ScrollViewer.HorizontalScrollBarVisibility="Disabled" SelectionMode="Extended"/>
            <TextBlock x:Name="TxtNoRemoved" Text="None" Foreground="{Soft}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Grid>
        </Border>
        <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
          <Button x:Name="BtnPutBack" Content="Put back" Style="{StaticResource Small}" IsEnabled="False"/>
          <Button x:Name="BtnPutAllBack" Content="Put all back" Style="{StaticResource Small}"/>
        </StackPanel>

        <TextBlock Text="Look" Style="{StaticResource Section}"/>
        <StackPanel Orientation="Horizontal">
          <RadioButton x:Name="RbSystem" Content="Same as Windows" GroupName="Look" Margin="0,0,24,0"/>
          <RadioButton x:Name="RbLight" Content="Light" GroupName="Look" Margin="0,0,24,0"/>
          <RadioButton x:Name="RbDark" Content="Dark" GroupName="Look" Margin="0"/>
        </StackPanel>
        <TextBlock Text="Used from the next start." Foreground="{Soft}" FontSize="12.5" Margin="0,6,0,0"/>

        <TextBlock Text="Log" Style="{StaticResource Section}"/>
        <DockPanel>
          <Button x:Name="BtnLog" DockPanel.Dock="Right" Content="Open log" Style="{StaticResource Small}" Margin="0"/>
          <TextBlock x:Name="TxtLog" TextWrapping="Wrap" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </DockPanel>
      </StackPanel>
    </ScrollViewer>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $script:Window
    $w.Title = "Settings - $script:AppName"
    $f = @{}
    foreach ($n in 'TxtFound', 'TxtExe', 'TxtExeHint', 'BtnBrowseExe', 'BtnClearExe', 'BtnInstall', 'BtnFindAgain', 'PanelLangs', 'ChkRecurse', 'ChkSaveAsNew',
                   'RbSystem', 'RbLight', 'RbDark', 'BtnLog', 'TxtLog', 'BtnSave', 'BtnClose', 'TxtSaved',
                   'TxtRemovedHead', 'LstRemoved', 'TxtNoRemoved', 'BtnPutBack', 'BtnPutAllBack') { $f[$n] = $w.FindName($n) }
    $fillRemoved = {
        $f.LstRemoved.Items.Clear()
        foreach ($r in @($script:Settings.Removed)) {
            $tb = New-Object Windows.Controls.TextBlock
            $tb.Text = [IO.Path]::GetFileName($r) + "   ($([IO.Path]::GetDirectoryName($r)))"; $tb.ToolTip = $r; $tb.Tag = $r; $tb.TextTrimming = 'CharacterEllipsis'
            [void]$f.LstRemoved.Items.Add($tb)
        }
        $count = $f.LstRemoved.Items.Count
        $f.TxtRemovedHead.Text = "Removed from the list ($count)"
        $f.TxtNoRemoved.Visibility = $(if ($count) { 'Collapsed' } else { 'Visible' })
        $f.BtnPutAllBack.IsEnabled = $count -gt 0; $f.BtnPutBack.IsEnabled = $false
    }
    & $fillRemoved
    $f.LstRemoved.Add_SelectionChanged({ $f.BtnPutBack.IsEnabled = $f.LstRemoved.SelectedItems.Count -gt 0 })
    $f.BtnPutBack.Add_Click({ Invoke-Safely { Restore-ListedFile ([string[]]@($f.LstRemoved.SelectedItems | ForEach-Object { [string]$_.Tag })) }; & $fillRemoved })
    $f.BtnPutAllBack.Add_Click({ Invoke-Safely { Restore-ListedFile ([string[]]@($script:Settings.Removed)) }; & $fillRemoved })
    $script:SettingsForm = $f
    $f.TxtExe.Text = [string]$script:Settings.Mkvmerge
    $f.TxtExeHint.Visibility = $(if ($f.TxtExe.Text) { 'Collapsed' } else { 'Visible' })
    $f.TxtExe.Add_TextChanged({ $f.TxtExeHint.Visibility = $(if ($f.TxtExe.Text) { 'Collapsed' } else { 'Visible' }) })
    $f.TxtExe.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $s.Text) { $s.Clear(); $e.Handled = $true } })
    $showFound = {
        $exe = Find-Mkvmerge -SettingPath $f.TxtExe.Text
        if ($exe) { $f.TxtFound.Text = "Found: mkvmerge $(Get-MkvmergeVersion $exe)`n$exe"; $f.TxtFound.Foreground = Get-Brush 'Good' }
        else { $f.TxtFound.Text = 'Not found. Install MKVToolNix (free), or pick mkvmerge.exe with Browse...'; $f.TxtFound.Foreground = Get-Brush 'Warn' }
    }
    & $showFound
    $f.BtnClearExe.Add_Click({ $f.TxtExe.Clear(); & $showFound })
    $f.BtnFindAgain.Add_Click({ & $showFound })
    $f.BtnBrowseExe.Add_Click({
            $dlg = New-Object Microsoft.Win32.OpenFileDialog
            $dlg.Title = 'Pick mkvmerge.exe'; $dlg.Filter = 'mkvmerge|mkvmerge.exe|Programs (*.exe)|*.exe'
            if ($f.TxtExe.Text -and (Test-Path -LiteralPath $f.TxtExe.Text)) { $dlg.InitialDirectory = Split-Path -Parent $f.TxtExe.Text }
            if ($dlg.ShowDialog($w)) { $f.TxtExe.Text = $dlg.FileName; & $showFound }
        })
    $f.BtnInstall.Add_Click({ Install-MkvToolNix -Owner $w })
    foreach ($code in $script:Languages.Keys) {
        $cb = New-Object Windows.Controls.CheckBox
        $cb.Content = $script:Languages[$code]; $cb.Tag = $code; $cb.Width = 140; $cb.Margin = '0,4,0,4'
        $cb.Style = $null; $cb.Style = $w.FindResource([Windows.Controls.CheckBox])
        $cb.IsChecked = @($script:Settings.KeepLanguages) -contains $code
        [void]$f.PanelLangs.Children.Add($cb)
    }
    $f.ChkRecurse.IsChecked = [bool]$script:Settings.Recurse
    $f.ChkSaveAsNew.IsChecked = [bool]$script:Settings.SaveAsNew
    switch ($script:Settings.Look) { 'Light' { $f.RbLight.IsChecked = $true } 'Dark' { $f.RbDark.IsChecked = $true } default { $f.RbSystem.IsChecked = $true } }
    $f.TxtLog.Text = "Every trim, with what was kept and removed: $script:LogPath"
    $f.BtnLog.Add_Click({ if (Test-Path -LiteralPath $script:LogPath) { Start-Process notepad.exe -ArgumentList "`"$script:LogPath`"" } else { $f.TxtSaved.Text = 'Nothing in the log yet.' } })
    $f.BtnSave.Add_Click({
            $langs = @($f.PanelLangs.Children | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
            if (-not $langs.Count) { $f.TxtSaved.Foreground = Get-Brush 'Warn'; $f.TxtSaved.Text = 'Tick at least one language to keep.'; return }
            $oldRecurse = $script:Settings.Recurse
            $script:Settings.Mkvmerge = $f.TxtExe.Text.Trim().Trim('"')
            $script:Settings.KeepLanguages = $langs
            $script:Settings.Recurse = [bool]$f.ChkRecurse.IsChecked
            $script:Settings.SaveAsNew = [bool]$f.ChkSaveAsNew.IsChecked
            $script:Settings.Look = if ($f.RbLight.IsChecked) { 'Light' } elseif ($f.RbDark.IsChecked) { 'Dark' } else { 'System' }
            Save-AppSetting
            Update-ToolState
            Update-Chips
            Update-QuickKeepAll
            if ($oldRecurse -ne $script:Settings.Recurse -and $script:Settings.Folder) { Open-MkvFolder $script:Settings.Folder }
            $f.TxtSaved.Foreground = Get-Brush 'Good'
            $f.TxtSaved.Text = 'Saved. A new look is used from the next start.'
            & $showFound
        })
    $f.BtnClose.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    $script:SettingsForm = $null
}
#endregion SETTINGS

#region SCREEN
# ---------------------------------------------------------------------------
#  Main window: folder and buttons on top, search and Quick keep chips,
#  the MKV files on the left, the chosen file's tracks on the right.
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1500" Height="900" MinWidth="1120" MinHeight="640" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="TrackRow" TargetType="ListBoxItem" BasedOn="{StaticResource {x:Type ListBoxItem}}">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="8,9"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Band}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="DefaultButton" TargetType="Button" BasedOn="{StaticResource Small}">
      <Setter Property="Margin" Value="0"/><Setter Property="MinWidth" Value="104"/>
      <Style.Triggers>
        <DataTrigger Binding="{Binding IsDefault}" Value="True">
          <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
        </DataTrigger>
        <DataTrigger Binding="{Binding CanBeDefault}" Value="False"><Setter Property="Visibility" Value="Hidden"/></DataTrigger>
      </Style.Triggers>
    </Style>
  </Window.Resources>
  <DockPanel>
    <!-- Top: name, folder, Folder... Add files... Settings Help About -->
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Left" Orientation="Horizontal" Margin="0,0,20,0">
          <Image x:Name="ImgLogo" Width="38" Height="38" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="MKV Track Trimmer" FontSize="19" FontWeight="SemiBold"/>
            <TextBlock Text="Unwanted audio and subtitles out, no re-encoding" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnFolder" Style="{StaticResource Accent}" ToolTip="Pick a folder of MKV files">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8B7;" Style="{StaticResource IconText}"/><TextBlock Text="Folder..."/></StackPanel>
          </Button>
          <Button x:Name="BtnAddFiles" ToolTip="Pick single MKV files to add to the list">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" Style="{StaticResource IconText}"/><TextBlock Text="Add files..."/></StackPanel>
          </Button>
          <Button x:Name="BtnSettings">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE713;" Style="{StaticResource IconText}"/><TextBlock Text="Settings"/></StackPanel>
          </Button>
          <Button x:Name="BtnHelp" Content="Help" ToolTip="F1"/>
          <Button x:Name="BtnAbout" Content="About" Margin="0"/>
        </StackPanel>
        <DockPanel VerticalAlignment="Center" Margin="0,0,16,0">
          <Button x:Name="BtnClearFolder" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Empty the box and the list"/>
          <Grid>
            <TextBox x:Name="TxtFolder" ToolTip="Type or paste a folder and press Enter"/>
            <TextBlock x:Name="TxtFolderHint" Text="No folder chosen: click Folder... or type one here and press Enter" Foreground="{Soft}" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          </Grid>
        </DockPanel>
      </DockPanel>
    </Border>

    <!-- Bottom: progress, messages, Trim buttons -->
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnTrimOne" IsEnabled="False" ToolTip="Trim the file shown on the right">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8C6;" Style="{StaticResource IconText}"/><TextBlock Text="Trim this file"/></StackPanel>
          </Button>
          <Button x:Name="BtnTrimAll" Style="{StaticResource Accent}" Margin="0" IsEnabled="False" ToolTip="Trim every ticked file in the list">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8C6;" Style="{StaticResource IconText}"/><TextBlock x:Name="TxtTrimAll" Text="Trim all ticked"/></StackPanel>
          </Button>
        </StackPanel>
        <StackPanel x:Name="PanelBusy" DockPanel.Dock="Left" Orientation="Horizontal" VerticalAlignment="Center" Visibility="Collapsed" Margin="0,0,14,0">
          <ProgressBar x:Name="BarBusy" Width="220" VerticalAlignment="Center" Margin="0,0,10,0"/>
          <TextBlock x:Name="TxtPercent" Width="44" VerticalAlignment="Center" Foreground="{Soft}"/>
          <Button x:Name="BtnCancel" Content="Cancel" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>

    <Grid Margin="16,12,16,14">
      <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <!-- Search and Quick keep -->
      <DockPanel Margin="0,0,0,12">
        <DockPanel DockPanel.Dock="Left" Width="420" VerticalAlignment="Center" Margin="0,0,20,0">
          <Button x:Name="BtnClearSearch" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" IsEnabled="False" ToolTip="Empty the search box (Esc)"/>
          <Grid>
            <TextBox x:Name="TxtSearch"/>
            <TextBlock x:Name="TxtSearchHint" Text="Search file names and folders" Foreground="{Soft}" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          </Grid>
        </DockPanel>
        <WrapPanel VerticalAlignment="Center">
          <TextBlock Text="Quick keep:" FontWeight="SemiBold" VerticalAlignment="Center" Margin="0,0,10,0"/>
          <CheckBox x:Name="ChipLang" Style="{StaticResource Chip}" Content="English only" ToolTip="Keep audio and subtitles in your languages (Settings) and those with no language set"/>
          <CheckBox x:Name="ChipOriginal" Style="{StaticResource Chip}" Content="+ Original language" ToolTip="Also keep the film's own audio language"/>
          <CheckBox x:Name="ChipCommentary" Style="{StaticResource Chip}" Content="Drop commentary" ToolTip="Take out commentary tracks"/>
        </WrapPanel>
      </DockPanel>

      <!-- MKVToolNix missing -->
      <Border Grid.Row="1" x:Name="PanelMissing" Background="{Card}" BorderBrush="{Warn}" BorderThickness="1" CornerRadius="8" Padding="14,10" Margin="0,0,0,12" Visibility="Collapsed">
        <DockPanel>
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
            <Button x:Name="BtnInstall" Style="{StaticResource Accent}" Content="Install MKVToolNix"/>
            <Button x:Name="BtnMissingSettings" Content="Settings" Margin="0"/>
          </StackPanel>
          <TextBlock TextWrapping="Wrap" VerticalAlignment="Center" Margin="0,0,12,0" Text="MKVToolNix (free) isn't installed, or wasn't found. It's needed to read and trim MKV files: Install opens winget (Windows' own installer) to get it, or point at mkvmerge.exe in Settings."/>
        </DockPanel>
      </Border>

      <Grid Grid.Row="2">
        <Grid.ColumnDefinitions><ColumnDefinition Width="460"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <!-- The MKV files -->
        <Border Style="{StaticResource Card}" ClipToBounds="True">
          <DockPanel>
            <Border DockPanel.Dock="Top" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="14,10">
              <StackPanel>
                <TextBlock Text="MKV files" FontWeight="SemiBold"/>
                <TextBlock x:Name="TxtCounts" Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis"/>
                <DockPanel Margin="0,8,0,0">
                  <Button x:Name="BtnRemoveFile" DockPanel.Dock="Right" Style="{StaticResource Small}" Margin="0" IsEnabled="False" ToolTip="Take the chosen files off the list (Delete). The files themselves aren't touched; Settings can put them back.">
                    <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE711;" Style="{StaticResource IconText}" Margin="0,1,6,0"/><TextBlock Text="Remove from list"/></StackPanel>
                  </Button>
                  <StackPanel Orientation="Horizontal">
                    <Button x:Name="BtnTickAll" Content="Tick all" Style="{StaticResource Small}"/>
                    <Button x:Name="BtnTickNone" Content="Untick all" Style="{StaticResource Small}"/>
                  </StackPanel>
                </DockPanel>
              </StackPanel>
            </Border>
            <Grid>
              <ListBox x:Name="LstFiles" ScrollViewer.HorizontalScrollBarVisibility="Disabled" Margin="6" VirtualizingPanel.IsVirtualizing="True" SelectionMode="Extended">
                <ListBox.ContextMenu>
                  <ContextMenu x:Name="MnuFile">
                    <MenuItem x:Name="MnuRemoveFile" Header="Remove from list (the file isn't touched)"/>
                    <MenuItem x:Name="MnuRemoveTicked" Header="Remove all ticked from list"/>
                    <Separator/>
                    <MenuItem x:Name="MnuOpenFolder" Header="Open its folder"/>
                  </ContextMenu>
                </ListBox.ContextMenu>
                <ListBox.ItemTemplate><DataTemplate>
                  <DockPanel>
                    <CheckBox DockPanel.Dock="Left" IsChecked="{Binding Ticked, Mode=TwoWay}" IsEnabled="{Binding Ready}" VerticalAlignment="Center" Margin="0,0,12,0" ToolTip="Tick to include it in Trim all ticked"/>
                    <TextBlock DockPanel.Dock="Right" Text="{Binding SavedText}" Foreground="{Binding SavedColour}" FontSize="12.5" FontWeight="SemiBold" VerticalAlignment="Center" Margin="10,0,0,0"/>
                    <StackPanel>
                      <TextBlock Text="{Binding Name}" TextTrimming="CharacterEllipsis" ToolTip="{Binding Path}"/>
                      <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis" Margin="0,2,0,0"/>
                    </StackPanel>
                  </DockPanel>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
              <TextBlock x:Name="TxtNoFiles" VerticalAlignment="Center" HorizontalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap" MaxWidth="360" Foreground="{Soft}"
                         Text="No MKV files yet. Click Folder... to pick a folder of films or episodes, or Add files... for single files."/>
            </Grid>
          </DockPanel>
        </Border>

        <!-- The chosen file's tracks -->
        <Border Grid.Column="2" Style="{StaticResource Card}" Padding="18,14">
          <Grid>
            <TextBlock x:Name="TxtNoTracks" Text="Pick a file on the left to see its tracks." TextWrapping="Wrap" Foreground="{Soft}" VerticalAlignment="Center" HorizontalAlignment="Center"/>
            <DockPanel x:Name="PanelTracks" Visibility="Collapsed">
              <StackPanel DockPanel.Dock="Top">
                <TextBlock x:Name="TxtFileName" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap"/>
                <TextBlock x:Name="TxtFileLine" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,3,0,0"/>
              </StackPanel>
              <Border DockPanel.Dock="Bottom" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,12,0,0" Margin="0,10,0,0">
                <DockPanel>
                  <Button x:Name="BtnQuickKeep" DockPanel.Dock="Right" Content="Use quick keep" Style="{StaticResource Small}" Margin="0" Visibility="Collapsed" ToolTip="Put this file's ticks back on the Quick keep chips"/>
                  <TextBlock x:Name="TxtPlan" FontWeight="SemiBold" TextWrapping="Wrap" VerticalAlignment="Center"/>
                </DockPanel>
              </Border>
              <Grid DockPanel.Dock="Top" Margin="8,16,8,6" TextElement.Foreground="{Soft}" TextElement.FontSize="12.5">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="40"/><ColumnDefinition Width="74"/><ColumnDefinition Width="110"/><ColumnDefinition Width="170"/>
                  <ColumnDefinition Width="*"/><ColumnDefinition Width="110"/><ColumnDefinition Width="112"/>
                </Grid.ColumnDefinitions>
                <TextBlock Text="Keep"/><TextBlock Grid.Column="1" Text="Type"/><TextBlock Grid.Column="2" Text="Language"/><TextBlock Grid.Column="3" Text="Codec"/>
                <TextBlock Grid.Column="4" Text="Name and tags"/><TextBlock Grid.Column="5" Text="Size"/><TextBlock Grid.Column="6" Text="Default"/>
              </Grid>
              <ListBox x:Name="LstTracks" ItemContainerStyle="{StaticResource TrackRow}" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <ListBox.ItemTemplate><DataTemplate>
                  <Grid x:Name="Row">
                    <Grid.ColumnDefinitions>
                      <ColumnDefinition Width="40"/><ColumnDefinition Width="74"/><ColumnDefinition Width="110"/><ColumnDefinition Width="170"/>
                      <ColumnDefinition Width="*"/><ColumnDefinition Width="110"/><ColumnDefinition Width="112"/>
                    </Grid.ColumnDefinitions>
                    <CheckBox IsChecked="{Binding Keep, Mode=TwoWay}" IsEnabled="{Binding CanUntick}" VerticalAlignment="Center" ToolTip="Ticked: kept. Unticked: removed."/>
                    <Border Grid.Column="1" Style="{StaticResource Pill}" Background="{Binding KindColour}"><TextBlock Style="{StaticResource PillText}" Text="{Binding KindText}"/></Border>
                    <TextBlock x:Name="TLang" Grid.Column="2" Text="{Binding LangText}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="TCodec" Grid.Column="3" Text="{Binding CodecText}" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" ToolTip="{Binding CodecId}"/>
                    <WrapPanel Grid.Column="4" VerticalAlignment="Center">
                      <Border x:Name="Remove" Style="{StaticResource Pill}" Background="{Bad}" Margin="0,0,8,0" Visibility="Collapsed"><TextBlock Style="{StaticResource PillText}" Text="remove"/></Border>
                      <TextBlock x:Name="TName" Text="{Binding Name}" VerticalAlignment="Center" Margin="0,0,8,0" TextTrimming="CharacterEllipsis"/>
                      <Border Style="{StaticResource Pill}" Background="#8A5A12" Margin="0,0,6,0" Visibility="{Binding Forced, Converter={StaticResource B2V}}"><TextBlock Style="{StaticResource PillText}" Text="Forced"/></Border>
                      <Border Style="{StaticResource Pill}" Background="#6A4C8C" Margin="0,0,6,0" Visibility="{Binding Commentary, Converter={StaticResource B2V}}"><TextBlock Style="{StaticResource PillText}" Text="Commentary"/></Border>
                      <Border Style="{StaticResource Pill}" Background="#2F6F8F" Margin="0,0,6,0" Visibility="{Binding Original, Converter={StaticResource B2V}}"><TextBlock Style="{StaticResource PillText}" Text="Original"/></Border>
                    </WrapPanel>
                    <TextBlock x:Name="TSize" Grid.Column="5" Text="{Binding SizeText}" Foreground="{Soft}" VerticalAlignment="Center" FontSize="12.5"/>
                    <Button Grid.Column="6" Style="{StaticResource DefaultButton}" Content="{Binding DefaultText}" ToolTip="The track players start with"/>
                  </Grid>
                  <DataTemplate.Triggers>
                    <DataTrigger Binding="{Binding Keep}" Value="False">
                      <Setter TargetName="Remove" Property="Visibility" Value="Visible"/>
                      <Setter TargetName="TLang" Property="Opacity" Value="0.55"/><Setter TargetName="TCodec" Property="Opacity" Value="0.55"/>
                      <Setter TargetName="TName" Property="Opacity" Value="0.55"/><Setter TargetName="TSize" Property="Opacity" Value="0.55"/>
                      <Setter TargetName="TName" Property="TextDecorations" Value="Strikethrough"/>
                    </DataTrigger>
                  </DataTemplate.Triggers>
                </DataTemplate></ListBox.ItemTemplate>
              </ListBox>
            </DockPanel>
          </Grid>
        </Border>
      </Grid>
    </Grid>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
    $script:UI.TxtStatus.ToolTip = $Text
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        Set-Status "Something went wrong: $($_.Exception.Message)" 'Bad'
    }
}

function Get-SelectedFile { return [MkvTrim.MkvFile]$script:UI.LstFiles.SelectedItem }
function Test-Busy { return [bool]($script:Job -or $script:TrimQueue.Count) }

function Update-ToolState {
    <# Finds mkvmerge again and shows the Install note when it's missing. #>
    $script:Exe = Find-Mkvmerge
    $script:UI.PanelMissing.Visibility = $(if ($script:Exe) { 'Collapsed' } else { 'Visible' })
    Update-Buttons
}

function Update-Chips {
    $script:ChipsLoading = $true
    $script:UI.ChipLang.Content = Get-LanguageRuleName
    $script:UI.ChipLang.IsChecked = [bool]$script:Settings.RuleLanguage
    $script:UI.ChipOriginal.IsChecked = [bool]$script:Settings.RuleOriginal
    $script:UI.ChipCommentary.IsChecked = [bool]$script:Settings.RuleCommentary
    $script:ChipsLoading = $false
}

function Update-QuickKeepAll {
    <# The chips changed: every file not picked by hand gets the new ticks. #>
    foreach ($f in $script:Files) {
        if ($f.Ready -and -not $f.HandPicked) { Set-QuickKeep $f; Update-FileInfo $f; Set-AutoTick $f }
    }
    Update-Counts; Show-FileTracks
}

function Set-AutoTick([MkvTrim.MkvFile]$File) {
    <# Files with something to remove are ticked; files with nothing to remove are not. #>
    $File.Ticked = $File.Ready -and (Get-TrimPlan $File).Needed
}

function Update-Counts {
    $all = @($script:Files)
    $ready = @($all | Where-Object { $_.Ready })
    $ticked = @($ready | Where-Object { $_.Ticked })
    $saved = 0.0
    foreach ($f in $ticked) { $saved += (Get-TrimPlan $f).Saved }
    $txt = Get-Plural $all.Count 'file' 'files'
    $reading = $all.Count - $ready.Count - @($all | Where-Object { $_.Error }).Count
    if ($reading -gt 0) { $txt += " $script:Dot reading $reading" }
    if ($ticked.Count) { $txt += " $script:Dot $($ticked.Count) ticked $script:Dot saves about $(Format-Size $saved)" }
    $script:UI.TxtCounts.Text = $txt
    $script:UI.TxtNoFiles.Visibility = $(if ($all.Count) { 'Collapsed' } else { 'Visible' })
    $script:UI.TxtTrimAll.Text = $(if ($ticked.Count) { "Trim all ticked ($($ticked.Count))" } else { 'Trim all ticked' })
    Update-Buttons
}

function Update-Buttons {
    $busy = Test-Busy
    $f = Get-SelectedFile
    $script:UI.BtnTrimOne.IsEnabled = (-not $busy) -and $script:Exe -and $f -and $f.Ready -and (Get-TrimPlan $f).Needed
    $script:UI.BtnRemoveFile.IsEnabled = [bool](@(Get-SelectedFiles) | Where-Object { -not (Test-InTrim $_) })
    $script:UI.BtnTrimAll.IsEnabled = (-not $busy) -and $script:Exe -and [bool](@($script:Files) | Where-Object { $_.Ready -and $_.Ticked })
    foreach ($b in 'BtnFolder', 'BtnAddFiles', 'BtnClearFolder') { $script:UI[$b].IsEnabled = -not $busy }
    $script:UI.PanelBusy.Visibility = $(if ($busy) { 'Visible' } else { 'Collapsed' })
}

function Show-FileTracks {
    <# The right-hand side: the chosen file's tracks and what trimming would do. #>
    $ui = $script:UI
    $f = Get-SelectedFile
    if (-not $f) { $ui.PanelTracks.Visibility = 'Collapsed'; $ui.TxtNoTracks.Visibility = 'Visible'; $ui.TxtNoTracks.Text = 'Pick a file on the left to see its tracks.'; Update-Buttons; return }
    $ui.TxtNoTracks.Visibility = 'Collapsed'; $ui.PanelTracks.Visibility = 'Visible'
    $ui.TxtFileName.Text = $f.Name
    $line = @((Format-Size $f.Size))
    if ($f.Seconds) { $line += Format-Duration $f.Seconds }
    $line += $f.Folder
    $ui.TxtFileLine.Text = $line -join "   $script:Dot   "
    # ReferenceEquals, not -ne: -ne on a list compares each item, so an empty old list never looked different.
    if (-not [object]::ReferenceEquals($ui.LstTracks.ItemsSource, $f.Tracks)) { $ui.LstTracks.ItemsSource = $f.Tracks }
    if ($f.Error) { $ui.TxtPlan.Text = "This file can't be trimmed: $($f.Error)"; $ui.TxtPlan.Foreground = Get-Brush 'Bad'; $ui.BtnQuickKeep.Visibility = 'Collapsed' }
    elseif (-not $f.Ready) { $ui.TxtPlan.Text = 'Reading the tracks...'; $ui.TxtPlan.Foreground = Get-Brush 'Soft'; $ui.BtnQuickKeep.Visibility = 'Collapsed' }
    else {
        $p = Get-TrimPlan $f
        $about = if ($p.Estimated) { 'about ' } else { '' }
        $t = "Keep $($p.Kept.Count) of $($p.Total) tracks."
        if ($p.Removed.Count) { $t += " New size $about$(Format-Size $p.NewSize) (was $(Format-Size $f.Size))." }
        elseif ($p.FlagsChange) { $t += ' Only the default track changes.' }
        else { $t += ' Nothing to remove.' }
        $ui.TxtPlan.Text = $t
        $ui.TxtPlan.Foreground = Get-Brush $(if ($p.Needed) { 'Ink' } else { 'Soft' })
        $ui.BtnQuickKeep.Visibility = $(if ($f.HandPicked) { 'Visible' } else { 'Collapsed' })
    }
    Update-Buttons
}

# ---------------------------------------------------------------------------
#  Opening folders and files, and reading their tracks in the background
# ---------------------------------------------------------------------------
function New-MkvFileItem([string]$Path) {
    $f = New-Object MkvTrim.MkvFile
    $f.Path = $Path; $f.Name = [IO.Path]::GetFileName($Path); $f.Folder = [IO.Path]::GetDirectoryName($Path)
    try { $f.Size = [double](New-Object IO.FileInfo $Path).Length } catch { $f.Size = 0 }  # deliberate: a file that cannot be read shows 0 bytes; reading its tracks reports the real problem
    return $f
}

function Stop-Readers { foreach ($r in $script:Readers) { $r.Cancel = $true }; $script:Readers.Clear() }

function Open-MkvFolder([string]$Folder) {
    <# Lists the folder's MKV files (and the folders inside it) and starts reading their tracks. #>
    $Folder = $Folder.Trim().Trim('"')
    if (-not $Folder) { return }
    if (-not (Test-Path -LiteralPath $Folder -PathType Container)) { Set-Status "There's no folder $Folder (is the drive connected?)" 'Warn'; return }
    Stop-Readers
    $script:Files.Clear()
    $script:PathIndex.Clear()
    $script:UI.TxtFolder.Text = $Folder
    $script:Settings.Folder = $Folder; Save-AppSetting
    $r = New-Object MkvTrim.Reader
    $r.Start([string]$script:Exe, [string[]]@($Folder), $false, [bool]$script:Settings.Recurse)
    [void]$script:Readers.Add($r)
    Set-Status "Looking for MKV files in $Folder..."
    Update-Counts; Show-FileTracks
}

function Add-MkvFile([string[]]$Paths) {
    $new = @($Paths | Where-Object { $_ -and -not $script:PathIndex.ContainsKey($_.ToLower()) })
    if (-not $new.Count) { return }
    $r = New-Object MkvTrim.Reader
    $r.Start([string]$script:Exe, [string[]]$new, $true, $false)
    [void]$script:Readers.Add($r)
}

function Watch-Reader {
    <# Takes what the readers have found and read so far (five times a second). #>
    if (-not $script:Readers.Count) { return }
    $changed = $false
    foreach ($r in @($script:Readers)) {
        $finished = $r.Finished   # read first: a reader that finishes while its results are taken keeps them for the next tick
        foreach ($p in $r.TakeFound()) {
            $k = $p.ToLower()
            if ($script:PathIndex.ContainsKey($k) -or (Test-RemovedFile $p)) { continue }
            $item = New-MkvFileItem $p
            $script:PathIndex[$k] = $item
            $script:Files.Add($item)
            $changed = $true
        }
        foreach ($res in $r.TakeResults()) {
            $p = [string]$res[0]; $json = [string]$res[1]; $err = [string]$res[2]
            if (-not $p) { Write-AppLog "Reader: $err"; continue }
            $item = $script:PathIndex[$p.ToLower()]
            if (-not $item) { continue }
            Set-FileResult $item $json $err
            $changed = $true
        }
        if ($finished) {
            [void]$script:Readers.Remove($r)
            if (-not $script:Readers.Count) {
                $n = @($script:Files).Count
                Set-Status $(if ($n) { "$(Get-Plural $n 'MKV file' 'MKV files') read. Ticked files have something to remove; click one to see its tracks." } else { 'No MKV files there.' })
            }
        }
    }
    if ($changed) {
        Update-Counts
        if (-not $script:UI.LstFiles.SelectedItem -and $script:Files.Count) { $script:UI.LstFiles.SelectedIndex = 0 }
        Show-FileTracks
    }
}

function Set-FileResult([MkvTrim.MkvFile]$Item, [string]$Json, [string]$Err) {
    if ($Err) { $Item.Error = $Err; $Item.Ready = $false }
    elseif (ConvertFrom-MkvJson $Item $Json) { $Item.Ready = $true; Set-QuickKeep $Item }
    else { $Item.Ready = $false }
    Update-FileInfo $Item
    Set-AutoTick $Item
}

function Update-FilterView {
    $q = @($script:UI.TxtSearch.Text.ToLower() -split '\s+' | Where-Object { $_ })
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($script:Files)
    if (-not $q.Count) { $view.Filter = $null; return }
    $script:SearchWords = $q
    $view.Filter = [Predicate[object]] {
        param($o)
        $hay = ($o.Path).ToLower()
        foreach ($w in $script:SearchWords) { if (-not $hay.Contains($w)) { return $false } }
        return $true
    }
}

function Get-SelectedFiles { return @($script:UI.LstFiles.SelectedItems | ForEach-Object { [MkvTrim.MkvFile]$_ }) }

function Test-InTrim([MkvTrim.MkvFile]$File) {
    <# Is this file being trimmed, or waiting its turn? #>
    return [bool](($script:Job -and $script:Job.File -eq $File) -or $script:TrimQueue.Contains($File))
}

function Remove-FileFromList([MkvTrim.MkvFile[]]$List) {
    <# Takes files off the list (remembered in Settings, so they stay off after a restart). The files on disk are never touched. #>
    $go = @($List | Where-Object { $_ -and -not (Test-InTrim $_) })
    $busy = @($List).Count - $go.Count
    if (-not $go.Count) {
        if ($busy) { Set-Status "Files being trimmed (or waiting their turn) stay on the list until they're done." 'Warn' }
        return
    }
    $i = $script:UI.LstFiles.SelectedIndex
    foreach ($f in $go) {
        [void]$script:Files.Remove($f)
        $script:PathIndex.Remove($f.Path.ToLower())
        Write-AppLog "Taken off the list: $($f.Path)"
    }
    Add-RemovedFile ([string[]]@($go | ForEach-Object { $_.Path }))
    $left = $script:UI.LstFiles.Items.Count
    if ($left) { $script:UI.LstFiles.SelectedIndex = [Math]::Min([Math]::Max(0, $i), $left - 1) }
    $what = if ($go.Count -eq 1) { "$($go[0].Name) taken off the list." } else { "$($go.Count) files taken off the list." }
    if ($busy) { $what += " $(Get-Plural $busy 'file' 'files') being trimmed stayed." }
    Set-Status "$what The files themselves aren't touched; Settings can put them back."
    Update-Counts; Show-FileTracks
}

function Restore-ListedFile([string[]]$Paths) {
    <# Put back (from Settings): off the Removed list, and back in the list if they're in the open folder. #>
    Restore-RemovedFile $Paths
    $folder = ([string]$script:Settings.Folder).TrimEnd('\')
    if (-not $folder -or -not $script:Files) { return }
    $back = @($Paths | Where-Object {
            (Test-Path -LiteralPath $_) -and $_.StartsWith($folder + '\', [StringComparison]::OrdinalIgnoreCase) -and
            ($script:Settings.Recurse -or [IO.Path]::GetDirectoryName($_) -ieq $folder) })
    if ($back.Count) { Add-MkvFile ([string[]]$back) }
}

function Get-ShownFile { return @([Windows.Data.CollectionViewSource]::GetDefaultView($script:Files) | ForEach-Object { $_ }) }

# ---------------------------------------------------------------------------
#  Ticking tracks by hand
# ---------------------------------------------------------------------------
function Set-TrackKeep([MkvTrim.Track]$Track) {
    <# A track's tick changed (the binding has already changed Keep). #>
    $f = Get-SelectedFile
    if (-not $f) { return }
    if (-not $Track.Keep -and $Track.Kind -eq 'audio' -and -not ($f.Tracks | Where-Object { $_.Kind -eq 'audio' -and $_.Keep })) {
        $Track.Keep = $true
        [void](Show-AppMessage 'At least one audio track has to be kept, or the film would have no sound. Tick another audio track first, then untick this one.')
        return
    }
    $f.HandPicked = $true
    Set-DefaultChoice $f
    Update-FileInfo $f; Set-AutoTick $f; Update-Counts; Show-FileTracks
}

function Set-TrackDefault([MkvTrim.Track]$Track) {
    $f = Get-SelectedFile
    if (-not $f -or -not $Track.CanBeDefault) { return }
    if ($Track.IsDefault) {
        if ($Track.Kind -eq 'subtitles') { $Track.IsDefault = $false } else { return }   # no default subtitles is fine; audio always has one
    } else {
        foreach ($t in $f.Tracks) { if ($t.Kind -eq $Track.Kind) { $t.IsDefault = ($t -eq $Track) } }
    }
    $f.HandPicked = $true
    Update-FileInfo $f; Set-AutoTick $f; Update-Counts; Show-FileTracks
}

# ---------------------------------------------------------------------------
#  Trimming, one file after another, watched by the timer
# ---------------------------------------------------------------------------
function Start-Trim([MkvTrim.MkvFile[]]$List) {
    $todo = @($List | Where-Object { $_.Ready -and (Get-TrimPlan $_).Needed })
    if (-not $todo.Count) { Set-Status 'Nothing to remove in the ticked files.'; return }
    if (-not $script:Exe) { Set-Status 'MKVToolNix is needed: click Install MKVToolNix.' 'Warn'; return }
    $where = if ($script:Settings.SaveAsNew) { 'Each trimmed copy is saved as "name (trimmed).mkv" and the originals are kept.' } else { 'Each original goes to the Recycle Bin once its trimmed copy has been checked.' }
    $what = if ($todo.Count -eq 1) { "Trim $($todo[0].Name)?" } else { "Trim $($todo.Count) files?" }
    if (-not (Show-AppMessage "$what The unticked tracks are taken out; nothing is re-encoded. $where" -YesText 'Trim' -NoText 'Cancel')) { return }
    $script:TrimQueue.Clear()
    foreach ($f in $todo) { [void]$script:TrimQueue.Add($f) }
    $script:TrimTotal = $todo.Count; $script:TrimDone = 0; $script:TrimFailed = 0; $script:TrimSaved = 0.0; $script:TrimStop = $false
    Start-NextTrim
}

function Start-NextTrim {
    while ($script:TrimQueue.Count -and -not $script:TrimStop) {
        $f = $script:TrimQueue[0]; $script:TrimQueue.RemoveAt(0)
        $f.Info = 'Trimming...'
        $job = Start-TrimFile -File $f -Exe $script:Exe
        if ($job -is [string]) {
            if ($job -ne 'skip') { $f.SavedText = 'not trimmed'; $f.SavedColour = $script:Palette.Bad; $f.Info = $job; $script:TrimFailed++; Write-AppLog "Not trimmed: $($f.Path): $job" }
            else { Update-FileInfo $f }
            $script:TrimDone++
            continue
        }
        $script:Job = $job
        $script:UI.LstFiles.SelectedItem = $f; $script:UI.LstFiles.ScrollIntoView($f)
        Set-Status "Trimming $($f.Name) ($($script:TrimDone + 1) of $script:TrimTotal)..."
        Update-Buttons
        return
    }
    # All done.
    $script:Job = $null
    $script:TrimQueue.Clear()
    $ok = $script:TrimTotal - $script:TrimFailed
    $msg = if ($script:TrimStop) { 'Stopped.' } else { 'Done.' }
    if ($ok -gt 0 -and -not $script:TrimStop) { $msg += " $(Get-Plural $ok 'file' 'files') trimmed, $(Format-Size $script:TrimSaved) saved." }
    if ($script:TrimFailed) { $msg += " $(Get-Plural $script:TrimFailed 'file was' 'files were') not trimmed (see the list)." }
    Set-Status $msg $(if ($script:TrimFailed) { 'Warn' } else { 'Good' })
    $script:UI.BarBusy.Value = 0
    Update-Counts; Show-FileTracks
}

function Watch-Trim {
    $j = $script:Job
    if (-not $j) { return }
    $pct = [Math]::Min(100, [Math]::Max(0, $j.Runner.Percent))
    $script:UI.BarBusy.Value = (($script:TrimDone + $pct / 100) / [Math]::Max(1, $script:TrimTotal)) * 100
    $script:UI.TxtPercent.Text = '{0:N0}%' -f $pct
    if (-not $j.Runner.Finished) { return }
    $f = $j.File
    $old = [double]$f.Size
    $res = Complete-TrimFile $j
    $script:TrimDone++
    if ($res.Ok) {
        if ($res.Path -eq $f.Path) {
            # Read the new file again: its tracks and size are the trimmed ones now.
            $f.Size = [double](Get-Item -LiteralPath $f.Path).Length
            $script:TrimSaved += $old - $f.Size
            Set-FileResult $f ([MkvTrim.Mkv]::Identify($script:Exe, $f.Path, 180000)) ''
        } else {
            $script:TrimSaved += $old - [double](Get-Item -LiteralPath $res.Path).Length
            $f.Ticked = $false
            Update-FileInfo $f
        }
        $f.Info = $res.Text
        $f.SavedText = 'trimmed'; $f.SavedColour = $script:Palette.Good
        $f.Ticked = $false
    } else {
        if ($j.Runner.Cancelled) { $script:TrimStop = $true }
        else { $script:TrimFailed++ }
        Update-FileInfo $f
        $f.Info = $res.Text; $f.SavedText = $(if ($j.Runner.Cancelled) { 'cancelled' } else { 'not trimmed' }); $f.SavedColour = $script:Palette.Bad
    }
    $script:Job = $null
    if ($script:TestOnTrimmed) { & $script:TestOnTrimmed $res }
    Start-NextTrim
}
#endregion SCREEN

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $ui = @{}
    foreach ($n in 'ImgLogo', 'TxtFolder', 'TxtFolderHint', 'BtnClearFolder', 'BtnFolder', 'BtnAddFiles', 'BtnSettings', 'BtnHelp', 'BtnAbout',
                   'TxtSearch', 'TxtSearchHint', 'BtnClearSearch', 'ChipLang', 'ChipOriginal', 'ChipCommentary', 'PanelMissing', 'BtnInstall', 'BtnMissingSettings',
                   'TxtCounts', 'BtnTickAll', 'BtnTickNone', 'BtnRemoveFile', 'MnuFile', 'MnuRemoveFile', 'MnuRemoveTicked', 'MnuOpenFolder', 'LstFiles', 'TxtNoFiles', 'TxtNoTracks', 'PanelTracks', 'TxtFileName', 'TxtFileLine',
                   'LstTracks', 'TxtPlan', 'BtnQuickKeep', 'PanelBusy', 'BarBusy', 'TxtPercent', 'BtnCancel', 'TxtStatus', 'BtnTrimOne', 'BtnTrimAll', 'TxtTrimAll') {
        $ui[$n] = $window.FindName($n)
        if (-not $ui[$n]) { throw "The window has no $n." }
    }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'MKV-Track-Trimmer.png'
    $script:Files = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
    $script:PathIndex = @{}
    $script:Readers = New-Object System.Collections.ArrayList
    $script:TrimQueue = New-Object System.Collections.ArrayList
    $script:Job = $null
    $ui.LstFiles.ItemsSource = $script:Files
    Update-Chips

    # Where the window was last (kept on screen).
    if ($script:Settings.Window -match '^(-?\d+),(-?\d+),(\d+),(\d+),([01])$') {
        $l = [double]$Matches[1]; $t = [double]$Matches[2]; $wd = [double]$Matches[3]; $ht = [double]$Matches[4]
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        $vw = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        if ($wd -ge $window.MinWidth -and $ht -ge $window.MinHeight -and $l + 100 -lt $vl + $vw -and $t + 50 -lt $vt + $vh -and $l + $wd -gt $vl + 100 -and $t -ge $vt - 10) {
            $window.WindowStartupLocation = 'Manual'
            $window.Left = $l; $window.Top = $t; $window.Width = [Math]::Min($wd, $vw); $window.Height = [Math]::Min($ht, $vh)
            if ($Matches[5] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }

    # Folder box.
    $ui.TxtFolder.Add_TextChanged({ $ui.TxtFolderHint.Visibility = $(if ($ui.TxtFolder.Text) { 'Collapsed' } else { 'Visible' }) })
    $ui.TxtFolder.Add_PreviewKeyDown({
            param($s, $e)
            if ($e.Key -eq 'Return') { $e.Handled = $true; Invoke-Safely { if (-not (Test-Busy)) { Open-MkvFolder $ui.TxtFolder.Text } } }
            elseif ($e.Key -eq 'Escape' -and $s.Text) { $s.Clear(); $e.Handled = $true }
        })
    $ui.BtnClearFolder.Add_Click({
            Invoke-Safely {
                Stop-Readers; $script:Files.Clear(); $script:PathIndex.Clear()
                $ui.TxtFolder.Clear(); $script:Settings.Folder = ''; Save-AppSetting
                Update-Counts; Show-FileTracks; Set-Status 'Pick a folder of MKV files to begin.'
            }
        })
    $ui.BtnFolder.Add_Click({
            Invoke-Safely {
                $dlg = New-Object HomeTools.FolderDialog
                $dlg.Description = 'Pick a folder of MKV files'
                if ($script:Settings.Folder) { $dlg.SelectedPath = $script:Settings.Folder }
                if ($dlg.ShowDialog($window) -eq 'OK') { Open-MkvFolder $dlg.SelectedPath }
            }
        })
    $ui.BtnAddFiles.Add_Click({
            Invoke-Safely {
                $dlg = New-Object Microsoft.Win32.OpenFileDialog
                $dlg.Title = 'Pick MKV files'; $dlg.Filter = 'MKV files (*.mkv)|*.mkv'; $dlg.Multiselect = $true
                if ($script:Settings.Folder -and (Test-Path -LiteralPath $script:Settings.Folder)) { $dlg.InitialDirectory = $script:Settings.Folder }
                if ($dlg.ShowDialog($window)) {
                    if (-not $script:Settings.Folder -and -not $script:Files.Count) { $ui.TxtFolder.Text = [IO.Path]::GetDirectoryName($dlg.FileNames[0]) }
                    Restore-RemovedFile ([string[]]$dlg.FileNames)   # picked by hand: back on the list
                    Add-MkvFile $dlg.FileNames
                }
            }
        })
    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnMissingSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnInstall.Add_Click({ Invoke-Safely { Install-MkvToolNix } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    # Search.
    $ui.TxtSearch.Add_TextChanged({
            $has = [bool]$ui.TxtSearch.Text
            $ui.TxtSearchHint.Visibility = $(if ($has) { 'Collapsed' } else { 'Visible' })
            $ui.BtnClearSearch.IsEnabled = $has
            Invoke-Safely { Update-FilterView }
        })
    $ui.TxtSearch.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $s.Text) { $s.Clear(); $e.Handled = $true } })
    $ui.BtnClearSearch.Add_Click({ $ui.TxtSearch.Clear(); [void]$ui.TxtSearch.Focus() })

    # Quick keep chips.
    foreach ($chip in $ui.ChipLang, $ui.ChipOriginal, $ui.ChipCommentary) {
        $chip.Add_Click({
                if ($script:ChipsLoading) { return }
                $script:Settings.RuleLanguage = [bool]$ui.ChipLang.IsChecked
                $script:Settings.RuleOriginal = [bool]$ui.ChipOriginal.IsChecked
                $script:Settings.RuleCommentary = [bool]$ui.ChipCommentary.IsChecked
                Save-AppSetting
                Invoke-Safely { Update-QuickKeepAll }
            })
    }

    # The files.
    $ui.LstFiles.Add_SelectionChanged({ Invoke-Safely { Show-FileTracks } })
    $ui.LstFiles.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] { Invoke-Safely { Update-Counts } })
    $ui.BtnTickAll.Add_Click({ foreach ($f in Get-ShownFile) { if ($f.Ready) { $f.Ticked = $true } }; Update-Counts })
    $ui.BtnTickNone.Add_Click({ foreach ($f in Get-ShownFile) { $f.Ticked = $false }; Update-Counts })
    $ui.BtnRemoveFile.Add_Click({ Invoke-Safely { Remove-FileFromList (Get-SelectedFiles) } })
    $ui.MnuRemoveFile.Add_Click({ Invoke-Safely { Remove-FileFromList (Get-SelectedFiles) } })
    $ui.MnuRemoveTicked.Add_Click({ Invoke-Safely { Remove-FileFromList ([MkvTrim.MkvFile[]]@(Get-ShownFile | Where-Object { $_.Ticked })) } })
    $ui.MnuOpenFolder.Add_Click({ Invoke-Safely { $f = Get-SelectedFile; if ($f -and (Test-Path -LiteralPath $f.Path)) { Start-Process explorer.exe -ArgumentList "/select,`"$($f.Path)`"" } } })
    $ui.LstFiles.Add_ContextMenuOpening({
            param($s, $e)
            $sel = @(Get-SelectedFiles)
            $ticked = @(Get-ShownFile | Where-Object { $_.Ticked })
            if (-not $sel.Count -and -not $ticked.Count) { $e.Handled = $true; return }
            $ui.MnuRemoveFile.Header = if ($sel.Count -gt 1) { "Remove the $($sel.Count) chosen files from list (the files aren't touched)" } else { "Remove from list (the file isn't touched)" }
            $ui.MnuRemoveFile.IsEnabled = [bool]($sel | Where-Object { -not (Test-InTrim $_) })
            $ui.MnuRemoveTicked.Header = "Remove all ticked from list ($($ticked.Count))"
            $ui.MnuRemoveTicked.IsEnabled = $ticked.Count -gt 0
            $ui.MnuOpenFolder.IsEnabled = $sel.Count -eq 1
        })
    $ui.LstFiles.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Delete' -and @(Get-SelectedFiles).Count) { $e.Handled = $true; Invoke-Safely { Remove-FileFromList (Get-SelectedFiles) } } })

    # The tracks: ticks and the Default buttons.
    $ui.LstTracks.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler] {
            param($s, $e)
            $src = $e.OriginalSource
            $t = $src.DataContext
            if (-not ($t -is [MkvTrim.Track])) { return }
            if ($src -is [Windows.Controls.CheckBox]) { Invoke-Safely { Set-TrackKeep $t } }
            elseif ($src -is [Windows.Controls.Button]) { Invoke-Safely { Set-TrackDefault $t } }
        })
    $ui.BtnQuickKeep.Add_Click({ Invoke-Safely { $f = Get-SelectedFile; if ($f) { Set-QuickKeep $f; Update-FileInfo $f; Set-AutoTick $f; Update-Counts; Show-FileTracks } } })

    # Trim and Cancel.
    $ui.BtnTrimOne.Add_Click({ Invoke-Safely { $f = Get-SelectedFile; if ($f) { Start-Trim @($f) } } })
    $ui.BtnTrimAll.Add_Click({ Invoke-Safely { Start-Trim ([MkvTrim.MkvFile[]]@(@($script:Files) | Where-Object { $_.Ready -and $_.Ticked })) } })
    $ui.BtnCancel.Add_Click({
            $script:TrimStop = $true
            $script:TrimQueue.Clear()
            if ($script:Job) { $script:Job.Runner.Cancel(); Set-Status 'Stopping...' }
        })

    $window.Add_PreviewKeyDown({
            param($s, $e)
            if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help }
            elseif ($e.Key -eq 'F' -and [Windows.Input.Keyboard]::Modifiers -eq 'Control') { $e.Handled = $true; [void]$ui.TxtSearch.Focus(); $ui.TxtSearch.SelectAll() }
        })

    # Background work is checked five times a second.
    $script:Timer = New-Object Windows.Threading.DispatcherTimer
    $script:Timer.Interval = [TimeSpan]::FromMilliseconds(200)
    $script:Timer.Add_Tick({
            Invoke-Safely {
                Watch-Reader; Watch-Trim
                if ($script:InstallProc -and $script:InstallProc.HasExited) {
                    $script:InstallProc = $null
                    Update-ToolState
                    if ($script:SettingsForm) { $script:SettingsForm.BtnFindAgain.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
                    if ($script:Exe) { Set-Status "MKVToolNix is installed (mkvmerge $(Get-MkvmergeVersion $script:Exe))." 'Good'; if ($script:Settings.Folder) { Open-MkvFolder $script:Settings.Folder } }
                    else { Set-Status 'MKVToolNix still isn''t found. If winget finished, try Settings, Look again.' 'Warn' }
                }
            }
        })

    $window.Add_ContentRendered({
            Invoke-Safely {
                Update-ToolState
                $script:Timer.Start()
                if ($script:Settings.Folder -and (Test-Path -LiteralPath $script:Settings.Folder)) { Open-MkvFolder $script:Settings.Folder }
                elseif (-not $script:Exe) { Set-Status 'MKVToolNix is needed first: click Install MKVToolNix.' 'Warn' }
                else { Set-Status 'Pick a folder of MKV files to begin.' }
                Update-Counts; Show-FileTracks
            }
        })
    $window.Add_Closing({
            param($s, $e)
            if ($script:Job) {
                if (-not (Show-AppMessage 'A file is being trimmed. Stop it and close? The file being trimmed stays as it was.' -YesText 'Stop and close' -NoText 'Keep going')) { $e.Cancel = $true; return }
                $script:TrimStop = $true; $script:TrimQueue.Clear()
                $script:Job.Runner.Cancel(); [void]$script:Job.Runner.Wait(5000)
                [void](Complete-TrimFile $script:Job)
            }
            Stop-Readers
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0 -and -not [double]::IsInfinity($b.Width)) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
            $script:Timer.Stop()
        })
    if ($env:MTT_SELFTEST -and (Test-Path -LiteralPath $env:MTT_SELFTEST)) { . $env:MTT_SELFTEST }   # tests only (tools\Test-Start.ps1, not in the release)
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}

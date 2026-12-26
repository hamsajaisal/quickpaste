<#
  QuickPaste.ps1  -  Quick Paste and Toolkit

  One small Windows tool, all from the keyboard, all spoken by the screen reader.
  Entries (snippets and files) pasted anywhere, clipboard history, file finder,
  recent files, timer, calculator, battery alarm, startup programs, disk space.

  Windows 10 / 11 with Windows PowerShell 5.1, which is already on the computer.
  Nothing to install, no internet, no account, nothing leaves this PC.

  Run with no arguments to use it. Run with -Install to set it up properly.
#>

param(
    [switch]$Install
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Security
Add-Type -AssemblyName System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------
# Windows calls: global hotkeys, the app that had focus, Ctrl+V, NVDA speech.
# ---------------------------------------------------------------------------
$script:NativeCode = @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

public class QpNative : NativeWindow
{
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    [DllImport("user32.dll")]
    public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")]
    public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int max);
    [DllImport("user32.dll")]
    public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr extra);
    [DllImport("user32.dll")]
    public static extern uint GetClipboardSequenceNumber();
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern IntPtr LoadLibrary(string path);

    [DllImport("kernel32.dll", CharSet = CharSet.Ansi, SetLastError = true)]
    private static extern IntPtr GetProcAddress(IntPtr module, string name);

    [UnmanagedFunctionPointer(CallingConvention.StdCall, CharSet = CharSet.Unicode)]
    private delegate int NvdaTestFn();
    [UnmanagedFunctionPointer(CallingConvention.StdCall, CharSet = CharSet.Unicode)]
    private delegate int NvdaSpeakFn(string text);
    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    private delegate int NvdaCancelFn();

    private static IntPtr NvdaModule = IntPtr.Zero;
    private static NvdaTestFn NvdaTest = null;
    private static NvdaSpeakFn NvdaSay = null;
    private static NvdaCancelFn NvdaCancel = null;

    public static bool NvdaReady = false;
    public static string NvdaLoadedFrom = "";

    public event EventHandler HotkeyPressed;
    public int LastHotkeyId = -1;

    public void Hook(IntPtr hwnd) { this.AssignHandle(hwnd); }
    public bool Reg(int id, uint mods, uint vk) { return RegisterHotKey(this.Handle, id, mods, vk); }
    public void Unreg(int id) { try { UnregisterHotKey(this.Handle, id); } catch { } }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x0312)
        {
            LastHotkeyId = m.WParam.ToInt32();
            EventHandler h = HotkeyPressed;
            if (h != null) { try { h(this, EventArgs.Empty); } catch { } }
            return;
        }
        base.WndProc(ref m);
    }

    public static void SendCtrlV()
    {
        keybd_event(0x11, 0, 0, UIntPtr.Zero);
        keybd_event(0x56, 0, 0, UIntPtr.Zero);
        keybd_event(0x56, 0, 2, UIntPtr.Zero);
        keybd_event(0x11, 0, 2, UIntPtr.Zero);
    }

    public static uint ClipSequence() { return GetClipboardSequenceNumber(); }

    public static IntPtr Foreground() { return GetForegroundWindow(); }

    public static uint ForegroundPid()
    {
        uint pid;
        GetWindowThreadProcessId(GetForegroundWindow(), out pid);
        return pid;
    }

    public static string ProcessNameOf(uint pid)
    {
        try { return System.Diagnostics.Process.GetProcessById((int)pid).ProcessName; }
        catch { return ""; }
    }

    public static string ForegroundProcess() { return ProcessNameOf(ForegroundPid()); }

    public static string ForegroundTitle()
    {
        StringBuilder sb = new StringBuilder(600);
        GetWindowText(GetForegroundWindow(), sb, 600);
        return sb.ToString();
    }

    public static bool NvdaLoad(string dllPath)
    {
        // NVDA does not ship the controller client, and from NVDA 2026.3 the file
        // has no architecture suffix. So the functions are looked up by name in
        // whatever file we were given, instead of depending on the file name.
        try
        {
            IntPtr mod = LoadLibrary(dllPath);
            if (mod == IntPtr.Zero) { NvdaReady = false; return false; }
            IntPtr a = GetProcAddress(mod, "nvdaController_testIfRunning");
            IntPtr b = GetProcAddress(mod, "nvdaController_speakText");
            if (a == IntPtr.Zero || b == IntPtr.Zero) { NvdaReady = false; return false; }
            NvdaTest = (NvdaTestFn)Marshal.GetDelegateForFunctionPointer(a, typeof(NvdaTestFn));
            NvdaSay = (NvdaSpeakFn)Marshal.GetDelegateForFunctionPointer(b, typeof(NvdaSpeakFn));
            IntPtr c = GetProcAddress(mod, "nvdaController_cancelSpeech");
            if (c != IntPtr.Zero) { NvdaCancel = (NvdaCancelFn)Marshal.GetDelegateForFunctionPointer(c, typeof(NvdaCancelFn)); }
            NvdaModule = mod;
            NvdaLoadedFrom = dllPath;
            NvdaReady = (NvdaTest() == 0);
            return NvdaReady;
        }
        catch { NvdaReady = false; return false; }
    }

    public static bool NvdaSpeak(string text)
    {
        if (!NvdaReady || NvdaSay == null) { return false; }
        try { return NvdaSay(text) == 0; }
        catch { NvdaReady = false; return false; }
    }

    public static void NvdaStop()
    {
        try { if (NvdaReady && NvdaCancel != null) { NvdaCancel(); } } catch { }
    }
}

// F10 opens the list menu. Shift F10 is left alone for the row menu.
public class QpForm : Form
{
    public event EventHandler MenuKeyPressed;
    protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
    {
        EventHandler h = MenuKeyPressed;
        if (keyData == Keys.F10 && h != null) { h(this, EventArgs.Empty); return true; }
        return base.ProcessCmdKey(ref msg, keyData);
    }
}
'@

if (-not ('QpNative' -as [type])) {
    Add-Type -TypeDefinition $script:NativeCode -ReferencedAssemblies System.Windows.Forms, System.Drawing
}

# ---------------------------------------------------------------------------
# State
# ---------------------------------------------------------------------------
$script:DataDir    = Join-Path $env:APPDATA 'QuickPaste'
$script:DataFile   = Join-Path $script:DataDir 'vault.dat'
$script:PidFile    = Join-Path $script:DataDir 'app.pid'
$script:Entropy    = [System.Text.Encoding]::UTF8.GetBytes('QuickPaste.1')

# ---------------------------------------------------------------------------
# Where "Check for updates" sends you. This program never contacts it: the item
# hands the address to your own web browser, and only when you press it.
# The same address is also in Get-SourceText and Source.html.
# ---------------------------------------------------------------------------
$script:UpdateUrl  = 'https://github.com/hamsajaisal/quickpaste/releases/latest'
$script:InstallDir = Join-Path $env:LOCALAPPDATA 'QuickPaste'

$script:ScriptPath = $PSCommandPath
$script:Doc       = $null
$script:Entries   = @()
$script:History   = @()
$script:Pins      = @()
$script:Reminders = @()
$script:Collecting = $false
$script:Collected = @()
$script:ClearAt   = $null
$script:ClearSeq  = 0
$script:AlertOpen = $false
$script:Settings  = $null

$script:Mode      = 'entries'
$script:View      = @()
$script:Filter    = ''
$script:Category  = ''
$script:Target    = $null
$script:MyPid     = $PID
$script:Form      = $null
$script:List      = $null
$script:Status    = $null
$script:StatusLabel = $null
$script:StatusRight = $null
$script:BtnMain   = $null
$script:MenuBar   = $null
$script:Hotkeys   = $null
$script:ReallyQuit = $false

$script:HKPicker  = 1
$script:HKSave    = 2
$script:HKMenu    = 3
$script:HKHist    = 4
$script:HKSpeak   = 5
$script:HKTimer   = 6

$script:FindResults  = @()
$script:FindQuery    = ''
$script:FindPartial  = $false
$script:RecentItems  = @()
$script:StartupItems = @()
$script:DiskRows     = @()
$script:DiskState    = 'idle'
$script:DiskRunspace = $null
$script:DiskAsync    = $null
$script:CalcLines    = @()

$script:TimerEndsAt    = $null
$script:TimerLength    = 0
$script:TimerRingsLeft = 0
$script:TimerNextRing  = [datetime]::MinValue
$script:InputValue     = ''

$script:LastClipText = ''
$script:LastClipSeq  = 0

$script:BattFullSpoken = $false
$script:BattFullAt     = [datetime]::MinValue
$script:BattLowSpoken  = $false
$script:BattLowAt      = [datetime]::MinValue

$script:NvdaOk   = $false
$script:SapiOk   = $false
$script:NvdaLastTry = [datetime]::MinValue
$script:NvdaDllMissing = $false
$script:SpeechWarned = $false
$script:Synth    = $null
$script:DlgResult = $null
$script:EntryFormFocus = $null
$script:ExportKind = ''
$script:MnemonicTable = $null
$script:Searching = $false
$script:AlarmKind = ''
$script:AlarmMinutes = 10
$script:AlarmRingsLeft = 0
$script:AlarmNextRing = $null
$script:AlarmPlayer = $null
$script:AlarmStream = $null
$script:BatteryBox = $null

# ---------------------------------------------------------------------------
# Speech: NVDA's own voice when it is running, Windows speech otherwise.
# ---------------------------------------------------------------------------
function Try-Nvda {
    # NVDA may start a second after we do at login, so keep looking for it.
    if ($script:NvdaOk) { return $true }
    if (((Get-Date) - $script:NvdaLastTry).TotalSeconds -lt 20) { return $false }
    $script:NvdaLastTry = Get-Date
    $script:NvdaDllMissing = $false

    # The controller client is not part of NVDA, so it is shipped next to this
    # script. Look there first, then in NVDA's own folders, old name and new.
    $names = @('nvdaControllerClient.dll', 'nvdaControllerClient64.dll')
    $files = @()

    $own = @()
    if ($script:ScriptPath) { $own += (Split-Path -Parent $script:ScriptPath) }
    if ($PSScriptRoot) { $own += $PSScriptRoot }
    if ($script:InstallDir) { $own += $script:InstallDir }
    foreach ($dir in @($own | Where-Object { $_ } | Select-Object -Unique)) {
        foreach ($n in $names) {
            $p = Join-Path $dir $n
            if (Test-Path -LiteralPath $p) { $files += $p }
        }
    }

    $dirs = @()
    foreach ($k in @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\NVDA',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\NVDA',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\NVDA')) {
        try {
            $loc = (Get-ItemProperty -Path $k -ErrorAction Stop).InstallLocation
            if ($loc) { $dirs += [string]$loc }
        }
        catch { }
    }
    if ($env:ProgramFiles) { $dirs += (Join-Path $env:ProgramFiles 'NVDA') }
    $pf86 = ${env:ProgramFiles(x86)}
    if ($pf86) { $dirs += (Join-Path $pf86 'NVDA') }
    if ($env:LOCALAPPDATA) { $dirs += (Join-Path $env:LOCALAPPDATA 'NVDA') }
    foreach ($dir in @($dirs | Where-Object { $_ } | Select-Object -Unique)) {
        foreach ($n in $names) {
            $p = Join-Path $dir $n
            if (Test-Path -LiteralPath $p) { $files += $p }
        }
        $p = Join-Path $dir 'lib\nvdaControllerClient64.dll'
        if (Test-Path -LiteralPath $p) { $files += $p }
    }

    $files = @($files | Select-Object -Unique)
    if (@($files).Count -eq 0) {
        $script:NvdaDllMissing = $true
        return $false
    }

    foreach ($p in $files) {
        try {
            if ([QpNative]::NvdaLoad($p)) { $script:NvdaOk = $true; return $true }
        }
        catch { }
    }
    return $false
}

function Report-SpeechState {
    # One sentence, once per run, and only when NVDA is actually on: a silent
    # fallback would make Malayalam come out wrong without saying why. With
    # speech switched off, nothing is said at all.
    if ($script:SpeechWarned) { return }
    if ((Get-SpeechMode) -eq 'off') { return }
    if ($script:NvdaOk) { return }
    $running = $false
    try { $running = [bool](Get-Process -Name 'nvda' -ErrorAction SilentlyContinue) } catch { }
    if (-not $running) { return }
    $script:SpeechWarned = $true
    if ($script:NvdaDllMissing) {
        Speak 'NVDA is running, but Quick Paste could not find its speech library, so this is Windows speech.' -Force
    }
    else {
        Speak 'NVDA is running, but Quick Paste cannot reach it, so this is Windows speech.' -Force
    }
}

function Initialize-Speech {
    $script:NvdaOk = $false
    $script:SapiOk = $false
    $script:NvdaLastTry = [datetime]::MinValue

    [void](Try-Nvda)

    try {
        Add-Type -AssemblyName System.Speech
        $script:Synth = New-Object System.Speech.Synthesis.SpeechSynthesizer
        $script:Synth.Rate = 0
        $script:SapiOk = $true
    }
    catch {
        $script:SapiOk = $false
    }
}

function Get-SpeechMode {
    $mode = 'auto'
    if ($script:Settings -and $script:Settings.SpeakMode) { $mode = [string]$script:Settings.SpeakMode }
    if (@('auto', 'always', 'off') -notcontains $mode) { $mode = 'auto' }
    return $mode
}

function Get-SpeechModeShort {
    switch (Get-SpeechMode) {
        'always' { return 'Always' }
        'off'    { return 'Off' }
    }
    return 'Auto'
}

function Get-SpeechModeWord {
    param([string]$Mode)
    switch ($Mode) {
        'always' { return 'always: the screen reader, or Windows speech' }
        'off'    { return 'off' }
    }
    return 'automatic: the screen reader only'
}

function Speak {
    # Auto: NVDA only, and silence when NVDA is not there, so a sighted user is
    # never talked at. Always: NVDA, or Windows speech. Off: never.
    # -Force lets the one NVDA warning through in Auto, because that is exactly
    # the case where NVDA is running and he has to know it is not being used.
    param([string]$Text, [switch]$Force)
    if (-not $Text) { return }

    # Whatever is said is also written on the status line.
    if ($script:Status) { $script:Status.Text = $Text }

    $mode = Get-SpeechMode
    if ($mode -eq 'off') { return }

    if (-not $script:NvdaOk) { [void](Try-Nvda) }
    if ($script:NvdaOk) {
        if ([QpNative]::NvdaSpeak($Text)) { return }
        $script:NvdaOk = $false
    }

    if (($mode -eq 'always' -or $Force) -and $script:SapiOk) {
        try {
            $script:Synth.SpeakAsync($Text) | Out-Null
        }
        catch { }
    }
}

function Test-SpeechHeard {
    $mode = Get-SpeechMode
    if ($mode -eq 'off') { return $false }
    if ($script:NvdaOk) { return $true }
    return ($mode -eq 'always' -and $script:SapiOk)
}

function Show-Alert {
    # A message box on top of everything, one at a time.
    param([string]$Title, [string]$Text)
    if ($script:AlertOpen) { return }
    $script:AlertOpen = $true
    $owner = New-Object System.Windows.Forms.Form
    $owner.TopMost = $true
    try {
        [void][System.Windows.Forms.MessageBox]::Show($owner, $Text, $Title,
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information)
    }
    finally {
        $owner.Dispose()
        $script:AlertOpen = $false
    }
}

function Notify {
    # Say it. If nobody can hear it, show it.
    param([string]$Text)
    Speak $Text
    if (-not (Test-SpeechHeard)) {
        try { [System.Media.SystemSounds]::Exclamation.Play() } catch { }
        Show-Alert 'Quick Paste' $Text
    }
}

function Cycle-SpeechMode {
    $order = @('auto', 'always', 'off')
    $cur = Get-SpeechMode
    $i = 0
    for ($n = 0; $n -lt $order.Count; $n++) { if ($order[$n] -eq $cur) { $i = $n } }
    $next = $order[($i + 1) % $order.Count]
    $word = Get-SpeechModeWord -Mode $next
    if ($next -eq 'off') {
        # Say it while speech is still on, then go quiet.
        Speak ('Speech is ' + $word + '.')
        $script:Settings.SpeakMode = $next
    }
    else {
        $script:Settings.SpeakMode = $next
        Speak ('Speech is ' + $word + '.')
    }
    Save-Store
    Update-Title
}

# ---------------------------------------------------------------------------
# Small dialogs
# ---------------------------------------------------------------------------
function Focus-List {
    # Only put the caret back in the list when the list is the window in use.
    if (-not $script:Form -or -not $script:List) { return }
    if (-not $script:Form.Visible) { return }
    if ($script:Form.ContainsFocus) { $script:List.Focus() }
}

function Show-Info {
    param([string]$Title, [string]$Text)
    $owner = [System.Windows.Forms.Form]::ActiveForm
    if (-not $owner -and $script:Form -and $script:Form.Visible) { $owner = $script:Form }
    if ($owner) {
        [void][System.Windows.Forms.MessageBox]::Show($owner, $Text, $Title,
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information)
    }
    else {
        [void][System.Windows.Forms.MessageBox]::Show($Text, $Title,
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information)
    }
    Focus-List
}

function Show-Ask {
    param([string]$Title, [string]$Text)
    # Default answer is No, so a stray Enter never does the thing.
    $owner = [System.Windows.Forms.Form]::ActiveForm
    if (-not $owner -and $script:Form -and $script:Form.Visible) { $owner = $script:Form }
    if ($owner) {
        $r = [System.Windows.Forms.MessageBox]::Show($owner, $Text, $Title,
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
    }
    else {
        $r = [System.Windows.Forms.MessageBox]::Show($Text, $Title,
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Question,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
    }
    Focus-List
    return ($r -eq [System.Windows.Forms.DialogResult]::Yes)
}

function Show-Input {
    param([string]$Title, [string]$Prompt, [string]$Default = '')

    $f = New-Object System.Windows.Forms.Form
    $f.Text = $Title
    $f.Width = 560
    $f.Height = 220
    $f.StartPosition = 'CenterScreen'
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false
    $f.MinimizeBox = $false
    $f.ShowInTaskbar = $false
    if ($script:Form) { $f.Font = $script:Form.Font }

    $tb = New-Object System.Windows.Forms.TextBox
    $tb.SetBounds(16, 20, 510, 26)
    $tb.Text = $Default
    $tb.AccessibleName = $Prompt
    $tb.TabIndex = 0
    $f.Controls.Add($tb)

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'OK'
    $ok.SetBounds(310, 70, 100, 32)
    $ok.TabIndex = 1
    $f.Controls.Add($ok)

    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Cancel'
    $cancel.SetBounds(426, 70, 100, 32)
    $cancel.TabIndex = 2
    $f.Controls.Add($cancel)

    $f.AcceptButton = $ok
    $f.CancelButton = $cancel

    $script:DlgResult = $null
    $script:InputValue = $Default

    $ok.Add_Click({ $script:InputValue = $tb.Text; $script:DlgResult = 'ok'; $f.Close() })
    $cancel.Add_Click({ $script:DlgResult = 'cancel'; $f.Close() })

    $f.Add_Shown({
        param($s, $ev)
        $s.ActiveControl = $tb
        $s.Activate()
        [void][QpNative]::SetForegroundWindow($s.Handle)
    })

    [void]$f.ShowDialog()
    Focus-List
    if ($script:DlgResult -ne 'ok') { return $null }
    return $script:InputValue
}

function Get-FriendlyApp {
    param([string]$Process)
    if (-not $Process) { return '' }
    $p = $Process.ToLowerInvariant()
    switch ($p) {
        'telegram'        { return 'Telegram' }
        'whatsapp'        { return 'WhatsApp' }
        'winword'         { return 'Word' }
        'excel'           { return 'Excel' }
        'powerpnt'        { return 'PowerPoint' }
        'outlook'         { return 'Outlook' }
        'chrome'          { return 'Chrome' }
        'msedge'          { return 'Edge' }
        'firefox'         { return 'Firefox' }
        'explorer'        { return 'File Explorer' }
        'notepad'         { return 'Notepad' }
        'notepad++'       { return 'Notepad plus plus' }
        'wordpad'         { return 'WordPad' }
        'acrord32'        { return 'Adobe Reader' }
        'brave'           { return 'Brave' }
        'opera'           { return 'Opera' }
        'slack'           { return 'Slack' }
        'teams'           { return 'Teams' }
        'ms-teams'        { return 'Teams' }
        'powershell'      { return 'PowerShell' }
        'windowsterminal' { return 'Windows Terminal' }
        'code'            { return 'Visual Studio Code' }
    }
    return $Process
}

function Get-BaseName {
    param([string]$Path)
    if (-not $Path) { return '' }
    $i = $Path.LastIndexOfAny([char[]]@('\', '/'))
    if ($i -ge 0 -and $i -lt ($Path.Length - 1)) { return $Path.Substring($i + 1) }
    return $Path
}

function Format-Size {
    param([double]$Bytes)
    if ($Bytes -ge 1GB) { return ([math]::Round($Bytes / 1GB, 1)).ToString() + ' GB' }
    if ($Bytes -ge 1MB) { return ([math]::Round($Bytes / 1MB, 1)).ToString() + ' MB' }
    if ($Bytes -ge 1KB) { return ([math]::Round($Bytes / 1KB, 0)).ToString() + ' KB' }
    return ([math]::Round($Bytes, 0)).ToString() + ' bytes'
}

function Format-When {
    param($When)
    if (-not $When) { return '' }
    try {
        $d = [datetime]$When
        $days = ([datetime]::Now.Date - $d.Date).Days
        if ($days -le 0) { return 'today ' + $d.ToString('h:mm tt') }
        if ($days -eq 1) { return 'yesterday ' + $d.ToString('h:mm tt') }
        if ($days -lt 7) { return ($d.ToString('dddd')) + ' ' + $d.ToString('h:mm tt') }
        return $d.ToString('d MMM yyyy')
    }
    catch { return '' }
}

# ---------------------------------------------------------------------------
# The store: one encrypted file, tied to this Windows account on this PC
# ---------------------------------------------------------------------------
function New-Settings {
    return @{
        FullPercent   = 100
        LowPercent    = 20
        RepeatMinutes = 10
        BatteryAlarm  = $true
        SpeakMode     = 'auto'
        ListLetters   = 'filter'
        UpdateNoteShown = $false
        ClipHistory   = $true
        StartWithWindows = $true
        ExtraFolders  = @()
    }
}

function New-EntryObject {
    param($Name, $Category, $Type, $Text, $Path, $LastUsed, $AllowedApps, $Id, $Shortcut, $Private)

    if (-not $Id) { $Id = [guid]::NewGuid().ToString() }
    if (-not $AllowedApps) { $AllowedApps = @() }
    if ($Type -ne 'file') { $Type = 'text' }

    return [pscustomobject]@{
        Id          = [string]$Id
        Name        = [string]$Name
        Category    = [string]$Category
        Type        = [string]$Type
        Text        = [string]$Text
        Path        = [string]$Path
        LastUsed    = [string]$LastUsed
        Shortcut    = [string]$Shortcut
        Private     = [bool]$Private
        AllowedApps = @($AllowedApps | Where-Object { $_ })
    }
}

function ConvertTo-Settings {
    param($Raw)
    $s = New-Settings
    if (-not $Raw) { return $s }
    foreach ($k in @('FullPercent', 'LowPercent', 'RepeatMinutes')) {
        $v = $Raw.$k
        if ($v -ne $null -and "$v" -ne '') {
            try { $s[$k] = [int]$v } catch { }
        }
    }
    if ($Raw.BatteryAlarm -ne $null) { $s.BatteryAlarm = [bool]$Raw.BatteryAlarm }
    if ($Raw.ClipHistory -ne $null) { $s.ClipHistory = [bool]$Raw.ClipHistory }
    if ($Raw.UpdateNoteShown -ne $null) { $s.UpdateNoteShown = [bool]$Raw.UpdateNoteShown }
    if ($Raw.ListLetters) {
        $ll = ([string]$Raw.ListLetters).ToLowerInvariant()
        if (@('filter', 'run') -contains $ll) { $s.ListLetters = $ll }
    }
    if ($Raw.StartWithWindows -ne $null) { $s.StartWithWindows = [bool]$Raw.StartWithWindows }
    if ($Raw.SpeakMode) {
        # Older builds stored which engine to use; map those onto the new three.
        $sm = ([string]$Raw.SpeakMode).ToLowerInvariant()
        if ($sm -eq 'sapi') { $sm = 'always' }
        elseif ($sm -eq 'nvda') { $sm = 'auto' }
        if (@('auto', 'always', 'off') -contains $sm) { $s.SpeakMode = $sm }
    }
    if ($Raw.ExtraFolders) { $s.ExtraFolders = @($Raw.ExtraFolders | Where-Object { $_ }) }
    return $s
}

function Read-Store {
    param([string]$Path = $script:DataFile)
    $raw = [System.IO.File]::ReadAllBytes($Path)
    $plain = [System.Security.Cryptography.ProtectedData]::Unprotect(
        $raw, $script:Entropy, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    $json = [System.Text.Encoding]::UTF8.GetString($plain)
    return (ConvertFrom-Json $json)
}

function Save-Store {
    if (-not (Test-Path -LiteralPath $script:DataDir)) {
        New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null
    }
    $doc = @{
        version  = 2
        entries  = @($script:Entries)
        history  = @($script:History)
        pins     = @($script:Pins)
        reminders = @($script:Reminders)
        settings = $script:Settings
    }
    $json = ConvertTo-Json -InputObject $doc -Depth 8 -Compress
    $plain = [System.Text.Encoding]::UTF8.GetBytes($json)
    $enc = [System.Security.Cryptography.ProtectedData]::Protect(
        $plain, $script:Entropy, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    $tmp = $script:DataFile + '.tmp'
    [System.IO.File]::WriteAllBytes($tmp, $enc)
    # Swap the new file in; the previous one is kept as vault.dat.bak.
    if (Test-Path -LiteralPath $script:DataFile) {
        [System.IO.File]::Replace($tmp, $script:DataFile, ($script:DataFile + '.bak'))
    }
    else {
        [System.IO.File]::Move($tmp, $script:DataFile)
    }
}

function Initialize-Store {
    if (-not (Test-Path -LiteralPath $script:DataDir)) {
        New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null
    }
    $script:Entries  = @()
    $script:History  = @()
    $script:Settings = New-Settings

    $backup = $script:DataFile + '.bak'
    if ((Test-Path -LiteralPath $script:DataFile) -or (Test-Path -LiteralPath $backup)) {
        try {
            try { $doc = Read-Store }
            catch {
                $doc = Read-Store -Path $backup
                Show-Info 'Quick Paste' 'The saved list was damaged or missing, so the previous copy was opened. Check your latest changes.'
                # Put the good copy back, so the next save does not push a bad file over it.
                Copy-Item -LiteralPath $backup -Destination $script:DataFile -Force
            }
            $list = @()
            foreach ($r in @($doc.entries)) {
                if (-not $r) { continue }
                $type = 'text'
                if ([string]$r.Type -eq 'file') { $type = 'file' }
                $list += New-EntryObject -Name $r.Name -Category $r.Category -Type $type `
                    -Text $r.Text -Path $r.Path -LastUsed $r.LastUsed `
                    -AllowedApps $r.AllowedApps -Id $r.Id -Shortcut $r.Shortcut -Private $r.Private
            }
            $script:Entries = $list
            $script:History = @(@($doc.history) | Where-Object { $_ })
            $script:Settings = ConvertTo-Settings -Raw $doc.settings
            $script:Pins = @(@($doc.pins) | Where-Object { $_ })
            $script:Reminders = @(@($doc.reminders) | Where-Object { $_ })
        }
        catch {
            $bad = $script:DataFile + '.could-not-open'
            try { if (Test-Path -LiteralPath $bad) { Remove-Item -LiteralPath $bad -Force } ; Copy-Item -LiteralPath $script:DataFile -Destination $bad -Force } catch { }
            Show-Info 'Quick Paste' ("The saved list could not be opened on this computer.`r`n`r`n" +
                'It is locked to the Windows account that made it. Quick Paste starts with an empty list. ' +
                'The old file is kept as:' + "`r`n" + $bad)
            $script:Entries  = @()
            $script:History  = @()
            $script:Settings = New-Settings
        }
    }
}

function Get-SortedEntries {
    return @($script:Entries | Sort-Object `
        @{ Expression = { if ($_.LastUsed) { [string]$_.LastUsed } else { '' } }; Descending = $true }, `
        @{ Expression = { $_.Name }; Ascending = $true })
}

function Get-Categories {
    return @($script:Entries | ForEach-Object { $_.Category } | Where-Object { $_ } | Sort-Object -Unique)
}

function Test-Matches {
    param($Entry, [string]$Text)
    if (-not $Text) { return $true }
    if ($Entry.Name -and $Entry.Name.IndexOf($Text, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    if ($Entry.Category -and $Entry.Category.IndexOf($Text, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    return $false
}

function Test-TextMatch {
    param([string]$Haystack, [string]$Needle)
    if (-not $Needle) { return $true }
    if (-not $Haystack) { return $false }
    return ($Haystack.IndexOf($Needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
}

function Get-EntryLine {
    param($Entry)
    $kind = 'text'
    if ($Entry.Type -eq 'file') { $kind = 'file' }
    $line = $Entry.Name + ' (' + $kind
    if ($Entry.Category) { $line = $line + ', ' + $Entry.Category }
    $line = $line + ')'
    if ($Entry.Shortcut) { $line = $line + ' Control ' + $Entry.Shortcut }
    if ($Entry.Type -eq 'file' -and -not (Test-Path -LiteralPath $Entry.Path)) {
        $line = $line + '. File is missing'
    }
    return $line
}

function Set-LastUsed {
    param($Entry)
    $Entry.LastUsed = (Get-Date).ToString('o')
    Save-Store
}

function Add-History {
    param([string]$Text)
    if (-not $Text) { return }
    if ($Text.Length -gt 20000) { $Text = $Text.Substring(0, 20000) }
    $list = @()
    foreach ($h in @($script:History)) {
        if ($h -cne $Text) { $list += $h }
    }
    $list = @($Text) + $list
    if ($list.Count -gt 25) { $list = $list[0..24] }
    $script:History = $list
    Save-Store
}

# ---------------------------------------------------------------------------
# What the list is showing, mode by mode
# ---------------------------------------------------------------------------
function Get-FreeLetter {
    # One letter for one menu item: the first letter of the first word that
    # carries meaning, then the first letter of the next such word, then any
    # letter of the words, then the first free letter of the alphabet.
    param([string]$Text, [hashtable]$Used)
    $stop = @('a', 'an', 'the', 'for', 'to', 'of', 'on', 'or', 'is', 'and',
              'with', 'your', 'this', 'that', 'it', 'in', 'at', 'now', 'another',
              'all', 'every', 'up', 'as', 'from', 'by', 'be', 'do', 'what')
    $words = @(([string]$Text).ToLowerInvariant() -split '[^a-z0-9]+' | Where-Object { $_ })
    foreach ($w in $words) {
        if ($stop -contains $w) { continue }
        $c = ([string]$w.Substring(0, 1)).ToUpperInvariant()
        if ($c -match '^[A-Z]$' -and -not $Used.ContainsKey($c)) { return $c }
    }
    foreach ($w in $words) {
        foreach ($ch in $w.ToCharArray()) {
            $c = ([string]$ch).ToUpperInvariant()
            if ($c -match '^[A-Z]$' -and -not $Used.ContainsKey($c)) { return $c }
        }
    }
    foreach ($ch in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.ToCharArray()) {
        $c = [string]$ch
        if (-not $Used.ContainsKey($c)) { return $c }
    }
    return ''
}

function Get-MnemonicTable {
    # One letter per menu item, worked out once. The most used items are
    # placed first so they keep the letter a person would guess.
    if ($script:MnemonicTable) { return $script:MnemonicTable }
    $order = @(
        @{ Id = 'paste';     Text = 'Paste an entry' },
        @{ Id = 'history';   Text = 'Clipboard history' },
        @{ Id = 'collect';   Text = 'Start collecting copies to join' },
        @{ Id = 'note';      Text = 'Quick note' },
        @{ Id = 'remindnew'; Text = 'New reminder' },
        @{ Id = 'reminders'; Text = 'My reminders' },
        @{ Id = 'find';      Text = 'Find a file' },
        @{ Id = 'addfolder'; Text = 'Add a folder for the file finder to search' },
        @{ Id = 'folders';   Text = 'Folders the file finder searches' },
        @{ Id = 'recent';    Text = 'Recent files' },
        @{ Id = 'timerc';    Text = 'Timer for another number of minutes' },
        @{ Id = 'timer25';   Text = 'Timer for 25 minutes' },
        @{ Id = 'timer5';    Text = 'Timer for 5 minutes' },
        @{ Id = 'calc';      Text = 'Calculator' },
        @{ Id = 'speech';    Text = 'Speech' },
        @{ Id = 'battstat';  Text = 'Battery status now' },
        @{ Id = 'battset';   Text = 'Battery alarm settings' },
        @{ Id = 'startup';   Text = 'Startup programs' },
        @{ Id = 'disk';      Text = 'Disk space' },
        @{ Id = 'saveclip';  Text = 'Save the clipboard as an entry' },
        @{ Id = 'backup';    Text = 'Back up' },
        @{ Id = 'import';    Text = 'Import a backup' },
        @{ Id = 'win';       Text = 'Start with Windows on or off' },
        @{ Id = 'histclear'; Text = 'Clear all clipboard history' },
        @{ Id = 'help';      Text = 'All the keys' },
        @{ Id = 'quit';      Text = 'Quit Quick Paste' },
        @{ Id = 'timerstop'; Text = 'Stop the timer' }
    )
    $used = @{}
    $table = @{}
    foreach ($r in $order) {
        $l = Get-FreeLetter -Text $r.Text -Used $used
        if ($l) { $used[$l] = $true; $table[$r.Id] = $l }
    }
    # The key list has F1 of its own, so its letter goes to the new setting.
    if ($table.ContainsKey('help')) {
        $table['letters'] = $table['help']
        $table.Remove('help')
    }
    $script:MnemonicTable = $table
    return $table
}

function Get-MenuLetter {
    param([string]$Id)
    $t = Get-MnemonicTable
    if ($t.ContainsKey([string]$Id)) { return [string]$t[[string]$Id] }
    return ''
}

function Get-MenuItems {
    $items = @()
    $items += @{ Key = 'paste';     Text = 'Paste an entry. Control Alt P.' }
    $items += @{ Key = 'history';   Text = 'Clipboard history. Control Alt V.' }
    $word = 'off'
    if ($script:Settings.ClipHistory) { $word = 'on' }
    $items += @{ Key = 'histtoggle'; Text = ('Keep clipboard history: ' + $word + '. Enter to change.') }
    $items += @{ Key = 'histclear'; Text = 'Clear all clipboard history.' }
    $word = 'Start collecting copies to join. Control Alt J.'
    if ($script:Collecting) { $word = 'Stop collecting and join the copies. Control Alt J.' }
    $items += @{ Key = 'collect';   Text = $word }
    $items += @{ Key = 'note';      Text = 'Quick note. Control Alt Q.' }
    $items += @{ Key = 'remindnew'; Text = 'New reminder.' }
    $items += @{ Key = 'reminders'; Text = 'My reminders.' }
    $items += @{ Key = 'find';      Text = 'Find a file. Control Alt F.' }
    $items += @{ Key = 'addfolder'; Text = 'Add a folder for the file finder to search.' }
    $items += @{ Key = 'folders';   Text = 'Folders the file finder searches.' }
    $items += @{ Key = 'recent';    Text = 'Recent files. Control Alt R.' }
    $items += @{ Key = 'timer25';   Text = 'Timer for 25 minutes.' }
    $items += @{ Key = 'timer5';    Text = 'Timer for 5 minutes.' }
    $items += @{ Key = 'timerc';    Text = 'Timer for another number of minutes. Control Alt T.' }
    if ($script:TimerEndsAt) {
        $left = [int][math]::Ceiling(($script:TimerEndsAt - (Get-Date)).TotalMinutes)
        if ($left -lt 1) { $left = 1 }
        $items += @{ Key = 'timerstop'; Text = ('Stop the timer. ' + $left + ' minutes left.') }
    }
    $items += @{ Key = 'calc';      Text = 'Calculator. Control Alt K.' }
    $items += @{ Key = 'speech';    Text = ('Speech is ' + (Get-SpeechModeWord -Mode (Get-SpeechMode)) + '. Enter to change.') }
    $items += @{ Key = 'letters';   Text = ('Letters in the list: ' + (Get-ListLettersWord) + '. Enter to change.') }
    $items += @{ Key = 'battstat';  Text = 'Battery status now.' }
    $items += @{ Key = 'battset';   Text = 'Battery alarm settings.' }
    $items += @{ Key = 'startup';   Text = 'Startup programs.' }
    $items += @{ Key = 'disk';      Text = 'Disk space.' }
    $items += @{ Key = 'saveclip';  Text = 'Save the clipboard as an entry. Control Alt S.' }
    $items += @{ Key = 'backup';    Text = 'Back up.' }
    $items += @{ Key = 'import';    Text = 'Import a backup.' }
    $items += @{ Key = 'win';       Text = 'Start with Windows on or off.' }
    $items += @{ Key = 'update';    Text = 'Check for updates. Opens the web page in your browser.' }
    $items += @{ Key = 'help';      Text = 'All the keys. F1.' }
    $items += @{ Key = 'quit';     Text = 'Quit Quick Paste. Control Shift Q.' }
    # Every item starts with its own letter, so one key press runs it.
    foreach ($it in $items) {
        $l = Get-MenuLetter -Id $it.Key
        $it.Mnemonic = $l
        if ($l) { $it.Text = '(' + $l + ') ' + $it.Text }
    }
    return $items
}

function Get-EntriesView {
    $v = @()
    $pool = Get-SortedEntries
    if ($script:Category) {
        $pool = @($pool | Where-Object { $_.Category -eq $script:Category })
    }
    if ($script:Filter) {
        $pool = @($pool | Where-Object { Test-Matches -Entry $_ -Text $script:Filter })
    }

    if ($script:Category) {
        $n = @($pool).Count
        $word = 'entries'
        if ($n -eq 1) { $word = 'entry' }
        $v += @{ Kind = 'header'; Text = ('Category ' + $script:Category + ', ' + $n + ' ' + $word + '. Escape for all.'); Data = $null }
    }

    if (@($pool).Count -eq 0) {
        $text = 'No entries in this category.'
        if (@($script:Entries).Count -eq 0) {
            $text = 'No entries yet. Press Control Shift N to add one, or press Control Alt S in any app to save what is on the clipboard.'
        }
        elseif ($script:Filter) {
            $text = 'Nothing matches ' + $script:Filter + '. Backspace to change it.'
        }
        $v += @{ Kind = 'header'; Text = $text; Data = $null }
        return $v
    }

    foreach ($e in @($pool)) {
        $v += @{ Kind = 'item'; Text = (Get-EntryLine -Entry $e); Data = $e }
    }
    return $v
}

function Get-MenuView {
    $v = @()
    $v += @{ Kind = 'header'; Text = 'Menu. Press the letter in brackets to run an item, or arrow down and press Enter. Escape goes back to your entries.'; Data = $null }
    $count = 0
    foreach ($m in (Get-MenuItems)) {
        if ($script:Filter -and -not (Test-TextMatch -Haystack $m.Text -Needle $script:Filter)) { continue }
        $v += @{ Kind = 'item'; Text = $m.Text; Data = $m.Key }
        $count++
    }
    if ($count -eq 0) {
        return @(@{ Kind = 'header'; Text = ('Nothing in the menu matches ' + $script:Filter + '.'); Data = $null })
    }
    return $v
}

function Get-HistoryView {
    $all = @()
    foreach ($p in @($script:Pins)) { if ($p) { $all += @{ Text = [string]$p; Pinned = $true } } }
    foreach ($h in @($script:History)) { if ($h) { $all += @{ Text = [string]$h; Pinned = $false } } }
    if (@($all).Count -eq 0) {
        return @(@{ Kind = 'header'; Text = 'No clipboard history yet. Copy something in any app and it shows up here.'; Data = $null })
    }
    $v = @(@{ Kind = 'header'; Text = ('Clipboard history, ' + @($all).Count + ' items, pinned first. Enter pastes. Control P pins. Delete removes.'); Data = $null })
    $n = 0
    foreach ($item in $all) {
        $n++
        $one = $item.Text -replace '[\r\n]+', ' '
        if ($one.Length -gt 90) { $one = $one.Substring(0, 90) + '...' }
        if ($item.Pinned) { $one = 'Pinned. ' + $one }
        if (-not $script:Filter -or (Test-TextMatch -Haystack $item.Text -Needle $script:Filter)) {
            $v += @{ Kind = 'item'; Text = ($n.ToString() + '. ' + $one); Data = $item.Text; Pinned = $item.Pinned }
        }
    }
    return $v
}

function Get-SearchFolders {
    $list = @()
    if ($env:USERPROFILE) {
        $list += (Join-Path $env:USERPROFILE 'Downloads')
        $list += (Join-Path $env:USERPROFILE 'Documents')
        $list += (Join-Path $env:USERPROFILE 'Desktop')
    }
    foreach ($f in @($script:Settings.ExtraFolders)) {
        if ($f) { $list += [string]$f }
    }
    $out = @()
    foreach ($f in $list) {
        if ($f -and (Test-Path -LiteralPath $f)) { $out += $f }
    }
    return @($out | Select-Object -Unique)
}

function Get-FoldersView {
    $v = @()
    $v += @{ Kind = 'header'; Text = 'Folders the file finder searches. Enter on a folder you added removes it.'; Data = $null }
    if ($env:USERPROFILE) {
        foreach ($f in @('Downloads', 'Documents', 'Desktop')) {
            $p = Join-Path $env:USERPROFILE $f
            if (Test-Path -LiteralPath $p) {
                $v += @{ Kind = 'item'; Text = ($p + ' (built in)'); Data = @{ Path = $p; Extra = $false } }
            }
        }
    }
    foreach ($p in @($script:Settings.ExtraFolders)) {
        if ($p) { $v += @{ Kind = 'item'; Text = ($p + ' (yours)'); Data = @{ Path = $p; Extra = $true } } }
    }
    return $v
}

function Add-FindFolder {
    $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
    $fbd.Description = 'Pick a folder the file finder should search'
    if ($env:USERPROFILE) { $fbd.SelectedPath = $env:USERPROFILE }
    if ($fbd.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $p = $fbd.SelectedPath
    if (-not $p) { return }
    $list = @($script:Settings.ExtraFolders)
    if ($list -contains $p) { Speak 'That folder is already in the list.'; return }
    $script:Settings.ExtraFolders = @($list + $p)
    Save-Store
    Speak ('Added ' + $p)
    Set-Mode 'folders'
}

function Get-FindPromptView {
    if ($script:Filter) {
        return @(@{ Kind = 'header'; Text = ('Find a file. Looking for: ' + $script:Filter + '. Press Enter to search.'); Data = $null })
    }
    return @(@{ Kind = 'header'; Text = 'Find a file. Type part of a name, then press Enter to search. It looks in Downloads, Documents, Desktop and any folder you added.'; Data = $null })
}

function Get-FindResultsView {
    $v = @()
    if (@($script:FindResults).Count -eq 0) {
        return @(@{ Kind = 'header'; Text = ('No file or folder matches ' + $script:FindQuery + $(if ($script:FindPartial) { '. The search stopped early, so not everything was checked' }) + '. Escape to search again.'); Data = $null })
    }
    $word = 'matches'
    if (@($script:FindResults).Count -eq 1) { $word = 'match' }
    $v += @{ Kind = 'header'; Text = (@($script:FindResults).Count.ToString() + ' ' + $word + ' for ' + $script:FindQuery + '. Enter opens one. Escape to search again.'); Data = $null }
    foreach ($r in @($script:FindResults)) {
        $v += @{ Kind = 'item'; Text = ($r.Name + ' - ' + $r.Folder + ' - ' + (Format-When $r.When)); Data = $r }
    }
    return $v
}

function Get-RecentView {
    $v = @()
    if (@($script:RecentItems).Count -eq 0) {
        return @(@{ Kind = 'header'; Text = 'No recent files found.'; Data = $null })
    }
    $v += @{ Kind = 'header'; Text = (@($script:RecentItems).Count.ToString() + ' recent files. Enter opens one.'); Data = $null }
    foreach ($r in @($script:RecentItems)) {
        if ($script:Filter -and -not (Test-TextMatch -Haystack $r.Name -Needle $script:Filter)) { continue }
        $v += @{ Kind = 'item'; Text = ($r.Name + ' - ' + $r.Folder + ' - ' + (Format-When $r.When)); Data = $r }
    }
    return $v
}

function Get-StartupView {
    $v = @()
    if (@($script:StartupItems).Count -eq 0) {
        return @(@{ Kind = 'header'; Text = 'Nothing found that starts with Windows.'; Data = $null })
    }
    $v += @{ Kind = 'header'; Text = 'What starts with Windows. Enter turns one off or back on. Escape goes back.'; Data = $null }
    foreach ($s in @($script:StartupItems)) {
        if ($script:Filter -and -not (Test-TextMatch -Haystack $s.Name -Needle $script:Filter)) { continue }
        $state = 'off'
        if ($s.Enabled) { $state = 'on' }
        $line = $s.Name + '. ' + $state
        if ($s.Detail) { $line = $line + '. ' + $s.Detail }
        if ($s.ReadOnly) { $line = $line + '. Needs administrator' }
        $v += @{ Kind = 'item'; Text = $line; Data = $s }
    }
    return $v
}

function Get-DiskView {
    $v = @()
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        try {
            if (-not $d.IsReady) { continue }
            $free = Format-Size $d.AvailableFreeSpace
            $total = Format-Size $d.TotalSize
            $v += @{ Kind = 'item'; Text = ('Drive ' + $d.Name + ' has ' + $free + ' free of ' + $total); Data = @{ Path = $d.Name; Name = ('drive ' + $d.Name) } }
        }
        catch { }
    }
    if ($script:DiskState -eq 'running') {
        $v += @{ Kind = 'item'; Text = 'Measuring the folders in your user folder. One moment.'; Data = $null }
        return $v
    }
    if (@($script:DiskRows).Count -eq 0) {
        $v += @{ Kind = 'item'; Text = 'No folder sizes yet.'; Data = $null }
        return $v
    }
    $v += @{ Kind = 'item'; Text = 'Folders in your user folder, biggest first.'; Data = $null }
    foreach ($r in @($script:DiskRows)) {
        $v += @{ Kind = 'item'; Text = ((Format-Size $r.Bytes) + ' in ' + $r.Name); Data = @{ Path = $r.Path; Name = $r.Name } }
    }
    return $v
}

function Get-CalcView {
    $v = @()
    $v += @{ Kind = 'header'; Text = 'Calculator. Type an expression, for example 12 times 8, then press Enter.'; Data = $null }
    foreach ($c in @($script:CalcLines)) {
        $v += @{ Kind = 'item'; Text = $c; Data = $null }
    }
    return $v
}

function Get-ViewItems {
    switch ($script:Mode) {
        'entries'     { return (Get-EntriesView) }
        'menu'        { return (Get-MenuView) }
        'history'     { return (Get-HistoryView) }
        'reminders'   { return (Get-RemindersView) }
        'find'        { return (Get-FindPromptView) }
        'folders'     { return (Get-FoldersView) }
        'findresults' { return (Get-FindResultsView) }
        'recent'      { return (Get-RecentView) }
        'startup'     { return (Get-StartupView) }
        'disk'        { return (Get-DiskView) }
        'calc'        { return (Get-CalcView) }
    }
    return (Get-EntriesView)
}

function Update-List {
    if (-not $script:List) { return }

    $script:List.BeginUpdate()
    try {
        $script:List.Items.Clear()
        $script:View = @(Get-ViewItems)
        foreach ($v in $script:View) { [void]$script:List.Items.Add([string]$v.Text) }

        if ($script:List.Items.Count -gt 0) {
            $idx = 0
            for ($i = 0; $i -lt $script:View.Count; $i++) {
                if ($script:View[$i].Kind -eq 'item') { $idx = $i; break }
            }
            $script:List.SelectedIndex = $idx
        }
    }
    finally {
        $script:List.EndUpdate()
        if ($script:StatusRight) {
            $right = 'Letters: ' + (Get-ListLettersWord) + '   |   Speech: ' + (Get-SpeechModeShort)
            if ($script:Filter) { $right = 'Filter: ' + $script:Filter + '   |   ' + $right }
            $script:StatusRight.Text = $right
        }
    }
}

function Get-TargetName {
    if ($script:Target -and $script:Target.Process) {
        return (Get-FriendlyApp -Process $script:Target.Process)
    }
    return ''
}

function Update-Title {
    if (-not $script:Form) { return }
    $to = Get-TargetName
    $suffix = ''
    if ($to) { $suffix = ' - paste into ' + $to }

    switch ($script:Mode) {
        'entries'     { $script:Form.Text = 'Quick Paste' + $suffix }
        'menu'        { $script:Form.Text = 'Quick Paste menu' }
        'history'     { $script:Form.Text = 'Quick Paste - clipboard history' + $suffix }
        'find'        { $script:Form.Text = 'Quick Paste - find a file' }
        'folders'     { $script:Form.Text = 'Quick Paste - folders the finder searches' }
        'findresults' { $script:Form.Text = 'Quick Paste - results for ' + $script:FindQuery }
        'recent'      { $script:Form.Text = 'Quick Paste - recent files' }
        'startup'     { $script:Form.Text = 'Quick Paste - startup programs' }
        'disk'        { $script:Form.Text = 'Quick Paste - disk space' }
        'calc'        { $script:Form.Text = 'Quick Paste - calculator' }
        'reminders'   { $script:Form.Text = 'Quick Paste - reminders' }
        default       { $script:Form.Text = 'Quick Paste' }
    }

    # The main button says what Enter would do on this screen.
    $mainWord = 'Open'
    switch ($script:Mode) {
        'entries' { $mainWord = 'Paste' }
        'history' { $mainWord = 'Paste' }
        'find'    { $mainWord = 'Search' }
        'menu'    { $mainWord = 'Choose' }
        'folders' { $mainWord = 'Remove' }
        'startup' { $mainWord = 'Turn on/off' }
        'calc'    { $mainWord = 'Calculate' }
    }
    if ($script:BtnMain) { $script:BtnMain.Text = $mainWord }

    # The status line: one line of what to do, or where a paste will go.
    if ($script:Status) {
        if ($script:Mode -eq 'entries' -and @($script:Entries).Count -eq 0) {
            $script:Status.Text = 'Nothing saved yet. Click New, or press Control Shift N, to add your first entry.'
        }
        else {
            $script:Status.Text = $script:Form.Text
        }
    }
    if ($script:StatusRight) {
        $right = 'Letters: ' + (Get-ListLettersWord) + '   |   Speech: ' + (Get-SpeechModeShort)
        if ($script:Filter) { $right = 'Filter: ' + $script:Filter + '   |   ' + $right }
        $script:StatusRight.Text = $right
    }
}

function Set-Mode {
    param([string]$Mode)
    $script:Mode = $Mode
    $script:Filter = ''
    $script:Category = ''
    $script:Searching = $false
    Update-Title
    Update-List
}

function Get-SelectedView {
    if (-not $script:List) { return $null }
    $i = $script:List.SelectedIndex
    if ($i -lt 0 -or $i -ge @($script:View).Count) { return $null }
    return $script:View[$i]
}

function Get-SelectedEntry {
    $v = Get-SelectedView
    if (-not $v) { return $null }
    if ($v.Kind -ne 'item') { return $null }
    return $v.Data
}

# ---------------------------------------------------------------------------
# Clipboard and pasting
# ---------------------------------------------------------------------------
function Set-ClipText {
    param([string]$Text, [switch]$Private)
    for ($i = 0; $i -lt 8; $i++) {
        try {
            if ($Private) {
                # Ask Windows and clipboard managers not to keep this copy.
                $data = New-Object System.Windows.Forms.DataObject
                $data.SetText($Text)
                $mark = New-Object System.IO.MemoryStream(,[byte[]](0, 0, 0, 0))
                $data.SetData('ExcludeClipboardContentFromMonitorProcessing', $mark)
                [System.Windows.Forms.Clipboard]::SetDataObject($data, $true)
            }
            else { [System.Windows.Forms.Clipboard]::SetText($Text) }
            # What we put there ourselves never goes into the history.
            $script:LastClipText = $Text
            return $true
        }
        catch { Start-Sleep -Milliseconds 80 }
    }
    return $false
}

function Set-ClipFiles {
    param([string]$Path)
    $col = New-Object System.Collections.Specialized.StringCollection
    [void]$col.Add($Path)
    for ($i = 0; $i -lt 8; $i++) {
        try {
            [System.Windows.Forms.Clipboard]::SetFileDropList($col)
            return $true
        }
        catch { Start-Sleep -Milliseconds 80 }
    }
    return $false
}

function Get-ClipText {
    for ($i = 0; $i -lt 4; $i++) {
        try {
            if ([System.Windows.Forms.Clipboard]::ContainsText()) {
                return [string][System.Windows.Forms.Clipboard]::GetText()
            }
            return ''
        }
        catch { Start-Sleep -Milliseconds 80 }
    }
    return ''
}

function Hide-Picker {
    if ($script:Form) { $script:Form.Hide() }
}

function Wait-Foreground {
    param($Hwnd, [int]$TimeoutMs = 800)
    if (-not $Hwnd) { return $false }
    $want = $Hwnd.ToInt64()
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        if ([QpNative]::Foreground().ToInt64() -eq $want) { return $true }
        Start-Sleep -Milliseconds 60
    }
    return $false
}

function Deliver-Paste {
    param([string]$Label)

    Hide-Picker

    $ready = $false
    if ($script:Target -and $script:Target.Hwnd -and $script:Target.Pid -ne $script:MyPid) {
        [void][QpNative]::SetForegroundWindow($script:Target.Hwnd)
        if (Wait-Foreground -Hwnd $script:Target.Hwnd) {
            Start-Sleep -Milliseconds 150
            # Check again: something may have taken the focus during the pause.
            $ready = ([QpNative]::Foreground().ToInt64() -eq $script:Target.Hwnd.ToInt64())
        }
    }
    $script:Target = $null

    # Control V is sent only into the window we meant. Never anywhere else.
    if ($ready) {
        [QpNative]::SendCtrlV()
        $script:LastPasteOk = $true
        return
    }
    Show-Info 'Quick Paste' ('Nothing was pasted, because Quick Paste could not get back to the app you came from.' +
        "`r`n`r`n" + '"' + $Label + '" is on the clipboard. Go to the app and press Control V.' +
        "`r`n`r`n" + 'If that app runs as administrator, Windows blocks pastes from ordinary programs.')
}

function Send-Paste {
    param($Entry)

    if ($Entry.Type -eq 'file') {
        if (-not $Entry.Path) {
            Show-Info 'Quick Paste' ('"' + $Entry.Name + '" has no file set. Press Control Shift E to edit it.')
            return
        }
        if (-not (Test-Path -LiteralPath $Entry.Path)) {
            Show-Info 'Quick Paste' ('The file for "' + $Entry.Name + '" is not at this path any more:' + "`r`n`r`n" +
                $Entry.Path + "`r`n`r`nPress Control Shift E to point it at the file again.")
            return
        }

        # A file entry asks once before it goes into an app it has never gone
        # into before. Default answer is No.
        $proc = ''
        if ($script:Target -and $script:Target.Process) { $proc = $script:Target.Process }
        $app = Get-FriendlyApp -Process $proc
        $aimed = $script:Target
        if (-not $app) { $app = 'the app you came from' }

        $known = @($Entry.AllowedApps | Where-Object { $_ })
        # In chat apps and browsers one "Yes" would cover every chat and every
        # website, so these are asked every time.
        $always = (-not $proc) -or ($proc -match '^(whatsapp.*|telegram|chrome|msedge|firefox|brave|opera|slack|teams|ms-teams|outlook|olk|applicationframehost)$')
        if ($always -or ($known -notcontains $proc)) {
            $q = 'Paste the file "' + $Entry.Name + '" into ' + $app + '?' + "`r`n`r`n"
            if ($script:Target -and $script:Target.Title) { $q += 'Window: ' + $script:Target.Title + "`r`n`r`n" }
            $q += 'Choose Yes to paste it, or No to cancel and nothing happens.'
            if ($always) { $q += ' It asks every time for this app.' }
            else { $q += ' After a Yes it will not ask again for ' + $app + '.' }
            if (-not (Show-Ask -Title ('Quick Paste - send a file to ' + $app) -Text $q)) {
                return
            }
            $script:Target = $aimed
            if (-not $always) { $Entry.AllowedApps = @($known + $proc) }
        }

        if (-not (Set-ClipFiles -Path $Entry.Path)) {
            Show-Info 'Quick Paste' 'The clipboard is busy. Another program is holding it. Try again in a moment.'
            return
        }
    }
    else {
        if (-not $Entry.Text) {
            Show-Info 'Quick Paste' ('"' + $Entry.Name + '" has no text in it. Press Control Shift E to edit it.')
            return
        }
        if (-not (Set-ClipText -Text (Expand-Placeholders -Text $Entry.Text) -Private:$Entry.Private)) {
            Show-Info 'Quick Paste' 'The clipboard is busy. Another program is holding it. Try again in a moment.'
            return
        }
    }

    Set-LastUsed -Entry $Entry
    $script:LastPasteOk = $false
    Deliver-Paste -Label $Entry.Name
    if ($Entry.Private -and $script:LastPasteOk) {
        $script:ClearSeq = [QpNative]::ClipSequence()
        $script:ClearAt = (Get-Date).AddSeconds(30)
    }
}

function Paste-PlainText {
    param([string]$Text, [string]$Label)
    if (-not (Set-ClipText -Text $Text)) {
        Show-Info 'Quick Paste' 'The clipboard is busy. Another program is holding it. Try again in a moment.'
        return
    }
    Deliver-Paste -Label $Label
}

function Open-ItemPath {
    param([string]$Path, [string]$Label)
    if (-not (Test-Path -LiteralPath $Path)) {
        Show-Info 'Quick Paste' ('"' + $Label + '" is not at this path any more:' + "`r`n`r`n" + $Path)
        return
    }
    try {
        Start-Process -FilePath $Path | Out-Null
        Hide-Picker
    }
    catch {
        Show-Info 'Quick Paste' ('Windows could not open it:' + "`r`n`r`n" + $Path + "`r`n`r`n" + $_.Exception.Message)
    }
}

function Open-EntryFile {
    param($Entry)
    if ($Entry.Type -ne 'file') {
        Show-Info 'Quick Paste' ('"' + $Entry.Name + '" is a text entry, so there is no file to open.' +
            "`r`n`r`n" + 'Its text is:' + "`r`n`r`n" + $Entry.Text)
        return
    }
    Open-ItemPath -Path $Entry.Path -Label $Entry.Name
}

function Copy-EntryPath {
    param($Entry)
    if ($Entry.Type -ne 'file') {
        if (Set-ClipText -Text $Entry.Text) {
            Show-Info 'Quick Paste' ('Copied the text of "' + $Entry.Name + '" to the clipboard.')
        }
        return
    }
    if (-not (Set-ClipText -Text $Entry.Path)) {
        Show-Info 'Quick Paste' 'The clipboard is busy. Another program is holding it. Try again in a moment.'
        return
    }
    Show-Info 'Quick Paste' ('Copied the path of "' + $Entry.Name + '" as text:' + "`r`n`r`n" + $Entry.Path +
        "`r`n`r`nPaste it into a website's upload box or a Save dialog with Control V.")
}

function Show-EntryPreview {
    param($Entry)
    $lines = @()
    $lines += 'Name: ' + $Entry.Name
    if ($Entry.Category) { $lines += 'Category: ' + $Entry.Category }
    if ($Entry.Type -eq 'file') {
        $lines += 'Type: file'
        $lines += 'Path: ' + $Entry.Path
        if (Test-Path -LiteralPath $Entry.Path) { $lines += 'The file is there.' }
        else { $lines += 'The file is MISSING at that path.' }
        if (@($Entry.AllowedApps).Count -gt 0) {
            $lines += 'Allowed apps: ' + (@($Entry.AllowedApps) -join ', ')
        }
    }
    else {
        $lines += 'Type: text'
        $lines += ''
        $lines += $Entry.Text
    }
    Show-Info ('Quick Paste - ' + $Entry.Name) ($lines -join "`r`n")
}

# ---------------------------------------------------------------------------
# Add, edit, delete an entry
# ---------------------------------------------------------------------------
function Show-EntryForm {
    param($Entry)   # $null means a new entry

    $isNew = $true
    if ($Entry) { $isNew = $false }

    $f = New-Object System.Windows.Forms.Form
    if ($isNew -or -not $Entry.Name) { $f.Text = 'Quick Paste - new entry' }
    else { $f.Text = 'Quick Paste - edit ' + $Entry.Name }
    $f.Width = 640
    $f.Height = 560
    $f.StartPosition = 'CenterScreen'
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false
    $f.MinimizeBox = $false
    $f.ShowInTaskbar = $false
    if ($script:Form) { $f.Font = $script:Form.Font }

    $lblName = New-Object System.Windows.Forms.Label
    $lblName.Text = 'Name'
    $lblName.SetBounds(16, 16, 560, 20)
    $f.Controls.Add($lblName)

    $txtName = New-Object System.Windows.Forms.TextBox
    $txtName.SetBounds(16, 38, 560, 26)
    $txtName.AccessibleName = 'Name of the entry'
    $txtName.TabIndex = 0
    $f.Controls.Add($txtName)

    $lblCat = New-Object System.Windows.Forms.Label
    $lblCat.Text = 'Category, for example ID cards, Certificates, Bank. Leave empty if you do not want one.'
    $lblCat.SetBounds(16, 72, 560, 20)
    $f.Controls.Add($lblCat)

    $cmbCat = New-Object System.Windows.Forms.ComboBox
    $cmbCat.SetBounds(16, 94, 300, 26)
    $cmbCat.DropDownStyle = 'DropDown'
    $cmbCat.AccessibleName = 'Category'
    $cmbCat.TabIndex = 1
    foreach ($c in (Get-Categories)) { [void]$cmbCat.Items.Add($c) }
    $f.Controls.Add($cmbCat)

    $rbText = New-Object System.Windows.Forms.RadioButton
    $rbText.Text = 'A text snippet'
    $rbText.SetBounds(16, 136, 200, 24)
    $rbText.TabIndex = 2
    $f.Controls.Add($rbText)

    $rbFile = New-Object System.Windows.Forms.RadioButton
    $rbFile.Text = 'A file on this computer'
    $rbFile.SetBounds(230, 136, 300, 24)
    $rbFile.TabIndex = 3
    $f.Controls.Add($rbFile)

    $lblText = New-Object System.Windows.Forms.Label
    $lblText.Text = 'Text. Several lines are fine.'
    $lblText.SetBounds(16, 168, 560, 20)
    $f.Controls.Add($lblText)

    $txtText = New-Object System.Windows.Forms.TextBox
    $txtText.Multiline = $true
    $txtText.ScrollBars = 'Vertical'
    $txtText.AcceptsReturn = $true
    $txtText.SetBounds(16, 190, 560, 170)
    $txtText.AccessibleName = 'Text of the entry'
    $txtText.TabIndex = 4
    $f.Controls.Add($txtText)

    $lblPath = New-Object System.Windows.Forms.Label
    $lblPath.Text = 'File path'
    $lblPath.SetBounds(16, 372, 560, 20)
    $f.Controls.Add($lblPath)

    $txtPath = New-Object System.Windows.Forms.TextBox
    $txtPath.SetBounds(16, 394, 450, 26)
    $txtPath.AccessibleName = 'Path of the file'
    $txtPath.TabIndex = 5
    $f.Controls.Add($txtPath)

    $btnBrowse = New-Object System.Windows.Forms.Button
    $btnBrowse.Text = 'Browse'
    $btnBrowse.SetBounds(474, 392, 100, 30)
    $btnBrowse.TabIndex = 6
    $f.Controls.Add($btnBrowse)

    $btnSave = New-Object System.Windows.Forms.Button
    $btnSave.Text = 'Save'
    $btnSave.SetBounds(360, 470, 100, 32)
    $btnSave.TabIndex = 7
    $f.Controls.Add($btnSave)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancel'
    $btnCancel.SetBounds(474, 470, 100, 32)
    $btnCancel.TabIndex = 8
    $f.Controls.Add($btnCancel)

    $f.AcceptButton = $btnSave
    $f.CancelButton = $btnCancel

    if ($isNew) {
        $rbText.Checked = $true
    }
    else {
        $txtName.Text = $Entry.Name
        $cmbCat.Text = $Entry.Category
        if ($Entry.Type -eq 'file') {
            $rbFile.Checked = $true
            $txtPath.Text = $Entry.Path
        }
        else {
            $rbText.Checked = $true
            $txtText.Text = $Entry.Text
        }
    }

    $btnBrowse.Add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = 'Pick the file for this entry'
        $dlg.CheckFileExists = $true
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            $txtPath.Text = $dlg.FileName
            if (-not $txtName.Text) {
                $txtName.Text = [System.IO.Path]::GetFileNameWithoutExtension($dlg.FileName)
            }
            $rbFile.Checked = $true
        }
    })

    $script:DlgResult = $null

    $btnSave.Add_Click({
        $name = $txtName.Text.Trim()
        if (-not $name) {
            Show-Info 'Quick Paste' 'The entry needs a name. Type a name and press Save again.'
            $txtName.Focus()
            return
        }
        if ($rbFile.Checked) {
            $p = $txtPath.Text.Trim()
            if (-not $p) {
                Show-Info 'Quick Paste' 'This is a file entry, so it needs a file path. Press Browse and pick the file.'
                $btnBrowse.Focus()
                return
            }
            if (-not (Test-Path -LiteralPath $p)) {
                $go = Show-Ask -Title 'Quick Paste' -Text ('That file is not there:' + "`r`n`r`n" + $p +
                    "`r`n`r`nSave it anyway? Yes keeps the path so you can fix it later.")
                if (-not $go) { $txtPath.Focus(); return }
            }
        }
        else {
            if (-not $txtText.Text.Trim()) {
                Show-Info 'Quick Paste' 'This is a text entry, so it needs some text. Type the text and press Save again.'
                $txtText.Focus()
                return
            }
        }
        $script:DlgResult = 'save'
        $f.Close()
    })

    $btnCancel.Add_Click({
        $script:DlgResult = 'cancel'
        $f.Close()
    })

    $script:EntryFormFocus = $txtName
    $f.Add_Shown({
        param($s, $ev)
        if ($script:EntryFormFocus) { $s.ActiveControl = $script:EntryFormFocus }
        $s.Activate()
        [void][QpNative]::SetForegroundWindow($s.Handle)
    })

    [void]$f.ShowDialog()
    $script:EntryFormFocus = $null

    if ($script:DlgResult -ne 'save') { return $null }

    $type = 'text'
    if ($rbFile.Checked) { $type = 'file' }

    $entryText = ''
    if ($type -eq 'text') { $entryText = $txtText.Text }

    $entryPath = ''
    if ($type -eq 'file') { $entryPath = $txtPath.Text.Trim() }

    if ($isNew) {
        $e = New-EntryObject -Name $txtName.Text.Trim() -Category $cmbCat.Text.Trim() -Type $type `
            -Text $entryText -Path $entryPath -LastUsed '' -AllowedApps @()
        $script:Entries = @($script:Entries) + $e
        Save-Store
        return $e
    }

    $Entry.Name = $txtName.Text.Trim()
    $Entry.Category = $cmbCat.Text.Trim()
    if ($type -ne $Entry.Type) { $Entry.AllowedApps = @() }
    $Entry.Type = $type
    $Entry.Text = $entryText
    $Entry.Path = $entryPath
    Save-Store
    return $Entry
}

function Add-NewEntry {
    $e = Show-EntryForm -Entry $null
    if ($e) {
        $script:Filter = ''
        Update-List
        Speak ('Saved ' + $e.Name)
    }
}

function Edit-SelectedEntry {
    if ($script:Mode -ne 'entries') { return }
    $e = Get-SelectedEntry
    if (-not $e) { return }
    [void](Show-EntryForm -Entry $e)
    Update-List
}

function Delete-SelectedEntry {
    if ($script:Mode -ne 'entries') { return }
    $e = Get-SelectedEntry
    if (-not $e) { return }
    if (-not (Show-Ask -Title 'Quick Paste' -Text ('Delete "' + $e.Name + '" from the list?' +
        "`r`n`r`n" + 'The file itself stays where it is. Only the entry is removed.'))) {
        return
    }
    $script:Entries = @($script:Entries | Where-Object { $_.Id -ne $e.Id })
    Save-Store
    Update-List
    Speak ('Deleted ' + $e.Name)
}

function Save-ClipboardAsEntry {
    $prefillType = 'text'
    $prefillText = ''
    $prefillPath = ''

    try {
        if ([System.Windows.Forms.Clipboard]::ContainsFileDropList()) {
            $files = [System.Windows.Forms.Clipboard]::GetFileDropList()
            if ($files.Count -gt 0) {
                $prefillType = 'file'
                $prefillPath = $files[0]
            }
        }
        elseif ([System.Windows.Forms.Clipboard]::ContainsText()) {
            $prefillText = [System.Windows.Forms.Clipboard]::GetText()
        }
    }
    catch {
        Show-Info 'Quick Paste' 'The clipboard could not be read. Another program may be holding it. Try again.'
        return
    }

    if ($prefillType -eq 'text' -and -not $prefillText) {
        Show-Info 'Quick Paste' ('The clipboard is empty, so there is nothing to save.' +
            "`r`n`r`n" + 'Copy something first, then press Control Alt S.')
        return
    }

    $draft = New-EntryObject -Name '' -Category '' -Type $prefillType -Text $prefillText -Path $prefillPath -LastUsed '' -AllowedApps @()
    if ($prefillType -eq 'file') { $draft.Name = [System.IO.Path]::GetFileNameWithoutExtension($prefillPath) }

    $e = Show-EntryForm -Entry $draft
    if ($e) {
        if (-not (@($script:Entries) | Where-Object { $_.Id -eq $e.Id })) {
            $script:Entries = @($script:Entries) + $e
            Save-Store
        }
        $script:Filter = ''
        Update-List
        Speak ('Saved ' + $e.Name)
    }
}

# ---------------------------------------------------------------------------
# Backup: two kinds, chosen when you export
# ---------------------------------------------------------------------------
function Get-BackupKeys {
    param([string]$Password, [byte[]]$Salt)
    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($Password, $Salt, 200000, [System.Security.Cryptography.HashAlgorithmName]::SHA256)
    try {
        $bytes = $kdf.GetBytes(64)
        return @{ Enc = [byte[]]$bytes[0..31]; Mac = [byte[]]$bytes[32..63] }
    }
    finally { $kdf.Dispose() }
}

function Protect-BackupFile {
    # Layout: "QPZ1", salt 16, iv 16, AES-256 data, HMAC-SHA256 32.
    param([string]$Source, [byte[]]$Plain, [string]$Destination, [string]$Password)
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $salt = New-Object byte[] 16
    $iv = New-Object byte[] 16
    $rng.GetBytes($salt)
    $rng.GetBytes($iv)
    $keys = Get-BackupKeys -Password $Password -Salt $salt
    $aes = [System.Security.Cryptography.Aes]::Create()
    if ($Plain) { $plain = $Plain } else { $plain = [System.IO.File]::ReadAllBytes($Source) }
    $data = $aes.CreateEncryptor($keys.Enc, $iv).TransformFinalBlock($plain, 0, $plain.Length)
    $ms = New-Object System.IO.MemoryStream
    foreach ($part in @([System.Text.Encoding]::ASCII.GetBytes('QPZ1'), $salt, $iv, $data)) { $ms.Write($part, 0, $part.Length) }
    $hmac = New-Object System.Security.Cryptography.HMACSHA256(,$keys.Mac)
    $tag = $hmac.ComputeHash($ms.ToArray())
    $ms.Write($tag, 0, $tag.Length)
    [System.IO.File]::WriteAllBytes($Destination, $ms.ToArray())
}

function Unprotect-BackupFile {
    # Returns $false for a wrong password or a damaged file.
    param([string]$Source, [string]$Destination, [string]$Password)
    $all = [System.IO.File]::ReadAllBytes($Source)
    if ($all.Length -lt 84) { return $false }
    $salt = New-Object byte[] 16
    $iv = New-Object byte[] 16
    [Array]::Copy($all, 4, $salt, 0, 16)
    [Array]::Copy($all, 20, $iv, 0, 16)
    $keys = Get-BackupKeys -Password $Password -Salt $salt
    $hmac = New-Object System.Security.Cryptography.HMACSHA256(,$keys.Mac)
    $tag = $hmac.ComputeHash($all, 0, $all.Length - 32)
    $diff = 0
    for ($i = 0; $i -lt 32; $i++) { $diff = $diff -bor ($tag[$i] -bxor $all[$all.Length - 32 + $i]) }
    if ($diff -ne 0) { return $false }
    $aes = [System.Security.Cryptography.Aes]::Create()
    $plain = $aes.CreateDecryptor($keys.Enc, $iv).TransformFinalBlock($all, 36, $all.Length - 68)
    [System.IO.File]::WriteAllBytes($Destination, $plain)
    return $true
}

function Test-LockedBackup {
    param([string]$Path)
    $fs = [System.IO.File]::OpenRead($Path)
    try {
        $head = New-Object byte[] 4
        if ($fs.Read($head, 0, 4) -ne 4) { return $false }
        return ([System.Text.Encoding]::ASCII.GetString($head) -ceq 'QPZ1')
    }
    finally { $fs.Dispose() }
}

function Show-Password {
    param([string]$Prompt)
    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'Quick Paste - password'
    $f.Width = 560
    $f.Height = 210
    $f.StartPosition = 'CenterScreen'
    $f.FormBorderStyle = 'FixedDialog'
    $f.ShowInTaskbar = $false
    $f.TopMost = $true
    if ($script:Form) { $f.Font = $script:Form.Font }
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = $Prompt
    $lbl.SetBounds(16, 12, 510, 24)
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.SetBounds(16, 44, 510, 26)
    $tb.UseSystemPasswordChar = $true
    $tb.AccessibleName = $Prompt
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'OK'
    $ok.SetBounds(310, 100, 100, 32)
    $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Cancel'
    $cancel.SetBounds(426, 100, 100, 32)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $f.Controls.AddRange([System.Windows.Forms.Control[]]@($tb, $lbl, $ok, $cancel))
    $f.AcceptButton = $ok
    $f.CancelButton = $cancel
    $f.ActiveControl = $tb
    try {
        if ($f.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
        return $tb.Text
    }
    finally { $f.Dispose() }
}

function Export-Backup {
    $ask = New-Object System.Windows.Forms.Form
    $ask.Text = 'Quick Paste - backup'
    $ask.Width = 560
    $ask.Height = 310
    $ask.StartPosition = 'CenterScreen'
    $ask.FormBorderStyle = 'FixedDialog'
    $ask.MaximizeBox = $false
    $ask.MinimizeBox = $false
    $ask.ShowInTaskbar = $false
    if ($script:Form) { $ask.Font = $script:Form.Font }

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = 'Three kinds of backup. Choose one.'
    $lbl.SetBounds(16, 16, 500, 40)
    $ask.Controls.Add($lbl)

    $b1 = New-Object System.Windows.Forms.Button
    $b1.Text = 'Names and paths only'
    $b1.SetBounds(16, 60, 500, 40)
    $b1.TabIndex = 0
    $ask.Controls.Add($b1)

    $b2 = New-Object System.Windows.Forms.Button
    $b2.Text = 'Names, paths and copies of the files'
    $b2.SetBounds(16, 108, 500, 40)
    $b2.TabIndex = 1
    $ask.Controls.Add($b2)

    $b4 = New-Object System.Windows.Forms.Button
    $b4.Text = 'Everything, locked with a password'
    $b4.SetBounds(16, 156, 500, 40)
    $b4.TabIndex = 2
    $ask.Controls.Add($b4)
    $b4.Add_Click({ $script:ExportKind = 'locked'; $ask.Close() })

    $b3 = New-Object System.Windows.Forms.Button
    $b3.Text = 'Cancel'
    $b3.SetBounds(16, 206, 500, 32)
    $b3.TabIndex = 3
    $ask.Controls.Add($b3)

    $script:ExportKind = ''
    $b1.Add_Click({ $script:ExportKind = 'list'; $ask.Close() })
    $b2.Add_Click({ $script:ExportKind = 'full'; $ask.Close() })
    $b3.Add_Click({ $script:ExportKind = ''; $ask.Close() })
    $ask.CancelButton = $b3
    $ask.ActiveControl = $b1

    [void]$ask.ShowDialog()
    if (-not $script:ExportKind) { return }

    $locked = ($script:ExportKind -eq 'locked')
    $full = ($locked -or $script:ExportKind -eq 'full')
    $password = ''
    if ($locked) {
        $password = Show-Password -Prompt 'Password for this backup, at least 8 characters'
        if ($null -eq $password) { return }
        if ($password.Length -lt 8) { Show-Info 'Quick Paste' 'The password needs at least 8 characters. No backup was made.'; return }
        $again = Show-Password -Prompt 'Type the same password again'
        if ($password -cne $again) { Show-Info 'Quick Paste' 'The two passwords differ. No backup was made.'; return }
    }

    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Title = 'Where to save the backup'
    $ext = 'zip'
    if ($locked) { $ext = 'qpz' }
    $dlg.Filter = 'Quick Paste backup (*.' + $ext + ')|*.' + $ext
    $dlg.FileName = 'QuickPaste-backup-' + (Get-Date).ToString('yyyy-MM-dd-HHmm') + '.' + $ext
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $zipPath = $dlg.FileName

    $tmp = Join-Path $env:TEMP ('QuickPaste-export-' + [guid]::NewGuid().ToString())
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null

    try {
        $rows = @()
        $missing = @()
        $n = 0
        foreach ($e in @($script:Entries)) {
            $n++
            $row = [ordered]@{
                name        = $e.Name
                category    = $e.Category
                type        = $e.Type
                text        = $e.Text
                path        = $e.Path
                baseName    = ''
                zipName     = ''
                lastUsed    = $e.LastUsed
                shortcut    = $e.Shortcut
                private     = [bool]$e.Private
                allowedApps = @($e.AllowedApps)
            }
            if ($e.Type -eq 'file' -and $e.Path) {
                $row.baseName = Get-BaseName -Path $e.Path
                if ($full) {
                    if (Test-Path -LiteralPath $e.Path) {
                        $safe = ($row.baseName -replace '[\\/:*?"<>|]', '_')
                        $zipName = ('files/{0:D3}_{1}' -f $n, $safe)
                        $dir = Join-Path $tmp 'files'
                        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                        $dest = Join-Path $tmp ('files\{0:D3}_{1}' -f $n, $safe)
                        Copy-Item -LiteralPath $e.Path -Destination $dest -Force
                        $row.zipName = ($zipName -replace '/', '\')
                    }
                    else {
                        $missing += $e.Name
                    }
                }
            }
            $rows += $row
        }

        $doc = [ordered]@{
            app      = 'QuickPaste'
            version  = 2
            kind     = $(if ($full) { 'full' } else { 'list' })
            exported = (Get-Date).ToString('o')
            note     = 'Names, categories and paths. Text snippets are inside as plain text, so keep this file to yourself.'
            entries  = $rows
            pins     = @($script:Pins)
            reminders = @($script:Reminders)
        }
        $jsonPath = Join-Path $tmp 'entries.json'
        $json = ConvertTo-Json -InputObject $doc -Depth 8
        [System.IO.File]::WriteAllText($jsonPath, $json, (New-Object System.Text.UTF8Encoding($false)))

        if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
        if ($locked) {
            # The zip is built in memory and encrypted from there, so the
            # unprotected copy never lands on the disk at all.
            $mem = New-Object System.IO.MemoryStream
            try {
                $zip = New-Object System.IO.Compression.ZipArchive($mem, [System.IO.Compression.ZipArchiveMode]::Create, $true)
                try {
                    foreach ($f in @(Get-ChildItem -LiteralPath $tmp -Recurse -File)) {
                        $rel = $f.FullName.Substring($tmp.Length + 1).Replace('\', '/')
                        $entry = $zip.CreateEntry($rel)
                        $es = $entry.Open()
                        try {
                            $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
                            $es.Write($bytes, 0, $bytes.Length)
                        }
                        finally { $es.Dispose() }
                    }
                }
                finally { $zip.Dispose() }
                Protect-BackupFile -Plain $mem.ToArray() -Destination $zipPath -Password $password
            }
            finally { $mem.Dispose() }
        }
        else { [System.IO.Compression.ZipFile]::CreateFromDirectory($tmp, $zipPath) }

        $msg = 'Backup saved:' + "`r`n`r`n" + $zipPath
        if ($full) { $msg += "`r`n`r`n" + 'It holds the list and copies of the files.' }
        else { $msg += "`r`n`r`n" + 'It holds only the names and the paths. On another computer the files must be put back at the same paths.' }
        if (@($missing).Count -gt 0) {
            $msg += "`r`n`r`n" + 'These files were missing, so no copy was made:' + "`r`n" + ((@($missing) | ForEach-Object { '- ' + $_ }) -join "`r`n")
        }
        if ($locked) { $msg += "`r`n`r`n" + 'It is locked with your password. If you forget the password, it cannot be opened.' }
        else { $msg += "`r`n`r`n" + 'Keep it to yourself. It is a normal zip, not locked with a password.' }
        Show-Info 'Quick Paste - backup saved' $msg
    }
    catch {
        Show-Info 'Quick Paste' ('The backup did not finish:' + "`r`n`r`n" + $_.Exception.Message)
    }
    finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Get-SafeFileName {
    # A name from a backup must be a plain file name, never a path.
    param([string]$Name)
    $leaf = (Get-BaseName -Path $Name) -replace '[\\/:*?"<>|\x00-\x1F]', '_'
    $leaf = $leaf.TrimEnd([char[]]@(' ', '.'))
    if (-not $leaf) { return 'file-from-backup' }
    return $leaf
}

function Test-InsideFolder {
    param([string]$Path, [string]$Folder)
    $full = [System.IO.Path]::GetFullPath($Path)
    $root = [System.IO.Path]::GetFullPath($Folder).TrimEnd([System.IO.Path]::DirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
    return $full.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)
}

function Import-Backup {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = 'Pick the Quick Paste backup zip'
    $dlg.Filter = 'Quick Paste backup (*.zip;*.qpz)|*.zip;*.qpz|All files (*.*)|*.*'
    $dlg.CheckFileExists = $true
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $zipPath = $dlg.FileName

    $tmp = Join-Path $env:TEMP ('QuickPaste-import-' + [guid]::NewGuid().ToString())
    try {
        New-Item -ItemType Directory -Path $tmp -Force | Out-Null
        if (Test-LockedBackup -Path $zipPath) {
            $password = Show-Password -Prompt 'Password of this backup'
            if ($null -eq $password) { return }
            $plainZip = $tmp + '.zip'
            try {
                if (-not (Unprotect-BackupFile -Source $zipPath -Destination $plainZip -Password $password)) {
                    Show-Info 'Quick Paste' 'Wrong password, or the file is damaged. Nothing was imported.'
                    return
                }
                [System.IO.Compression.ZipFile]::ExtractToDirectory($plainZip, $tmp)
            }
            finally { if (Test-Path -LiteralPath $plainZip) { Remove-Item -LiteralPath $plainZip -Force } }
        }
        else { [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $tmp) }

        $jsonPath = Join-Path $tmp 'entries.json'
        if (-not (Test-Path -LiteralPath $jsonPath)) {
            Show-Info 'Quick Paste' 'That zip does not have entries.json in it, so it is not a Quick Paste backup.'
            return
        }
        $doc = ConvertFrom-Json ([System.IO.File]::ReadAllText($jsonPath, [System.Text.Encoding]::UTF8))
        $rows = @($doc.entries)
        if (@($rows).Count -eq 0 -and -not $doc.pins -and -not $doc.reminders) {
            Show-Info 'Quick Paste' 'That backup has no entries in it.'
            return
        }

        $hasFiles = @($rows | Where-Object { $_.zipName }).Count -gt 0
        $destFolder = ''
        if ($hasFiles) {
            $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
            $fbd.Description = 'Where should the files from the backup be put?'
            $fbd.SelectedPath = (Join-Path $env:USERPROFILE 'Documents')
            if ($fbd.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
            $destFolder = Join-Path $fbd.SelectedPath 'Quick Paste Files'
            if (-not (Test-Path -LiteralPath $destFolder)) {
                New-Item -ItemType Directory -Path $destFolder -Force | Out-Null
            }
        }

        $added = 0
        $skipped = 0
        $missing = @()

        foreach ($r in $rows) {
            $name = [string]$r.name
            if (-not $name) { continue }
            if (@($script:Entries) | Where-Object { $_.Name -eq $name }) {
                $skipped++
                continue
            }

            $type = 'text'
            if ([string]$r.type -eq 'file') { $type = 'file' }

            $path = [string]$r.path
            if ($type -eq 'file' -and $r.zipName) {
                $src = Join-Path $tmp ([string]$r.zipName)
                # Only files that came out of this zip may be copied.
                $path = ''
                if ((Test-InsideFolder -Path $src -Folder (Join-Path $tmp 'files')) -and (Test-Path -LiteralPath $src -PathType Leaf)) {
                    $baseName = [string]$r.baseName
                    if (-not $baseName) { $baseName = Get-BaseName -Path $src }
                    $baseName = Get-SafeFileName -Name $baseName
                    $target = Join-Path $destFolder $baseName
                    $stem = [System.IO.Path]::GetFileNameWithoutExtension($baseName)
                    $ext = [System.IO.Path]::GetExtension($baseName)
                    $k = 1
                    while (Test-Path -LiteralPath $target) {
                        $target = Join-Path $destFolder ($stem + ' (from backup ' + $k + ')' + $ext)
                        $k++
                    }
                    Copy-Item -LiteralPath $src -Destination $target
                    $path = $target
                }
            }

            $e = New-EntryObject -Name $name -Category $r.category -Type $type -Text $r.text `
                -Path $path -LastUsed $r.lastUsed -AllowedApps @() -Private $r.private
            # Keep the backup's shortcut only if that number is still free here.
            $want = [string]$r.shortcut
            if ($want -match '^[1-9]$' -and -not (Get-ShortcutEntry -Number $want)) { $e.Shortcut = $want }
            $script:Entries = @($script:Entries) + $e
            $added++

            if ($type -eq 'file') {
                if (-not $path) { $missing += $name + ' (no file path in the backup)' }
                elseif (-not (Test-Path -LiteralPath $path)) { $missing += $name + ' (' + $path + ')' }
            }
        }

        foreach ($p in @($doc.pins)) {
            if ($p -and ($script:Pins -cnotcontains $p)) { $script:Pins = @($script:Pins) + [string]$p }
        }
        foreach ($m in @($doc.reminders)) {
            if ($m -and -not (@($script:Reminders) | Where-Object { $_.Id -eq $m.Id })) { $script:Reminders = @($script:Reminders) + $m }
        }

        Save-Store
        $script:Filter = ''
        $script:Category = ''
        Update-List

        $msg = 'Imported ' + $added + ' entries.'
        if ($skipped -gt 0) { $msg += "`r`n" + $skipped + ' were skipped because an entry with that name is already here.' }
        if (@($missing).Count -gt 0) {
            $msg += "`r`n`r`n" + 'These entries have no file on this computer yet. Open each one with Control Shift E and point it at the file:' + "`r`n" + ((@($missing) | ForEach-Object { '- ' + $_ }) -join "`r`n")
        }
        Show-Info 'Quick Paste - import' $msg
    }
    catch {
        Show-Info 'Quick Paste' ('The import did not finish:' + "`r`n`r`n" + $_.Exception.Message)
    }
    finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# ---------------------------------------------------------------------------
# Start with Windows
# ---------------------------------------------------------------------------
function Get-StartupShortcutPath {
    return (Join-Path ([Environment]::GetFolderPath('Startup')) 'Quick Paste.lnk')
}

function Get-InstalledLauncher {
    $p = Join-Path $script:InstallDir 'QuickPaste.cmd'
    if (Test-Path -LiteralPath $p) { return $p }
    return ''
}

function Set-StartupShortcut {
    $lnk = Get-StartupShortcutPath
    $target = Get-InstalledLauncher
    try {
        $shell = New-Object -ComObject WScript.Shell
        $sc = $shell.CreateShortcut($lnk)
        if ($target) {
            $sc.TargetPath = $target
            $sc.WorkingDirectory = $script:InstallDir
        }
        else {
            $here = $script:ScriptPath
            if (-not $here) { $here = Join-Path $PSScriptRoot 'QuickPaste.ps1' }
            $sc.TargetPath = (Join-Path $PSHOME 'powershell.exe')
            $sc.Arguments = '-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $here + '"'
            $sc.WorkingDirectory = $PSScriptRoot
        }
        $sc.WindowStyle = 7
        $sc.Description = 'Quick Paste'
        $sc.Save()
        return $true
    }
    catch { return $false }
}

function Remove-StartupShortcut {
    $lnk = Get-StartupShortcutPath
    try {
        if (Test-Path -LiteralPath $lnk) { Remove-Item -LiteralPath $lnk -Force }
        return $true
    }
    catch { return $false }
}

function Ensure-Startup {
    # First run: start with Windows without being asked, and say so.
    # Once you have turned it off, it stays off.
    if (-not $script:Settings.StartWithWindows) { return }
    if (Test-Path -LiteralPath (Get-StartupShortcutPath)) { return }
    if (Set-StartupShortcut) {
        Speak 'Quick Paste will start with Windows from now on.'
    }
}

function Toggle-Startup {
    if (Test-Path -LiteralPath (Get-StartupShortcutPath)) {
        if (-not (Remove-StartupShortcut)) {
            Show-Info 'Quick Paste' 'Windows would not remove the startup shortcut.'
            return
        }
        $script:Settings.StartWithWindows = $false
        Save-Store
        Speak 'Quick Paste will not start with Windows any more.'
        Show-Info 'Quick Paste' 'Done. Quick Paste will not start with Windows any more. Press Control Shift A to turn it back on.'
    }
    else {
        if (Set-StartupShortcut) {
            $script:Settings.StartWithWindows = $true
            Save-Store
            Speak 'Quick Paste will start with Windows from now on.'
            Show-Info 'Quick Paste' 'Done. Quick Paste will start with Windows from now on. Press Control Shift A again to stop that.'
        }
        else {
            Show-Info 'Quick Paste' 'Windows would not make the startup shortcut.'
        }
    }
}

# ---------------------------------------------------------------------------
# Battery alarm
# ---------------------------------------------------------------------------
function Get-ListLetters {
    if ($script:Settings -and ([string]$script:Settings.ListLetters) -eq 'run') { return 'run' }
    return 'filter'
}

function Get-ListLettersWord {
    if ((Get-ListLetters) -eq 'run') { return 'Run' }
    return 'Filter'
}

function Toggle-ListLetters {
    if ((Get-ListLetters) -eq 'run') {
        $script:Settings.ListLetters = 'filter'
        Speak 'Letters in the list filter entries. Type to search.'
    }
    else {
        $script:Settings.ListLetters = 'run'
        Speak 'Letters in the list run menu commands. To search instead, start with a slash.'
    }
    Save-Store
    Update-Title
}

function Get-AlarmWav {
    # A short bell as a WAV in memory: no file, no dependency on the Windows
    # sound scheme, so it is heard even with every screen reader switched off.
    $rate = 22050
    $n = [int]($rate * 0.6)
    $data = New-Object byte[] ($n * 2)
    for ($i = 0; $i -lt $n; $i++) {
        $t = $i / $rate
        $env = [math]::Exp(-5.5 * $t)
        $v = [math]::Sin(2 * [math]::PI * 880 * $t) + 0.55 * [math]::Sin(2 * [math]::PI * 1760 * $t)
        $s = [int](11000 * $env * $v)
        if ($s -gt 32767) { $s = 32767 }
        if ($s -lt -32768) { $s = -32768 }
        $b = [System.BitConverter]::GetBytes([int16]$s)
        $data[2 * $i] = $b[0]
        $data[2 * $i + 1] = $b[1]
    }
    $stream = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($stream)
    $bw.Write([char[]]'RIFF')
    $bw.Write([int](36 + $data.Length))
    $bw.Write([char[]]'WAVE')
    $bw.Write([char[]]'fmt ')
    $bw.Write([int]16)
    $bw.Write([int16]1)
    $bw.Write([int16]1)
    $bw.Write([int]$rate)
    $bw.Write([int]($rate * 2))
    $bw.Write([int16]2)
    $bw.Write([int16]16)
    $bw.Write([char[]]'data')
    $bw.Write([int]$data.Length)
    $bw.Write($data)
    $bw.Flush()
    return $stream.ToArray()
}

function Get-AlarmSound {
    if ($script:AlarmPlayer) { return $script:AlarmPlayer }
    $bytes = Get-AlarmWav
    $stream = New-Object System.IO.MemoryStream(, $bytes)
    $script:AlarmStream = $stream
    $script:AlarmPlayer = New-Object System.Media.SoundPlayer($stream)
    return $script:AlarmPlayer
}

function Test-AlarmWanted {
    param([string]$Kind)
    if (-not $script:Settings -or -not $script:Settings.BatteryAlarm) { return $false }
    $b = Get-BatteryInfo
    if (-not $b.Has -or $b.Percent -lt 0) { return $false }
    if ($Kind -eq 'full') { return ($b.OnAc -and ($b.Percent -ge [int]$script:Settings.FullPercent)) }
    if ($Kind -eq 'low') { return ((-not $b.OnAc) -and ($b.Percent -le [int]$script:Settings.LowPercent)) }
    return $false
}

function Start-AlarmRing {
    # Ring now, then keep ringing at the interval until the charger moves.
    param([string]$Kind, [int]$Minutes = 10)
    if ($Minutes -lt 1) { $Minutes = 10 }
    $script:AlarmKind = $Kind
    $script:AlarmMinutes = $Minutes
    $script:AlarmRingsLeft = 4
    $script:AlarmNextRing = Get-Date
}

function Stop-AlarmRing {
    if (-not $script:AlarmKind -and $script:AlarmRingsLeft -le 0) { return }
    $script:AlarmKind = ''
    $script:AlarmRingsLeft = 0
    $script:AlarmNextRing = $null
    try { if ($script:AlarmPlayer) { $script:AlarmPlayer.Stop() } } catch { }
}

function Check-AlarmRing {
    if (-not $script:AlarmKind) { return }
    # The moment the charger moves, the ringing stops.
    if (-not (Test-AlarmWanted -Kind $script:AlarmKind)) { Stop-AlarmRing; return }
    $now = Get-Date
    if ($script:AlarmNextRing -and $now -lt $script:AlarmNextRing) { return }
    # A new burst of four, whether this is the first one or the tenth.
    if ($script:AlarmRingsLeft -le 0) { $script:AlarmRingsLeft = 4 }
    # One bell at a time: whatever is sounding is stopped, then it sounds once.
    try {
        if (-not $script:AlarmPlayer) { [void](Get-AlarmSound) }
        $script:AlarmPlayer.Stop()
        $script:AlarmPlayer.Play()
    }
    catch {
        try { [System.Media.SystemSounds]::Exclamation.Play() } catch { }
    }
    $script:AlarmRingsLeft = $script:AlarmRingsLeft - 1
    if ($script:AlarmRingsLeft -gt 0) { $script:AlarmNextRing = $now.AddMilliseconds(950) }
    else { $script:AlarmNextRing = $now.AddMinutes($script:AlarmMinutes) }
}

function Get-BatteryInfo {
    $ps = [System.Windows.Forms.SystemInformation]::PowerStatus
    $has = $true
    if ($ps.BatteryChargeStatus -band [System.Windows.Forms.BatteryChargeStatus]::NoSystemBattery) { $has = $false }
    $pct = [int][math]::Round([double]$ps.BatteryLifePercent * 100)
    if ($pct -gt 100 -or $pct -lt 0) { $pct = -1 }
    $onAc = ($ps.PowerLineStatus -eq [System.Windows.Forms.PowerLineStatus]::Online)
    return [pscustomobject]@{ Has = $has; Percent = $pct; OnAc = $onAc }
}

function Speak-BatteryStatus {
    $b = Get-BatteryInfo
    if (-not $b.Has) { Speak 'This computer says it has no battery.'; return }
    if ($b.Percent -lt 0) { Speak 'Windows is not saying what the battery level is.'; return }
    $line = 'Battery is at ' + $b.Percent + ' percent'
    if ($b.OnAc) { $line = $line + ', and the charger is plugged in.' }
    else { $line = $line + ', on battery.' }
    Speak $line
}

function Show-BatteryBox {
    # Not modal, so reminders and the timer box still appear while it is open.
    param([string]$Text)
    if ($script:BatteryBox -and -not $script:BatteryBox.IsDisposed) { $script:BatteryBox.Close() }
    $box = New-Object System.Windows.Forms.Form
    $box.Text = 'Quick Paste - battery'
    $box.TopMost = $true
    $box.StartPosition = 'CenterScreen'
    $box.FormBorderStyle = 'FixedDialog'
    $box.MaximizeBox = $false
    $box.MinimizeBox = $false
    $box.ClientSize = New-Object System.Drawing.Size(420, 120)
    $label = New-Object System.Windows.Forms.Label
    $label.Text = $Text
    $label.SetBounds(16, 16, 388, 50)
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'OK'
    $ok.AccessibleDescription = $Text
    $ok.SetBounds(316, 76, 88, 28)
    $ok.Add_Click({ param($s, $e) $s.FindForm().Close() })
    $box.Controls.Add($label)
    $box.Controls.Add($ok)
    $box.AcceptButton = $ok
    $box.CancelButton = $ok
    $script:BatteryBox = $box
    $box.Show()
    $box.Activate()
}

function Check-Battery {
    if (-not $script:Settings) { return }
    if (-not $script:Settings.BatteryAlarm) { return }

    $b = Get-BatteryInfo
    if (-not $b.Has -or $b.Percent -lt 0) { return }

    $fullAt = [int]$script:Settings.FullPercent
    $lowAt = [int]$script:Settings.LowPercent
    $every = [int]$script:Settings.RepeatMinutes
    if ($every -lt 1) { $every = 10 }
    $now = Get-Date

    if ($b.OnAc -and $b.Percent -ge $fullAt) {
        if ((-not $script:BattFullSpoken) -or (($now - $script:BattFullAt).TotalMinutes -ge $every)) {
            $script:BattFullSpoken = $true
            $script:BattFullAt = $now
            $msg = 'Battery is full at ' + $b.Percent + ' percent. Unplug the charger.'
            Start-AlarmRing -Kind 'full' -Minutes $every
            Speak $msg
            Show-BatteryBox $msg
        }
    }
    else {
        $script:BattFullSpoken = $false
    }

    if ((-not $b.OnAc) -and $b.Percent -le $lowAt) {
        if ((-not $script:BattLowSpoken) -or (($now - $script:BattLowAt).TotalMinutes -ge $every)) {
            $script:BattLowSpoken = $true
            $script:BattLowAt = $now
            $msg = 'Battery is low, ' + $b.Percent + ' percent. Plug in the charger.'
            Start-AlarmRing -Kind 'low' -Minutes $every
            Speak $msg
            Show-BatteryBox $msg
        }
    }
    else {
        $script:BattLowSpoken = $false
    }
}

function Show-BatterySettings {
    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'Quick Paste - battery alarm'
    $f.Width = 620
    $f.Height = 330
    $f.StartPosition = 'CenterScreen'
    $f.FormBorderStyle = 'FixedDialog'
    $f.MaximizeBox = $false
    $f.MinimizeBox = $false
    $f.ShowInTaskbar = $false
    if ($script:Form) { $f.Font = $script:Form.Font }

    $cbOn = New-Object System.Windows.Forms.CheckBox
    $cbOn.Text = 'Ring and speak when the battery is full, and when it is low'
    $cbOn.SetBounds(16, 16, 570, 26)
    $cbOn.Checked = [bool]$script:Settings.BatteryAlarm
    $cbOn.TabIndex = 0
    $f.Controls.Add($cbOn)

    $l1 = New-Object System.Windows.Forms.Label
    $l1.Text = 'Full at this percent'
    $l1.SetBounds(16, 56, 300, 20)
    $f.Controls.Add($l1)
    $t1 = New-Object System.Windows.Forms.TextBox
    $t1.SetBounds(16, 78, 120, 26)
    $t1.Text = [string]$script:Settings.FullPercent
    $t1.AccessibleName = 'Full at this percent'
    $t1.TabIndex = 1
    $f.Controls.Add($t1)

    $l2 = New-Object System.Windows.Forms.Label
    $l2.Text = 'Low at this percent'
    $l2.SetBounds(160, 56, 300, 20)
    $f.Controls.Add($l2)
    $t2 = New-Object System.Windows.Forms.TextBox
    $t2.SetBounds(160, 78, 120, 26)
    $t2.Text = [string]$script:Settings.LowPercent
    $t2.AccessibleName = 'Low at this percent'
    $t2.TabIndex = 2
    $f.Controls.Add($t2)

    $l3 = New-Object System.Windows.Forms.Label
    $l3.Text = 'Ring again every how many minutes'
    $l3.SetBounds(16, 116, 400, 20)
    $f.Controls.Add($l3)
    $t3 = New-Object System.Windows.Forms.TextBox
    $t3.SetBounds(16, 138, 120, 26)
    $t3.Text = [string]$script:Settings.RepeatMinutes
    $t3.AccessibleName = 'Ring again every how many minutes'
    $t3.TabIndex = 3
    $f.Controls.Add($t3)

    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = 'Save'
    $ok.SetBounds(380, 200, 100, 32)
    $ok.TabIndex = 4
    $f.Controls.Add($ok)

    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = 'Cancel'
    $cancel.SetBounds(490, 200, 100, 32)
    $cancel.TabIndex = 5
    $f.Controls.Add($cancel)

    $f.AcceptButton = $ok
    $f.CancelButton = $cancel
    $script:DlgResult = $null

    $ok.Add_Click({
        $a = 0; $b = 0; $c = 0
        if (-not [int]::TryParse($t1.Text.Trim(), [ref]$a) -or $a -lt 50 -or $a -gt 100) {
            Show-Info 'Quick Paste' 'The full percent has to be a whole number from 50 to 100.'
            $t1.Focus(); return
        }
        if (-not [int]::TryParse($t2.Text.Trim(), [ref]$b) -or $b -lt 5 -or $b -gt 50) {
            Show-Info 'Quick Paste' 'The low percent has to be a whole number from 5 to 50.'
            $t2.Focus(); return
        }
        if (-not [int]::TryParse($t3.Text.Trim(), [ref]$c) -or $c -lt 1 -or $c -gt 120) {
            Show-Info 'Quick Paste' 'Ring again every has to be a whole number of minutes from 1 to 120.'
            $t3.Focus(); return
        }
        $script:Settings.FullPercent = $a
        $script:Settings.LowPercent = $b
        $script:Settings.RepeatMinutes = $c
        $script:Settings.BatteryAlarm = [bool]$cbOn.Checked
        Save-Store
        $script:DlgResult = 'save'
        $f.Close()
    })
    $cancel.Add_Click({ $script:DlgResult = 'cancel'; $f.Close() })

    $f.Add_Shown({
        param($s, $ev)
        $s.Activate()
        [void][QpNative]::SetForegroundWindow($s.Handle)
    })

    [void]$f.ShowDialog()
    Focus-List
    if ($script:DlgResult -eq 'save') {
        if ($script:Settings.BatteryAlarm) {
            Speak ('Battery alarm saved. It rings at ' + $script:Settings.FullPercent + ' percent full, at ' + $script:Settings.LowPercent + ' percent low, and again every ' + $script:Settings.RepeatMinutes + ' minutes.')
        }
        else { Speak 'Battery alarm saved. The ringing is off.' }
    }
}

# ---------------------------------------------------------------------------
# Clipboard history
# ---------------------------------------------------------------------------
function Expand-Placeholders {
    param([string]$Text, [datetime]$Now = (Get-Date))
    return $Text.Replace('{date}', $Now.ToString('dd-MM-yyyy')).Replace('{time}', $Now.ToString('h:mm tt'))
}

function ConvertTo-CleanLine {
    param([string]$Text)
    return (($Text -replace '\s+', ' ').Trim())
}

function Check-ClipClear {
    if (-not $script:ClearAt -or (Get-Date) -lt $script:ClearAt) { return }
    $script:ClearAt = $null
    # Only if nothing else was copied in the meantime.
    try { if ([QpNative]::ClipSequence() -eq $script:ClearSeq) { [System.Windows.Forms.Clipboard]::Clear() } } catch { }
}

function Toggle-EntryPrivate {
    $e = Get-SelectedEntry
    if (-not $e -or $script:Mode -ne 'entries') { return }
    $e.Private = -not $e.Private
    Save-Store
    if ($e.Private) { Speak ($e.Name + ': the clipboard is cleared 30 seconds after pasting.') }
    else { Speak ($e.Name + ': the clipboard is left as it is.') }
}

function Paste-CleanLine {
    $v = Get-SelectedView
    if (-not $v -or $v.Kind -ne 'item') { return }
    if ($script:Mode -eq 'history') {
        Paste-PlainText -Text (ConvertTo-CleanLine $v.Data) -Label 'clipboard item'
    }
    elseif ($script:Mode -eq 'entries' -and $v.Data.Type -eq 'text') {
        # A separate copy, field by field, so the saved entry keeps its lines.
        $src = $v.Data
        $copy = New-EntryObject -Name $src.Name -Category $src.Category -Type 'text' `
            -Text (ConvertTo-CleanLine $src.Text) -Path $src.Path -LastUsed $src.LastUsed `
            -AllowedApps @($src.AllowedApps) -Id $src.Id -Shortcut $src.Shortcut -Private $src.Private
        $script:LastPasteOk = $false
        Send-Paste -Entry $copy
        Set-LastUsed -Entry $v.Data
    }
}

function Toggle-Pin {
    $v = Get-SelectedView
    if ($script:Mode -ne 'history' -or -not $v -or $v.Kind -ne 'item') { return }
    $t = [string]$v.Data
    if ($v.Pinned) {
        $script:Pins = @($script:Pins | Where-Object { $_ -cne $t })
        $script:History = @(@($t) + @($script:History | Where-Object { $_ -cne $t }) | Select-Object -First 25)
        $word = 'Unpinned.'
    }
    else {
        $script:Pins = @(@($t) + @($script:Pins | Where-Object { $_ -cne $t }))
        $script:History = @($script:History | Where-Object { $_ -cne $t })
        $word = 'Pinned.'
    }
    Save-Store
    Update-List
    Speak $word
}

function Toggle-Collect {
    if (-not $script:Collecting) {
        $script:Collected = @()
        $script:LastClipText = ''
        try { $script:LastClipSeq = [QpNative]::ClipSequence() } catch { }
        $script:Collecting = $true
        Speak 'Collecting. Copy the pieces one by one, then press Control Alt J again.'
        return
    }
    $script:Collecting = $false
    $n = @($script:Collected).Count
    if ($n -eq 0) { Speak 'Nothing was collected.'; return }
    if (Set-ClipText -Text ($script:Collected -join "`r`n")) {
        Speak ($n.ToString() + ' pieces joined. Press Control V to paste.')
        $script:Collected = @()
    }
    else { $script:Collecting = $true; Speak 'The clipboard is busy. Press Control Alt J again.' }
}

function Add-QuickNote {
    $v = Show-Input -Title 'Quick Paste - quick note' -Prompt 'Type the note' -Default ''
    if (-not $v -or -not $v.Trim()) { return }
    $text = $v.Trim()
    $short = $text
    if ($short.Length -gt 40) { $short = $short.Substring(0, 40) }
    $e = New-EntryObject -Name ($short + ' - ' + (Get-Date).ToString('d MMM h:mm tt')) -Category 'Notes' -Type 'text' -Text $text -Path '' -LastUsed '' -AllowedApps @()
    $script:Entries = @($script:Entries) + $e
    Save-Store
    Update-List
    Speak 'Note saved.'
}

# ---------------------------------------------------------------------------
# Reminders
# ---------------------------------------------------------------------------
function ConvertTo-ReminderTime {
    # "15:00", "3 pm", "3:30 pm", or "20" for twenty minutes from now.
    param([string]$Text, [datetime]$Now = (Get-Date))
    $s = ([string]$Text).Trim().ToLowerInvariant() -replace '(\d)\.(\d)', '$1:$2' -replace '\.', ''
    if ($s -match '^\d{1,4}$') {
        if ([int]$s -lt 1) { return $null }
        return $Now.AddMinutes([int]$s)
    }
    if ($s -notmatch '^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$') { return $null }
    $h = [int]$Matches[1]
    $m = 0
    if ($Matches[2]) { $m = [int]$Matches[2] }
    $half = $Matches[3]
    if ($m -gt 59) { return $null }
    if ($half) {
        if ($h -lt 1 -or $h -gt 12) { return $null }
        $h = $h % 12
        if ($half -eq 'pm') { $h += 12 }
    }
    elseif ($h -gt 23) { return $null }
    $at = $Now.Date.AddHours($h).AddMinutes($m)
    if ($at -le $Now) { $at = $at.AddDays(1) }
    return $at
}

function Add-Reminder {
    $text = Show-Input -Title 'Quick Paste - reminder' -Prompt 'What should I remind you of' -Default ''
    if (-not $text -or -not $text.Trim()) { return }
    $when = Show-Input -Title 'Quick Paste - reminder' -Prompt 'When? For example 3 pm, 15:30, or 20 for twenty minutes' -Default ''
    if (-not $when) { return }
    $at = ConvertTo-ReminderTime -Text $when
    if (-not $at) { Show-Info 'Quick Paste' 'I did not understand that time. Nothing was saved. Try 3 pm, 15:30, or 20.'; return }
    $script:Reminders = @($script:Reminders) + [pscustomobject]@{ Id = [guid]::NewGuid().ToString(); Text = $text.Trim(); At = $at.ToString('o') }
    Save-Store
    Update-List
    Speak ('Reminder set for ' + $at.ToString('d MMM h:mm tt'))
}

function Check-Reminders {
    if ($script:AlertOpen) { return }
    $now = Get-Date
    $due = @($script:Reminders | Where-Object { [datetime]$_.At -le $now }) | Select-Object -First 1
    if (-not $due) { return }
    # Removed first, so it cannot ring twice while the box is open.
    $script:Reminders = @($script:Reminders | Where-Object { $_.Id -ne $due.Id })
    Save-Store
    if ($script:Mode -eq 'reminders') { Update-List }
    $msg = 'Reminder: ' + $due.Text
    Speak $msg
    try { [System.Media.SystemSounds]::Exclamation.Play() } catch { }
    Show-Alert 'Quick Paste - reminder' $msg
}

function Get-RemindersView {
    if (@($script:Reminders).Count -eq 0) {
        return @(@{ Kind = 'header'; Text = 'No reminders. Make one from the menu: New reminder.'; Data = $null })
    }
    $v = @(@{ Kind = 'header'; Text = 'Reminders, soonest first. Delete removes one.'; Data = $null })
    foreach ($r in @($script:Reminders | Sort-Object { [datetime]$_.At })) {
        $v += @{ Kind = 'item'; Text = (([datetime]$r.At).ToString('d MMM h:mm tt') + ' - ' + $r.Text); Data = $r }
    }
    return $v
}

function Test-ClipPrivate {
    # Password managers can mark a copy as "do not keep". Honour those marks.
    foreach ($fmt in @('ExcludeClipboardContentFromMonitorProcessing', 'Clipboard Viewer Ignore')) {
        if ([System.Windows.Forms.Clipboard]::ContainsData($fmt)) { return $true }
    }
    if ([System.Windows.Forms.Clipboard]::ContainsData('CanIncludeInClipboardHistory')) {
        $d = [System.Windows.Forms.Clipboard]::GetData('CanIncludeInClipboardHistory')
        if ($d -is [System.IO.MemoryStream]) {
            $bytes = $d.ToArray()
            if ($bytes.Length -ge 4 -and [System.BitConverter]::ToInt32($bytes, 0) -eq 0) { return $true }
        }
    }
    return $false
}

function Check-Clipboard {
    if (-not $script:Settings.ClipHistory -and -not $script:Collecting) { return }

    # Ask Windows whether the clipboard changed at all before touching it.
    try {
        $seq = [QpNative]::ClipSequence()
        if ($seq -eq $script:LastClipSeq) { return }
        $script:LastClipSeq = $seq
    }
    catch { }

    $t = ''
    try {
        if (Test-ClipPrivate) { return }
        if (-not [System.Windows.Forms.Clipboard]::ContainsText()) { return }
        $t = [string][System.Windows.Forms.Clipboard]::GetText()
    }
    catch { return }

    if (-not $t) { return }
    if ($t -ceq $script:LastClipText) { return }
    $script:LastClipText = $t
    if ($script:Collecting) { $script:Collected = @($script:Collected) + $t }
    if ($script:Settings.ClipHistory -and ($script:Pins -cnotcontains $t)) { Add-History -Text $t }
}

function Toggle-ClipHistory {
    $script:Settings.ClipHistory = -not $script:Settings.ClipHistory
    if ($script:Settings.ClipHistory) {
        # Do not pick up whatever was copied while it was off.
        try { $script:LastClipSeq = [QpNative]::ClipSequence() } catch { }
    }
    Save-Store
    if ($script:Settings.ClipHistory) { Speak 'Clipboard history is on.' }
    else { Speak 'Clipboard history is off. Old items stay until you clear them.' }
}

function Clear-ClipHistory {
    if (-not (Show-Ask -Title 'Quick Paste' -Text 'Remove every item from the clipboard history? Pinned items stay.')) { return }
    $script:History = @()
    # Saved twice so the .bak copy does not keep the old items either.
    Save-Store
    Save-Store
    Speak 'Clipboard history cleared.'
}

# ---------------------------------------------------------------------------
# Timer
# ---------------------------------------------------------------------------
function Start-TimerMinutes {
    param([int]$Minutes)
    if ($Minutes -lt 1) { return }
    if ($Minutes -gt 600) { $Minutes = 600 }
    $script:TimerEndsAt = (Get-Date).AddMinutes($Minutes)
    $script:TimerLength = $Minutes
    $script:TimerRingsLeft = 0
    Speak ('Timer set for ' + $Minutes + ' minutes.')
}

function Stop-Timer {
    if (-not $script:TimerEndsAt) { Speak 'No timer is running.'; return }
    $script:TimerEndsAt = $null
    $script:TimerRingsLeft = 0
    Speak 'Timer stopped.'
}

function Check-Timer {
    $now = Get-Date
    if ($script:TimerRingsLeft -gt 0 -and $now -ge $script:TimerNextRing) {
        Speak ('Time is up. ' + $script:TimerLength + ' minutes are over.')
        $script:TimerRingsLeft--
        $script:TimerNextRing = $now.AddSeconds(12)
    }
    if (-not $script:TimerEndsAt) { return }
    if ($now -ge $script:TimerEndsAt) {
        $script:TimerEndsAt = $null
        $script:TimerRingsLeft = 2
        $script:TimerNextRing = $now.AddSeconds(12)
        try { [System.Media.SystemSounds]::Exclamation.Play() } catch { }
        Notify ('Time is up. ' + $script:TimerLength + ' minutes are over.')
    }
}

function Ask-TimerMinutes {
    $v = Show-Input -Title 'Quick Paste - timer' -Prompt 'How many minutes' -Default '25'
    if (-not $v) { return }
    $m = 0
    if (-not [int]::TryParse($v.Trim(), [ref]$m) -or $m -lt 1 -or $m -gt 600) {
        Speak 'Give me a whole number of minutes, from 1 to 600.'
        return
    }
    Start-TimerMinutes -Minutes $m
}

# ---------------------------------------------------------------------------
# Calculator
# ---------------------------------------------------------------------------
function ConvertTo-CalcExpression {
    # Turns what people type ("12 times 8", "10% of 500") into plain arithmetic.
    # Returns $null when it cannot be understood safely.
    param([string]$Expr)
    $s = ([string]$Expr).Trim().ToLowerInvariant()
    $s = $s -replace '(?<=\d),(?=\d)', ''
    $s = $s -replace '\bmultiplied by\b|\btimes\b|\binto\b|\bx\b', '*'
    $s = $s -replace '(?<=\d)x(?=\d)', '*'
    $s = $s -replace '\bdivided by\b|\bby\b', '/'
    $s = $s -replace '\bplus\b', '+'
    $s = $s -replace '\bminus\b', '-'
    $s = $s -replace '\s*\bpercent\b', '%'

    $n = '(\d+(?:\.\d+)?)'
    # "200 + 10%" means 200 plus ten percent of 200.
    if ($s -match "^\s*$n\s*([+\-])\s*$n\s*%\s*$") {
        return ('{0} {1} ({0} * {2} / 100)' -f $Matches[1], $Matches[2], $Matches[3])
    }
    $s = $s -replace "$n\s*%\s*of\b", '($1/100)*'
    $s = $s -replace "([*/])\s*$n\s*%", '$1($2/100)'
    if ($s -notmatch '^[0-9\.\+\-\*/\(\) ]+$') { return $null }
    return $s
}

function Invoke-Calc {
    param([string]$Expr)
    $shownExpr = ([string]$Expr).Trim()
    if (-not $shownExpr) { return }
    $clean = ConvertTo-CalcExpression -Expr $shownExpr
    if (-not $clean) {
        Speak 'I did not understand that. Try 12 times 8, or 10 percent of 500.'
        return
    }
    try {
        $sb = [scriptblock]::Create($clean)
        $res = & $sb
        if ($res -is [array]) { throw 'not a single number' }
        $num = [double]$res
        if ([double]::IsInfinity($num) -or [double]::IsNaN($num)) { throw 'cannot divide by zero' }
        $shown = $num.ToString('0.##########')
        $line = $shownExpr + ' equals ' + $shown
        $script:CalcLines = @($line) + @($script:CalcLines)
        if ($script:CalcLines.Count -gt 15) { $script:CalcLines = @($script:CalcLines[0..14]) }
        Speak ('Equals ' + $shown)
    }
    catch {
        Speak 'That expression did not work. Try something like 12 times 8.'
    }
}

function Ask-Calculator {
    $v = Show-Input -Title 'Quick Paste - calculator' -Prompt 'Type an expression, for example 12 * 8 or (45 + 5) / 2' -Default ''
    if (-not $v) { return }
    Invoke-Calc -Expr $v
    Set-Mode 'calc'
}

# ---------------------------------------------------------------------------
# File finder
# ---------------------------------------------------------------------------
function Search-Files {
    # Walks folder by folder, so the time limit works while the search runs.
    param([string[]]$Roots, [string]$Query, [int]$Seconds = 8, [int]$Max = 80)

    $results = New-Object System.Collections.ArrayList
    $queue = New-Object System.Collections.Queue
    foreach ($r in $Roots) { if ($r) { $queue.Enqueue(@($r, 0)) } }
    $seen = @{}
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $partial = $false

    while ($queue.Count -gt 0 -and -not $partial) {
        $next = $queue.Dequeue()
        $dir = [string]$next[0]
        $depth = [int]$next[1]
        try {
            foreach ($f in (New-Object System.IO.DirectoryInfo($dir)).EnumerateFileSystemInfos()) {
                if ($clock.Elapsed.TotalSeconds -ge $Seconds -or $results.Count -ge $Max) { $partial = $true; break }
                if ($seen.ContainsKey($f.FullName)) { continue }
                $seen[$f.FullName] = $true
                if ($f.Name.IndexOf($Query, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    [void]$results.Add([pscustomobject]@{
                        Name   = $f.Name
                        Path   = $f.FullName
                        Folder = (Split-Path -Parent $f.FullName)
                        When   = $f.LastWriteTime
                    })
                }
                # The depth limit stops folder links that point back to themselves.
                if (($f -is [System.IO.DirectoryInfo]) -and $depth -lt 20) { $queue.Enqueue(@($f.FullName, ($depth + 1))) }
            }
        }
        catch { }
    }
    return @{ Results = $results; Partial = $partial }
}

function Start-Find {
    $q = $script:Filter
    if (-not $q) {
        $q = Show-Input -Title 'Quick Paste - find a file' -Prompt 'Part of the file name to look for' -Default ''
        if (-not $q) { return }
    }
    $q = $q.Trim()
    if (-not $q) { return }

    $script:FindQuery = $q
    $script:FindResults = @()
    $script:Form.Text = 'Quick Paste - searching for ' + $q
    $script:Form.Refresh()
    Speak ('Looking for ' + $q)

    $found = Search-Files -Roots @(Get-SearchFolders) -Query $q -Seconds 8
    $results = $found.Results
    $script:FindPartial = $found.Partial

    $script:FindResults = @($results | Sort-Object When -Descending)
    $script:Mode = 'findresults'
    Update-Title
    Update-List
    $n = @($script:FindResults).Count
    $note = ''
    if ($script:FindPartial) { $note = '. The search stopped early, so there may be more.' }
    if ($n -eq 0) { Speak ('No file matches ' + $q + $note) }
    else { Speak ($n.ToString() + ' matches for ' + $q + $note) }
}

# ---------------------------------------------------------------------------
# Recent files
# ---------------------------------------------------------------------------
function Load-Recent {
    $items = @()
    $recentDir = Join-Path $env:APPDATA 'Microsoft\Windows\Recent'
    if (Test-Path -LiteralPath $recentDir) {
        try {
            $sh = New-Object -ComObject WScript.Shell
            $links = @(Get-ChildItem -LiteralPath $recentDir -Filter *.lnk -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 60)
            foreach ($f in $links) {
                try {
                    $t = $sh.CreateShortcut($f.FullName).TargetPath
                    if ($t -and (Test-Path -LiteralPath $t -PathType Leaf)) {
                        $items += [pscustomobject]@{
                            Name   = (Split-Path $t -Leaf)
                            Path   = $t
                            Folder = (Split-Path $t -Parent)
                            When   = $f.LastWriteTime
                        }
                    }
                }
                catch { }
            }
        }
        catch { }
    }

    $dl = Join-Path $env:USERPROFILE 'Downloads'
    if (Test-Path -LiteralPath $dl) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dl -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 15)) {
            $items += [pscustomobject]@{
                Name   = $f.Name
                Path   = $f.FullName
                Folder = $dl
                When   = $f.LastWriteTime
            }
        }
    }

    $seen = @{}
    $out = @()
    foreach ($i in @($items | Sort-Object When -Descending)) {
        if ($seen.ContainsKey($i.Path)) { continue }
        $seen[$i.Path] = $true
        $out += $i
        if ($out.Count -ge 40) { break }
    }
    $script:RecentItems = $out
}

# ---------------------------------------------------------------------------
# Startup programs
# ---------------------------------------------------------------------------
$script:ApprovedBase = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'

function Test-StartupApproved {
    # Task Manager marks a switched-off item with an odd first byte.
    param([string]$Hive, [string]$Kind, [string]$Name)
    $key = $Hive + ':\' + $script:ApprovedBase + '\' + $Kind
    if (-not (Test-Path $key)) { return $true }
    try {
        $b = (Get-ItemProperty -Path $key -Name $Name -ErrorAction Stop).$Name
        return (($b[0] -band 1) -eq 0)
    }
    catch { return $true }
}

function Set-StartupApproved {
    param([string]$Kind, [string]$Name, [bool]$Enabled)
    $key = 'HKCU:\' + $script:ApprovedBase + '\' + $Kind
    if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
    $bytes = New-Object byte[] 12
    if ($Enabled) { $bytes[0] = 2 } else { $bytes[0] = 3 }
    New-ItemProperty -Path $key -Name $Name -Value $bytes -PropertyType Binary -Force | Out-Null
}

function Load-Startup {
    $items = @()
    $mine = [Environment]::GetFolderPath('Startup')
    $common = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Startup'

    foreach ($fd in @($mine, $common)) {
        if (-not $fd -or -not (Test-Path -LiteralPath $fd)) { continue }
        $where = 'your startup folder'
        if ($fd -ne $mine) { $where = 'the shared startup folder' }
        foreach ($f in @(Get-ChildItem -LiteralPath $fd -File -ErrorAction SilentlyContinue)) {
            $hive = 'HKCU'
            if ($fd -ne $mine) { $hive = 'HKLM' }
            $enabled = Test-StartupApproved -Hive $hive -Kind 'StartupFolder' -Name $f.Name
            $nm = $f.Name
            if ($f.Extension -eq '.disabled') {
                $enabled = $false
                $nm = $f.BaseName
            }
            if ($nm.ToLowerInvariant().EndsWith('.lnk')) { $nm = $nm.Substring(0, $nm.Length - 4) }
            $items += [pscustomobject]@{
                Kind     = 'folder'
                Name     = $nm
                Path     = $f.FullName
                Enabled  = $enabled
                ReadOnly = ($fd -ne $mine)
                Detail   = $where
            }
        }
    }

    $runs = @(
        @{ Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; RO = $false; Where = 'registry, your account' },
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'; RO = $true; Where = 'registry, all users' },
        @{ Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; RO = $true; Where = 'registry, all users' }
    )
    $skip = @('PSPath', 'PSParentPath', 'PSChildName', 'PSDrive', 'PSProvider', 'PSIsContainer')
    foreach ($r in $runs) {
        if (-not (Test-Path $r.Path)) { continue }
        try {
            $props = Get-ItemProperty -Path $r.Path -ErrorAction SilentlyContinue
            foreach ($p in $props.PSObject.Properties) {
                if ($skip -contains $p.Name) { continue }
                $items += [pscustomobject]@{
                    Kind     = 'registry'
                    Name     = $p.Name
                    Path     = ($r.Path + '|' + $p.Name)
                    Enabled  = (Test-StartupApproved -Hive $r.Path.Substring(0, 4) -Kind $(if ($r.Path -like '*WOW6432Node*') { 'Run32' } else { 'Run' }) -Name $p.Name)
                    ReadOnly = [bool]$r.RO
                    Detail   = $r.Where
                }
            }
        }
        catch { }
    }

    $storeKey = 'HKCU:\Software\QuickPaste\DisabledRun'
    if (Test-Path $storeKey) {
        try {
            $props = Get-ItemProperty -Path $storeKey -ErrorAction SilentlyContinue
            foreach ($p in $props.PSObject.Properties) {
                if ($skip -contains $p.Name) { continue }
                $items += [pscustomobject]@{
                    Kind     = 'registry'
                    Name     = $p.Name
                    Path     = ('HKCU:\Software\Microsoft\Windows\CurrentVersion\Run|' + $p.Name)
                    Enabled  = $false
                    ReadOnly = $false
                    Detail   = 'turned off by Quick Paste'
                }
            }
        }
        catch { }
    }

    $script:StartupItems = @($items | Sort-Object Name)
}

function Toggle-StartupItem {
    param($Item)
    if (-not $Item) { return }

    if ($Item.ReadOnly) {
        Show-Info 'Quick Paste' ('"' + $Item.Name + '" belongs to all users, so changing it needs administrator rights.' +
            "`r`n`r`n" + 'Turn it off in Task Manager, on the Startup tab.')
        return
    }

    $turnOn = -not $Item.Enabled
    try {
        if ($Item.Kind -eq 'folder') {
            $file = [string]$Item.Path
            # Older versions renamed files to .disabled. Give such a file its name back.
            if ($turnOn -and $file.ToLowerInvariant().EndsWith('.disabled')) {
                $new = $file.Substring(0, $file.Length - 9)
                Move-Item -LiteralPath $file -Destination $new
                $file = $new
            }
            Set-StartupApproved -Kind 'StartupFolder' -Name (Get-BaseName -Path $file) -Enabled $turnOn
        }
        else {
            $parts = ([string]$Item.Path).Split('|')
            if ($parts.Count -lt 2) { return }
            $key = $parts[0]
            $val = $parts[1]
            # Items an older version moved aside are moved back first.
            $storeKey = 'HKCU:\Software\QuickPaste\DisabledRun'
            if ($turnOn -and (Test-Path $storeKey)) {
                $old = Get-ItemProperty -Path $storeKey -Name $val -ErrorAction SilentlyContinue
                if ($old) {
                    if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
                    Set-ItemProperty -Path $key -Name $val -Value $old.$val
                    Remove-ItemProperty -Path $storeKey -Name $val
                }
            }
            Set-StartupApproved -Kind 'Run' -Name $val -Enabled $turnOn
        }
        if ($turnOn) { Speak ('Turned on ' + $Item.Name) }
        else { Speak ('Turned off ' + $Item.Name) }
        Load-Startup
        Update-List
    }
    catch {
        Show-Info 'Quick Paste' ('Windows would not change it:' + "`r`n`r`n" + $_.Exception.Message)
    }
}

# ---------------------------------------------------------------------------
# Disk space
# ---------------------------------------------------------------------------
function Start-DiskScan {
    if ($script:DiskState -eq 'running') { return }
    $roots = @()
    try {
        foreach ($d in @(Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Force -ErrorAction SilentlyContinue)) {
            $roots += $d.FullName
        }
    }
    catch { }
    if (@($roots).Count -eq 0) { return }

    $script:DiskState = 'running'
    $script:DiskRows = @()
    try {
        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param($folders)
            $out = @()
            foreach ($f in $folders) {
                $sum = 0
                try {
                    $m = Get-ChildItem -LiteralPath $f -Recurse -File -Force -ErrorAction SilentlyContinue |
                        Measure-Object -Property Length -Sum
                    if ($m -and $m.Sum) { $sum = [double]$m.Sum }
                }
                catch { }
                $out += [pscustomobject]@{ Name = (Split-Path $f -Leaf); Path = $f; Bytes = $sum }
            }
            return $out
        }).AddArgument($roots)
        $script:DiskRunspace = $ps
        $script:DiskAsync = $ps.BeginInvoke()
    }
    catch {
        $script:DiskState = 'idle'
    }
}

function Check-DiskScan {
    if ($script:DiskState -ne 'running' -or -not $script:DiskAsync) { return }
    if (-not $script:DiskAsync.IsCompleted) { return }
    try {
        $res = @($script:DiskRunspace.EndInvoke($script:DiskAsync))
        $script:DiskRows = @($res | Sort-Object { $_.Bytes } -Descending | Select-Object -First 15)
    }
    catch {
        $script:DiskRows = @()
    }
    try { $script:DiskRunspace.Dispose() } catch { }
    $script:DiskRunspace = $null
    $script:DiskAsync = $null
    $script:DiskState = 'idle'
    if ($script:Mode -eq 'disk') { Update-List }
}

# ---------------------------------------------------------------------------
# What the menu does
# ---------------------------------------------------------------------------
function Invoke-MenuAction {
    param([string]$Key)
    switch ($Key) {
        'paste'     { Set-Mode 'entries' }
        'history'   { Set-Mode 'history' }
        'histtoggle' { Toggle-ClipHistory; Set-Mode 'menu' }
        'histclear' { Clear-ClipHistory; Set-Mode 'menu' }
        'collect'   { Toggle-Collect; Set-Mode 'menu' }
        'note'      { Add-QuickNote }
        'remindnew' { Add-Reminder; Set-Mode 'reminders' }
        'reminders' { Set-Mode 'reminders' }
        'find'      { Set-Mode 'find' }
        'addfolder' { Add-FindFolder }
        'folders'   { Set-Mode 'folders' }
        'recent'    { Load-Recent; Set-Mode 'recent' }
        'timer25'   { Start-TimerMinutes -Minutes 25; Set-Mode 'menu' }
        'timer5'    { Start-TimerMinutes -Minutes 5; Set-Mode 'menu' }
        'timerc'    { Ask-TimerMinutes; Set-Mode 'menu' }
        'timerstop' { Stop-Timer; Set-Mode 'menu' }
        'calc'      { Ask-Calculator }
        'speech'    { Cycle-SpeechMode; Set-Mode 'menu' }
        'letters'   { Toggle-ListLetters; Set-Mode 'menu' }
        'battstat'  { Speak-BatteryStatus }
        'battset'   { Show-BatterySettings; Set-Mode 'menu' }
        'startup'   { Load-Startup; Set-Mode 'startup' }
        'disk'      { Start-DiskScan; Set-Mode 'disk' }
        'saveclip'  { Save-ClipboardAsEntry }
        'backup'    { Export-Backup }
        'import'    { Import-Backup }
        'win'       { Toggle-Startup }
        'update'    { Open-UpdatePage; Set-Mode 'menu' }
        'help'      { Show-Keys }
        'quit'      { Stop-App }
    }
}

function Invoke-Hotkey {
    param([string]$Action)
    switch ($Action) {
        'picker'    { Show-Picker -Mode 'entries' }
        'menu'      { Show-Picker -Mode 'menu' }
        'history'   { Show-Picker -Mode 'history' }
        'find'      { Show-Picker -Mode 'find' }
        'recent'    { Load-Recent; Show-Picker -Mode 'recent' }
        'saveclip'  { Save-ClipboardAsEntry }
        'timer'     { Ask-TimerMinutes }
        'calc'      { Ask-Calculator }
        'note'      { Add-QuickNote }
        'collect'   { Toggle-Collect }
    }
}

function Invoke-Selection {
    $v = Get-SelectedView
    if (-not $v) { return }

    switch ($script:Mode) {
        'entries' {
            if ($v.Kind -eq 'item') { Send-Paste -Entry $v.Data }
            elseif (@($script:Entries).Count -eq 0) { Add-NewEntry }
        }
        'menu' {
            if ($v.Kind -eq 'item') { Invoke-MenuAction -Key $v.Data }
        }
        'history' {
            if ($v.Kind -eq 'item') { Paste-PlainText -Text $v.Data -Label 'clipboard item' }
        }
        'find' {
            Start-Find
        }
        'folders' {
            if ($v.Kind -eq 'item') {
                $info = $v.Data
                if (-not $info.Extra) { Speak 'That one is built in, so it stays.'; return }
                if (Show-Ask -Title 'Quick Paste' -Text ('Stop searching ' + $info.Path + '?')) {
                    $script:Settings.ExtraFolders = @($script:Settings.ExtraFolders | Where-Object { $_ -ne $info.Path })
                    Save-Store
                    Update-List
                    Speak 'Removed.'
                }
            }
        }
        'findresults' {
            if ($v.Kind -eq 'item') { Open-ItemPath -Path $v.Data.Path -Label $v.Data.Name }
        }
        'recent' {
            if ($v.Kind -eq 'item') { Open-ItemPath -Path $v.Data.Path -Label $v.Data.Name }
        }
        'startup' {
            if ($v.Kind -eq 'item') { Toggle-StartupItem -Item $v.Data }
        }
        'disk' {
            if ($v.Kind -eq 'item' -and $v.Data -and $v.Data.Path) {
                Open-ItemPath -Path $v.Data.Path -Label $v.Data.Name
            }
        }
        'calc' {
            Ask-Calculator
        }
    }
}

function Delete-InMode {
    if ($script:Mode -eq 'entries') { Delete-SelectedEntry; return }
    if ($script:Mode -eq 'history') {
        $v = Get-SelectedView
        if ($v -and $v.Kind -eq 'item') {
            if ($v.Pinned) {
                if (-not (Show-Ask -Title 'Quick Paste' -Text 'Remove this pinned item?')) { return }
                $script:Pins = @($script:Pins | Where-Object { $_ -cne $v.Data })
            }
            $script:History = @($script:History | Where-Object { $_ -cne $v.Data })
            Save-Store
            Update-List
            Speak 'Removed from the clipboard history.'
        }
    }
    if ($script:Mode -eq 'reminders') {
        $v = Get-SelectedView
        if ($v -and $v.Kind -eq 'item' -and (Show-Ask -Title 'Quick Paste' -Text ('Remove the reminder "' + $v.Data.Text + '"?'))) {
            $script:Reminders = @($script:Reminders | Where-Object { $_.Id -ne $v.Data.Id })
            Save-Store
            Update-List
            Speak 'Reminder removed.'
        }
    }
}

function Escape-Pressed {
    if ($script:Filter -or $script:Category -or $script:Searching) {
        $script:Filter = ''
        $script:Category = ''
        $script:Searching = $false
        Update-List
        return
    }
    if ($script:Mode -eq 'findresults') {
        Set-Mode 'find'
        return
    }
    if ($script:Mode -ne 'entries') {
        Set-Mode 'entries'
        return
    }
    Hide-Picker
}

function Open-SelectedByMode {
    $v = Get-SelectedView
    if (-not $v -or $v.Kind -ne 'item') { return }
    if ($script:Mode -eq 'entries') { Open-EntryFile -Entry $v.Data; return }
    if ($v.Data -and $v.Data.Path) { Open-ItemPath -Path $v.Data.Path -Label $v.Data.Name }
}

# ---------------------------------------------------------------------------
# The keys, in one place, for F1 and for the README
# ---------------------------------------------------------------------------
function Get-KeyLines {
    return @(
        'GLOBAL, IN ANY APP',
        '',
        'Control Alt P        your entries',
        'Control Alt M        the menu of everything',
        'Control Alt V        clipboard history',
        'Control Alt F        find a file',
        'Control Alt R        recent files',
        'Control Alt T        timer',
        'Control Alt K        calculator',
        'Control Alt S        save the clipboard as an entry',
        'Control Alt Q        quick note',
        'Control Alt J        collect copies, press again to join them',
        '',
        'IN THE LIST',
        '',
        'type                 filter what is showing',
        '1 to 9               jump into that category',
        '0                    back to all categories',
        'Up Down              move through the list',
        'Enter                do the thing: paste, open, choose, search',
        'Escape               clear the filter, go back one step, then close',
        'F10                  the menu',
        'F1                   this list',
        'F2                   your categories and their numbers',
        'F3                   read the selected entry in full',
        'F9                   save the clipboard as an entry',
        'Delete               delete the selected entry, or a clipboard item',
        'Applications key     give the entry a number shortcut, edit or delete it',
        '/                    start a filter, when letters run menu commands'
        'Control 1 to 9       paste the entry that has that number',
        'Control O            open the selected file',
        'Control P            pin or unpin a clipboard history item',
        'Control L            paste as one clean line',
        'Control Shift C      copy the selected file path as text',
        'Control Shift N      new entry',
        'Control Shift E      edit the entry',
        'Control Shift B      back up',
        'Control Shift I      import a backup',
        'Control Shift A      start with Windows on or off',
        'Control Shift Q      quit Quick Paste',
        '',
        'IN THE MENU',
        '',
        'a letter             run the item with that letter in brackets',
        'Up Down              move through the menu',
        'Enter                run the item you have moved to',
        'Escape               back to your entries'
    )
}

# ---------------------------------------------------------------------------
# Number shortcuts: Control 1 to Control 9 paste a chosen entry
# ---------------------------------------------------------------------------
function Get-ShortcutEntry {
    param([string]$Number)
    return (@($script:Entries) | Where-Object { $_.Shortcut -eq $Number } | Select-Object -First 1)
}

function Set-EntryShortcut {
    param($Entry, [string]$Number)   # an empty number removes the shortcut
    if (-not $Entry) { return }
    if ($Number) {
        $other = Get-ShortcutEntry -Number $Number
        if ($other -and $other.Id -ne $Entry.Id) {
            if (-not (Show-Ask -Title 'Quick Paste' -Text ('Control ' + $Number + ' belongs to "' + $other.Name + '". Give it to "' + $Entry.Name + '" instead?'))) { return }
            $other.Shortcut = ''
        }
    }
    $Entry.Shortcut = $Number
    Save-Store
    Update-List
    if ($Number) { Speak ($Entry.Name + ' is now Control ' + $Number) }
    else { Speak ('Shortcut removed from ' + $Entry.Name) }
}

function Invoke-Shortcut {
    param([string]$Number)
    if ($script:Mode -ne 'entries') { return }
    $e = Get-ShortcutEntry -Number $Number
    if (-not $e) { Speak ('No entry has Control ' + $Number); return }
    Send-Paste -Entry $e
}

function Build-EntryMenu {
    # The menu for the Applications key, Shift F10 and the right mouse button.
    $menu = New-Object System.Windows.Forms.ContextMenu
    $menu.Add_Popup({
        param($sender, $ev)
        $sender.MenuItems.Clear()
        if ($script:Mode -eq 'history') {
            $v = Get-SelectedView
            if (-not $v -or $v.Kind -ne 'item') { return }
            $word = 'Pin'
            if ($v.Pinned) { $word = 'Unpin' }
            $item = New-Object System.Windows.Forms.MenuItem($word)
            $item.Add_Click({ Toggle-Pin })
            [void]$sender.MenuItems.Add($item)
            $item = New-Object System.Windows.Forms.MenuItem('Paste as one clean line')
            $item.Add_Click({ Paste-CleanLine })
            [void]$sender.MenuItems.Add($item)
            return
        }
        if ($script:Mode -ne 'entries') { return }
        $en = Get-SelectedEntry
        if (-not $en) { return }
        foreach ($i in 1..9) {
            $text = 'Set shortcut Control ' + $i
            $owner = Get-ShortcutEntry -Number ([string]$i)
            if ($owner) { $text += ' (now ' + ($owner.Name -replace '&', '&&') + ')' }
            $item = New-Object System.Windows.Forms.MenuItem($text)
            $item.Tag = [string]$i
            $item.Add_Click({ param($s, $a) Set-EntryShortcut -Entry (Get-SelectedEntry) -Number ([string]$s.Tag) })
            [void]$sender.MenuItems.Add($item)
        }
        if ($en.Shortcut) {
            $item = New-Object System.Windows.Forms.MenuItem('Remove shortcut')
            $item.Add_Click({ Set-EntryShortcut -Entry (Get-SelectedEntry) -Number '' })
            [void]$sender.MenuItems.Add($item)
        }
        [void]$sender.MenuItems.Add('-')
        if ($en.Type -eq 'text') {
            $item = New-Object System.Windows.Forms.MenuItem('Paste as one clean line')
            $item.Add_Click({ Paste-CleanLine })
            [void]$sender.MenuItems.Add($item)
        }
        $word = 'Clear clipboard after pasting: off'
        if ($en.Private) { $word = 'Clear clipboard after pasting: on' }
        $item = New-Object System.Windows.Forms.MenuItem($word)
        $item.Add_Click({ Toggle-EntryPrivate })
        [void]$sender.MenuItems.Add($item)
        $item = New-Object System.Windows.Forms.MenuItem('Edit entry')
        $item.Add_Click({ Edit-SelectedEntry })
        [void]$sender.MenuItems.Add($item)
        $item = New-Object System.Windows.Forms.MenuItem('Delete entry')
        $item.Add_Click({ Delete-SelectedEntry })
        [void]$sender.MenuItems.Add($item)
    })
    return $menu
}

function Open-UpdatePage {
    # The browser does the connecting, never this program.
    $url = [string]$script:UpdateUrl
    if (-not $url -or $url -match 'USERNAME') {
        $msg = 'The update address has not been set yet.'
        Speak $msg
        Show-Alert 'Quick Paste - updates' $msg
        return
    }
    if (-not $script:Settings.UpdateNoteShown) {
        Speak 'This opens the update page in your web browser. Quick Paste itself does not connect to the internet and downloads nothing.'
        $script:Settings.UpdateNoteShown = $true
        Save-Store
    }
    try {
        Start-Process -FilePath $url
        Speak 'The update page is opening in your browser.'
    }
    catch {
        $msg = 'The browser did not open. The address is:' + "`r`n`r`n" + $url
        Speak ('The browser did not open. The address is ' + $url)
        Show-Alert 'Quick Paste - updates' $msg
    }
}

function Show-About {
    $lines = @()
    $lines += 'Quick Paste'
    $lines += 'Entries, clipboard history, a file finder, a timer, a calculator, a battery alarm and more.'
    $lines += ''
    $lines += 'Everything stays on this computer. No internet, no account, no server.'
    $lines += ''
    $lines += 'Your list:   ' + $script:DataFile
    $lines += 'The program: ' + $script:InstallDir
    $lines += 'Updates:     ' + $script:UpdateUrl
    $lines += ''
    $lines += 'It speaks through your screen reader when one is running, and the battery'
    $lines += 'alarm makes its own sound, so nothing here needs a screen reader to use.'
    $sm = Get-SpeechMode
    if ($sm -eq 'off') { $lines += 'Speech is off.' }
    elseif ($script:NvdaOk) { $lines += 'Speaking through the screen reader.' }
    elseif ($sm -eq 'always') { $lines += 'Speaking through Windows speech.' }
    else { $lines += 'Speech is automatic, and no screen reader is running, so it is silent.' }
    Show-Info 'About Quick Paste' ($lines -join "`r`n")
}

function Show-Keys {
    $lines = @(Get-KeyLines)
    $cats = Get-Categories
    if (@($cats).Count -gt 0) {
        $lines += ''
        $lines += 'YOUR CATEGORIES'
        $lines += ''
        for ($i = 0; $i -lt @($cats).Count -and $i -lt 9; $i++) {
            $lines += ('  ' + ($i + 1) + '   ' + $cats[$i])
        }
    }
    Show-Info 'Quick Paste - all the keys' ($lines -join "`r`n")
}

function Show-Categories {
    $cats = Get-Categories
    if (@($cats).Count -eq 0) {
        Show-Info 'Quick Paste' 'There are no categories yet. A category is typed on an entry, for example ID cards, Certificates or Bank.'
        return
    }
    $lines = @('Press the number while the list is open to jump into that category.', '')
    for ($i = 0; $i -lt @($cats).Count -and $i -lt 9; $i++) {
        $n = @($script:Entries | Where-Object { $_.Category -eq $cats[$i] }).Count
        $lines += ('  ' + ($i + 1) + '   ' + $cats[$i] + '  (' + $n + ')')
    }
    $lines += ''
    $lines += 'Press 0 to see all of them again.'
    Show-Info 'Quick Paste - categories' ($lines -join "`r`n")
}

# ---------------------------------------------------------------------------
# The window
# ---------------------------------------------------------------------------
function Build-Window {
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $fontName = 'Segoe UI'
    try {
        $null = New-Object System.Drawing.FontFamily('Nirmala UI')
        $fontName = 'Nirmala UI'
    }
    catch { }
    $font = New-Object System.Drawing.Font($fontName, 11)

    # F10 opens the menu from anywhere in the window, not only from the list.
    if ('QpForm' -as [type]) {
        $form = New-Object QpForm
        $form.add_MenuKeyPressed({ Set-Mode 'menu' })
    }
    else { $form = New-Object System.Windows.Forms.Form }
    $form.Text = 'Quick Paste'
    $form.Width = 880
    $form.Height = 560
    $form.MinimumSize = New-Object System.Drawing.Size(660, 430)
    $form.StartPosition = 'CenterScreen'
    $form.KeyPreview = $true
    $form.TopMost = $true
    $form.ShowInTaskbar = $false
    $form.Font = $font
    $form.AccessibleName = 'Quick Paste'

    # The list goes in first, so the bars added after it dock around it.
    $list = New-Object System.Windows.Forms.ListBox
    $list.Dock = [System.Windows.Forms.DockStyle]::Fill
    $list.Font = $font
    $list.IntegralHeight = $false
    $list.BorderStyle = 'FixedSingle'
    $list.AccessibleName = 'List'
    $list.AccessibleDescription = 'Type to filter, Enter does the thing'
    $form.Controls.Add($list)

    # Buttons, for a mouse and for anyone who does not know the keys yet.
    $btnPaste = $null
    $btnNew = $null
    $btnEdit = $null
    $btnDelete = $null
    $btnBackup = $null
    $btnClose = $null
    try {
        $bar = New-Object System.Windows.Forms.FlowLayoutPanel
        $bar.Dock = [System.Windows.Forms.DockStyle]::Top
        $bar.Height = 46
        $bar.WrapContents = $false
        $bar.Padding = New-Object System.Windows.Forms.Padding(8, 8, 8, 6)
        $form.Controls.Add($bar)

        $mkBtn = {
            param($Text, $Name)
            $b = New-Object System.Windows.Forms.Button
            $b.Text = $Text
            $b.AutoSize = $true
            $b.AutoSizeMode = 'GrowAndShrink'
            $b.MinimumSize = New-Object System.Drawing.Size(88, 30)
            $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 0)
            $b.TabStop = $false
            $b.AccessibleName = $Name
            [void]$bar.Controls.Add($b)
            return $b
        }
        $btnPaste  = & $mkBtn 'Paste'  'Paste the selected entry'
        $btnNew    = & $mkBtn 'New'    'Add a new entry'
        $btnEdit   = & $mkBtn 'Edit'   'Edit the selected entry'
        $btnDelete = & $mkBtn 'Delete' 'Delete the selected entry'
        $btnBackup = & $mkBtn 'Backup' 'Back up the list'
        $btnClose  = & $mkBtn 'Close'  'Close this window'

        $btnPaste.Add_Click({ Invoke-Selection; $script:List.Focus() })
        $btnNew.Add_Click({ Add-NewEntry; $script:List.Focus() })
        $btnEdit.Add_Click({ Edit-SelectedEntry; $script:List.Focus() })
        $btnDelete.Add_Click({ Delete-SelectedEntry; $script:List.Focus() })
        $btnBackup.Add_Click({ Export-Backup; $script:List.Focus() })
        $btnClose.Add_Click({ Hide-Picker })
    }
    catch { }

    # A menu bar that mirrors the Control Alt M menu, for a mouse.
    $menuBar = $null
    try {
        $menuBar = New-Object System.Windows.Forms.MenuStrip
        $menuBar.Dock = [System.Windows.Forms.DockStyle]::Top
        $menuBar.Font = $font
        $menuBar.AccessibleName = 'Menu bar'

        $menuClick = {
            param($sender, $e)
            $t = ''
            if ($sender.Tag) { $t = [string]$sender.Tag }
            switch ($t) {
                'NEW'      { Add-NewEntry }
                'EDIT'     { Edit-SelectedEntry }
                'DEL'      { Delete-SelectedEntry }
                'PATH'     {
                    if ($script:Mode -eq 'entries') {
                        $en = Get-SelectedEntry
                        if ($en) { Copy-EntryPath -Entry $en }
                    }
                }
                'OPENFILE' { Open-SelectedByMode }
                'KEYS'     { Show-Keys }
                'CATS'     { Show-Categories }
                'ABOUT'    { Show-About }
                default    { if ($t) { Invoke-MenuAction -Key $t } }
            }
            if ($script:Form -and $script:Form.Visible -and $script:List) { $script:List.Focus() }
        }

        $mkItem = {
            param($Text, $Tag, $Short, $Letter)
            # The same letter as in the Control Alt M menu, in brackets, with
            # the letter itself underlined so Windows also takes it as the
            # mnemonic of this item.
            $label = $Text
            if (-not $Letter -and $Tag) {
                $id = [string]$Tag
                if ($id -eq 'KEYS') { $id = 'help' }
                $Letter = Get-MenuLetter -Id $id
            }
            if ($Letter) {
                $label = '(' + $Letter + ') ' + $Text
                $at = $Text.ToUpperInvariant().IndexOf([string]$Letter)
                if ($at -ge 0) { $label = '(' + $Letter + ') ' + $Text.Substring(0, $at) + '&' + $Text.Substring($at) }
            }
            $it = New-Object System.Windows.Forms.ToolStripMenuItem($label)
            $it.Tag = $Tag
            if ($Short) { $it.ShortcutKeyDisplayString = $Short }
            $it.Add_Click($menuClick)
            return $it
        }
        $mkSep = { New-Object System.Windows.Forms.ToolStripSeparator }

        $miFile = New-Object System.Windows.Forms.ToolStripMenuItem('&File')
        [void]$miFile.DropDownItems.Add((& $mkItem 'New entry' 'NEW' 'Ctrl+Shift+N' 'N'))
        [void]$miFile.DropDownItems.Add((& $mkItem 'Save the clipboard as an entry' 'saveclip' 'Ctrl+Alt+S'))
        [void]$miFile.DropDownItems.Add((& $mkSep))
        [void]$miFile.DropDownItems.Add((& $mkItem 'Back up' 'backup' 'Ctrl+Shift+B'))
        [void]$miFile.DropDownItems.Add((& $mkItem 'Import a backup' 'import' 'Ctrl+Shift+I'))
        [void]$miFile.DropDownItems.Add((& $mkSep))
        [void]$miFile.DropDownItems.Add((& $mkItem 'Start with Windows on or off' 'win' 'Ctrl+Shift+A'))
        [void]$miFile.DropDownItems.Add((& $mkSep))
        [void]$miFile.DropDownItems.Add((& $mkItem 'Exit Quick Paste' 'quit' 'Ctrl+Shift+Q'))
        [void]$menuBar.Items.Add($miFile)

        $miEdit = New-Object System.Windows.Forms.ToolStripMenuItem('&Edit')
        [void]$miEdit.DropDownItems.Add((& $mkItem 'Edit this entry' 'EDIT' 'Ctrl+Shift+E' 'E'))
        [void]$miEdit.DropDownItems.Add((& $mkItem 'Delete this entry' 'DEL' 'Delete' 'D'))
        [void]$miEdit.DropDownItems.Add((& $mkSep))
        [void]$miEdit.DropDownItems.Add((& $mkItem 'Open the file' 'OPENFILE' 'Ctrl+O' 'O'))
        [void]$miEdit.DropDownItems.Add((& $mkItem 'Copy the file path as text' 'PATH' 'Ctrl+Shift+C' 'P'))
        [void]$menuBar.Items.Add($miEdit)

        $miTools = New-Object System.Windows.Forms.ToolStripMenuItem('&Tools')
        [void]$miTools.DropDownItems.Add((& $mkItem 'Paste an entry' 'paste' 'Ctrl+Alt+P'))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Clipboard history' 'history' 'Ctrl+Alt+V'))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Keep clipboard history on or off' 'histtoggle' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Clear all clipboard history' 'histclear' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Collect copies and join them' 'collect' 'Ctrl+Alt+J'))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Quick note' 'note' 'Ctrl+Alt+Q'))
        [void]$miTools.DropDownItems.Add((& $mkItem 'New reminder' 'remindnew' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'My reminders' 'reminders' ''))
        [void]$miTools.DropDownItems.Add((& $mkSep))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Find a file' 'find' 'Ctrl+Alt+F'))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Add a folder for the finder' 'addfolder' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Folders the finder searches' 'folders' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Recent files' 'recent' 'Ctrl+Alt+R'))
        [void]$miTools.DropDownItems.Add((& $mkSep))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Timer for 25 minutes' 'timer25' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Timer for 5 minutes' 'timer5' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Timer, another number of minutes' 'timerc' 'Ctrl+Alt+T'))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Stop the timer' 'timerstop' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Calculator' 'calc' 'Ctrl+Alt+K'))
        [void]$miTools.DropDownItems.Add((& $mkSep))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Speech: Auto / Always / Off' 'speech' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Letters in the list: filter or run' 'letters' ''))
        [void]$miTools.DropDownItems.Add((& $mkSep))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Battery status now' 'battstat' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Battery alarm settings' 'battset' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Startup programs' 'startup' ''))
        [void]$miTools.DropDownItems.Add((& $mkItem 'Disk space' 'disk' ''))
        [void]$menuBar.Items.Add($miTools)

        $miHelp = New-Object System.Windows.Forms.ToolStripMenuItem('&Help')
        [void]$miHelp.DropDownItems.Add((& $mkItem 'All the keys' 'KEYS' 'F1'))
        [void]$miHelp.DropDownItems.Add((& $mkItem 'Categories and their numbers' 'CATS' 'F2' 'C'))
        [void]$miHelp.DropDownItems.Add((& $mkSep))
        [void]$miHelp.DropDownItems.Add((& $mkItem 'Check for updates' 'update' ''))
        [void]$miHelp.DropDownItems.Add((& $mkItem 'About Quick Paste' 'ABOUT' '' 'A'))
        [void]$menuBar.Items.Add($miHelp)

        # Windows runs an item when its underlined letter is pressed. A few
        # items carry a letter that is not in their own words, so there is
        # nothing to underline; this catches those, and only those.
        $letterKey = {
            param($sender, $e)
            $want = [string]$e.KeyCode
            if ($want -notmatch '^[A-Z]$') { return }
            foreach ($it in @($sender.Items)) {
                if (-not ($it -is [System.Windows.Forms.ToolStripMenuItem])) { continue }
                if ($it.HasDropDownItems) { continue }
                $txt = [string]$it.Text
                if ($txt -match '&') { continue }
                $m = [regex]::Match($txt, '^\(([A-Z])\)')
                if ($m.Success -and $m.Groups[1].Value -eq $want) {
                    $e.Handled = $true
                    $e.SuppressKeyPress = $true
                    $it.PerformClick()
                    return
                }
            }
        }
        foreach ($mm in @($miFile, $miEdit, $miTools, $miHelp)) { $mm.DropDown.Add_KeyDown($letterKey) }

        $form.Controls.Add($menuBar)
        $form.MainMenuStrip = $menuBar
    }
    catch { }

    # A status line: what this window is, where a paste goes, and the filter.
    try {
        $statusBar = New-Object System.Windows.Forms.StatusStrip
        $statusBar.Font = $font
        $statusBar.SizingGrip = $false
        $statusLeft = New-Object System.Windows.Forms.ToolStripStatusLabel
        $statusLeft.Spring = $true
        $statusLeft.TextAlign = 'MiddleLeft'
        $statusRight = New-Object System.Windows.Forms.ToolStripStatusLabel
        $statusRight.TextAlign = 'MiddleRight'
        [void]$statusBar.Items.Add($statusLeft)
        [void]$statusBar.Items.Add($statusRight)
        $form.Controls.Add($statusBar)
        $script:StatusLabel = $statusLeft
        $script:StatusRight = $statusRight
    }
    catch { }

    $script:Form = $form
    $script:List = $list
    $script:Status = $script:StatusLabel
    $script:BtnMain = $btnPaste
    $script:MenuBar = $menuBar

    # Right click, the Applications key and Shift F10 all open the row menu.
    $list.ContextMenu = Build-EntryMenu
    $list.Add_MouseDown({
        param($sender, $e)
        if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Right) {
            $i = $sender.IndexFromPoint($e.Location)
            if ($i -ge 0) { $sender.SelectedIndex = $i }
        }
    })
    # Double click does what Enter does.
    $list.Add_DoubleClick({ Invoke-Selection })

    $list.Add_KeyDown({
        param($sender, $e)

        # Arrows, Home, End and PageUp/PageDown stay with the list, so the
        # screen reader reads each item as the selection moves.
        $k = [string]$e.KeyCode
        $nav = @('Up', 'Down', 'Left', 'Right', 'Home', 'End', 'PageUp', 'PageDown', 'Tab')
        if ($nav -contains $k) { return }

        if ($e.Control -and $e.Shift) {
            $csKeys = @('N', 'E', 'B', 'I', 'C', 'A', 'Q')
            if ($csKeys -notcontains $k) { return }
            $e.Handled = $true
            $e.SuppressKeyPress = $true
            switch ($k) {
                'N' { Add-NewEntry }
                'E' { Edit-SelectedEntry }
                'B' { Export-Backup }
                'I' { Import-Backup }
                'C' {
                    if ($script:Mode -eq 'entries') {
                        $en = Get-SelectedEntry
                        if ($en) { Copy-EntryPath -Entry $en }
                    }
                }
                'A' { Toggle-Startup }
                'Q' { Stop-App }
            }
            return
        }

        # Shift F10 is left to Windows, which opens the entry menu with it.
        if ($e.Shift -and $k -eq 'F10') { return }

        if ($e.Control -and -not $e.Alt -and $k -match '^(D|NumPad)([1-9])$') {
            $number = $Matches[2]
            $e.Handled = $true
            $e.SuppressKeyPress = $true
            Invoke-Shortcut -Number $number
            return
        }

        if ($e.Control) {
            if (@('O', 'P', 'L') -notcontains $k) { return }
            $e.Handled = $true
            $e.SuppressKeyPress = $true
            switch ($k) {
                'O' { Open-SelectedByMode }
                'P' { Toggle-Pin }
                'L' { Paste-CleanLine }
            }
            return
        }

        $plain = @('Return', 'Escape', 'Delete', 'F1', 'F2', 'F3', 'F9', 'F10')
        if ($plain -notcontains $k) { return }
        $e.Handled = $true
        $e.SuppressKeyPress = $true

        switch ($k) {
            'Return' { Invoke-Selection }
            'Escape' { Escape-Pressed }
            'Delete' { Delete-InMode }
            'F1'     { Show-Keys }
            'F2'     { Show-Categories }
            'F3'     {
                if ($script:Mode -eq 'entries') {
                    $en = Get-SelectedEntry
                    if ($en) { Show-EntryPreview -Entry $en }
                }
            }
            'F9'     { Save-ClipboardAsEntry }
            'F10'    { Set-Mode 'menu' }
        }
    })

    $list.Add_KeyPress({
        param($sender, $e)
        $code = [int]$e.KeyChar

        if ($code -eq 8) {
            if ($script:Filter.Length -gt 0) {
                $script:Filter = $script:Filter.Substring(0, $script:Filter.Length - 1)
                Update-List
            }
            $e.Handled = $true
            return
        }
        if ($code -eq 13 -or $code -eq 27) { $e.Handled = $true; return }
        if ($code -lt 32) { return }

        $ch = [string]$e.KeyChar

        if ($script:Mode -eq 'findresults') {
            $script:Mode = 'find'
            $script:Filter = $ch
            Update-Title
            Update-List
            $e.Handled = $true
            return
        }

        if ($script:Mode -eq 'menu' -and -not $script:Filter -and $ch -match '^[A-Za-z]$') {
            # The letter in brackets runs that item at once. No arrows needed.
            $mods = [System.Windows.Forms.Control]::ModifierKeys
            if ($mods -eq [System.Windows.Forms.Keys]::None) {
                $want = $ch.ToUpperInvariant()
                $hit = @(Get-MenuItems | Where-Object { $_.Mnemonic -eq $want }) | Select-Object -First 1
                if ($hit) {
                    $e.Handled = $true
                    $e.SuppressKeyPress = $true
                    Invoke-MenuAction -Key $hit.Key
                    return
                }
            }
        }

        if ($script:Mode -eq 'entries' -and (Get-ListLetters) -eq 'run' -and -not $script:Filter -and -not $script:Searching) {
            # A plain letter runs the menu command with that letter.
            if ($ch -eq '/') {
                $script:Searching = $true
                Update-List
                $e.Handled = $true
                return
            }
            if ($ch -match '^[A-Za-z]$') {
                $mods = [System.Windows.Forms.Control]::ModifierKeys
                if ($mods -eq [System.Windows.Forms.Keys]::None) {
                    $want = $ch.ToUpperInvariant()
                    $hit = @(Get-MenuItems | Where-Object { $_.Mnemonic -eq $want }) | Select-Object -First 1
                    if ($hit) {
                        $e.Handled = $true
                        $e.SuppressKeyPress = $true
                        Invoke-MenuAction -Key $hit.Key
                        return
                    }
                }
            }
        }

        if ($script:Mode -eq 'entries') {
            if (-not $script:Filter -and $ch -eq '0') {
                $script:Category = ''
                Update-List
                $e.Handled = $true
                return
            }
            if (-not $script:Filter -and $ch -match '^[1-9]$') {
                $cats = Get-Categories
                $i = [int]$ch - 1
                if ($i -lt @($cats).Count) {
                    $script:Category = $cats[$i]
                    Update-List
                }
                else {
                    Show-Categories
                }
                $e.Handled = $true
                return
            }
        }

        $script:Filter = $script:Filter + $ch
        Update-List
        $e.Handled = $true
    })

    $form.Add_Deactivate({
        $script:Form.TopMost = $false
    })

    $form.Add_FormClosing({
        param($sender, $e)
        if (-not $script:ReallyQuit) {
            $e.Cancel = $true
            Hide-Picker
        }
    })

    $tFast = New-Object System.Windows.Forms.Timer
    $tFast.Interval = 1000
    $tFast.Add_Tick({ Check-ClipClear; Check-Timer; Check-DiskScan; Check-Reminders; Check-AlarmRing })
    $tFast.Start()
    $script:TimerFast = $tFast

    $tSlow = New-Object System.Windows.Forms.Timer
    $tSlow.Interval = 15000
    $tSlow.Add_Tick({ Check-Battery })
    $tSlow.Start()
    $script:TimerSlow = $tSlow

    $tClip = New-Object System.Windows.Forms.Timer
    $tClip.Interval = 800
    $tClip.Add_Tick({
        Check-Clipboard
        # The list is open but you moved to another app: follow you there.
        if ($script:Form.Visible -and [QpNative]::ForegroundPid() -ne $script:MyPid) { Update-Target; Update-Title }
    })
    $tClip.Start()
    $script:TimerClip = $tClip

    return $form
}

function Update-Target {
    # Remember the last window that was not ours: that is where a paste goes.
    $hwnd = [QpNative]::Foreground()
    $pid2 = [QpNative]::ForegroundPid()
    if ($pid2 -eq 0 -or $pid2 -eq $script:MyPid) { return }
    $title = [QpNative]::ForegroundTitle()
    if (-not $title) { return }
    $script:Target = @{
        Hwnd    = $hwnd
        Pid     = $pid2
        Process = [QpNative]::ProcessNameOf($pid2)
        Title   = $title
    }
}

function Show-Picker {
    param([string]$Mode = 'entries')

    $inFront = ([QpNative]::ForegroundPid() -eq $script:MyPid)
    if ($script:Form.Visible -and $inFront -and $script:Mode -eq $Mode) {
        Hide-Picker
        return
    }

    if (-not $inFront) {
        $script:Target = $null
        Update-Target
    }
    elseif (-not $script:Form.Visible) {
        $script:Target = $null
    }

    $script:Mode = $Mode
    $script:Filter = ''
    $script:Category = ''

    if ($Mode -eq 'recent') { Load-Recent }
    if ($Mode -eq 'startup') { Load-Startup }
    if ($Mode -eq 'disk') { Start-DiskScan }

    Update-Title
    Update-List

    $script:Form.Show()
    $script:Form.TopMost = $true
    $script:Form.Activate()
    [void][QpNative]::SetForegroundWindow($script:Form.Handle)
    $script:List.Focus()
}

function Stop-App {
    try {
        if ($script:Hotkeys) {
            foreach ($h in @($script:HotkeyTable)) { $script:Hotkeys.Unreg([int]$h.Id) }
        }
    }
    catch { }
    $script:ReallyQuit = $true
    Stop-AlarmRing
    if ($script:ClearAt) { $script:ClearAt = Get-Date; Check-ClipClear }
    try { [QpNative]::NvdaStop() } catch { }
    try { if ($script:Synth) { $script:Synth.Dispose() } } catch { }
    try { if ($script:DiskRunspace) { $script:DiskRunspace.Dispose() } } catch { }
    try { if (Test-Path -LiteralPath $script:PidFile) { Remove-Item -LiteralPath $script:PidFile -Force } } catch { }
    [System.Windows.Forms.Application]::Exit()
}

# ---------------------------------------------------------------------------
# Install: copy everything into the user's own folder, start with Windows, run
# ---------------------------------------------------------------------------
function Get-GuideText {
    # The guide that goes next to the README: one page, English then
    # Malayalam, plain HTML with no scripts and nothing from the internet.
    return @'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Quick Paste - a guide in English and Malayalam</title>
<style>
  html { background: #ffffff; }
  body {
    margin: 0;
    padding: 1.25rem 1rem 3rem;
    background: #ffffff;
    color: #141414;
    font-family: "Segoe UI", "Nirmala UI", "Noto Sans Malayalam", "Manjari", Tahoma, sans-serif;
    font-size: 1.15rem;
    line-height: 1.8;
  }
  main { max-width: 46rem; margin: 0 auto; }
  h1 { font-size: 2rem; line-height: 1.35; margin: 0.5rem 0 0.25rem; }
  h2 {
    font-size: 1.6rem; line-height: 1.45;
    margin: 3rem 0 0.5rem;
    padding: 0.4rem 0 0.4rem;
    border-top: 4px solid #0b4f9e;
    border-bottom: 2px solid #cccccc;
  }
  h3 {
    font-size: 1.4rem; line-height: 1.5;
    margin: 2.25rem 0 0.5rem;
    padding-bottom: 0.25rem;
    border-bottom: 2px solid #cccccc;
  }
  p, li { max-width: 42rem; }
  .lead { font-size: 1.2rem; }
  ul, ol { padding-left: 1.4rem; }
  li { margin: 0.4rem 0; }
  a { color: #0b4f9e; }
  a:focus, a:hover { outline: 3px solid #0b4f9e; outline-offset: 2px; }
  .langbar { margin: 0 0 1rem; }
  .langbar ul { list-style: none; padding: 0; margin: 0; }
  .langbar li { display: inline-block; margin: 0 0.75rem 0.5rem 0; }
  .langbar a {
    display: inline-block;
    padding: 0.5rem 1.1rem;
    border: 2px solid #0b4f9e;
    border-radius: 6px;
    font-size: 1.2rem;
    font-weight: 700;
    text-decoration: none;
  }
  kbd {
    font-family: inherit;
    font-weight: 700;
    background: #f0f0f0;
    border: 1px solid #c8c8c8;
    border-radius: 4px;
    padding: 0.05rem 0.35rem;
  }
  code { font-family: Consolas, "Courier New", monospace; font-size: 0.95em; }
  table { width: 100%; border-collapse: collapse; margin: 0.75rem 0 1rem; }
  caption { text-align: left; font-weight: 700; padding: 0.25rem 0 0.5rem; }
  th, td {
    text-align: left; vertical-align: top;
    padding: 0.5rem 0.6rem;
    border-bottom: 1px solid #d5d5d5;
  }
  th { background: #f4f4f4; }
  .note {
    border-left: 6px solid #0b4f9e;
    background: #f6f8fb;
    padding: 0.6rem 0.9rem;
    margin: 1rem 0;
  }
  .back { margin-top: 2rem; font-size: 1rem; }
</style>
</head>
<body>
<main>

<nav class="langbar" aria-label="Choose a language">
<ul>
  <li><a href="#english">English</a></li>
  <li><a href="#malayalam" lang="ml">മലയാളം</a></li>
</ul>
</nav>

<h1 id="top">Quick Paste - a guide in English and <span lang="ml">മലയാളം</span></h1>
<p class="lead">This page is in two languages. English comes first, then Malayalam. <span lang="ml">ഈ പേജ് രണ്ടു ഭാഷയിൽ ആണ്. ആദ്യം ഇംഗ്ലീഷ്, പിന്നെ മലയാളം.</span></p>

<h2 id="english">English</h2>
<h3 id="en-contents">Contents</h3>
<ol>
  <li><a href="#en-what">What it is</a></li>
  <li><a href="#en-install">How to install it</a></li>
  <li><a href="#en-first">Your first entry</a></li>
  <li><a href="#en-keys">The keys</a></li>
  <li><a href="#en-battery">The battery alarm, and how to stop it</a></li>
  <li><a href="#en-reminders">Reminders</a></li>
  <li><a href="#en-backup">Backup, and the password</a></li>
  <li><a href="#en-speech">Speech, and how to turn it off</a></li>
  <li><a href="#en-where">Where things are kept</a></li>
  <li><a href="#en-updates">Updates</a></li>
  <li><a href="#en-trouble">If something does not work</a></li>
  <li><a href="#en-source">The source code</a></li>
</ol>

<section aria-labelledby="en-what">
<h3 id="en-what">What it is</h3>
<p>You save a name and either a piece of text or a file. Later you press one key, pick the name, and the text is pasted into whatever you were doing.</p>
<p>It is not only for Aadhaar. It is for anything you need often. For example:</p>
<ul>
  <li>an Aadhaar card, a passport, a driving licence</li>
  <li>an SSLC book, a degree certificate, a TC</li>
  <li>a UPI ID, a bank account number</li>
  <li>a photo, or your signature</li>
  <li>an address, a phone number, or a paragraph you type again and again</li>
</ul>
<p>It also does a few other jobs:</p>
<ul>
  <li>a clipboard history, so you can paste something you copied earlier</li>
  <li>a file finder, and a list of recent files</li>
  <li>a timer that speaks, and a speaking calculator</li>
  <li>a battery alarm that rings when the battery is full, and when it is low</li>
  <li>reminders, and quick notes</li>
</ul>
<p>Nothing goes on the internet. There is no account and no server. Everything stays on the computer it is installed on.</p>
<p>It works without a screen reader. If a screen reader is running, it speaks through it. The alarm rings with its own bell, so you hear it either way.</p>
</section>

<section aria-labelledby="en-install">
<h3 id="en-install">How to install it</h3>
<p>You were given one zip file. It holds six files. Do these three things, in this order.</p>
<ol>
  <li><strong>Download</strong> the zip file to the computer. If it is already in your Downloads folder, this part is done.</li>
  <li><strong>Extract</strong> it. Right-click the zip file, choose <em>Extract All</em>, then choose <em>Extract</em>. A folder opens with the files inside it.</li>
  <li>Open that folder and <strong>double-click Install-QuickPaste.cmd</strong>. That is the only file you need to double-click.</li>
</ol>
<p>A box then says Quick Paste is installed. Press <kbd>Enter</kbd> to close it.</p>
<p>If Windows shows a blue box saying <em>Windows protected your PC</em>, that is normal for a new program. Press <kbd>Tab</kbd> until <em>More info</em> is selected, press <kbd>Enter</kbd>, then press <kbd>Tab</kbd> until <em>Run anyway</em> is selected, and press <kbd>Enter</kbd>. You only do this once.</p>
<p>Quick Paste copies itself into your own folder, starts itself, and from then on starts by itself every time Windows starts. You never have to open it again.</p>
<p>If you want to install it again later, for example after getting a newer copy, double-click the same file again. It replaces the old copy and keeps your list.</p>
<p class="note">Nothing else is installed. There is no driver, no service, and no change to Windows itself.</p>
</section>

<section aria-labelledby="en-first">
<h3 id="en-first">Your first entry</h3>
<ol>
  <li>Press <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>P</kbd>. The Quick Paste window opens.</li>
  <li>Press <kbd>Control</kbd> <kbd>Shift</kbd> <kbd>N</kbd>. A form opens for a new entry.</li>
  <li>Type a name. For example: <em>Aadhaar number</em>.</li>
  <li>Press <kbd>Tab</kbd> to Category and type one. For example: <em>ID cards</em>. You can leave it empty.</li>
  <li>Choose <em>A text snippet</em> or <em>A file on this computer</em>.</li>
  <li>If it is text, type it or paste it. If it is a file, press <kbd>Tab</kbd> to the path, press the Browse button, and pick the file.</li>
  <li>Press <kbd>Tab</kbd> to Save and press <kbd>Enter</kbd>.</li>
</ol>
<p>Now open any other program, put the cursor where the text should go, press <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>P</kbd>, type a few letters of the name, and press <kbd>Enter</kbd>. The text is pasted there.</p>
<p>A quicker way: copy something first, then press <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>S</kbd> from any program. The form opens already filled in. Type a name and save.</p>
</section>

<section aria-labelledby="en-keys">
<h3 id="en-keys">The keys</h3>
<p>Every screen can be used with the keyboard alone, and also with a mouse. There is a menu bar at the top of the window, a row of buttons, and a line at the bottom that says where a paste will go.</p>
<p>The menu, <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>M</kbd>, holds everything. Each item starts with its own letter in brackets, for example <em>(N) New reminder</em>. Press that letter while the menu is open and the item runs straight away.</p>
<p>There is a setting called <em>Letters in the list</em>, in the menu under Tools. It decides what a plain letter does while your list of entries is open:</p>
<ul>
  <li><em>Filter entries</em>, the default: a letter starts a filter, so you can type part of a name to find it.</li>
  <li><em>Run menu commands</em>: a letter runs the menu command with that letter, and you start a filter with a slash, <kbd>/</kbd>.</li>
</ul>

<table>
<caption>Every key, and what it does</caption>
<thead>
<tr><th scope="col">Key</th><th scope="col">What it does</th><th scope="col">Where</th></tr>
</thead>
<tbody>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>P</kbd></td><td>Open your entries</td><td>Anywhere</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>M</kbd></td><td>Open the menu of everything</td><td>Anywhere</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>V</kbd></td><td>Clipboard history</td><td>Anywhere</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>F</kbd></td><td>Find a file</td><td>Anywhere</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>R</kbd></td><td>Recent files</td><td>Anywhere</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>T</kbd></td><td>Timer</td><td>Anywhere</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>K</kbd></td><td>Calculator</td><td>Anywhere</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>S</kbd></td><td>Save what is on the clipboard as an entry</td><td>Anywhere</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>Q</kbd></td><td>Quick note</td><td>Anywhere</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>J</kbd></td><td>Collect copies; press again to join them into one</td><td>Anywhere</td></tr>
<tr><td>A letter</td><td>Filter what is showing</td><td>In the list</td></tr>
<tr><td><kbd>1</kbd> to <kbd>9</kbd></td><td>Jump into that category</td><td>In the list</td></tr>
<tr><td><kbd>0</kbd></td><td>Back to all categories</td><td>In the list</td></tr>
<tr><td><kbd>/</kbd></td><td>Start a filter, when letters run menu commands</td><td>In the list</td></tr>
<tr><td><kbd>Up</kbd> <kbd>Down</kbd></td><td>Move through the list</td><td>In the list</td></tr>
<tr><td><kbd>Enter</kbd></td><td>Do the thing: paste, open, choose, search</td><td>In the list</td></tr>
<tr><td><kbd>Escape</kbd></td><td>Clear the filter, go back one step, then close</td><td>In the list</td></tr>
<tr><td><kbd>F10</kbd></td><td>The menu</td><td>In the list</td></tr>
<tr><td><kbd>F1</kbd></td><td>The list of keys</td><td>In the list</td></tr>
<tr><td><kbd>F2</kbd></td><td>Your categories and their numbers</td><td>In the list</td></tr>
<tr><td><kbd>F3</kbd></td><td>Read the selected entry in full</td><td>In the list</td></tr>
<tr><td><kbd>F9</kbd></td><td>Save the clipboard as an entry</td><td>In the list</td></tr>
<tr><td><kbd>Delete</kbd></td><td>Delete the selected entry, or a clipboard item, or a reminder</td><td>In the list</td></tr>
<tr><td><kbd>Applications</kbd> key</td><td>Shortcut, clean-line paste, clipboard clearing, edit, delete</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>1</kbd> to <kbd>9</kbd></td><td>Paste the entry that has that number</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>O</kbd></td><td>Open the selected file</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>P</kbd></td><td>Pin or unpin a clipboard history item</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>L</kbd></td><td>Paste as one clean line</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>C</kbd></td><td>Copy the selected file path as text</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>N</kbd></td><td>New entry</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>E</kbd></td><td>Edit the entry</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>B</kbd></td><td>Back up</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>I</kbd></td><td>Import a backup</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>A</kbd></td><td>Start with Windows on or off</td><td>In the list</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>Q</kbd></td><td>Quit Quick Paste</td><td>In the list</td></tr>
<tr><td>A letter in brackets</td><td>Run that item straight away</td><td>In the menu</td></tr>
<tr><td><kbd>Up</kbd> <kbd>Down</kbd>, <kbd>Enter</kbd></td><td>Move to an item and run it</td><td>In the menu</td></tr>
<tr><td><kbd>Escape</kbd></td><td>Back to your entries</td><td>In the menu</td></tr>
</tbody>
</table>

<p>A file entry asks before it goes into a chat program or a web browser, every time, and the default answer is No. For other programs it asks the first time and remembers your Yes.</p>
</section>

<section aria-labelledby="en-battery">
<h3 id="en-battery">The battery alarm, and how to stop it</h3>
<p>When the battery is full and the charger is still plugged in, Quick Paste rings like a bell. It rings four times, waits, and rings again every few minutes until you unplug the charger.</p>
<p>The same happens when the battery is low. That one stops when you plug the charger in.</p>
<p>The ringing is a sound Quick Paste makes itself. You hear it with every screen reader off, with speech set to Off, and on a computer that has no screen reader at all.</p>
<p>At the same time it says a sentence out loud, if a screen reader is running, and puts a small box on the screen. So it reaches you whether you are listening, looking, or neither.</p>
<p><strong>To stop the ringing:</strong></p>
<ul>
  <li>Unplug the charger, for the full-battery alarm. Or plug it in, for the low-battery alarm. The ringing stops within a second.</li>
  <li>If you want it quiet without touching the cable, open the menu with <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>M</kbd>, choose <em>Battery alarm settings</em>, and clear the first box.</li>
</ul>
<p>Pressing OK on the box only closes the box. The ringing carries on until the charger moves, which is the point of it.</p>
<p>The same screen sets the two percentages and how many minutes between rings.</p>
</section>

<section aria-labelledby="en-reminders">
<h3 id="en-reminders">Reminders</h3>
<p>In the menu, <em>New reminder</em> asks what to remind you of and when. It understands <em>3 pm</em>, <em>15:30</em>, or a plain number of minutes such as <em>20</em>.</p>
<p>When the time comes, it rings, says the reminder, and puts a box on the screen.</p>
<p><em>My reminders</em>, in the same menu, lists them, soonest first. Delete removes the one you are on, after asking.</p>
<p class="note">Quick Paste has to be running for a reminder to ring. It starts with Windows, so normally it is running. If it was closed and you open it later, a reminder that was missed rings as soon as it starts. It is late, not lost.</p>
</section>

<section aria-labelledby="en-backup">
<h3 id="en-backup">Backup, and the password</h3>
<p>Your list is locked to your Windows account on this computer. That protects it, but it also means another computer cannot read it. A backup is how you move your list somewhere else.</p>
<p>Press <kbd>Control</kbd> <kbd>Shift</kbd> <kbd>B</kbd> and choose one of three kinds:</p>
<ul>
  <li><strong>Names and paths only.</strong> Small. On another computer the files have to be put back at the same paths.</li>
  <li><strong>Names, paths and copies of the files.</strong> Bigger, and it carries the documents themselves.</li>
  <li><strong>Everything, locked with a password.</strong> The same as the second one, but the backup cannot be opened without the password you type.</li>
</ul>
<p>The first two are ordinary zip files. Anyone who has the file can open it, so keep it to yourself.</p>
<p>For the third, Quick Paste asks for the password twice, inside its own small window. The password is never written down anywhere, not in a file and not in the backup. If you forget it, the backup cannot be opened. Nobody can recover it, so write the password somewhere safe.</p>
<p><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>I</kbd> brings a backup back, of any of the three kinds. It names out loud any entry whose file is not on this computer yet.</p>
</section>

<section aria-labelledby="en-speech">
<h3 id="en-speech">Speech, and how to turn it off</h3>
<p>Nothing here needs a screen reader. It speaks through your screen reader when one is running, which is how Malayalam is read in the right voice. The battery bell and the timer make their own sound.</p>
<p>There are three settings, in the menu as <em>Speech</em>:</p>
<ul>
  <li><strong>Auto</strong>, the default. It speaks only through the screen reader, and only while one is running. With none running it says nothing at all, so a sighted person is never talked at.</li>
  <li><strong>Always.</strong> It uses the screen reader when there is one, and Windows speech when there is not.</li>
  <li><strong>Off.</strong> It never speaks. The bell and the timer still sound.</li>
</ul>
<p>Open the menu with <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>M</kbd> and choose the item that starts with <em>Speech is</em>. Each press moves to the next setting and says the new one. The line at the bottom of the window shows which one is set.</p>
</section>

<section aria-labelledby="en-where">
<h3 id="en-where">Where things are kept</h3>
<ul>
  <li>The program itself: <code>%LOCALAPPDATA%\QuickPaste</code></li>
  <li>Your list: <code>%APPDATA%\QuickPaste\vault.dat</code></li>
  <li>Your documents: wherever they already are. Quick Paste stores the path, and never moves or copies a file unless you make a backup that carries copies.</li>
</ul>
<p>The list is encrypted to your Windows account. Another program cannot read it as text, and another computer cannot open it.</p>
<p>Nothing is sent anywhere. There is no internet connection, no account, and no server.</p>
</section>

<section aria-labelledby="en-updates">
<h3 id="en-updates">Updates</h3>
<p>There is no automatic update. Quick Paste never connects to the internet and downloads nothing.</p>
<p>The menu has one item, <em>Check for updates</em>. It opens the update page in your own web browser, and it does that only when you press it. The program itself makes no request of any kind.</p>
<p>The address it opens is shown in the About box, so you can see exactly where it goes.</p>
</section>

<section aria-labelledby="en-trouble">
<h3 id="en-trouble">If something does not work</h3>
<ul>
  <li><strong>A key does nothing.</strong> Another program may already use that key. Quick Paste says so when it starts, and names the ones it could not get. Everything still works while its window is open.</li>
  <li><strong>Nothing is pasted.</strong> Press <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>P</kbd> again and press <kbd>Enter</kbd> again. If the program you are pasting into runs as administrator, Windows blocks a paste from an ordinary program; that is Windows, not Quick Paste.</li>
  <li><strong>A file will not attach.</strong> Press <kbd>Control</kbd> <kbd>O</kbd> to check the file is really there. If the list says the file is missing, press <kbd>Control</kbd> <kbd>Shift</kbd> <kbd>E</kbd> and point the entry at the file again.</li>
  <li><strong>Windows says "Windows protected your PC".</strong> Press <kbd>Tab</kbd> to <em>More info</em>, press <kbd>Enter</kbd>, press <kbd>Tab</kbd> to <em>Run anyway</em>, press <kbd>Enter</kbd>. Once only.</li>
  <li><strong>You want it gone.</strong> Press <kbd>Control</kbd> <kbd>Shift</kbd> <kbd>Q</kbd> to quit it. To remove it completely, delete the two folders named above, and remove the Quick Paste shortcut from the Startup folder.</li>
</ul>
</section>

<section aria-labelledby="en-source">
<h3 id="en-source">The source code</h3>
<p>This is not a black box. The file <strong>QuickPaste.ps1</strong>, in the same folder as this guide, is the whole program, in plain text. Anyone who can read a little code can read all of it and see exactly what it does.</p>
<p>There is a short page about it too: <a href="Source.html">Source.html</a>, in this same folder.</p>
<p>It is written in Windows PowerShell, which is already part of Windows. That is why there is nothing else to download, and why it can be read rather than trusted.</p>
</section>

<p class="back"><a href="#top">Back to the top</a></p>

<h2 id="malayalam" lang="ml">മലയാളം</h2>
<h3 id="ml-contents" lang="ml">ഉള്ളടക്കം</h3>
<ol lang="ml">
  <li><a href="#ml-what">ഇത് എന്താണ്</a></li>
  <li><a href="#ml-install">ഇൻസ്റ്റാൾ ചെയ്യുന്ന വിധം</a></li>
  <li><a href="#ml-first">ആദ്യത്തെ entry</a></li>
  <li><a href="#ml-keys">കീകൾ</a></li>
  <li><a href="#ml-battery">battery alarm, അത് എങ്ങനെ നിർത്താം</a></li>
  <li><a href="#ml-reminders">reminders</a></li>
  <li><a href="#ml-backup">backup-ഉം password-ഉം</a></li>
  <li><a href="#ml-speech">speech, അത് എങ്ങനെ off ചെയ്യാം</a></li>
  <li><a href="#ml-where">ഫയലുകൾ എവിടെ സൂക്ഷിക്കുന്നു</a></li>
  <li><a href="#ml-updates" lang="ml">അപ്ഡേറ്റുകൾ</a></li>
  <li><a href="#ml-trouble">എന്തെങ്കിലും ശരിയാകുന്നില്ലെങ്കിൽ</a></li>
  <li><a href="#ml-source">source code</a></li>
</ol>

<section aria-labelledby="ml-what" lang="ml">
<h3 id="ml-what">ഇത് എന്താണ്</h3>
<p>ഒരു പേരും, ഒരു കഷണം text-ഉം അല്ലെങ്കിൽ ഒരു file-ഉം, ഇത് രണ്ടും കൂടി സേവ് ചെയ്യുന്നു. പിന്നീട് ഒരു കീ അമർത്തി പേര് തിരഞ്ഞെടുത്താൽ, നിങ്ങൾ ജോലി ചെയ്യുന്നിടത്ത് അത് paste ആകും.</p>
<p>Aadhaar മാത്രമല്ല. പലപ്പോഴും ആവശ്യം വരുന്ന ഏതും ഇതിൽ വെക്കാം. ഉദാഹരണത്തിന്:</p>
<ul>
  <li>Aadhaar card, passport, driving licence</li>
  <li>SSLC book, degree certificate, TC</li>
  <li>UPI ID, bank account number</li>
  <li>ഒരു photo, നിങ്ങളുടെ signature</li>
  <li>വിലാസം, phone number, അല്ലെങ്കിൽ വീണ്ടും വീണ്ടും type ചെയ്യേണ്ട ഒരു paragraph</li>
</ul>
<p>കൂടാതെ കുറെ മറ്റു ജോലികളും ഇത് ചെയ്യും:</p>
<ul>
  <li>clipboard history. മുൻപ് copy ചെയ്തത് വീണ്ടും paste ചെയ്യാം.</li>
  <li>file finder, recent files-ന്റെ list</li>
  <li>സംസാരിക്കുന്ന timer, സംസാരിക്കുന്ന calculator</li>
  <li>battery alarm. battery full ആകുമ്പോഴും കുറയുമ്പോഴും മണി അടിക്കും.</li>
  <li>reminders, quick notes</li>
</ul>
<p>ഇതിൽ നിന്ന് ഒന്നും internet-ൽ പോകുന്നില്ല. account ഇല്ല, server ഇല്ല. എല്ലാം ഈ കമ്പ്യൂട്ടറിൽ തന്നെ നിൽക്കും.</p>
<p>screen reader ഇല്ലാതെയും ഇത് ഉപയോഗിക്കാം. screen reader ഉണ്ടെങ്കിൽ അതിലൂടെ സംസാരിക്കും. alarm-ന്റെ മണി അത് തന്നെ അടിക്കും, അതുകൊണ്ട് രണ്ടു സാഹചര്യത്തിലും കേൾക്കാം.</p>
</section>

<section aria-labelledby="ml-install" lang="ml">
<h3 id="ml-install">ഇൻസ്റ്റാൾ ചെയ്യുന്ന വിധം</h3>
<p>നിങ്ങൾക്ക് കിട്ടിയത് ഒരു zip file ആണ്. അതിൽ ആറു file ഉണ്ട്. ഈ മൂന്നു കാര്യങ്ങൾ ഈ ക്രമത്തിൽ ചെയ്യുക.</p>
<ol>
  <li><strong>Download</strong> ചെയ്യുക. ആ zip file കമ്പ്യൂട്ടറിലേക്ക് download ചെയ്യുക. അത് ഇതിനകം Downloads folder-ൽ ഉണ്ടെങ്കിൽ ഈ ഭാഗം കഴിഞ്ഞു.</li>
  <li><strong>Extract</strong> ചെയ്യുക. zip file-ന്റെ മേൽ right-click ചെയ്ത് <em>Extract All</em> തിരഞ്ഞെടുക്കുക, പിന്നെ <em>Extract</em> അമർത്തുക. file-കൾ ഉള്ള ഒരു folder തുറക്കും.</li>
  <li>ആ folder തുറന്ന് <strong>Install-QuickPaste.cmd</strong> എന്ന file double-click ചെയ്യുക. double-click ചെയ്യേണ്ടത് ആ ഒരു file മാത്രമാണ്.</li>
</ol>
<p>പിന്നെ Quick Paste ഇൻസ്റ്റാൾ ആയി എന്ന് ഒരു box പറയും. അത് അടയ്ക്കാൻ <kbd>Enter</kbd> അമർത്തുക.</p>
<p>Windows ഒരു നീല box കാട്ടി <em>Windows protected your PC</em> എന്നു പറഞ്ഞാൽ പേടിക്കേണ്ട. പുതിയ പ്രോഗ്രാമിനോട് Windows ഇത് സാധാരണം കാണിക്കും. <kbd>Tab</kbd> അമർത്തി <em>More info</em>-ൽ എത്തുക, <kbd>Enter</kbd> അമർത്തുക, വീണ്ടും <kbd>Tab</kbd> അമർത്തി <em>Run anyway</em>-ൽ എത്തി <kbd>Enter</kbd> അമർത്തുക. ഇത് ഒരിക്കൽ മാത്രം ചെയ്താൽ മതി.</p>
<p>Quick Paste സ്വന്തം folder-ലേക്ക് പകർന്നു വെക്കും, സ്വയം തുടങ്ങും. പിന്നീട് Windows തുടങ്ങുമ്പോഴെല്ലാം അത് സ്വയം തുടങ്ങും. വീണ്ടും തുറക്കേണ്ട ആവശ്യമില്ല.</p>
<p>പിന്നീട് വീണ്ടും ഇൻസ്റ്റാൾ ചെയ്യണമെങ്കിൽ, ഉദാഹരണത്തിന് പുതിയൊരു copy കിട്ടിയാൽ, അതേ file വീണ്ടും double-click ചെയ്താൽ മതി. പഴയ copy മാറ്റി പുതിയത് വരും, നിങ്ങളുടെ list അതേപടി ഇരിക്കും.</p>
<p class="note">വേറെ ഒന്നും ഇൻസ്റ്റാൾ ആകുന്നില്ല. driver ഇല്ല, service ഇല്ല, Windows-ൽ മറ്റൊരു മാറ്റവുമില്ല.</p>
</section>

<section aria-labelledby="ml-first" lang="ml">
<h3 id="ml-first">ആദ്യത്തെ entry</h3>
<ol>
  <li><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>P</kbd> അമർത്തുക. Quick Paste window തുറക്കും.</li>
  <li><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>N</kbd> അമർത്തുക. പുതിയ entry-ക്കുള്ള form തുറക്കും.</li>
  <li>ഒരു പേര് type ചെയ്യുക. ഉദാഹരണം: <em>Aadhaar number</em>.</li>
  <li><kbd>Tab</kbd> അമർത്തി Category-യിൽ എത്തി ഒരു പേര് type ചെയ്യുക. ഉദാഹരണം: <em>ID cards</em>. ഒഴിവാക്കിയാലും കുഴപ്പമില്ല.</li>
  <li><em>A text snippet</em> അല്ലെങ്കിൽ <em>A file on this computer</em> എന്ന് തിരഞ്ഞെടുക്കുക.</li>
  <li>text ആണെങ്കിൽ type ചെയ്യുകയോ paste ചെയ്യുകയോ ചെയ്യുക. file ആണെങ്കിൽ <kbd>Tab</kbd> അമർത്തി path-ൽ എത്തി Browse അമർത്തി file തിരഞ്ഞെടുക്കുക.</li>
  <li><kbd>Tab</kbd> അമർത്തി Save-ൽ എത്തി <kbd>Enter</kbd> അമർത്തുക.</li>
</ol>
<p>ഇനി മറ്റൊരു പ്രോഗ്രാം തുറന്ന്, text വേണ്ടിടത്ത് cursor വെച്ച്, <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>P</kbd> അമർത്തി, പേരിന്റെ കുറച്ച് അക്ഷരങ്ങൾ type ചെയ്ത് <kbd>Enter</kbd> അമർത്തുക. text അവിടെ paste ആകും.</p>
<p>എളുപ്പവഴി: ആദ്യം എന്തെങ്കിലും copy ചെയ്യുക, പിന്നെ ഏതു പ്രോഗ്രാമിൽ നിന്നും <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>S</kbd> അമർത്തുക. form നിറച്ചു തന്നെ തുറക്കും. ഒരു പേര് type ചെയ്ത് സേവ് ചെയ്യുക.</p>
</section>

<section aria-labelledby="ml-keys" lang="ml">
<h3 id="ml-keys">കീകൾ</h3>
<p>എല്ലാ screen-ഉം കീബോർഡ് കൊണ്ട് മാത്രം ഉപയോഗിക്കാം, mouse കൊണ്ടും ഉപയോഗിക്കാം. window-ന്റെ മുകളിൽ ഒരു menu bar ഉണ്ട്, ഒരു വരി button-കൾ ഉണ്ട്, താഴെ paste എവിടെ ആകും എന്ന് പറയുന്ന ഒരു വരിയുണ്ട്.</p>
<p><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>M</kbd> അമർത്തിയാൽ എല്ലാം ഉള്ള menu തുറക്കും. ഓരോ item-ന്റെയും മുന്നിൽ അതിന്റെ അക്ഷരം bracket-ൽ ഉണ്ട്, ഉദാഹരണം <em>(N) New reminder</em>. menu തുറന്നിരിക്കുമ്പോൾ ആ അക്ഷരം അമർത്തിയാൽ item ഉടനെ നടക്കും.</p>
<p>Tools-ൽ <em>Letters in the list</em> എന്ന ഒരു setting ഉണ്ട്. entries list തുറന്നിരിക്കുമ്പോൾ ഒരു അക്ഷരം അമർത്തിയാൽ എന്ത് നടക്കണം എന്ന് അത് തീരുമാനിക്കും:</p>
<ul>
  <li><em>Filter entries</em>, ഇതാണ് default. അക്ഷരം type ചെയ്താൽ പേരിന്റെ ഒരു ഭാഗം type ചെയ്ത് തിരയാം.</li>
  <li><em>Run menu commands</em>. അക്ഷരം അമർത്തിയാൽ ആ അക്ഷരമുള്ള menu item നടക്കും. തിരയണമെങ്കിൽ <kbd>/</kbd> അമർത്തി തുടങ്ങുക.</li>
</ul>

<table>
<caption>എല്ലാ കീകളും, അവ ചെയ്യുന്ന കാര്യവും</caption>
<thead>
<tr><th scope="col">കീ</th><th scope="col">എന്ത് ചെയ്യും</th><th scope="col">എവിടെ</th></tr>
</thead>
<tbody>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>P</kbd></td><td>നിങ്ങളുടെ entries തുറക്കും</td><td>എവിടെയും</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>M</kbd></td><td>എല്ലാം ഉള്ള menu തുറക്കും</td><td>എവിടെയും</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>V</kbd></td><td>clipboard history</td><td>എവിടെയും</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>F</kbd></td><td>file കണ്ടെത്താൻ</td><td>എവിടെയും</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>R</kbd></td><td>ഈയിടെ തുറന്ന file-കൾ</td><td>എവിടെയും</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>T</kbd></td><td>timer</td><td>എവിടെയും</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>K</kbd></td><td>calculator</td><td>എവിടെയും</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>S</kbd></td><td>clipboard-ൽ ഉള്ളത് ഒരു entry ആയി സേവ് ചെയ്യും</td><td>എവിടെയും</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>Q</kbd></td><td>quick note</td><td>എവിടെയും</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>J</kbd></td><td>copy ചെയ്യുന്നത് ശേഖരിക്കും. വീണ്ടും അമർത്തിയാൽ എല്ലാം ഒന്നായി ചേർക്കും.</td><td>എവിടെയും</td></tr>
<tr><td>ഒരു അക്ഷരം</td><td>കാണുന്നത് filter ചെയ്യും</td><td>list-ൽ</td></tr>
<tr><td><kbd>1</kbd> മുതൽ <kbd>9</kbd></td><td>ആ category-യിലേക്ക് പോകും</td><td>list-ൽ</td></tr>
<tr><td><kbd>0</kbd></td><td>എല്ലാ category-യിലേക്കും തിരികെ</td><td>list-ൽ</td></tr>
<tr><td><kbd>/</kbd></td><td>letters menu commands ആണെങ്കിൽ filter തുടങ്ങും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Up</kbd> <kbd>Down</kbd></td><td>list-ൽ നീങ്ങും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Enter</kbd></td><td>paste ചെയ്യും, തുറക്കും, തിരഞ്ഞെടുക്കും, തിരയും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Escape</kbd></td><td>filter മായ്ക്കും, ഒരു പടി പിന്നോട്ട് പോകും, പിന്നെ അടയ്ക്കും</td><td>list-ൽ</td></tr>
<tr><td><kbd>F10</kbd></td><td>menu</td><td>list-ൽ</td></tr>
<tr><td><kbd>F1</kbd></td><td>കീകളുടെ list</td><td>list-ൽ</td></tr>
<tr><td><kbd>F2</kbd></td><td>നിങ്ങളുടെ category-കളും അവയുടെ നമ്പറും</td><td>list-ൽ</td></tr>
<tr><td><kbd>F3</kbd></td><td>തിരഞ്ഞെടുത്ത entry മുഴുവനായി വായിക്കും</td><td>list-ൽ</td></tr>
<tr><td><kbd>F9</kbd></td><td>clipboard-ൽ ഉള്ളത് ഒരു entry ആയി സേവ് ചെയ്യും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Delete</kbd></td><td>തിരഞ്ഞെടുത്ത entry, clipboard item, അല്ലെങ്കിൽ reminder ഒഴിവാക്കും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Applications</kbd> കീ</td><td>shortcut, ഒരു വരിയായി paste, clipboard മായ്ക്കൽ, edit, delete</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>1</kbd> മുതൽ <kbd>9</kbd></td><td>ആ നമ്പറുള്ള entry paste ചെയ്യും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>O</kbd></td><td>തിരഞ്ഞെടുത്ത file തുറക്കും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>P</kbd></td><td>clipboard item pin ചെയ്യും, അല്ലെങ്കിൽ pin മാറ്റും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>L</kbd></td><td>ഒരു വരിയായി paste ചെയ്യും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>C</kbd></td><td>file-ന്റെ path text ആയി copy ചെയ്യും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>N</kbd></td><td>പുതിയ entry</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>E</kbd></td><td>entry edit ചെയ്യും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>B</kbd></td><td>backup എടുക്കും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>I</kbd></td><td>backup തിരികെ കൊണ്ടുവരും</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>A</kbd></td><td>Windows-നൊപ്പം തുടങ്ങുന്നത് on അല്ലെങ്കിൽ off</td><td>list-ൽ</td></tr>
<tr><td><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>Q</kbd></td><td>Quick Paste അടയ്ക്കും</td><td>list-ൽ</td></tr>
<tr><td>bracket-ൽ ഉള്ള അക്ഷരം</td><td>ആ item ഉടനെ നടക്കും</td><td>menu-വിൽ</td></tr>
<tr><td><kbd>Up</kbd> <kbd>Down</kbd>, <kbd>Enter</kbd></td><td>ഒരു item-ൽ എത്തി അത് നടത്തും</td><td>menu-വിൽ</td></tr>
<tr><td><kbd>Escape</kbd></td><td>entries-ലേക്ക് തിരികെ</td><td>menu-വിൽ</td></tr>
</tbody>
</table>

<p>ഒരു file entry chat പ്രോഗ്രാമിലേക്കോ browser-ലേക്കോ പോകുന്നതിന് മുൻപ് ഓരോ തവണയും ചോദിക്കും. default ഉത്തരം No ആണ്. മറ്റു പ്രോഗ്രാമുകളിൽ ആദ്യത്തെ തവണ മാത്രം ചോദിച്ച് Yes ഓർത്തു വെക്കും.</p>
</section>

<section aria-labelledby="ml-battery" lang="ml">
<h3 id="ml-battery">battery alarm, അത് എങ്ങനെ നിർത്താം</h3>
<p>battery full ആയി charger plug-in ചെയ്തു തന്നെ ഇരുന്നാൽ Quick Paste മണി അടിക്കും. നാലു തവണ അടിക്കും, കുറച്ചു നേരം നിർത്തും, പിന്നെ കുറച്ചു മിനിറ്റു കൂടുമ്പോൾ വീണ്ടും അടിക്കും. charger ഊരിയാൽ ഉടനെ നിർത്തും.</p>
<p>battery കുറവാണെങ്കിലും അതുപോലെ അടിക്കും. charger ഇട്ടാൽ നിർത്തും.</p>
<p>ഈ മണി Quick Paste തന്നെ ഉണ്ടാക്കുന്നതാണ്. screen reader off ആണെങ്കിലും, speech Off ആണെങ്കിലും, screen reader ഇല്ലാത്ത കമ്പ്യൂട്ടറിലും അത് കേൾക്കും.</p>
<p>അതേ സമയം screen reader ഉണ്ടെങ്കിൽ ഒരു വാചകം പറയും, screen-ൽ ഒരു ചെറിയ box കാണിക്കും. അതുകൊണ്ട് കേൾക്കുന്നവർക്കും കാണുന്നവർക്കും ഒരുപോലെ അറിയാം.</p>
<p><strong>മണി നിർത്താൻ:</strong></p>
<ul>
  <li>charger ഊരുക. battery full ആയതിന്റെ മണി ഉടനെ നിൽക്കും.</li>
  <li>battery കുറവിന്റെ മണി നിർത്താൻ charger ഇടുക.</li>
  <li>charger-ൽ തൊടാതെ നിർത്തണമെങ്കിൽ, <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>M</kbd> അമർത്തി <em>Battery alarm settings</em> തുറന്ന് ആദ്യത്തെ box-ലെ tick മാറ്റുക.</li>
</ul>
<p>box-ലെ OK അമർത്തിയാൽ box മാത്രം അടയും. charger മാറുന്നതു വരെ മണി അടിച്ചുകൊണ്ടിരിക്കും. അതാണ് അതിന്റെ ഉദ്ദേശ്യം.</p>
<p>ഏതു ശതമാനത്തിൽ അടിക്കണം, എത്ര മിനിറ്റു കൂടുമ്പോൾ വീണ്ടും അടിക്കണം, ഇതെല്ലാം അതേ screen-ൽ മാറ്റാം.</p>
</section>

<section aria-labelledby="ml-reminders" lang="ml">
<h3 id="ml-reminders">reminders</h3>
<p>menu-വിൽ <em>New reminder</em> എന്നത് എന്ത് ഓർമ്മിപ്പിക്കണം, എപ്പോൾ എന്ന് ചോദിക്കും. <em>3 pm</em>, <em>15:30</em>, അല്ലെങ്കിൽ <em>20</em> എന്നു കൊടുത്താൽ ഇരുപതു മിനിറ്റു കഴിഞ്ഞ് എന്ന് മനസ്സിലാക്കും.</p>
<p>സമയമാകുമ്പോൾ മണി അടിക്കും, reminder പറയും, screen-ൽ ഒരു box വരും.</p>
<p>അതേ menu-വിലെ <em>My reminders</em> എല്ലാ reminder-കളും ഏറ്റവും അടുത്തത് ആദ്യം എന്ന ക്രമത്തിൽ കാണിക്കും. Delete അമർത്തിയാൽ ചോദിച്ചിട്ട് ഒഴിവാക്കും.</p>
<p class="note">reminder അടിക്കാൻ Quick Paste ഓടിക്കൊണ്ടിരിക്കണം. Windows-നൊപ്പം അത് തുടങ്ങുന്നതുകൊണ്ട് സാധാരണ ഓടിക്കൊണ്ടിരിക്കും. അടച്ചു വെച്ചിരുന്നെങ്കിൽ പിന്നീട് തുറക്കുമ്പോൾ വിട്ടുപോയ reminder ഉടനെ അടിക്കും. വൈകും, പക്ഷേ നഷ്ടമാകില്ല.</p>
</section>

<section aria-labelledby="ml-backup" lang="ml">
<h3 id="ml-backup">backup-ഉം password-ഉം</h3>
<p>നിങ്ങളുടെ list ഈ കമ്പ്യൂട്ടറിലെ Windows account-ലേക്ക് പൂട്ടിയിരിക്കുന്നു. അതുകൊണ്ട് സുരക്ഷയുണ്ട്, പക്ഷേ മറ്റൊരു കമ്പ്യൂട്ടറിൽ അത് തുറക്കാൻ പറ്റില്ല. അതിനാണ് backup.</p>
<p><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>B</kbd> അമർത്തി മൂന്നിൽ ഒന്ന് തിരഞ്ഞെടുക്കുക:</p>
<ul>
  <li><strong>പേരുകളും path-കളും മാത്രം.</strong> ചെറുത്. മറ്റൊരു കമ്പ്യൂട്ടറിൽ file-കൾ അതേ path-ൽ വെക്കണം.</li>
  <li><strong>പേരുകളും path-കളും file-കളുടെ copy-യും.</strong> വലുത്, പക്ഷേ file-കളും കൂടെ വരും.</li>
  <li><strong>എല്ലാം, ഒരു password ഇട്ട് പൂട്ടി.</strong> രണ്ടാമത്തേതു പോലെ തന്നെ, പക്ഷേ password ഇല്ലാതെ അത് തുറക്കാൻ പറ്റില്ല.</li>
</ul>
<p>ആദ്യത്തെ രണ്ടും സാധാരണ zip file ആണ്. ആർക്കു കിട്ടിയാലും തുറക്കാം, അതുകൊണ്ട് അത് സൂക്ഷിക്കണം.</p>
<p>മൂന്നാമത്തേതിന് Quick Paste സ്വന്തം ചെറിയ window-ൽ രണ്ടു തവണ password ചോദിക്കും. ആ password എവിടെയും എഴുതി വെക്കുന്നില്ല, file-ലും backup-ലും ഇല്ല. മറന്നാൽ ആ backup തുറക്കാൻ പറ്റില്ല, മറ്റാർക്കും തരാനും പറ്റില്ല. അതുകൊണ്ട് password എവിടെയെങ്കിലും സുരക്ഷിതമായി എഴുതി വെക്കുക.</p>
<p><kbd>Control</kbd> <kbd>Shift</kbd> <kbd>I</kbd> അമർത്തിയാൽ മൂന്നു തരം backup-കളിൽ ഏതും തിരികെ കൊണ്ടുവരാം. ഈ കമ്പ്യൂട്ടറിൽ file ഇല്ലാത്ത entry-കൾ ഏതെന്ന് അത് പറയും.</p>
</section>

<section aria-labelledby="ml-speech" lang="ml">
<h3 id="ml-speech">speech, അത് എങ്ങനെ off ചെയ്യാം</h3>
<p>ഇവിടെ ഒന്നും ഓടാൻ screen reader വേണ്ട. screen reader ഉണ്ടെങ്കിൽ അതിലൂടെ സംസാരിക്കും, അപ്പോഴാണ് Malayalam ശരിയായ ശബ്ദത്തിൽ വായിക്കുന്നത്. battery-യുടെ മണിയും timer-ഉം സ്വന്തം ശബ്ദം ഉണ്ടാക്കും.</p>
<p>menu-വിൽ <em>Speech</em> എന്നതിൽ മൂന്നു setting ഉണ്ട്:</p>
<ul>
  <li><strong>Auto</strong>, ഇതാണ് default. screen reader ഓടിക്കൊണ്ടിരിക്കുമ്പോൾ മാത്രം അതിലൂടെ സംസാരിക്കും. screen reader ഇല്ലെങ്കിൽ ഒന്നും പറയില്ല. അതുകൊണ്ട് കാണുന്ന ഒരാളെ അത് ശല്യപ്പെടുത്തില്ല.</li>
  <li><strong>Always.</strong> screen reader ഉണ്ടെങ്കിൽ അത്, ഇല്ലെങ്കിൽ Windows-ന്റെ സ്വന്തം ശബ്ദം.</li>
  <li><strong>Off.</strong> ഒരിക്കലും സംസാരിക്കില്ല. മണിയും timer-ഉം അടിക്കും.</li>
</ul>
<p><kbd>Control</kbd> <kbd>Alt</kbd> <kbd>M</kbd> അമർത്തി <em>Speech is</em> എന്നു തുടങ്ങുന്ന item അമർത്തുക. ഓരോ തവണയും അടുത്ത setting-ലേക്ക് പോകും, പുതിയത് പറയും. window-ന്റെ താഴത്തെ വരിയിൽ ഏതാണ് എന്ന് കാണാം.</p>
</section>

<section aria-labelledby="ml-where" lang="ml">
<h3 id="ml-where">ഫയലുകൾ എവിടെ സൂക്ഷിക്കുന്നു</h3>
<ul>
  <li>പ്രോഗ്രാം: <code>%LOCALAPPDATA%\QuickPaste</code></li>
  <li>നിങ്ങളുടെ list: <code>%APPDATA%\QuickPaste\vault.dat</code></li>
  <li>നിങ്ങളുടെ file-കൾ: ഇപ്പോൾ ഇരിക്കുന്നിടത്തു തന്നെ. Quick Paste path മാത്രമാണ് സൂക്ഷിക്കുന്നത്. നിങ്ങൾ backup എടുക്കുമ്പോൾ മാത്രമേ file-കളുടെ copy ഉണ്ടാകൂ.</li>
</ul>
<p>list നിങ്ങളുടെ Windows account-ലേക്ക് പൂട്ടിയിരിക്കുന്നു. മറ്റൊരു പ്രോഗ്രാമിന് അത് വായിക്കാൻ പറ്റില്ല, മറ്റൊരു കമ്പ്യൂട്ടറിൽ തുറക്കാനും പറ്റില്ല.</p>
<p>ഒന്നും പുറത്തേക്ക് പോകുന്നില്ല. internet connection ഇല്ല, account ഇല്ല, server ഇല്ല.</p>
</section>

<section aria-labelledby="ml-updates" lang="ml">
<h3 id="ml-updates">അപ്ഡേറ്റുകൾ</h3>
<p>സ്വയം അപ്ഡേറ്റ് ആകുന്ന ഒരു സംവിധാനവുമില്ല. Quick Paste ഒരിക്കലും internet-ലേക്ക് കടക്കുന്നില്ല, ഒന്നും download ചെയ്യുന്നുമില്ല.</p>
<p>menu-വിൽ <em>Check for updates</em> എന്ന ഒരു item ഉണ്ട്. അത് നിങ്ങളുടെ browser-ൽ update page തുറക്കും, നിങ്ങൾ അത് അമർത്തുമ്പോൾ മാത്രം. പ്രോഗ്രാം തന്നെ ഒരു request-ഉം അയക്കുന്നില്ല.</p>
<p>ഏത് വിലാസം തുറക്കും എന്ന് About box-ൽ കാണാം.</p>
</section>

<section aria-labelledby="ml-trouble" lang="ml">
<h3 id="ml-trouble">എന്തെങ്കിലും ശരിയാകുന്നില്ലെങ്കിൽ</h3>
<ul>
  <li><strong>ഒരു കീ അമർത്തിയിട്ട് ഒന്നും നടക്കുന്നില്ല.</strong> മറ്റൊരു പ്രോഗ്രാം ആ കീ ഉപയോഗിക്കുന്നുണ്ടാകാം. Quick Paste തുടങ്ങുമ്പോൾ അത് പറയും, കിട്ടാത്ത കീകൾ ഏതെന്ന് കാണിക്കും. window തുറന്നിരിക്കുമ്പോൾ എല്ലാം പ്രവർത്തിക്കും.</li>
  <li><strong>paste ആകുന്നില്ല.</strong> വീണ്ടും <kbd>Control</kbd> <kbd>Alt</kbd> <kbd>P</kbd> അമർത്തി വീണ്ടും <kbd>Enter</kbd> അമർത്തുക. നിങ്ങൾ paste ചെയ്യുന്ന പ്രോഗ്രാം administrator ആയി ഓടുകയാണെങ്കിൽ സാധാരണ പ്രോഗ്രാമിൽ നിന്നുള്ള paste Windows തടയും. അത് Windows-ന്റെ സ്വഭാവമാണ്, Quick Paste-ന്റെ കുറ്റമല്ല.</li>
  <li><strong>ഒരു file attach ആകുന്നില്ല.</strong> <kbd>Control</kbd> <kbd>O</kbd> അമർത്തി file ശരിക്കും ഉണ്ടോ എന്ന് നോക്കുക. file ഇല്ല എന്ന് പറഞ്ഞാൽ <kbd>Control</kbd> <kbd>Shift</kbd> <kbd>E</kbd> അമർത്തി entry-യെ ആ file-ലേക്ക് വീണ്ടും ചൂണ്ടിക്കാണിക്കുക.</li>
  <li><strong>Windows "Windows protected your PC" എന്ന് പറയുന്നു.</strong> <kbd>Tab</kbd> അമർത്തി <em>More info</em>-ൽ എത്തുക, <kbd>Enter</kbd> അമർത്തുക, വീണ്ടും <kbd>Tab</kbd> അമർത്തി <em>Run anyway</em>-ൽ എത്തി <kbd>Enter</kbd> അമർത്തുക. ഒരിക്കൽ മാത്രം.</li>
  <li><strong>ഇത് ഒഴിവാക്കണം.</strong> <kbd>Control</kbd> <kbd>Shift</kbd> <kbd>Q</kbd> അമർത്തി അടയ്ക്കുക. പൂർണ്ണമായി ഒഴിവാക്കാൻ മുകളിൽ പറഞ്ഞ രണ്ടു folder-കളും delete ചെയ്യുക, Startup folder-ൽ നിന്ന് Quick Paste shortcut-ഉം ഒഴിവാക്കുക.</li>
</ul>
</section>

<section aria-labelledby="ml-source" lang="ml">
<h3 id="ml-source">source code</h3>
<p>ഇത് ഒരു അടച്ച പെട്ടിയല്ല. ഈ guide ഇരിക്കുന്ന അതേ folder-ൽ <strong>QuickPaste.ps1</strong> എന്ന file ഉണ്ട്. അതാണ് പ്രോഗ്രാമ് മുഴുവൻ, സാധാരണ text ആയി. കുറച്ച് code വായിക്കാൻ അറിയാവുന്ന ആർക്കും അത് മുഴുവൻ വായിച്ച് ഇത് എന്ത് ചെയ്യുന്നു എന്ന് കാണാം.</p>
<p>ഇതിനെക്കുറിച്ച് ഒരു ചെറിയ പേജ് കൂടി ഉണ്ട്: <a href="Source.html">Source.html</a>, ഇതേ folder-ൽ.</p>
<p>ഇത് Windows PowerShell-ൽ എഴുതിയതാണ്. Windows PowerShell Windows-ൽ തന്നെ ഉണ്ട്. അതുകൊണ്ടാണ് വേറെ ഒന്നും download ചെയ്യേണ്ടതില്ലാത്തത്, വിശ്വസിക്കുന്നതിനു പകരം വായിച്ച് നോക്കാനും പറ്റുന്നത്.</p>
</section>

<p class="back" lang="ml"><a href="#top">മുകളിലേക്ക് തിരികെ</a></p>

</main>
</body>
</html>
'@
}

function Get-SourceText {
    # The short page about the source, in English and Malayalam. One link to
    # GitHub, nothing else that reaches the internet.
    return @'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Quick Paste - the source code</title>
<style>
  html { background: #ffffff; }
  body {
    margin: 0;
    padding: 1.25rem 1rem 3rem;
    background: #ffffff;
    color: #141414;
    font-family: "Segoe UI", "Nirmala UI", "Noto Sans Malayalam", "Manjari", Tahoma, sans-serif;
    font-size: 1.15rem;
    line-height: 1.8;
  }
  main { max-width: 42rem; margin: 0 auto; }
  h1 { font-size: 1.9rem; line-height: 1.35; margin: 0 0 0.5rem; }
  h2 {
    font-size: 1.5rem; line-height: 1.45;
    margin: 2.5rem 0 0.5rem;
    padding: 0.35rem 0;
    border-top: 4px solid #0b4f9e;
    border-bottom: 2px solid #cccccc;
  }
  p { max-width: 38rem; }
  .lead { font-size: 1.2rem; }
  a { color: #0b4f9e; }
  a:focus, a:hover { outline: 3px solid #0b4f9e; outline-offset: 2px; }
</style>
</head>
<body>
<main>

<h1>Quick Paste - the source code</h1>
<p class="lead">The whole program is here, and it is also on GitHub: <a href="https://github.com/hamsajaisal/quickpaste">github.com/hamsajaisal/quickpaste</a></p>

<h2 id="english">English</h2>
<p>The whole program is the file <strong>QuickPaste.ps1</strong>, in this same folder. It is plain text. Open it in Notepad, or in any text editor, and read every line of it. You do not need the internet to do that.</p>
<p>Nothing is hidden behind it. There is no other program, no setup file you cannot read, and no part that only works online. Quick Paste never connects to the internet and sends nothing anywhere.</p>
<p>The same source, its whole history, and the changes other people send in are on GitHub. The address is at the top of this page.</p>

<h2 id="malayalam" lang="ml">മലയാളം</h2>
<p>പ്രോഗ്രാം മുഴുവൻ ഈ അതേ folder-ലെ <strong>QuickPaste.ps1</strong> എന്ന file ആണ്. അത് സാധാരണ text ആണ്. Notepad-ലോ മറ്റേതെങ്കിലും text editor-ലോ തുറന്ന് ഓരോ വരിയും വായിക്കാം. അതിന് internet വേണ്ട.</p>
<p>അതിനു പിന്നിൽ ഒന്നും മറച്ചു വെച്ചിട്ടില്ല. വേറെ പ്രോഗ്രാം ഇല്ല, വായിക്കാൻ പറ്റാത്ത ഒരു setup file ഇല്ല, online മാത്രം പ്രവർത്തിക്കുന്ന ഒരു ഭാഗവുമില്ല. Quick Paste ഒരിക്കലും internet-ലേക്ക് കടക്കുന്നില്ല, എങ്ങോട്ടും ഒന്നും അയക്കുന്നുമില്ല.</p>
<p>ഇതേ source-ഉം അതിന്റെ മുഴുവൻ ചരിത്രവും മറ്റുള്ളവർ അയക്കുന്ന മാറ്റങ്ങളും GitHub-ൽ ഉണ്ട്. വിലാസം ഈ പേജിന്റെ മുകളിൽ ഉണ്ട്.</p>

</main>
</body>
</html>
'@
}

function Get-LauncherText {
    $lines = @(
        '@echo off',
        'rem Quick Paste launcher. Double-click this file, or let Windows start it.',
        'rem It runs QuickPaste.ps1 with Windows PowerShell, which is already on the computer.',
        '',
        'setlocal',
        '',
        'rem Windows marks files that came from the internet. Unblock our own script quietly.',
        'powershell -NoProfile -ExecutionPolicy Bypass -Command "try { Get-ChildItem -LiteralPath ''%~dp0'' -Filter *.ps1 -ErrorAction Stop | Unblock-File } catch { }" >nul 2>&1',
        '',
        'start "" conhost.exe --headless powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0QuickPaste.ps1"',
        '',
        'endlocal'
    )
    return (($lines -join "`r`n") + "`r`n")
}

function Get-ReadmeText {
    $lines = @()
    $lines += 'QUICK PASTE'
    $lines += 'One small tool for Windows, all from the keyboard. It speaks through a screen'
    $lines += 'reader when one is running, and it works without one.'
    $lines += ''
    $lines += 'WHAT IT IS'
    $lines += '- Your entries: a number, a UPI ID, an address, or a file such as an Aadhaar PDF.'
    $lines += '  Control Alt P opens the list, type a few letters, Enter pastes it into'
    $lines += '  whatever app you were in.'
    $lines += '- A clipboard history you can search, a file finder, recent files, a speaking'
    $lines += '  timer, a speaking calculator, a battery alarm, a startup manager, disk space.'
    $lines += '- Nothing goes on the internet. No account, no server. Everything stays on this PC.'
    $lines += ''
    $lines += 'HOW TO START'
    $lines += 'Once it is installed it runs in the background and starts with Windows by itself.'
    $lines += 'There is nothing to click: press Control Alt P for your entries, or Control Alt M'
    $lines += 'for the menu.'
    $lines += 'To start it by hand, double-click QuickPaste.cmd in this folder.'
    $lines += 'To install or update it again, double-click Install-QuickPaste.cmd where you saved it.'
    $lines += ''
    $lines += 'YOUR FIRST ENTRY'
    $lines += '1. Press Control Alt P.'
    $lines += '2. Press Control Shift N.'
    $lines += '3. Type a name, for example: Aadhaar number'
    $lines += '4. Tab to Category and type one, for example: ID cards'
    $lines += '5. Choose "A text snippet" or "A file on this computer".'
    $lines += '6. Text: type or paste it. File: Tab to the path, press Browse, pick the file.'
    $lines += '7. Tab to Save, press Enter.'
    $lines += ''
    $lines += 'FASTER: copy anything, then press Control Alt S from any app. The entry form'
    $lines += 'opens already filled in. Type a name and save.'
    $lines += ''
    $lines += 'WITH A MOUSE'
    $lines += 'Every screen has buttons: Paste, New, Edit, Delete, Backup, Close. There is a'
    $lines += 'menu bar - File, Edit, Tools, Help - holding the same things as Control Alt M.'
    $lines += 'Click a row to select it, double-click to paste or open it, right-click for that'
    $lines += 'row menu. The line along the bottom says where a paste will go, and what you'
    $lines += 'have typed to filter. None of it is needed: every one of these is also a key.'
    $lines += ''
    $lines += 'THE KEYS'
    $lines += ''
    $lines += @(Get-KeyLines)
    $lines += ''
    $lines += 'FILES AND WEBSITES'
    $lines += 'Enter on a file entry attaches the file. Word, WhatsApp Desktop, Outlook,'
    $lines += 'Explorer and most email forms take it that way.'
    $lines += "A website's upload button opens a Windows file dialog instead. Press"
    $lines += 'Control Shift C first to copy the path as text, then paste it into that'
    $lines += 'dialog with Control V.'
    $lines += ''
    $lines += 'THE SAFETY HABIT IT KEEPS FOR YOU'
    $lines += 'Before a file entry goes into a chat app or a browser, it asks every time, and'
    $lines += 'the default answer is No. For other apps it asks the first time and remembers a Yes.'
    $lines += ''
    $lines += 'MALAYALAM AND ENGLISH'
    $lines += 'Both work everywhere: names, categories, the text itself. Quick Paste speaks'
    $lines += 'through your screen reader when one is running, so Malayalam is read in the'
    $lines += 'right voice.'
    $lines += ''
    $lines += 'BATTERY ALARM'
    $lines += 'It rings like a bell when the battery is full and the charger is still in: four'
    $lines += 'dings, a pause, then four more, and again every few minutes until you unplug'
    $lines += 'it. The ringing stops the moment the charger comes out. It rings the same way'
    $lines += 'when the battery is low, and stops when you plug in.'
    $lines += 'It rings with its own bell, not with a screen reader, so it is heard with every'
    $lines += 'screen reader off, with speech set to Off, and on a computer that has none.'
    $lines += 'At the same time it says the sentence through the screen reader, if one is'
    $lines += 'running, and puts a box on the screen for anyone looking.'
    $lines += 'To stop the ringing without unplugging, turn the alarm off: Control Alt M, then'
    $lines += 'Battery alarm settings, and clear the first box. The thresholds and the minutes'
    $lines += 'between rings are on that same screen.'
    $lines += ''
    $lines += 'CLIPBOARD HISTORY'
    $lines += 'Control Alt V opens the last 25 things you copied, newest first. Type to filter,'
    $lines += 'Enter pastes, Delete removes one. It lives in the same encrypted file as your'
    $lines += 'entries and never leaves the computer.'
    $lines += ''
    $lines += 'You can switch the history off, or clear it, from the menu.'
    $lines += 'Control P pins an item so it is never dropped.'
    $lines += ''
    $lines += 'MORE'
    $lines += 'In an entry text, {date} and {time} become today''s date and the time when pasted.'
    $lines += 'The row menu can set an entry to clear the clipboard 30 seconds after pasting.'
    $lines += 'New reminder, in the menu, takes 3 pm, 15:30, or a number of minutes. Quick'
    $lines += 'Paste has to be running; a missed reminder shows when it next starts.'
    $lines += 'Backup has a third kind, locked with a password. The password is typed inside'
    $lines += 'Quick Paste, in its own small window. It is never written down anywhere, so a'
    $lines += 'forgotten one cannot be recovered, and nobody else can be given it.'
    $lines += ''
    $lines += 'SPEECH'
    $lines += 'Nothing here needs a screen reader. It speaks through your screen reader when'
    $lines += 'one is running, which is how Malayalam is read in the right voice, and the'
    $lines += 'battery alarm and the timer make their own sound, so they reach you either way.'
    $lines += 'NVDA does not include the small library that lets a program talk to it, so it is'
    $lines += 'shipped with Quick Paste: the installer puts nvdaControllerClient.dll next to'
    $lines += 'the program, and its licence beside it. Nothing to download.'
    $lines += 'At startup Quick Paste looks next to itself first, then in NVDA''s own folders.'
    $lines += 'If NVDA is running and Quick Paste still cannot reach it, it says so once at'
    $lines += 'startup, in Windows speech, because that is the one thing you must not miss.'
    $lines += 'What it does after that depends on the setting just below.'
    $lines += ''
    $lines += 'SPEECH, AND HOW TO TURN IT OFF'
    $lines += 'Three settings, in the menu as "Speech":'
    $lines += '  Auto, the default, speaks only through the screen reader, and only while'
    $lines += '       one is running. With none running it says nothing at all, so a sighted'
    $lines += '       user is never talked at. Everything else works, silently.'
    $lines += '  Always uses the screen reader when it is there, and Windows speech when it'
    $lines += '       is not.'
    $lines += '  Off never speaks. The battery bell and the timer still sound: they do not'
    $lines += '       depend on speech.'
    $lines += 'Control Alt M, then "Speech is ...", cycles through the three, and the line'
    $lines += 'along the bottom of the window shows which one is set.'
    $lines += ''
    $lines += 'THE MENU'
    $lines += 'Control Alt M opens it, and F10 opens it from anywhere in the window. Everything'
    $lines += 'is there: clipboard history, collect copies to join, quick note, reminders,'
    $lines += 'find a file, the folders the finder searches, recent files, timer, calculator,'
    $lines += 'speech, battery status and battery alarm settings, startup programs, disk'
    $lines += 'space, back up, import a backup, start with Windows on or off, all the keys,'
    $lines += 'quit.'
    $lines += 'Every item starts with its own letter in brackets, like (N) New reminder.'
    $lines += 'Press that letter while the menu is open and the item runs at once, so you'
    $lines += 'never have to arrow down. The same letters sit in the File, Edit, Tools and'
    $lines += 'Help menus at the top of the window, so a letter learnt once works in both.'
    $lines += 'Two items carry no letter because the menu has more items than the alphabet'
    $lines += 'has letters: the clipboard history on or off switch, and the key list that F1'
    $lines += 'already opens. Stop the timer has none either, while a timer is running. Move'
    $lines += 'to those with the arrows.'
    $lines += 'Letters in the list, in the same menu, decides what a plain letter does in your'
    $lines += 'entries: filter entries, which is the default, or run the menu command with'
    $lines += 'that letter. With the second one, start a filter with a slash, /.'
    $lines += ''
    $lines += 'BACKUP'
    $lines += 'Control Shift B asks which of three backups you want: names and paths only;'
    $lines += 'names, paths and copies of the files; or everything, locked with a password.'
    $lines += 'Control Shift I brings any of them back, and names out loud any entry whose'
    $lines += 'file is not on this computer.'
    $lines += 'The first two are normal zips, not password protected, so keep them to'
    $lines += 'yourself. The third is locked, and only the password opens it.'
    $lines += ''
    $lines += 'UPDATES'
    $lines += 'There is no automatic update. Quick Paste never connects to the internet and'
    $lines += 'downloads nothing. The menu item "Check for updates" opens the update page in'
    $lines += 'your own web browser, and only when you press it. The address is shown in About.'
    $lines += ''
    $lines += 'THE GUIDE, AND THE SOURCE'
    $lines += 'QuickPaste-Guide.html in this folder is a longer guide, written for someone who'
    $lines += 'has never seen the tool. It is in two languages on one page, English first and'
    $lines += 'then Malayalam; the two links at the top jump straight to either. Open it in'
    $lines += 'any browser; it works without the internet.'
    $lines += 'Source.html is a short page about the source code, in both languages.'
    $lines += 'QuickPaste.ps1 in this folder is the whole program, in plain text. Nothing is'
    $lines += 'hidden inside a program you cannot read.'
    $lines += ''
    $lines += 'WHERE THINGS ARE KEPT'
    $lines += 'The program:  %LOCALAPPDATA%\QuickPaste'
    $lines += 'Your list:    %APPDATA%\QuickPaste\vault.dat'
    $lines += 'The list is encrypted to your Windows account on this computer. Another program'
    $lines += 'cannot read it as text, and another computer cannot open it. That is what the'
    $lines += 'backup is for. Your files stay where they are; Quick Paste stores the path.'
    $lines += ''
    $lines += 'IF SOMETHING IS WRONG'
    $lines += 'A hotkey does nothing: another program may already own it. Quick Paste says so'
    $lines += 'when it starts. The list still works while its window is open.'
    $lines += 'Nothing pastes: press Control Alt P again and press Enter again. If the app'
    $lines += 'runs as administrator, Windows blocks pastes from ordinary programs.'
    $lines += 'A file will not attach: press Control O to check it is really there. If the list'
    $lines += 'says "File is missing", press Control Shift E and point it at the file again.'
    $lines += 'Windows says "Windows protected your PC" when you double-click the installer:'
    $lines += 'Tab to "More info", press Enter, Tab to "Run anyway", press Enter. Once only.'
    return (($lines -join "`r`n") + "`r`n")
}

function Install-Self {
    try {
        New-Item -ItemType Directory -Path $script:InstallDir -Force | Out-Null

        # Stop a copy that is already running, so an update really updates.
        if (Test-Path -LiteralPath $script:PidFile) {
            try {
                $oldPid = [int](Get-Content -LiteralPath $script:PidFile -ErrorAction Stop)
                if ($oldPid -ne $PID) {
                    $p = Get-Process -Id $oldPid -ErrorAction SilentlyContinue
                    if ($p -and $p.ProcessName -like 'powershell*') {
                        Stop-Process -Id $oldPid -Force -ErrorAction SilentlyContinue
                        for ($i = 0; $i -lt 25; $i++) {
                            if (-not (Get-Process -Id $oldPid -ErrorAction SilentlyContinue)) { break }
                            Start-Sleep -Milliseconds 200
                        }
                    }
                }
            }
            catch { }
        }

        $src = $script:ScriptPath
        if (-not $src) { $src = $MyInvocation.MyCommand.Path }
        Copy-Item -LiteralPath $src -Destination (Join-Path $script:InstallDir 'QuickPaste.ps1') -Force

        # The NVDA speech library: the build for this copy of Windows, saved
        # under the name NVDA 2026.3 uses. The functions are found by name, so
        # either name works, but one file in one place is easier to trust.
        $fromDir = Split-Path -Parent $src
        # The app always starts from 64-bit PowerShell on a 64-bit Windows, so the
        # Windows bitness decides which build to keep, not this process's.
        $want = 'nvdaControllerClient-x86.dll'
        if ([Environment]::Is64BitOperatingSystem) { $want = 'nvdaControllerClient-x64.dll' }
        $dll = Join-Path $fromDir $want
        if (-not (Test-Path -LiteralPath $dll)) {
            if ($want -eq 'nvdaControllerClient-x64.dll') { $dll = Join-Path $fromDir 'nvdaControllerClient-x86.dll' }
            else { $dll = Join-Path $fromDir 'nvdaControllerClient-x64.dll' }
        }
        if (-not (Test-Path -LiteralPath $dll)) { $dll = Join-Path $fromDir 'nvdaControllerClient.dll' }
        if ((Test-Path -LiteralPath $dll) -and ($dll -ne (Join-Path $script:InstallDir 'nvdaControllerClient.dll'))) {
            Copy-Item -LiteralPath $dll -Destination (Join-Path $script:InstallDir 'nvdaControllerClient.dll') -Force
        }
        $lic = Join-Path $fromDir 'nvdaControllerClient-LICENSE.txt'
        if (Test-Path -LiteralPath $lic) {
            Copy-Item -LiteralPath $lic -Destination (Join-Path $script:InstallDir 'nvdaControllerClient-LICENSE.txt') -Force
        }

        $enc = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText((Join-Path $script:InstallDir 'QuickPaste.cmd'), (Get-LauncherText), $enc)
        [System.IO.File]::WriteAllText((Join-Path $script:InstallDir 'README.txt'), (Get-ReadmeText), $enc)
        [System.IO.File]::WriteAllText((Join-Path $script:InstallDir 'QuickPaste-Guide.html'), (Get-GuideText), $enc)
        [System.IO.File]::WriteAllText((Join-Path $script:InstallDir 'Source.html'), (Get-SourceText), $enc)

        # Installing turns "start with Windows" on again.
        Initialize-Store
        $script:Settings.StartWithWindows = $true
        Save-Store
        $started = Set-StartupShortcut

        Start-Process -FilePath (Join-Path $script:InstallDir 'QuickPaste.cmd') -WindowStyle Hidden

        $msg = 'Quick Paste is installed.' + "`r`n`r`n" + 'Folder: ' + $script:InstallDir
        if ($started) {
            $msg += "`r`n`r`n" + 'It is starting now, and it will start with Windows every time from now on.'
        }
        else {
            $msg += "`r`n`r`n" + 'It is starting now, but Windows would not let it add itself to startup. Press Control Shift A inside the list to try again.'
        }
        $msg += "`r`n`r`n" + 'Press Control Alt P for your entries. Control Alt M for the menu.'
        Show-Info 'Quick Paste' $msg
    }
    catch {
        Show-Info 'Quick Paste setup did not finish' ($_.Exception.Message + "`r`n`r`n" + 'Run the installer again once the problem is fixed.')
    }
}

# ---------------------------------------------------------------------------
# Start
# ---------------------------------------------------------------------------
$script:HotkeyTable = @(
    @{ Id = 1; Vk = 0x50; Name = 'Control Alt P'; Action = 'picker' },
    @{ Id = 2; Vk = 0x53; Name = 'Control Alt S'; Action = 'saveclip' },
    @{ Id = 3; Vk = 0x4D; Name = 'Control Alt M'; Action = 'menu' },
    @{ Id = 4; Vk = 0x56; Name = 'Control Alt V'; Action = 'history' },
    @{ Id = 6; Vk = 0x54; Name = 'Control Alt T'; Action = 'timer' },
    @{ Id = 7; Vk = 0x46; Name = 'Control Alt F'; Action = 'find' },
    @{ Id = 8; Vk = 0x52; Name = 'Control Alt R'; Action = 'recent' },
    @{ Id = 9; Vk = 0x4B; Name = 'Control Alt K'; Action = 'calc' },
    @{ Id = 10; Vk = 0x51; Name = 'Control Alt Q'; Action = 'note' },
    @{ Id = 11; Vk = 0x4A; Name = 'Control Alt J'; Action = 'collect' }
)

if ($Install) {
    Install-Self
    return
}

$mutex = New-Object System.Threading.Mutex($false, 'Local\QuickPaste.SingleInstance')
$gotLock = $false
try { $gotLock = $mutex.WaitOne(0) } catch { $gotLock = $true }
if (-not $gotLock) { exit }

try {
    Initialize-Store
    Initialize-Speech
    Report-SpeechState

    try {
        if (-not (Test-Path -LiteralPath $script:DataDir)) {
            New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null
        }
        [System.IO.File]::WriteAllText($script:PidFile, [string]$PID)
    }
    catch { }

    $script:LastClipText = (Get-ClipText)
    try { $script:LastClipSeq = [QpNative]::ClipSequence() } catch { }

    $form = Build-Window
    [void]$form.Handle

    $hot = New-Object QpNative
    $hot.Hook($form.Handle)
    $script:Hotkeys = $hot

    $hot.Add_HotkeyPressed({
        $id = [int]$script:Hotkeys.LastHotkeyId
        foreach ($h in @($script:HotkeyTable)) {
            if ([int]$h.Id -eq $id) {
                Invoke-Hotkey -Action ([string]$h.Action)
                return
            }
        }
    })

    $mods = 0x4003   # MOD_ALT + MOD_CONTROL + MOD_NOREPEAT
    $failed = @()
    foreach ($h in @($script:HotkeyTable)) {
        $ok = $false
        try { $ok = $hot.Reg([int]$h.Id, $mods, [uint32]$h.Vk) } catch { $ok = $false }
        if (-not $ok) { $failed += [string]$h.Name }
    }

    Ensure-Startup

    if (@($failed).Count -gt 0) {
        $msg = 'Quick Paste is running, but Windows would not give it these shortcuts, because another program already has them:' + "`r`n`r`n"
        foreach ($f in @($failed)) { $msg += '  ' + $f + "`r`n" }
        $msg += "`r`n" + 'Everything still works while the Quick Paste window is open, and from the menu if that shortcut was free.'
        Speak 'Quick Paste is running. One or more of its shortcuts are taken by another program.'
        Show-Info 'Quick Paste' $msg
    }
    else {
        Speak 'Quick Paste is ready. Control Alt P for your entries. Control Alt M for the menu.'
    }

    $script:Mode = 'entries'
    $script:Filter = ''
    $script:Category = ''
    Update-Title
    Update-List

    [System.Windows.Forms.Application]::Run($form)

    foreach ($h in @($script:HotkeyTable)) { try { $hot.Unreg([int]$h.Id) } catch { } }
}
catch {
    # The window is hidden at start, so an error has to be shown, not swallowed.
    $err = $_
    try {
        ($err | Out-String) + $err.ScriptStackTrace |
            Set-Content -LiteralPath (Join-Path $script:DataDir 'error.log') -Encoding UTF8
    }
    catch { }
    try {
        [void][System.Windows.Forms.MessageBox]::Show(
            ('Quick Paste stopped because of an error:' + "`r`n`r`n" + $err.Exception.Message), 'Quick Paste')
    }
    catch { }
}
finally {
    try { if (Test-Path -LiteralPath $script:PidFile) { Remove-Item -LiteralPath $script:PidFile -Force } } catch { }
    try { $mutex.ReleaseMutex() } catch { }
    try { $mutex.Dispose() } catch { }
}

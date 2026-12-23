#!/usr/bin/env python3
"""win_ui.py — the launcher's window on cutestation, driven and photographed without the owner's mouse (messages to its window only).

  tools/win_ui.py TAG [--name "Folder Name"] [--readonly] [--old DLL] [--source URL] [--args "--full"] STEP [STEP ...]

Steps: `shot NAME` (the window as the desktop draws it, frame included), `click X Y` / `move X Y` (client pixels), `key VK` (hex), `wait SECS`, `wheel X Y N`, `rect`, `close`, `ls` (the game folder's top level).
The launcher runs from the unzipped release with its own %APPDATA% / %LOCALAPPDATA% and a launcher.json that names the game folder
C:\\cml-stage\\TAG\\NAME (from C:\\cml-clean) and --source (default: tools/win_launcher.py's server, started here).
--readonly / --old as in win_launcher.py.  Pictures: /mnt/ephemeral/chantelise-mod-loader/win/TAG.
"""
import argparse, json, os, shutil
import win_common as w
import win_launcher as wl

UI = r"""Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.Drawing; using System.Runtime.InteropServices;
public static class Ui {
  [StructLayout(LayoutKind.Sequential)] public struct R { public int l, t, r, b; }
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern bool GetClientRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref Point p);
  public static void Shot(IntPtr h, string path) {
    R r; GetWindowRect(h, out r);
    using (var b = new Bitmap(r.r - r.l, r.b - r.t)) { using (var g = Graphics.FromImage(b)) { var dc = g.GetHdc(); PrintWindow(h, dc, 2); g.ReleaseHdc(dc); } b.Save(path); }
  }
  delegate bool Each(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each f, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  public static IntPtr Find(int pid) {   // (not Process.MainWindowHandle: that can be the GL set-up's tiny helper window)
    IntPtr hit = IntPtr.Zero;
    EnumWindows((h, l) => { uint p; R r; GetWindowThreadProcessId(h, out p); GetClientRect(h, out r); if (p == pid && IsWindowVisible(h) && r.r > 100) hit = h; return hit == IntPtr.Zero; }, IntPtr.Zero);
    return hit; }
  public static void Click(IntPtr h, IntPtr at) {   // in one go: Windows takes the pointer away again (WM_MOUSELEAVE), the real mouse isn't there
    PostMessage(h, 0x200, IntPtr.Zero, at); PostMessage(h, 0x201, (IntPtr)1, at); PostMessage(h, 0x202, IntPtr.Zero, at); }
  public static IntPtr At(int x, int y) { return (IntPtr)((y << 16) | (x & 0xffff)); }
}
'@
[void][Ui]::SetThreadDpiAwarenessContext([IntPtr](-4))
"""


def step(s):
    c, *a = s.split()
    pos = f"[Ui]::At({a[0]}, {a[1]})" if c in ("click", "move", "wheel") else ""
    move = f"[void][Ui]::PostMessage($h, 0x200, [IntPtr]0, {pos}); Start-Sleep -Milliseconds 150\n"
    return {
        "shot": lambda: f"[Ui]::Shot($h, \"$o\\{a[0]}.png\")",
        "move": lambda: move,
        "click": lambda: f"[Ui]::Click($h, {pos}); Start-Sleep -Milliseconds 700",
        "wheel": lambda: move + f"$pt = New-Object Drawing.Point({a[0]}, {a[1]}); [void][Ui]::ClientToScreen($h, [ref]$pt)\n"
                         f"[void][Ui]::PostMessage($h, 0x20A, [IntPtr]({int(a[2]) * 120} * 65536), [Ui]::At($pt.X, $pt.Y)); Start-Sleep -Milliseconds 500",
        "key": lambda: f"[void][Ui]::PostMessage($h, 0x100, [IntPtr]0x{a[0]}, [IntPtr]1); Start-Sleep -Milliseconds 60; [void][Ui]::PostMessage($h, 0x101, [IntPtr]0x{a[0]}, [IntPtr]0xC0000001L); Start-Sleep -Milliseconds 300",
        "wait": lambda: f"Start-Sleep {a[0]}",
        "rect": lambda: "$r = New-Object Ui+R; [void][Ui]::GetWindowRect($h, [ref]$r); $c = New-Object Ui+R; [void][Ui]::GetClientRect($h, [ref]$c); \"window $($r.l),$($r.t) - $($r.r),$($r.b), client $($c.r)x$($c.b), dpi $([Ui]::GetDpiForWindow($h))\"",
        "close": lambda: "[void][Ui]::PostMessage($h, 0x10, [IntPtr]0, [IntPtr]0); Start-Sleep 1",
        "ls": lambda: "'folder: ' + ((Get-ChildItem -LiteralPath $g -Force | ForEach-Object Name) -join ', ')",
    }[c]()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("tag"); ap.add_argument("steps", nargs="+"); ap.add_argument("--name", default="Chantelise"); ap.add_argument("--args", default="")
    ap.add_argument("--readonly", action="store_true"); ap.add_argument("--old"); ap.add_argument("--source"); ap.add_argument("--no-game", action="store_true")
    ap.add_argument("--keep", action="store_true"); ap.add_argument("--again", action="store_true", help="the stage of an earlier --keep run")
    a = ap.parse_args()
    stop = lambda: None
    if not a.source:
        a.source, stop = wl.serve(8777)
    out = os.path.join(w.HOME, "win", a.tag); os.makedirs(out, exist_ok=True)
    st = f"{w.STAGE}\\{a.tag}"
    if not a.again:
        w.make_clean()
        wl.stage(st, a.name, a.old, a.readonly)
        js = os.path.join(out, "launcher.json")
        json.dump({"game_path": "" if a.no_game else f"{st}\\{a.name}", "game_exe": "chantelise.exe", "loader_dll": "", "sources": [a.source]}, open(js, "w"))
        w.ssh(f"New-Item -ItemType Directory -Force '{st}\\roam\\chantelise-mod-loader' | Out-Null"); w.put(js, f"{st}\\roam\\chantelise-mod-loader\\launcher.json")
    steps = "\n".join(step(s) for s in a.steps)
    print(w.job(a.tag, UI + w.watch(f"'{st}'", False) + f"""
$s = '{st}'; $g = Join-Path $s '{a.name}'; $o = "$s\\out"; $env:APPDATA = "$s\\roam"; $env:LOCALAPPDATA = "$s\\local"
$l = (Get-ChildItem "$s\\unzipped" -Recurse -Filter chantelise-launcher.exe).FullName
$p = Start-Process -FilePath $l {"-ArgumentList '" + a.args + "'" if a.args else ""} -PassThru; $null = $p.Handle
for ($i = 0; $i -lt 100 -and ($h = [Ui]::Find($p.Id)) -eq 0; $i++) {{ Start-Sleep -Milliseconds 100 }}
"window after $($i * 100) ms"; Start-Sleep 2
{steps}
if (-not $p.HasExited) {{ Stop-Process -Id $p.Id -Force }} else {{ "launcher exit $($p.ExitCode)" }}
Get-Process chantelise -ErrorAction SilentlyContinue | Where-Object {{ $_.Path -like "$s\\*" }} | ForEach-Object {{ "game running: '$($_.MainWindowTitle)'"; Stop-Process -Id $_.Id -Force }}
Start-Sleep 1; [CmlPc]::Quiet()
Get-ChildItem "$s\\local\\chantelise-mod-loader\\launcher.log","$g\\cml.log" -ErrorAction SilentlyContinue | Copy-Item -Destination $o
""", 200))
    stop()
    w.get(f"{st}\\out\\*", out)
    if not a.keep:
        wl.unstage(st)
    print("\n".join(sorted(os.path.join(out, f) for f in os.listdir(out))))


if __name__ == "__main__":
    main()

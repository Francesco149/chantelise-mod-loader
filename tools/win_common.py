#!/usr/bin/env python3
"""win_common.py — cutestation for the tools/win_*.py scripts: PowerShell over ssh, jobs in the interactive session, folder listings.

  tools/win_common.py idle          # exit 0 = nobody touched the PC for 10 minutes and nothing runs full screen; else 1, and why
  tools/win_common.py ps FILE.ps1   # run a script there (ssh session: administrator, no desktop)
  tools/win_common.py job FILE.ps1  # run a script in the interactive session (the player's rights, a desktop, the GPU)
  tools/win_common.py tunnel PORT   # a game's dev server (devserver=PORT) here on the same port until ^C

Only C:\\cml-* and jobs through C:\\chf-rhost\\queue (chantelise-foss's runner).  Host: $RHOST_WIN (default win).
Scripts go over as files with a BOM (PowerShell 5 reads others as ANSI) and run with -File; nothing here kills an ssh in mid-command.
"""
import os, socket, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODS_REPO = os.environ.get("CML_MODS", "/opt/src/chantelise-mods")
HOME = os.environ.get("CML_HOME", "/mnt/ephemeral/chantelise-mod-loader")
HOST = os.environ.get("RHOST_WIN", "win")
STEAM = r"C:\Program Files (x86)\Steam\steamapps\common\Chantelise"
UNPACKED = os.path.join(os.environ.get("CHF_EPHE", "/mnt/ephemeral/chantelise-foss"), "game", "chantelise.unpacked.exe")
STAGE = r"C:\cml-stage"
CLEAN = r"C:\cml-clean"          # the game as Steam installs it, with the unpacked exe as chantelise.exe
QUEUE = r"C:\chf-rhost\queue"

# listing FOLDER: every file with size, date and hash, every folder: two listings are equal = the folder is as it was
LISTING = r"""function Listing($root) {
  Get-ChildItem -LiteralPath $root -Recurse -Force | Sort-Object FullName | ForEach-Object {
    $n = $_.FullName.Substring($root.Length + 1)
    if ($_.PSIsContainer) { "$n\" } else { '{0}|{1}|{2}|{3}' -f $n, $_.Length, $_.LastWriteTimeUtc.ToString('s'), (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash }
  }
}
"""

# The owner may be at the PC.  CmlPc: how long nobody touched it; Watch(folder): a thread that mutes every sound session of a program in
# `folder` from its first moment and, with takesScreen, ends that program as soon as somebody touches the PC (four inputs within 3 s: a program
# that goes full screen makes one itself, which is noted in _input.txt so that it doesn't count as the owner's); Quiet(): after the programs are
# gone, takes the mute off again (Windows remembers it per exe: a player's own copy would stay silent for good).
PC = r"""Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Threading;
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class CmlDevEnum {}
[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ICmlEnum { [PreserveSig] int a(); [PreserveSig] int Default(int flow, int role, out ICmlDev d); }
[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ICmlDev { [PreserveSig] int Activate(ref Guid iid, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
[ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ICmlMgr { [PreserveSig] int a(); [PreserveSig] int b(); [PreserveSig] int Sessions(out ICmlList l); }
[ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ICmlList { [PreserveSig] int Count(out int n); [PreserveSig] int Get(int i, [MarshalAs(UnmanagedType.IUnknown)] out object s); }
[ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ICmlSes { [PreserveSig] int a(); [PreserveSig] int b(); [PreserveSig] int c(); [PreserveSig] int d(); [PreserveSig] int e(); [PreserveSig] int f(); [PreserveSig] int g(); [PreserveSig] int h(); [PreserveSig] int i(); [PreserveSig] int j(); [PreserveSig] int k(); [PreserveSig] int Pid(out int pid); }
[ComImport, Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ICmlVol { [PreserveSig] int a(); [PreserveSig] int b(); [PreserveSig] int SetMute(int m, IntPtr ctx); [PreserveSig] int GetMute(out int m); }
[ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ICmlMeter { [PreserveSig] int Peak(out float p); }
public static class CmlPc {
  public static List<string> Peaks = new List<string>();   // "SECONDS PEAK" of the watched programs ten times a second, as they play it (the mute comes after)
  static DateTime t0, tp;
  [StructLayout(LayoutKind.Sequential)] struct L { public uint s, t; }
  [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref L l);
  [DllImport("shell32.dll")] static extern int SHQueryUserNotificationState(out int s);
  static uint Last() { L l = new L(); l.s = 8; GetLastInputInfo(ref l); return l.t; }
  const string Note = @"C:\cml-stage\_input.txt";   // "TICK EARLIER": the input at TICK was a test's own, the owner's last one was at EARLIER
  static uint Owner() { uint t = Last(); try { var a = System.IO.File.ReadAllText(Note).Split(' '); if (uint.Parse(a[0]) == t) return uint.Parse(a[1]); } catch { } return t; }
  public static uint Idle() { return unchecked((uint)Environment.TickCount - Owner()) / 1000; }
  public static int State() { int s; SHQueryUserNotificationState(out s); return s; }   // 2 = a full-screen program, 3 = Direct3D full screen, 4 = presentation
  public static string Taken(int minutes) { int s = State(); return Idle() < minutes * 60 ? "somebody used the PC " + Idle() + " s ago" : s >= 2 && s <= 4 ? "a full-screen program is running (state " + s + ")" : ""; }
  static List<object> held = new List<object>(); static HashSet<int> seen = new HashSet<int>(); static bool on; static Thread th; static uint mark, before; static volatile bool own, person; static Queue<DateTime> inputs = new Queue<DateTime>();
  public static string Log = "";
  public static void Mine(Action input) { own = true; input(); Thread.Sleep(200); mark = Last(); own = false; }   // input the test makes itself
  static bool In(int pid, string dir, out Process p) { p = null; try { p = Process.GetProcessById(pid); return p.MainModule.FileName.StartsWith(dir, StringComparison.OrdinalIgnoreCase); } catch { return false; } }
  static void Sweep(string dir) {
    ICmlDev d; if (((ICmlEnum)new CmlDevEnum()).Default(0, 1, out d) != 0) return;
    Guid iid = typeof(ICmlMgr).GUID; object o; if (d.Activate(ref iid, 23, IntPtr.Zero, out o) != 0) return;
    ICmlList l; if (((ICmlMgr)o).Sessions(out l) != 0) return;
    int n; l.Count(out n);
    for (int i = 0; i < n; i++) {
      object s; if (l.Get(i, out s) != 0) continue; int pid; ((ICmlSes)s).Pid(out pid); Process p;
      if (pid == 0 || !In(pid, dir, out p)) continue;
      int m; ((ICmlVol)s).GetMute(out m);
      if (m == 0) ((ICmlVol)s).SetMute(1, IntPtr.Zero);
      if (seen.Add(pid)) { held.Add(s); Log += "sound of pid " + pid + (m == 0 ? ": muted from outside; " : ": muted itself; "); }
    } }
  public static void Watch(string dir, bool takesScreen) {
    t0 = tp = DateTime.Now; before = Owner(); mark = Last(); on = true; dir = dir.TrimEnd((char)92) + (char)92;
    th = new Thread(() => { while (on) {
      try { Sweep(dir); } catch (Exception e) { if (!Log.Contains(e.Message)) Log += e.Message + "; "; }
      if (!own && Last() != mark) { mark = Last(); inputs.Enqueue(DateTime.Now); }
      while (inputs.Count > 0 && (DateTime.Now - inputs.Peek()).TotalSeconds > 3) inputs.Dequeue();
      if (inputs.Count >= 4) person = true;
      if ((DateTime.Now - tp).TotalMilliseconds >= 100) { tp = DateTime.Now; float top = 0; foreach (var s in held) { float v; if (((ICmlMeter)s).Peak(out v) == 0 && v > top) top = v; } Peaks.Add(((tp - t0).TotalSeconds).ToString("0.0", System.Globalization.CultureInfo.InvariantCulture) + " " + top.ToString("0.0000", System.Globalization.CultureInfo.InvariantCulture)); }
      if (takesScreen && person) { Log += "STOPPED: somebody touched the PC; "; foreach (var p in Process.GetProcesses()) { Process q; if (In(p.Id, dir, out q)) { try { q.Kill(); } catch {} } } on = false; }
      Thread.Sleep(15); } });
    th.IsBackground = true; th.SetApartmentState(ApartmentState.MTA); th.Start(); }
  public static string Quiet() { on = false; if (th != null) th.Join(2000); Thread.Sleep(300); foreach (var s in held) ((ICmlVol)s).SetMute(0, IntPtr.Zero); held.Clear(); if (!person) try { System.IO.File.WriteAllText(Note, Last() + " " + before); } catch { } return Log + (person ? "somebody used the PC meanwhile" : ""); }
}
'@
"""


def win(p):
    return p.replace("\\", "/")


def ssh(cmd, check=True):
    r = subprocess.run(["ssh", HOST, cmd], capture_output=True, text=True, errors="replace")
    if check and r.returncode:
        err = "\n".join(l for l in r.stderr.splitlines() if not l.startswith("**"))
        sys.exit(f"ssh {HOST} failed ({r.returncode}): {cmd[:120]}…\n{r.stdout[-400:]}{err[-800:]}")
    return r.stdout


def put(srcs, dst):
    srcs = [srcs] if isinstance(srcs, str) else srcs
    subprocess.run(["scp", "-q", "-r", *srcs, f"{HOST}:{win(dst)}"], check=True)


def get(src, dst):
    return subprocess.run(["scp", "-q", "-r", f"{HOST}:{win(src)}", dst]).returncode == 0


def _script(text):
    f = tempfile.NamedTemporaryFile("w", suffix=".ps1", encoding="utf-8-sig", newline="\r\n", delete=False)
    f.write("[Console]::OutputEncoding = [Text.Encoding]::UTF8\n" + text); f.close()
    return f.name


def guard():
    free = float(ssh("[int]((Get-PSDrive C).Free / 1GB)").strip().splitlines()[-1])
    if free < 30:
        sys.exit(f"DISK LOW: {free:.0f} GB free on C:")


def ps(text, check=True):
    """Run a script in the ssh session (administrator, no desktop)."""
    f, there = _script(text), f"{STAGE}\\_{os.getpid()}-{time.time_ns()}.ps1"
    ssh(f"New-Item -ItemType Directory -Force '{STAGE}' | Out-Null")
    put(f, there); os.unlink(f)
    return ssh(f"powershell -NoProfile -ExecutionPolicy Bypass -File '{there}'; $e = $LASTEXITCODE; Remove-Item '{there}'; exit $e", check)


def start_job(name, text):
    f, jid = _script(text), f"cml-{name}-{int(time.time() * 10)}"
    put(f, f"{QUEUE}\\{jid}.tmp"); os.unlink(f)
    ssh(f"Rename-Item '{QUEUE}\\{jid}.tmp' '{jid}.job.ps1'")
    return jid


def wait_job(jid, secs=200):
    """The job's output, or None when it still runs after `secs` (call again)."""
    q, t0 = f"{QUEUE}\\{jid}", time.time()
    while time.time() - t0 < secs:
        if ssh(f"Test-Path '{q}.done'").strip() == "True":
            return ssh(f"[Console]::OutputEncoding = [Text.Encoding]::UTF8; Get-Content -Encoding UTF8 '{q}.out'; Remove-Item '{q}.*'", check=False).strip()
        time.sleep(2)
    return None


def job(name, text, secs=200):
    """Run a script in the interactive session (the player's own rights, a desktop, a real D3D device); its output."""
    jid = start_job(name, text)
    out = wait_job(jid, secs)
    if out is None:
        sys.exit(f"job {jid} still runs after {secs} s: its output is {QUEUE}\\{jid}.out")
    return out


def takes_screen(cfg):
    """Do these cml_loader.cfg lines cover the desktop?"""
    return any(kv in ("display=borderless", "display=exclusive") for kv in cfg)


def watch(folder, screen):
    """For the head of a job that starts a game in `folder`: the sound watch, and with `screen` a look whether the PC is free (exit 9 = not)."""
    return PC + ("$t = [CmlPc]::Taken(10); if ($t) { \"SCREEN TAKEN: $t\"; exit 9 }\n" if screen else "") + f"[CmlPc]::Watch({folder}, ${str(bool(screen)).lower()})\n"


def screen_free(minutes=10):
    """(True / False, why): may a test take the screen?"""
    out = job("idle", PC + f"'=' + [CmlPc]::Taken({minutes}); [CmlPc]::Idle()", 60).splitlines()
    why = next(l for l in out if l.startswith("="))[1:]
    return not why, why or f"unused for {int(out[-1]) // 60} min"


def my_ip():
    """This machine's address as cutestation reaches it."""
    host = subprocess.run(["ssh", "-G", HOST], capture_output=True, text=True).stdout
    name = next(l.split()[1] for l in host.splitlines() if l.startswith("hostname "))
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.connect((socket.gethostbyname(name), 9))
        return s.getsockname()[0]


def make_clean():
    """C:\\cml-clean, once: Steam's files (read only from there), the unpacked exe as chantelise.exe (no Steam needed)."""
    guard()
    ps(f"""$g = '{STEAM}'; $c = '{CLEAN}'
New-Item -ItemType Directory -Force $c | Out-Null
Get-ChildItem $g | Where-Object {{ $_.Name -ne 'chantelise.exe' -and -not (Test-Path (Join-Path $c $_.Name)) }} | ForEach-Object {{ Copy-Item -Recurse $_.FullName $c }}""")
    if ssh(f"Test-Path '{CLEAN}\\chantelise.exe'").strip() != "True":
        put(UNPACKED, f"{CLEAN}\\chantelise.exe")


# Fork-Clean DEST: a game folder of its own in no time: the big files hard links to C:\cml-clean, what the game or the launcher writes copied
FORK = f"""function Fork-Clean($dest) {{
  $c = '{CLEAN}'
  Get-ChildItem $c -Recurse -File | ForEach-Object {{
    $t = Join-Path $dest $_.FullName.Substring($c.Length + 1); $d = Split-Path $t
    if (-not (Test-Path -LiteralPath $d)) {{ New-Item -ItemType Directory -Force $d | Out-Null }}
    if ($_.Name -in 'chante.ini','custom.exe','chantelise.exe') {{ Copy-Item $_.FullName $t }} else {{ New-Item -ItemType HardLink -Path $t -Target $_.FullName | Out-Null }}
  }}
}}
"""


def main():
    a = sys.argv[1:]
    if a[:1] == ["idle"]:
        ok, why = screen_free(); print("free:" if ok else "taken:", why); sys.exit(0 if ok else 1)
    if a[:1] == ["ps"] and len(a) == 2:
        return print(ps(open(a[1], encoding="utf-8-sig").read()))
    if a[:1] == ["job"] and len(a) == 2:
        return print(job(os.path.basename(a[1]).split(".")[0], open(a[1], encoding="utf-8-sig").read()))
    if a[:1] == ["tunnel"] and len(a) == 2:
        os.execvp("ssh", ["ssh", "-N", "-L", f"{a[1]}:127.0.0.1:{a[1]}", HOST])
    sys.exit(__doc__)


if __name__ == "__main__":
    main()

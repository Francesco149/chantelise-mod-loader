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

IDLE = r"""Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class CmlIdle {
  [StructLayout(LayoutKind.Sequential)] struct L { public uint s, t; }
  [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref L l);
  [DllImport("shell32.dll")] static extern int SHQueryUserNotificationState(out int s);
  public static uint Seconds() { L l = new L(); l.s = 8; GetLastInputInfo(ref l); return unchecked((uint)Environment.TickCount - l.t) / 1000; }
  public static int State() { int s; SHQueryUserNotificationState(out s); return s; }
}
'@
$idle = [CmlIdle]::Seconds(); $state = [CmlIdle]::State()   # 2 = a full-screen program, 3 = Direct3D full screen, 4 = presentation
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


def screen_free(minutes=10):
    """(True / False, why): may a test take the screen?"""
    out = job("idle", IDLE + '"$idle $state"', 60).split()
    idle, state = int(out[-2]), int(out[-1])
    if idle < minutes * 60:
        return False, f"somebody used the PC {idle} s ago"
    if state in (2, 3, 4):
        return False, f"a full-screen program is running (state {state})"
    return True, f"unused for {idle // 60} min"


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

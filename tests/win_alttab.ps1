# tests/win_alttab.ps1 - tools/win_run.py --during: Alt+Tab away from the game and back, 18 s after the start; what Windows shows; then the window is closed as a player does.
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Threading;
public static class CmlKeys { [DllImport("user32.dll")] public static extern void keybd_event(byte v, byte s, uint f, IntPtr e);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
 [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
 [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Ansi)] public struct DM { [MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)] public string n; public short a,b,c,d; public int e; public int x,y,o,fo; public short f,g,h,i,j; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)] public string fn; public short lp; public int bpp,w,hh,fl,hz; public int r1,r2,r3,r4,r5,r6,r7,r8; }
 [DllImport("user32.dll", CharSet=CharSet.Ansi)] public static extern bool EnumDisplaySettingsA(string d, int m, ref DM dm);
 public static string Mode() { DM d = new DM(); d.c = (short)Marshal.SizeOf(typeof(DM)); EnumDisplaySettingsA(null, -1, ref d); return d.w+"x"+d.hh+"@"+d.hz+" "+d.bpp+"bpp"; }
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 public static void Front(IntPtr h) { keybd_event(0x12,0x38,0,IntPtr.Zero); SetForegroundWindow(h); Thread.Sleep(50); keybd_event(0x12,0x38,2,IntPtr.Zero); }   // a program the user didn't start himself opens behind
 public static void AltTab() { keybd_event(0x12,0x38,0,IntPtr.Zero); Thread.Sleep(80); keybd_event(9,0xf,0,IntPtr.Zero); Thread.Sleep(80); keybd_event(9,0xf,2,IntPtr.Zero); Thread.Sleep(80); keybd_event(0x12,0x38,2,IntPtr.Zero); } }
'@
function S($n) { $p.Refresh(); $q = 0; [void][CmlKeys]::GetWindowThreadProcessId([CmlKeys]::GetForegroundWindow(), [ref]$q); "$n`: game in front=$($q -eq $p.Id) minimized=$(-not $p.HasExited -and [CmlKeys]::IsIconic($p.MainWindowHandle)) desktop=$([CmlKeys]::Mode()) responding=$($p.Responding) exited=$($p.HasExited)" }
S 'start'; Start-Sleep 6; $p.Refresh(); $h = $p.MainWindowHandle; [CmlPc]::Mine([Action]{ [CmlKeys]::Front($h) }); Start-Sleep 12; S 'playing'
foreach ($i in 1, 2) {
  [CmlPc]::Mine([Action]{ [CmlKeys]::AltTab() }); Start-Sleep 4; S "away $i"
  [CmlPc]::Mine([Action]{ [CmlKeys]::AltTab() }); Start-Sleep 5; S "back $i" }
while (-not (Get-ChildItem "$d\mods" -Recurse -Filter done.txt) -and -not $p.HasExited -and ((Get-Date) - $t0).TotalSeconds -lt 80) { Start-Sleep 1 }
S 'before closing'; if (-not $p.HasExited) { [void]$p.CloseMainWindow(); Start-Sleep 2; $w = $p.WaitForExit(500); "it asks first: $(-not $w)" }; "closed: exited=$($p.HasExited) code=$($p.ExitCode) desktop=$([CmlKeys]::Mode())"

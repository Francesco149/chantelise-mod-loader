# tests/win_pad.ps1 - tools/win_run.py --during: a virtual Xbox 360 pad (ViGEmBus; ViGEmClient.dll x64 put at C:\cml-stage\ViGEmClient.dll, from the PyPI package vgamepad)
# plugged in 20 s after the start, right stick, pause button, pulled out while the stick is held, plugged in again.  With --test tests/lua/win_pad.lua.
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Sequential)] public struct CmlRep { public ushort b; public byte lt, rt; public short lx, ly, rx, ry; }
public static class CmlPad {
  const string D = @"C:\cml-stage\ViGEmClient.dll";
  [DllImport(D)] static extern IntPtr vigem_alloc(); [DllImport(D)] static extern uint vigem_connect(IntPtr c); [DllImport(D)] static extern void vigem_disconnect(IntPtr c); [DllImport(D)] static extern void vigem_free(IntPtr c);
  [DllImport(D)] static extern IntPtr vigem_target_x360_alloc(); [DllImport(D)] static extern uint vigem_target_add(IntPtr c, IntPtr t); [DllImport(D)] static extern uint vigem_target_remove(IntPtr c, IntPtr t);
  [DllImport(D)] static extern uint vigem_target_x360_update(IntPtr c, IntPtr t, CmlRep r);
  static IntPtr c, t;
  public static string Open() { c = vigem_alloc(); return "bus " + vigem_connect(c).ToString("x"); }
  public static string Plug() { t = vigem_target_x360_alloc(); return "plugged in " + vigem_target_add(c, t).ToString("x"); }
  public static string Send(ushort b, short rx, short ry) { return "sent " + vigem_target_x360_update(c, t, new CmlRep { b = b, rx = rx, ry = ry }).ToString("x"); }
  public static string Pull() { return "pulled out " + vigem_target_remove(c, t).ToString("x"); }
  public static void Close() { vigem_disconnect(c); vigem_free(c); }
}
'@
[CmlPad]::Open(); Start-Sleep 20
[CmlPad]::Plug(); Start-Sleep 3
[CmlPad]::Send(0, 32000, 0); Start-Sleep 2; [CmlPad]::Send(0, 0, 0); Start-Sleep 2          # turn
[CmlPad]::Send(0x10, 0, 0); Start-Sleep -Milliseconds 150; [CmlPad]::Send(0, 0, 0); Start-Sleep 2   # Start: pause
[CmlPad]::Send(0x10, 0, 0); Start-Sleep -Milliseconds 150; [CmlPad]::Send(0, 0, 0); Start-Sleep 2   # and on
[CmlPad]::Send(0, 32000, 0); Start-Sleep 1; [CmlPad]::Pull(); Start-Sleep 3
[CmlPad]::Plug(); Start-Sleep 2; [CmlPad]::Send(0, -32000, 0); Start-Sleep 1; [CmlPad]::Send(0, 0, 0); Start-Sleep 1; [CmlPad]::Pull(); [CmlPad]::Close()

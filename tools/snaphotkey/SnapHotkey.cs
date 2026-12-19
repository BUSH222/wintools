// SnapHotkey.cs - Win+Shift+3 full-screen screenshot helper (macOS Shift+Cmd+3 style).
//
// WH_KEYBOARD_LL hook that swallows Win+Shift+3 and saves the whole virtual screen as
//   <MyPictures>\Screenshots\Screenshot yyyy-MM-dd HHmmss.png
// and also puts the image on the clipboard.
//
// Why a hook: RegisterHotKey cannot take Win+Shift+<digit> (error 1409) because Windows
// owns Win+Shift+1..9 (new instance of the taskbar-pinned app at that position); a
// low-level hook sees the keys first and swallows the combo. Caveat: a medium-integrity
// hook does not see keys typed into elevated (Run as administrator) windows.
//
// Build: csc /target:winexe /optimize+ /out:snaphotkey.exe /win32manifest:snap.manifest ^
//            /r:System.Drawing.dll /r:System.Windows.Forms.dll SnapHotkey.cs
// Autostart: HKCU\Software\Microsoft\Windows\CurrentVersion\Run value "SnapHotkey"
// Log: none (silent). Single instance via named mutex.

using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

static class Snap
{
    public static string Capture()
    {
        try
        {
            Rectangle bounds = SystemInformation.VirtualScreen;
            using (Bitmap bmp = new Bitmap(bounds.Width, bounds.Height, PixelFormat.Format32bppArgb))
            {
                using (Graphics g = Graphics.FromImage(bmp))
                    g.CopyFromScreen(bounds.X, bounds.Y, 0, 0, bounds.Size, CopyPixelOperation.SourceCopy);
                string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "Screenshots");
                Directory.CreateDirectory(dir);
                string name = "Screenshot " + DateTime.Now.ToString("yyyy-MM-dd HHmmss") + ".png";
                string path = Path.Combine(dir, name);
                bmp.Save(path, ImageFormat.Png);
                for (int i = 0; i < 6; i++)
                {
                    try { Clipboard.SetImage(bmp); break; }
                    catch { Thread.Sleep(60); }
                }
                return path;
            }
        }
        catch (Exception ex) { return "ERR: " + ex.Message; }
    }
}

sealed class HookApp : IDisposable
{
    delegate IntPtr LowLevelKeyboardProc(int nCode, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll", SetLastError = true)]
    static extern IntPtr SetWindowsHookEx(int idHook, LowLevelKeyboardProc lpfn, IntPtr hMod, uint dwThreadId);
    [DllImport("user32.dll", SetLastError = true)]
    static extern bool UnhookWindowsHookEx(IntPtr hhk);
    [DllImport("user32.dll")]
    static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr GetModuleHandle(string lpModuleName);
    [DllImport("user32.dll")]
    static extern short GetAsyncKeyState(int vKey);

    const int WH_KEYBOARD_LL = 13;
    const int WM_KEYDOWN = 0x0100, WM_KEYUP = 0x0101, WM_SYSKEYDOWN = 0x0104, WM_SYSKEYUP = 0x0105;
    const int VK_SHIFT = 0x10, VK_LSHIFT = 0xA0, VK_RSHIFT = 0xA1, VK_LWIN = 0x5B, VK_RWIN = 0x5C, VK_3 = 0x33;

    [StructLayout(LayoutKind.Sequential)]
    struct KBDLLHOOKSTRUCT { public uint vkCode; public uint scanCode; public uint flags; public uint time; public UIntPtr dwExtraInfo; }

    IntPtr hook = IntPtr.Zero;
    LowLevelKeyboardProc proc;
    bool winDown, shiftDown, fired, swallowWinUp;
    int lastFire;

    public string Install()
    {
        winDown = (GetAsyncKeyState(VK_LWIN) & 0x8000) != 0 || (GetAsyncKeyState(VK_RWIN) & 0x8000) != 0;
        shiftDown = (GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0;
        proc = HookProc;
        hook = SetWindowsHookEx(WH_KEYBOARD_LL, proc, GetModuleHandle(null), 0);
        if (hook == IntPtr.Zero) return "HOOK FAILED err=" + Marshal.GetLastWin32Error();
        return "hook installed";
    }

    IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0)
        {
            KBDLLHOOKSTRUCT k = (KBDLLHOOKSTRUCT)Marshal.PtrToStructure(lParam, typeof(KBDLLHOOKSTRUCT));
            int msg = wParam.ToInt32();
            bool down = (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN);
            bool up = (msg == WM_KEYUP || msg == WM_SYSKEYUP);
            uint vk = k.vkCode;

            if (vk == VK_LWIN || vk == VK_RWIN)
            {
                if (down) { winDown = true; fired = false; }
                else if (up)
                {
                    winDown = false;
                    if (swallowWinUp) { swallowWinUp = false; return (IntPtr)1; }
                }
            }
            else if (vk == VK_SHIFT || vk == VK_LSHIFT || vk == VK_RSHIFT)
            {
                if (down) shiftDown = true;
                if (up) shiftDown = false;
            }
            else if (vk == VK_3)
            {
                if (down && winDown && shiftDown)
                {
                    int now = Environment.TickCount;
                    if (!fired && unchecked(now - lastFire) > 400)
                    {
                        fired = true;
                        swallowWinUp = true;
                        lastFire = now;
                        Thread t = new Thread(delegate() { Snap.Capture(); });
                        t.SetApartmentState(ApartmentState.STA);
                        t.IsBackground = true;
                        t.Start();
                    }
                    return (IntPtr)1;
                }
                if (up && fired) return (IntPtr)1;
            }
        }
        return CallNextHookEx(hook, nCode, wParam, lParam);
    }

    public void Dispose()
    {
        if (hook != IntPtr.Zero) { UnhookWindowsHookEx(hook); hook = IntPtr.Zero; }
    }
}

static class Program
{
    [STAThread]
    static void Main()
    {
        bool created;
        using (Mutex mutex = new Mutex(true, "Local\\SnapHotkeyWinShift3", out created))
        {
            if (!created) return;
            try
            {
                HookApp app = new HookApp();
                string res = app.Install();
                if (!res.StartsWith("hook")) return;
                Application.Run();
                app.Dispose();
            }
            catch { }
        }
    }
}

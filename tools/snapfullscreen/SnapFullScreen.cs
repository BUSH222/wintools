// SnapFullScreen.cs - one-shot full-screen capture (same capture logic as SnapHotkey,
// without the hotkey hook). Double-click or bind it yourself.
// Saves <MyPictures>\Screenshots\Screenshot yyyy-MM-dd HHmmss.png and copies to clipboard.
//
// Build: csc /target:winexe /optimize+ /out:snapfullscreen.exe /win32manifest:..\snaphotkey\snap.manifest ^
//            /r:System.Drawing.dll /r:System.Windows.Forms.dll SnapFullScreen.cs

using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Threading;
using System.Windows.Forms;

static class Program
{
    [STAThread]
    static void Main()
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
                bmp.Save(Path.Combine(dir, name), ImageFormat.Png);
                for (int i = 0; i < 6; i++)
                {
                    try { Clipboard.SetImage(bmp); break; }
                    catch { Thread.Sleep(60); }
                }
            }
        }
        catch { }
    }
}

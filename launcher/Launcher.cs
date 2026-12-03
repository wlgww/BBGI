// BetterGI 材料配置 —— 启动程序
// 在本进程里运行同目录下的「材料配置工具.ps1」，这样任务栏和任务管理器里显示的是本程序，而不是 PowerShell。
// 编译：见 build.ps1
using System;
using System.Collections.Generic;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("BetterGI 材料配置")]
[assembly: System.Reflection.AssemblyProduct("BetterGI 材料配置")]
[assembly: System.Reflection.AssemblyVersion("1.0.0.0")]

static class Program
{
    const string WindowTitle = "BetterGI 材料配置";

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);

    [STAThread]
    static int Main(string[] args)
    {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(dir, "材料配置工具.ps1");
        bool selfTest = Array.Exists(args, a => a.Equals("-SelfTestScript", StringComparison.OrdinalIgnoreCase));

        // 已经开着就把那个窗口切到前面（自检除外）
        bool created;
        using (var mutex = new Mutex(true, "BetterGI.MaterialTool.SingleInstance", out created))
        {
            if (!created && !selfTest)
            {
                IntPtr h = FindWindow(null, WindowTitle);
                if (h != IntPtr.Zero)
                {
                    if (IsIconic(h)) ShowWindowAsync(h, 9);
                    SetForegroundWindow(h);
                }
                return 0;
            }

            if (!File.Exists(script))
            {
                MessageBox.Show("找不到「材料配置工具.ps1」：\n" + script, WindowTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }

            try
            {
                var iss = InitialSessionState.CreateDefault();
                iss.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;
                iss.ApartmentState = ApartmentState.STA;
                iss.ThreadOptions = PSThreadOptions.UseCurrentThread;
                using (var rs = RunspaceFactory.CreateRunspace(iss))
                {
                    rs.ApartmentState = ApartmentState.STA;
                    rs.ThreadOptions = PSThreadOptions.UseCurrentThread;
                    rs.Open();
                    using (var ps = PowerShell.Create())
                    {
                        ps.Runspace = rs;
                        ps.AddCommand(script);
                        // 透传形如 -名字 值 的参数（用于自检）
                        for (int i = 0; i < args.Length; i++)
                        {
                            if (args[i].StartsWith("-") && i + 1 < args.Length) { ps.AddParameter(args[i].Substring(1), args[i + 1]); i++; }
                        }
                        ps.Invoke();
                        // 运行中的非致命错误只记日志，不打扰使用
                        if (ps.Streams.Error.Count > 0)
                        {
                            var msgs = new List<string>();
                            foreach (var e in ps.Streams.Error) msgs.Add(DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  " + e.ToString());
                            try { File.AppendAllText(Path.Combine(dir, "launcher.log"), string.Join(Environment.NewLine, msgs) + Environment.NewLine); } catch { }
                        }
                    }
                }
                return 0;
            }
            catch (Exception ex)
            {
                var inner = ex is RuntimeException && ex.InnerException != null ? ex.InnerException : ex;
                MessageBox.Show("启动失败：\n\n" + inner.Message, WindowTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }
    }
}

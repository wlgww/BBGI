// BetterGI 材料配置 —— 安装程序
// 安装包里的文件（payload.zip）编进本程序，运行后解压到 BetterGI 目录。编译：见 build-installer.ps1
using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("BetterGI 材料配置 安装程序")]
[assembly: AssemblyProduct("BetterGI 材料配置")]
[assembly: AssemblyVersion("1.0.0.0")]

static class Setup
{
    const string Title = "BetterGI 材料配置 安装";
    const string ToolFolder = "材料配置工具";
    const string ExeName = "BetterGI材料配置.exe";

    [STAThread]
    static int Main(string[] args)
    {
        Application.EnableVisualStyles();
        string preset = args.Length > 1 && args[0] == "/dir" ? args[1] : null;
        bool silent = args.Contains("/silent");   // 自检用：直接装到 /dir 指定的目录，不弹窗
        if (silent && preset != null)
        {
            try { Install(preset, false); return 0; }
            catch (Exception ex) { Console.Error.WriteLine(ex.Message); return 1; }
        }
        using (var f = new SetupForm(preset ?? FindBetterGI())) Application.Run(f);
        return 0;
    }

    // ---------------------------------------------------------------- 找 BetterGI
    public static bool IsBetterGI(string dir)
    {
        return !string.IsNullOrEmpty(dir) && File.Exists(Path.Combine(dir, "BetterGI.exe"));
    }

    static string FindBetterGI()
    {
        // 1. 正在运行的 BetterGI
        try
        {
            foreach (var p in Process.GetProcessesByName("BetterGI"))
            {
                try { string d = Path.GetDirectoryName(p.MainModule.FileName); if (IsBetterGI(d)) return d; } catch { }
            }
        }
        catch { }
        // 2. 安装程序所在目录或它的上一级（比如把安装程序放在 BetterGI 目录里运行）
        string here = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
        if (IsBetterGI(here)) return here;
        string up = Path.GetDirectoryName(here);
        if (IsBetterGI(up)) return up;
        // 3. 卸载信息里登记的安装位置
        foreach (var hive in new[] { Registry.LocalMachine, Registry.CurrentUser })
            foreach (var view in new[] { RegistryView.Registry64, RegistryView.Registry32 })
            {
                try
                {
                    using (var root = RegistryKey.OpenBaseKey(hive == Registry.LocalMachine ? RegistryHive.LocalMachine : RegistryHive.CurrentUser, view))
                    using (var un = root.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"))
                    {
                        if (un == null) continue;
                        foreach (string name in un.GetSubKeyNames())
                            using (var k = un.OpenSubKey(name))
                            {
                                string dn = k == null ? null : k.GetValue("DisplayName") as string;
                                if (dn == null || dn.IndexOf("BetterGI", StringComparison.OrdinalIgnoreCase) < 0 && dn.IndexOf("更好的原神", StringComparison.Ordinal) < 0) continue;
                                string loc = (k.GetValue("InstallLocation") as string ?? "").Trim('"', ' ');
                                if (IsBetterGI(loc)) return loc;
                                string icon = (k.GetValue("DisplayIcon") as string ?? "").Split(',')[0].Trim('"', ' ');
                                if (icon.Length > 0 && IsBetterGI(Path.GetDirectoryName(icon))) return Path.GetDirectoryName(icon);
                            }
                    }
                }
                catch { }
            }
        // 4. 常见位置
        foreach (var drive in DriveInfo.GetDrives())
        {
            if (drive.DriveType != DriveType.Fixed || !drive.IsReady) continue;
            foreach (var rel in new[] { @"Program Files\BetterGI", @"Program Files (x86)\BetterGI", "BetterGI", @"Games\BetterGI", @"Program Files\BetterGI\BetterGI" })
            {
                string d = Path.Combine(drive.RootDirectory.FullName, rel);
                if (IsBetterGI(d)) return d;
            }
        }
        return "";
    }

    public static bool HasWebView2()
    {
        const string guid = "{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}";
        foreach (var path in new[] { @"SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\" + guid, @"SOFTWARE\Microsoft\EdgeUpdate\Clients\" + guid })
            foreach (var hive in new[] { Registry.LocalMachine, Registry.CurrentUser })
            {
                try
                {
                    using (var k = hive.OpenSubKey(path))
                    {
                        string v = k == null ? null : k.GetValue("pv") as string;
                        if (!string.IsNullOrEmpty(v) && v != "0.0.0.0") return true;
                    }
                }
                catch { }
            }
        return false;
    }

    // ---------------------------------------------------------------- 安装
    // payload.zip 里有两个顶层目录：材料配置工具\（程序）和 JsScript\（附带的 BetterGI 脚本）
    // 用户自己的数据（工具设置、备份、配置组记录、屏蔽路线等）不在安装包里，所以覆盖安装不会丢
    public static string Install(string bgiDir, bool shortcut)
    {
        string toolDir = Path.Combine(bgiDir, ToolFolder);
        string jsDir = Path.Combine(bgiDir, @"User\JsScript");
        using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
        using (var zip = new ZipArchive(s, ZipArchiveMode.Read))
        {
            foreach (var e in zip.Entries)
            {
                if (string.IsNullOrEmpty(e.Name)) continue;   // 目录
                string rel = e.FullName.Replace('/', '\\');
                string dest;
                if (rel.StartsWith(ToolFolder + "\\")) dest = Path.Combine(toolDir, rel.Substring(ToolFolder.Length + 1));
                else if (rel.StartsWith("JsScript\\")) dest = Path.Combine(jsDir, rel.Substring("JsScript\\".Length));
                else continue;
                string full = Path.GetFullPath(dest);
                if (!full.StartsWith(Path.GetFullPath(bgiDir), StringComparison.OrdinalIgnoreCase)) continue;
                Directory.CreateDirectory(Path.GetDirectoryName(full));
                e.ExtractToFile(full, true);
            }
        }
        string exe = Path.Combine(toolDir, ExeName);
        if (shortcut)
        {
            string lnk = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "BetterGI 材料配置.lnk");
            Type t = Type.GetTypeFromProgID("WScript.Shell");
            dynamic sh = Activator.CreateInstance(t);
            dynamic sc = sh.CreateShortcut(lnk);
            sc.TargetPath = exe;
            sc.WorkingDirectory = toolDir;
            sc.IconLocation = Path.Combine(toolDir, @"launcher\app.ico") + ",0";
            sc.Description = "BetterGI 材料配置";
            sc.Save();
        }
        return exe;
    }
}

class SetupForm : Form
{
    readonly TextBox dirBox = new TextBox();
    readonly Label status = new Label();
    readonly CheckBox shortcut = new CheckBox();
    readonly CheckBox launch = new CheckBox();
    readonly Button installBtn = new Button();

    public SetupForm(string dir)
    {
        Text = "BetterGI 材料配置 安装";
        Font = new Font("Microsoft YaHei UI", 9f);
        FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; MinimizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new Size(560, 300);
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

        var head = new Label { Text = "BetterGI 材料配置", Font = new Font("Microsoft YaHei UI", 14f, FontStyle.Bold), AutoSize = true, Location = new Point(20, 16) };
        var intro = new Label
        {
            Text = "给 BetterGI 用的配置工具：区域特产、怪物材料、锄大地的配置组一键生成，以及刷取统计。\n会安装到 BetterGI 目录下的「材料配置工具」文件夹，并附带一个记录摩拉的小脚本。",
            Location = new Point(22, 52), Size = new Size(520, 40)
        };
        var dirLabel = new Label { Text = "BetterGI 安装目录（里面有 BetterGI.exe 的文件夹）：", AutoSize = true, Location = new Point(22, 104) };
        dirBox.Location = new Point(24, 128); dirBox.Size = new Size(420, 25); dirBox.Text = dir ?? "";
        var browse = new Button { Text = "浏览…", Location = new Point(452, 126), Size = new Size(84, 28) };
        browse.Click += (s, e) =>
        {
            using (var dlg = new FolderBrowserDialog { Description = "选择 BetterGI 的安装目录（里面有 BetterGI.exe）", SelectedPath = dirBox.Text })
                if (dlg.ShowDialog(this) == DialogResult.OK) dirBox.Text = dlg.SelectedPath;
        };
        dirBox.TextChanged += (s, e) => Check();
        status.Location = new Point(22, 162); status.Size = new Size(520, 40);
        shortcut.Text = "在桌面创建快捷方式"; shortcut.Checked = true; shortcut.AutoSize = true; shortcut.Location = new Point(24, 206);
        launch.Text = "安装完成后打开"; launch.Checked = true; launch.AutoSize = true; launch.Location = new Point(200, 206);
        installBtn.Text = "安装"; installBtn.Location = new Point(352, 250); installBtn.Size = new Size(90, 32);
        var cancel = new Button { Text = "取消", Location = new Point(450, 250), Size = new Size(86, 32), DialogResult = DialogResult.Cancel };
        installBtn.Click += (s, e) => DoInstall();
        AcceptButton = installBtn; CancelButton = cancel;
        Controls.AddRange(new Control[] { head, intro, dirLabel, dirBox, browse, status, shortcut, launch, installBtn, cancel });
        Check();
    }

    void Check()
    {
        string d = dirBox.Text.Trim().Trim('"');
        bool ok = Setup.IsBetterGI(d);
        installBtn.Enabled = ok;
        string msg;
        if (ok)
        {
            msg = File.Exists(Path.Combine(d, @"材料配置工具\BetterGI材料配置.exe")) ? "已经装过，会更新到这个版本（你的设置和记录会保留）。" : "找到 BetterGI 了，可以安装。";
            status.ForeColor = Color.FromArgb(24, 120, 70);
        }
        else
        {
            msg = d.Length == 0 ? "没有自动找到 BetterGI，请点「浏览…」选择它的安装目录。" : "这个文件夹里没有 BetterGI.exe，请重新选择。";
            status.ForeColor = Color.FromArgb(200, 60, 40);
        }
        if (!Setup.HasWebView2()) msg += "\n注意：这台电脑没有检测到 WebView2 运行库，工具界面需要它（Win10/11 一般自带）。";
        status.Text = msg;
    }

    void DoInstall()
    {
        string d = dirBox.Text.Trim().Trim('"');
        installBtn.Enabled = false; UseWaitCursor = true;
        try
        {
            string exe = Setup.Install(d, shortcut.Checked);
            UseWaitCursor = false;
            MessageBox.Show(this, "安装完成。\n\n程序位置：" + exe + "\n\n使用前请先在 BetterGI 的脚本仓库订阅需要的脚本（工具里会提示）。", Text, MessageBoxButtons.OK, MessageBoxIcon.Information);
            if (launch.Checked) Process.Start(new ProcessStartInfo(exe) { WorkingDirectory = Path.GetDirectoryName(exe), UseShellExecute = true });
            Close();
        }
        catch (UnauthorizedAccessException)
        {
            UseWaitCursor = false;
            // 装在 Program Files 里需要管理员权限：以管理员身份重新运行自己
            if (MessageBox.Show(this, "写入这个目录需要管理员权限，是否以管理员身份继续？", Text, MessageBoxButtons.OKCancel, MessageBoxIcon.Question) == DialogResult.OK)
            {
                try
                {
                    Process.Start(new ProcessStartInfo(Application.ExecutablePath, "/dir \"" + d + "\"") { Verb = "runas", UseShellExecute = true });
                    Close(); return;
                }
                catch { }
            }
            installBtn.Enabled = true;
        }
        catch (Exception ex)
        {
            UseWaitCursor = false;
            MessageBox.Show(this, "安装失败：\n" + ex.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
            installBtn.Enabled = true;
        }
    }
}

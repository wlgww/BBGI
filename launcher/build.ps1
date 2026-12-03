# 重新编译启动程序：在 PowerShell 里运行本文件
$here = Split-Path $PSScriptRoot -Parent
$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo /codepage:65001 /target:winexe /platform:x64 /optimize+ "/out:$here\BetterGI材料配置.exe" "/win32icon:$PSScriptRoot\app.ico" "/r:C:\Windows\Microsoft.Net\assembly\GAC_MSIL\System.Management.Automation\v4.0_3.0.0.0__31bf3856ad364e35\System.Management.Automation.dll" /r:System.Windows.Forms.dll /r:System.Core.dll "$PSScriptRoot\Launcher.cs"
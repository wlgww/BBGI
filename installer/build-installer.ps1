# 生成安装程序：在 PowerShell 里运行本文件
# 只打包程序文件；你自己的设置、备份、配置组记录、图标缓存、停用的路线都不会进安装包
param([string]$Version = '1.0')
$ErrorActionPreference = 'Stop'
$tool = Split-Path $PSScriptRoot -Parent
$bgi = Split-Path $tool -Parent
$outDir = Join-Path $bgi '材料配置工具-安装包'
$work = Join-Path $env:TEMP ('bgi-tool-setup-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $work, $outDir | Out-Null
try {
    $stage = Join-Path $work 'stage'
    $t = Join-Path $stage '材料配置工具'
    New-Item -ItemType Directory -Force $t, "$t\launcher" | Out-Null
    foreach ($f in 'BetterGI材料配置.exe', '材料配置工具.ps1', 'stats.ps1', '启动材料配置工具.bat') { Copy-Item (Join-Path $tool $f) $t }
    foreach ($d in 'ui', 'lib', 'templates') { Copy-Item (Join-Path $tool $d) $t -Recurse }
    foreach ($f in 'app.ico', 'Launcher.cs', 'build.ps1') { Copy-Item (Join-Path $tool "launcher\$f") "$t\launcher" }
    $js = Join-Path $stage 'JsScript\背包摩拉快照'
    New-Item -ItemType Directory -Force $js | Out-Null
    Copy-Item (Join-Path $tool 'scripts\背包摩拉快照\*') $js

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = Join-Path $work 'payload.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, 'Optimal', $false, [Text.Encoding]::UTF8)

    $out = Join-Path $outDir "BetterGI材料配置-安装程序-v$Version.exe"
    $csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
    & $csc /nologo /codepage:65001 /target:winexe /optimize+ "/out:$out" "/win32icon:$tool\launcher\app.ico" "/resource:$zip,payload.zip" `
        /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Core.dll /r:Microsoft.CSharp.dll /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll `
        "$PSScriptRoot\Setup.cs"
    if ($LASTEXITCODE -ne 0) { throw '编译失败' }
    Get-Item $out | Select-Object FullName, @{ n = 'MB'; e = { [math]::Round($_.Length / 1MB, 2) } }
} finally { Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue }

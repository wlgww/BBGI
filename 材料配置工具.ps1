# BetterGI 材料配置工具：普通桌面窗口（WebView2），界面在 ui 文件夹里
param([string]$SelfTestScript = '', [string]$SelfTestOut = '')
$SelfTest = [bool]$SelfTestScript

$ErrorActionPreference = 'Stop'
$ToolDir = $PSScriptRoot
$BgiRoot = Split-Path $ToolDir -Parent
$User = Join-Path $BgiRoot 'User'
$BgiExe = Join-Path $BgiRoot 'BetterGI.exe'

$P = @{
    ScriptGroup = Join-Path $User 'ScriptGroup'
    SpecSrc     = Join-Path $User 'AutoPathing\地方特产'
    BagDir      = Join-Path $User 'JsScript\背包材料统计'
    SpecDst     = Join-Path $User 'JsScript\背包材料统计\pathing\地方特产'
    HoeDir      = Join-Path $User 'JsScript\AutoHoeingOneDragon'
    Disabled    = Join-Path $ToolDir '停用的特产路线'
    Backup      = Join-Path $ToolDir '备份'
    Templates   = Join-Path $ToolDir 'templates'
    BlockList   = Join-Path $ToolDir '屏蔽路线.txt'
    State       = Join-Path $ToolDir '配置组记录'
    Ui          = Join-Path $ToolDir 'ui'
    HoeSettings = Join-Path $User 'JsScript\AutoHoeingOneDragon\settings'
    Prefs       = Join-Path $ToolDir '工具设置.json'
}
# 自检时把所有写入重定向到临时目录，不改动真实配置
if ($env:BGI_TOOL_SANDBOX) {
    $sb = $env:BGI_TOOL_SANDBOX
    foreach ($k in 'ScriptGroup', 'SpecDst', 'State', 'Backup', 'Disabled') { $P[$k] = Join-Path $sb $k }
    $P.BlockList = Join-Path $sb '屏蔽路线.txt'
    $P.HoeSettings = Join-Path $sb 'HoeSettings'
    $P.Prefs = Join-Path $sb '工具设置.json'
}
$Utf8 = New-Object System.Text.UTF8Encoding $false
$DefaultExclude = '水域，传奇，高危，狭窄地形，蕈兽，环境伤害，水免'
$SpecGroupDefault = '特产采集'

# ================================================================ 通用
function Read-Json([string]$path) { [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) | ConvertFrom-Json }
function Write-Json([string]$path, $obj) { [IO.File]::WriteAllText($path, ($obj | ConvertTo-Json -Depth 30), $Utf8) }
function Split-List([string]$s) { @(($s -split '[,，、\s]+') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
function Join-List($items) { (@($items) -join '，') }
function Fail([string]$msg) { throw [System.InvalidOperationException]::new($msg) }

function Backup-File([string]$path) {
    if (-not (Test-Path $path)) { return }
    New-Item -ItemType Directory -Force $P.Backup | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    Copy-Item $path (Join-Path $P.Backup ("{0}-{1}{2}" -f [IO.Path]::GetFileNameWithoutExtension($path), $stamp, [IO.Path]::GetExtension($path)))
}

function Set-Props($obj, $hash) {
    foreach ($k in $hash.Keys) {
        if ($obj.PSObject.Properties[$k]) { $obj.$k = $hash[$k] }
        else { $obj | Add-Member -NotePropertyName $k -NotePropertyValue $hash[$k] }
    }
}

function Get-DefaultSettings([string]$scriptDir) {
    $s = [ordered]@{}
    $file = Join-Path $scriptDir 'settings.json'
    if (-not (Test-Path $file)) { return $s }
    $raw = [IO.File]::ReadAllText($file, [Text.Encoding]::UTF8)
    $raw = [regex]::Replace($raw, ',(\s*[\]\}])', '$1')
    $items = $raw | ConvertFrom-Json
    foreach ($x in $items) {
        if (-not $x.name) { continue }
        switch ($x.type) {
            'checkbox'       { $s[$x.name] = [bool]$x.default }
            'multi-checkbox' { $s[$x.name] = @(if ($x.default) { $x.default }) }
            default          { $s[$x.name] = if ($null -ne $x.default) { "$($x.default)" } else { '' } }
        }
    }
    return $s
}

function Get-Groups {
    if (-not (Test-Path $P.ScriptGroup)) { return @() }
    @(Get-ChildItem $P.ScriptGroup -Filter *.json | ForEach-Object {
        try {
            $j = Read-Json $_.FullName
            [pscustomobject]@{ Name = [string]$j.name; Index = [int]$j.index; Path = $_.FullName; Json = $j }
        } catch { }
    })
}

function Get-BaseConfig {
    $t = Join-Path $P.Templates 'base-config.json'
    if (-not (Test-Path $t)) { Fail "缺少模板文件：$t" }
    Read-Json $t
}

function Save-GroupProject([string]$groupName, [string]$folderName, [string]$projectName, $settings, [scriptblock]$configureNew, [scriptblock]$configureAlways, [string]$status = 'Enabled') {
    $existing = Get-Groups | Where-Object { $_.Name -eq $groupName } | Select-Object -First 1
    if ($existing) {
        Backup-File $existing.Path
        $g = $existing.Json; $path = $existing.Path
    } else {
        $all = Get-Groups
        $next = if ($all.Count) { ($all | Measure-Object Index -Maximum).Maximum + 1 } else { 1 }
        $g = [pscustomobject]@{ index = $next; name = $groupName; config = (Get-BaseConfig); projects = @() }
        if ($configureNew) { & $configureNew $g }
        $path = Join-Path $P.ScriptGroup "$groupName.json"
    }
    if ($configureAlways) { & $configureAlways $g }
    $proj = @($g.projects) | Where-Object { $_.folderName -eq $folderName } | Select-Object -First 1
    if ($proj) {
        if (-not $proj.jsScriptSettingsObject) { $proj.jsScriptSettingsObject = [pscustomobject]@{} }
        Set-Props $proj.jsScriptSettingsObject $settings
        $proj.status = $status
    } else {
        $proj = [pscustomobject]@{
            name = $projectName; folderName = $folderName; jsScriptSettingsObject = [pscustomobject]$settings
            index = (@($g.projects).Count + 1); type = 'Javascript'; status = $status; schedule = 'Daily'
            runNum = 1; allowJsNotification = $true; allowJsHTTPHash = ''
        }
        $g.projects = @(@($g.projects) + $proj)
    }
    Write-Json $path $g
    return $path
}

function Get-ProjectSettings([string]$groupName, [string]$folderName) {
    $grp = Get-Groups | Where-Object { $_.Name -eq $groupName } | Select-Object -First 1
    if (-not $grp) { return $null }
    $proj = @($grp.Json.projects) | Where-Object { $_.folderName -eq $folderName } | Select-Object -First 1
    return @{ Group = $grp; Settings = $(if ($proj) { $proj.jsScriptSettingsObject } else { $null }) }
}

function Test-GroupName([string]$name) {
    if (-not $name) { Fail '请填写配置组名称。' }
    if ($name -match '[\\/:*?"<>|]') { Fail '配置组名称不能包含 \ / : * ? " < > |' }
}

# ================================================================ BetterGI 进程
function Get-BgiProcs {
    if ($env:BGI_TOOL_SANDBOX) { return @() }   # 自检时绝不触碰真实的 BetterGI 进程
    @(Get-Process BetterGI -ErrorAction SilentlyContinue)
}

function Close-Bgi([bool]$force) {
    $procs = Get-BgiProcs
    if (-not $procs.Count) { return @{ closed = $true; message = 'BetterGI 没有在运行。' } }
    $ids = @($procs | ForEach-Object { $_.Id })
    if ($force) {
        try { $procs | Stop-Process -Force -ErrorAction Stop }   # 结束进程不会让 BetterGI 用旧配置覆盖文件
        catch {
            # 以管理员身份运行的 BetterGI 需要提权才能结束
            $cmd = "Stop-Process -Id $($ids -join ',') -Force"
            try { Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -ArgumentList '-NoProfile', '-Command', $cmd }
            catch { return @{ closed = $false; message = '你取消了管理员确认，BetterGI 没有被关闭。' } }
        }
    } else {
        foreach ($proc in $procs) { try { [void]$proc.CloseMainWindow() } catch { } }
        if (-not (Wait-BgiExit $ids 4)) {
            # 普通权限无法向管理员窗口发送关闭消息，用管理员身份再发一次
            $cmd = "foreach(`$p in (Get-Process -Id $($ids -join ',') -ErrorAction SilentlyContinue)){ [void]`$p.CloseMainWindow() }"
            try { Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -ArgumentList '-NoProfile', '-Command', $cmd }
            catch { return @{ closed = $false; message = '你取消了管理员确认，BetterGI 没有被关闭。' } }
        }
    }
    if (Wait-BgiExit $ids 20) { return @{ closed = $true; message = 'BetterGI 已关闭。' } }
    return @{ closed = $false; message = 'BetterGI 没有响应关闭请求（可能最小化到了托盘，或正在执行任务）。可以手动退出它，或选择强制结束。' }
}

function Wait-BgiExit($ids, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        if (-not (Get-Process -Id $ids -ErrorAction SilentlyContinue)) { return $true }
        for ($i = 0; $i -lt 6; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 50 }
    }
    return -not (Get-Process -Id $ids -ErrorAction SilentlyContinue)
}

function Assert-BgiClosed {
    if ((Get-BgiProcs).Count) { throw [System.Management.Automation.RuntimeException]::new('BGI_RUNNING') }
}

# ================================================================ 一键运行
# BetterGI 自带启动参数：startOneDragon "一条龙配置名"、--startGroups "配置组1" "配置组2"
# 只在 BetterGI 启动时生效，已经运行的 BetterGI 不会接收参数，所以要先关掉它
function Get-RunTargets {
    $od = Join-Path $User 'OneDragon'
    [ordered]@{
        oneDragon  = @(if (Test-Path $od) { Get-ChildItem $od -Filter *.json | Sort-Object Name | ForEach-Object { $_.BaseName } })
        groups     = @(if (Test-Path $P.ScriptGroup) { Get-ChildItem $P.ScriptGroup -Filter *.json | Sort-Object Name | ForEach-Object { $_.BaseName } })
        bgiRunning = ((Get-BgiProcs).Count -gt 0)
    }
}

function Get-RunPlan($body) {
    $t = Get-RunTargets
    $names = @(@($body.names) | ForEach-Object { [string]$_ } | Where-Object { $_ })
    if ($body.kind -eq 'oneDragon') {
        if ($names.Count -ne 1) { Fail '请选择一个一条龙配置。' }
        if ($t.oneDragon -notcontains $names[0]) { Fail "找不到一条龙配置「$($names[0])」。" }
        return @{ Args = 'startOneDragon "' + $names[0] + '"'; Label = "一条龙-$($names[0])" }
    }
    if ($body.kind -eq 'groups') {
        if (-not $names.Count) { Fail '请至少选择一个配置组。' }
        foreach ($n in $names) { if ($t.groups -notcontains $n) { Fail "找不到配置组「$n」。" } }
        return @{ Args = '--startGroups ' + (($names | ForEach-Object { '"' + $_ + '"' }) -join ' '); Label = ($names -join '+') }
    }
    Fail '未知的运行类型。'
}

function Start-BgiTask($body) {
    $plan = Get-RunPlan $body
    Assert-BgiClosed
    if (-not $env:BGI_TOOL_SANDBOX) { Start-Process $BgiExe -WorkingDirectory $BgiRoot -ArgumentList $plan.Args }
    [ordered]@{ ok = $true; args = $plan.Args }
}

# 桌面快捷方式：双击就启动 BetterGI 并开始任务，不用打开本工具
function New-RunShortcut($body) {
    $plan = Get-RunPlan $body
    $dir = if ($env:BGI_TOOL_SANDBOX) { $env:BGI_TOOL_SANDBOX } else { [Environment]::GetFolderPath('Desktop') }
    $file = 'BetterGI ' + ($plan.Label -replace '[\\/:*?"<>|]', '_')
    if ($file.Length -gt 80) { $file = $file.Substring(0, 80) }
    $lnk = Join-Path $dir "$file.lnk"
    $sh = New-Object -ComObject WScript.Shell
    $s = $sh.CreateShortcut($lnk)
    $s.TargetPath = $BgiExe; $s.Arguments = $plan.Args; $s.WorkingDirectory = $BgiRoot
    $s.IconLocation = "$BgiExe,0"; $s.Description = "BetterGI：$($plan.Label)"
    $s.Save()
    [ordered]@{ ok = $true; file = "$file.lnk"; args = $plan.Args }
}

# ================================================================ 材料图标
# 完整图标按需从公开资料站 gi.yatta.moe（Project Amber）下载，缓存在工具的 icons 文件夹；
# 下好之前先用「背包材料统计」自带的背包格子截图顶替。下载在后台进行，不会卡住界面。
$IconDir = Join-Path $ToolDir 'icons'
$IconIndexFile = Join-Path $IconDir '_materials.json'
New-Item -ItemType Directory -Force $IconDir | Out-Null
$IconApi = 'https://gi.yatta.moe/api/v2/chs/material'
$IconUrlBase = 'https://gi.yatta.moe/assets/UI/'
$IconHosts = [ordered]@{
    'icons.local'     = $IconDir
    'bag-icons.local' = (Join-Path $User 'JsScript\背包材料统计\assets\images')
}
$script:IconMap = $null          # 材料名 -> 图标文件名（如 UI_ItemIcon_101249）
$script:IconIndexTask = $null
$script:IconWanted = @{}         # 等材料列表下好后再下载的名字
$script:IconJobs = New-Object System.Collections.ArrayList
$script:IconFailed = @{}
$script:IconReady = @{}          # 本次新下好的：材料名 -> 地址
$script:Fallback = $null
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

function New-IconClient {
    $wc = New-Object System.Net.WebClient
    $wc.Headers['User-Agent'] = 'BetterGI-material-tool'
    $wc.Encoding = [Text.Encoding]::UTF8
    $wc
}

function Get-FallbackIndex {
    if ($null -ne $script:Fallback) { return $script:Fallback }
    $idx = @{}
    $root = $IconHosts['bag-icons.local']
    if (Test-Path $root) {
        foreach ($img in Get-ChildItem $root -Recurse -File -Filter *.png) {
            if (-not $idx.ContainsKey($img.BaseName)) { $idx[$img.BaseName] = 'https://bag-icons.local/' + ($img.FullName.Substring($root.Length + 1) -replace '\\', '/') }
        }
    }
    $script:Fallback = $idx
    $idx
}

function Import-IconMap([string]$json) {
    $map = @{}
    $j = $json | ConvertFrom-Json
    foreach ($prop in $j.data.items.PSObject.Properties) {
        $it = $prop.Value
        if ($it.name -and $it.icon -and -not $map.ContainsKey([string]$it.name)) { $map[[string]$it.name] = [string]$it.icon }
    }
    $map
}

function Initialize-IconMap {
    if ($null -ne $script:IconMap -or $null -ne $script:IconIndexTask) { return }
    New-Item -ItemType Directory -Force $IconDir | Out-Null
    $fresh = (Test-Path $IconIndexFile) -and ((Get-Item $IconIndexFile).LastWriteTime -gt (Get-Date).AddDays(-14))
    if (Test-Path $IconIndexFile) {
        try { $script:IconMap = Import-IconMap ([IO.File]::ReadAllText($IconIndexFile, [Text.Encoding]::UTF8)) } catch { $script:IconMap = $null }
    }
    if (-not $fresh -or $null -eq $script:IconMap) {
        try { $script:IconIndexTask = (New-IconClient).DownloadStringTaskAsync($IconApi) } catch { }
    }
}

function Start-IconDownload([string]$name) {
    if ($null -eq $script:IconMap -or -not $script:IconMap.ContainsKey($name) -or $script:IconFailed[$name]) { return }
    $icon = $script:IconMap[$name]
    $final = Join-Path $IconDir "$icon.png"
    if (Test-Path $final) { return }
    if ($script:IconJobs | Where-Object { $_.Icon -eq $icon }) { return }
    $part = "$final.part"
    try {
        $task = (New-IconClient).DownloadFileTaskAsync([Uri]($IconUrlBase + "$icon.png"), $part)
        [void]$script:IconJobs.Add([pscustomobject]@{ Name = $name; Icon = $icon; Part = $part; Final = $final; Task = $task })
    } catch { $script:IconFailed[$name] = $true }
}

# 处理已完成的后台下载，返回还在进行中的数量
function Update-IconJobs {
    $t = $script:IconIndexTask
    if ($t -and $t.IsCompleted) {
        $script:IconIndexTask = $null
        if ($t.Status -eq 'RanToCompletion' -and $t.Result) {
            try {
                $map = Import-IconMap $t.Result
                if ($map.Count -gt 100) { [IO.File]::WriteAllText($IconIndexFile, $t.Result, $Utf8); $script:IconMap = $map }
            } catch { }
        }
        if ($null -eq $script:IconMap) { $script:IconMap = @{} }
        foreach ($n in @($script:IconWanted.Keys)) { Start-IconDownload $n }
        $script:IconWanted.Clear()
    }
    foreach ($job in @($script:IconJobs)) {
        if (-not $job.Task.IsCompleted) { continue }
        [void]$script:IconJobs.Remove($job)
        if ($job.Task.Status -eq 'RanToCompletion' -and (Test-Path $job.Part) -and (Get-Item $job.Part).Length -gt 500) {
            Move-Item $job.Part $job.Final -Force
            foreach ($n in @($script:IconMap.Keys | Where-Object { $script:IconMap[$_] -eq $job.Icon })) { $script:IconReady[$n] = "https://icons.local/$($job.Icon).png" }
        } else {
            Remove-Item $job.Part -Force -ErrorAction SilentlyContinue
            $script:IconFailed[$job.Name] = $true
        }
    }
    return $script:IconJobs.Count + [int]($null -ne $script:IconIndexTask)
}

# 返回 { name, full, fallback }：full 是已缓存的完整图标，没有就触发后台下载
function Get-Icon([string[]]$names) {
    Initialize-IconMap
    $fb = Get-FallbackIndex
    $res = [ordered]@{ name = ''; full = ''; fallback = '' }
    foreach ($n in $names) {
        if (-not $n) { continue }
        if ($script:IconMap -and $script:IconMap.ContainsKey($n)) {
            $res.name = $n
            $file = Join-Path $IconDir "$($script:IconMap[$n]).png"
            if (Test-Path $file) { $res.full = "https://icons.local/$($script:IconMap[$n]).png" } else { Start-IconDownload $n }
            if ($fb.ContainsKey($n)) { $res.fallback = $fb[$n] }
            return $res
        }
        if (-not $res.name) { $res.name = $n; if ($fb.ContainsKey($n)) { $res.fallback = $fb[$n] } }
        if ($null -eq $script:IconMap) { $script:IconWanted[$n] = $true; return $res }
    }
    return $res
}

function Get-IconStatus {
    $pending = Update-IconJobs
    $ready = [ordered]@{}
    foreach ($k in @($script:IconReady.Keys)) { $ready[$k] = $script:IconReady[$k] }
    $script:IconReady.Clear()
    # 材料列表刚下好时，之前登记的名字也要告诉界面去重新取
    [ordered]@{ pending = $pending; ready = $ready; mapReady = ($null -ne $script:IconMap) }
}
# ================================================================ 脚本仓库（订阅特产路线）
# 读取 BetterGI 本地的仓库索引；订阅动作交给 BetterGI 自己的订阅链接完成（BetterGI 会弹窗确认）
$RepoIndexFile = Join-Path $BgiRoot 'Repos\bettergi-scripts-list\repo_updated.json'
$SubsFile = Join-Path $User 'Subscriptions\bettergi-scripts-list.json'
$script:RepoCache = $null; $script:RepoStamp = $null

function Get-RepoIndex {
    if (-not (Test-Path $RepoIndexFile)) { Fail '还没有 BetterGI 脚本仓库的索引。请先打开 BetterGI，在「脚本仓库」里更新一次仓库。' }
    $stamp = (Get-Item $RepoIndexFile).LastWriteTimeUtc
    if ($null -eq $script:RepoCache -or $script:RepoStamp -ne $stamp) {
        $script:RepoCache = [IO.File]::ReadAllText($RepoIndexFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $script:RepoStamp = $stamp
    }
    $script:RepoCache
}

function Get-RepoFileCount($node) {
    if ($node.type -eq 'file') { return 1 }
    $n = 0; foreach ($c in @($node.children)) { $n += Get-RepoFileCount $c }; $n
}

function Get-Subscriptions {
    if (-not (Test-Path $SubsFile)) { return @() }
    $all = [IO.File]::ReadAllText($SubsFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
    @($all | ForEach-Object { [string]$_ })
}

function Get-RepoSpecialties {
    $idx = Get-RepoIndex
    $pathing = @($idx.indexes) | Where-Object { $_.name -eq 'pathing' } | Select-Object -First 1
    $root = @($pathing.children) | Where-Object { $_.name -eq '地方特产' } | Select-Object -First 1
    if (-not $root) { Fail '仓库索引里没有找到「地方特产」。' }
    $subs = Get-Subscriptions
    $isSub = { param($p) [bool]($subs | Where-Object { $p -eq $_ -or $p.StartsWith("$_/") }) }
    $total = 0
    $countries = @(foreach ($c in @($root.children) | Where-Object { $_.type -eq 'directory' }) {
        $items = @(foreach ($m in @($c.children) | Where-Object { $_.type -eq 'directory' }) {
            $path = "pathing/地方特产/$($c.name)/$($m.name)"
            $count = Get-RepoFileCount $m; $total += $count
            $localDir = Join-Path $P.SpecSrc "$($c.name)\$($m.name)"
            $local = if (Test-Path $localDir) { @(Get-ChildItem $localDir -Recurse -Filter *.json).Count } else { 0 }
            [ordered]@{ name = [string]$m.name; path = $path; routes = $count; local = $local; subscribed = (& $isSub $path); icon = (Get-Icon @([string]$m.name)) }
        })
        [ordered]@{ name = [string]$c.name; items = $items }
    })
    [ordered]@{
        repoTime = [string]$idx.time; total = $total
        allSubscribed = (& $isSub 'pathing/地方特产')
        countries = $countries
    }
}

# 怪物材料页：锄地一条龙的本地版本与仓库版本
function Get-RepoHoe {
    $idx = Get-RepoIndex
    $js = @($idx.indexes) | Where-Object { $_.name -eq 'js' } | Select-Object -First 1
    $node = @($js.children) | Where-Object { $_.name -eq 'AutoHoeingOneDragon' } | Select-Object -First 1
    $local = ''; $routes = 0
    $man = Join-Path $P.HoeDir 'manifest.json'
    if (Test-Path $man) { try { $local = [string](Read-Json $man).version } catch { } }
    if (Test-Path (Join-Path $P.HoeDir 'pathing')) { $routes = @(Get-ChildItem (Join-Path $P.HoeDir 'pathing') -Recurse -Filter *.json).Count }
    $subs = Get-Subscriptions
    [ordered]@{
        installed = (Test-Path $man); localVersion = $local; routes = $routes
        repoVersion = [string]$node.version; repoUpdated = [string]$node.lastUpdated; repoTime = [string]$idx.time
        subscribed = [bool]($subs -contains 'js/AutoHoeingOneDragon')
        newer = [bool]($node.version -and $local -and (Compare-Version ([string]$node.version) $local) -gt 0)
        monsters = @(Get-Monsters).Count
    }
}
function Compare-Version([string]$a, [string]$b) {
    $x = @($a -split '[^\d]+' | Where-Object { $_ } | ForEach-Object { [int]$_ })
    $y = @($b -split '[^\d]+' | Where-Object { $_ } | ForEach-Object { [int]$_ })
    for ($i = 0; $i -lt [Math]::Max($x.Count, $y.Count); $i++) {
        $p1 = if ($i -lt $x.Count) { $x[$i] } else { 0 }; $p2 = if ($i -lt $y.Count) { $y[$i] } else { 0 }
        if ($p1 -ne $p2) { return [Math]::Sign($p1 - $p2) }
    }
    0
}
# 生成 BetterGI 的订阅链接并交给它处理：btoa(encodeURIComponent(JSON.stringify(paths)))
function Invoke-RepoSubscribe($paths) {
    $list = @(@($paths) | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^pathing/' -or $_ -eq 'js/AutoHoeingOneDragon' })
    if (-not $list.Count) { Fail '没有要订阅的路线。' }
    $json = ConvertTo-Json @($list) -Compress
    if ($list.Count -eq 1) { $json = '["' + ($list[0] -replace '\\', '\\' -replace '"', '\"') + '"]' }
    $enc = [Uri]::EscapeDataString($json)
    $b64 = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($enc))
    $link = "bettergi://script?import=$b64"
    $running = (Get-BgiProcs).Count -gt 0
    $activated = $false
    if (-not $env:BGI_TOOL_SANDBOX) {   # 自检时只生成链接，不动剪贴板和 BetterGI
        # BetterGI 运行时通过监听剪贴板接收订阅链接，窗口切到前台时弹出「脚本订阅」确认窗口
        [System.Windows.Forms.Clipboard]::SetText($link)
        if ($running) {
            try { $activated = [BgiToolWin]::Activate([int[]]@((Get-BgiProcs) | ForEach-Object { $_.Id })) } catch { }
        } else {
            Start-Process $BgiExe -WorkingDirectory $BgiRoot
        }
    }
    [ordered]@{ ok = $true; count = $list.Count; bgiRunning = $running; activated = $activated; link = $link }
}
# ================================================================ 特产
function Get-BlockList {
    if (-not (Test-Path $P.BlockList)) { return @() }
    @([IO.File]::ReadAllLines($P.BlockList, [Text.Encoding]::UTF8) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
}

function Get-SpecialtyFolders([string]$root) {
    $map = @{}
    if (-not (Test-Path $root)) { return $map }
    foreach ($country in Get-ChildItem $root -Directory) {
        foreach ($mat in Get-ChildItem $country.FullName -Directory) {
            $n = @(Get-ChildItem $mat.FullName -Recurse -Filter *.json).Count
            $map["$($country.Name)\$($mat.Name)"] = [pscustomobject]@{ Country = $country.Name; Name = $mat.Name; Count = $n; Path = $mat.FullName }
        }
    }
    return $map
}

function Get-SpecState([string]$groupName) {
    if (-not $groupName) { $groupName = $SpecGroupDefault }
    $installed = Test-Path $P.BagDir
    $src = Get-SpecialtyFolders $P.SpecSrc
    $dst = Get-SpecialtyFolders $P.SpecDst
    $info = Get-ProjectSettings $groupName '背包材料统计'
    $target = 168; $notify = $true; $fast = $true; $party = ''; $walker = ''; $pri = @(); $exists = $false
    if ($info) {
        $exists = $true
        $party = [string]$info.Group.Json.config.pathingConfig.partyName
        $walker = [string]$info.Group.Json.config.pathingConfig.mainAvatarIndex
        if ($info.Settings) {
            $tc = 0; if ([int]::TryParse([string]$info.Settings.TargetCount, [ref]$tc) -and $tc -ge 1) { $target = $tc }
            $notify = [bool]$info.Settings.notify
            $fast = ($info.Settings.noRecord -eq $true) -or ([string]$info.Settings.noRecord -eq 'True')
            $pri = Split-List ([string]$info.Settings.TargetresourceName)
        }
    }
    $items = @(@($src.Keys) + @($dst.Keys) | Sort-Object -Unique | ForEach-Object {
        $parts = $_ -split '\\', 2
        [ordered]@{
            key = $_; country = $parts[0]; name = $parts[1]; icon = (Get-Icon @($parts[1]))
            subscribed = [int]$(if ($src[$_]) { $src[$_].Count } else { 0 })
            enabled = [int]$(if ($dst[$_]) { $dst[$_].Count } else { 0 })
        }
    })
    $groups = @(Get-Groups | Where-Object { @($_.Json.projects) | Where-Object { $_.folderName -eq '背包材料统计' } } | Sort-Object Index | ForEach-Object { $_.Name })
    [ordered]@{
        installed = $installed; group = $groupName; groupExists = $exists; groups = $groups
        target = $target; notify = $notify; fast = $fast; party = $party; walker = $walker; priority = @($pri)
        items = $items; blockList = @(Get-BlockList)
    }
}

# 背包材料统计的一个问题：背包里完全没有要找的材料时，「到底了」的检测永远不触发，会一直往下滑满 22 页。
# 脚本更新后修正会被覆盖，所以每次保存特产配置时检查一次，需要就重新补上。
function Repair-BagScript {
    $f = Join-Path $P.BagDir 'lib\backStats.js'
    if (-not (Test-Path $f)) { return $false }
    $t = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8)
    $fixes = @(
        @('} else if (scroll > 2 && !isEighthColumnScan) {', '} else if (scroll > 2) { /* 材料配置工具修正：避免背包里没有该材料时滑满22页 */'),
        # 小窗口加屏幕缩放时，相对移动鼠标会被放大、拖出游戏窗口，背包一次滚过好几行：改用窗口内的绝对坐标拖动
        @('moveMouseBy(0, move); // 垂直拖动', 'if (r === 0 && s === 0) mouseDrag._y = holdMouseY; mouseDrag._y += move; moveMouseTo(holdMouseX, Math.round(mouseDrag._y)); // 材料配置工具修正：用绝对坐标拖动，避免屏幕缩放/小窗口时相对移动被放大、拖出窗口'),
        # 每页的检查范围扩大到整屏可见的完整行
        @('    const columnHeight = 710;', '    const columnHeight = 830; // 材料配置工具修正：原710只覆盖屏幕上约4行，游戏每次翻约一整屏，底部一行会被漏掉'),
        # 「翻不动了」的判断阈值太低，相似的格子会被误判为到底而提前结束
        @('matchRo.threshold = 0.85; // 高阈值，确保区域变化足够明显', 'matchRo.threshold = 0.97; // 材料配置工具修正：0.85 会把相似的格子误判为没翻动而提前结束')
    )
    $changed = $false
    foreach ($fx in $fixes) { if ($t.Contains($fx[0])) { $t = $t.Replace($fx[0], $fx[1]); $changed = $true } }
    if (-not $changed) { return $false }
    [IO.File]::WriteAllText($f, $t, (New-Object Text.UTF8Encoding($false)))
    return $true
}

# 锄地一条龙本身只有「不运行时段」，没有「最长运行多久」：给它加上
# 配置组里第一个锄地项目（timerReset）记下开始时间，后面各地区的项目读同一个开始时间，到时间后不再开始新路线
function Repair-HoeScript {
    $f = Join-Path $P.HoeDir 'main.js'
    if (-not (Test-Path $f)) { return $false }
    $t = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8)
    if ($t.Contains('材料配置工具：最长运行时间')) { return $false }
    $a1 = '    const groupStartTime = new Date();'
    $a2 = '            if (await isTimeRestricted(settings.timeRule, Math.ceil(pathing.t / 40))) {'
    if (-not ($t.Contains($a1) -and $t.Contains($a2))) { return $false }
    $init = '    /* 材料配置工具：最长运行时间 */ let mtDeadline = 0; { const mm = Number(settings.maxMinutes) || 0; if (mm > 0) { const tf = "settings/_计时_" + accountName + ".txt"; let st = Date.now(); try { if (settings.timerReset) { file.writeText(tf, String(st), false); } else { const v = Number(await file.readText(tf)); if (v > 0 && st - v < 12 * 3600 * 1000) st = v; } } catch (e) { } mtDeadline = st + mm * 60000; log.info("最长运行 " + mm + " 分钟，" + new Date(mtDeadline).toLocaleTimeString() + " 后不再开始新路线"); } }'
    $check = '            if (mtDeadline && Date.now() >= mtDeadline) { log.warn("已到设定的最长运行时间，结束锄地"); break; } /* 材料配置工具：最长运行时间 */'
    $t = $t.Replace($a1, "$init`r`n$a1").Replace($a2, "$check`r`n$a2")
    [IO.File]::WriteAllText($f, $t, (New-Object Text.UTF8Encoding($false)))
    return $true
}

function Save-Spec($b) {
    if (-not (Test-Path $P.BagDir)) { Fail '还没有安装「背包材料统计」脚本，请先在 BetterGI 脚本仓库订阅它。' }
    $name = ([string]$b.group).Trim(); Test-GroupName $name
    $target = [int]$b.target; if ($target -lt 1 -or $target -gt 9999) { Fail '目标数量需要在 1 到 9999 之间。' }
    Assert-BgiClosed

    # 屏蔽路线
    if ($null -ne $b.blockList) {
        $lines = @('# 每行一个路线文件名，启用特产时跳过这些文件') + @(@($b.blockList) | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
        [IO.File]::WriteAllLines($P.BlockList, $lines, $Utf8)
    }
    $block = Get-BlockList
    $src = Get-SpecialtyFolders $P.SpecSrc
    $dst = Get-SpecialtyFolders $P.SpecDst
    $want = @{}; foreach ($k in @($b.enabled)) { $want[[string]$k] = $true }
    $added = @(); $removed = @()
    foreach ($k in @(@($src.Keys) + @($dst.Keys) | Sort-Object -Unique)) {
        if ($want[$k] -and $src[$k]) {
            $target = Join-Path $P.SpecDst $k
            $rc = @($src[$k].Path, $target, '*.json', '/E', '/R:1', '/W:1', '/NP', '/NJH', '/NJS', '/NFL', '/NDL')
            if ($block.Count) { $rc += '/XF'; $rc += $block }
            & robocopy @rc | Out-Null
            foreach ($bl in $block) { Get-ChildItem $target -Recurse -Filter $bl -ErrorAction SilentlyContinue | Remove-Item -Force }
            if (-not $dst[$k]) { $added += ($k -split '\\', 2)[1] }
        } elseif (-not $want[$k] -and $dst[$k]) {
            $to = Join-Path $P.Disabled $k
            if (Test-Path $to) { $to = "$to-$(Get-Date -Format 'yyyyMMddHHmmss')" }
            New-Item -ItemType Directory -Force (Split-Path $to -Parent) | Out-Null
            Move-Item $dst[$k].Path $to
            $removed += ($k -split '\\', 2)[1]
        }
    }
    if (Test-Path $P.SpecDst) { Get-ChildItem $P.SpecDst -Directory | Where-Object { -not (Get-ChildItem $_.FullName -Recurse -File) } | Remove-Item -Recurse -Force }

    if (-not $env:BGI_TOOL_SANDBOX) { try { [void](Repair-BagScript) } catch { } }
    $settings = [ordered]@{}
    $info = Get-ProjectSettings $name '背包材料统计'
    if (-not ($info -and $info.Settings)) { $settings = Get-DefaultSettings $P.BagDir }
    $pri = @(@($b.priority) | ForEach-Object { [string]$_ } | Where-Object { $_ })
    $settings['TargetCount'] = [string]([int]$b.target)
    $settings['TargetresourceName'] = Join-List $pri
    $settings['notify'] = [bool]$b.notify
    # 跳过每条路线前后的背包扫描（脚本的「取消扫描」）
    $settings['noRecord'] = [bool]$b.fast
    $settings['debugLog'] = $false   # 排查时临时打开过，保存时恢复关闭
    # 「Pathing」必须是数组。写成字符串时脚本认不出「仅 pathing 材料」模式，不会把路线里的特产加入统计，没有星标时一条路线都不跑
    $settings['Pathing'] = [object[]]@(([char]::ConvertFromUtf32(0x1F4C1)) + 'pathing材料')
    $party = ([string]$b.party).Trim()
    $walker = ([string]$b.walker).Trim(); if ($walker -notmatch '^[1-4]?$') { Fail '跑图角色位置只能是 1 到 4。' }
    [void](Save-GroupProject $name '背包材料统计' '背包统计采集系统' $settings {
        param($g) $g.config.pathingConfig.autoPickEnabled = $false
    } {
        param($g) $g.config.pathingConfig.partyName = $party
        # 行走位角色：采集时脚本会切到纳西妲、芙宁娜等角色，赶路时 BetterGI 会切回这个位置的角色
        if ($null -ne $b.walker) { $g.config.pathingConfig.mainAvatarIndex = $walker }
    } $(if (@($want.Keys | Where-Object { $_ }).Count) { 'Enabled' } else { 'Disabled' }))
    [ordered]@{ ok = $true; group = $name; added = $added; removed = $removed; priority = $pri; target = [int]$b.target }
}

# ================================================================ 怪物
$script:Monsters = $null; $script:Routes = $null; $script:Families = $null

function Get-Monsters {
    if ($null -eq $script:Monsters) {
        $all = Read-Json (Join-Path $P.HoeDir 'assets\monsterInfo.json')
        $script:Monsters = @($all | Where-Object { $_.name -and @($_.item).Count -gt 0 })
    }
    $script:Monsters
}

function Get-Families {
    if ($null -eq $script:Families) {
        $h = [ordered]@{}
        foreach ($m in Get-Monsters | Sort-Object name) {
            $key = (@($m.item) -join ' / ')
            if (-not $h.Contains($key)) { $h[$key] = New-Object System.Collections.ArrayList }
            [void]$h[$key].Add($m)
        }
        $script:Families = $h
    }
    $script:Families
}

function Get-Routes {
    if ($null -ne $script:Routes) { return $script:Routes }
    $byName = @{}; foreach ($m in Get-Monsters) { $byName[$m.name] = $m }
    $list = New-Object System.Collections.ArrayList
    $root = Join-Path $P.HoeDir 'pathing'
    foreach ($f in Get-ChildItem $root -Recurse -Filter *.json) {
        try { $j = Read-Json $f.FullName } catch { continue }
        $desc = [string]$j.info.description
        $mons = [ordered]@{}
        foreach ($mm in [regex]::Matches($desc, '(\d+)只([^、。，,\s]+)')) { $mons[$mm.Groups[2].Value] = [int]$mm.Groups[1].Value }
        $tags = New-Object System.Collections.ArrayList
        foreach ($t in @($j.info.tags)) { if ($t) { [void]$tags.Add([string]$t) } }
        foreach ($mn in $mons.Keys) { if ($byName[$mn]) { foreach ($t in @($byName[$mn].tags)) { if ($t) { [void]$tags.Add([string]$t) } } } }
        $sec = 0; if ($desc -match '预计用时(\d+)秒') { $sec = [int]$Matches[1] }
        [void]$list.Add([pscustomobject]@{
            Name = [IO.Path]::GetFileNameWithoutExtension($f.Name); FullPath = $f.FullName.Substring($root.Length + 1)
            Text = $f.FullName + ' ' + $desc; Monsters = @($mons.Keys); Counts = $mons; Tags = @($tags); Seconds = $sec
        })
    }
    $script:Routes = $list
    $list
}

function Find-Routes($targets, $excludes) {
    @(Get-Routes | Where-Object {
        $r = $_; $hit = $false
        foreach ($t in $targets) { if ($r.Text.Contains($t)) { $hit = $true; break } }
        if (-not $hit) { return $false }
        foreach ($e in $excludes) {
            if ($r.FullPath.Contains($e)) { return $false }
            foreach ($t in $r.Tags) { if ($t.Contains($e)) { return $false } }
            foreach ($m in $r.Monsters) { if ($m.Contains($e)) { return $false } }
        }
        return $true
    })
}

# 根据界面选择计算 目标 / 排除 / 冲突
function Get-Selection($b) {
    $fam = Get-Families
    $unchecked = @{}; foreach ($n in @($b.unchecked)) { if ($n) { $unchecked[[string]$n] = $true } }
    $names = New-Object System.Collections.Generic.SortedSet[string]
    foreach ($k in @($b.materials)) { if ($k -and $fam.Contains([string]$k)) { foreach ($m in $fam[[string]$k]) { [void]$names.Add($m.name) } } }
    $on = @($names | Where-Object { -not $unchecked[$_] })
    $off = @($names | Where-Object { $unchecked[$_] })
    $targets = @($on | Where-Object { $n = $_; -not ($on | Where-Object { $_ -ne $n -and $n.Contains($_) }) })
    $excl = Split-List ([string]$b.exclude)
    $conflicts = @()
    if ([bool]$b.excludeUnchecked) {
        foreach ($o in $off) {
            if ($targets | Where-Object { $o.Contains($_) -or $_.Contains($o) }) { $conflicts += $o } else { $excl += $o }
        }
    }
    @{ Targets = $targets; Excludes = @($excl | Select-Object -Unique); Conflicts = $conflicts }
}

function Get-HoeMeta {
    $installed = Test-Path $P.HoeDir
    $families = @()
    if ($installed) {
        $fam = Get-Families
        $families = @(foreach ($k in $fam.Keys) {
            [ordered]@{
                key = $k; items = @($k -split ' / '); icon = (Get-Icon @($k -split ' / '))
                monsters = @($fam[$k] | ForEach-Object { [ordered]@{ name = $_.name; type = $_.type } })
            }
        })
    }
    $groups = @(Get-Groups | Where-Object { @($_.Json.projects) | Where-Object { $_.folderName -eq 'AutoHoeingOneDragon' } } | Sort-Object Index | ForEach-Object { $_.Name })
    [ordered]@{ installed = $installed; families = $families; groups = $groups; defaultExclude = $DefaultExclude }
}

function Get-HoeGroup([string]$name) {
    $res = [ordered]@{ group = $name; exists = $false; disabled = $false; bagScan = $true; party = ''; materials = @(); unchecked = @(); exclude = $DefaultExclude; excludeUnchecked = $true; fromTool = $false; inheritedFrom = '' }
    $info = Get-ProjectSettings $name 'AutoHoeingOneDragon'
    if (-not ($info -and $info.Settings)) {
        # 固定的配置组还没建：沿用上次在本工具里保存过的选择
        if (Test-Path $P.State) {
            $last = Get-ChildItem $P.State -Filter *.json | Where-Object { $_.BaseName -ne $name } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($last) {
                try {
                    $st = Read-Json $last.FullName
                    $fam = Get-Families
                    $res.materials = @(@($st.materials) | Where-Object { $_ -and $fam.Contains([string]$_) })
                    $res.unchecked = @(@($st.unchecked) | Where-Object { $_ })
                    $res.exclude = [string]$st.exclude
                    $res.excludeUnchecked = [bool]$st.excludeUnchecked
                    $res.inheritedFrom = $last.BaseName
                    $prev = Get-ProjectSettings $last.BaseName 'AutoHoeingOneDragon'
                    if ($prev -and $prev.Settings -and $prev.Settings.partyName) { $res.party = [string]$prev.Settings.partyName }
                } catch { }
            }
        }
        return $res
    }
    $res.exists = $true
    $res.bagScan = Get-BagScanPref $name
    $res.disabled = [bool](@($info.Group.Json.projects) | Where-Object { $_.folderName -eq 'AutoHoeingOneDragon' -and $_.status -eq 'Disabled' })
    $s = $info.Settings
    if ($s.partyName) { $res.party = [string]$s.partyName }
    $stateFile = Join-Path $P.State "$name.json"
    $fam = Get-Families
    if (Test-Path $stateFile) {
        $st = Read-Json $stateFile
        $res.materials = @(@($st.materials) | Where-Object { $_ -and $fam.Contains([string]$_) })
        $res.unchecked = @(@($st.unchecked) | Where-Object { $_ })
        $res.exclude = [string]$st.exclude
        $res.excludeUnchecked = [bool]$st.excludeUnchecked
        $res.fromTool = $true
        return $res
    }
    # 不是本工具保存的配置组：按现有设置原样读取
    $targets = if ($s.operationMode -eq '启用仅指定怪物模式') { Split-List ([string]$s.targetMonsters) } else { Split-List ([string]$s.tagsForGroup2) }
    $excl = [string]$s.excludeTags
    $acc = if ($s.accountName) { [string]$s.accountName } else { '默认账户' }
    $cfgFile = Join-Path $P.HoeSettings "$acc.json"
    if ($s.operationMode -ne '启用仅指定怪物模式' -and (Test-Path $cfgFile)) {
        try { $c = Read-Json $cfgFile; if ($c.tagsForGroup2) { $targets = Split-List ([string]$c.tagsForGroup2) }; $excl = [string]$c.excludeTags } catch { }
    }
    $mats = @(); $unc = @()
    foreach ($k in $fam.Keys) {
        if ($fam[$k] | Where-Object { $n = $_.name; $targets | Where-Object { $n.Contains($_) } }) {
            $mats += $k
            foreach ($m in $fam[$k]) { $n = $m.name; if (-not ($targets | Where-Object { $n.Contains($_) })) { $unc += $n } }
        }
    }
    $res.materials = $mats; $res.unchecked = $unc; $res.exclude = $excl; $res.excludeUnchecked = $false
    $res
}

function Get-HoePreview($b) {
    $sel = Get-Selection $b
    $routes = @()
    if ($sel.Targets.Count) { $routes = Find-Routes $sel.Targets $sel.Excludes }
    $sec = ($routes | Measure-Object Seconds -Sum).Sum
    [ordered]@{
        targets = @($sel.Targets); excludes = @($sel.Excludes); conflicts = @($sel.Conflicts)
        count = $routes.Count; minutes = [int][Math]::Round(([double]$sec) / 60)
        routes = @($routes | Sort-Object FullPath | ForEach-Object {
            $r = $_
            [ordered]@{ name = $r.Name; seconds = $r.Seconds; monsters = @($r.Monsters | ForEach-Object { "$($r.Counts[$_])只$_" }) }
        })
    }
}

function Save-Hoe($b) {
    if (-not (Test-Path $P.HoeDir)) { Fail '还没有安装「锄地一条龙」脚本。' }
    $name = ([string]$b.group).Trim(); Test-GroupName $name
    $sel = Get-Selection $b
    if (-not $sel.Targets.Count) {
        # 什么都没选：配置组设为不运行（否则锄地一条龙会去跑全部路线）
        Assert-BgiClosed
        $grp = Get-Groups | Where-Object { $_.Name -eq $name } | Select-Object -First 1
        if ($grp) {
            Backup-File $grp.Path
            foreach ($pj in @($grp.Json.projects)) { $pj.status = 'Disabled' }   # 前后的背包查看也一起停
            Write-Json $grp.Path $grp.Json
        }
        New-Item -ItemType Directory -Force $P.State | Out-Null
        Write-Json (Join-Path $P.State "$name.json") ([ordered]@{ materials = @(); unchecked = @(); exclude = [string]$b.exclude; excludeUnchecked = [bool]$b.excludeUnchecked })
        return [ordered]@{ ok = $true; group = $name; count = 0; paused = $true; targets = @(); excludes = @(); conflicts = @() }
    }
    $tagText = Join-List $sel.Targets; $exclText = Join-List $sel.Excludes
    if (($tagText + $exclText) -match '莫酱|汐酱') { Fail '关键词不能包含「莫酱」「汐酱」，锄地一条龙会拒绝运行。' }
    $count = (Find-Routes $sel.Targets $sel.Excludes).Count
    if ($count -eq 0) { Fail '按当前选择找不到任何路线，请调整怪物或排除关键词。' }
    Assert-BgiClosed

    $cfgDir = $P.HoeSettings
    New-Item -ItemType Directory -Force $cfgDir | Out-Null
    $cfgFile = Join-Path $cfgDir "$name.json"
    $cfg = [ordered]@{
        tagsForGroup2 = $tagText; tagsForGroup3 = ''; tagsForGroup4 = ''; tagsForGroup5 = ''; tagsForGroup6 = ''
        tagsForGroup7 = ''; tagsForGroup8 = ''; tagsForGroup9 = ''; tagsForGroup10 = ''
        efficiencyIndex = '0.25'; curiosityFactor = '0'; ignoreRate = '-1'
        targetEliteNum = '400'; targetMonsterNum = '2000'; priorityTags = $tagText; excludeTags = $exclText
    }
    if (Test-Path $cfgFile) {
        Backup-File $cfgFile
        try { $old = Read-Json $cfgFile; foreach ($k in 'efficiencyIndex', 'curiosityFactor', 'ignoreRate', 'targetEliteNum', 'targetMonsterNum') { if ($null -ne $old.$k) { $cfg[$k] = $old.$k } } } catch { }
    }
    if ($byRegion) { for ($k = 0; $k -lt $onRegions.Count; $k++) { $cfg["tagsForGroup$($k + 2)"] = $onRegions[$k] } }
    Write-Json $cfgFile $cfg

    $settings = [ordered]@{}
    $info = Get-ProjectSettings $name 'AutoHoeingOneDragon'
    if (-not ($info -and $info.Settings)) { $settings = Get-DefaultSettings $P.HoeDir }
    $settings['openHtmlConfig'] = $false
    $settings['operationMode'] = '运行锄地路线'
    $settings['groupIndex'] = '路径组二'
    $settings['accountName'] = $name
    $settings['partyName'] = ([string]$b.party).Trim()
    $settings['targetMonsters'] = ''
    $settings['pickup_Mode'] = '模板匹配拾取，拾取狗粮和怪物材料'
    $settings['enableCoordCheck'] = $true
    foreach ($k in $cfg.Keys) { $settings[$k] = $cfg[$k] }
    [void](Save-GroupProject $name 'AutoHoeingOneDragon' '锄地一条龙' $settings { param($g) $g.config.pathingConfig.partyName = '' } $null)
    if ($null -ne $b.bagScan) { Set-BagScanProjects $name ([bool]$b.bagScan) }

    New-Item -ItemType Directory -Force $P.State | Out-Null
    Write-Json (Join-Path $P.State "$name.json") ([ordered]@{
        materials = @($b.materials); unchecked = @($b.unchecked); exclude = [string]$b.exclude; excludeUnchecked = [bool]$b.excludeUnchecked
    })
    [ordered]@{ ok = $true; group = $name; count = $count; targets = @($sel.Targets); excludes = @($sel.Excludes); conflicts = @($sel.Conflicts) }
}

# ================================================================ 锄大地（锄地一条龙的路径组一：按效率跑全部路线，打满当天精英/小怪目标）
$DailyGroup = '锄大地'
$PickupModes = @('模板匹配拾取，拾取狗粮和怪物材料', '模板匹配拾取，只拾取狗粮')
# BetterGI「自动赶路」支持的角色（来自 BetterGI 的设置说明）
$HurryAvatars = @('自动', '玛薇卡', '闲云', '桑多涅', '恰斯卡', '流浪者', '伊法', '希诺宁', '法尔伽', '夜兰')
$TravelModes = @('连续赶路', '精准靠近')
# 锄地一条龙的路线文件名以地区开头（A001蒙德… H040至冬…），「原文件顺序」就是按地区顺序
$DailyRegions = @('蒙德', '璃月', '稻妻', '须弥', '枫丹', '纳塔', '挪德', '至冬')
$DailySorts = [ordered]@{ '高收益优先' = '收益高的先跑（不分地区）'; '地区顺序' = '按我排的地区顺序' }
# 按地区顺序：每个地区放进一个路径组（路径组二、三……），配置组里按顺序依次运行
$GroupNames = @('路径组一', '路径组二', '路径组三', '路径组四', '路径组五', '路径组六', '路径组七', '路径组八', '路径组九', '路径组十')
function Set-JsonProp($obj, [string]$name, $value) {
    if ($obj.PSObject.Properties[$name]) { $obj.$name = $value } else { $obj | Add-Member -NotePropertyName $name -NotePropertyValue $value }
}
function Get-Daily {
    $res = [ordered]@{
        installed = (Test-Path $P.HoeDir); exists = $false; paused = $false
        party = ''; walker = ''; hurry = '自动'; travel = '连续赶路'
        elite = 400; monster = 2000; pickup = $PickupModes[0]; exclude = $DefaultExclude
        kazuha = $true; scanSeconds = 2; fightTimeout = 90; maxMinutes = 0; sort = '高收益优先'; bagScan = $true; regions = @(); sorts = @($DailySorts.Keys | ForEach-Object { [ordered]@{ value = $_; label = $DailySorts[$_] } })
        pickupModes = $PickupModes; hurryAvatars = $HurryAvatars; travelModes = $TravelModes; routes = 0; total = 0
    }
    $info = Get-ProjectSettings $DailyGroup 'AutoHoeingOneDragon'
    if ($info -and $info.Settings) {
        $s = $info.Settings; $res.exists = $true
        $res.paused = [bool](@($info.Group.Json.projects) | Where-Object { $_.folderName -eq 'AutoHoeingOneDragon' -and $_.status -eq 'Disabled' })
        $res.bagScan = Get-BagScanPref $DailyGroup
        if ($s.partyName) { $res.party = [string]$s.partyName }
        $n = 0; if ([int]::TryParse([string]$s.targetEliteNum, [ref]$n)) { $res.elite = $n }
        $n = 0; if ([int]::TryParse([string]$s.targetMonsterNum, [ref]$n)) { $res.monster = $n }
        if ($PickupModes -contains [string]$s.pickup_Mode) { $res.pickup = [string]$s.pickup_Mode }
        $res.exclude = [string]$s.excludeTags
        $n = 0; if ([int]::TryParse([string]$s.maxMinutes, [ref]$n)) { $res.maxMinutes = $n }
        $hoes = @(@($info.Group.Json.projects) | Where-Object { $_.folderName -eq 'AutoHoeingOneDragon' })
        $order = @()
        if ($hoes.Count -gt 1 -or [string]$s.groupIndex -ne '路径组一') {
            $res.sort = '地区顺序'
            for ($k = 2; $k -le 10; $k++) { $tg = [string]$s."tagsForGroup$k"; if ($DailyRegions -contains $tg) { $order += $tg } }
        } elseif ([string]$s.sortMode -eq '原文件顺序') { $res.sort = '地区顺序' }
        $pc = $info.Group.Json.config.pathingConfig
        $res.walker = [string]$pc.mainAvatarIndex
        if ($null -ne $pc.hurryOnAvatar) { $res.hurry = [string]$pc.hurryOnAvatar }
        if ($TravelModes -contains [string]$pc.travelMode) { $res.travel = [string]$pc.travelMode }
        $af = $pc.autoFightConfig
        if ($af) { $res.kazuha = [bool]$af.kazuhaPickupEnabled; $n = 0; if ([int]::TryParse([string]$af.pickDropsAfterFightSeconds, [ref]$n)) { $res.scanSeconds = $n }; $n = 0; if ([int]::TryParse([string]$af.timeout, [ref]$n)) { $res.fightTimeout = $n } }
    }
    # 排除关键词里的地区名单独拿出来，作为「地区开关」显示
    if ($null -eq $order) { $order = @() }
    $exAll = Split-List $res.exclude
    $offRegions = @($exAll | Where-Object { $DailyRegions -contains $_ })
    $res.exclude = Join-List @($exAll | Where-Object { $DailyRegions -notcontains $_ })
    if ($res.installed) {
        $routes = @(Get-Routes); $ex = $exAll
        # 已排好顺序的地区在前，其余按默认顺序
        $seq = @($order) + @($DailyRegions | Where-Object { $order -notcontains $_ })
        $res.regions = @(foreach ($rg in $seq) { [ordered]@{ name = $rg; on = ($offRegions -notcontains $rg); routes = @($routes | Where-Object { $_.Name.Contains($rg) }).Count } })
        $res.total = $routes.Count
        $res.routes = @($routes | Where-Object { $rt = $_; -not ($ex | Where-Object { $e = $_; $rt.FullPath.Contains($e) -or ($rt.Tags | Where-Object { $_.Contains($e) }) -or ($rt.Monsters | Where-Object { $_.Contains($e) }) }) }).Count
    }
    $res
}
function Save-Daily($b) {
    if (-not (Test-Path $P.HoeDir)) { Fail '还没有安装「锄地一条龙」脚本。' }
    $elite = 0; $mon = 0; $scan = 0
    if (-not [int]::TryParse([string]$b.elite, [ref]$elite) -or $elite -lt 0 -or $elite -gt 2000) { Fail '精英目标需要在 0 到 2000 之间。' }
    if (-not [int]::TryParse([string]$b.monster, [ref]$mon) -or $mon -lt 0 -or $mon -gt 10000) { Fail '小怪目标需要在 0 到 10000 之间。' }
    if (-not [int]::TryParse([string]$b.scanSeconds, [ref]$scan) -or $scan -lt 0 -or $scan -gt 30) { Fail '战后拾取时长需要在 0 到 30 秒之间。' }
    $fightT = 90; if ([string]$b.fightTimeout -and (-not [int]::TryParse([string]$b.fightTimeout, [ref]$fightT) -or $fightT -lt 10 -or $fightT -gt 300)) { Fail '单场战斗最长时间需要在 10 到 300 秒之间。' }
    $maxMin = 0; if ([string]$b.maxMinutes -and (-not [int]::TryParse([string]$b.maxMinutes, [ref]$maxMin) -or $maxMin -lt 0 -or $maxMin -gt 1440)) { Fail '最长运行时间需要在 0 到 1440 分钟之间（0 表示不限制）。' }
    $pickup = [string]$b.pickup; if ($PickupModes -notcontains $pickup) { $pickup = $PickupModes[0] }
    $hurry = [string]$b.hurry; if ($hurry -and $HurryAvatars -notcontains $hurry) { $hurry = '自动' }
    $travel = [string]$b.travel; if ($TravelModes -notcontains $travel) { $travel = '连续赶路' }
    $walker = ([string]$b.walker).Trim(); if ($walker -notmatch '^[1-4]?$') { Fail '跑图角色位置只能是 1 到 4。' }
    $kazuha = [bool]$b.kazuha
    $onRegions = @(@($b.regions) | ForEach-Object { [string]$_ } | Where-Object { $DailyRegions -contains $_ })
    if (-not $onRegions.Count) { Fail '请至少选择一个地区。' }
    $excl = Join-List (@(Split-List ([string]$b.exclude) | Where-Object { $DailyRegions -notcontains $_ }) + @($DailyRegions | Where-Object { $onRegions -notcontains $_ }))
    $sort = [string]$b.sort; if (-not $DailySorts.Contains($sort)) { $sort = '高收益优先' }
    $byRegion = ($sort -eq '地区顺序')
    if ($excl -match '莫酱|汐酱') { Fail '关键词不能包含「莫酱」「汐酱」，锄地一条龙会拒绝运行。' }
    $party = ([string]$b.party).Trim()
    Assert-BgiClosed
    $cfg = [ordered]@{
        tagsForGroup2 = ''; tagsForGroup3 = ''; tagsForGroup4 = ''; tagsForGroup5 = ''; tagsForGroup6 = ''
        tagsForGroup7 = ''; tagsForGroup8 = ''; tagsForGroup9 = ''; tagsForGroup10 = ''
        efficiencyIndex = '0.25'; curiosityFactor = '0'; ignoreRate = '-1'
        targetEliteNum = [string]$elite; targetMonsterNum = [string]$mon; priorityTags = ''; excludeTags = $excl
    }
    New-Item -ItemType Directory -Force $P.HoeSettings | Out-Null
    $cfgFile = Join-Path $P.HoeSettings "$DailyGroup.json"
    if (Test-Path $cfgFile) {
        Backup-File $cfgFile
        try { $old = Read-Json $cfgFile; foreach ($k in 'efficiencyIndex', 'curiosityFactor', 'ignoreRate') { if ($null -ne $old.$k) { $cfg[$k] = $old.$k } } } catch { }
    }
    if ($byRegion) { for ($k = 0; $k -lt $onRegions.Count; $k++) { $cfg["tagsForGroup$($k + 2)"] = $onRegions[$k] } }
    Write-Json $cfgFile $cfg
    $settings = [ordered]@{}
    $info = Get-ProjectSettings $DailyGroup 'AutoHoeingOneDragon'
    if (-not ($info -and $info.Settings)) { $settings = Get-DefaultSettings $P.HoeDir }
    $settings['openHtmlConfig'] = $false
    $settings['operationMode'] = '运行锄地路线'
    $settings['groupIndex'] = '路径组一'
    $settings['accountName'] = $DailyGroup
    $settings['maxMinutes'] = [string]$maxMin
    $settings['partyName'] = $party
    $settings['sortMode'] = '高收益优先'
    $settings['targetMonsters'] = ''
    $settings['pickup_Mode'] = $pickup
    $settings['enableCoordCheck'] = $true
    foreach ($k in $cfg.Keys) { $settings[$k] = $cfg[$k] }
    [void](Save-GroupProject $DailyGroup 'AutoHoeingOneDragon' '锄地一条龙' $settings { param($g) $g.config.pathingConfig.partyName = '' } {
        param($g)
        $pc = $g.config.pathingConfig
        Set-JsonProp $pc 'mainAvatarIndex' $walker      # 跑图角色：战斗后切回这个位置的角色赶路
        Set-JsonProp $pc 'hurryOnAvatar' $hurry         # 赶路角色：用支持的角色的位移技能
        Set-JsonProp $pc 'travelMode' $travel           # 连续赶路：节点间不减速，适合锄地
        $af = $pc.autoFightConfig
        if ($af) {
            Set-JsonProp $af 'kazuhaPickupEnabled' $kazuha                  # 战斗结束后万叶长E聚拢掉落物
            Set-JsonProp $af 'pickDropsAfterFightSeconds' $scan             # 之后等待拾取的时长（原来 8 秒）
            Set-JsonProp $af 'timeout' $fightT                              # 单场战斗最长时间：打不到远处的怪时别一直原地放技能
        }
    })
    # 按地区顺序：复制出每个地区的路径组项目，按顺序排在配置组里
    $grp = Get-Groups | Where-Object { $_.Name -eq $DailyGroup } | Select-Object -First 1
    $tpl = @($grp.Json.projects) | Where-Object { $_.folderName -eq 'AutoHoeingOneDragon' } | Select-Object -First 1
    $tplJson = $tpl | ConvertTo-Json -Depth 20
    $hoes = @()
    if ($byRegion) {
        for ($k = 0; $k -lt $onRegions.Count; $k++) { $c = $tplJson | ConvertFrom-Json; $c.jsScriptSettingsObject.groupIndex = $GroupNames[$k + 1]; $c.name = "锄地一条龙·$($onRegions[$k])"; $hoes += $c }
    } else {
        $c = $tplJson | ConvertFrom-Json; $c.jsScriptSettingsObject.groupIndex = '路径组一'; $c.name = '锄地一条龙'; $hoes += $c
    }
    # 第一个锄地项目负责记下开始时间，后面的项目沿用
    for ($k = 0; $k -lt $hoes.Count; $k++) { $so = $hoes[$k].jsScriptSettingsObject; $so.PSObject.Properties.Remove('timerReset'); if ($k -eq 0) { $so | Add-Member -NotePropertyName timerReset -NotePropertyValue $true -Force } }
    $grp.Json.projects = @($hoes)
    Write-Json $grp.Path $grp.Json
    Set-BagScanProjects $DailyGroup ([bool]$b.bagScan)
    if ($maxMin -gt 0 -and -not $env:BGI_TOOL_SANDBOX) { try { [void](Repair-HoeScript) } catch { } }
    $d = Get-Daily
    [ordered]@{ ok = $true; group = $DailyGroup; elite = $elite; monster = $mon; maxMinutes = $maxMin; pickup = $pickup; exclude = $excl; routes = $d.routes; total = $d.total }
}
# 锄大地前后记录背包：摩拉快照 → 背包统计（只扫描怪物掉落）→ 锄地一条龙 → 背包统计 → 摩拉快照
# 刷取统计里用前后两次的差值算出这次实际拿到了多少
# 「开始和结束时查看背包」默认打开；用户关掉后记在工具设置里
function Get-BagScanPref([string]$groupName) {
    if (Test-Path $P.Prefs) { try { $pf = Read-Json $P.Prefs; if (@($pf.bagScanOff) -contains $groupName) { return $false } } catch { } }
    $true
}
function Set-BagScanPref([string]$groupName, [bool]$on) {
    $off = @(); if (Test-Path $P.Prefs) { try { $off = @((Read-Json $P.Prefs).bagScanOff | Where-Object { $_ }) } catch { } }
    $off = @($off | Where-Object { $_ -ne $groupName }); if (-not $on) { $off += $groupName }
    Write-Json $P.Prefs ([ordered]@{ bagScanOff = @($off) })
}
function New-JsProject([string]$name, [string]$folder, $settings) {
    [pscustomobject]@{ name = $name; folderName = $folder; jsScriptSettingsObject = [pscustomobject]$settings; index = 0; type = 'Javascript'; status = 'Enabled'; schedule = 'Daily'; runNum = 1; allowJsNotification = $true; allowJsHTTPHash = '' }
}
function Set-BagScanProjects([string]$groupName, [bool]$bagScan) {
    Set-BagScanPref $groupName $bagScan
    $grp = Get-Groups | Where-Object { $_.Name -eq $groupName } | Select-Object -First 1
    if (-not $grp) { return }
    $g = $grp.Json
    $hoe = @(@($g.projects) | Where-Object { $_.folderName -eq 'AutoHoeingOneDragon' })
    $list = @()
    $snapDir = Join-Path $User 'JsScript\背包摩拉快照'
    if ($bagScan -and (Test-Path $snapDir) -and (Test-Path $P.BagDir)) {
        $scan = Get-DefaultSettings $P.BagDir
        $scan['Pathing'] = [object[]]@('【扫描额外的分类】')
        $scan['Categories'] = [object[]]@('经验书、怪物掉落')
        $scan['notify'] = $false; $scan['noRecord'] = $true; $scan['debugLog'] = $false; $scan['TargetresourceName'] = ''
        $list += New-JsProject '背包摩拉快照' '背包摩拉快照' ([ordered]@{ stage = '开始' })
        $list += New-JsProject '背包统计采集系统' '背包材料统计' $scan
        $list += $hoe
        $list += New-JsProject '背包统计采集系统' '背包材料统计' $scan
        $list += New-JsProject '背包摩拉快照' '背包摩拉快照' ([ordered]@{ stage = '结束' })
    } else {
        $list += $hoe
    }
    for ($i = 0; $i -lt $list.Count; $i++) { $list[$i].index = $i + 1 }
    $g.projects = $list
    Write-Json $grp.Path $g
}
# ================================================================ 窗口（WebView2）
. (Join-Path $ToolDir 'stats.ps1')

function Write-TestLog([string]$t) { if ($SelfTestOut) { Add-Content -Path ($SelfTestOut + '.log') -Value ("{0:HH:mm:ss.fff} {1}" -f (Get-Date), $t) -Encoding UTF8 } }
function Invoke-Api([string]$path, $query, $body) {
    Write-TestLog "api $path"
    $q = @{}
    if ($query) { foreach ($qp in $query.PSObject.Properties) { $q[$qp.Name] = [string]$qp.Value } }
    switch ($path) {
        'ping'        { return @{ bgiRunning = ((Get-BgiProcs).Count -gt 0) } }
        'repo/specialties' { return Get-RepoSpecialties }
        'repo/hoe'         { return Get-RepoHoe }
        'hoe/reload'       { $script:Monsters = $null; $script:Routes = $null; $script:Families = $null; return Get-HoeMeta }
        'repo/subscribe'   { return Invoke-RepoSubscribe $body.paths }
        'icons'       { return Get-IconStatus }
        'icons/lookup'{ $out = [ordered]@{}; foreach ($grp in @($body.groups)) { $i = Get-Icon @($grp); $out[[string]@($grp)[0]] = $i }; return $out }
        'meta'        { return [ordered]@{ bgiRunning = ((Get-BgiProcs).Count -gt 0); spec = (Get-SpecState $q['specGroup']); hoe = (Get-HoeMeta) } }
        'spec'        { return Get-SpecState $q['group'] }
        'spec/save'   { return Save-Spec $body }
        'hoe/group'   { return Get-HoeGroup $q['name'] }
        'hoe/preview' { return Get-HoePreview $body }
        'hoe/save'    { return Save-Hoe $body }
        'bgi/close'   { return Close-Bgi ([bool]$body.force) }
        'bgi/start'   { Start-Process $BgiExe -WorkingDirectory $BgiRoot; return @{ ok = $true } }
        'run/targets' { return Get-RunTargets }
        'run/start'   { return Start-BgiTask $body }
        'run/shortcut'{ return New-RunShortcut $body }
        'capture'     {
            # 自检用：截取窗口所在的屏幕区域
            if ($body.maximize) { $script:form.WindowState = 'Maximized' }
            $script:form.Activate()
            for ($i = 0; $i -lt 5; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 40 }
            $r = $script:form.Bounds
            $bmp = New-Object System.Drawing.Bitmap($r.Width, $r.Height)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $g.CopyFromScreen($r.Location, [System.Drawing.Point]::Empty, $r.Size)
            $g.Dispose(); $bmp.Save([string]$body.file, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
            return @{ ok = $true }
        }
        'daily'       { return Get-Daily }
        'daily/save'  { return Save-Daily $body }
        'stats'       { return Get-FarmStats ([int]$(if ($q['days']) { $q['days'] } else { 14 })) }
        'selftest'    { [IO.File]::WriteAllText($SelfTestOut, ($body | ConvertTo-Json -Depth 12), $Utf8); $script:form.Close(); return @{ ok = $true } }
        default       { Fail "未知接口：$path" }
    }
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class BgiToolDpi {
    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern uint GetDpiForSystem();
}
public static class BgiToolWin {
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, System.Text.StringBuilder s, int n);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    // 找到 BetterGI 主窗口并切到前台；返回是否成功
    public static bool Activate(int[] pids) {
        IntPtr found = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (Array.IndexOf(pids, (int)pid) < 0) return true;
            var sb = new System.Text.StringBuilder(256); GetWindowText(h, sb, 256);
            var t = sb.ToString();
            if (IsWindowVisible(h) && (t.Contains("更好的原神") || t.StartsWith("BetterGI"))) { found = h; return false; }
            return true;
        }, IntPtr.Zero);
        if (found == IntPtr.Zero) return false;
        if (IsIconic(found) || !IsWindowVisible(found)) ShowWindowAsync(found, 9);
        SetForegroundWindow(found);
        System.Threading.Thread.Sleep(150);
        return GetForegroundWindow() == found;
    }
}
'@
# 让窗口按真实 DPI 渲染，避免高分屏下界面发虚
try { [void][BgiToolDpi]::SetProcessDpiAwarenessContext([IntPtr]::new(-4)) } catch { }

$Lib = Join-Path $ToolDir 'lib'
$env:PATH = "$Lib;$env:PATH"
Add-Type -Path (Join-Path $Lib 'Microsoft.Web.WebView2.Core.dll')
Add-Type -Path (Join-Path $Lib 'Microsoft.Web.WebView2.WinForms.dll')
try { [Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath($Lib) } catch { }
[System.Windows.Forms.Application]::EnableVisualStyles()

function Show-Fatal([string]$text) {
    [void][System.Windows.Forms.MessageBox]::Show($text, 'BetterGI 材料配置', 'OK', 'Error')
}

if (-not (Test-Path $BgiExe)) { Show-Fatal "没有在上一级目录找到 BetterGI.exe：`n$BgiRoot`n`n请把「材料配置工具」文件夹放在 BetterGI 安装目录里。"; exit 1 }

$scale = 1.0
try { $scale = [BgiToolDpi]::GetDpiForSystem() / 96.0 } catch { }

$script:form = New-Object System.Windows.Forms.Form
$form = $script:form
$form.Text = 'BetterGI 材料配置'
$form.StartPosition = 'CenterScreen'
$wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$w = [Math]::Min([int](1320 * $scale), [int]($wa.Width * 0.95))
$h = [Math]::Min([int](880 * $scale), [int]($wa.Height * 0.92))
$form.Size = New-Object System.Drawing.Size($w, $h)
$form.MinimumSize = New-Object System.Drawing.Size([int](1000 * $scale), [int](640 * $scale))
$form.BackColor = [System.Drawing.Color]::FromArgb(244, 246, 250)
try { $form.Icon = New-Object System.Drawing.Icon((Join-Path $PSScriptRoot 'launcher\app.ico')) } catch { }

$wv = New-Object Microsoft.Web.WebView2.WinForms.WebView2
$wv.Dock = 'Fill'
$wv.DefaultBackgroundColor = [System.Drawing.Color]::FromArgb(244, 246, 250)
$props = New-Object Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties
$props.UserDataFolder = Join-Path $ToolDir '.webview2'
$wv.CreationProperties = $props
$form.Controls.Add($wv)

$wv.Add_CoreWebView2InitializationCompleted({
    param($s, $e)
    if (-not $e.IsSuccess) {
        Show-Fatal "无法启动界面组件 WebView2：$($e.InitializationException.Message)`n`n请确认已安装 Microsoft Edge WebView2 运行时。"
        $form.Close(); return
    }
    $core = $wv.CoreWebView2
    Write-TestLog 'webview ready'
    $core.Settings.IsStatusBarEnabled = $false
    $core.Settings.IsZoomControlEnabled = $false
    $core.Settings.AreDevToolsEnabled = [bool]$SelfTest
    $core.Settings.IsGeneralAutofillEnabled = $false
    $core.SetVirtualHostNameToFolderMapping('bgi-tool.local', $P.Ui, [Microsoft.Web.WebView2.Core.CoreWebView2HostResourceAccessKind]::Deny)
    foreach ($ih in $IconHosts.Keys) {
        if (Test-Path $IconHosts[$ih]) { $core.SetVirtualHostNameToFolderMapping($ih, $IconHosts[$ih], [Microsoft.Web.WebView2.Core.CoreWebView2HostResourceAccessKind]::Allow) }
    }    # 界面里的链接不在应用内打开新窗口
    $core.Add_NewWindowRequested({ param($s2, $e2) $e2.Handled = $true })
    # 网页发来的请求先排队，等 WebView2 的事件处理结束后再执行：
    # 在它的事件里等待它自己的异步操作（比如读取 Cookie）会卡死
    $core.Add_WebMessageReceived({
        param($s2, $e2)
        $script:MsgQueue.Enqueue($e2.WebMessageAsJson)
        $script:MsgTimer.Start()
    })
    if ($SelfTest) {
        $core.Add_NavigationCompleted({
            param($s2, $e2)
            Write-TestLog "navigation ok=$($e2.IsSuccess) status=$($e2.WebErrorStatus)"
            $js = [IO.File]::ReadAllText($SelfTestScript, [Text.Encoding]::UTF8)
            [void]$wv.CoreWebView2.ExecuteScriptAsync($js)
        })
    }
    $core.Navigate('https://bgi-tool.local/index.html')
})
$script:MsgQueue = New-Object System.Collections.Queue
$script:MsgBusy = $false
$script:MsgTimer = New-Object System.Windows.Forms.Timer
$script:MsgTimer.Interval = 1
$script:MsgTimer.Add_Tick({
    if ($script:MsgBusy) { return }
    if ($script:MsgQueue.Count -eq 0) { $script:MsgTimer.Stop(); return }
    $script:MsgBusy = $true
    try {
        while ($script:MsgQueue.Count -gt 0) { Invoke-WebMessage ([string]$script:MsgQueue.Dequeue()) }
    } finally { $script:MsgBusy = $false }
})
function Invoke-WebMessage([string]$json) {
        $reply = [ordered]@{ id = $null }
        try {
            $m = $json | ConvertFrom-Json
            $reply.id = $m.id
            $reply.result = Invoke-Api ([string]$m.path) $m.query $m.body
        } catch {
            $msg = $_.Exception.Message
            if ($msg -eq 'BGI_RUNNING') { $reply.error = 'BetterGI 正在运行'; $reply.code = 'BGI_RUNNING' } else { $reply.error = $msg }
            Write-TestLog "error $msg | $($_.ScriptStackTrace -replace '\r?\n', ' <- ')"
        }
        try { $wv.CoreWebView2.PostWebMessageAsJson(($reply | ConvertTo-Json -Depth 12 -Compress)) } catch { }
}
$form.Add_Shown({ [void]$wv.EnsureCoreWebView2Async($null) })
if ($SelfTest) {
    $killer = New-Object System.Windows.Forms.Timer
    $killer.Interval = 120000
    $killer.Add_Tick({ $killer.Stop(); [IO.File]::WriteAllText($SelfTestOut, '{"timeout":true}', $Utf8); $form.Close() })
    $killer.Start()
}
[System.Windows.Forms.Application]::Run($form)

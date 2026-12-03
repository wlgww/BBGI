# 刷取统计（由 材料配置工具.ps1 加载）
# ---------------------------------------------------------------- 刷取统计
# 时长：从 BetterGI 日志里找每次运行配置组的开始和结束；数量：背包材料统计每次运行写下的「材料收集汇总」
function Get-FarmStats([int]$days = 14) {
    try { Initialize-IconMap } catch { }
    $logDir = Join-Path $BgiRoot 'log'
    $runs = New-Object System.Collections.ArrayList
    $since = (Get-Date).Date.AddDays( - [Math]::Max(0, $days - 1))
    $addPick = { param($list, [string]$name) $hit = $null; foreach ($x in $list) { if ($x.name -eq $name) { $hit = $x; break } }; if ($hit) { $hit.count++ } else { [void]$list.Add([ordered]@{ name = $name; count = 1 }) } }
    foreach ($f in @(Get-ChildItem $logDir -Filter 'better-genshin-impact*.log' -ErrorAction SilentlyContinue | Sort-Object Name)) {
        if ($f.Name -notmatch '(\d{8})') { continue }
        $date = [datetime]::ParseExact($Matches[1], 'yyyyMMdd', $null)
        if ($date -lt $since) { continue }
        $cur = $null; $task = $null; $ts = $null
        $fs = New-Object IO.FileStream($f.FullName, 'Open', 'Read', 'ReadWrite')
        $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
        while ($null -ne ($line = $sr.ReadLine())) {
            if ($line.Length -gt 14 -and $line[0] -eq '[' -and $line[3] -eq ':') {
                try { $ts = $date + [TimeSpan]::Parse($line.Substring(1, 12)) } catch { }
                continue
            }
            if ($line.StartsWith('配置组 "')) {
                if ($line -match '^配置组 "(.+)" 加载完成') {
                    if ($cur) { $cur.running = $true; [void]$runs.Add($cur) }
                    $cur = [ordered]@{ group = $Matches[1]; start = $ts; end = $null; seconds = 0; gains = @(); running = $false
                        tasks = (New-Object System.Collections.ArrayList); picks = (New-Object System.Collections.ArrayList) }
                    $task = $null
                } elseif ($line -match '^配置组 "(.+)" 执行结束' -and $cur -and $cur.group -eq $Matches[1]) {
                    if ($task -and -not $task.seconds) { $task.seconds = [int]($ts - $task.start).TotalSeconds }
                    $cur.end = $ts; $cur.seconds = [int]($ts - $cur.start).TotalSeconds
                    [void]$runs.Add($cur); $cur = $null; $task = $null
                }
                continue
            }
            if (-not $cur) { continue }
            if ($line -match '^\[背包快照\] (开始|结束) 摩拉: (\d+)') {
                if ($Matches[1] -eq '开始') { $cur.moraStart = [long]$Matches[2] } else { $cur.moraEnd = [long]$Matches[2] }
                continue
            }
            if ($line -match '^→ 开始执行地图追踪任务: "(.+)"') {
                if ($task -and -not $task.seconds) { $task.seconds = [int]($ts - $task.start).TotalSeconds; $task.unfinished = $true }
                $task = [ordered]@{ name = ($Matches[1] -replace '\.json$', ''); start = $ts; seconds = 0; unfinished = $false; picks = (New-Object System.Collections.ArrayList) }
                [void]$cur.tasks.Add($task)
            } elseif ($line -match '^→ 脚本执行结束: "(.+)\.json"' -and $task) {
                $task.seconds = [int]($ts - $task.start).TotalSeconds
            } elseif ($line -match '^交互或拾取[:：]\s*"?([^"]+?)"?\s*$') {
                $n = $Matches[1]
                # 只算材料表里有的名字，去掉「调查」和识别不全的文字
                if ($n -eq '调查' -or ($script:IconMap -and $script:IconMap.Count -and -not $script:IconMap.ContainsKey($n))) { continue }
                & $addPick $cur.picks $n
                if ($task) { & $addPick $task.picks $n }
            }
        }
        $sr.Close()
        if ($cur) { $cur.running = $true; [void]$runs.Add($cur) }
    }    # 摩拉（估算）：和锄地一条龙的算法一致，按路线里的怪物数量算，普通怪 40.5、精英 200，乘以怪物的摩拉倍率
    $routeMora = @{}
    if (Test-Path $P.HoeDir) {
        try {
            $mInfo = @{}; foreach ($m in Get-Monsters) { $mInfo[$m.name] = $m }
            foreach ($rt in Get-Routes) {
                $sum = 0.0
                foreach ($mn in $rt.Counts.Keys) { $mi = $mInfo[$mn]; if ($mi) { $rate = if ($null -ne $mi.moraRate) { [double]$mi.moraRate } else { 1 }; $sum += [int]$rt.Counts[$mn] * $(if ($mi.type -eq '精英') { 200 } elseif ($mi.type -eq '普通') { 40.5 } else { 0 }) * $rate } }
                $routeMora[$rt.Name] = [int]$sum
            }
        } catch { }
    }
    foreach ($run in $runs) {
        $total = 0
        foreach ($tk in $run.tasks) { $mv = $routeMora[$tk.name]; if ($mv -and -not $tk.unfinished) { $tk.mora = $mv; $total += $mv } }
        $run.mora = $total
    }
    # 锄大地前后的背包扫描：背包材料统计每次扫描都会在 latest_record.txt 记一份完整数量，取运行期间第一次和最后一次相减
    $scans = New-Object System.Collections.ArrayList
    $lr = Join-Path $P.BagDir 'latest_record.txt'
    if (Test-Path $lr) {
        $txt = [IO.File]::ReadAllText($lr, [Text.Encoding]::UTF8)
        foreach ($m in [regex]::Matches($txt, '(?m)^(\d{4}/\d{1,2}/\d{1,2} \d{1,2}:\d{2}:\d{2})\s*\r?\n[^\r\n]*?- (\S+) 种类[^\r\n]*\r?\n([^\r\n]*)')) {
            try { $when = [datetime]::Parse($m.Groups[1].Value) } catch { continue }
            if ($when -lt $since) { continue }
            $counts = @{}
            foreach ($kv in ($m.Groups[3].Value -split ',')) { if ($kv -match '^\s*(.+?):\s*(\d+)\s*$') { $counts[$Matches[1]] = [int]$Matches[2] } }
            [void]$scans.Add(@{ time = $when; cat = $m.Groups[2].Value; counts = $counts })
        }
    }
    foreach ($run in $runs) {
        if ($null -ne $run.moraStart -and $null -ne $run.moraEnd) { $run.moraReal = [long]$run.moraEnd - [long]$run.moraStart }
        if (-not $run.start -or -not $run.end -or -not ($run.moraStart -or $run.moraEnd)) { continue }
        $inRun = @($scans | Where-Object { $_.time -ge $run.start -and $_.time -le $run.end.AddSeconds(5) })
        $diff = @{}
        foreach ($cat in @($inRun | ForEach-Object { $_.cat } | Select-Object -Unique)) {
            $c = @($inRun | Where-Object { $_.cat -eq $cat } | Sort-Object { $_.time })
            if ($c.Count -lt 2) { continue }
            $a0 = $c[0].counts; $a1 = $c[-1].counts
            foreach ($k in $a1.Keys) { $d = [int]$a1[$k] - [int]$a0[$k]; if ($a0.ContainsKey($k) -and $d -gt 0) { $diff[$k] = $d } }
        }
        if ($diff.Count) { $run.gains = @($diff.Keys | Sort-Object { - $diff[$_] } | ForEach-Object { [ordered]@{ name = $_; count = $diff[$_] } }); $run.bagDiff = $true }
    }
    # 数量
    $sumFile = Join-Path $P.BagDir 'pathing_record\材料收集汇总.txt'
    if (Test-Path $sumFile) {
        $txt = [IO.File]::ReadAllText($sumFile, [Text.Encoding]::UTF8)
        foreach ($blk in ($txt -split '===== 材料收集汇总 =====')) {
            if ($blk -notmatch '首次扫描时间：(\S+ \S+)') { continue }
            $t0 = [datetime]::Parse($Matches[1])
            # 不到 1 分钟的汇总只是背包扫描前后的差值（比如扫描了别的分类），不是真正刷到的
            $dur = 0
            if ($blk -match '总耗时：([\d\.]+)分钟') { $dur = [double]$Matches[1] * 60 } elseif ($blk -match '总耗时：([\d\.]+)秒') { $dur = [double]$Matches[1] }
            if ($dur -lt 60) { continue }
            $gains = @([regex]::Matches($blk, '\s*(\S+): \+(\d+)个') | ForEach-Object { [ordered]@{ name = $_.Groups[1].Value; count = [int]$_.Groups[2].Value } })
            $run = $runs | Where-Object { $_.start -and $_.start -le $t0 -and (-not $_.end -or $_.end -ge $t0.AddSeconds(-5)) } | Select-Object -First 1
            if ($run -and -not $run.bagDiff) { $run.gains = $gains }
        }
    }
    $list = @($runs | Where-Object { $_.start } | Sort-Object { $_.start } -Descending)
    $totals = [ordered]@{}
    foreach ($r in $list) { foreach ($g in $r.gains) { if (-not $totals.Contains($g.name)) { $totals[$g.name] = [ordered]@{ name = $g.name; count = 0; seconds = 0 } }; $totals[$g.name].count += $g.count; $totals[$g.name].seconds += $r.seconds } }
    $byGroup = [ordered]@{}
    foreach ($r in $list) { if (-not $byGroup.Contains($r.group)) { $byGroup[$r.group] = [ordered]@{ group = $r.group; runs = 0; seconds = 0 } }; $byGroup[$r.group].runs++; $byGroup[$r.group].seconds += $r.seconds }
    [ordered]@{
        days = $days
        runs = @($list | Select-Object -First 200 | ForEach-Object {
            [ordered]@{ group = $_.group; start = $_.start.ToString('yyyy-MM-dd HH:mm'); seconds = $_.seconds; running = [bool]$_.running; mora = [int]$_.mora; moraReal = $(if ($null -ne $_.moraReal) { [long]$_.moraReal } else { $null }); bagDiff = [bool]$_.bagDiff
                picks = @($_.picks | Sort-Object { $_.count } -Descending | ForEach-Object { [ordered]@{ name = $_.name; count = $_.count; icon = (Get-Icon @($_.name)) } })
                tasks = @($_.tasks | ForEach-Object { [ordered]@{ name = $_.name; time = $(if ($_.start) { $_.start.ToString('HH:mm') } else { '' }); seconds = $_.seconds; unfinished = [bool]$_.unfinished; mora = [int]$_.mora
                    picks = @($_.picks | ForEach-Object { [ordered]@{ name = $_.name; count = $_.count } }) } })
                gains = @($_.gains | ForEach-Object { [ordered]@{ name = $_.name; count = $_.count; icon = (Get-Icon @($_.name)) } }) }
        })
        materials = @($totals.Values | Sort-Object { $_.count } -Descending | ForEach-Object { $_.icon = (Get-Icon @($_.name)); $_ })
        groups = @($byGroup.Values)
    }
}

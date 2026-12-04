# BetterGI 材料配置工具

给 [BetterGI](https://github.com/babalae/better-genshin-impact) 用的配置工具：在图形界面里选好要刷的东西，自动生成 BetterGI 调度器里的配置组。

## 功能

- **区域特产**：勾选要采的特产，生成基于「背包材料统计」脚本的采集配置组，可设目标数量、跑图角色等。
- **怪物材料**：选要刷的怪物掉落，生成基于「锄地一条龙」的配置组。
- **锄大地**：按地区（可拖动排序）锄地，设置队伍、赶路角色、战后拾取、单场战斗最长时间、最长运行时间，开始和结束时查看背包记录收获。
- **刷取统计**：从 BetterGI 日志统计每次运行的时长、路线、拾取、摩拉和背包里实际增加的材料。
- **一键运行**：直接启动 BetterGI 并自动开始一条龙或指定配置组；也可以创建桌面快捷方式，双击就开跑。

## 安装

到 [Releases](../../releases) 下载最新版本里的安装程序（`.exe`），运行后选择 BetterGI 的安装目录即可。

- 安装程序没有数字签名，Windows 可能提示「已保护你的电脑」，点「更多信息 → 仍要运行」。
- 需要 WebView2 运行库（Windows 10/11 一般自带）。
- 使用前请在 BetterGI 脚本仓库订阅：`js → 背包材料统计`、`js → AutoHoeingOneDragon`，以及需要的 `pathing → 地方特产` 路线。

保存配置时工具会关闭 BetterGI（它退出时会覆盖配置组文件），保存后自动重新打开。

## 从源码运行 / 打包

```powershell
# 编译启动程序（生成 BetterGI材料配置.exe）
& .\launcher\build.ps1
# 生成安装程序（输出到 BetterGI 目录下的「材料配置工具-安装包」）
& .\installer\build-installer.ps1 -Version 1.0
```

本文件夹需要放在 BetterGI 安装目录下（`BetterGI\材料配置工具\`）。

## 目录

| 路径 | 说明 |
|---|---|
| `材料配置工具.ps1`、`stats.ps1` | 后端（PowerShell），读写 BetterGI 配置组 |
| `ui/` | 界面（WebView2） |
| `launcher/` | 启动程序源码和图标 |
| `installer/` | 安装程序源码和打包脚本 |
| `scripts/背包摩拉快照/` | 附带的 BetterGI JS 脚本：读取背包里的摩拉数 |
| `templates/` | 新建配置组用的模板 |
| `lib/` | WebView2 组件 |

## 说明

非官方工具，与米哈游及 BetterGI 官方无关。图标中的游戏角色和材料图片版权归米哈游所有。

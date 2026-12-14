# AGENTS.md — 给后续接手 Agent 的操作指南

> 这份文件是写给 AI agent 看的：当你接手"Antigravity 走代理"这个问题时，按本文操作。
> 人类用户文档见 [README.md](./README.md)。

## 一句话结论

**主方案只有一个文件：`launch-antigravity.vbs`。双击它即可。它不替换任何快捷方式、不写注册表、不设全局环境变量。** 你的任务是保证这个文件的行为正确，而不是去改用户的系统。

---

## 0. 核心原则（先读，避免走弯路）

1. **不要替换用户的快捷方式**。本方案只提供 VBS 启动器，用户要的是"用 VBS 打开"，不是"改我的开始菜单"。不要试图重新引入改快捷方式的做法。
2. **不要写全局环境变量**（`setx` / 注册表 `Environment`）。只用进程级 `WSH.Environment("PROCESS")`，影响范围仅限本次启动的 Antigravity。
3. **`.vbs` 必须保持纯 ASCII**。中文 Windows 上 `cscript.exe`/`wscript.exe` 按 GBK 解析 VBS，UTF-8 中文注释会报"未结束的字符串常量"。中文说明写在 Markdown，不要进 VBS。
4. **先验证再下结论**。环境变量是否生效，唯一可靠的证据是 `netstat` 看到 Go 后端连到本地代理端口，以及日志里没有 `i/o timeout`。
5. **不要为了兼容插件而在默认脚本里加命令行开关**。默认必须保持"零额外参数"。CDP 开关属于**用户按需自开**的选项，理由见 §1.1。

---

## 1. 问题模型（理解这个才不会改错地方）

Antigravity 有两层网络栈：

| 层 | 进程 | 代理来源 |
|---|---|---|
| Electron 外壳 | `Antigravity.exe` | Chromium 读 Windows 系统代理注册表 |
| **Go 后端（关键）** | `<install>\resources\bin\language_server.exe` | `net/http.ProxyFromEnvironment` → **只读环境变量** |

- Go **不读** Windows 系统代理注册表。所以"Clash 开了系统代理"对 AI 请求无效。
- 环境变量是唯一能送进 Go 进程的通道。
- 机制依赖：Windows `CreateProcess` 让子进程继承父进程环境块 → `language_server.exe` 拿到 `HTTPS_PROXY`。

如果你看到用户说"AI 连不上但界面正常"，就是这个原因。

---

## 1.1 已知局限：与 CDP 注入类插件互斥（默认行为）

有一类插件不改安装包，而是通过 **Chrome DevTools Protocol** 在运行时往界面注入 JS/CSS（主题、侧边栏增强等）。
它们要求宿主启动时带 `--remote-debugging-port=0`；Antigravity v2.33.0+ 已把它改成显式 opt-in。
这类插件通常**改写用户的快捷方式**来加这个参数（例：[Obsidian Prism](https://github.com/RMvdesi/obsidian-prism)，
它会写 `%APPDATA%\...\Startup\*.lnk` 并在应用更新后自动恢复 `Antigravity.lnk` 上的参数）。

**本启动器不读快捷方式，所以插件的参数进不来**，默认结果是"代理生效、插件失效"。

这是**设计取舍，不是缺陷**。原则 1 要求不碰用户文件；用户要两者兼得，得自己改一行：

```vbs
WSH.Run """" & appPath & """ --remote-debugging-port=0", 1, False
```

### 为什么默认不开（不要"顺手帮忙"加进去）

| 开了 | 后果 |
|---|---|
| 好 | 插件能挂载，代理同时生效 |
| 坏 | Antigravity 会在 127.0.0.1 上开一个调试端口；攻击面变大；**不需要插件的用户被强加了一个他们没要的开关** |

所以：**默认不加，README 里写清楚怎么加、加了有什么代价**。不要把它做成"自动检测到插件就加"——
那会让行为随环境漂移，难以复现问题。

### 若要验证改动是否两者都成立

```powershell
Get-CimInstance Win32_Process -Filter "Name='Antigravity.exe'" |
  Where-Object { $_.CommandLine -notmatch '--type=' } |
  Select-Object -ExpandProperty CommandLine      # 应能看到 --remote-debugging-port=0
Get-Content "$env:APPDATA\Antigravity\DevToolsActivePort"   # 第一行是端口
$ls = (Get-Process language_server -ErrorAction SilentlyContinue).Id
netstat -ano | Select-String ESTABLISHED | Select-String " $ls$"   # 应能看到本地代理端口
```

---

## 2. 新环境接手：怎么定位

### 2.1 找到应用和后端

```powershell
# 应用位置（候选）
Get-Process Antigravity -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Path
# 或
Get-ChildItem "$env:LOCALAPPDATA\Programs\antigravity\Antigravity.exe" -ErrorAction SilentlyContinue

# 确认后端是 Go 写的（能搜到这个字符串就是 Go + net/http）
findstr /C:"ProxyFromEnvironment" "C:\path\to\resources\bin\language_server.exe"
```

应用版本可从 `%APPDATA%\Antigravity\logs\main.log` 里 `override_ide_version X.Y.Z` 找到。
用户数据目录是 `%APPDATA%\Antigravity\`（不是安装目录）。

### 2.2 找到本地代理端口

```powershell
# Clash Verge Rev
Select-String -Path "$env:APPDATA\io.github.clash-verge-rev.clash-verge-rev\verge.yaml" -Pattern 'verge_mixed_port'
# 系统代理
Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -Name ProxyServer
```

VBS 已经按优先级自动探测这些来源，通常不需要你手动找。

---

## 3. 修改脚本时的约束

| 文件 | 允许改 | 约束 |
|---|---|---|
| `launch-antigravity.vbs` | ✅ 主文件 | **纯 ASCII**；保持"不修改用户文件"的原则；**默认不得附带命令行开关**（CDP 开关只是用户自选项） |
| `README.md` | ✅ | UTF-8；不含本机隐私信息；改动指引要写清代价 |
| `AGENTS.md` | ✅ | 同上 |
| `LICENSE` | ⚠️ | MIT，一般不动 |

### 编码检查（改完必做）

```bash
# VBS 必须是纯 ASCII
python -c "raw=open('launch-antigravity.vbs','rb').read(); print('non-ascii:', sum(b>127 for b in raw))"
# 期望输出: non-ascii: 0

# VBS 语法预检（无输出=OK）
cscript //nologo //X launch-antigravity.vbs
```

---

## 4. 验证流程（改完必跑）

```powershell
# 1. 彻底退出旧实例（有单实例锁，不退出的话新启动只是唤醒旧进程，环境变量不生效）
Get-Process Antigravity,language_server -ErrorAction SilentlyContinue | Stop-Process -Force

# 2. 双击 VBS（或命令行等价调用）
Start-Process -FilePath "$PWD\launch-antigravity.vbs"

# 3. 等 15 秒，检查 Go 后端出站连接
Start-Sleep 15
$ls = (Get-Process language_server -ErrorAction SilentlyContinue).Id
netstat -ano | Select-String ESTABLISHED | Select-String " $ls$"
# ✅ 看到 > 127.0.0.1:<代理端口> ESTABLISHED
# ❌ 没有，或出现 SYN_SENT / 直连外部 IP
```

日志复核：

```powershell
Select-String -Path "$env:APPDATA\Antigravity\logs\language_server.log" `
  -Pattern "i/o timeout|no such host|getaddrinfow|deadline exceeded"
# ✅ 0 条
```

> 日志里的 `[RemoteControl] Resolved proxyServerURL: ""` 是无关输出，不是故障。

---

## 5. 常见变化如何应对

| 变化 | 应对 |
|---|---|
| Antigravity 更新 | VBS 方案不受影响（不改快捷方式），**无需修复** |
| 换了代理软件/端口 | 用 `ANTIGRAVITY_PROXY` 显式指定，或在 VBS 的端口探测链里加一种来源 |
| 应用换安装位置 | 用 `ANTIGRAVITY_PATH` 显式指定，或在 `FindApp()` 候选里加 |
| Go 后端改名/拆分 | 确认新二进制是否也用 `net/http`；是则环境变量方案继续有效 |
| 用户不是中文 Windows | VBS 纯 ASCII 依然安全；编码约束只在你加中文注释时才相关 |
| 用户装了 CDP 注入类插件 | **不要改默认脚本**。指向 README 的「局限性」一节，让用户自己决定是否加 `--remote-debugging-port=0` |
| 用户说"插件不生效/总弹重启提示" | 同上。这是默认取舍，不是 bug；不要试图"自动检测插件" |
| 用户说"快捷方式参数被改回去了" | 是插件在维护它（例如 Obsidian Prism 会在更新后自动恢复）。与 VBS 无关，从 VBS 启动不受影响 |

---

## 6. 这个仓库里有什么

```
launch-antigravity.vbs        ← 唯一主文件，双击即用
README.md                     ← 用户文档
AGENTS.md                     ← 本文件
LICENSE                       ← MIT 许可证
```

**整个仓库只有一个脚本**，不要在接手时重新引入改快捷方式/写注册表的方案。

---

## 7. 排错清单

1. VBS 报"未结束的字符串常量" → VBS 里混入了非 ASCII 字符，改回纯 ASCII。
2. "Antigravity.exe not found" → 设 `ANTIGRAVITY_PATH`，或检查 `FindApp()` 候选。
3. 启动后 AI 超时 → 检查代理软件是否在跑、端口是否正确（`ANTIGRAVITY_PROXY`）、旧实例是否彻底退出。
4. netstat 没有 7897 连接 → Go 进程没拿到环境变量，确认是从 VBS 启动而非直接双击 exe。
5. 规则不匹配 → 检查代理软件的 rule，确保 `googleapis.com`、`google.com`、`.run.app` 走代理（或兜底 MATCH 是代理）。

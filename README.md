# Antigravity Proxy Launcher

让 Antigravity 在**不开 TUN、不开全局模式**的前提下走本地代理（Clash Verge Rev / Clash / mihomo 等）。

**核心特点：不改你的任何文件。** 不替换快捷方式、不写注册表、不设全局环境变量。只是一个"带代理环境变量启动"的启动器——**双击 VBS 即可**。

---

## 为什么需要它

Antigravity 是「Electron 外壳 + Go 后端」的双层结构，两层对代理的处理方式完全不同：

| 层 | 进程 | 怎么读代理 | 只开系统代理时 |
|---|---|---|---|
| Electron 外壳<br>（界面、登录、自动更新） | `Antigravity.exe` | Chromium 读 **Windows 系统代理注册表** | 正常 |
| Go 后端<br>（AI 对话、模型调用） | `resources\bin\language_server.exe` | Go 的 `net/http.ProxyFromEnvironment`，**只读环境变量** | 直连，超时 |

**关键事实：Go 标准库不读 Windows 系统代理注册表。** 所以你在 Clash 里勾了「系统代理」，只覆盖了界面那一半；真正发 AI 请求的 Go 进程依然是裸连，访问 Google IP 会一路超时。

典型报错（`%APPDATA%\Antigravity\logs\language_server.log`）：

```
dial tcp ...:443: i/o timeout
lookup daily-cloudcode-pa.googleapis.com: getaddrinfow: ...
Get "https://aicode.googleapis.com/v1alpha:fetchConfig": context deadline exceeded
```

唯一解法：**用环境变量把代理递进 Go 进程**。本启动器就是做这件事的。

### 为什么不用"全局环境变量"（setx）

`setx HTTP_PROXY ... /M` 之类会让机器上**所有**程序都走代理，副作用大。本方案只用进程级环境变量，随进程结束自动消失，影响范围仅限 Antigravity 及其子进程。

---

## 用法

### 1. 前置条件

- Windows 系统
- Antigravity 已安装（任意位置）
- 本地代理软件在运行，且开启了 **HTTP 混合端口 / HTTP 代理端口**（Clash 默认 7890，Clash Verge Rev 默认常为 7897）

Clash 侧设置：

- 系统代理：随便（本方案不依赖它，但开着也无妨）
- TUN 模式：**不需要**
- 全局模式：**不需要**，rule 模式即可（只要目标域名命中代理规则）

### 2. 启动

**双击 `launch-antigravity.vbs`** 即可。

- `.vbs` 不需要命令行，双击会用 `WScript.exe` 静默运行，无黑窗
- 它自己找到 Antigravity、自己探测代理端口、注入环境变量、启动应用
- 不用改任何快捷方式，也不用管开始菜单里的入口是不是被更新还原了

### 3. 验证是否生效

启动等 15 秒，用 PowerShell 检查 Go 后端的出站连接：

```powershell
$ls = (Get-Process language_server -ErrorAction SilentlyContinue).Id
netstat -ano | Select-String ESTABLISHED | Select-String " $ls$"
```

看到 `127.0.0.1:xxxxx -> 127.0.0.1:<你的代理端口> ESTABLISHED` 就说明通了。

---

## 它做了什么

```
launch-antigravity.vbs
   │
   ├─ 1. 找 Antigravity.exe
   │      ANTIGRAVITY_PATH 环境变量 → %LOCALAPPDATA%\Programs\antigravity
   │      → Program Files → PATH → 注册表 App Paths
   │
   ├─ 2. 探测代理端口
   │      ANTIGRAVITY_PROXY 环境变量 → Clash Verge 的 verge.yaml / config.yaml
   │      → Windows 系统代理注册表 → 兜底 7897
   │
   ├─ 3. 只改当前进程的环境块（WSH Environment("PROCESS")）
   │      HTTP_PROXY / HTTPS_PROXY / ALL_PROXY = http://127.0.0.1:<端口>
   │      NO_PROXY = localhost,127.0.0.1,::1,0.0.0.0,*.local
   │
   └─ 4. 启动 Antigravity.exe（子进程继承环境块 → Go 后端继承到代理）
```

**关键机制**：Windows 的 `CreateProcess` 会让子进程复制父进程的环境块。所以 WSH 进程里设的变量，会一路传到 `language_server.exe`。没有 hook、没有 DLL 注入、没有写注册表、没有碰任何快捷方式。

### 覆盖的变量

| 变量 | 值 | 作用 |
|---|---|---|
| `HTTP_PROXY` | `http://127.0.0.1:<端口>` | Go 的 `ProxyFromEnvironment` 读取 |
| `HTTPS_PROXY` | 同上 | HTTPS 请求走代理 |
| `ALL_PROXY` | 同上 | 部分库读这个 |
| `NO_PROXY` | `localhost,127.0.0.1,::1,0.0.0.0,*.local` | 本地回环不走代理 |

> 关于 `NO_PROXY`：Go 对 loopback 有硬编码绕过，但显式保留可以给 Node/其他组件兜底，也让意图可读。保留它没坏处。

### 自动探测的端口来源（优先级从高到低）

1. `ANTIGRAVITY_PROXY` 环境变量，例如 `http://127.0.0.1:7897`
2. Clash Verge Rev 配置 `%APPDATA%\io.github.clash-verge-rev.clash-verge-rev\verge.yaml` 的 `verge_mixed_port`
3. 同目录 `config.yaml` 的 `mixed-port`
4. Windows 系统代理 `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings\ProxyServer`
5. 兜底 `7897`

如果你用的不是 Clash Verge（端口不同），用环境变量显式指定即可：

```powershell
# PowerShell 里临时指定后启动
$env:ANTIGRAVITY_PROXY = "http://127.0.0.1:10809"
& "E:\path\to\Antigravity_Proxy\launch-antigravity.vbs"
```

---

## 手动覆盖

| 场景 | 方法 |
|---|---|
| 应用装在奇怪的位置，脚本找不到 | 设 `ANTIGRAVITY_PATH` 为 `Antigravity.exe` 的完整路径 |
| 代理端口不在上面几种来源里 | 设 `ANTIGRAVITY_PROXY` 为完整代理 URL |
| 想临时禁用代理 | 直接运行原始的 `Antigravity.exe` |

这些覆盖都是**进程级环境变量**，不会污染系统。

---

## 局限性：与 UI 注入类插件不能自动共存

**这不是 bug，是本方案"不碰你的文件"这条设计的必然代价。你需要知道它，并在需要时自己改一行。**

Antigravity 的"启动入口"和"代理入口"是两条路：

- **代理**只认**环境变量**，而环境变量只有在**父进程**里设好、由子进程继承才有效。
- **本启动器**的做法是：自己在 VBS 进程里设好变量，再 `WSH.Run` 直接拉起 `Antigravity.exe`。
- 它**不读取、也不修改**你的开始菜单 / 桌面 / 任务栏快捷方式。

于是出现一个分界：**只有"从本启动器启动的实例"才带代理。**

### 什么样的插件会受影响

有些插件不改安装包，而是**通过 Chrome DevTools Protocol（CDP）在运行时往界面里注入 JS/CSS**（主题美化、侧边栏增强、翻译栏之类）。它们的工作前提是宿主进程启动时带了调试端口开关：

```
--remote-debugging-port=0
```

Antigravity v2.33.0+ 把这个桥接改成了**显式 opt-in**：不带这个参数就不开端口，插件也就挂不上。

这类插件通常的做法是**改写你的 Antigravity 快捷方式**，往 `.lnk` 的 Arguments 里加这个参数（并在应用更新覆盖快捷方式后自动恢复）。举个已知例子：[Obsidian Prism](https://github.com/RMvdesi/obsidian-prism)。

结果就是典型的"二选一"：

| 启动入口 | 代理 | 插件界面 |
|---|---|---|
| 快捷方式（被插件改过） | ❌ 没有环境变量 | ✅ 有 CDP 端口 |
| 本启动器（默认） | ✅ 有环境变量 | ❌ 没有 CDP 端口 |

**本启动器默认不传任何命令行开关**，所以默认行为是"代理优先，插件失效"。

### 想两者兼得：自己改一行

因为你从 VBS 启动，快捷方式根本不被读取，所以插件的参数没机会生效。解法是在**启动命令行**里补上这个开关——不是去改快捷方式，只是附加一个参数。

打开 `launch-antigravity.vbs`，找到这一句（在"4. launch"附近）：

```vbs
WSH.Run """" & appPath & """", 1, False
```

改成（注意：`--remote-debugging-port=0` 要写在**右边那个引号的外面**）：

```vbs
WSH.Run """" & appPath & """ --remote-debugging-port=0", 1, False
```

一字之差就会出问题。对比一下两者实际构造出的命令行：

```vbs
' ✅ 正确：参数留在引号外面
WSH.Run """" & appPath & """ --remote-debugging-port=0", 1, False
'   → "C:\...\Antigravity.exe" --remote-debugging-port=0      （路径一个参数，开关另一个参数）

' ❌ 错误：参数被塞进了引号里面
WSH.Run """" & appPath & " --remote-debugging-port=0""", 1, False
'   → "C:\...\Antigravity.exe --remote-debugging-port=0"      （整个被当成一个路径 → 找不到 exe）
```

第二种写法**语法能通过**，但运行时会因为"exe 路径里包含空格和参数"而启动失败——所以只做语法检查是不够的，要看进程真的起来了。

保存后双击即可。这样一次启动同时满足：环境变量（代理）+ CDP 端口（插件）。

改完先做个语法预检（不启动应用，只验证能不能被解析）：

```bash
python - <<'PY'
s = open('launch-antigravity.vbs','rb').read().decode('ascii')
i = s.find('Option Explicit') + len('Option Explicit')
open('_chk.vbs','w',encoding='ascii',newline='').write(s[:i] + '\r\nWScript.Quit 0\r\n' + s[i:])
PY
cscript //nologo _chk.vbs   # 无输出 = 语法 OK
rm -f _chk.vbs
```

> 注意：请保持整个 `.vbs` 为**纯 ASCII**（见下面的编码约定）。上面这行不含非 ASCII 字符，直接替换是安全的。
> 也不要改换行符为 LF——仓库的 `.gitattributes` 会把 `.vbs` 检出为 CRLF，手动改时保持 CRLF 即可。

### 改完后怎么验证

```powershell
# 1. 主进程命令行应带开关
Get-CimInstance Win32_Process -Filter "Name='Antigravity.exe'" |
  Where-Object { $_.CommandLine -notmatch '--type=' } |
  Select-Object -ExpandProperty CommandLine

# 2. 端口发布文件应出现（第一行是端口号）
Get-Content "$env:APPDATA\Antigravity\DevToolsActivePort"

# 3. 代理仍然生效：Go 后端应有连到本地代理端口的连接
$ls = (Get-Process language_server -ErrorAction SilentlyContinue).Id
netstat -ano | Select-String ESTABLISHED | Select-String " $ls$"
```

三者都满足，就说明代理和插件都在工作。

### 反过来：加了这个参数有没有副作用

需要你自己权衡：

- 它会让 Antigravity 在 `127.0.0.1` 上开一个**临时调试端口**（端口随机，绑定回环，非全网监听）。
- 该端口只对本机可访问，配合 Antigravity 自己生成的 token 文件使用。
- 如果你不需要任何 CDP 插件，**保持默认（不传）即可**，攻击面更小。

本方案不替你做这个决定，也不在默认配置里替你开启。

---

## 文件说明

```
antigravity-proxy-launcher/
├── launch-antigravity.vbs   # 主启动器（双击这个）★
├── README.md                # 本文件
├── AGENTS.md                # 给后续 AI agent 的接手指南
└── LICENSE                  # MIT 许可证
```

**整个项目只有一个脚本：`launch-antigravity.vbs`。** 双击它即可，不需要替换快捷方式、不需要命令行、不需要改任何系统设置。

---

## 编码约定（改脚本前必看）

`launch-antigravity.vbs` 必须保持**纯 ASCII**。

原因：中文 Windows 上 `cscript.exe` / `wscript.exe` 按 ANSI/GBK 解析 `.vbs`，UTF-8 中文注释会被错误解析，报「未结束的字符串常量」。中文说明请写在 Markdown 里，不要塞进 `.vbs`。

---

## 常见问题

| 现象 | 原因 / 处理 |
|---|---|
| 双击后没反应 | 检查 Antigravity 是否装了；设 `ANTIGRAVITY_PATH` 显式指定 |
| 报 "Antigravity.exe not found" | 应用不在标准位置，用 `ANTIGRAVITY_PATH` 指定完整路径 |
| AI 仍超时 | ① 确认代理软件在跑；② 端口对不对（用 `ANTIGRAVITY_PROXY` 显式指定）；③ 目标域名是否命中代理规则 |
| 提示端口未在监听 | 代理软件没启动，先启动它 |
| 装了界面美化插件，用本启动器时插件不生效 | 预期行为。见「局限性：与 UI 注入类插件不能自动共存」一节，自己加 `--remote-debugging-port=0` |
| 插件每次启动都弹「是否重启 Antigravity」 | 它检测到进程没有 CDP 端口。加参数即可，或直接选"否" |
| 快捷方式里的参数被改回去了 | 是插件在维护它（应用更新覆盖后会自动恢复）。与本启动器无关，从 VBS 启动不受影响 |

---

## 许可

MIT（可按需修改）。

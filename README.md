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

---

## 许可

MIT（可按需修改）。

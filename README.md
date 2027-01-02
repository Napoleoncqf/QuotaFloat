# QuotaFloat · 额度悬浮窗

在 macOS 和 Windows 桌面查看多个 AI 编程工具的剩余额度和重置时间。两个版本都独立运行，无需启动 Orca。

| 平台 | 下载 | 运行环境 |
|---|---|---|
| Mac | **[macOS 通用版](https://github.com/Napoleoncqf/QuotaFloat/releases/latest/download/QuotaFloat-macOS-universal.zip)** | macOS 13 及以上，Apple 芯片和 Intel |
| Windows | **[Windows x64 便携版](https://github.com/Napoleoncqf/QuotaFloat/releases/latest/download/QuotaFloat-windows-x64.zip)** | Windows 11 x64，.NET Framework 4.8 系列 |

[发布说明和 SHA-256 校验值](https://github.com/Napoleoncqf/QuotaFloat/releases/latest)

## Mac

![Mac 悬浮条，使用模拟额度](docs/mac-compact.png)

![Mac 面板和 Kimi 周期明细，使用模拟额度](docs/mac-details.png)

1. 解压下载的 ZIP，将 `QuotaFloat.app` 拖到「应用程序」并打开。应用在菜单栏运行，不占用程序坞。
2. 点击屏幕右下角的悬浮条展开，点击账户查看各周期额度和重置时间。拖动左侧四个点可以移动窗口。
3. 点击面板的「设置」或菜单栏仪表图标，可切换置顶、选择账户、调整刷新间隔、开启登录启动或退出。

此版本未经 Apple 公证，首次打开时 macOS 可能阻止运行。请核对下载来源及校验值，参阅 [Apple 的安全说明](https://support.apple.com/zh-cn/102445)。

### Mac 账户与隐私

- 在对应客户端登录。Codex 使用本机 CLI 或「应用程序」目录里的 Codex，Antigravity 使用 `agy usage --json`。支持 Homebrew 默认路径、`~/.local/bin`、`~/.gemini/bin` 等常用目录。
- MiniMax 国内版、Kimi 和 Claude 读取本机 CLI 登录状态，向对应服务的 HTTPS 额度接口查询。MiniMax 和 Claude 使用钥匙串时，需点击对应账户发起授权。
- **Kimi Code 自动续期**。v1.1.1 起，当 `~/.kimi-code` 中的短期令牌已过期或额度接口返回 401 时，优先复用客户端刚更新的登录状态。若仍需续期，调用本机现有的 ai-team 单项额度检查，由 Kimi Code 的 `/usage` 处理续期，再读回新状态并请求额度。每轮最多尝试一次。403、限流和网络错误不会触发续期。
- 续期需要 `~/.local/share/ai-team/venv/bin/python3`、`~/.agents/skills/ai-team/scripts/quota.py` 和已配置的 Kimi Code CLI。安装包不附带这些工具。缺少工具或仍在使用旧版 `~/.kimi` 时，可在 Kimi Code 里执行 `/usage` 再点刷新。如果客户端也提示登录，请在客户端重新授权。
- Grok Build（原 Cursor 桌面端）使用独立的 WebKit 登录窗口，点「连接账户」后启用。登录仍打开 `cursor.com/dashboard`；若页面跳到 `grok.com/dashboard`，会在该站点读取额度。`cursor.com` 使用 `/api/usage-summary`，`grok.com` 优先使用 `/dashboard/api/usage-summary`。菜单中的停止查询会关闭自动刷新，保留网页登录状态。已保存的账户开关和 `cursor.connected` 偏好继续有效。
- 偏好存放在当前用户的 UserDefaults 中。悬浮窗不保存令牌副本或额度历史。GitHub 构建测试只使用模拟数据。另已在 Mac 实机验证 MiniMax、Antigravity、Kimi Code 和 Codex 的额度查询。Grok Build 和 Claude 尚未验证登录后的读数。

### 从源码构建 Mac 版

安装 Xcode 命令行工具后，在仓库根目录运行 `bash macos/build.sh --test`。输出为 `dist/QuotaFloat-macOS-universal.zip` 和对应的校验文件。测试包含六项额度解析、两种 CLI 模拟交互与原生界面渲染。

## Windows

![收起时显示各账户的剩余额度](docs/compact.png)

![展开后显示账户、剩余比例与重置倒计时](docs/open.png)

以上预览使用模拟数据。

### 快速开始

1. 下载上方的 ZIP，在 Windows 11 x64 上将它完整解压到固定文件夹。
2. 双击 `QuotaFloat.exe`，保留同目录的 DLL 文件。无需安装 Orca、PowerShell 7 或 .NET SDK。
3. 在对应的 CLI 中登录需要查看的账户。Cursor 可在悬浮窗中点「连接账户」。右键「显示账户」可隐藏不用的服务。

运行需要 .NET Framework 4.8 系列。连接 Cursor 还需要 Microsoft Edge WebView2 Runtime。便携版未做代码签名，下载后可用 `Get-FileHash .\QuotaFloat-windows-x64.zip -Algorithm SHA256` 与发布页的校验值核对。

### 从源码构建

开发者可使用 PowerShell 7 在项目目录构建。打包时运行 `./package.ps1`，输出位于 `dist/`。

```powershell
git.exe clone https://github.com/Napoleoncqf/QuotaFloat.git
Set-Location QuotaFloat
./build.ps1
Start-Process ./bin/QuotaFloat.exe
```

首次构建从 NuGet 获取固定版本的 Microsoft.Web.WebView2 并核对 SHA-256。请保留 `bin` 中的运行库与许可文件。再次构建前，先从托盘退出运行中的悬浮窗。

### 使用

第一次启动在主屏右下角，默认置顶，每 5 分钟查询一次。

- 拖动悬浮条移动，单击展开。收起时优先显示已取得读数的账户。
- 展开后单击账户查看各周期剩余比例和本地重置时间。表头从左到右可以刷新、切换置顶、收起。
- 默认显示可用周期中剩余比例最低的一项。剩余不超过 20% 时标红。刷新失败时旧读数变灰，收起时用橙点标记，悬停可看错误和上次成功的时间。
- 右键可选账户、刷新间隔、开机启动、隐藏或退出。单击托盘图标可重新显示。再次启动只唤起已有窗口。

### 数据来源

| 账户 | 查询方式 | 需要登录时 |
|---|---|---|
| MiniMax | 国内 MiniMax Code 的 Token Plan 额度，按 5 小时和每周计算 | 在 mcode 登录 |
| Antigravity | 本机 agy 的 usage --json，选取 Gemini Models | 在 agy 登录 |
| Kimi | Kimi Code 的 usages，包含 5 小时、月度总量和月度代码等已提供的窗口 | 在 Kimi Code 登录 |
| Codex | 本机 codex app-server 的 account/rateLimits/read | 在 Codex 中用 ChatGPT 登录 |
| Cursor | 点「连接账户」后使用独立的 WebView2 登录 Cursor 官网。连接成功后每 30 分钟查一次，手动刷新不受此间隔限制 | 需单独登录，未连接时不启动 WebView2 |
| Claude | Claude Code OAuth 的 5 小时和每周用量 | 在 Claude Code 中重新登录 |

MiniMax、Kimi、Claude 直接使用当前 Windows 用户对应 CLI 的本地登录状态，请求各自固定的 HTTPS 额度接口。不会将账户令牌写进配置或日志。Kimi 和 MiniMax 的短期令牌到期后，若本机已有 `~/.local/share/ai-team/venv` 和 `~/.agents/skills/ai-team/scripts/quota.py`，按需调用其单项状态检查，让对应 CLI 处理登录续期。不会派发模型任务。CLI 可能会更新自身的登录状态和缓存。

显示偏好在 `%LOCALAPPDATA%\QuotaFloat\display.json`。Cursor 的独立网页登录资料由 WebView2 保存在同目录的 CursorWeb。右键停止自动查询只停用轮询，保留网页登录资料。开机启动默认关闭，启用时仅写入当前用户的 Run 项。

开发时已实测 MiniMax、Antigravity、Kimi 和 Codex 的额度查询。Cursor 和 Claude 的已登录查询尚未完成实测。各服务的接口和本地登录格式可能随客户端版本变化。

### 验证

以下测试使用模拟数据，预览图写入 `.agent/work/QF01/demo/`。

```powershell
./build.ps1 -Test
./bin/Check.exe demo
```

`./bin/Check.exe live` 访问真实额度服务并渲染测试图，要求 MiniMax、Antigravity、Kimi 和 Codex 均可查询。`./bin/Check.exe renew` 依赖上文提到的可选 ai-team 环境，单独验证两个 CLI 的内置状态命令。`./bin/Check.exe cursor` 只适合尚未建立 CursorWeb 资料的环境，用于验证未登录分支。启动正式程序、保持默认六项且收起后，可运行 `./tests/Window.ps1 -Refresh` 检查实际窗口的展开、刷新、明细和收起。过程图位于 `.agent/work/QF01/`，可能含有真实额度，请勿公开。

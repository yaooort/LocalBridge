<div align="center">
  <img src="docs/images/app-icon.png" width="84" height="84" alt="LocalBridge 图标" />
  <h1>LocalBridge</h1>
  <p><strong>让远程服务器上的程序通过你的 Mac 或 Windows 电脑访问网站和 API。</strong></p>
  <p>macOS 14+ · Windows 10 1809+ · SSH · SOCKS5 / HTTP</p>
  <p><a href="https://github.com/yaooort/LocalBridge/releases/download/v1.0.3/LocalBridge-1.0.3-universal.dmg"><strong>下载 Mac 版 1.0.3（DMG，1.1 MB）</strong></a> · <a href="https://github.com/yaooort/LocalBridge/releases/tag/v1.0.3">版本说明</a> · <a href="https://github.com/yaooort/LocalBridge/releases/download/v1.0.3/LocalBridge-1.0.3-universal.dmg.sha256">SHA-256</a></p>
  <p><a href="https://github.com/yaooort/LocalBridge/releases/download/v1.0.3-windows/LocalBridge-1.0.3-windows-amd64.exe"><strong>下载 Windows 版 1.0.3（x64，12.2 MB）</strong></a> · <a href="https://github.com/yaooort/LocalBridge/releases/download/v1.0.3-windows/LocalBridge-1.0.3-windows-arm64.exe">ARM64</a> · <a href="https://github.com/yaooort/LocalBridge/releases/tag/v1.0.3-windows">版本说明与 SHA-256</a></p>
  <p><strong>简体中文</strong> · <a href="README.en.md">English</a></p>
  <p><a href="#start">快速开始</a> · <a href="#python">Python 示例</a> · <a href="#troubleshooting">常见问题</a> · <a href="#development">开发与测试</a></p>
</div>

服务器上的脚本需要从办公室或家里的网络访问 API 时，打开 Mac 菜单栏里的 LocalBridge，连上服务器，再把代理地址填进脚本。只有使用该代理的请求会经过 Mac，服务器的其他流量保持原有路由。

<table>
  <tr>
    <td width="50%"><a href="docs/images/connection.png"><img src="docs/images/connection.png" alt="连接设置，填写 SSH 服务器并选择 Mac 网络或本机代理" /></a></td>
    <td width="50%"><a href="docs/images/usage.png"><img src="docs/images/usage.png" alt="使用方法，根据所选端口和协议生成 Python 示例" /></a></td>
  </tr>
  <tr>
    <td align="center"><strong>连接设置</strong><br />选择网络出口，管理自动重连</td>
    <td align="center"><strong>使用方法</strong><br />复制当前配置对应的 Python 和 curl 示例</td>
  </tr>
</table>

本页以 Mac 版为例。Windows 版的系统要求、使用方法和构建步骤见 [Windows 说明](windows/README.md)。

## 工作原理

Mac 主动通过系统自带的 [OpenSSH 远程转发](https://man.openbsd.org/ssh.1#R)连接服务器。服务器上的程序随后按下面的路径发出请求。

```text
服务器上的程序 → 127.0.0.1:18080 → SSH 隧道 → Mac 直接联网或使用本机代理 → 目标网站
```

Mac 无需公网 IP 或路由器端口映射。服务器只需允许 SSH 远程端口转发，无需另装中转服务或对公网开放代理端口。

<a id="start"></a>

## 快速开始

### 1. 在 Mac 上安装

[下载 LocalBridge 1.0.3 通用安装包](https://github.com/yaooort/LocalBridge/releases/download/v1.0.3/LocalBridge-1.0.3-universal.dmg)。打开 DMG，把 `LocalBridge.app` 拖到「应用程序」文件夹，再从那里打开。支持 macOS 14 或更高版本，Apple Silicon 与 Intel 共用同一个安装包。

镜像内的应用已通过 Developer ID 签名和 Apple 公证。安装无需 Xcode。需要自行编译时，请看[开发与测试](#development)。

<details>
<summary>如何核对下载文件的 SHA-256</summary>

将 [SHA-256 校验文件](https://github.com/yaooort/LocalBridge/releases/download/v1.0.3/LocalBridge-1.0.3-universal.dmg.sha256)与 DMG 保存到同一个目录。在该目录打开终端并运行以下命令。

```bash
shasum -a 256 -c LocalBridge-1.0.3-universal.dmg.sha256
```

输出文件名和 `OK` 表示校验通过。

</details>

### 2. 在 Mac 上连接服务器

1. 在「连接设置」中填写服务器地址、用户名和 SSH 端口。界面预填 `root` 和 `22`，可改用允许远程转发的普通账号。使用 `~/.ssh/config` 中的别名时，清空用户名和端口即可沿用别名配置。
2. 输入登录密码，或留空使用 SSH agent、密钥或弹窗认证。也可以在「高级选项」中选择私钥文件。首次连接时，请先向服务器管理员核对主机指纹。
3. 选择网络出口，点击「启动连接」。看到「网络桥接运行中」后，复制右侧的「服务器代理地址」，或切换到「使用方法」复制完整示例。

| 网络出口 | Mac 上的设置 | 服务器使用的代理地址（默认端口） |
| --- | --- | --- |
| Mac 本机网络 | 直接联网，无需其他代理软件 | `socks5h://127.0.0.1:18080` |
| 本机已有代理 · HTTP | 填写本机代理的 HTTP 端口 | `http://127.0.0.1:18080` |
| 本机已有代理 · SOCKS5 | 填写本机代理的 SOCKS5 端口 | `socks5h://127.0.0.1:18080` |

使用 Clash、Surge 等软件时，按软件实际监听的协议和端口填写。例如 Mac 的 HTTP 代理监听 `7890`，服务器上的脚本仍连接 `18080`。若修改了「服务器代理端口」，请同步更新示例。

### 3. 在服务器上验证出口

在**服务器终端**执行下面的命令。使用 HTTP 代理时，把 `socks5h://` 改为 `http://`。

```bash
curl --fail --show-error --silent --max-time 20 --noproxy "" \
  --proxy socks5h://127.0.0.1:18080 https://httpbin.org/ip
```

返回的 `origin` 是目标网站看到的出口 IP。可以在 Mac 上用相同的联网方式访问同一地址，对比结果。示例会请求第三方服务 httpbin，也可以换成自己的测试地址。

<a id="python"></a>

## 在服务器上使用 Python

在运行脚本的 Python 虚拟环境中安装 [Requests 的 SOCKS 支持](https://requests.readthedocs.io/en/latest/user/advanced/#socks)。

```bash
python3 -m pip install 'requests[socks]'
```

```python
import requests

proxy = "socks5h://127.0.0.1:18080"
response = requests.get(
    "https://httpbin.org/ip",
    proxies={"http": proxy, "https": proxy},
    timeout=30,
)
response.raise_for_status()
print(response.json()["origin"])
```

`socks5h` 把目标域名交给代理端解析。使用本机 HTTP 代理时，将 `proxy` 改为 `"http://127.0.0.1:18080"`，访问 HTTPS 网站时也沿用这个代理地址。

## 连接管理与访问范围

- **后台运行**　关闭窗口会保留连接。从菜单栏可以重新打开窗口、停止连接或退出。Mac 休眠时连接暂停，唤醒后应用会尝试恢复。
- **自动重连**　网络故障后按 3、6、12、24、30 秒间隔重试，之后每 30 秒重试。认证失败、指纹异常或端口冲突时会停止重试，请查看「运行日志」。
- **登录与密码**　「登录时启动」和「启动后自动连接」可分别设置。预填密码只在本次运行期间保留，退出后需要重新输入。无人值守连接可使用 SSH 密钥和 SSH agent。
- **谁能使用代理**　应用请求监听服务器的 `127.0.0.1`。建议使用受信任的服务器，保留 OpenSSH 的 [`GatewayPorts no`](https://man.openbsd.org/sshd_config.5#GatewayPorts)。`GatewayPorts yes` 会强制监听所有接口。即使仅监听回环地址，同一台服务器上的其他进程也可能通过该端口访问 Mac 能连接的网络。

<a id="troubleshooting"></a>

## 常见问题

| 现象 | 检查方法 |
| --- | --- |
| 能登录 SSH，但启动连接失败 | 确认账号允许远程 TCP 转发。若 `18080` 被占用，可改用 `18081` 等未占用端口，支持范围为 `1024–65535`。 |
| 显示运行中，请求仍失败 | 运行中表示 SSH 已建立监听。先运行上面的 curl 命令，再检查 Mac 能否访问目标、代理软件是否运行，以及 HTTP / SOCKS5 协议和端口是否匹配。 |
| 宿主机能用，Docker 容器里连不上 | 容器里的 `127.0.0.1` 通常指向容器自身。先在宿主机验证，再根据容器网络配置访问宿主机。避免将代理直接开放到公网。 |
| 登录 Mac 后没有自动连接 | 检查两个启动开关、系统登录项权限及 SSH agent 是否已加载密钥。预填密码不会跨应用重启保存。 |

<a id="development"></a>

## 开发与测试

Windows 版使用 Go 与 WebView2，构建和测试方法见 [Windows 说明](windows/README.md#开发)。以下为 Mac 版。

项目使用 SwiftUI、AppKit 和 Swift Package Manager，无第三方 Swift 依赖。请安装含 Swift 5.9 或更新版本的 Xcode 或 Command Line Tools。

```bash
git clone https://github.com/yaooort/LocalBridge.git
cd LocalBridge
./Scripts/build.sh
open dist/LocalBridge.app
```

构建脚本会生成本地签名的通用应用，包含主程序、SSH 认证助手和图标。可以用 Xcode 打开 [Package.swift](Package.swift) 查看源码，或在项目根目录运行测试。

```bash
swift test
```

集成测试使用临时密钥、随机回环端口和本机的 `sshd`、Python 3、curl，覆盖 SOCKS 转发、已有 HTTP 代理、端口冲突和停止后释放端口。无需真实服务器账号，也不会修改用户的 SSH 配置。

| 目录 | 内容 |
| --- | --- |
| [BridgeCore](Sources/BridgeCore) | SSH 参数、连接状态解析、进程和认证通道 |
| [LocalBridge](Sources/LocalBridge) | 窗口、菜单栏、登录项和断线重连 |
| [LocalBridgeAskPass](Sources/LocalBridgeAskPass) | 密码、密钥口令及主机指纹确认 |
| [Tests](Tests/BridgeCoreTests) | 单元与集成测试 |
| [windows](windows) | Windows 版的全部源码 |
| [Scripts](Scripts) | 构建、签名及打包，详见[分发指南](docs/RELEASING.md) |

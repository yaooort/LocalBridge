<div align="center">
  <img src="docs/images/app-icon.png" width="84" height="84" alt="LocalBridge app icon" />
  <h1>LocalBridge</h1>
  <p><strong>Let programs on a remote server reach websites and APIs through your Mac or Windows PC.</strong></p>
  <p>macOS 14+ · Windows 10 1809+ · SSH · SOCKS5 / HTTP</p>
  <p><a href="https://github.com/yaooort/LocalBridge/releases/download/v1.0.3/LocalBridge-1.0.3-universal.dmg"><strong>Download for Mac 1.0.3 (DMG, 1.1 MB)</strong></a> · <a href="https://github.com/yaooort/LocalBridge/releases/tag/v1.0.3">Release notes</a> · <a href="https://github.com/yaooort/LocalBridge/releases/download/v1.0.3/LocalBridge-1.0.3-universal.dmg.sha256">SHA-256</a></p>
  <p><a href="https://github.com/yaooort/LocalBridge/releases/download/v1.0.3-windows/LocalBridge-1.0.3-windows-amd64.exe"><strong>Download for Windows 1.0.3 (x64, 12.2 MB)</strong></a> · <a href="https://github.com/yaooort/LocalBridge/releases/download/v1.0.3-windows/LocalBridge-1.0.3-windows-arm64.exe">ARM64</a> · <a href="https://github.com/yaooort/LocalBridge/releases/tag/v1.0.3-windows">Release notes and SHA-256</a></p>
  <p><a href="README.md">简体中文</a> · <strong>English</strong></p>
  <p><a href="#start">Quick start</a> · <a href="#python">Python example</a> · <a href="#troubleshooting">Troubleshooting</a> · <a href="#development">Development</a></p>
</div>

If a script on your server needs to reach an API from your home or office network, connect LocalBridge to the server and give the script its proxy URL. Only requests sent to that proxy travel through your Mac. Other server traffic keeps its usual route.

<table>
  <tr>
    <td width="50%"><a href="docs/images/connection.png"><img src="docs/images/connection.png" alt="Connection settings with SSH details and network options" /></a></td>
    <td width="50%"><a href="docs/images/usage.png"><img src="docs/images/usage.png" alt="Usage tab showing Python code for the selected port and protocol" /></a></td>
  </tr>
  <tr>
    <td align="center"><strong>Connection settings</strong><br />Choose the network and manage reconnection</td>
    <td align="center"><strong>Usage</strong><br />Copy Python and curl examples for your settings</td>
  </tr>
</table>

The current app interface is in Simplified Chinese. The steps below include the labels you'll see on screen.

This page describes the Mac app. For Windows requirements, usage and build steps, see the [Windows guide in Chinese](windows/README.md).

## How it works

Your Mac initiates the SSH connection using the built-in [OpenSSH remote forwarding](https://man.openbsd.org/ssh.1#R) feature. Requests from a program on the server then follow this path.

```text
Server program → 127.0.0.1:18080 → SSH tunnel → Mac or its local proxy → Website
```

Your Mac needs no public IP address or router port forwarding. The server needs SSH access with remote TCP forwarding enabled. No extra relay service or public proxy port is required.

<a id="start"></a>

## Quick start

### 1. Install on your Mac

[Download the LocalBridge 1.0.3 universal DMG](https://github.com/yaooort/LocalBridge/releases/download/v1.0.3/LocalBridge-1.0.3-universal.dmg). Open the disk image, drag `LocalBridge.app` into Applications, then open it from there. The same download works on Apple Silicon and Intel Macs running macOS 14 or later.

The app inside the disk image is signed with Developer ID and notarized by Apple. No Xcode installation is needed. To build from source, see [Development](#development).

<details>
<summary>Optional SHA-256 verification</summary>

Save the [SHA-256 checksum file](https://github.com/yaooort/LocalBridge/releases/download/v1.0.3/LocalBridge-1.0.3-universal.dmg.sha256) alongside the DMG. Open a terminal in that directory and run the following command.

```bash
shasum -a 256 -c LocalBridge-1.0.3-universal.dmg.sha256
```

The filename followed by `OK` confirms a match.

</details>

### 2. Connect to your server from the Mac

1. In **连接设置** (Connection settings), enter the server address, SSH username and port. The fields default to `root` and `22`. An ordinary user with permission to forward remote ports works too. For a `~/.ssh/config` alias, clear the username and port fields to use the alias settings.
2. Enter the SSH password or leave it blank to use your SSH agent, a key or an interactive prompt. You can select a key under **高级选项** (Advanced). Verify the host key fingerprint with your server administrator before accepting it.
3. Choose a network option and click **启动连接** (Start). Once **网络桥接运行中** appears, copy the URL under **服务器代理地址** or open **使用方法** (Usage) for complete examples.

| Network option | Settings on the Mac | Proxy URL on the server with the default port |
| --- | --- | --- |
| Mac 本机网络 · Direct | Use the Mac's network connection | `socks5h://127.0.0.1:18080` |
| 本机已有代理 · HTTP | Enter the local HTTP proxy port | `http://127.0.0.1:18080` |
| 本机已有代理 · SOCKS5 | Enter the local SOCKS5 proxy port | `socks5h://127.0.0.1:18080` |

For Clash, Surge or a similar app, match its actual protocol and listening port. If the Mac's HTTP proxy listens on `7890`, your server still uses `18080`. If you change the server port, update the examples accordingly.

### 3. Verify the outgoing IP on the server

Run this command **on the server**. For an HTTP proxy, replace `socks5h://` with `http://`.

```bash
curl --fail --show-error --silent --max-time 20 --noproxy "" \
  --proxy socks5h://127.0.0.1:18080 https://httpbin.org/ip
```

The `origin` field shows the IP address seen by the destination. Compare it with a request from the Mac using the same network or proxy. The example contacts the third-party service httpbin. You can substitute your own test endpoint.

<a id="python"></a>

## Python on the server

Install [Requests with SOCKS support](https://requests.readthedocs.io/en/latest/user/advanced/#socks) in the virtual environment that runs your script.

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

With `socks5h`, the proxy resolves the destination hostname. For a local HTTP proxy, set `proxy` to `"http://127.0.0.1:18080"` for both HTTP and HTTPS destinations.

## Connection and access

- **Menu bar.** Closing the window keeps the connection alive. Use the menu bar to reopen it, disconnect or quit. The tunnel pauses during sleep and the app attempts to reconnect on wake.
- **Retries.** With automatic reconnection enabled, the app retries network errors after 3, 6, 12 and 24 seconds, then every 30 seconds. Authentication failures, host key errors and port conflicts stop retries. Check **运行日志** (Logs).
- **Login and credentials.** Launch at login and connect on launch are separate options. A prefilled password stays in memory for the current app session. For unattended startup, use a key with an SSH agent.
- **Proxy access.** LocalBridge asks SSH to listen on `127.0.0.1` on the server. Use a trusted host and keep OpenSSH's [`GatewayPorts no`](https://man.openbsd.org/sshd_config.5#GatewayPorts) setting. `GatewayPorts yes` forces a wildcard bind. Even a loopback listener can allow other processes on the same server to reach networks accessible to your Mac.

<a id="troubleshooting"></a>

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| SSH login works but the tunnel fails | Check remote TCP forwarding permissions. If `18080` is taken, choose an unused port such as `18081` in the range `1024–65535`. |
| The app shows a connection but a request fails | The status confirms that SSH established the listener. Try the curl check above. Verify that the Mac can reach the site and that your local proxy is running with the selected protocol and port. |
| Requests work on the host but fail in Docker | A container's `127.0.0.1` typically refers to the container itself. Test on the host first, then configure access according to your container network. Keep the proxy off the public internet. |
| No automatic connection after login | Check both startup switches, macOS login item permissions and the key loaded in your SSH agent. Prefilled passwords expire when you quit. |

<a id="development"></a>

## Development

The Windows app uses Go and WebView2. See the [Windows guide in Chinese](windows/README.md#开发) to build and test it. The rest of this section covers the Mac app.

The Mac app uses SwiftUI, AppKit and Swift Package Manager with no external Swift dependencies. Install Xcode or Command Line Tools with Swift 5.9 or later.

```bash
git clone https://github.com/yaooort/LocalBridge.git
cd LocalBridge
./Scripts/build.sh
open dist/LocalBridge.app
```

The build produces a locally signed Universal 2 app with its SSH authentication helper and icon. Open [Package.swift](Package.swift) in Xcode to explore the project, or run the tests from the project root.

```bash
swift test
```

Integration tests use temporary keys, random loopback ports and the local `sshd`, Python 3 and curl binaries. They exercise SOCKS forwarding, HTTP proxy forwarding, port conflicts and port cleanup. No remote account or changes to your SSH configuration are required.

| Directory | Contents |
| --- | --- |
| [BridgeCore](Sources/BridgeCore) | SSH arguments, log parsing, process management and credential transport |
| [LocalBridge](Sources/LocalBridge) | Dashboard, menu bar, login items and reconnection |
| [LocalBridgeAskPass](Sources/LocalBridgeAskPass) | Password, passphrase and host key prompts |
| [Tests](Tests/BridgeCoreTests) | Unit and integration tests |
| [windows](windows) | All source code for the Windows app |
| [Scripts](Scripts) | Build, signing and packaging tools. See the [distribution guide in Chinese](docs/RELEASING.md). |

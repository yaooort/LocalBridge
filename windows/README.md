# LocalBridge for Windows

[返回项目首页](../README.md)

让远程服务器上的程序通过你的 Windows 电脑访问网站和 API。功能、界面和代理地址与 Mac 版一致。

## 系统要求

- Windows 10 1809 或更高版本，x64 或 ARM64。
- **OpenSSH 客户端**　通常已随系统安装。如果提示未找到，请在 Windows「设置」的「可选功能」中添加「OpenSSH 客户端」。建议使用 8.7 或更高版本，可运行 `ssh -V` 查看。
- **Microsoft WebView2 运行时**　Windows 11 自带，多数 Windows 10 也已安装。缺少时应用会提示下载。

## 使用

下载 [x64 版](https://github.com/yaooort/LocalBridge/releases/download/v1.0.3-windows/LocalBridge-1.0.3-windows-amd64.exe)或 [ARM64 版](https://github.com/yaooort/LocalBridge/releases/download/v1.0.3-windows/LocalBridge-1.0.3-windows-arm64.exe)，多数电脑选 x64。SHA-256 见[版本说明](https://github.com/yaooort/LocalBridge/releases/tag/v1.0.3-windows)。

应用是单个 exe，无需安装，也不需要管理员权限。请把它放在固定位置后再打开，运行期间不要移动或改名。文件夹可以包含中文，文件名请保持英文。

当前构建没有代码签名，SmartScreen 可能会拦截。请只运行自己构建或来源可信的文件，并核对 SHA-256。

```powershell
Get-FileHash .\LocalBridge-1.0.3-windows-amd64.exe -Algorithm SHA256
```

连接步骤、Python 示例和常见问题见[项目首页](../README.md#start)。与 Mac 版的区别如下。

| 项目 | Windows 版 |
| --- | --- |
| 后台入口 | 任务栏右侧的系统托盘。左键打开窗口，右键打开菜单。 |
| SSH 配置 | `%USERPROFILE%\.ssh\config`、`known_hosts` 和密钥，由系统 OpenSSH 读取。 |
| SSH agent | 使用 Windows 的「OpenSSH Authentication Agent」服务。 |
| 登录时启动 | 写入当前用户的启动项。在任务管理器中停用后，应用内会显示提示。 |
| 应用设置 | `%APPDATA%\LocalBridge\config.json`，不包含密码。 |

提示私钥权限过宽时，在密钥文件的「属性 → 安全 → 高级」中停用继承，只保留自己的账户。

删除应用前，先关闭「登录时启动」并退出，再删除 exe、`%APPDATA%\LocalBridge` 和 `%LOCALAPPDATA%\LocalBridge`。

## 开发

需要 [Go](https://go.dev/dl/)，版本见 [go.mod](go.mod)。在 macOS、Linux 或 Windows 的 Git Bash 中都可以构建。

```bash
./Scripts/build-windows.sh
```

产物和校验文件位于 `dist/`，版本号取自 [Info.plist](../Resources/Info.plist)，与 Mac 版保持一致。也可以只构建一种架构，例如 `./Scripts/build-windows.sh amd64`。

```bash
cd windows
go test ./...
```

测试用系统自带的 `ssh` 连接进程内的回环 SSH 服务器，覆盖密码、密钥口令、指纹确认、两种网络出口、端口冲突、断线重连和休眠恢复。不需要服务器账号，也不会读取或修改用户的 SSH 配置。推送后，[GitHub Actions](../.github/workflows/windows.yml) 会在 Windows 上运行同一套测试并上传构建产物。

| 路径 | 内容 |
| --- | --- |
| [bridge](bridge) | SSH 参数、日志解析、认证通道、进程管理和连接状态，对应 Mac 版的 BridgeCore 与 BridgeModel |
| [frontend](frontend) | 界面，纯 HTML、CSS 和 JavaScript，无需构建 |
| `*_windows.go` | 窗口、系统托盘和登录启动 |

密码只通过仅限当前用户访问的命名管道交给 SSH，不会出现在命令行、环境变量或文件中。SSH 进程归属一个作业对象，应用退出或崩溃时会一并结束。

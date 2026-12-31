// LocalBridge for Windows. The same executable is the app and, when started by one of
// its ssh children, the SSH_ASKPASS helper.
package main

import (
	"embed"
	"io/fs"
	"os"
	"path/filepath"
	"slices"

	"github.com/wailsapp/wails/v2"
	"github.com/wailsapp/wails/v2/pkg/options"
	"github.com/wailsapp/wails/v2/pkg/options/assetserver"
	wailswindows "github.com/wailsapp/wails/v2/pkg/options/windows"
	"golang.org/x/sys/windows"

	"github.com/yaooort/LocalBridge/windows/bridge"
)

//go:embed frontend
var frontend embed.FS

const backgroundFlag = "--background"

func main() {
	if code, handled := bridge.RunAskPass(); handled {
		os.Exit(code)
	}
	if err := run(); err != nil {
		text, _ := windows.UTF16PtrFromString("LocalBridge 无法启动。\n\n" + err.Error())
		title, _ := windows.UTF16PtrFromString("LocalBridge")
		windows.MessageBox(0, text, title, windows.MB_ICONERROR)
		os.Exit(1)
	}
}

func run() error {
	executable, err := os.Executable()
	if err != nil {
		return err
	}
	settings, err := os.UserConfigDir()
	if err != nil {
		return err
	}
	cache, err := os.UserCacheDir()
	if err != nil {
		return err
	}
	assets, err := fs.Sub(frontend, "frontend")
	if err != nil {
		return err
	}
	app := newApp(filepath.Join(settings, "LocalBridge", "config.json"), autostart{executable})

	messages := wailswindows.DefaultMessages()
	messages.InstallationRequired = "LocalBridge 需要 Microsoft WebView2 运行时。按「确定」下载并安装，安装过程在后台进行，请稍候。"
	messages.UpdateRequired = "Microsoft WebView2 运行时需要更新。按「确定」下载并安装，安装过程在后台进行，请稍候。"
	messages.MissingRequirements = "缺少运行组件"
	messages.Webview2NotInstalled = "未安装 WebView2 运行时"
	messages.Error = "错误"
	messages.FailedToInstall = "运行时安装失败，请重试。"
	messages.WebView2ProcessCrash = "WebView2 进程已崩溃，请重新启动 LocalBridge。"

	return wails.Run(&options.App{
		Title: "LocalBridge", Width: 1040, Height: 820, MinWidth: 900, MinHeight: 560,
		BackgroundColour:         options.NewRGB(245, 247, 245),
		AssetServer:              &assetserver.Options{Assets: assets},
		StartHidden:              slices.Contains(os.Args[1:], backgroundFlag),
		HideWindowOnClose:        true,
		EnableDefaultContextMenu: true, // Wails limits it to text fields and selections.
		SingleInstanceLock: &options.SingleInstanceLock{
			UniqueId:               "local.oort.LocalBridge",
			OnSecondInstanceLaunch: func(options.SecondInstanceData) { app.showWindow() },
		},
		OnStartup:  app.startup,
		OnShutdown: app.shutdown,
		Bind:       []any{app},
		Windows: &wailswindows.Options{
			Theme:               wailswindows.Light,
			WebviewUserDataPath: filepath.Join(cache, "LocalBridge", "WebView2"),
			Messages:            messages,
			OnSuspend:           app.model.Sleep,
			OnResume:            app.model.Wake,
		},
	})
}

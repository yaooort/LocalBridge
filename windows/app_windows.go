package main

import (
	"context"
	"os"
	"path/filepath"

	"github.com/wailsapp/wails/v2/pkg/runtime"
	"golang.org/x/sys/windows"

	"github.com/yaooort/LocalBridge/windows/bridge"
)

// App connects the core model to the window and tray. Its exported methods are callable
// from frontend/app.js.
type App struct {
	model     *bridge.Model
	autostart autostart
	tray      *tray
	ctx       context.Context
	started   chan struct{} // Closed once ctx is set.
	changed   chan struct{}
}

func newApp(configPath string, autostart autostart) *App {
	app := &App{autostart: autostart, started: make(chan struct{}), changed: make(chan struct{}, 1)}
	app.model = bridge.NewModel(bridge.ModelOptions{
		ConfigPath: configPath,
		Helper:     autostart.executable,
		FindClient: bridge.FindClient,
		OnChange:   app.modelChanged,
		OnPrompt:   app.showWindow,
	})
	return app
}

// modelChanged never blocks, as the model may call it on the window's own thread.
func (a *App) modelChanged() {
	select {
	case a.changed <- struct{}{}:
	default: // A refresh is already pending and will see this change.
	}
}

func (a *App) startup(ctx context.Context) {
	a.ctx = ctx
	close(a.started)
	a.fitWindow()
	if err := a.autostart.refreshPath(); err != nil {
		a.model.LogError("无法更新登录启动项：" + err.Error())
	}
	a.tray = startTray(a)
	go func() {
		for range a.changed {
			runtime.EventsEmit(ctx, "change")
			a.tray.update(a.model.Snapshot())
		}
	}()
	a.model.ConnectOnLaunch()
}

func (a *App) shutdown(context.Context) {
	a.model.Disconnect()
	if a.tray != nil {
		a.tray.stop()
	}
}

// fitWindow shrinks the default size on small or highly scaled displays.
func (a *App) fitWindow() {
	screens, err := runtime.ScreenGetAll(a.ctx)
	if err != nil {
		return
	}
	for _, screen := range screens {
		if !screen.IsCurrent {
			continue
		}
		width, height := runtime.WindowGetSize(a.ctx)
		// Leave room for the taskbar.
		fitWidth, fitHeight := min(width, screen.Size.Width-40), min(height, screen.Size.Height-90)
		if fitWidth != width || fitHeight != height {
			runtime.WindowSetMinSize(a.ctx, min(900, fitWidth), min(560, fitHeight))
			runtime.WindowSetSize(a.ctx, fitWidth, fitHeight)
			runtime.WindowCenter(a.ctx)
		}
	}
}

func (a *App) showWindow() {
	<-a.started
	runtime.WindowShow(a.ctx)
}

func (a *App) quit() { runtime.Quit(a.ctx) }

func (a *App) Snapshot() bridge.Snapshot       { return a.model.Snapshot() }
func (a *App) SetConfig(config bridge.Config)  { a.model.SetConfig(config) }
func (a *App) SetPassword(password string)     { a.model.SetPassword(password) }
func (a *App) Connect()                        { a.model.Connect() }
func (a *App) Disconnect()                     { a.model.Disconnect() }
func (a *App) ClearLogs()                      { a.model.ClearLogs() }
func (a *App) Copy(text string) error          { return runtime.ClipboardSetText(a.ctx, text) }
func (a *App) Autostart() autostartStatus      { return a.autostart.status() }
func (a *App) SetAutostart(enabled bool) error { return a.autostart.set(enabled) }

func (a *App) AnswerPrompt(id int, answer string, ok bool) { a.model.AnswerPrompt(id, answer, ok) }

func (a *App) ChooseIdentity() (string, error) {
	directory := ""
	if home, err := os.UserHomeDir(); err == nil {
		// The dialog rejects a directory that does not exist.
		if info, err := os.Stat(filepath.Join(home, ".ssh")); err == nil && info.IsDir() {
			directory = filepath.Join(home, ".ssh")
		}
	}
	return runtime.OpenFileDialog(a.ctx, runtime.OpenDialogOptions{
		Title: "选择 SSH 私钥", DefaultDirectory: directory, ShowHiddenFiles: true,
		Filters: []runtime.FileFilter{{DisplayName: "所有文件 (*.*)", Pattern: "*.*"}},
	})
}

func (a *App) OpenStartupSettings() error {
	target, err := windows.UTF16PtrFromString("ms-settings:startupapps")
	if err != nil {
		return err
	}
	return windows.ShellExecute(0, nil, target, nil, nil, windows.SW_SHOWNORMAL)
}

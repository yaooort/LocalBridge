package main

import (
	"bytes"
	_ "embed"
	"image/color"
	"runtime"

	"fyne.io/systray"

	"github.com/yaooort/LocalBridge/windows/bridge"
	"github.com/yaooort/LocalBridge/windows/icon"
)

//go:embed assets/tray.png
var trayImage []byte

// tray owns the notification area icon. Left click opens the window, right click the menu.
type tray struct {
	app    *App
	icons  map[string][]byte
	shown  string
	status *systray.MenuItem
	toggle *systray.MenuItem
	ready  chan struct{}
	done   chan struct{}
}

func startTray(app *App) *tray {
	t := &tray{app: app, icons: map[string][]byte{}, ready: make(chan struct{}), done: make(chan struct{})}
	for state, dot := range map[string]color.NRGBA{
		bridge.StateIdle:         {150, 160, 155, 255},
		bridge.StateConnecting:   {245, 190, 60, 255},
		bridge.StateReconnecting: {245, 190, 60, 255},
		bridge.StateConnected:    {60, 210, 115, 255},
		bridge.StateFailed:       {240, 130, 40, 255},
	} {
		if data, err := icon.WithDot(bytes.NewReader(trayImage), dot); err == nil {
			t.icons[state] = data
		}
	}
	go func() {
		// The icon's window and its message loop must share one thread.
		runtime.LockOSThread()
		systray.Run(t.build, nil)
	}()
	return t
}

func (t *tray) build() {
	systray.SetOnTapped(func() { go t.app.showWindow() })
	t.status = systray.AddMenuItem("LocalBridge", "")
	t.status.Disable()
	systray.AddSeparator()
	t.toggle = systray.AddMenuItem("启动连接", "")
	copyURL := systray.AddMenuItem("复制代理地址", "")
	systray.AddSeparator()
	open := systray.AddMenuItem("打开控制面板", "")
	quit := systray.AddMenuItem("退出", "")
	t.apply(t.app.model.Snapshot())
	close(t.ready)
	t.app.modelChanged() // Pick up anything that changed while the menu was built.
	go func() {
		for {
			select {
			case <-t.toggle.ClickedCh:
				if t.app.model.Snapshot().WantsConnection {
					t.app.model.Disconnect()
				} else {
					t.app.model.Connect()
				}
			case <-copyURL.ClickedCh:
				t.app.Copy(t.app.model.Snapshot().ProxyURL)
			case <-open.ClickedCh:
				t.app.showWindow()
			case <-quit.ClickedCh:
				t.app.quit()
			case <-t.done:
				return
			}
		}
	}()
}

// update is called from a single goroutine.
func (t *tray) update(snapshot bridge.Snapshot) {
	select {
	case <-t.ready:
		t.apply(snapshot)
	default: // build applies the current state itself.
	}
}

func (t *tray) apply(snapshot bridge.Snapshot) {
	if t.shown == snapshot.State {
		return
	}
	t.shown = snapshot.State
	if data := t.icons[snapshot.State]; data != nil {
		systray.SetIcon(data)
	}
	systray.SetTooltip("LocalBridge · " + snapshot.Title)
	t.status.SetTitle("LocalBridge · " + snapshot.MenuTitle)
	if snapshot.WantsConnection {
		t.toggle.SetTitle("停止连接")
	} else {
		t.toggle.SetTitle("启动连接")
	}
}

func (t *tray) stop() {
	close(t.done)
	systray.Quit()
}

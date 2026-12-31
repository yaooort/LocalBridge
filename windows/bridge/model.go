package bridge

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

const (
	StateIdle         = "idle"
	StateConnecting   = "connecting"
	StateConnected    = "connected"
	StateReconnecting = "reconnecting"
	StateFailed       = "failed"

	maxLogs = 250
)

var stateTitles = map[string][2]string{
	StateIdle:         {"等待连接", "未连接"},
	StateConnecting:   {"正在建立连接", "连接中"},
	StateConnected:    {"网络桥接运行中", "运行中"},
	StateReconnecting: {"等待重新连接", "重连中"},
	StateFailed:       {"连接未成功", "需处理"},
}

type LogEntry struct {
	Time    int64  `json:"time"` // Unix milliseconds.
	Level   string `json:"level"`
	Message string `json:"message"`
}

// Prompt is a question from ssh waiting for the user.
type Prompt struct {
	ID          int    `json:"id"`
	Confirm     bool   `json:"confirm"` // Host key confirmation rather than a secret.
	Passphrase  bool   `json:"passphrase"`
	Message     string `json:"message"`
	Destination string `json:"destination"`
}

// Snapshot is everything the UI and tray render. Revision increases with each change.
type Snapshot struct {
	Revision           int        `json:"revision"`
	State              string     `json:"state"`
	Title              string     `json:"title"`
	MenuTitle          string     `json:"menuTitle"`
	Detail             string     `json:"detail"`
	WantsConnection    bool       `json:"wantsConnection"`
	ConnectedSince     int64      `json:"connectedSince"` // Unix milliseconds, or 0.
	Config             Config     `json:"config"`
	DisplayHost        string     `json:"displayHost"`
	ProxyURL           string     `json:"proxyURL"`
	PythonExample      string     `json:"pythonExample"`
	EnvironmentExample string     `json:"environmentExample"`
	CurlExample        string     `json:"curlExample"`
	Logs               []LogEntry `json:"logs"`
	Prompt             *Prompt    `json:"prompt"`
}

type ModelOptions struct {
	ConfigPath string
	Helper     string
	FindClient func() (Client, error)
	// OnChange may be called from any goroutine, without the model's lock held.
	OnChange func()
	// OnPrompt is called when ssh needs an answer, so the window can be shown.
	OnPrompt func()
	// RetryUnit is one second unless a test shortens it.
	RetryUnit time.Duration
}

type pendingPrompt struct {
	Prompt
	answer chan promptAnswer
}

type promptAnswer struct {
	text string
	ok   bool
}

// Model is the connection state machine. All methods are safe for concurrent use.
type Model struct {
	options ModelOptions

	mu        sync.Mutex
	revision  int
	config    Config
	active    *Config // The validated configuration in use while connected.
	password  string
	state     string
	detail    string
	failure   string
	wants     bool
	sleeping  bool
	retryable bool
	hostAsked bool // Whether this session showed the host key prompt.
	attempt   int
	since     time.Time
	logs      []LogEntry
	prompts   []*pendingPrompt
	promptID  int
	session   *Session
	timer     *time.Timer
	// generation invalidates callbacks from earlier sessions and timers.
	generation int
}

func NewModel(options ModelOptions) *Model {
	if options.RetryUnit == 0 {
		options.RetryUnit = time.Second
	}
	m := &Model{options: options, config: DefaultConfig(), state: StateIdle, detail: "准备好服务器信息，即可共享这台电脑的网络。"}
	data, err := os.ReadFile(options.ConfigPath)
	if err == nil {
		saved := DefaultConfig()
		if err = json.Unmarshal(data, &saved); err == nil {
			m.config = saved
		}
	}
	m.log("info", "LocalBridge 已就绪。关闭窗口后，仍可从任务栏右侧的系统托盘访问。")
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		m.log("error", "无法读取上次保存的配置，已使用默认设置。")
	}
	return m
}

func (m *Model) Snapshot() Snapshot {
	m.mu.Lock()
	defer m.mu.Unlock()
	shown := m.config
	if m.active != nil {
		shown = *m.active
	}
	titles := stateTitles[m.state]
	snapshot := Snapshot{
		Revision: m.revision, State: m.state, Title: titles[0], MenuTitle: titles[1], Detail: m.detail,
		WantsConnection: m.wants, Config: m.config, DisplayHost: strings.TrimSpace(shown.Host),
		ProxyURL: shown.ProxyURL(), PythonExample: shown.PythonExample(),
		EnvironmentExample: shown.EnvironmentExample(), CurlExample: shown.CurlExample(),
		Logs: append([]LogEntry{}, m.logs...),
	}
	if !m.since.IsZero() {
		snapshot.ConnectedSince = m.since.UnixMilli()
	}
	if len(m.prompts) > 0 {
		prompt := m.prompts[0].Prompt
		snapshot.Prompt = &prompt
	}
	return snapshot
}

// update runs change under the lock and then announces the new state.
func (m *Model) update(change func()) {
	m.mu.Lock()
	change()
	m.revision++
	m.mu.Unlock()
	if m.options.OnChange != nil {
		m.options.OnChange()
	}
}

func (m *Model) SetConfig(config Config) {
	m.update(func() {
		if m.wants {
			// Everything else is fixed while a connection is running.
			m.config.ConnectOnLaunch = config.ConnectOnLaunch
		} else {
			m.config = config
		}
		m.save()
	})
}

// SetPassword keeps the login password in memory only.
func (m *Model) SetPassword(password string) {
	m.mu.Lock()
	m.password = password
	m.mu.Unlock()
}

func (m *Model) Connect() {
	m.update(func() {
		if m.wants {
			return
		}
		config, err := m.config.Validated()
		if err == nil && config.IdentityFile != "" {
			file, openErr := os.Open(expandHome(config.IdentityFile))
			if openErr != nil {
				err = errors.New("无法读取选择的密钥文件，请重新选择。")
			} else {
				file.Close()
			}
		}
		if err != nil {
			m.fail(err.Error())
			m.log("error", err.Error())
			return
		}
		m.config = config
		m.save()
		m.active = &config
		m.attempt = 0
		m.wants = true
		m.start()
	})
}

// ConnectOnLaunch connects if the user enabled it and a server is configured.
func (m *Model) ConnectOnLaunch() {
	m.mu.Lock()
	enabled := m.config.ConnectOnLaunch && strings.TrimSpace(m.config.Host) != ""
	m.mu.Unlock()
	if enabled {
		m.Connect()
	}
}

func (m *Model) Disconnect() {
	m.update(func() {
		if !m.wants && m.state == StateIdle {
			return
		}
		m.wants = false
		m.endSession()
		m.active = nil
		m.state = StateIdle
		m.detail = "连接已停止，可以随时重新开启。"
		m.log("info", "已停止桥接，并关闭 SSH 隧道。")
	})
}

func (m *Model) Sleep() {
	m.update(func() {
		m.sleeping = true
		if !m.wants {
			return
		}
		m.endSession()
		m.state = StateReconnecting
		m.detail = "电脑休眠中，唤醒后会自动恢复连接。"
		m.log("info", "电脑即将休眠，已暂停桥接。")
	})
}

func (m *Model) Wake() {
	m.update(func() {
		if !m.sleeping {
			return
		}
		m.sleeping = false
		if !m.wants {
			return
		}
		m.detail = "电脑已唤醒，正在恢复网络连接…"
		m.startAfter(2 * m.options.RetryUnit)
	})
}

func (m *Model) ClearLogs() { m.update(func() { m.logs = nil }) }

func (m *Model) LogError(message string) { m.update(func() { m.log("error", message) }) }

// AnswerPrompt responds to a prompt from the current Snapshot.
func (m *Model) AnswerPrompt(id int, answer string, ok bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, prompt := range m.prompts {
		if prompt.ID == id {
			if prompt.Confirm && ok {
				answer = "yes"
			}
			select {
			case prompt.answer <- promptAnswer{answer, ok}:
			default: // Already answered.
			}
		}
	}
}

// The methods below require m.mu to be held.

func (m *Model) start() {
	m.generation++
	generation := m.generation
	config := *m.active
	m.failure = ""
	m.retryable = true
	m.hostAsked = false
	m.state = StateConnecting
	if m.password == "" {
		m.detail = fmt.Sprintf("正在连接 %s，需要认证时会弹出窗口。", config.Destination())
	} else {
		m.detail = fmt.Sprintf("正在连接 %s，将使用填写的 SSH 密码。", config.Destination())
	}
	m.log("info", fmt.Sprintf("正在建立到 %s 的 SSH 隧道…", config.Destination()))
	password := m.password
	// Looking up and launching ssh may be slow under antivirus scanning, so it must not
	// hold the lock that the UI needs.
	go m.launch(generation, config, password)
}

func (m *Model) launch(generation int, config Config, password string) {
	client, err := m.options.FindClient()
	var session *Session
	if err == nil {
		m.updateIfCurrent(generation, func() {
			m.log("info", fmt.Sprintf("使用 OpenSSH %d.%d：%s", client.Version.Major, client.Version.Minor, client.Path))
		})
		session, err = StartSession(SessionOptions{
			Client: client, Config: config, Password: password, Helper: m.options.Helper,
			Prompt: func(ctx context.Context, text string) (string, bool) {
				return m.ask(ctx, generation, config, text)
			},
			OnEvent: func(event Event) { m.handle(generation, config, event) },
			OnExit:  func(code int) { m.exited(generation, code) },
		})
	}
	if err != nil {
		m.updateIfCurrent(generation, func() {
			m.wants = false
			m.active = nil
			m.fail(err.Error())
			m.log("error", err.Error())
		})
		return
	}
	m.mu.Lock()
	current := generation == m.generation
	if current {
		m.session = session
	}
	m.mu.Unlock()
	if !current {
		session.Stop() // Disconnected while ssh was starting.
	}
}

func (m *Model) updateIfCurrent(generation int, change func()) {
	m.mu.Lock()
	current := generation == m.generation
	if current {
		change()
		m.revision++
	}
	m.mu.Unlock()
	if current && m.options.OnChange != nil {
		m.options.OnChange()
	}
}

func (m *Model) handle(generation int, config Config, event Event) {
	m.updateIfCurrent(generation, func() {
		switch event.Kind {
		case EventAuthenticated:
			m.detail = "SSH 认证成功，正在建立服务器代理端口。"
			m.log("success", "SSH 身份认证成功。")
		case EventReady:
			m.state = StateConnected
			m.since = time.Now()
			m.attempt = 0
			m.failure = ""
			m.retryable = true
			m.detail = "服务器代理端口已就绪，Python 可通过这台电脑联网。"
			m.log("success", "桥接已启动："+config.ProxyURL())
		case EventFailure:
			if event.Message == hostKeyUnconfirmed {
				if event.Message = hostKeyNotAsked; m.hostAsked {
					event.Message = hostKeyDeclined
				}
			}
			// Keep the first permanent cause: ssh follows it with vaguer messages.
			if m.retryable {
				m.failure = event.Message
				m.detail = event.Message
			}
			m.retryable = m.retryable && event.Retryable
			m.log("error", event.Message)
		case EventDiagnostic:
			m.log("info", event.Message)
		}
	})
}

func (m *Model) exited(generation, code int) {
	m.updateIfCurrent(generation, func() {
		m.session = nil
		m.since = time.Time{}
		m.log("error", fmt.Sprintf("SSH 连接已结束（%d）。", code))
		if m.active.AutoReconnect && m.retryable {
			m.attempt++
			seconds := min(30, 3<<min(m.attempt-1, 4))
			m.state = StateReconnecting
			m.detail = fmt.Sprintf("连接中断，将在 %d 秒后自动重试（第 %d 次）。", seconds, m.attempt)
			m.log("info", m.detail)
			m.startAfter(time.Duration(seconds) * m.options.RetryUnit)
			return
		}
		m.generation++
		m.wants = false
		m.active = nil
		if m.failure == "" {
			m.failure = "连接已断开，请检查网络后重新连接。"
		}
		m.fail(m.failure)
	})
}

func (m *Model) startAfter(delay time.Duration) {
	m.generation++
	generation := m.generation
	if m.timer != nil {
		m.timer.Stop()
	}
	m.timer = time.AfterFunc(delay, func() {
		m.updateIfCurrent(generation, m.start)
	})
}

func (m *Model) endSession() {
	m.generation++
	if m.timer != nil {
		m.timer.Stop()
		m.timer = nil
	}
	if m.session != nil {
		m.session.Stop()
		m.session = nil
	}
	m.since = time.Time{}
}

func (m *Model) fail(message string) {
	m.state = StateFailed
	m.detail = message
}

func (m *Model) log(level, message string) {
	m.logs = append(m.logs, LogEntry{time.Now().UnixMilli(), level, message})
	if len(m.logs) > maxLogs {
		m.logs = m.logs[len(m.logs)-maxLogs:]
	}
}

func (m *Model) save() {
	err := os.MkdirAll(filepath.Dir(m.options.ConfigPath), 0o700)
	if err == nil {
		data, _ := json.MarshalIndent(m.config, "", "  ")
		temporary := m.options.ConfigPath + ".tmp"
		if err = os.WriteFile(temporary, data, 0o600); err == nil {
			err = os.Rename(temporary, m.options.ConfigPath)
		}
	}
	if err != nil {
		m.log("error", "无法保存配置："+err.Error())
	}
}

// ask shows a prompt and blocks until it is answered or the connection ends.
func (m *Model) ask(ctx context.Context, generation int, config Config, text string) (string, bool) {
	lower := strings.ToLower(text)
	pending := &pendingPrompt{answer: make(chan promptAnswer, 1), Prompt: Prompt{
		Confirm:    strings.Contains(lower, "yes/no") || strings.Contains(lower, "are you sure you want to continue connecting"),
		Passphrase: strings.Contains(lower, "passphrase"),
		Message:    strings.TrimSpace(text), Destination: config.Destination(),
	}}
	added := false
	m.updateIfCurrent(generation, func() {
		m.promptID++
		pending.ID = m.promptID
		m.prompts = append(m.prompts, pending)
		if pending.Confirm {
			m.hostAsked = true
			m.log("info", "请在弹出的窗口中核对并确认服务器指纹。")
		} else {
			m.log("info", "SSH 需要认证，请在弹出的窗口中输入。")
		}
		added = true
	})
	if !added {
		return "", false
	}
	defer m.update(func() {
		for index, prompt := range m.prompts {
			if prompt == pending {
				m.prompts = append(m.prompts[:index:index], m.prompts[index+1:]...)
				break
			}
		}
	})
	if m.options.OnPrompt != nil {
		m.options.OnPrompt()
	}
	select {
	case answer := <-pending.answer:
		return answer.text, answer.ok
	case <-ctx.Done():
		return "", false
	}
}

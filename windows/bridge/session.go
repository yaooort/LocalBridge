package bridge

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
	"unicode"
)

// Session owns one ssh child process. It never runs a shell.
type Session struct {
	cmd    *exec.Cmd
	group  processGroup
	broker *Broker
}

type SessionOptions struct {
	Client   Client
	Config   Config
	Password string
	Helper   string // Executable used as SSH_ASKPASS.
	Prompt   PromptFunc
	OnEvent  func(Event)
	// OnExit runs once, after every event has been delivered.
	OnExit func(code int)
}

func StartSession(options SessionOptions) (*Session, error) {
	args, err := options.Config.SSHArguments(options.Client.Version)
	if err != nil {
		return nil, err
	}
	if options.Password != "" {
		args = append([]string{"-o", "BatchMode=no", "-o", "PreferredAuthentications=password,keyboard-interactive,publickey"}, args...)
	}
	args = append(append([]string{}, options.Client.ExtraArgs...), args...)

	helper, directory, err := helperCommand(options.Helper)
	if err != nil {
		return nil, err
	}
	broker, err := NewBroker(options.Password, options.Prompt)
	if err != nil {
		return nil, err
	}
	cmd := exec.Command(options.Client.Path, args...)
	cmd.Env = append(sessionEnvironment(os.Environ(), directory),
		"SSH_ASKPASS="+helper, "SSH_ASKPASS_REQUIRE=force",
		"DISPLAY=localbridge", // Clients before 8.4 ignore SSH_ASKPASS without it.
	)
	cmd.Env = append(cmd.Env, broker.Environment()...)
	output := &eventWriter{parser: NewLogParser(options.Config.RemotePort), handle: options.OnEvent}
	cmd.Stderr = output
	// Do not wait forever for a proxy helper that outlives ssh and holds stderr open.
	cmd.WaitDelay = 2 * time.Second
	session := &Session{cmd: cmd, broker: broker}
	session.group.prepare(cmd, options.Client.Version)
	if err := cmd.Start(); err != nil {
		broker.Stop()
		session.group.close()
		return nil, err
	}
	session.group.attach(cmd)
	go func() {
		cmd.Wait()
		output.finish()
		broker.Stop()
		session.group.close()
		options.OnExit(cmd.ProcessState.ExitCode())
	}()
	return session, nil
}

// Stop ends ssh without blocking; OnExit still runs.
func (s *Session) Stop() {
	s.broker.Stop()
	s.group.kill()
}

// helperCommand splits the helper into a plain ASCII file name and its directory, which
// goes on PATH. Windows OpenSSH reads SSH_ASKPASS in the ANSI code page but then treats it
// as UTF-8, so a full path with, say, Chinese characters is never found. Windows itself
// searches PATH, without that conversion.
func helperCommand(path string) (name, directory string, err error) {
	if _, err := os.Stat(path); err != nil {
		return "", "", errors.New("LocalBridge 的程序文件已被移动、改名或删除。请退出后从新位置重新打开。")
	}
	directory, name = filepath.Split(path)
	if !isASCII(name) {
		name = shortName(path)
	}
	if name == "" || !isASCII(name) {
		return "", "", errors.New("程序文件名包含中文等特殊字符，SSH 无法调用。请退出后改名为 LocalBridge.exe 再打开。")
	}
	return name, filepath.Clean(directory), nil
}

func isASCII(text string) bool {
	return !strings.ContainsFunc(text, func(r rune) bool { return r > unicode.MaxASCII })
}

func sessionEnvironment(environment []string, helperDirectory string) []string {
	kept := make([]string, 0, len(environment)+1)
	path := helperDirectory
	for _, entry := range environment {
		name, value, _ := strings.Cut(entry, "=")
		switch strings.ToUpper(name) {
		case "SSH_ASKPASS", "SSH_ASKPASS_REQUIRE", "DISPLAY":
		case "PATH":
			path = value + string(os.PathListSeparator) + helperDirectory
		default:
			kept = append(kept, entry)
		}
	}
	return append(kept, "PATH="+path)
}

// eventWriter is written to by os/exec's copy goroutine, which WaitDelay may abandon.
type eventWriter struct {
	mu     sync.Mutex
	parser *LogParser
	handle func(Event)
	done   bool
}

func (w *eventWriter) Write(data []byte) (int, error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if !w.done {
		for _, event := range w.parser.Consume(data, false) {
			w.handle(event)
		}
	}
	return len(data), nil
}

func (w *eventWriter) finish() {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.done = true
	for _, event := range w.parser.Consume(nil, true) {
		w.handle(event)
	}
}

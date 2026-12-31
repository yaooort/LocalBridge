package bridge

import (
	"bytes"
	"regexp"
	"strings"
)

// hostKeyUnconfirmed is all ssh reveals; the model knows whether the user was asked.
const (
	hostKeyUnconfirmed = "服务器指纹尚未确认。"
	hostKeyDeclined    = "你取消了服务器指纹确认。重新连接并选择「信任并连接」即可继续。"
	hostKeyNotAsked    = "未能弹出服务器指纹确认窗口。请查看「运行日志」，并检查安全软件是否拦截了 LocalBridge。"
)

type EventKind int

const (
	EventAuthenticated EventKind = iota
	EventReady
	EventFailure
	EventDiagnostic
)

type Event struct {
	Kind      EventKind
	Message   string
	Retryable bool
}

// LogParser turns ssh -v output into events. Output may arrive in arbitrary fragments.
type LogParser struct {
	pending []byte
	ready   *regexp.Regexp
}

func NewLogParser(remotePort string) *LogParser {
	return &LogParser{ready: regexp.MustCompile(`listen 127\.0\.0\.1[: ]` + regexp.QuoteMeta(remotePort) + `(?:[, ]|$)`)}
}

func (p *LogParser) Consume(data []byte, final bool) []Event {
	p.pending = append(p.pending, data...)
	var events []Event
	for {
		newline := bytes.IndexByte(p.pending, '\n')
		if newline < 0 {
			break
		}
		if event, ok := p.parse(string(p.pending[:newline])); ok {
			events = append(events, event)
		}
		p.pending = p.pending[newline+1:]
	}
	if final && len(p.pending) > 0 {
		if event, ok := p.parse(string(p.pending)); ok {
			events = append(events, event)
		}
		p.pending = nil
	}
	// Bound memory even if a misbehaving child emits no newline.
	if len(p.pending) > 64*1024 {
		p.pending = nil
	}
	return events
}

func (p *LogParser) parse(raw string) (Event, bool) {
	line := strings.TrimSpace(strings.ToValidUTF8(raw, "\uFFFD"))
	has := func(parts ...string) bool {
		for _, part := range parts {
			if strings.Contains(line, part) {
				return true
			}
		}
		return false
	}
	fail := func(message string, retryable bool) (Event, bool) {
		return Event{Kind: EventFailure, Message: message, Retryable: retryable}, true
	}
	switch {
	case line == "":
		return Event{}, false
	case has("remote forward success for:") && p.ready.MatchString(line):
		return Event{Kind: EventReady}, true
	case has("Authenticated to "):
		return Event{Kind: EventAuthenticated}, true
	case has("ssh_askpass: "): // Before the checks below: it may end in "Permission denied".
		return fail("SSH 无法启动 LocalBridge 的认证助手，请检查安全软件是否拦截了 LocalBridge。（"+line+"）", false)
	case has("REMOTE HOST IDENTIFICATION HAS CHANGED"):
		return fail("服务器指纹发生变化。请先核实服务器身份，并检查 known_hosts。", false)
	case has("Host key verification failed"):
		return fail(hostKeyUnconfirmed, false)
	case has("UNPROTECTED PRIVATE KEY FILE"):
		return fail("私钥文件的权限过宽，SSH 已拒绝使用。请在文件属性的「安全」中只保留你自己的访问权限。", false)
	case has("Permission denied", "Too many authentication failures"):
		return fail("SSH 认证失败。请检查用户名、密码或密钥。", false)
	case has("remote port forwarding failed", "remote forward failure for:"):
		return fail("服务器代理端口被占用，或 SSH 服务禁止端口转发。", false)
	case has("Bad configuration option", "Bad owner or permissions", "no matching "):
		return fail(line, false)
	case has("Could not resolve hostname"):
		return fail("无法解析服务器地址，请检查地址和本机网络。", true)
	case has("Connection refused"):
		return fail("SSH 连接被拒绝，请检查服务器端口和防火墙。", true)
	case has("Operation timed out", "Connection timed out", "Connection reset", "Broken pipe", "Timeout, server", "Network is unreachable"):
		return fail("网络连接中断或超时。", true)
	case has("connect_to ") && has("failed"):
		return Event{Kind: EventDiagnostic, Message: "无法连接目标地址；使用本机代理时，请确认代理软件已启动、端口正确。"}, true
	case strings.HasPrefix(line, "debug"), strings.HasPrefix(line, "OpenSSH"), strings.HasPrefix(line, "Authenticated"), has("ermanently added"):
		return Event{}, false
	}
	return Event{Kind: EventDiagnostic, Message: line}, true
}

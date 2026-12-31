package bridge

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"strings"
	"sync"
	"time"
)

const (
	askPassAddressKey = "LOCALBRIDGE_ASKPASS_ADDRESS"
	askPassTokenKey   = "LOCALBRIDGE_ASKPASS_TOKEN"
	maxMessage        = 16 * 1024
)

// PromptFunc asks the user a question from ssh. It must return when ctx ends.
type PromptFunc func(ctx context.Context, prompt string) (answer string, ok bool)

// Broker is a local, per-connection channel between ssh's askpass helper and the app.
// The password never appears in arguments, the environment, or a file. A prefilled
// password answers one login prompt; everything else goes to the user.
type Broker struct {
	listener net.Listener
	address  string
	token    string
	prompt   PromptFunc
	ctx      context.Context
	cancel   context.CancelFunc

	mu       sync.Mutex
	password string
}

type askPassRequest struct {
	Token  string `json:"token"`
	Prompt string `json:"prompt"`
}

type askPassResponse struct {
	Answer string `json:"answer"`
	OK     bool   `json:"ok"`
}

func NewBroker(password string, prompt PromptFunc) (*Broker, error) {
	listener, address, err := listenPrivate()
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	broker := &Broker{listener: listener, address: address, token: rand.Text(), prompt: prompt, ctx: ctx, cancel: cancel, password: password}
	go broker.accept()
	return broker, nil
}

func (b *Broker) Environment() []string {
	return []string{askPassAddressKey + "=" + b.address, askPassTokenKey + "=" + b.token}
}

func (b *Broker) Stop() {
	b.cancel()
	b.mu.Lock()
	b.password = ""
	b.mu.Unlock()
	b.listener.Close()
}

func (b *Broker) accept() {
	for {
		conn, err := b.listener.Accept()
		if err != nil {
			return
		}
		go b.serve(conn)
	}
}

func (b *Broker) serve(conn net.Conn) {
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(5 * time.Second))
	reader := bufio.NewReader(io.LimitReader(conn, maxMessage))
	line, err := reader.ReadBytes('\n')
	var request askPassRequest
	if err != nil || json.Unmarshal(line, &request) != nil ||
		subtle.ConstantTimeCompare([]byte(request.Token), []byte(b.token)) != 1 {
		return
	}
	conn.SetDeadline(time.Time{}) // A person may take a while to answer.

	answer, ok := b.takePassword(request.Prompt)
	if !ok && b.prompt != nil {
		ctx, cancel := context.WithCancel(b.ctx)
		defer cancel()
		// The helper sends nothing more, so this returns once ssh or the helper is gone.
		go func() { reader.ReadByte(); cancel() }()
		answer, ok = b.prompt(ctx, request.Prompt)
	}
	if b.ctx.Err() != nil {
		return
	}
	data, _ := json.Marshal(askPassResponse{Answer: answer, OK: ok})
	conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	conn.Write(append(data, '\n'))
}

func (b *Broker) takePassword(prompt string) (string, bool) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.password == "" || !isLoginPasswordPrompt(prompt) {
		return "", false
	}
	password := b.password
	b.password = ""
	return password, true
}

func isLoginPasswordPrompt(prompt string) bool {
	lower := strings.ToLower(prompt)
	for _, excluded := range []string{"passphrase", "yes/no", "new password", "retype", "one-time", "one time", "otp", "verification", "token", "security code", "authentication code"} {
		if strings.Contains(lower, excluded) {
			return false
		}
	}
	return strings.Contains(lower, "password")
}

// RunAskPass acts as SSH_ASKPASS when this process was started by one of our ssh
// children. handled is false for a normal launch.
func RunAskPass() (exitCode int, handled bool) {
	address, token := os.Getenv(askPassAddressKey), os.Getenv(askPassTokenKey)
	if address == "" || token == "" {
		return 0, false
	}
	if os.Getenv("SSH_ASKPASS_PROMPT") == "none" {
		return 0, true // A notification that expects no answer.
	}
	// Standard error is inherited from ssh, so problems reach the app's log.
	answer, ok, err := askBroker(address, token, strings.Join(os.Args[1:], " "))
	if err == nil && ok {
		_, err = io.WriteString(os.Stdout, answer+"\n")
	}
	if err != nil {
		fmt.Fprintf(os.Stderr, "LocalBridge 认证助手出错：%v\n", err)
		return 1, true
	}
	if !ok {
		return 1, true
	}
	return 0, true
}

// askBroker reports ok as false when the user declined to answer.
func askBroker(address, token, prompt string) (answer string, ok bool, err error) {
	conn, err := dialPrivate(address)
	if err != nil {
		return "", false, err
	}
	defer conn.Close()
	data, _ := json.Marshal(askPassRequest{Token: token, Prompt: prompt})
	if _, err := conn.Write(append(data, '\n')); err != nil {
		return "", false, err
	}
	line, err := bufio.NewReader(io.LimitReader(conn, maxMessage)).ReadBytes('\n')
	var response askPassResponse
	if err == nil {
		err = json.Unmarshal(line, &response)
	}
	return response.Answer, response.OK, err
}

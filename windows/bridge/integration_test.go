package bridge

import (
	"bufio"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/pem"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"
)

// These tests run the system's real ssh client against an in-process loopback server, so
// they need no account, sshd, or access to the user's SSH configuration. The test binary
// itself plays the askpass helper, as LocalBridge.exe does.

const (
	fixturePassword   = "fixture-pässword-仅测试"
	fixturePassphrase = "fixture-passphrase"
)

func TestMain(m *testing.M) {
	if code, handled := RunAskPass(); handled {
		os.Exit(code)
	}
	os.Exit(m.Run())
}

type fixture struct {
	t        *testing.T
	address  string
	client   Client
	identity string // Encrypted private key accepted by the server.

	mu    sync.Mutex
	conns []net.Conn
}

func newFixture(t *testing.T) *fixture {
	t.Helper()
	client, err := FindClient()
	if err != nil {
		t.Skip(err)
	}
	directory := t.TempDir()
	_, hostKey, _ := ed25519.GenerateKey(rand.Reader)
	hostSigner, _ := ssh.NewSignerFromKey(hostKey)
	userPublic, userKey, _ := ed25519.GenerateKey(rand.Reader)
	authorized, _ := ssh.NewPublicKey(userPublic)
	block, err := ssh.MarshalPrivateKeyWithPassphrase(userKey, "", []byte(fixturePassphrase))
	if err != nil {
		t.Fatal(err)
	}
	f := &fixture{t: t, identity: filepath.Join(directory, "私钥 id")}
	if err := os.WriteFile(f.identity, pem.EncodeToMemory(block), 0o600); err != nil {
		t.Fatal(err)
	}
	serverConfig := &ssh.ServerConfig{
		PasswordCallback: func(_ ssh.ConnMetadata, password []byte) (*ssh.Permissions, error) {
			if string(password) != fixturePassword {
				return nil, fmt.Errorf("wrong password")
			}
			return nil, nil
		},
		PublicKeyCallback: func(_ ssh.ConnMetadata, key ssh.PublicKey) (*ssh.Permissions, error) {
			if string(key.Marshal()) != string(authorized.Marshal()) {
				return nil, fmt.Errorf("unknown key")
			}
			return nil, nil
		},
	}
	serverConfig.AddHostKey(hostSigner)
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	f.address = listener.Addr().String()
	t.Cleanup(func() { listener.Close(); f.dropConnections() })
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			f.mu.Lock()
			f.conns = append(f.conns, conn)
			f.mu.Unlock()
			go serveSSH(conn, serverConfig)
		}
	}()

	_, port, _ := net.SplitHostPort(f.address)
	path := func(name string) string { return filepath.ToSlash(filepath.Join(directory, name)) }
	config := fmt.Sprintf(`Host fixture
    HostName 127.0.0.1
    Port %s
    User tester
    IdentitiesOnly yes
    IdentityAgent none
    IdentityFile "%s"
    UserKnownHostsFile "%s"
    GlobalKnownHostsFile "%s"
`, port, path("no-default-key"), path("known_hosts"), path("no-global-known-hosts"))
	if err := os.WriteFile(filepath.Join(directory, "ssh_config"), []byte(config), 0o600); err != nil {
		t.Fatal(err)
	}
	client.ExtraArgs = []string{"-F", filepath.Join(directory, "ssh_config")}
	f.client = client
	return f
}

func (f *fixture) dropConnections() {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, conn := range f.conns {
		conn.Close()
	}
	f.conns = nil
}

func (f *fixture) config() Config {
	config := testConfig("fixture")
	config.Username, config.SSHPort = "", ""
	config.RemotePort = fmt.Sprint(unusedPort(f.t))
	return config
}

// helper copies the test binary to a path that Windows OpenSSH cannot decode itself.
func (f *fixture) helper() string {
	f.t.Helper()
	executable, err := os.Executable()
	if err != nil {
		f.t.Fatal(err)
	}
	data, err := os.ReadFile(executable)
	if err != nil {
		f.t.Fatal(err)
	}
	directory := filepath.Join(f.t.TempDir(), "下载 文件夹")
	path := filepath.Join(directory, "LocalBridge-test (1).exe")
	if err := os.Mkdir(directory, 0o700); err != nil {
		f.t.Fatal(err)
	}
	if err := os.WriteFile(path, data, 0o700); err != nil {
		f.t.Fatal(err)
	}
	return path
}

func (f *fixture) model(config Config) *Model {
	f.t.Helper()
	helper := f.helper()
	model := NewModel(ModelOptions{
		ConfigPath: filepath.Join(f.t.TempDir(), "LocalBridge", "config.json"),
		Helper:     helper,
		FindClient: func() (Client, error) { return f.client, nil },
		RetryUnit:  20 * time.Millisecond,
	})
	f.t.Cleanup(model.Disconnect)
	model.SetConfig(config)
	return model
}

// serveSSH implements just enough of a server for -N -R.
func serveSSH(conn net.Conn, config *ssh.ServerConfig) {
	defer conn.Close()
	server, channels, requests, err := ssh.NewServerConn(conn, config)
	if err != nil {
		return
	}
	go func() {
		for channel := range channels {
			channel.Reject(ssh.Prohibited, "forwarding only")
		}
	}()
	for request := range requests {
		var forward struct {
			Host string
			Port uint32
		}
		if request.Type != "tcpip-forward" || ssh.Unmarshal(request.Payload, &forward) != nil {
			request.Reply(false, nil)
			continue
		}
		listener, err := net.Listen("tcp", net.JoinHostPort(forward.Host, fmt.Sprint(forward.Port)))
		if err != nil {
			request.Reply(false, nil)
			continue
		}
		defer listener.Close()
		request.Reply(true, nil)
		go func() {
			for {
				incoming, err := listener.Accept()
				if err != nil {
					return
				}
				go func() {
					defer incoming.Close()
					origin := incoming.RemoteAddr().(*net.TCPAddr)
					channel, channelRequests, err := server.OpenChannel("forwarded-tcpip", ssh.Marshal(struct {
						Host       string
						Port       uint32
						OriginHost string
						OriginPort uint32
					}{forward.Host, forward.Port, origin.IP.String(), uint32(origin.Port)}))
					if err != nil {
						return
					}
					defer channel.Close()
					go ssh.DiscardRequests(channelRequests)
					go func() { io.Copy(channel, incoming); channel.CloseWrite() }()
					io.Copy(incoming, channel)
				}()
			}
		}()
	}
}

func unusedPort(t *testing.T) int {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	return listener.Addr().(*net.TCPAddr).Port
}

func waitFor(t *testing.T, model *Model, what string, condition func(Snapshot) bool) Snapshot {
	t.Helper()
	deadline := time.Now().Add(15 * time.Second)
	for {
		snapshot := model.Snapshot()
		if condition(snapshot) {
			return snapshot
		}
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for %s: %+v", what, snapshot)
		}
		time.Sleep(5 * time.Millisecond)
	}
}

func hasState(state string) func(Snapshot) bool {
	return func(s Snapshot) bool { return s.State == state }
}

func waitForPrompt(t *testing.T, model *Model) *Prompt {
	t.Helper()
	return waitFor(t, model, "a prompt", func(s Snapshot) bool { return s.Prompt != nil }).Prompt
}

func trustHost(t *testing.T, model *Model) {
	t.Helper()
	prompt := waitForPrompt(t, model)
	if !prompt.Confirm || !strings.Contains(prompt.Message, "SHA256:") {
		t.Fatalf("expected the host fingerprint first: %+v", prompt)
	}
	model.AnswerPrompt(prompt.ID, "", true)
	waitFor(t, model, "the host prompt to close", func(s Snapshot) bool { return s.Prompt == nil || s.Prompt.ID != prompt.ID })
}

func fetch(t *testing.T, proxy, target string) string {
	t.Helper()
	address, _ := url.Parse(proxy)
	client := &http.Client{Timeout: 5 * time.Second, Transport: &http.Transport{Proxy: http.ProxyURL(address), DisableKeepAlives: true}}
	response, err := client.Get(target)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	body, _ := io.ReadAll(response.Body)
	return string(body)
}

func website(t *testing.T) string {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { io.WriteString(w, "fixture-ok") }))
	t.Cleanup(server.Close)
	return server.URL
}

func waitUntilClosed(t *testing.T, port string) {
	t.Helper()
	for deadline := time.Now().Add(5 * time.Second); ; time.Sleep(10 * time.Millisecond) {
		conn, err := net.Dial("tcp", "127.0.0.1:"+port)
		if err != nil {
			return
		}
		conn.Close()
		if time.Now().After(deadline) {
			t.Fatal("remote port still open")
		}
	}
}

func TestPrefilledPasswordTunnelCarriesTrafficAndStops(t *testing.T) {
	t.Parallel()
	f := newFixture(t)
	config := f.config()
	model := f.model(config)
	model.SetPassword(fixturePassword)
	model.Connect()
	trustHost(t, model)
	snapshot := waitFor(t, model, "connection", hasState(StateConnected))
	if snapshot.ConnectedSince == 0 || snapshot.Prompt != nil {
		t.Errorf("%+v", snapshot)
	}
	if body := fetch(t, snapshot.ProxyURL, website(t)); body != "fixture-ok" {
		t.Error(body)
	}
	saved, err := os.ReadFile(model.options.ConfigPath)
	if err != nil || strings.Contains(string(saved), fixturePassword) {
		t.Errorf("config missing or contains the password: %v", err)
	}
	model.Disconnect()
	if state := model.Snapshot().State; state != StateIdle {
		t.Error(state)
	}
	waitUntilClosed(t, config.RemotePort)
}

func TestPassphrasePromptAndLocalProxyRoute(t *testing.T) {
	t.Parallel()
	f := newFixture(t)
	config := f.config()
	config.IdentityFile = f.identity
	config.RouteMode = RouteLocalProxy
	proxy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "proxied "+r.URL.Host) }))
	defer proxy.Close()
	config.LocalProxyPort = proxy.URL[strings.LastIndex(proxy.URL, ":")+1:]
	model := f.model(config)
	model.Connect()
	trustHost(t, model)
	prompt := waitForPrompt(t, model)
	if !prompt.Passphrase || prompt.Confirm {
		t.Fatalf("%+v", prompt)
	}
	model.AnswerPrompt(prompt.ID, fixturePassphrase, true)
	snapshot := waitFor(t, model, "connection", hasState(StateConnected))
	if body := fetch(t, snapshot.ProxyURL, "http://fixture.invalid/"); body != "proxied fixture.invalid" {
		t.Error(body)
	}
}

func TestRejectedHostKeyAndWrongPasswordDoNotRetry(t *testing.T) {
	t.Parallel()
	f := newFixture(t)
	model := f.model(f.config())
	model.Connect()
	model.AnswerPrompt(waitForPrompt(t, model).ID, "", false)
	if s := waitFor(t, model, "failure", hasState(StateFailed)); s.WantsConnection || s.Detail != hostKeyDeclined {
		t.Errorf("%+v", s)
	}
	model.SetPassword("wrong")
	model.Connect()
	trustHost(t, model)
	if s := waitFor(t, model, "failure", hasState(StateFailed)); s.WantsConnection || !strings.Contains(s.Detail, "认证失败") {
		t.Errorf("%+v", s)
	}
}

func TestOccupiedRemotePortFailsWithoutRetry(t *testing.T) {
	t.Parallel()
	f := newFixture(t)
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	config := f.config()
	config.RemotePort = fmt.Sprint(listener.Addr().(*net.TCPAddr).Port)
	model := f.model(config)
	model.SetPassword(fixturePassword)
	model.Connect()
	trustHost(t, model)
	s := waitFor(t, model, "failure", hasState(StateFailed))
	if !strings.Contains(s.Detail, "端口被占用") {
		t.Errorf("%+v", s)
	}
}

func TestReconnectsAfterDropAndAfterSleep(t *testing.T) {
	t.Parallel()
	f := newFixture(t)
	model := f.model(f.config())
	model.SetPassword(fixturePassword)
	model.Connect()
	trustHost(t, model)
	first := waitFor(t, model, "connection", hasState(StateConnected))
	f.dropConnections()
	second := waitFor(t, model, "reconnection", func(s Snapshot) bool {
		return s.State == StateConnected && s.ConnectedSince > first.ConnectedSince
	})
	model.Sleep()
	if s := model.Snapshot(); s.State != StateReconnecting || !s.WantsConnection || s.ConnectedSince != 0 {
		t.Errorf("%+v", s)
	}
	model.Wake()
	model.Wake() // Windows may report resume more than once.
	third := waitFor(t, model, "connection after wake", func(s Snapshot) bool {
		return s.State == StateConnected && s.ConnectedSince > second.ConnectedSince
	})
	if body := fetch(t, third.ProxyURL, website(t)); body != "fixture-ok" {
		t.Error(body)
	}
}

func TestDisconnectClosesPendingPrompt(t *testing.T) {
	t.Parallel()
	f := newFixture(t)
	model := f.model(f.config())
	model.Connect()
	waitForPrompt(t, model)
	model.Disconnect()
	if s := waitFor(t, model, "prompt removal", func(s Snapshot) bool { return s.Prompt == nil }); s.State != StateIdle {
		t.Errorf("%+v", s)
	}
}

func TestInvalidConfigurationAndMissingClientFailClearly(t *testing.T) {
	t.Parallel()
	model := NewModel(ModelOptions{
		ConfigPath: filepath.Join(t.TempDir(), "config.json"),
		FindClient: func() (Client, error) { return Client{}, fmt.Errorf("no client") },
	})
	model.Connect()
	if s := model.Snapshot(); s.State != StateFailed || s.WantsConnection {
		t.Errorf("%+v", s)
	}
	model.SetConfig(testConfig("server"))
	model.Connect()
	if s := waitFor(t, model, "failure", func(s Snapshot) bool { return s.State == StateFailed }); s.Detail != "no client" || s.WantsConnection {
		t.Errorf("%+v", s)
	}
}

func TestBrokerAnswersOneLoginPromptAndChecksToken(t *testing.T) {
	t.Parallel()
	var asked []string
	broker, err := NewBroker("secret", func(_ context.Context, prompt string) (string, bool) {
		asked = append(asked, prompt)
		return "", false
	})
	if err != nil {
		t.Fatal(err)
	}
	defer broker.Stop()
	if strings.Contains(strings.Join(broker.Environment(), " "), "secret") {
		t.Error("password in environment")
	}
	if _, ok, _ := askBroker(broker.address, "wrong-token", "Password:"); ok || len(asked) != 0 {
		t.Error("accepted a wrong token")
	}
	others := []string{"Are you sure you want to continue connecting (yes/no/[fingerprint])?", "Enter passphrase for key 'identity':", "Verification code:", "One-time password:", "New password:"}
	for _, prompt := range others {
		if _, ok, _ := askBroker(broker.address, broker.token, prompt); ok {
			t.Errorf("password given to %q", prompt)
		}
	}
	if answer, ok, _ := askBroker(broker.address, broker.token, "root@fixture's password:"); !ok || answer != "secret" {
		t.Error("password not delivered")
	}
	if _, ok, _ := askBroker(broker.address, broker.token, "Password:"); ok {
		t.Error("password delivered twice")
	}
	if len(asked) != len(others)+1 {
		t.Error(asked)
	}
	broker.Stop()
	if _, ok, _ := askBroker(broker.address, broker.token, "Password:"); ok {
		t.Error("answered after stop")
	}
}

func TestOversizedRequestIsRejected(t *testing.T) {
	t.Parallel()
	broker, err := NewBroker("secret", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer broker.Stop()
	conn, err := dialPrivate(broker.address)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(3 * time.Second))
	go conn.Write([]byte(strings.Repeat("x", maxMessage+1)))
	if _, err := bufio.NewReader(conn).ReadByte(); err == nil {
		t.Error("expected the connection to close")
	}
}

// If ssh cannot reach the user at all, say so instead of blaming the user.
func TestBrokenHelperIsReported(t *testing.T) {
	t.Parallel()
	f := newFixture(t)
	model := f.model(f.config())
	model.options.Helper = filepath.Join(t.TempDir(), "broken-helper.exe")
	if err := os.WriteFile(model.options.Helper, []byte("not a program"), 0o600); err != nil {
		t.Fatal(err)
	}
	model.Connect()
	if s := waitFor(t, model, "failure", hasState(StateFailed)); s.WantsConnection || !strings.Contains(s.Detail, "认证助手") {
		t.Errorf("%+v", s)
	}
}

func TestHelperIsPassedToSSHAsASCII(t *testing.T) {
	directory := filepath.Join(t.TempDir(), "下载")
	path := filepath.Join(directory, "LocalBridge.exe")
	if _, _, err := helperCommand(path); err == nil || !strings.Contains(err.Error(), "移动") {
		t.Errorf("missing program: %v", err)
	}
	if err := os.Mkdir(directory, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, nil, 0o700); err != nil {
		t.Fatal(err)
	}
	name, found, err := helperCommand(path)
	if err != nil || name != "LocalBridge.exe" || found != directory {
		t.Errorf("%q %q %v", name, found, err)
	}
	environment := sessionEnvironment([]string{"Path=first", "SSH_ASKPASS=other"}, directory)
	if want := "PATH=first" + string(os.PathListSeparator) + directory; len(environment) != 1 || environment[0] != want {
		t.Error(environment)
	}
}

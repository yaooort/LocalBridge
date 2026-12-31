package bridge

import (
	"encoding/json"
	"slices"
	"strings"
	"testing"
)

var modern = Version{9, 5}

func testConfig(host string) Config {
	config := DefaultConfig()
	config.Host = host
	return config
}

func mustArguments(t *testing.T, config Config, version Version) []string {
	t.Helper()
	args, err := config.SSHArguments(version)
	if err != nil {
		t.Fatal(err)
	}
	return args
}

func TestAliasKeepsItsOwnUserAndPort(t *testing.T) {
	config := testConfig("production-alias")
	config.Username, config.SSHPort = "", ""
	args := mustArguments(t, config, modern)
	if slices.Contains(args, "-p") || slices.Contains(args, "-l") {
		t.Fatalf("alias settings overridden: %v", args)
	}
	for _, want := range []string{"127.0.0.1:18080", "ExitOnForwardFailure=yes", "ControlPath=none", "SessionType=none"} {
		if !slices.Contains(args, want) {
			t.Errorf("missing %s in %v", want, args)
		}
	}
	if config.ProxyURL() != "socks5h://127.0.0.1:18080" {
		t.Error(config.ProxyURL())
	}
}

func TestOlderClientsDoNotReceiveUnknownOptions(t *testing.T) {
	args := strings.Join(mustArguments(t, testConfig("server"), Version{8, 1}), " ")
	if strings.Contains(args, "SessionType") || strings.Contains(args, "ForkAfterAuthentication") {
		t.Fatal(args)
	}
}

func TestLocalProxyUsesMatchingScheme(t *testing.T) {
	config := testConfig("example.com")
	config.RouteMode = RouteLocalProxy
	if !slices.Contains(mustArguments(t, config, modern), "127.0.0.1:18080:127.0.0.1:7890") {
		t.Error("missing forward to the local proxy")
	}
	if config.ProxyURL() != "http://127.0.0.1:18080" {
		t.Error(config.ProxyURL())
	}
	config.LocalProxyProtocol = ProxySOCKS5
	if config.ProxyURL() != "socks5h://127.0.0.1:18080" {
		t.Error(config.ProxyURL())
	}
}

func TestRejectsOptionInjectionAndInvalidPorts(t *testing.T) {
	for _, host := range []string{"", "-oProxyCommand=whoami", "user@server", "server name", "server\nother"} {
		if _, err := testConfig(host).SSHArguments(modern); err == nil {
			t.Errorf("accepted host %q", host)
		}
	}
	for _, port := range []string{"0", "22", "65536", "18080\n-R", "1.5", "+18080", "１８０８０"} {
		config := testConfig("server")
		config.RemotePort = port
		if _, err := config.SSHArguments(modern); err == nil {
			t.Errorf("accepted port %q", port)
		}
	}
}

func TestIdentityPathIsOneTrimmedArgument(t *testing.T) {
	config := testConfig(" example.com ")
	config.Username, config.SSHPort = " deploy ", " 2222 "
	config.IdentityFile = `"C:\Users\示例 用户\.ssh\id_ed25519"`
	args := mustArguments(t, config, modern)
	for _, want := range []string{`C:\Users\示例 用户\.ssh\id_ed25519`, "deploy", "2222"} {
		if !slices.Contains(args, want) {
			t.Errorf("missing %q in %v", want, args)
		}
	}
	if args[len(args)-1] != "example.com" {
		t.Error(args)
	}
}

// Settings exported by the macOS app must stay readable.
func TestDecodesMacConfiguration(t *testing.T) {
	config := DefaultConfig()
	data := `{"host":"server","username":"root","sshPort":"22","remotePort":"18081","identityFile":"","routeMode":"localProxy","localProxyPort":"7890","localProxyProtocol":"socks5","autoReconnect":false,"connectOnLaunch":true}`
	if err := json.Unmarshal([]byte(data), &config); err != nil {
		t.Fatal(err)
	}
	if config.RouteMode != RouteLocalProxy || config.LocalProxyProtocol != ProxySOCKS5 || config.AutoReconnect || !config.ConnectOnLaunch || config.RemotePort != "18081" {
		t.Errorf("%+v", config)
	}
}

func TestParsesClientVersions(t *testing.T) {
	for text, want := range map[string]Version{
		"OpenSSH_for_Windows_8.1p1, LibreSSL 3.0.2": {8, 1},
		"OpenSSH_for_Windows_9.5p1, LibreSSL 3.8.2": {9, 5},
		"OpenSSH_10.5p1, LibreSSL 3.3.6":            {10, 5},
	} {
		if got, ok := parseVersion(text); !ok || got != want {
			t.Errorf("%s: %v %v", text, got, ok)
		}
	}
	if _, ok := parseVersion("not ssh"); ok {
		t.Error("accepted garbage")
	}
}

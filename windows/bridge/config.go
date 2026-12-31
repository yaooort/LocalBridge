// Package bridge holds the platform-neutral core of LocalBridge for Windows: SSH
// arguments, log parsing, the askpass channel and the connection state machine.
// It mirrors Sources/BridgeCore and BridgeModel.swift of the macOS app.
package bridge

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

const (
	RouteDirect     = "direct"
	RouteLocalProxy = "localProxy"
	ProxyHTTP       = "http"
	ProxySOCKS5     = "socks5"
)

// Config uses the same JSON keys as TunnelConfiguration in the macOS app. It never
// contains a password.
type Config struct {
	Host               string `json:"host"`
	Username           string `json:"username"`
	SSHPort            string `json:"sshPort"`
	RemotePort         string `json:"remotePort"`
	IdentityFile       string `json:"identityFile"`
	RouteMode          string `json:"routeMode"`
	LocalProxyPort     string `json:"localProxyPort"`
	LocalProxyProtocol string `json:"localProxyProtocol"`
	AutoReconnect      bool   `json:"autoReconnect"`
	ConnectOnLaunch    bool   `json:"connectOnLaunch"`
}

func DefaultConfig() Config {
	return Config{
		Username: "root", SSHPort: "22", RemotePort: "18080",
		RouteMode: RouteDirect, LocalProxyPort: "7890", LocalProxyProtocol: ProxyHTTP,
		AutoReconnect: true,
	}
}

func (c Config) ProxyURL() string {
	scheme := "socks5h"
	if c.RouteMode == RouteLocalProxy && c.LocalProxyProtocol == ProxyHTTP {
		scheme = "http"
	}
	return scheme + "://127.0.0.1:" + strings.TrimSpace(c.RemotePort)
}

func (c Config) Destination() string {
	if c.Username == "" {
		return c.Host
	}
	return c.Username + "@" + c.Host
}

func (c Config) PythonExample() string {
	return fmt.Sprintf(`import requests

proxy = "%s"
response = requests.get(
    "https://httpbin.org/ip",
    proxies={"http": proxy, "https": proxy},
    timeout=30,
)
print(response.text)`, c.ProxyURL())
}

func (c Config) EnvironmentExample() string {
	return fmt.Sprintf("export HTTP_PROXY='%[1]s'\nexport HTTPS_PROXY='%[1]s'\npython3 your_script.py", c.ProxyURL())
}

func (c Config) CurlExample() string {
	return `curl --noproxy "" --proxy ` + c.ProxyURL() + " --max-time 20 https://httpbin.org/ip"
}

var (
	hostPattern = regexp.MustCompile(`^[A-Za-z0-9_\[\]:][A-Za-z0-9_.:\[\]-]*$`)
	userPattern = regexp.MustCompile(`^[A-Za-z0-9_][A-Za-z0-9_.-]*$`)
	portPattern = regexp.MustCompile(`^[0-9]{1,5}$`)
)

// Validated returns a trimmed copy, or an error suitable for display.
func (c Config) Validated() (Config, error) {
	for _, field := range []*string{&c.Host, &c.Username, &c.SSHPort, &c.RemotePort, &c.LocalProxyPort, &c.IdentityFile} {
		*field = strings.TrimSpace(*field)
	}
	if c.Host == "" {
		return c, errors.New("请填写服务器地址或 SSH 别名。")
	}
	if len(c.Host) >= 256 || !hostPattern.MatchString(c.Host) {
		return c, errors.New("服务器地址应为域名、IP 或 SSH 别名，不要包含用户名或空格。")
	}
	if c.Username != "" && !userPattern.MatchString(c.Username) {
		return c, errors.New("SSH 用户名格式不正确。")
	}
	if c.SSHPort != "" {
		if err := validatePort(c.SSHPort, "SSH 端口", 1); err != nil {
			return c, err
		}
	}
	if err := validatePort(c.RemotePort, "服务器代理端口", 1024); err != nil {
		return c, err
	}
	if c.RouteMode == RouteLocalProxy {
		if err := validatePort(c.LocalProxyPort, "本机代理端口", 1); err != nil {
			return c, err
		}
	}
	// Explorer's "Copy as path" wraps the path in quotes.
	c.IdentityFile = strings.Trim(c.IdentityFile, `"`)
	if strings.ContainsAny(c.IdentityFile, "\r\n\x00") {
		return c, errors.New("密钥路径格式不正确。")
	}
	return c, nil
}

func validatePort(text, name string, minimum int) error {
	value, err := strconv.Atoi(text)
	if err != nil || !portPattern.MatchString(text) || value < minimum || value > 65535 {
		return fmt.Errorf("%s需要填写 %d–65535 之间的整数。", name, minimum)
	}
	return nil
}

func expandHome(path string) string {
	if path == "~" || strings.HasPrefix(path, "~/") || strings.HasPrefix(path, `~\`) {
		if home, err := os.UserHomeDir(); err == nil {
			return filepath.Join(home, path[1:])
		}
	}
	return path
}

// SSHArguments builds the ssh command line. Options unknown to older clients are left
// out: Windows 10 may still ship OpenSSH 8.1, which rejects unknown options.
func (c Config) SSHArguments(version Version) ([]string, error) {
	c, err := c.Validated()
	if err != nil {
		return nil, err
	}
	args := []string{
		"-N", "-T", "-v",
		"-o", "ControlMaster=no", "-o", "ControlPath=none", "-o", "ControlPersist=no",
		"-o", "RemoteCommand=none", "-o", "PermitLocalCommand=no",
		"-o", "ExitOnForwardFailure=yes",
		"-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
		"-o", "ConnectTimeout=12", "-o", "ConnectionAttempts=1",
		"-o", "StrictHostKeyChecking=ask", "-o", "NumberOfPasswordPrompts=1",
	}
	if version.AtLeast(8, 7) {
		args = append(args, "-o", "ForkAfterAuthentication=no", "-o", "SessionType=none")
	}
	if c.SSHPort != "" {
		args = append(args, "-p", c.SSHPort)
	}
	if c.Username != "" {
		args = append(args, "-l", c.Username)
	}
	if c.IdentityFile != "" {
		args = append(args, "-i", expandHome(c.IdentityFile))
	}
	forward := "127.0.0.1:" + c.RemotePort
	if c.RouteMode == RouteLocalProxy {
		forward += ":127.0.0.1:" + c.LocalProxyPort
	}
	return append(args, "-R", forward, c.Host), nil
}

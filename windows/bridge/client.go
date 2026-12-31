package bridge

import (
	"context"
	"errors"
	"os/exec"
	"regexp"
	"strconv"
	"time"
)

type Version struct{ Major, Minor int }

func (v Version) AtLeast(major, minor int) bool {
	return v.Major > major || v.Major == major && v.Minor >= minor
}

var versionPattern = regexp.MustCompile(`OpenSSH(?:_for_Windows)?_(\d+)\.(\d+)`)

func parseVersion(text string) (Version, bool) {
	match := versionPattern.FindStringSubmatch(text)
	if match == nil {
		return Version{}, false
	}
	major, _ := strconv.Atoi(match[1])
	minor, _ := strconv.Atoi(match[2])
	return Version{major, minor}, true
}

// Client is an installed OpenSSH client.
type Client struct {
	Path    string
	Version Version
	// ExtraArgs are placed before all other arguments. Tests use them to avoid the
	// user's own SSH configuration.
	ExtraArgs []string
}

// FindClient prefers the Windows system client, and only falls back to another
// installation when the system one is missing or too old for reliable askpass support.
func FindClient() (Client, error) {
	var best Client
	for _, path := range clientCandidates() {
		version, ok := clientVersion(path)
		if !ok || !version.AtLeast(7, 6) { // 7.6 introduced dynamic remote forwarding.
			continue
		}
		if version.AtLeast(8, 7) {
			return Client{Path: path, Version: version}, nil
		}
		if best.Path == "" || version.AtLeast(best.Version.Major, best.Version.Minor+1) {
			best = Client{Path: path, Version: version}
		}
	}
	if best.Path == "" {
		return best, errors.New("未找到可用的 OpenSSH 客户端。请在 Windows「设置」的「可选功能」中添加「OpenSSH 客户端」后重试。")
	}
	return best, nil
}

func clientVersion(path string) (Version, bool) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, path, "-V")
	hideWindow(cmd)
	output, err := cmd.CombinedOutput()
	if err != nil {
		return Version{}, false
	}
	return parseVersion(string(output))
}

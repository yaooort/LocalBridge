//go:build !windows

package bridge

// Lets the core be developed and tested on macOS and Linux. The macOS product is the
// Swift app in the repository root.

import (
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"time"
)

type privateListener struct {
	net.Listener
	directory string
}

func (l privateListener) Close() error {
	err := l.Listener.Close()
	os.RemoveAll(l.directory)
	return err
}

func listenPrivate() (net.Listener, string, error) {
	directory, err := os.MkdirTemp("/tmp", "localbridge-") // Created with mode 0700.
	if err != nil {
		return nil, "", err
	}
	address := filepath.Join(directory, "auth.sock")
	listener, err := net.Listen("unix", address)
	if err != nil {
		os.RemoveAll(directory)
		return nil, "", err
	}
	return privateListener{listener, directory}, address, nil
}

func dialPrivate(address string) (net.Conn, error) {
	return net.DialTimeout("unix", address, 5*time.Second)
}

func clientCandidates() []string {
	if path, err := exec.LookPath("ssh"); err == nil {
		return []string{path}
	}
	return nil
}

func hideWindow(*exec.Cmd) {}

type processGroup struct{ cmd *exec.Cmd }

func (g *processGroup) prepare(cmd *exec.Cmd, _ Version) {
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
}
func (g *processGroup) attach(cmd *exec.Cmd) { g.cmd = cmd }
func (g *processGroup) kill()                { syscall.Kill(-g.cmd.Process.Pid, syscall.SIGTERM) }
func (g *processGroup) close()               {}

func shortName(string) string { return "" }

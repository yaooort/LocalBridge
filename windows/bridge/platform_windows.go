package bridge

import (
	"crypto/rand"
	"errors"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"github.com/Microsoft/go-winio"
	"golang.org/x/sys/windows"
)

// listenPrivate creates a named pipe that only the current Windows user can open.
func listenPrivate() (net.Listener, string, error) {
	user, err := windows.GetCurrentProcessToken().GetTokenUser()
	if err != nil {
		return nil, "", errors.New("无法创建本机 SSH 认证通道。")
	}
	address := `\\.\pipe\localbridge-` + rand.Text()
	listener, err := winio.ListenPipe(address, &winio.PipeConfig{
		SecurityDescriptor: "D:P(A;;GA;;;" + user.User.Sid.String() + ")",
	})
	if err != nil {
		return nil, "", errors.New("无法启动本机 SSH 认证通道。")
	}
	return listener, address, nil
}

func dialPrivate(address string) (net.Conn, error) {
	timeout := 5 * time.Second
	return winio.DialPipe(address, &timeout)
}

func clientCandidates() []string {
	var paths []string
	add := func(root string, parts ...string) {
		if root != "" {
			paths = append(paths, filepath.Join(append([]string{root}, parts...)...))
		}
	}
	add(os.Getenv("SystemRoot"), "System32", "OpenSSH", "ssh.exe")
	add(os.Getenv("ProgramFiles"), "OpenSSH", "ssh.exe")
	if path, err := exec.LookPath("ssh.exe"); err == nil {
		paths = append(paths, path)
	}
	add(os.Getenv("ProgramFiles"), "Git", "usr", "bin", "ssh.exe")
	return paths
}

func hideWindow(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: windows.CREATE_NO_WINDOW}
}

// processGroup is a job object, so ssh and its helpers cannot outlive the app even if
// the app crashes.
type processGroup struct {
	mu     sync.Mutex
	job    windows.Handle
	cmd    *exec.Cmd
	closed bool
}

func (g *processGroup) prepare(cmd *exec.Cmd, version Version) {
	hideWindow(cmd)
	if !version.AtLeast(8, 4) {
		// Without SSH_ASKPASS_REQUIRE, ssh only uses askpass when it has no console.
		cmd.SysProcAttr.CreationFlags = windows.DETACHED_PROCESS
	}
	job, err := windows.CreateJobObject(nil, nil)
	if err != nil {
		return
	}
	info := windows.JOBOBJECT_EXTENDED_LIMIT_INFORMATION{}
	info.BasicLimitInformation.LimitFlags = windows.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
	if _, err := windows.SetInformationJobObject(job, windows.JobObjectExtendedLimitInformation,
		uintptr(unsafe.Pointer(&info)), uint32(unsafe.Sizeof(info))); err != nil {
		windows.CloseHandle(job)
		return
	}
	g.job = job
}

func (g *processGroup) attach(cmd *exec.Cmd) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.cmd = cmd
	if g.job == 0 {
		return
	}
	process, err := windows.OpenProcess(windows.PROCESS_SET_QUOTA|windows.PROCESS_TERMINATE, false, uint32(cmd.Process.Pid))
	if err != nil {
		return
	}
	defer windows.CloseHandle(process)
	windows.AssignProcessToJobObject(g.job, process)
}

func (g *processGroup) kill() {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.closed {
		return
	}
	if g.job != 0 {
		windows.TerminateJobObject(g.job, 1)
	}
	if g.cmd != nil {
		g.cmd.Process.Kill() // Covers a failed job assignment; harmless after exit.
	}
}

func (g *processGroup) close() {
	g.mu.Lock()
	defer g.mu.Unlock()
	if !g.closed && g.job != 0 {
		windows.CloseHandle(g.job)
	}
	g.closed = true
}

// shortName returns the 8.3 file name, or "" where the volume does not provide one.
func shortName(path string) string {
	long, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return ""
	}
	buffer := make([]uint16, windows.MAX_LONG_PATH)
	length, err := windows.GetShortPathName(long, &buffer[0], uint32(len(buffer)))
	if err != nil || length == 0 || int(length) > len(buffer) {
		return ""
	}
	return filepath.Base(windows.UTF16ToString(buffer[:length]))
}

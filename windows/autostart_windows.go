package main

import (
	"errors"

	"golang.org/x/sys/windows/registry"
)

const (
	runKey      = `Software\Microsoft\Windows\CurrentVersion\Run`
	approvedKey = `Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run`
	runValue    = "LocalBridge"
)

// autostart manages the per-user startup entry, which needs no administrator rights.
type autostart struct{ executable string }

type autostartStatus struct {
	Enabled bool `json:"enabled"`
	// Blocked means the user turned the entry off in Task Manager or Windows Settings.
	Blocked bool `json:"blocked"`
}

func (a autostart) command() string { return `"` + a.executable + `" ` + backgroundFlag }

func (a autostart) status() autostartStatus {
	if _, err := readRunValue(); err != nil {
		return autostartStatus{}
	}
	status := autostartStatus{Enabled: true}
	key, err := registry.OpenKey(registry.CURRENT_USER, approvedKey, registry.QUERY_VALUE)
	if err != nil {
		return status
	}
	defer key.Close()
	// Windows stores the switch in the lowest bit of the first byte.
	if data, _, err := key.GetBinaryValue(runValue); err == nil && len(data) > 0 {
		status.Blocked = data[0]&1 == 1
	}
	return status
}

func (a autostart) set(enabled bool) error {
	key, _, err := registry.CreateKey(registry.CURRENT_USER, runKey, registry.SET_VALUE)
	if err != nil {
		return err
	}
	defer key.Close()
	if enabled {
		return key.SetStringValue(runValue, a.command())
	}
	if err := key.DeleteValue(runValue); err != nil && !errors.Is(err, registry.ErrNotExist) {
		return err
	}
	return nil
}

// refreshPath keeps an existing entry working after the executable has been moved.
func (a autostart) refreshPath() error {
	current, err := readRunValue()
	if errors.Is(err, registry.ErrNotExist) || err == nil && current == a.command() {
		return nil
	}
	if err != nil {
		return err
	}
	return a.set(true)
}

func readRunValue() (string, error) {
	key, err := registry.OpenKey(registry.CURRENT_USER, runKey, registry.QUERY_VALUE)
	if err != nil {
		return "", err
	}
	defer key.Close()
	value, _, err := key.GetStringValue(runValue)
	return value, err
}

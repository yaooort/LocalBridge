package bridge

import (
	"reflect"
	"testing"
)

const readyLine = "debug1: remote forward success for: listen 127.0.0.1:18080, connect socks:0\r\n"

func TestReadyOnlyForRequestedPort(t *testing.T) {
	parser := NewLogParser("18080")
	if got := parser.Consume([]byte("Authenticated to server using \"publickey\".\r\n"), false); len(got) != 1 || got[0].Kind != EventAuthenticated {
		t.Error(got)
	}
	if got := parser.Consume([]byte("debug1: remote forward success for: listen 127.0.0.1:18081, connect socks:0\n"), false); got != nil {
		t.Error(got)
	}
	if got := parser.Consume([]byte(readyLine), false); len(got) != 1 || got[0].Kind != EventReady {
		t.Error(got)
	}
}

func TestFragmentedUTF8Output(t *testing.T) {
	parser := NewLogParser("18080")
	var events []Event
	for _, value := range []byte("说明\n" + readyLine) {
		events = append(events, parser.Consume([]byte{value}, false)...)
	}
	if want := []Event{{Kind: EventDiagnostic, Message: "说明"}, {Kind: EventReady}}; !reflect.DeepEqual(events, want) {
		t.Error(events)
	}
}

func TestFailuresAreClassified(t *testing.T) {
	for line, retryable := range map[string]bool{
		"Permission denied (publickey,password).":                        false,
		"Error: remote port forwarding failed for listen port 18080":     false,
		"Host key verification failed.":                                  false,
		"@         WARNING: UNPROTECTED PRIVATE KEY FILE!          @":    false,
		"ssh: connect to host server port 22: Connection refused":        true,
		"ssh: connect to host server port 22: Connection timed out":      true,
		"client_loop: send disconnect: Connection reset":                 true,
		"ssh: Could not resolve hostname server: No such host is known.": true,
	} {
		// No trailing newline: the last line must be flushed at exit.
		parser := NewLogParser("18080")
		if got := parser.Consume([]byte(line), false); got != nil {
			t.Error(got)
		}
		got := parser.Consume(nil, true)
		if len(got) != 1 || got[0].Kind != EventFailure || got[0].Retryable != retryable {
			t.Errorf("%s: %+v", line, got)
		}
	}
}

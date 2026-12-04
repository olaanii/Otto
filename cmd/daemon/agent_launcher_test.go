package main

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestLaunchAgentHandshakeURL(t *testing.T) {
	origStarter := startDetachedCmd
	var mu sync.Mutex
	var cmds []*exec.Cmd
	done := make(chan struct{}, 2)
	startDetachedCmd = func(cmd *exec.Cmd) error {
		mu.Lock()
		cmds = append(cmds, cmd)
		mu.Unlock()
		done <- struct{}{}
		return nil
	}
	t.Cleanup(func() {
		startDetachedCmd = origStarter
	})

	url := launchAgentHandshake("antigravity", `E:\my files\flutter\mmm\Otto`, "token123")
	if !strings.Contains(url, "token=token123") || !strings.Contains(url, "agentId=antigravity") {
		t.Fatalf("Unexpected auth URL: %s", url)
	}

	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("timed out waiting for browser command dispatch")
	}

	mu.Lock()
	defer mu.Unlock()
	if len(cmds) == 0 {
		t.Fatal("expected browser launch command")
	}
	last := cmds[len(cmds)-1]
	if strings.EqualFold(filepath.Base(last.Path), "cmd.exe") || strings.EqualFold(filepath.Base(last.Path), "cmd") {
		t.Fatalf("browser launch must not use cmd.exe, got %v", last.Args)
	}
}

func TestValidateAndBuildBrowserCommand(t *testing.T) {
	validURLs := []string{
		"http://localhost:3000/agents/authorize?agentId=antigravity&token=hs_123&workspace=E%3A%5Cmy+files",
		"http://127.0.0.1:3000/callback?code=abc&state=xyz",
		"https://github.com/login/oauth/authorize?client_id=123&scope=repo",
	}
	for _, u := range validURLs {
		winCmd, err := buildBrowserCommand("windows", u)
		if err != nil {
			t.Fatalf("expected valid URL %q to succeed on windows, got %v", u, err)
		}
		wantArgs := []string{"rundll32.exe", "url.dll,FileProtocolHandler", u}
		if !reflect.DeepEqual(winCmd.Args, wantArgs) {
			t.Fatalf("windows browser cmd args = %v, want %v", winCmd.Args, wantArgs)
		}

		macCmd, err := buildBrowserCommand("darwin", u)
		if err != nil || !reflect.DeepEqual(macCmd.Args, []string{"open", u}) {
			t.Fatalf("darwin browser cmd = (%v, %v)", macCmd.Args, err)
		}

		linCmd, err := buildBrowserCommand("linux", u)
		if err != nil || !reflect.DeepEqual(linCmd.Args, []string{"xdg-open", u}) {
			t.Fatalf("linux browser cmd = (%v, %v)", linCmd.Args, err)
		}
	}

	invalidURLs := []string{
		"",
		"javascript:alert(1)",
		"file:///C:/Windows/System32/calc.exe",
		"http://evil.com/phish",
		"http://localhost.evil.com/phish",
		"http://localhost@evil.com/phish",
		"http://localhost:3000/?q=1|calc.exe",
		"http://localhost:3000/?q=1;calc.exe",
		"http://localhost:3000/?q=$(calc)",
		"http://localhost:3000/?q=`calc`",
		"http://localhost:3000/?q=hello world",
		"http://localhost:3000/\nwhoami",
		"http://localhost:3000/foo&bar?x=1",
	}
	for _, bad := range invalidURLs {
		if _, err := buildBrowserCommand("windows", bad); err == nil {
			t.Fatalf("expected unsafe URL %q to be rejected", bad)
		}
	}
}

func TestResolveIdeExecutableWithoutCmd(t *testing.T) {
	tmp := t.TempDir()
	codeExe := filepath.Join(tmp, "VSCode", "Code.exe")
	codeCmd := filepath.Join(tmp, "VSCode", "bin", "code.cmd")
	cursorExe := filepath.Join(tmp, "Cursor", "Cursor.exe")
	cursorCmd := filepath.Join(tmp, "Cursor", "resources", "app", "bin", "cursor.cmd")

	for _, f := range []string{codeExe, codeCmd, cursorExe, cursorCmd} {
		if err := os.MkdirAll(filepath.Dir(f), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(f, []byte("stub"), 0755); err != nil {
			t.Fatal(err)
		}
	}

	lookPath := func(name string) (string, error) {
		switch name {
		case "code":
			return codeCmd, nil
		case "cursor":
			return cursorCmd, nil
		default:
			return "", errors.New("not found")
		}
	}

	gotCode, ok := resolveIdeExecutableWithEnv("vscode", "windows", "", "", lookPath)
	if !ok || gotCode != codeExe {
		t.Fatalf("resolveIdeExecutable(vscode) = (%q, %v), want (%q, true)", gotCode, ok, codeExe)
	}

	gotCursor, ok := resolveIdeExecutableWithEnv("cursor", "windows", "", "", lookPath)
	if !ok || gotCursor != cursorExe {
		t.Fatalf("resolveIdeExecutable(cursor) = (%q, %v), want (%q, true)", gotCursor, ok, cursorExe)
	}

	if _, ok := resolveIdeExecutableWithEnv("unknown", "windows", "", "", lookPath); ok {
		t.Fatal("expected unknown IDE to return ok=false")
	}
}

func TestLaunchAgentHandshake_Allowlist(t *testing.T) {
	for _, allowed := range []string{"antigravity", "cursor", "vscode"} {
		if !isAllowedAgentID(allowed) {
			t.Errorf("expected %q to be allowed", allowed)
		}
		if u := launchAgentHandshake(allowed, "C:/test/repo", "tok"); u == "" {
			t.Errorf("expected non-empty auth URL for %q", allowed)
		}
	}

	for _, disallowed := range []string{"", "evil&calc.exe", "../sh", "bash", "antigravity;whoami"} {
		if isAllowedAgentID(disallowed) {
			t.Errorf("expected %q to be rejected", disallowed)
		}
		if u := launchAgentHandshake(disallowed, "C:/test/repo", "tok"); u != "" {
			t.Errorf("expected empty auth URL for disallowed agentID %q, got %s", disallowed, u)
		}
	}
}

func TestProvisionOttoBridge(t *testing.T) {
	tmpDir := t.TempDir()
	provisionOttoBridge(tmpDir)

	rulePath := filepath.Join(tmpDir, ".agents", "rules", "otto.md")
	data, err := os.ReadFile(rulePath)
	if err != nil {
		t.Fatalf("Failed to read provisioned rule: %v", err)
	}
	if !strings.Contains(string(data), "http://localhost:3000") {
		t.Fatalf("Rule does not contain daemon address: %s", string(data))
	}
}

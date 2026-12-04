package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestLaunchAgentHandshakeURL(t *testing.T) {
	url := launchAgentHandshake("antigravity", "C:/test/repo", "token123")
	if !strings.Contains(url, "token=token123") || !strings.Contains(url, "agentId=antigravity") {
		t.Fatalf("Unexpected auth URL: %s", url)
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

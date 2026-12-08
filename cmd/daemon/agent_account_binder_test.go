package main

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/otto-git/otto/internal/llm"
)

func TestDiscoverAgentAccountsMatchesClaudeEmail(t *testing.T) {
	tmpHome := t.TempDir()
	claudeCfg := `{"oauthAccount":{"emailAddress":"dev@acme.io","organizationName":"Acme"}}`
	if err := os.WriteFile(filepath.Join(tmpHome, ".claude.json"), []byte(claudeCfg), 0o600); err != nil {
		t.Fatalf("write .claude.json: %v", err)
	}

	fakeLookPath := func(name string) (string, error) {
		if name == "claude" {
			return "/usr/local/bin/claude", nil
		}
		return "", os.ErrNotExist
	}

	// Case-insensitive match
	bindings := discoverAgentAccountsWithEnv("DEV@ACME.IO", tmpHome, "", fakeLookPath)
	var foundClaude *AgentAccountBinding
	for i := range bindings {
		if bindings[i].AgentID == "claude" {
			foundClaude = &bindings[i]
			break
		}
	}
	if foundClaude == nil {
		t.Fatal("expected claude binding in results")
	}
	if !foundClaude.Installed || !foundClaude.EmailMatched || !foundClaude.Connected {
		t.Fatalf("expected installed, emailMatched, connected claude binding; got %+v", *foundClaude)
	}
	if foundClaude.AccountEmail != "dev@acme.io" {
		t.Fatalf("expected accountEmail dev@acme.io, got %q", foundClaude.AccountEmail)
	}

	// Non-matching email must NOT auto-connect
	mismatch := discoverAgentAccountsWithEnv("other@acme.io", tmpHome, "", fakeLookPath)
	for _, b := range mismatch {
		if b.AgentID == "claude" && (b.EmailMatched || b.Connected) {
			t.Fatalf("expected mismatch not to connect claude; got %+v", b)
		}
	}
}

func TestCliHarnessProviderGenerate(t *testing.T) {
	var capturedPrompt string
	var capturedAgent string
	prov := &CliHarnessProvider{
		id:           "claude",
		name:         "Claude Code",
		binaryPath:   "/usr/local/bin/claude",
		model:        "claude-code-cli",
		accountEmail: "dev@acme.io",
		runner: func(_ context.Context, agentID, _ string, prompt string) (string, error) {
			capturedAgent = agentID
			capturedPrompt = prompt
			return "feat(auth): enforce fail-closed session gate", nil
		},
	}

	resp, err := prov.Generate(context.Background(), llm.CompletionRequest{
		Messages: []llm.Message{
			{Role: "system", Content: "Be concise."},
			{Role: "user", Content: "Write a commit message."},
		},
	})
	if err != nil {
		t.Fatalf("Generate failed: %v", err)
	}
	if capturedAgent != "claude" {
		t.Fatalf("expected agent claude, got %q", capturedAgent)
	}
	if !strings.Contains(capturedPrompt, "[System]\nBe concise.") || !strings.Contains(capturedPrompt, "[User]\nWrite a commit message.") {
		t.Fatalf("unexpected formatted prompt: %q", capturedPrompt)
	}
	if resp.Provider != "claude" || resp.Content != "feat(auth): enforce fail-closed session gate" {
		t.Fatalf("unexpected response: %+v", resp)
	}
}

func TestGatewayRegistersMatchedCliHarness(t *testing.T) {
	s, _ := setupTestServer(t)
	s.mu.Lock()
	s.linkedAgents = []AgentAccountBinding{
		{
			AgentID:      "claude",
			Name:         "Claude Code",
			Installed:    true,
			BinaryPath:   "/usr/local/bin/claude",
			AccountEmail: "dev@acme.io",
			EmailMatched: true,
			Connected:    true,
			Model:        "claude-code-cli",
		},
	}
	gw := s.buildConfiguredLLMGatewayLocked()
	s.mu.Unlock()

	p, ok := gw.GetProvider("claude")
	if !ok || p == nil {
		t.Fatal("expected claude CLI harness provider to be registered in gateway")
	}
	if !p.IsAvailable(context.Background()) {
		t.Fatal("expected registered claude provider to be available")
	}
}

func TestLoadDotEnvFromPath(t *testing.T) {
	tmpDir := t.TempDir()
	envPath := filepath.Join(tmpDir, ".env")
	content := "# comment\nCLERK_PUBLISHABLE_KEY=\"pk_test_dG91Z2gtZXNjYXJnb3QtNzQ2NS5hY2NvdW50cy5kZXYk\"\nCLERK_SECRET_KEY='sk_test_example'\n"
	if err := os.WriteFile(envPath, []byte(content), 0o600); err != nil {
		t.Fatalf("write .env: %v", err)
	}
	t.Setenv("CLERK_PUBLISHABLE_KEY", "")
	t.Setenv("CLERK_SECRET_KEY", "")

	loadDotEnvFromPath(envPath)

	if got := os.Getenv("CLERK_PUBLISHABLE_KEY"); got != "pk_test_dG91Z2gtZXNjYXJnb3QtNzQ2NS5hY2NvdW50cy5kZXYk" {
		t.Fatalf("expected CLERK_PUBLISHABLE_KEY loaded from .env, got %q", got)
	}
	if got := os.Getenv("CLERK_SECRET_KEY"); got != "sk_test_example" {
		t.Fatalf("expected CLERK_SECRET_KEY loaded from .env, got %q", got)
	}
}

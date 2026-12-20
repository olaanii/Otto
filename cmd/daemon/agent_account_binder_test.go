package main

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/otto-git/otto/internal/llm"
)

func TestAntigravityCliStreamProtocolPreservesUnicodeAndResponse(t *testing.T) {
	input, err := encodeAntigravityPrompt("Review café résumé")
	if err != nil {
		t.Fatalf("encode Antigravity prompt: %v", err)
	}
	var message struct {
		Event   string `json:"event"`
		Message struct {
			Content string `json:"content"`
		} `json:"message"`
	}
	if err := json.Unmarshal(input, &message); err != nil {
		t.Fatalf("decode Antigravity prompt: %v", err)
	}
	if message.Event != "user" || message.Message.Content != "Review café résumé" {
		t.Fatalf("unexpected Antigravity stream prompt: %+v", message)
	}

	output, err := antigravityStreamResponse(
		"{\"event\":\"init\"}\n{\"event\":\"result\",\"result\":{\"status\":\"SUCCESS\",\"response\":\"café reviewed\"}}\n",
		"",
	)
	if err != nil || output != "café reviewed" {
		t.Fatalf("Antigravity stream response = %q, %v", output, err)
	}
}

func TestAntigravityCliStreamProtocolSurfacesProviderError(t *testing.T) {
	_, err := antigravityStreamResponse(
		"{\"event\":\"result\",\"result\":{\"status\":\"ERROR\",\"error\":\"request too large\"}}\n",
		"",
	)
	if err == nil || !strings.Contains(err.Error(), "request too large") {
		t.Fatalf("expected provider stream error, got %v", err)
	}
}

func TestAntigravityCliChatStreamsOnlyAssistantTextDeltas(t *testing.T) {
	var streamed strings.Builder
	emit := func(delta string) error {
		streamed.WriteString(delta)
		return nil
	}
	lines := []string{
		`{"event":"step_update","step_update":{"step_type":"tool","text_delta":"private tool output"}}`,
		`{"event":"step_update","step_update":{"state":"ACTIVE","step_type":"agent_response","text_delta":"The reviewed "}}`,
		`{"event":"step_update","step_update":{"state":"DONE","step_type":"agent_response","text_delta":"change is safe."}}`,
		`{"event":"result","result":{"status":"SUCCESS","response":"The reviewed change is safe."}}`,
	}
	var response string
	for _, line := range lines {
		parsed, err := parseAntigravityStreamEvent(line, emit)
		if err != nil {
			t.Fatalf("parse Antigravity stream event: %v", err)
		}
		if parsed != "" {
			response = parsed
		}
	}
	if got, want := streamed.String(), "The reviewed change is safe."; got != want {
		t.Fatalf("streamed text = %q, want %q", got, want)
	}
	if response != streamed.String() {
		t.Fatalf("final response %q did not match streamed text %q", response, streamed.String())
	}
}

func TestAntigravityCliStreamCallbackErrorStopsParsing(t *testing.T) {
	wantErr := errors.New("chat client disconnected")
	_, err := parseAntigravityStreamEvent(
		`{"event":"step_update","step_update":{"step_type":"agent_response","text_delta":"partial"}}`,
		func(string) error { return wantErr },
	)
	if !errors.Is(err, wantErr) {
		t.Fatalf("stream callback error = %v, want %v", err, wantErr)
	}
}

func TestAntigravityRestrictedReviewUsesSandboxWithoutProjectDirectory(t *testing.T) {
	args := strings.Join(runAntigravityCliArgs(true), " ")
	if !strings.Contains(args, "--sandbox") || strings.Contains(args, "--mode") {
		t.Fatalf("restricted review CLI args = %q, want sandbox without output-changing plan mode", args)
	}
	buffer := limitedBuffer{limit: 4}
	if n, err := buffer.Write([]byte("123456")); err != nil || n != 6 {
		t.Fatalf("bounded writer returned (%d, %v), want full write", n, err)
	}
	if !buffer.full || buffer.String() != "1234" {
		t.Fatalf("bounded writer state = full:%v contents:%q", buffer.full, buffer.String())
	}
}

func TestConnectAgentBindingsRequiresInstalledAndActiveAccount(t *testing.T) {
	bindings := []AgentAccountBinding{
		{AgentID: "antigravity", Connected: true},
		{AgentID: "claude", Installed: true, Connected: true},
	}

	got := connectAgentBindings(bindings, "google", false)
	if got[0].Connected || got[1].Connected {
		t.Fatalf("disconnected account retained a CLI binding: %+v", got)
	}

	got = connectAgentBindings([]AgentAccountBinding{
		{AgentID: "antigravity", Installed: false},
		{AgentID: "antigravity", Installed: true},
		{AgentID: "claude", Installed: true, EmailMatched: true},
	}, "google", true)
	if got[0].Connected || !got[1].Connected || !got[2].Connected {
		t.Fatalf("unexpected installed/account bindings: %+v", got)
	}
}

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
	workingDirectory := t.TempDir()
	var capturedWorkingDirectory string
	prov := &CliHarnessProvider{
		id:               "claude",
		name:             "Claude Code",
		binaryPath:       "/usr/local/bin/claude",
		workingDirectory: workingDirectory,
		model:            "claude-code-cli",
		accountEmail:     "dev@acme.io",
		runner: func(_ context.Context, agentID, _, cwd, prompt string) (string, error) {
			capturedAgent = agentID
			capturedWorkingDirectory = cwd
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
	if capturedWorkingDirectory != workingDirectory {
		t.Fatalf("expected CLI workspace %q, got %q", workingDirectory, capturedWorkingDirectory)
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

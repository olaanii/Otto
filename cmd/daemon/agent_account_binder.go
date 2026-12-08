package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"

	"github.com/otto-git/otto/internal/git"
	"github.com/otto-git/otto/internal/llm"
)

// AgentAccountBinding represents a local AI agent CLI/account and whether it
// matches the currently authenticated Otto user's email.
type AgentAccountBinding struct {
	AgentID      string `json:"agentId"`
	Name         string `json:"name"`
	Installed    bool   `json:"installed"`
	BinaryPath   string `json:"binaryPath,omitempty"`
	AccountEmail string `json:"accountEmail,omitempty"`
	EmailMatched bool   `json:"emailMatched"`
	Connected    bool   `json:"connected"`
	Subscription string `json:"subscription,omitempty"`
	Model        string `json:"model,omitempty"`
}

// DiscoverAgentAccounts probes installed AI agent CLIs and matches their
// authenticated account emails against authenticatedEmail (case-insensitive).
func DiscoverAgentAccounts(authenticatedEmail string) []AgentAccountBinding {
	homeDir, _ := os.UserHomeDir()
	localAppData := os.Getenv("LOCALAPPDATA")
	return discoverAgentAccountsWithEnv(authenticatedEmail, homeDir, localAppData, exec.LookPath)
}

func discoverAgentAccountsWithEnv(
	authenticatedEmail string,
	homeDir string,
	localAppData string,
	lookPath func(string) (string, error),
) []AgentAccountBinding {
	clis := detectLocalClis(homeDir, localAppData, lookPath)
	authEmail := strings.TrimSpace(authenticatedEmail)
	bindings := make([]AgentAccountBinding, 0, len(clis))

	for _, c := range clis {
		accountEmail := ""
		model := ""
		switch c.ID {
		case "claude":
			accountEmail = readClaudeAccountEmail(homeDir)
			model = "claude-code-cli"
		case "antigravity":
			accountEmail = readAntigravityAccountEmail(homeDir)
			model = "gemini-3.8-flash"
		case "codex":
			accountEmail = readCodexAccountEmail(homeDir)
			model = "codex-cli"
		}

		matched := authEmail != "" && accountEmail != "" && strings.EqualFold(authEmail, accountEmail)
		connected := c.Installed && matched

		bindings = append(bindings, AgentAccountBinding{
			AgentID:      c.ID,
			Name:         c.Name,
			Installed:    c.Installed,
			BinaryPath:   c.BinaryPath,
			AccountEmail: accountEmail,
			EmailMatched: matched,
			Connected:    connected,
			Subscription: c.Subscription,
			Model:        model,
		})
	}

	return bindings
}

func readClaudeAccountEmail(homeDir string) string {
	if strings.TrimSpace(homeDir) == "" {
		return ""
	}
	raw, err := os.ReadFile(filepath.Join(homeDir, ".claude.json"))
	if err != nil {
		return ""
	}
	var parsed struct {
		OAuthAccount *struct {
			EmailAddress string `json:"emailAddress"`
		} `json:"oauthAccount"`
		Email string `json:"email"`
	}
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return ""
	}
	if parsed.OAuthAccount != nil && strings.TrimSpace(parsed.OAuthAccount.EmailAddress) != "" {
		return strings.TrimSpace(parsed.OAuthAccount.EmailAddress)
	}
	return strings.TrimSpace(parsed.Email)
}

func readAntigravityAccountEmail(homeDir string) string {
	if strings.TrimSpace(homeDir) == "" {
		return ""
	}
	candidates := []string{
		filepath.Join(homeDir, ".gemini", "google_accounts.json"),
		filepath.Join(homeDir, ".gemini", "antigravity", "account.json"),
	}
	for _, path := range candidates {
		raw, err := os.ReadFile(path)
		if err != nil {
			continue
		}
		var obj map[string]any
		if err := json.Unmarshal(raw, &obj); err != nil {
			continue
		}
		for _, k := range []string{"active", "email", "accountEmail"} {
			if v, ok := obj[k].(string); ok && strings.Contains(v, "@") {
				return strings.TrimSpace(v)
			}
		}
	}
	return ""
}

func readCodexAccountEmail(homeDir string) string {
	if strings.TrimSpace(homeDir) == "" {
		return ""
	}
	raw, err := os.ReadFile(filepath.Join(homeDir, ".codex", "auth.json"))
	if err != nil {
		return ""
	}
	var parsed struct {
		Email  string `json:"email"`
		Tokens *struct {
			IDToken string `json:"id_token"`
		} `json:"tokens"`
	}
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return ""
	}
	if strings.Contains(parsed.Email, "@") {
		return strings.TrimSpace(parsed.Email)
	}
	if parsed.Tokens != nil && strings.TrimSpace(parsed.Tokens.IDToken) != "" {
		return extractEmailFromJWTUnsafe(parsed.Tokens.IDToken)
	}
	return ""
}

func extractEmailFromJWTUnsafe(jwtToken string) string {
	parts := strings.Split(strings.TrimSpace(jwtToken), ".")
	if len(parts) < 2 {
		return ""
	}
	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return ""
	}
	var claims struct {
		Email string `json:"email"`
	}
	if err := json.Unmarshal(payload, &claims); err != nil {
		return ""
	}
	return strings.TrimSpace(claims.Email)
}

// CliHarnessProvider executes AI inference through a locally installed and
// account-authenticated agent CLI (e.g., Claude Code, Antigravity, Codex).
type CliHarnessProvider struct {
	id           string
	name         string
	binaryPath   string
	model        string
	accountEmail string
	runner       func(ctx context.Context, agentID, binPath, prompt string) (string, error)
}

func NewCliHarnessProvider(binding AgentAccountBinding) *CliHarnessProvider {
	return &CliHarnessProvider{
		id:           binding.AgentID,
		name:         binding.Name,
		binaryPath:   binding.BinaryPath,
		model:        binding.Model,
		accountEmail: binding.AccountEmail,
		runner:       runAgentCliPrompt,
	}
}

func (p *CliHarnessProvider) ID() string   { return p.id }
func (p *CliHarnessProvider) Name() string { return p.name }

func (p *CliHarnessProvider) IsAvailable(_ context.Context) bool {
	return strings.TrimSpace(p.binaryPath) != ""
}

func (p *CliHarnessProvider) Info(_ context.Context) llm.ProviderInfo {
	return llm.ProviderInfo{
		ID:          p.id,
		Name:        p.name,
		Type:        "cli",
		IsAvailable: p.IsAvailable(context.Background()),
		Model:       p.model,
		Endpoint:    p.binaryPath,
	}
}

func (p *CliHarnessProvider) Generate(ctx context.Context, req llm.CompletionRequest) (*llm.CompletionResponse, error) {
	if !p.IsAvailable(ctx) {
		return nil, fmt.Errorf("%s CLI binary is not available", p.id)
	}
	prompt := formatMessagesAsHarnessPrompt(req.Messages)
	if strings.TrimSpace(prompt) == "" {
		return nil, errors.New("prompt cannot be empty")
	}
	out, err := p.runner(ctx, p.id, p.binaryPath, prompt)
	if err != nil {
		return nil, err
	}
	model := strings.TrimSpace(req.Model)
	if model == "" {
		model = p.model
	}
	return &llm.CompletionResponse{
		Provider: p.id,
		Model:    model,
		Content:  strings.TrimSpace(out),
	}, nil
}

func formatMessagesAsHarnessPrompt(messages []llm.Message) string {
	var sb strings.Builder
	for _, m := range messages {
		content := strings.TrimSpace(m.Content)
		if content == "" {
			continue
		}
		switch strings.ToLower(strings.TrimSpace(m.Role)) {
		case "system":
			sb.WriteString("[System]\n")
		case "assistant":
			sb.WriteString("[Assistant]\n")
		default:
			sb.WriteString("[User]\n")
		}
		sb.WriteString(content)
		sb.WriteString("\n\n")
	}
	return strings.TrimSpace(sb.String())
}

func buildCliCommand(ctx context.Context, binPath string, args ...string) *exec.Cmd {
	if runtime.GOOS == "windows" && strings.HasSuffix(strings.ToLower(binPath), ".ps1") {
		psArgs := append([]string{"-NoProfile", "-ExecutionPolicy", "Bypass", "-File", binPath}, args...)
		cmd := exec.CommandContext(ctx, "powershell.exe", psArgs...)
		git.HideWindow(cmd)
		return cmd
	}
	cmd := exec.CommandContext(ctx, binPath, args...)
	git.HideWindow(cmd)
	return cmd
}

func runAgentCliPrompt(ctx context.Context, agentID, binPath, prompt string) (string, error) {
	var args []string
	switch agentID {
	case "claude":
		args = []string{"-p", prompt, "--output-format", "text"}
	case "codex":
		args = []string{"exec", prompt}
	default:
		args = []string{"-p", prompt}
	}

	cmd := buildCliCommand(ctx, binPath, args...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		errMsg := strings.TrimSpace(stderr.String())
		if errMsg == "" {
			errMsg = err.Error()
		}
		return "", fmt.Errorf("%s CLI inference failed: %s", agentID, errMsg)
	}
	out := strings.TrimSpace(stdout.String())
	if out == "" {
		return "", fmt.Errorf("%s CLI returned empty output", agentID)
	}
	return out, nil
}

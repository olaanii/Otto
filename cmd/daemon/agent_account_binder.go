package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"

	"github.com/otto-git/otto/internal/git"
	"github.com/otto-git/otto/internal/llm"
)

var errAntigravityNoResult = errors.New("antigravity CLI returned no result event")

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

// connectAgentBindings applies Otto's active Google account to installed local
// harnesses. Antigravity is tied to that Google session; other providers still
// require an email match before they can use the account harness.
func connectAgentBindings(bindings []AgentAccountBinding, provider string, accountConnected bool) []AgentAccountBinding {
	googleSession := accountConnected && strings.EqualFold(strings.TrimSpace(provider), "google")
	for i := range bindings {
		binding := &bindings[i]
		binding.Connected = binding.Installed && (binding.EmailMatched ||
			(binding.AgentID == "antigravity" && googleSession))
	}
	return bindings
}

func discoverConnectedAgentBindings(email, provider string) []AgentAccountBinding {
	return connectAgentBindings(DiscoverAgentAccounts(email), provider, true)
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
	id                string
	name              string
	binaryPath        string
	workingDirectory  string
	readOnlyInference bool
	model             string
	accountEmail      string
	runner            func(ctx context.Context, agentID, binPath, workingDirectory, prompt string) (string, error)
	streamRunner      func(ctx context.Context, binPath, workingDirectory, prompt string, onDelta func(string) error) (string, error)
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
	var out string
	var err error
	if p.streamRunner != nil && req.OnDelta != nil && !p.readOnlyInference {
		prompt := formatMessagesAsHarnessPrompt(req.Messages)
		if strings.TrimSpace(prompt) == "" {
			return nil, errors.New("prompt cannot be empty")
		}
		out, err = p.streamRunner(ctx, p.binaryPath, p.workingDirectory, prompt, req.OnDelta)
	} else if p.readOnlyInference {
		switch p.id {
		case "antigravity":
			out, err = runAntigravityCliRestrictedPrompt(ctx, p.binaryPath, prompt)
		case "claude":
			out, err = runClaudeCliRestrictedPrompt(ctx, p.binaryPath, prompt)
		default:
			out, err = p.runner(ctx, p.id, p.binaryPath, p.workingDirectory, prompt)
		}
	} else {
		out, err = p.runner(ctx, p.id, p.binaryPath, p.workingDirectory, prompt)
	}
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

func runAgentCliPrompt(ctx context.Context, agentID, binPath, workingDirectory, prompt string) (string, error) {
	if agentID == "antigravity" {
		return runAntigravityCliPrompt(ctx, binPath, workingDirectory, prompt)
	}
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
	if strings.TrimSpace(workingDirectory) != "" {
		cmd.Dir = workingDirectory
	}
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

// runAntigravityCliPrompt sends the prompt over agy's documented stream-json
// stdin protocol. Passing the diff as a -p argument exceeds Windows' process
// command-line limit for normal multi-file reviews.
func runAntigravityCliPrompt(ctx context.Context, binPath, workingDirectory, prompt string) (string, error) {
	return runAntigravityCliPromptMode(ctx, binPath, workingDirectory, prompt, false)
}

func runAntigravityCliPromptWithDeltas(ctx context.Context, binPath, workingDirectory, prompt string, onDelta func(string) error) (string, error) {
	return runAntigravityCliPromptStream(ctx, binPath, workingDirectory, prompt, false, onDelta)
}

func runAntigravityCliRestrictedPrompt(ctx context.Context, binPath, prompt string) (string, error) {
	return runInTemporaryReviewDirectory(func(tempDir string) (string, error) {
		return runAntigravityCliPromptMode(ctx, binPath, tempDir, prompt, true)
	})
}

func runClaudeCliRestrictedPrompt(ctx context.Context, binPath, prompt string) (string, error) {
	return runInTemporaryReviewDirectory(func(tempDir string) (string, error) {
		cmd := buildCliCommand(ctx, binPath, "-p", "--output-format", "text", "--tools", "")
		cmd.Dir = tempDir
		cmd.Stdin = strings.NewReader(prompt)
		var stdout, stderr limitedBuffer
		stdout.limit = 4 * 1024 * 1024
		stderr.limit = 256 * 1024
		cmd.Stdout = &stdout
		cmd.Stderr = &stderr
		if err := cmd.Run(); err != nil {
			if stdout.full || stderr.full {
				return "", errors.New("Claude CLI output exceeded the response size limit")
			}
			errMsg := strings.TrimSpace(stderr.String())
			if errMsg == "" {
				errMsg = err.Error()
			}
			return "", fmt.Errorf("Claude CLI inference failed: %s", errMsg)
		}
		if stdout.full || stderr.full {
			return "", errors.New("Claude CLI output exceeded the response size limit")
		}
		response := strings.TrimSpace(stdout.String())
		if response == "" {
			return "", errors.New("Claude CLI returned empty output")
		}
		return response, nil
	})
}

func runInTemporaryReviewDirectory(run func(string) (string, error)) (string, error) {
	tempRoot, err := filepath.Abs(os.TempDir())
	if err != nil {
		return "", fmt.Errorf("resolve temporary review directory: %w", err)
	}
	workingDirectory, err := os.MkdirTemp(tempRoot, "otto-antigravity-plan-")
	if err != nil {
		return "", fmt.Errorf("create temporary review directory: %w", err)
	}
	defer func() {
		if filepath.Dir(workingDirectory) == tempRoot {
			_ = os.Remove(workingDirectory)
		}
	}()
	return run(workingDirectory)
}

func runAntigravityCliArgs(restricted bool) []string {
	args := []string{"--input-format", "stream-json", "--output-format", "stream-json"}
	if restricted {
		args = append(args, "--sandbox")
	}
	return args
}

func runAntigravityCliPromptMode(ctx context.Context, binPath, workingDirectory, prompt string, restricted bool) (string, error) {
	input, err := encodeAntigravityPrompt(prompt)
	if err != nil {
		return "", fmt.Errorf("encode Antigravity prompt: %w", err)
	}
	cmd := buildCliCommand(ctx, binPath, runAntigravityCliArgs(restricted)...)
	if strings.TrimSpace(workingDirectory) != "" {
		cmd.Dir = workingDirectory
	}
	cmd.Stdin = bytes.NewReader(append(input, '\n'))
	var stdout, stderr limitedBuffer
	stdout.limit = 4 * 1024 * 1024
	stderr.limit = 256 * 1024
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		if stdout.full || stderr.full {
			return "", errors.New("antigravity CLI output exceeded the response size limit")
		}
		_, streamErr := antigravityStreamResponse(stdout.String(), "")
		if streamErr != nil && !errors.Is(streamErr, errAntigravityNoResult) {
			return "", streamErr
		}
		errMsg := strings.TrimSpace(stderr.String())
		if errMsg == "" {
			errMsg = err.Error()
		}
		return "", fmt.Errorf("antigravity CLI inference failed: %s", errMsg)
	}
	if stdout.full || stderr.full {
		return "", errors.New("antigravity CLI output exceeded the response size limit")
	}
	return antigravityStreamResponse(stdout.String(), stderr.String())
}

func runAntigravityCliPromptStream(ctx context.Context, binPath, workingDirectory, prompt string, restricted bool, onDelta func(string) error) (string, error) {
	input, err := encodeAntigravityPrompt(prompt)
	if err != nil {
		return "", fmt.Errorf("encode Antigravity prompt: %w", err)
	}
	cmdCtx, cancel := context.WithCancel(ctx)
	defer cancel()
	cmd := buildCliCommand(cmdCtx, binPath, runAntigravityCliArgs(restricted)...)
	if strings.TrimSpace(workingDirectory) != "" {
		cmd.Dir = workingDirectory
	}
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return "", fmt.Errorf("open Antigravity CLI output: %w", err)
	}
	stderr, err := cmd.StderrPipe()
	if err != nil {
		return "", fmt.Errorf("open Antigravity CLI error output: %w", err)
	}
	cmd.Stdin = bytes.NewReader(append(input, '\n'))
	if err := cmd.Start(); err != nil {
		return "", fmt.Errorf("start Antigravity CLI: %w", err)
	}
	var stderrBuffer limitedBuffer
	stderrBuffer.limit = 256 * 1024
	stderrDone := make(chan struct{})
	go func() {
		_, _ = io.Copy(&stderrBuffer, stderr)
		close(stderrDone)
	}()

	scanner := bufio.NewScanner(stdout)
	scanner.Buffer(make([]byte, 4096), 4*1024*1024)
	var response string
	var eventErr error
	for scanner.Scan() {
		response, eventErr = parseAntigravityStreamEvent(scanner.Text(), onDelta)
		if eventErr != nil {
			cancel()
			break
		}
	}
	if scanErr := scanner.Err(); scanErr != nil && eventErr == nil {
		eventErr = scanErr
		cancel()
	}
	if eventErr != nil {
		_ = cmd.Process.Kill()
	}
	waitErr := cmd.Wait()
	<-stderrDone
	if eventErr != nil {
		return "", eventErr
	}
	if stderrBuffer.full {
		return "", errors.New("antigravity CLI error output exceeded the response size limit")
	}
	if waitErr != nil {
		if ctx.Err() != nil {
			return "", ctx.Err()
		}
		if response == "" {
			_, parseErr := antigravityStreamResponseFromLines(response, stderrBuffer.String())
			if parseErr != nil && !errors.Is(parseErr, errAntigravityNoResult) {
				return "", parseErr
			}
			if msg := strings.TrimSpace(stderrBuffer.String()); msg != "" {
				return "", fmt.Errorf("antigravity CLI inference failed: %s", msg)
			}
		}
		return "", fmt.Errorf("antigravity CLI inference failed: %w", waitErr)
	}
	if strings.TrimSpace(response) == "" {
		return "", errAntigravityNoResult
	}
	return response, nil
}

func antigravityStreamResponseFromLines(stdout, stderr string) (string, error) {
	var response string
	for _, line := range strings.Split(stdout, "\n") {
		parsed, err := parseAntigravityStreamEvent(line, nil)
		if err != nil {
			return "", err
		}
		if parsed != "" {
			response = parsed
		}
	}
	if response == "" && strings.TrimSpace(stderr) != "" {
		return "", fmt.Errorf("antigravity CLI returned no result event: %s", strings.TrimSpace(stderr))
	}
	if response == "" {
		return "", errAntigravityNoResult
	}
	return response, nil
}

type limitedBuffer struct {
	bytes.Buffer
	limit int
	full  bool
}

func (b *limitedBuffer) Write(p []byte) (int, error) {
	if b.limit <= 0 {
		return 0, errors.New("buffer limit is not configured")
	}
	remaining := b.limit - b.Len()
	if remaining <= 0 {
		b.full = true
		return len(p), nil
	}
	if len(p) > remaining {
		_, _ = b.Buffer.Write(p[:remaining])
		b.full = true
		return len(p), nil
	}
	return b.Buffer.Write(p)
}

func encodeAntigravityPrompt(prompt string) ([]byte, error) {
	return json.Marshal(map[string]any{
		"event":   "user",
		"message": map[string]string{"content": prompt},
	})
}

func antigravityStreamResponse(stdout, stderr string) (string, error) {
	return antigravityStreamResponseFromLines(stdout, stderr)
}

func parseAntigravityStreamEvent(line string, onDelta func(string) error) (string, error) {
	var event struct {
		Event      string `json:"event"`
		StepUpdate struct {
			StepType  string `json:"step_type"`
			TextDelta string `json:"text_delta"`
		} `json:"step_update"`
		Result struct {
			Status   string `json:"status"`
			Response string `json:"response"`
			Error    string `json:"error"`
		} `json:"result"`
	}
	line = strings.TrimSpace(line)
	if line == "" {
		return "", nil
	}
	if err := json.Unmarshal([]byte(line), &event); err != nil {
		return "", nil // Ignore non-JSON CLI diagnostics; terminal result is validated separately.
	}
	if event.Event == "step_update" && event.StepUpdate.StepType == "agent_response" && event.StepUpdate.TextDelta != "" && onDelta != nil {
		if err := onDelta(event.StepUpdate.TextDelta); err != nil {
			return "", err
		}
	}
	if event.Event != "result" {
		return "", nil
	}
	if !strings.EqualFold(event.Result.Status, "SUCCESS") {
		if message := strings.TrimSpace(event.Result.Error); message != "" {
			return "", fmt.Errorf("antigravity CLI returned %s: %s", event.Result.Status, message)
		}
		return "", fmt.Errorf("antigravity CLI returned %s", event.Result.Status)
	}
	response := strings.TrimSpace(event.Result.Response)
	if response == "" {
		return "", errors.New("antigravity CLI returned an empty response")
	}
	return response, nil
}

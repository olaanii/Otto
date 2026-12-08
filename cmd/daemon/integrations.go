package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/otto-git/otto/internal/git"
	"github.com/otto-git/otto/internal/github"
	"github.com/otto-git/otto/internal/llm"
	"github.com/otto-git/otto/internal/slicer"
)

type openRouterProvider struct {
	inner *llm.OpenAIProvider
	model string
	url   string
}

func newOpenRouterProvider(apiKey, baseURL, model string) *openRouterProvider {
	if baseURL == "" {
		baseURL = "https://openrouter.ai/api/v1"
	}
	if model == "" {
		model = "anthropic/claude-3.5-sonnet"
	}
	return &openRouterProvider{
		inner: llm.NewOpenAIProvider(apiKey, strings.TrimRight(baseURL, "/"), model),
		model: model,
		url:   strings.TrimRight(baseURL, "/"),
	}
}

func (p *openRouterProvider) ID() string   { return "openrouter" }
func (p *openRouterProvider) Name() string { return "OpenRouter" }
func (p *openRouterProvider) IsAvailable(ctx context.Context) bool {
	return p.inner.IsAvailable(ctx)
}
func (p *openRouterProvider) Generate(ctx context.Context, req llm.CompletionRequest) (*llm.CompletionResponse, error) {
	resp, err := p.inner.Generate(ctx, req)
	if resp != nil {
		resp.Provider = p.ID()
	}
	return resp, err
}
func (p *openRouterProvider) Info(ctx context.Context) llm.ProviderInfo {
	return llm.ProviderInfo{
		ID:          p.ID(),
		Name:        p.Name(),
		Type:        "cloud",
		IsAvailable: p.IsAvailable(ctx),
		Model:       p.model,
		Endpoint:    p.url,
	}
}

type incomingDiffLine struct {
	Type    string `json:"type"`
	Content string `json:"content"`
}

type incomingDiffHunk struct {
	DiffHunk
	Header string             `json:"header,omitempty"`
	Lines  []incomingDiffLine `json:"lines,omitempty"`
}

func inferIntentFromPathAndLines(filePath string, lines []incomingDiffLine, additions, deletions int) CommitType {
	lowerPath := strings.ToLower(filePath)
	switch {
	case strings.HasSuffix(lowerPath, "_test.go") ||
		strings.HasSuffix(lowerPath, "_test.dart") ||
		strings.Contains(lowerPath, ".test.") ||
		strings.Contains(lowerPath, "/test/"):
		return "test"
	case strings.HasSuffix(lowerPath, ".md") || strings.HasPrefix(lowerPath, "docs/"):
		return "docs"
	}
	for _, l := range lines {
		c := strings.ToLower(l.Content)
		if strings.Contains(c, "fix") || strings.Contains(c, "bug") || strings.Contains(c, "error") || strings.Contains(c, "panic") {
			return "fix"
		}
	}
	if deletions > additions && additions > 0 {
		return "refactor"
	}
	return "feat"
}

func formatLinesAsSnippet(header string, lines []incomingDiffLine) string {
	var sb strings.Builder
	if h := strings.TrimSpace(header); h != "" {
		sb.WriteString(h)
		sb.WriteByte('\n')
	}
	for _, l := range lines {
		t := strings.ToLower(strings.TrimSpace(l.Type))
		prefix := " "
		switch t {
		case "addition", "+":
			prefix = "+"
		case "deletion", "-":
			prefix = "-"
		case "hunkheader", "fileheader":
			sb.WriteString(l.Content)
			sb.WriteByte('\n')
			continue
		}
		sb.WriteString(prefix)
		sb.WriteString(l.Content)
		sb.WriteByte('\n')
	}
	return strings.TrimRight(sb.String(), "\n")
}

func normalizeIncomingHunk(in incomingDiffHunk) DiffHunk {
	h := in.DiffHunk
	if h.Additions == 0 && h.Deletions == 0 && len(in.Lines) > 0 {
		for _, l := range in.Lines {
			switch strings.ToLower(strings.TrimSpace(l.Type)) {
			case "addition", "+":
				h.Additions++
			case "deletion", "-":
				h.Deletions++
			}
		}
	}
	h.FilePath = filepath.ToSlash(strings.TrimSpace(h.FilePath))
	if strings.TrimSpace(h.DiffSnippet) == "" && (strings.TrimSpace(in.Header) != "" || len(in.Lines) > 0) {
		h.DiffSnippet = formatLinesAsSnippet(in.Header, in.Lines)
	}
	if h.ModuleScope == "" && h.FilePath != "" {
		h.ModuleScope = git.ExtractModuleScope(h.FilePath)
	}
	if h.Intent == "" {
		h.Intent = inferIntentFromPathAndLines(h.FilePath, in.Lines, h.Additions, h.Deletions)
	}
	return h
}

func normalizeIncomingHunkSlice(raw []incomingDiffHunk) []DiffHunk {
	out := make([]DiffHunk, 0, len(raw))
	for _, item := range raw {
		out = append(out, normalizeIncomingHunk(item))
	}
	return out
}

func gitHubAPIBaseURL() string {
	if base := strings.TrimSpace(os.Getenv("GITHUB_API_URL")); base != "" {
		return strings.TrimRight(base, "/")
	}
	return "https://api.github.com"
}

func (s *DaemonServer) buildConfiguredLLMGatewayLocked() *llm.Gateway {
	gw := llm.NewGateway()

	// Register email-matched / connected local agent CLI harnesses first so
	// inference automatically routes through the user's authenticated agent (e.g. Claude).
	for _, agent := range s.linkedAgents {
		if agent.Installed && (agent.Connected || agent.EmailMatched) {
			gw.RegisterProvider(NewCliHarnessProvider(agent))
		}
	}

	if key := s.getLlmKeyLocked("gemini"); key != "" {
		model := s.getLlmConfigValueLocked("gemini_model", "GEMINI_MODEL", "gemini-2.5-flash")
		gw.RegisterProvider(llm.NewGeminiProvider(key, model))
	}
	if key := s.getLlmKeyLocked("anthropic"); key != "" {
		model := s.getLlmConfigValueLocked("anthropic_model", "ANTHROPIC_MODEL", "claude-3-5-sonnet-20241022")
		gw.RegisterProvider(llm.NewClaudeProvider(key, model))
	} else if key := s.getLlmKeyLocked("claude"); key != "" {
		model := s.getLlmConfigValueLocked("claude_model", "ANTHROPIC_MODEL", "claude-3-5-sonnet-20241022")
		gw.RegisterProvider(llm.NewClaudeProvider(key, model))
	}
	if key := s.getLlmKeyLocked("openai"); key != "" {
		baseURL := s.getLlmConfigValueLocked("openai_url", "OPENAI_BASE_URL", "https://api.openai.com/v1")
		model := s.getLlmConfigValueLocked("openai_model", "OPENAI_MODEL", "gpt-4o")
		gw.RegisterProvider(llm.NewOpenAIProvider(key, baseURL, model))
	}
	if key := s.getLlmKeyLocked("openrouter"); key != "" {
		baseURL := s.getLlmConfigValueLocked("openrouter_url", "OPENROUTER_BASE_URL", "https://openrouter.ai/api/v1")
		model := s.getLlmConfigValueLocked("openrouter_model", "", "anthropic/claude-3.5-sonnet")
		gw.RegisterProvider(newOpenRouterProvider(key, baseURL, model))
	}

	ollamaURL := s.getLlmConfigValueLocked("ollama_url", "OLLAMA_BASE_URL", "")
	if ollamaURL != "" || s.getLlmConfigValueLocked("ollama_model", "OLLAMA_MODEL", "") != "" {
		model := s.getLlmConfigValueLocked("ollama_model", "OLLAMA_MODEL", "qwen2.5-coder")
		gw.RegisterProvider(llm.NewOllamaProvider(ollamaURL, model))
	}
	lmURL := s.getLlmConfigValueLocked("lmstudio_url", "LMSTUDIO_BASE_URL", "")
	if lmURL != "" || s.getLlmConfigValueLocked("lmstudio_model", "LMSTUDIO_MODEL", "") != "" {
		model := s.getLlmConfigValueLocked("lmstudio_model", "LMSTUDIO_MODEL", "local-model")
		gw.RegisterProvider(llm.NewLMStudioProvider(lmURL, model))
	}

	return gw
}

func mapPreferredProviderID(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "anthropic":
		return "claude"
	default:
		return strings.ToLower(strings.TrimSpace(raw))
	}
}

func probeHTTPStatus(ctx context.Context, client *http.Client, method, targetURL string, headers map[string]string) (int, []byte, error) {
	req, err := http.NewRequestWithContext(ctx, method, targetURL, nil)
	if err != nil {
		return 0, nil, err
	}
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	resp, err := client.Do(req)
	if err != nil {
		return 0, nil, err
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 16*1024))
	return resp.StatusCode, body, nil
}

func (s *DaemonServer) probeProviderConnection(
	ctx context.Context,
	mode, providerID, apiKey, baseURL, model string,
) (bool, string) {
	id := strings.ToLower(strings.TrimSpace(providerID))
	modeLower := strings.ToLower(strings.TrimSpace(mode))

	if modeLower == "cli" || id == "antigravity" || id == "codex" || (id == "claude" && modeLower != "api" && strings.TrimSpace(apiKey) == "") {
		return TestCliConnection(ctx, id)
	}

	s.mu.RLock()
	if strings.TrimSpace(apiKey) == "" {
		apiKey = s.getLlmKeyLocked(id)
		if apiKey == "" && id == "anthropic" {
			apiKey = s.getLlmKeyLocked("claude")
		}
	}
	if strings.TrimSpace(baseURL) == "" {
		baseURL = s.getLlmConfigValueLocked(id+"_url", "", "")
	}
	if strings.TrimSpace(model) == "" {
		model = s.getLlmConfigValueLocked(id+"_model", "", "")
	}
	s.mu.RUnlock()

	probeCtx, cancel := context.WithTimeout(ctx, 4*time.Second)
	defer cancel()
	client := &http.Client{Timeout: 4 * time.Second}

	switch id {
	case "ollama":
		if baseURL == "" {
			baseURL = s.getLlmConfigValueLocked("ollama_url", "OLLAMA_BASE_URL", "http://localhost:11434")
		}
		endpoint := strings.TrimRight(baseURL, "/") + "/api/tags"
		status, body, err := probeHTTPStatus(probeCtx, client, http.MethodGet, endpoint, nil)
		if err != nil {
			return false, fmt.Sprintf("Ollama unreachable at %s: %v", endpoint, err)
		}
		if status != http.StatusOK {
			return false, fmt.Sprintf("Ollama /api/tags returned HTTP %d", status)
		}
		var tags struct {
			Models []map[string]any `json:"models"`
		}
		_ = json.Unmarshal(body, &tags)
		return true, fmt.Sprintf("Ollama connected (%d models available at %s)", len(tags.Models), baseURL)

	case "lmstudio":
		if baseURL == "" {
			baseURL = s.getLlmConfigValueLocked("lmstudio_url", "LMSTUDIO_BASE_URL", "http://localhost:1234")
		}
		prov := llm.NewLMStudioProvider(baseURL, model)
		if !prov.IsAvailable(probeCtx) {
			return false, fmt.Sprintf("LM Studio unreachable at %s/v1/models", strings.TrimRight(baseURL, "/"))
		}
		return true, fmt.Sprintf("LM Studio endpoint verified at %s", baseURL)

	case "gemini":
		if strings.TrimSpace(apiKey) == "" {
			return false, "Gemini API key is required"
		}
		if baseURL == "" {
			baseURL = strings.TrimSpace(os.Getenv("GEMINI_BASE_URL"))
		}
		if baseURL == "" {
			baseURL = "https://generativelanguage.googleapis.com"
		}
		endpoint := fmt.Sprintf("%s/v1beta/models?key=%s", strings.TrimRight(baseURL, "/"), url.QueryEscape(apiKey))
		status, body, err := probeHTTPStatus(probeCtx, client, http.MethodGet, endpoint, nil)
		if err != nil {
			return false, fmt.Sprintf("Gemini connection error: %v", err)
		}
		if status != http.StatusOK {
			return false, fmt.Sprintf("Gemini API rejected key (HTTP %d): %s", status, strings.TrimSpace(string(body)))
		}
		return true, "Gemini API credentials verified"

	case "anthropic", "claude":
		if strings.TrimSpace(apiKey) == "" {
			return false, "Anthropic API key is required"
		}
		if baseURL == "" {
			baseURL = strings.TrimSpace(os.Getenv("ANTHROPIC_BASE_URL"))
		}
		if baseURL == "" {
			baseURL = "https://api.anthropic.com"
		}
		endpoint := strings.TrimRight(baseURL, "/") + "/v1/models"
		status, body, err := probeHTTPStatus(probeCtx, client, http.MethodGet, endpoint, map[string]string{
			"x-api-key":         apiKey,
			"anthropic-version": "2023-06-01",
		})
		if err != nil {
			return false, fmt.Sprintf("Anthropic connection error: %v", err)
		}
		if status != http.StatusOK {
			return false, fmt.Sprintf("Anthropic API rejected key (HTTP %d): %s", status, strings.TrimSpace(string(body)))
		}
		return true, "Anthropic Claude credentials verified"

	case "openai":
		if strings.TrimSpace(apiKey) == "" {
			return false, "OpenAI API key is required"
		}
		if baseURL == "" {
			baseURL = strings.TrimSpace(os.Getenv("OPENAI_BASE_URL"))
		}
		if baseURL == "" {
			baseURL = "https://api.openai.com/v1"
		}
		endpoint := strings.TrimRight(baseURL, "/") + "/models"
		status, body, err := probeHTTPStatus(probeCtx, client, http.MethodGet, endpoint, map[string]string{
			"Authorization": "Bearer " + apiKey,
		})
		if err != nil {
			return false, fmt.Sprintf("OpenAI connection error: %v", err)
		}
		if status != http.StatusOK {
			return false, fmt.Sprintf("OpenAI API rejected key (HTTP %d): %s", status, strings.TrimSpace(string(body)))
		}
		return true, "OpenAI credentials verified"

	case "openrouter":
		if strings.TrimSpace(apiKey) == "" {
			return false, "OpenRouter API key is required"
		}
		if baseURL == "" {
			baseURL = strings.TrimSpace(os.Getenv("OPENROUTER_BASE_URL"))
		}
		if baseURL == "" {
			baseURL = "https://openrouter.ai/api/v1"
		}
		endpoint := strings.TrimRight(baseURL, "/") + "/models"
		status, body, err := probeHTTPStatus(probeCtx, client, http.MethodGet, endpoint, map[string]string{
			"Authorization": "Bearer " + apiKey,
		})
		if err != nil {
			return false, fmt.Sprintf("OpenRouter connection error: %v", err)
		}
		if status != http.StatusOK {
			return false, fmt.Sprintf("OpenRouter API rejected key (HTTP %d): %s", status, strings.TrimSpace(string(body)))
		}
		return true, "OpenRouter credentials verified"

	default:
		if id == "" {
			return false, "providerId is required"
		}
		return TestCliConnection(ctx, id)
	}
}

func cleanJSONBlock(content string) string {
	trimmed := strings.TrimSpace(content)
	if strings.HasPrefix(trimmed, "```json") {
		trimmed = strings.TrimPrefix(trimmed, "```json")
		trimmed = strings.TrimSuffix(trimmed, "```")
	} else if strings.HasPrefix(trimmed, "```") {
		trimmed = strings.TrimPrefix(trimmed, "```")
		trimmed = strings.TrimSuffix(trimmed, "```")
	}
	return strings.TrimSpace(trimmed)
}

func extractHunkContextSymbol(snippet string) string {
	for _, rawLine := range strings.Split(snippet, "\n") {
		line := strings.TrimSpace(rawLine)
		if strings.HasPrefix(line, "@@") {
			if idx := strings.LastIndex(line, "@@"); idx != -1 && idx+2 < len(line) {
				ctx := strings.TrimSpace(line[idx+2:])
				if ctx != "" {
					return ctx
				}
			}
		}
	}
	return ""
}

func buildCommitPromptContext(ctx context.Context, hunks []DiffHunk, targetDir string) string {
	const maxTotalChars = 6000
	var sb strings.Builder
	hasSnippets := false

	for _, h := range hunks {
		fmt.Fprintf(&sb, "File: %s (+%d/-%d, scope: %s, intent: %s)\n",
			h.FilePath, h.Additions, h.Deletions, h.ModuleScope, h.Intent)
		if snippet := strings.TrimSpace(h.DiffSnippet); snippet != "" {
			hasSnippets = true
			remaining := maxTotalChars - sb.Len()
			if remaining <= 120 {
				break
			}
			if len(snippet) > remaining {
				snippet = snippet[:remaining] + "\n... [truncated]"
			}
			sb.WriteString("```diff\n")
			sb.WriteString(snippet)
			sb.WriteString("\n```\n")
		}
	}

	if !hasSnippets && strings.TrimSpace(targetDir) != "" {
		for _, args := range [][]string{{"-C", targetDir, "diff", "--cached"}, {"-C", targetDir, "diff"}} {
			out, err := hiddenCmdContext(ctx, "git", args...).Output()
			if err == nil && len(bytes.TrimSpace(out)) > 0 {
				raw := string(out)
				if len(raw) > maxTotalChars {
					raw = raw[:maxTotalChars] + "\n... [truncated]"
				}
				sb.WriteString("\nLive git diff:\n```diff\n")
				sb.WriteString(raw)
				sb.WriteString("\n```\n")
				break
			}
		}
	}

	return strings.TrimSpace(sb.String())
}

func deterministicCommitMessageFromHunks(hunks []DiffHunk) (commitType, scope, summary, header string, bullets []string) {
	commitType = "feat"
	scope = "core"
	summary = "apply atomic changes"
	bullets = []string{
		"Implement isolated change slice within guardrail limit",
		"Couple functional changes with corresponding assertions",
	}

	if len(hunks) > 0 {
		first := hunks[0]
		if strings.TrimSpace(first.ModuleScope) != "" {
			scope = strings.TrimSpace(first.ModuleScope)
		} else if first.FilePath != "" {
			scope = git.ExtractModuleScope(first.FilePath)
		} else {
			scope = "workspace"
		}
		if strings.TrimSpace(string(first.Intent)) != "" {
			commitType = strings.TrimSpace(string(first.Intent))
		}
		if strings.TrimSpace(first.Summary) != "" {
			summary = strings.TrimSpace(first.Summary)
		} else if sym := extractHunkContextSymbol(first.DiffSnippet); sym != "" {
			summary = fmt.Sprintf("refine %s in %s", sym, filepath.Base(first.FilePath))
			if len(summary) > 64 {
				summary = summary[:64]
			}
		} else if first.FilePath != "" {
			summary = "update " + filepath.Base(first.FilePath)
		}
		header = slicer.FormatHeader(commitType, scope, summary)
		bullets = []string{
			fmt.Sprintf("Modify %s (+%d/-%d LOC) in %s scope", filepath.Base(first.FilePath), first.Additions, first.Deletions, scope),
		}
		if len(hunks) > 1 {
			bullets = append(bullets, fmt.Sprintf("Coordinate changes across %d staged hunks", len(hunks)))
		}
		return commitType, scope, summary, header, bullets
	}

	header = slicer.FormatHeader(commitType, scope, summary)
	return commitType, scope, summary, header, bullets
}

func buildGitAuthorArgs(targetDir string, user GoogleUserProfile, connected bool) (name, email string, hasAuthor bool, err error) {
	if connected && strings.TrimSpace(user.Email) != "" {
		email = strings.TrimSpace(user.Email)
		name = strings.TrimSpace(user.Name)
		if name == "" {
			name = strings.Split(email, "@")[0]
		}
		return name, email, true, nil
	}

	nameOut, _ := hiddenCmd("git", "-C", targetDir, "config", "user.name").Output()
	emailOut, _ := hiddenCmd("git", "-C", targetDir, "config", "user.email").Output()
	name = strings.TrimSpace(string(nameOut))
	email = strings.TrimSpace(string(emailOut))
	if name != "" && email != "" {
		return name, email, false, nil
	}

	return "", "", false, errors.New("git author identity (user.name and user.email) is not configured and no user is signed in")
}

func isGitUntracked(ctx context.Context, targetDir, relPath string) bool {
	cmd := hiddenCmdContext(ctx, "git", "-C", targetDir, "ls-files", "--error-unmatch", "--", filepath.FromSlash(relPath))
	return cmd.Run() != nil
}

func applyPatchToIndex(ctx context.Context, targetDir, patch string) error {
	cmd := hiddenCmdContext(ctx, "git", "-C", targetDir, "apply", "--cached", "--whitespace=nowarn", "-")
	cmd.Stdin = strings.NewReader(patch)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("git apply --cached failed: %s: %w", strings.TrimSpace(stderr.String()), err)
	}
	return nil
}

func stageHunksInRepo(ctx context.Context, targetDir string, hunks []DiffHunk, explicitFiles []string) error {
	if len(hunks) == 0 && len(explicitFiles) == 0 {
		return nil
	}

	var filesToAdd []string
	seenFiles := make(map[string]bool)
	addScopedFile := func(fp string) {
		norm := filepath.ToSlash(strings.TrimSpace(fp))
		if norm == "" || seenFiles[norm] {
			return
		}
		seenFiles[norm] = true
		filesToAdd = append(filesToAdd, filepath.FromSlash(norm))
	}

	for _, h := range hunks {
		snippet := strings.TrimSpace(h.DiffSnippet)
		if snippet != "" && (strings.Contains(snippet, "diff --git ") || strings.Contains(snippet, "@@ ")) {
			patch := h.DiffSnippet
			if !strings.HasSuffix(patch, "\n") {
				patch += "\n"
			}
			if !strings.Contains(patch, "diff --git ") && h.FilePath != "" {
				fp := filepath.ToSlash(h.FilePath)
				patch = fmt.Sprintf("diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n%s", fp, fp, fp, fp, patch)
			}
			if err := applyPatchToIndex(ctx, targetDir, patch); err != nil {
				if h.FilePath != "" && isGitUntracked(ctx, targetDir, h.FilePath) {
					addScopedFile(h.FilePath)
					continue
				}
				return err
			}
			continue
		}
		if h.FilePath != "" {
			addScopedFile(h.FilePath)
		}
	}

	for _, fp := range explicitFiles {
		addScopedFile(fp)
	}

	if len(filesToAdd) > 0 {
		args := append([]string{"-C", targetDir, "add", "--"}, filesToAdd...)
		out, err := hiddenCmdContext(ctx, "git", args...).CombinedOutput()
		if err != nil {
			return fmt.Errorf("git add failed: %s: %w", strings.TrimSpace(string(out)), err)
		}
	}
	return nil
}

func commitStagedInRepo(
	ctx context.Context,
	targetDir, message string,
	user GoogleUserProfile,
	connected bool,
) (shortSHA, fullSHA, output string, statusCode int, err error) {
	name, email, useAuthorFlag, authorErr := buildGitAuthorArgs(targetDir, user, connected)
	if authorErr != nil {
		return "", "", "", http.StatusBadRequest, authorErr
	}

	args := []string{"-C", targetDir}
	if useAuthorFlag {
		args = append(args, "-c", "user.name="+name, "-c", "user.email="+email, "commit", "--author", fmt.Sprintf("%s <%s>", name, email), "-m", message)
	} else {
		args = append(args, "commit", "-m", message)
	}

	outBytes, cmdErr := hiddenCmdContext(ctx, "git", args...).CombinedOutput()
	output = string(outBytes)
	if cmdErr != nil {
		lower := strings.ToLower(output)
		switch {
		case strings.Contains(lower, "unmerged") || strings.Contains(lower, "conflict"):
			return "", "", output, http.StatusConflict, fmt.Errorf("git commit blocked by conflict: %s", strings.TrimSpace(output))
		case strings.Contains(lower, "nothing to commit") || strings.Contains(lower, "nothing added to commit") || strings.Contains(lower, "no changes added to commit"):
			return "", "", output, http.StatusBadRequest, fmt.Errorf("%w: %s", git.ErrNothingToCommit, strings.TrimSpace(output))
		default:
			return "", "", output, http.StatusInternalServerError, fmt.Errorf("git commit failed: %s: %w", strings.TrimSpace(output), cmdErr)
		}
	}

	fullOut, fErr := hiddenCmdContext(ctx, "git", "-C", targetDir, "rev-parse", "HEAD").Output()
	if fErr != nil {
		return "", "", output, http.StatusInternalServerError, fmt.Errorf("failed to resolve HEAD SHA: %w", fErr)
	}
	fullSHA = strings.TrimSpace(string(fullOut))
	shortOut, sErr := hiddenCmdContext(ctx, "git", "-C", targetDir, "rev-parse", "--short", "HEAD").Output()
	if sErr == nil && len(shortOut) > 0 {
		shortSHA = strings.TrimSpace(string(shortOut))
	} else if len(fullSHA) >= 7 {
		shortSHA = fullSHA[:7]
	} else {
		shortSHA = fullSHA
	}
	return shortSHA, fullSHA, output, http.StatusOK, nil
}

func gitBranchExists(ctx context.Context, targetDir, branch string) bool {
	if strings.TrimSpace(branch) == "" {
		return false
	}
	return hiddenCmdContext(ctx, "git", "-C", targetDir, "show-ref", "--verify", "--quiet", "refs/heads/"+branch).Run() == nil
}

func gitCheckoutOrCreateBranch(ctx context.Context, targetDir, branch, startPoint string) error {
	if gitBranchExists(ctx, targetDir, branch) {
		out, err := hiddenCmdContext(ctx, "git", "-C", targetDir, "checkout", branch).CombinedOutput()
		if err != nil {
			return fmt.Errorf("git checkout %s failed: %s: %w", branch, strings.TrimSpace(string(out)), err)
		}
		return nil
	}
	args := []string{"-C", targetDir, "checkout", "-b", branch}
	if startPoint != "" && gitBranchExists(ctx, targetDir, startPoint) {
		args = append(args, startPoint)
	}
	out, err := hiddenCmdContext(ctx, "git", args...).CombinedOutput()
	if err != nil {
		return fmt.Errorf("git checkout -b %s failed: %s: %w", branch, strings.TrimSpace(string(out)), err)
	}
	return nil
}

func (s *DaemonServer) handleGitPushStack(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}

	var req struct {
		CommitIDs       []string `json:"commit_ids"`
		CommitIDsAlt    []string `json:"commitIds"`
		SelectedHunkIDs []string `json:"selectedHunkIds"`
		PushAll         bool     `json:"pushAll"`
		Remote          string   `json:"remote"`
		OpenDraftPRs    *bool    `json:"open_draft_prs"`
		Draft           *bool    `json:"draft"`
		AutoOpenPRs     *bool    `json:"autoOpenPrs"`
		CreatePRs       *bool    `json:"create_prs"`
		DryRun          bool     `json:"dry_run"`
		DryRunAlt       bool     `json:"dryRun"`
		ForceWithLease  bool     `json:"force_with_lease"`
	}
	if r.Body != nil {
		_ = json.NewDecoder(r.Body).Decode(&req)
	}

	s.mu.RLock()
	targetDir := s.resolveTargetDirLocked()
	staged := append([]AtomicCommitUnit{}, s.state.StagedAtomicStack...)
	existingPushed := append([]AtomicCommitUnit{}, s.state.PushedStack...)
	cfg := s.state.GitHubConfig
	ghToken := s.getGitHubTokenLocked()
	policy := normalizePolicy(s.state.Policy)
	user := s.antigravity.User
	userConnected := s.antigravity.Connected
	s.mu.RUnlock()

	latestExistingPr := 0
	for _, p := range existingPushed {
		if p.PrNumber > latestExistingPr {
			latestExistingPr = p.PrNumber
		}
	}

	if len(staged) == 0 {
		writeJSONResponse(w, http.StatusOK, map[string]any{
			"ok":             true,
			"pushedCount":    0,
			"latestPrNumber": latestExistingPr,
			"stack":          existingPushed,
		})
		return
	}

	requestedIDs := req.CommitIDs
	if len(requestedIDs) == 0 {
		requestedIDs = req.CommitIDsAlt
	}
	var toPush []AtomicCommitUnit
	var remainingStaged []AtomicCommitUnit
	if len(requestedIDs) > 0 && !req.PushAll {
		want := make(map[string]bool, len(requestedIDs))
		for _, id := range requestedIDs {
			want[id] = true
		}
		for _, u := range staged {
			if want[u.ID] {
				toPush = append(toPush, u)
			} else {
				remainingStaged = append(remainingStaged, u)
			}
		}
	} else {
		toPush = staged
	}

	if len(toPush) == 0 {
		writeJSONError(w, http.StatusBadRequest, "No matching staged commits selected to push")
		return
	}

	ctx := r.Context()
	gitExec := git.NewExecutor(targetDir)
	if !gitExec.IsGitRepo(ctx) {
		writeJSONError(w, http.StatusBadRequest, "Active workspace is not a git repository")
		return
	}

	remote := strings.TrimSpace(req.Remote)
	if remote == "" {
		remote = "origin"
	}
	remoteURLOut, remoteErr := hiddenCmdContext(ctx, "git", "-C", targetDir, "remote", "get-url", remote).Output()
	if remoteErr != nil || strings.TrimSpace(string(remoteURLOut)) == "" {
		writeJSONError(w, http.StatusBadRequest, fmt.Sprintf("Git remote %q is not configured", remote))
		return
	}
	remoteURL := strings.TrimSpace(string(remoteURLOut))

	if req.DryRun || req.DryRunAlt {
		planned := make([]map[string]any, 0, len(toPush))
		for _, u := range toPush {
			branch := u.BranchName
			if branch == "" {
				branch = fmt.Sprintf("%s-%s", strings.TrimRight(policy.BranchPrefix, "/-"), u.ID)
			}
			base := u.ParentBranch
			if base == "" {
				base = policy.BaseBranch
			}
			planned = append(planned, map[string]any{
				"id":           u.ID,
				"branch":       branch,
				"parentBranch": base,
				"remote":       remote,
				"header":       u.ConventionalHeader,
			})
		}
		writeJSONResponse(w, http.StatusOK, map[string]any{
			"ok":             true,
			"dryRun":         true,
			"remote":         remote,
			"remoteUrl":      remoteURL,
			"planned":        planned,
			"pushedCount":    0,
			"latestPrNumber": latestExistingPr,
			"stack":          existingPushed,
		})
		return
	}

	isDraft := false
	if req.OpenDraftPRs != nil {
		isDraft = *req.OpenDraftPRs
	} else if req.Draft != nil {
		isDraft = *req.Draft
	}
	createPRs := true
	if req.CreatePRs != nil {
		createPRs = *req.CreatePRs
	} else if req.AutoOpenPRs != nil {
		createPRs = *req.AutoOpenPRs
	}

	// Auto-detect owner/repo from remote URL if missing in GitHubConfig.
	owner, repo := cfg.Owner, cfg.Repo
	if (owner == "" || repo == "") && remoteURL != "" {
		if o, rp, _, pErr := ParseGitRemote(remoteURL); pErr == nil {
			owner, repo = o, rp
		}
	}
	var ghClient *github.SyncClient
	if createPRs && cfg.Connected && ghToken != "" && owner != "" && repo != "" {
		ghClient = github.NewSyncClient(ghToken, owner, repo)
	}

	origBranch, _ := gitExec.CurrentBranch(ctx)
	pushedHunkIDs := make(map[string]bool)
	pushedUnits := make([]AtomicCommitUnit, 0, len(toPush))
	latestPr := latestExistingPr

	for _, unit := range toPush {
		headBranch := strings.TrimSpace(unit.BranchName)
		if headBranch == "" {
			headBranch = fmt.Sprintf("%s-%s", strings.TrimRight(policy.BranchPrefix, "/-"), unit.ID)
		}
		parentBranch := strings.TrimSpace(unit.ParentBranch)
		if parentBranch == "" {
			parentBranch = policy.BaseBranch
		}
		unit.BranchName = headBranch
		unit.ParentBranch = parentBranch

		if err := gitCheckoutOrCreateBranch(ctx, targetDir, headBranch, parentBranch); err != nil {
			code := http.StatusInternalServerError
			if strings.Contains(strings.ToLower(err.Error()), "overwritten") || strings.Contains(strings.ToLower(err.Error()), "conflict") {
				code = http.StatusConflict
			}
			writeJSONError(w, code, err.Error())
			return
		}

		if unit.Sha == "" {
			if len(unit.Hunks) > 0 || len(unit.Files) > 0 {
				if err := stageHunksInRepo(ctx, targetDir, unit.Hunks, unit.Files); err != nil {
					writeJSONError(w, http.StatusInternalServerError, fmt.Sprintf("Failed to stage changes for %s: %v", headBranch, err))
					return
				}
				msg := strings.TrimSpace(unit.FullMessage)
				if msg == "" {
					msg = strings.TrimSpace(unit.ConventionalHeader)
				}
				if msg == "" {
					msg = fmt.Sprintf("%s(%s): %s", unit.Type, unit.Scope, unit.Title)
				}
				shortSHA, _, _, cCode, cErr := commitStagedInRepo(ctx, targetDir, msg, user, userConnected)
				if cErr != nil {
					if !errors.Is(cErr, git.ErrNothingToCommit) {
						writeJSONError(w, cCode, cErr.Error())
						return
					}
					if headSHA, shaErr := gitExec.HeadSHA(ctx); shaErr == nil {
						if len(headSHA) >= 7 {
							unit.Sha = headSHA[:7]
						} else {
							unit.Sha = headSHA
						}
					}
				} else {
					unit.Sha = shortSHA
				}
			} else if headSHA, shaErr := gitExec.HeadSHA(ctx); shaErr == nil {
				if len(headSHA) >= 7 {
					unit.Sha = headSHA[:7]
				} else {
					unit.Sha = headSHA
				}
			}
		}

		pushArgs := []string{"-C", targetDir, "push", "-u", remote, headBranch}
		if req.ForceWithLease {
			pushArgs = append(pushArgs, "--force-with-lease")
		}
		pushOut, pushErr := hiddenCmdContext(ctx, "git", pushArgs...).CombinedOutput()
		if pushErr != nil {
			code := http.StatusBadGateway
			if strings.Contains(strings.ToLower(string(pushOut)), "rejected") || strings.Contains(strings.ToLower(string(pushOut)), "non-fast-forward") {
				code = http.StatusConflict
			}
			writeJSONError(w, code, fmt.Sprintf("Failed to push branch %s to %s: %s", headBranch, remote, strings.TrimSpace(string(pushOut))))
			return
		}

		if ghClient != nil {
			header := strings.TrimSpace(unit.ConventionalHeader)
			if header == "" {
				header = strings.TrimSpace(unit.Title)
			}
			body := strings.TrimSpace(unit.FullMessage)
			if body == "" {
				body = strings.Join(unit.BodyBullets, "\n")
			}

			if unit.PrNumber > 0 {
				if err := ghClient.UpdatePRBase(ctx, unit.PrNumber, parentBranch); err != nil {
					writeJSONError(w, http.StatusBadGateway, fmt.Sprintf("Failed to update PR #%d base branch: %v", unit.PrNumber, err))
					return
				}
				if pr, gErr := ghClient.GetPRStatus(ctx, unit.PrNumber); gErr == nil && pr != nil {
					unit.PrURL = pr.HTMLURL
				}
				unit.Status = "pr_open"
			} else {
				pr, prErr := ghClient.CreateStackedPR(ctx, header, body, headBranch, parentBranch, isDraft)
				if prErr != nil {
					writeJSONError(w, http.StatusBadGateway, fmt.Sprintf("Failed to create stacked PR for %s: %v", headBranch, prErr))
					return
				}
				unit.PrNumber = pr.Number
				unit.PrURL = pr.HTMLURL
				unit.Status = "pr_open"
			}
			if unit.PrNumber > latestPr {
				latestPr = unit.PrNumber
			}
		} else {
			unit.Status = "pushed"
		}

		for _, h := range unit.Hunks {
			if h.ID != "" {
				pushedHunkIDs[h.ID] = true
			}
		}
		pushedUnits = append(pushedUnits, unit)
	}

	if origBranch != "" && origBranch != "HEAD" {
		if st, stErr := gitExec.Status(ctx); stErr == nil && st.IsClean {
			_ = gitExec.Checkout(ctx, origBranch, false)
		}
	}

	s.mu.Lock()
	for i := len(pushedUnits) - 1; i >= 0; i-- {
		s.state.PushedStack = append([]AtomicCommitUnit{pushedUnits[i]}, s.state.PushedStack...)
	}
	s.state.StagedAtomicStack = remainingStaged
	if len(remainingStaged) == 0 {
		s.state.WorkingTreeHunks = []DiffHunk{}
	} else {
		filteredHunks := make([]DiffHunk, 0, len(s.state.WorkingTreeHunks))
		for _, h := range s.state.WorkingTreeHunks {
			if !pushedHunkIDs[h.ID] {
				filteredHunks = append(filteredHunks, h)
			}
		}
		s.state.WorkingTreeHunks = filteredHunks
	}
	if ghClient != nil {
		s.state.GitHubConfig.LastSyncedAt = time.Now().UTC().Format(time.RFC3339)
	}
	s.saveStateLocked()
	currentStack := append([]AtomicCommitUnit{}, s.state.PushedStack...)
	s.mu.Unlock()

	s.broadcastEvent("stack_pushed", map[string]any{
		"pushedCount":    len(pushedUnits),
		"latestPrNumber": latestPr,
	})

	writeJSONResponse(w, http.StatusOK, map[string]any{
		"ok":             true,
		"pushedCount":    len(pushedUnits),
		"latestPrNumber": latestPr,
		"pushed":         pushedUnits,
		"stack":          currentStack,
	})
}

func (s *DaemonServer) handleAIRefineStack(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}

	var req struct {
		ProviderID        string             `json:"provider_id"`
		PreferredModel    string             `json:"preferred_model"`
		AdditionalContext string             `json:"additional_context"`
		Prompt            string             `json:"prompt"`
		BaseRef           string             `json:"base_ref"`
		Policy            *GuardrailPolicy   `json:"policy"`
		Hunks             []incomingDiffHunk `json:"hunks"`
		Diffs             []struct {
			FilePath string             `json:"filePath"`
			Hunks    []incomingDiffHunk `json:"hunks"`
		} `json:"diffs"`
	}
	if r.Body != nil {
		_ = json.NewDecoder(r.Body).Decode(&req)
	}

	s.mu.RLock()
	policy := normalizePolicy(s.state.Policy)
	if req.Policy != nil && req.Policy.MaxLocPerCommit > 0 {
		policy = normalizePolicy(*req.Policy)
	}
	targetDir := s.resolveTargetDirLocked()
	savedHunks := append([]DiffHunk{}, s.state.WorkingTreeHunks...)
	gw := s.buildConfiguredLLMGatewayLocked()
	s.mu.RUnlock()

	var inputHunks []DiffHunk
	if len(req.Hunks) > 0 {
		inputHunks = normalizeIncomingHunkSlice(req.Hunks)
	} else if len(req.Diffs) > 0 {
		for _, fd := range req.Diffs {
			for _, h := range fd.Hunks {
				if h.FilePath == "" {
					h.FilePath = fd.FilePath
				}
				inputHunks = append(inputHunks, normalizeIncomingHunk(h))
			}
		}
	} else if len(savedHunks) > 0 {
		inputHunks = savedHunks
	} else {
		_, _, analyzedHunks, _, _, aErr := s.analyzeWorkspace(r.Context(), targetDir, false, req.BaseRef, nil)
		if aErr == nil {
			inputHunks = analyzedHunks
		}
	}

	preferred := mapPreferredProviderID(req.ProviderID)
	if preferred == "" {
		preferred = mapPreferredProviderID(req.PreferredModel)
	}
	userPrompt := strings.TrimSpace(req.AdditionalContext)
	if userPrompt == "" {
		userPrompt = strings.TrimSpace(req.Prompt)
	}

	var (
		refinedStack   []AtomicCommitUnit
		fallbackUsed   = false
		fallbackReason = ""
		modelUsed      = ""
		engine         = "otto-multi-llm-gateway"
	)

	if len(inputHunks) > 0 {
		llmCtx, cancel := context.WithTimeout(r.Context(), 5*time.Second)
		aiUnits, aiModel, aiErr := refineHunksWithGateway(llmCtx, gw, preferred, userPrompt, inputHunks, policy)
		cancel()
		if aiErr == nil && len(aiUnits) > 0 {
			refinedStack = aiUnits
			modelUsed = aiModel
		} else {
			fallbackUsed = true
			if aiErr != nil {
				fallbackReason = aiErr.Error()
			} else {
				fallbackReason = "LLM returned empty proposals"
			}
		}
	}

	if len(refinedStack) == 0 {
		refinedStack, _ = runAntigravityAstSlicer(inputHunks, policy)
		engine = "otto-ast-slicer-fallback"
	}

	s.mu.Lock()
	s.state.WorkingTreeHunks = inputHunks
	s.state.StagedAtomicStack = refinedStack
	s.saveStateLocked()
	s.mu.Unlock()

	s.broadcastEvent("stack_updated", map[string]any{
		"stagedSlices": refinedStack,
		"engine":       engine,
	})

	writeJSONResponse(w, http.StatusOK, map[string]any{
		"ok":              true,
		"stack":           refinedStack,
		"refined_commits": refinedStack,
		"commits":         refinedStack,
		"fallback_used":   fallbackUsed,
		"fallback_reason": fallbackReason,
		"model_used":      modelUsed,
		"engine":          engine,
	})
}

func refineHunksWithGateway(
	ctx context.Context,
	gw *llm.Gateway,
	preferredProvider string,
	userPrompt string,
	hunks []DiffHunk,
	policy GuardrailPolicy,
) ([]AtomicCommitUnit, string, error) {
	if gw == nil {
		return nil, "", errors.New("no LLM gateway configured")
	}

	hunkByFile := make(map[string][]DiffHunk)
	var summaries []string
	for _, h := range hunks {
		fp := filepath.ToSlash(h.FilePath)
		hunkByFile[fp] = append(hunkByFile[fp], h)
		summaries = append(summaries, fmt.Sprintf("- %s (+%d/-%d, scope:%s, intent:%s)", fp, h.Additions, h.Deletions, h.ModuleScope, h.Intent))
	}

	sysPrompt := fmt.Sprintf(`You are Otto's Principal Systems Architect.
Group changed files into atomic commits obeying:
1. <= %d LOC per commit
2. <= %d files per commit
3. Isolate docs/plans first as docs(plans)
4. Couple tests with their implementation when total LOC <= %d
Respond ONLY with a JSON array:
[{"type":"feat|fix|refactor|test|docs|chore|perf","scope":"domain","summary":"imperative lowercase","files":["path"],"rationale":["why"]}]`,
		policy.MaxLocPerCommit, policy.MaxFilesPerCommit, policy.MaxLocPerCommit)

	usrContent := "Changed hunks:\n" + strings.Join(summaries, "\n")
	if userPrompt != "" {
		usrContent += "\nAdditional context: " + userPrompt
	}

	resp, err := gw.GenerateWithFallback(ctx, preferredProvider, llm.CompletionRequest{
		Messages: []llm.Message{
			{Role: "system", Content: sysPrompt},
			{Role: "user", Content: usrContent},
		},
		Temperature: 0.2,
		JSONMode:    true,
	})
	if err != nil {
		return nil, "", err
	}

	var proposals []struct {
		Type      string   `json:"type"`
		Scope     string   `json:"scope"`
		Summary   string   `json:"summary"`
		Files     []string `json:"files"`
		Rationale []string `json:"rationale"`
	}
	if err := json.Unmarshal([]byte(cleanJSONBlock(resp.Content)), &proposals); err != nil {
		return nil, resp.Model, fmt.Errorf("parse LLM stack JSON: %w", err)
	}
	if len(proposals) == 0 {
		return nil, resp.Model, errors.New("LLM produced 0 commit proposals")
	}

	units := make([]AtomicCommitUnit, 0, len(proposals))
	parentBranch := policy.BaseBranch
	prefix := strings.TrimRight(policy.BranchPrefix, "/-")
	nowStr := time.Now().UTC().Format(time.RFC3339)

	for idx, p := range proposals {
		if len(p.Files) == 0 || len(p.Files) > policy.MaxFilesPerCommit {
			return nil, resp.Model, errors.New("LLM proposal violated MaxFilesPerCommit guardrail")
		}
		var unitHunks []DiffHunk
		add, del := 0, 0
		for _, fp := range p.Files {
			norm := filepath.ToSlash(fp)
			for _, h := range hunkByFile[norm] {
				unitHunks = append(unitHunks, h)
				add += h.Additions
				del += h.Deletions
			}
		}
		totalLoc := add + del
		if totalLoc > policy.MaxLocPerCommit {
			return nil, resp.Model, errors.New("LLM proposal exceeded MaxLocPerCommit guardrail")
		}
		header := slicer.FormatHeader(p.Type, p.Scope, p.Summary)
		bullets := p.Rationale
		if len(bullets) == 0 {
			bullets = slicer.GenerateRationaleBullets(p.Type, p.Scope, p.Files, totalLoc, "")
		}
		branchName := fmt.Sprintf("%s-%02d-%s-%s", prefix, idx+1, strings.ToLower(p.Type), strings.ToLower(p.Scope))
		units = append(units, AtomicCommitUnit{
			ID:                 fmt.Sprintf("slice-%02d", idx+1),
			Type:               CommitType(p.Type),
			Scope:              p.Scope,
			Title:              p.Summary,
			Summary:            p.Summary,
			ConventionalHeader: header,
			Header:             header,
			FullMessage:        slicer.BuildFullCommitMessage(header, bullets),
			BodyBullets:        bullets,
			BranchName:         branchName,
			ParentBranch:       parentBranch,
			Files:              p.Files,
			Hunks:              unitHunks,
			TotalAdditions:     add,
			TotalDeletions:     del,
			TotalLoc:           totalLoc,
			LOC:                totalLoc,
			ReviewMinutes:      1,
			ComplianceScore:    100,
			Violations:         []string{},
			Status:             "staged",
			CreatedAt:          nowStr,
		})
		parentBranch = branchName
	}
	return units, resp.Model, nil
}

// RegisterIntegrationEndpoints attaches real GitHub, Workspace, Git, and LLM routes to the daemon.
func (s *DaemonServer) RegisterIntegrationEndpoints(mux *http.ServeMux) {
	// POST /api/workspace/open
	mux.HandleFunc("/api/workspace/open", s.wrapHandler(false, true, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		w.Header().Set("Content-Type", "application/json")

		var body struct {
			Path     string `json:"path"`
			AutoInit bool   `json:"autoInit"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil || strings.TrimSpace(body.Path) == "" {
			w.WriteHeader(http.StatusOK)
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "error": "path is required"})
			return
		}

		rawPath := strings.Trim(strings.TrimSpace(body.Path), "\"'`")
		cleanPath := filepath.Clean(rawPath)
		fi, statErr := os.Stat(cleanPath)
		if statErr != nil || !fi.IsDir() {
			w.WriteHeader(http.StatusOK)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"ok":    false,
				"error": fmt.Sprintf("Directory does not exist: %s", cleanPath),
			})
			return
		}

		cmd := hiddenCmd("git", "-C", cleanPath, "rev-parse", "--show-toplevel")
		out, err := cmd.Output()
		topLevel := ""
		isNewRepo := false
		if err != nil {
			if !body.AutoInit {
				w.WriteHeader(http.StatusBadRequest)
				_ = json.NewEncoder(w).Encode(map[string]any{
					"ok":    false,
					"error": fmt.Sprintf("Directory is not a git repository: %s", cleanPath),
				})
				return
			}
			initCmd := hiddenCmd("git", "-C", cleanPath, "init", "-b", "main")
			if initErr := initCmd.Run(); initErr != nil {
				_ = hiddenCmd("git", "-C", cleanPath, "init").Run()
			}
			topLevel = cleanPath
			isNewRepo = true
		} else {
			topLevel = strings.TrimSpace(string(out))
		}

		s.mu.Lock()
		s.antigravity.WorktreePath = topLevel

		filtered := []string{topLevel}
		for _, p := range s.state.RecentWorkspaces {
			if !strings.EqualFold(p, topLevel) && len(filtered) < 10 {
				filtered = append(filtered, p)
			}
		}
		s.state.RecentWorkspaces = filtered

		branchOut, _ := hiddenCmd("git", "-C", topLevel, "rev-parse", "--abbrev-ref", "HEAD").Output()
		activeBranch := strings.TrimSpace(string(branchOut))
		if activeBranch == "" {
			activeBranch = "main"
		}
		s.state.GitHubConfig.DefaultBranch = activeBranch

		remoteOut, _ := hiddenCmd("git", "-C", topLevel, "remote", "get-url", "origin").Output()
		remoteURL := strings.TrimSpace(string(remoteOut))
		if remoteURL != "" {
			if o, repo, _, pErr := ParseGitRemote(remoteURL); pErr == nil {
				s.state.GitHubConfig.Owner = o
				s.state.GitHubConfig.Repo = repo
			}
		} else {
			s.state.GitHubConfig.Owner = ""
			s.state.GitHubConfig.Repo = ""
		}

		logOut, _ := hiddenCmd("git", "-C", topLevel, "log", "-n", "10", "--pretty=format:%h%x09%an%x09%s").Output()
		var realCommits []AtomicCommitUnit
		for _, l := range strings.Split(strings.TrimSpace(string(logOut)), "\n") {
			parts := strings.Split(l, "\t")
			if len(parts) >= 3 {
				realCommits = append(realCommits, AtomicCommitUnit{
					ID:                 parts[0],
					Sha:                parts[0],
					Type:               "feat",
					Title:              parts[2],
					Summary:            parts[2],
					ConventionalHeader: parts[2],
					Header:             parts[2],
					BranchName:         activeBranch,
					ParentBranch:       "main",
					Status:             "pushed",
				})
			}
		}
		s.state.StagedAtomicStack = realCommits

		s.saveStateLocked()
		recentCopy := append([]string{}, s.state.RecentWorkspaces...)
		s.mu.Unlock()

		s.broadcastEvent("workspace_opened", map[string]any{
			"path":   topLevel,
			"branch": activeBranch,
			"remote": remoteURL,
		})

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":           true,
			"path":         topLevel,
			"activeBranch": activeBranch,
			"remote":       remoteURL,
			"recent":       recentCopy,
			"isNewRepo":    isNewRepo,
		})
	}))

	// GET /api/workspace/recent
	mux.HandleFunc("/api/workspace/recent", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		s.mu.RLock()
		recent := append([]string{}, s.state.RecentWorkspaces...)
		current := s.antigravity.WorktreePath
		s.mu.RUnlock()

		discovered := s.DiscoverAgentProjects("")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":                 true,
			"current":            current,
			"recent":             recent,
			"discoveredProjects": discovered,
		})
	}))

	// POST /api/github/connect (stores token strictly in DPAPI SecretVault)
	mux.HandleFunc("/api/github/connect", s.wrapHandler(true, true, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		w.Header().Set("Content-Type", "application/json")

		var body struct {
			Token  string `json:"token"`
			Method string `json:"method"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)

		token := strings.TrimSpace(body.Token)
		if body.Method == "gh_cli" && token == "" {
			ghOut, err := hiddenCmd("gh", "auth", "token").Output()
			if err == nil && len(ghOut) > 0 {
				token = strings.TrimSpace(string(ghOut))
			}
		}

		if token == "" {
			writeJSONError(w, http.StatusBadRequest, "GitHub Personal Access Token is required or GitHub CLI ('gh') was not authenticated.")
			return
		}

		client := &http.Client{Timeout: 8 * time.Second}
		req, _ := http.NewRequestWithContext(r.Context(), http.MethodGet, gitHubAPIBaseURL()+"/user", nil)
		req.Header.Set("Authorization", "Bearer "+token)
		req.Header.Set("User-Agent", "Otto-Desktop-Client")
		resp, err := client.Do(req)

		if err != nil || resp.StatusCode != http.StatusOK {
			if resp != nil {
				_ = resp.Body.Close()
			}
			errMsg := "Failed to authenticate with GitHub. Please check your token."
			if err != nil {
				errMsg = err.Error()
			}
			writeJSONError(w, http.StatusUnauthorized, errMsg)
			return
		}
		defer resp.Body.Close()

		scopes := resp.Header.Get("X-OAuth-Scopes")
		var ghUser struct {
			Login     string `json:"login"`
			Name      string `json:"name"`
			AvatarURL string `json:"avatar_url"`
			ID        int64  `json:"id"`
		}
		_ = json.NewDecoder(resp.Body).Decode(&ghUser)

		s.mu.Lock()
		if vErr := s.setGitHubTokenLocked(token); vErr != nil {
			s.mu.Unlock()
			writeJSONError(w, http.StatusInternalServerError, fmt.Sprintf("Failed to store GitHub token in secret vault: %v", vErr))
			return
		}
		s.state.GitHubConfig.Connected = true
		s.state.GitHubConfig.UserLogin = ghUser.Login
		s.state.GitHubConfig.UserName = ghUser.Name
		s.state.GitHubConfig.AvatarURL = ghUser.AvatarURL
		s.state.GitHubConfig.Scopes = scopes
		s.state.GitHubConfig.LastSyncedAt = time.Now().UTC().Format(time.RFC3339)
		if s.state.GitHubConfig.Owner == "" {
			s.state.GitHubConfig.Owner = ghUser.Login
		}
		s.saveStateLocked()
		cfg := s.state.GitHubConfig
		cfg.Token = ""
		s.mu.Unlock()

		s.broadcastEvent("github_connected", cfg)
		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":        true,
			"connected": true,
			"user": map[string]any{
				"login":     ghUser.Login,
				"name":      ghUser.Name,
				"avatarUrl": ghUser.AvatarURL,
				"scopes":    scopes,
			},
		})
	}))

	// POST /api/github/disconnect
	mux.HandleFunc("/api/github/disconnect", s.wrapHandler(false, true, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		s.mu.Lock()
		_ = s.setGitHubTokenLocked("")
		s.state.GitHubConfig.Connected = false
		s.state.GitHubConfig.UserLogin = ""
		s.state.GitHubConfig.UserName = ""
		s.state.GitHubConfig.AvatarURL = ""
		s.state.GitHubConfig.Scopes = ""
		s.state.GitHubConfig.LastSyncedAt = ""
		s.saveStateLocked()
		s.mu.Unlock()

		s.broadcastEvent("github_disconnected", map[string]any{"ok": true})
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "connected": false})
	}))

	// GET /api/github/user
	mux.HandleFunc("/api/github/user", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		s.mu.RLock()
		cfg := s.state.GitHubConfig
		s.mu.RUnlock()

		if !cfg.Connected {
			w.WriteHeader(http.StatusUnauthorized)
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "connected": false})
			return
		}

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":        true,
			"connected": true,
			"user": map[string]any{
				"login":     cfg.UserLogin,
				"name":      cfg.UserName,
				"avatarUrl": cfg.AvatarURL,
				"scopes":    cfg.Scopes,
			},
		})
	}))

	// GET /api/llm/providers
	mux.HandleFunc("/api/llm/providers", s.wrapHandler(true, false, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		s.mu.RLock()
		geminiKey := s.getLlmKeyLocked("gemini")
		anthropicKey := s.getLlmKeyLocked("anthropic")
		if anthropicKey == "" {
			anthropicKey = s.getLlmKeyLocked("claude")
		}
		openaiKey := s.getLlmKeyLocked("openai")
		openrouterKey := s.getLlmKeyLocked("openrouter")
		ollamaURL := s.getLlmConfigValueLocked("ollama_url", "OLLAMA_BASE_URL", "http://localhost:11434")
		lmstudioURL := s.getLlmConfigValueLocked("lmstudio_url", "LMSTUDIO_BASE_URL", "http://localhost:1234")
		agConnected := s.antigravity.Connected && s.antigravity.User.Email != ""
		agEmail := s.antigravity.User.Email
		agName := s.antigravity.User.Name
		linkedAgents := append([]AgentAccountBinding(nil), s.linkedAgents...)
		s.mu.RUnlock()

		if len(linkedAgents) == 0 && agConnected {
			linkedAgents = DiscoverAgentAccounts(agEmail)
		}
		matchedAgentMap := make(map[string]AgentAccountBinding, len(linkedAgents))
		for _, a := range linkedAgents {
			matchedAgentMap[a.AgentID] = a
		}
		claudeMatched := matchedAgentMap["claude"]
		agMatched := matchedAgentMap["antigravity"]

		providers := []map[string]any{
			{
				"id":           "antigravity",
				"name":         "Google Antigravity (Pro Subscription)",
				"provider":     "google_antigravity",
				"isConfigured": agConnected || agMatched.Connected,
				"isDefault":    agConnected && !claudeMatched.EmailMatched,
				"model":        "Gemini 3.8 Flash (High)",
				"email":        agEmail,
				"userName":     agName,
				"authMatched":  agMatched.EmailMatched,
				"matchedEmail": agMatched.AccountEmail,
				"plan":         "Google AI Pro Plan ($0 token fees)",
			},
			{
				"id":           "claude",
				"name":         "Claude Code (Account Harness)",
				"provider":     "anthropic_cli",
				"isConfigured": claudeMatched.Connected || anthropicKey != "",
				"isDefault":    claudeMatched.EmailMatched && claudeMatched.Installed,
				"model":        "claude-code-cli",
				"email":        claudeMatched.AccountEmail,
				"authMatched":  claudeMatched.EmailMatched,
				"matchedEmail": claudeMatched.AccountEmail,
				"plan":         claudeMatched.Subscription,
			},
			{
				"id":           "gemini",
				"name":         "Google Gemini 2.5 Flash",
				"provider":     "google",
				"isConfigured": geminiKey != "",
				"model":        "gemini-2.5-flash",
			},
			{
				"id":           "anthropic",
				"name":         "Anthropic Claude 3.5 Sonnet",
				"provider":     "anthropic",
				"isConfigured": anthropicKey != "" || claudeMatched.Connected,
				"authMatched":  claudeMatched.EmailMatched,
				"matchedEmail": claudeMatched.AccountEmail,
				"model":        "claude-3-5-sonnet-20241022",
			},
			{
				"id":           "openai",
				"name":         "OpenAI GPT-4o",
				"provider":     "openai",
				"isConfigured": openaiKey != "",
				"model":        "gpt-4o",
			},
			{
				"id":           "openrouter",
				"name":         "OpenRouter (Unified API)",
				"provider":     "openrouter",
				"isConfigured": openrouterKey != "",
				"model":        "anthropic/claude-3.5-sonnet",
				"baseUrl":      "https://openrouter.ai/api/v1",
			},
			{
				"id":           "ollama",
				"name":         "Local Ollama",
				"provider":     "ollama",
				"isConfigured": s.getLlmConfigValueLocked("ollama_url", "OLLAMA_BASE_URL", "") != "",
				"model":        "qwen2.5-coder",
				"baseUrl":      ollamaURL,
			},
			{
				"id":           "lmstudio",
				"name":         "LM Studio Local",
				"provider":     "lmstudio",
				"isConfigured": s.getLlmConfigValueLocked("lmstudio_url", "LMSTUDIO_BASE_URL", "") != "",
				"model":        "local-model",
				"baseUrl":      lmstudioURL,
			},
		}

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":           true,
			"providers":    providers,
			"localClis":    DetectLocalClis(),
			"linkedAgents": linkedAgents,
		})
	}))

	// POST /api/llm/test-connection
	mux.HandleFunc("/api/llm/test-connection", s.wrapHandler(true, true, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			Mode       string `json:"mode"`
			ProviderID string `json:"providerId"`
			ApiKey     string `json:"apiKey"`
			BaseURL    string `json:"baseUrl"`
			Model      string `json:"model"`
		}
		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&body)
		}
		ok, msg := s.probeProviderConnection(r.Context(), body.Mode, body.ProviderID, body.ApiKey, body.BaseURL, body.Model)
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": ok, "message": msg})
	}))

	// POST /api/llm/configure (persists API key strictly in DPAPI SecretVault)
	mux.HandleFunc("/api/llm/configure", s.wrapHandler(true, true, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			ProviderID string `json:"providerId"`
			ApiKey     string `json:"apiKey"`
			BaseURL    string `json:"baseUrl"`
			Model      string `json:"model"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil || strings.TrimSpace(body.ProviderID) == "" {
			writeJSONError(w, http.StatusBadRequest, "providerId is required")
			return
		}
		providerID := strings.ToLower(strings.TrimSpace(body.ProviderID))

		s.mu.Lock()
		if s.state.LlmKeys == nil {
			s.state.LlmKeys = make(map[string]string)
		}
		if strings.TrimSpace(body.ApiKey) != "" {
			if err := s.setLlmKeyLocked(providerID, body.ApiKey); err != nil {
				s.mu.Unlock()
				writeJSONError(w, http.StatusInternalServerError, fmt.Sprintf("Failed to store LLM key in secret vault: %v", err))
				return
			}
		}
		if strings.TrimSpace(body.BaseURL) != "" {
			s.state.LlmKeys[providerID+"_url"] = strings.TrimSpace(body.BaseURL)
		}
		if strings.TrimSpace(body.Model) != "" {
			s.state.LlmKeys[providerID+"_model"] = strings.TrimSpace(body.Model)
		}
		s.saveStateLocked()
		s.mu.Unlock()

		s.broadcastEvent("llm_configured", map[string]any{"providerId": providerID})
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "providerId": providerID})
	}))

	// POST /llm/commit-message & POST /api/llm/commit-message
	commitMsgHandler := s.wrapHandler(true, true, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		w.Header().Set("Content-Type", "application/json")

		var body struct {
			ProviderID string             `json:"provider_id"`
			Hunks      []incomingDiffHunk `json:"hunks"`
		}
		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&body)
		}
		hunks := normalizeIncomingHunkSlice(body.Hunks)

		s.mu.RLock()
		gw := s.buildConfiguredLLMGatewayLocked()
		agUser := s.antigravity.User
		agModel := s.antigravity.Model
		targetDir := s.antigravity.WorktreePath
		s.mu.RUnlock()

		preferred := mapPreferredProviderID(body.ProviderID)
		cType, scope, summary, header, bullets := deterministicCommitMessageFromHunks(hunks)
		providerUsed := "google_antigravity"
		modelUsed := agModel
		if modelUsed == "" {
			modelUsed = "Gemini 3.8 Flash (High)"
		}
		subscription := "Google AI Pro Plan ($0 token fees)"
		fallbackUsed := true

		promptContext := buildCommitPromptContext(r.Context(), hunks, targetDir)
		if promptContext != "" {
			llmCtx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
			resp, err := gw.GenerateWithFallback(llmCtx, preferred, llm.CompletionRequest{
				Messages: []llm.Message{
					{
						Role: "system",
						Content: `You are a senior software engineer writing a Conventional Commit 1.0 message from a git diff.
Analyze the actual added/removed code lines, symbols, and behavior changes. Never write vague summaries like "update file.ext".
Respond ONLY with valid JSON:
{"type":"feat|fix|refactor|test|docs|chore|perf","scope":"short_module_scope","summary":"imperative lowercase summary <=60 chars without trailing period","bullets":["concise technical bullet 1","concise technical bullet 2"]}`,
					},
					{
						Role:    "user",
						Content: "Staged diff context:\n" + promptContext,
					},
				},
				Temperature: 0.2,
				JSONMode:    true,
			})
			cancel()
			if err == nil && resp != nil {
				var parsed struct {
					Type    string   `json:"type"`
					Scope   string   `json:"scope"`
					Summary string   `json:"summary"`
					Bullets []string `json:"bullets"`
				}
				if json.Unmarshal([]byte(cleanJSONBlock(resp.Content)), &parsed) == nil && strings.TrimSpace(parsed.Summary) != "" {
					if parsed.Type != "" {
						cType = parsed.Type
					}
					if parsed.Scope != "" {
						scope = parsed.Scope
					}
					summary = parsed.Summary
					header = slicer.FormatHeader(cType, scope, summary)
					if len(parsed.Bullets) > 0 {
						bullets = parsed.Bullets
					}
					providerUsed = resp.Provider
					modelUsed = resp.Model
					subscription = "BYOK (" + resp.Provider + ")"
					fallbackUsed = false
				}
			}
		}

		s.mu.RLock()
		agUser = s.antigravity.User
		s.mu.RUnlock()

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":                 true,
			"title":              header,
			"conventionalHeader": header,
			"header":             header,
			"summary":            summary,
			"description":        strings.Join(bullets, "\n"),
			"type":               cType,
			"scope":              scope,
			"bodyBullets":        bullets,
			"provider":           providerUsed,
			"model":              modelUsed,
			"subscription":       subscription,
			"fallbackUsed":       fallbackUsed,
			"author":             agUser.Name,
			"email":              agUser.Email,
		})
	})
	mux.HandleFunc("/llm/commit-message", commitMsgHandler)
	mux.HandleFunc("/api/llm/commit-message", commitMsgHandler)

	// POST /api/llm/generate-stream (SSE token streaming over BYOK gateway, CLI bridge, or deterministic AST fallback)
	mux.HandleFunc("/api/llm/generate-stream", s.wrapHandler(true, true, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		flusher, ok := w.(http.Flusher)
		if !ok {
			writeJSONError(w, http.StatusInternalServerError, "Streaming unsupported")
			return
		}

		var body struct {
			ProviderID string             `json:"provider_id"`
			Model      string             `json:"model"`
			Prompt     string             `json:"prompt"`
			Messages   []llm.Message      `json:"messages"`
			Hunks      []incomingDiffHunk `json:"hunks"`
		}
		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&body)
		}

		s.mu.RLock()
		gw := s.buildConfiguredLLMGatewayLocked()
		hunks := normalizeIncomingHunkSlice(body.Hunks)
		if len(hunks) == 0 {
			hunks = append([]DiffHunk{}, s.state.WorkingTreeHunks...)
		}
		s.mu.RUnlock()

		messages := body.Messages
		if len(messages) == 0 {
			prompt := strings.TrimSpace(body.Prompt)
			if prompt == "" {
				prompt = "Summarize the staged atomic commit changes concisely."
			}
			messages = []llm.Message{{Role: "user", Content: prompt}}
		}

		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-cache")
		w.Header().Set("Connection", "keep-alive")

		preferred := mapPreferredProviderID(body.ProviderID)
		llmCtx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
		resp, err := gw.GenerateWithFallback(llmCtx, preferred, llm.CompletionRequest{
			Model:       body.Model,
			Messages:    messages,
			Temperature: 0.2,
		})
		cancel()

		content := ""
		providerUsed := "ast-fallback"
		modelUsed := "otto-ast-slicer-v2"
		fallbackUsed := false

		if err == nil && resp != nil && strings.TrimSpace(resp.Content) != "" {
			content = resp.Content
			providerUsed = resp.Provider
			modelUsed = resp.Model
		} else {
			fallbackUsed = true
			_, _, _, header, bullets := deterministicCommitMessageFromHunks(hunks)
			content = slicer.BuildFullCommitMessage(header, bullets)
			if p := strings.TrimSpace(body.Prompt); p != "" && len(hunks) == 0 {
				content = fmt.Sprintf("%s\n\n- Context: %s", header, p)
			}
		}

		tokens := strings.SplitAfter(content, " ")
		var acc strings.Builder
		for _, tok := range tokens {
			select {
			case <-r.Context().Done():
				return
			default:
			}
			acc.WriteString(tok)
			evBytes, _ := json.Marshal(map[string]any{
				"type":     "token",
				"token":    tok,
				"content":  acc.String(),
				"provider": providerUsed,
				"model":    modelUsed,
				"fallback": fallbackUsed,
			})
			fmt.Fprintf(w, "data: %s\n\n", string(evBytes))
			flusher.Flush()
		}

		doneBytes, _ := json.Marshal(map[string]any{
			"type":     "done",
			"content":  content,
			"provider": providerUsed,
			"model":    modelUsed,
			"fallback": fallbackUsed,
		})
		fmt.Fprintf(w, "data: %s\n\n", string(doneBytes))
		flusher.Flush()
	}))

	// POST /api/git/commit (stages strictly requested hunkIds/files via git apply --cached or git add --)
	mux.HandleFunc("/api/git/commit", s.wrapHandler(true, true, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}

		var body struct {
			Message     string             `json:"message"`
			Summary     string             `json:"summary"`
			Description string             `json:"description"`
			Type        string             `json:"type"`
			Scope       string             `json:"scope"`
			HunkIDs     []string           `json:"hunkIds"`
			HunkIDsAlt  []string           `json:"hunk_ids"`
			Hunks       []incomingDiffHunk `json:"hunks"`
			Files       []string           `json:"files"`
		}
		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&body)
		}

		commitMsg := strings.TrimSpace(body.Message)
		if commitMsg == "" && strings.TrimSpace(body.Summary) != "" {
			header := slicer.FormatHeader(body.Type, body.Scope, body.Summary)
			if desc := strings.TrimSpace(body.Description); desc != "" {
				commitMsg = header + "\n\n" + desc
			} else {
				commitMsg = header
			}
		}
		if commitMsg == "" {
			writeJSONError(w, http.StatusBadRequest, "Commit message or summary is required")
			return
		}

		s.mu.RLock()
		targetDir := s.resolveTargetDirLocked()
		workingHunks := append([]DiffHunk{}, s.state.WorkingTreeHunks...)
		user := s.antigravity.User
		userConnected := s.antigravity.Connected
		s.mu.RUnlock()

		ctx := r.Context()
		gitExec := git.NewExecutor(targetDir)
		if !gitExec.IsGitRepo(ctx) {
			writeJSONError(w, http.StatusBadRequest, "Active workspace is not a git repository")
			return
		}

		reqHunkIDs := append([]string{}, body.HunkIDs...)
		reqHunkIDs = append(reqHunkIDs, body.HunkIDsAlt...)
		incomingHunks := normalizeIncomingHunkSlice(body.Hunks)

		hunkIndex := make(map[string]DiffHunk, len(workingHunks))
		for _, wh := range workingHunks {
			hunkIndex[wh.ID] = wh
		}

		var selectedHunks []DiffHunk
		selectedIDSet := make(map[string]bool)
		for _, id := range reqHunkIDs {
			if wh, ok := hunkIndex[id]; ok {
				selectedHunks = append(selectedHunks, wh)
				selectedIDSet[id] = true
			}
		}
		for _, ih := range incomingHunks {
			if ih.ID != "" {
				if wh, ok := hunkIndex[ih.ID]; ok && !selectedIDSet[ih.ID] {
					selectedHunks = append(selectedHunks, wh)
					selectedIDSet[ih.ID] = true
					continue
				}
			}
			if ih.FilePath != "" {
				selectedHunks = append(selectedHunks, ih)
				if ih.ID != "" {
					selectedIDSet[ih.ID] = true
				}
			}
		}

		if len(reqHunkIDs) > 0 && len(selectedHunks) == 0 && len(body.Files) == 0 {
			writeJSONError(w, http.StatusBadRequest, "None of the requested hunkIds matched active working tree hunks")
			return
		}

		if len(selectedHunks) == 0 && len(body.Files) == 0 {
			cachedOut, _ := hiddenCmdContext(ctx, "git", "-C", targetDir, "diff", "--cached", "--name-only").Output()
			if strings.TrimSpace(string(cachedOut)) == "" {
				writeJSONError(w, http.StatusBadRequest, "No hunks, files, or staged changes specified for commit")
				return
			}
		} else {
			if err := stageHunksInRepo(ctx, targetDir, selectedHunks, body.Files); err != nil {
				writeJSONError(w, http.StatusConflict, err.Error())
				return
			}
		}

		shortSHA, fullSHA, out, cCode, cErr := commitStagedInRepo(ctx, targetDir, commitMsg, user, userConnected)
		if cErr != nil {
			writeJSONResponse(w, cCode, map[string]any{
				"ok":     false,
				"error":  cErr.Error(),
				"output": out,
			})
			return
		}

		// Build created commit record and prune committed hunks from state.
		var committedFiles []string
		fileSeen := make(map[string]bool)
		addLoc, delLoc := 0, 0
		for _, h := range selectedHunks {
			addLoc += h.Additions
			delLoc += h.Deletions
			if h.FilePath != "" && !fileSeen[h.FilePath] {
				fileSeen[h.FilePath] = true
				committedFiles = append(committedFiles, h.FilePath)
			}
		}
		for _, f := range body.Files {
			norm := filepath.ToSlash(f)
			if norm != "" && !fileSeen[norm] {
				fileSeen[norm] = true
				committedFiles = append(committedFiles, norm)
			}
		}

		cType := CommitType(body.Type)
		if cType == "" {
			cType = "feat"
		}
		unit := AtomicCommitUnit{
			ID:                 shortSHA,
			Sha:                shortSHA,
			Type:               cType,
			Scope:              body.Scope,
			Title:              commitMsg,
			Summary:            commitMsg,
			ConventionalHeader: commitMsg,
			Header:             commitMsg,
			FullMessage:        commitMsg,
			Files:              committedFiles,
			Hunks:              selectedHunks,
			TotalAdditions:     addLoc,
			TotalDeletions:     delLoc,
			TotalLoc:           addLoc + delLoc,
			LOC:                addLoc + delLoc,
			BranchName:         "",
			Status:             "staged",
			CreatedAt:          time.Now().UTC().Format(time.RFC3339),
		}
		if curBranch, bErr := gitExec.CurrentBranch(ctx); bErr == nil {
			unit.BranchName = curBranch
		}

		s.mu.Lock()
		remaining := make([]DiffHunk, 0, len(s.state.WorkingTreeHunks))
		for _, wh := range s.state.WorkingTreeHunks {
			if !selectedIDSet[wh.ID] {
				remaining = append(remaining, wh)
			}
		}
		s.state.WorkingTreeHunks = remaining
		s.saveStateLocked()
		s.mu.Unlock()

		s.broadcastEvent("commit_created", unit)
		writeJSONResponse(w, http.StatusOK, map[string]any{
			"ok":      true,
			"sha":     shortSHA,
			"fullSha": fullSHA,
			"message": commitMsg,
			"output":  out,
			"commit":  unit,
		})
	}))

	// POST /api/git/split
	mux.HandleFunc("/api/git/split", s.wrapHandler(true, true, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}

		var body struct {
			CommitID   string               `json:"commit_id"`
			Partitions [][]incomingDiffHunk `json:"partitions"`
			FilePath   string               `json:"file_path"`
			MaxLOC     int                  `json:"max_loc"`
		}
		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&body)
		}

		s.mu.Lock()
		policy := normalizePolicy(s.state.Policy)
		targetDir := s.resolveTargetDirLocked()

		// Mode 1: Partition an existing staged commit unit by commit_id + partitions.
		if strings.TrimSpace(body.CommitID) != "" || len(body.Partitions) > 0 {
			if strings.TrimSpace(body.CommitID) == "" || len(body.Partitions) == 0 {
				s.mu.Unlock()
				writeJSONError(w, http.StatusBadRequest, "Both commit_id and non-empty partitions are required")
				return
			}

			targetIdx := -1
			for i, u := range s.state.StagedAtomicStack {
				if u.ID == body.CommitID {
					targetIdx = i
					break
				}
			}
			if targetIdx == -1 {
				s.mu.Unlock()
				writeJSONError(w, http.StatusNotFound, fmt.Sprintf("Commit %q not found in staged stack", body.CommitID))
				return
			}

			orig := s.state.StagedAtomicStack[targetIdx]
			newUnits := make([]AtomicCommitUnit, 0, len(body.Partitions))
			parentBranch := orig.ParentBranch
			if parentBranch == "" {
				parentBranch = policy.BaseBranch
			}
			nowStr := time.Now().UTC().Format(time.RFC3339)

			for idx, rawPart := range body.Partitions {
				if len(rawPart) == 0 {
					s.mu.Unlock()
					writeJSONError(w, http.StatusBadRequest, fmt.Sprintf("Partition %d cannot be empty", idx+1))
					return
				}
				partHunks := normalizeIncomingHunkSlice(rawPart)
				add, del := 0, 0
				fileSeen := make(map[string]bool)
				var files []string
				for _, h := range partHunks {
					add += h.Additions
					del += h.Deletions
					if h.FilePath != "" && !fileSeen[h.FilePath] {
						fileSeen[h.FilePath] = true
						files = append(files, h.FilePath)
					}
				}
				totalLoc := add + del
				scope := orig.Scope
				if scope == "" && len(partHunks) > 0 {
					scope = partHunks[0].ModuleScope
				}
				cType := orig.Type
				if cType == "" {
					cType = "feat"
				}
				summary := fmt.Sprintf("%s (part %d/%d)", orig.Title, idx+1, len(body.Partitions))
				if orig.Title == "" {
					summary = fmt.Sprintf("split %s part %d", scope, idx+1)
				}
				header := slicer.FormatHeader(string(cType), scope, summary)
				bullets := slicer.GenerateRationaleBullets(string(cType), scope, files, totalLoc, "")
				branchName := fmt.Sprintf("%s-p%d", orig.BranchName, idx+1)
				if orig.BranchName == "" {
					branchName = fmt.Sprintf("%s-%s-p%d", strings.TrimRight(policy.BranchPrefix, "/-"), body.CommitID, idx+1)
				}

				var violations []string
				score := 100
				if policy.MaxLocPerCommit > 0 && totalLoc > policy.MaxLocPerCommit {
					violations = append(violations, fmt.Sprintf("Exceeds max %d LOC guardrail (%d LOC)", policy.MaxLocPerCommit, totalLoc))
					score -= 30
				}
				if policy.MaxFilesPerCommit > 0 && len(files) > policy.MaxFilesPerCommit {
					violations = append(violations, fmt.Sprintf("Exceeds max %d files guardrail (%d files)", policy.MaxFilesPerCommit, len(files)))
					score -= 25
				}
				if score < 0 {
					score = 0
				}

				newUnits = append(newUnits, AtomicCommitUnit{
					ID:                 fmt.Sprintf("%s-p%d", orig.ID, idx+1),
					Type:               cType,
					Scope:              scope,
					Title:              summary,
					Summary:            summary,
					ConventionalHeader: header,
					Header:             header,
					FullMessage:        slicer.BuildFullCommitMessage(header, bullets),
					BodyBullets:        bullets,
					BranchName:         branchName,
					ParentBranch:       parentBranch,
					Files:              files,
					Hunks:              partHunks,
					TotalAdditions:     add,
					TotalDeletions:     del,
					TotalLoc:           totalLoc,
					LOC:                totalLoc,
					ReviewMinutes:      1,
					ComplianceScore:    score,
					Violations:         violations,
					Status:             "staged",
					CreatedAt:          nowStr,
				})
				parentBranch = branchName
			}

			updatedStack := make([]AtomicCommitUnit, 0, len(s.state.StagedAtomicStack)-1+len(newUnits))
			updatedStack = append(updatedStack, s.state.StagedAtomicStack[:targetIdx]...)
			updatedStack = append(updatedStack, newUnits...)
			if targetIdx+1 < len(s.state.StagedAtomicStack) {
				tail := append([]AtomicCommitUnit{}, s.state.StagedAtomicStack[targetIdx+1:]...)
				if len(tail) > 0 && len(newUnits) > 0 {
					tail[0].ParentBranch = newUnits[len(newUnits)-1].BranchName
				}
				updatedStack = append(updatedStack, tail...)
			}

			s.state.StagedAtomicStack = updatedStack
			s.saveStateLocked()
			s.mu.Unlock()

			s.broadcastEvent("stack_updated", map[string]any{"stagedSlices": updatedStack})
			writeJSONResponse(w, http.StatusOK, map[string]any{
				"ok":      true,
				"commits": newUnits,
				"slices":  newUnits,
				"stack":   updatedStack,
			})
			return
		}

		// Mode 2: Split a single file_path from working tree diff.
		if fp := strings.TrimSpace(body.FilePath); fp != "" {
			s.mu.Unlock()
			diffText, report, _, _, _, err := s.analyzeWorkspace(r.Context(), targetDir, false, "", nil)
			if err != nil {
				writeJSONError(w, http.StatusBadRequest, err.Error())
				return
			}
			var targetFD *git.FileDiff
			normTarget := filepath.ToSlash(fp)
			for _, f := range report.Files {
				if filepath.ToSlash(f.NewPath) == normTarget || filepath.ToSlash(f.OldPath) == normTarget {
					targetFD = f
					break
				}
			}
			if targetFD == nil {
				writeJSONError(w, http.StatusNotFound, "File diff not found: "+fp)
				return
			}
			if body.MaxLOC > 0 {
				policy.MaxLocPerCommit = body.MaxLOC
			}
			miniReport := &git.DiffReport{Files: []*git.FileDiff{targetFD}}
			fileHunks := convertDiffReportToHunks(diffText, miniReport)
			slices, _ := runAntigravityAstSlicer(fileHunks, policy)
			writeJSONResponse(w, http.StatusOK, map[string]any{
				"ok":        true,
				"file_path": fp,
				"commits":   slices,
				"slices":    slices,
			})
			return
		}

		// Mode 3: Re-slice current workingTreeHunks deterministically.
		hunks := append([]DiffHunk{}, s.state.WorkingTreeHunks...)
		slices, _ := runAntigravityAstSlicer(hunks, policy)
		s.state.StagedAtomicStack = slices
		s.saveStateLocked()
		s.mu.Unlock()

		writeJSONResponse(w, http.StatusOK, map[string]any{
			"ok":      true,
			"commits": slices,
			"slices":  slices,
			"stack":   slices,
		})
	}))

	// POST /api/git/rebase
	mux.HandleFunc("/api/git/rebase", s.wrapHandler(true, true, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}

		var req struct {
			OrderedCommitIDs    []string `json:"ordered_commit_ids"`
			OrderedCommitIDsAlt []string `json:"orderedCommitIds"`
			BaseBranch          string   `json:"base_branch"`
			BaseBranchAlt       string   `json:"baseBranch"`
			DryRun              bool     `json:"dry_run"`
			DryRunAlt           bool     `json:"dryRun"`
		}
		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&req)
		}

		orderedIDs := req.OrderedCommitIDs
		if len(orderedIDs) == 0 {
			orderedIDs = req.OrderedCommitIDsAlt
		}
		dryRun := req.DryRun || req.DryRunAlt

		s.mu.RLock()
		targetDir := s.resolveTargetDirLocked()
		policy := normalizePolicy(s.state.Policy)
		baseBranch := strings.TrimSpace(req.BaseBranch)
		if baseBranch == "" {
			baseBranch = strings.TrimSpace(req.BaseBranchAlt)
		}
		if baseBranch == "" {
			baseBranch = policy.BaseBranch
		}
		if baseBranch == "" {
			baseBranch = s.state.GitHubConfig.DefaultBranch
		}
		if baseBranch == "" {
			baseBranch = "main"
		}
		stack := append([]AtomicCommitUnit{}, s.state.StagedAtomicStack...)
		s.mu.RUnlock()

		if len(stack) == 0 {
			writeJSONError(w, http.StatusBadRequest, "No active staged stack to rebase")
			return
		}

		if len(orderedIDs) > 0 {
			byID := make(map[string]AtomicCommitUnit, len(stack))
			for _, u := range stack {
				byID[u.ID] = u
			}
			seen := make(map[string]bool, len(orderedIDs))
			reordered := make([]AtomicCommitUnit, 0, len(stack))
			for _, id := range orderedIDs {
				if seen[id] {
					writeJSONError(w, http.StatusBadRequest, fmt.Sprintf("Duplicate commit ID %q in ordered_commit_ids", id))
					return
				}
				u, ok := byID[id]
				if !ok {
					writeJSONError(w, http.StatusBadRequest, fmt.Sprintf("Unknown commit ID %q in ordered_commit_ids", id))
					return
				}
				seen[id] = true
				reordered = append(reordered, u)
			}
			for _, u := range stack {
				if !seen[u.ID] {
					reordered = append(reordered, u)
				}
			}
			parent := baseBranch
			for i := range reordered {
				reordered[i].ParentBranch = parent
				parent = reordered[i].BranchName
			}
			stack = reordered
		}

		graph := git.NewRebaseGraph(baseBranch)
		for _, u := range stack {
			changed := append([]string{}, u.Files...)
			if len(changed) == 0 {
				for _, h := range u.Hunks {
					if h.FilePath != "" {
						changed = append(changed, h.FilePath)
					}
				}
			}
			graph.AddNode(&git.PRNode{
				ID:           u.ID,
				Branch:       u.BranchName,
				BaseBranch:   u.ParentBranch,
				Title:        u.ConventionalHeader,
				PRNumber:     u.PrNumber,
				CommitSHA:    u.Sha,
				ChangedFiles: changed,
			})
		}

		conflicts := graph.DetectConflicts(nil)
		steps, planErr := graph.PlanRebase()
		if planErr != nil {
			writeJSONError(w, http.StatusConflict, "Cannot plan rebase: "+planErr.Error())
			return
		}

		if dryRun {
			writeJSONResponse(w, http.StatusOK, map[string]any{
				"ok":                true,
				"status":            "planned",
				"dry_run":           true,
				"conflicts":         conflicts,
				"steps":             steps,
				"commits":           stack,
				"stagedAtomicStack": stack,
				"stack":             stack,
			})
			return
		}

		ctx := r.Context()
		gitExec := git.NewExecutor(targetDir)
		if gitExec.IsGitRepo(ctx) {
			status, stErr := gitExec.Status(ctx)
			if stErr != nil {
				writeJSONError(w, http.StatusInternalServerError, fmt.Sprintf("Failed to inspect working tree before rebase: %v", stErr))
				return
			}
			if !status.IsClean {
				dirtyFiles := make([]string, 0, len(status.StagedFiles)+len(status.UnstagedFiles)+len(status.UntrackedFiles))
				dirtyFiles = append(dirtyFiles, status.StagedFiles...)
				dirtyFiles = append(dirtyFiles, status.UnstagedFiles...)
				dirtyFiles = append(dirtyFiles, status.UntrackedFiles...)
				writeJSONResponse(w, http.StatusConflict, map[string]any{
					"ok":                false,
					"error":             "Working tree has uncommitted changes; commit or stash before rebasing",
					"conflicting_files": dirtyFiles,
				})
				return
			}

			origBranch, _ := gitExec.CurrentBranch(ctx)
			shaByBranch := make(map[string]string)

			for _, step := range steps {
				if step.Action != "rebase" || !gitBranchExists(ctx, targetDir, step.Branch) {
					continue
				}
				if err := gitExec.Checkout(ctx, step.Branch, false); err != nil {
					writeJSONError(w, http.StatusInternalServerError, fmt.Sprintf("Failed to checkout %s: %v", step.Branch, err))
					return
				}
				if err := gitExec.Rebase(ctx, step.OntoBranch); err != nil {
					var conflictFiles []string
					if cSt, cErr := gitExec.Status(ctx); cErr == nil && cSt != nil {
						conflictFiles = append(conflictFiles, cSt.UnstagedFiles...)
					}
					_ = gitExec.RebaseAbort(ctx)
					if origBranch != "" && origBranch != "HEAD" {
						_ = gitExec.Checkout(ctx, origBranch, false)
					}
					writeJSONResponse(w, http.StatusConflict, map[string]any{
						"ok":                false,
						"error":             fmt.Sprintf("Conflict rebasing %s onto %s: %v", step.Branch, step.OntoBranch, err),
						"conflicting_files": conflictFiles,
					})
					return
				}
				if newSHA, sErr := gitExec.HeadSHA(ctx); sErr == nil {
					if len(newSHA) >= 7 {
						shaByBranch[step.Branch] = newSHA[:7]
					} else {
						shaByBranch[step.Branch] = newSHA
					}
				}
			}
			if origBranch != "" && origBranch != "HEAD" {
				_ = gitExec.Checkout(ctx, origBranch, false)
			}
			for i := range stack {
				if sha, ok := shaByBranch[stack[i].BranchName]; ok {
					stack[i].Sha = sha
				}
			}
		}

		s.mu.Lock()
		s.state.StagedAtomicStack = stack
		s.saveStateLocked()
		s.mu.Unlock()

		s.broadcastEvent("git_operation", map[string]any{
			"operation": "rebase",
			"status":    "completed",
			"base":      baseBranch,
		})

		writeJSONResponse(w, http.StatusOK, map[string]any{
			"ok":                true,
			"status":            "success",
			"message":           "Stack rebase validated and executed successfully.",
			"conflicts":         conflicts,
			"steps":             steps,
			"commits":           stack,
			"stagedAtomicStack": stack,
			"stack":             stack,
		})
	}))

	// POST /api/agents/connect & /api/agents/disconnect
	mux.HandleFunc("/api/agents/connect", s.wrapHandler(false, true, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			AgentID       string `json:"agentId"`
			WorkspacePath string `json:"workspacePath"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		if body.AgentID == "" {
			body.AgentID = "antigravity"
		}
		if !isAllowedAgentID(body.AgentID) {
			w.WriteHeader(http.StatusBadRequest)
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "error": "unsupported agentId"})
			return
		}
		targetDir := body.WorkspacePath
		if targetDir == "" {
			targetDir = s.resolveTargetDir()
		}
		token, err := generateRandomToken(16)
		if err != nil {
			token = fmt.Sprintf("hs_%x", time.Now().UnixNano())
		} else {
			token = "hs_" + token[:16]
		}
		s.mu.Lock()
		for i := range s.state.IdeProfiles {
			if s.state.IdeProfiles[i].ID == body.AgentID {
				s.state.IdeProfiles[i].Connected = false
				s.state.IdeProfiles[i].Status = "awaiting_confirmation"
				s.state.IdeProfiles[i].HandshakeToken = token
				s.state.IdeProfiles[i].PendingWorkspace = targetDir
			}
		}
		s.saveStateLocked()
		s.mu.Unlock()

		authUrl := launchAgentHandshakeWithBase(body.AgentID, targetDir, token, s.activeBaseURL())
		s.broadcastEvent("agent_handshake_initiated", map[string]any{"agentId": body.AgentID, "authUrl": authUrl, "token": token})
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "agentId": body.AgentID, "authUrl": authUrl, "token": token, "status": "awaiting_confirmation"})
	}))

	mux.HandleFunc("/api/agents/disconnect", s.wrapHandler(false, true, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			AgentID string `json:"agentId"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		s.mu.Lock()
		for i := range s.state.IdeProfiles {
			if s.state.IdeProfiles[i].ID == body.AgentID {
				s.state.IdeProfiles[i].Connected, s.state.IdeProfiles[i].Status = false, "idle"
			}
		}
		s.saveStateLocked()
		s.mu.Unlock()
		s.broadcastEvent("agent_disconnected", map[string]any{"agentId": body.AgentID})
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "agentId": body.AgentID})
	}))

	// GET /api/agents/discovered-projects
	mux.HandleFunc("/api/agents/discovered-projects", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		agentID := r.URL.Query().Get("agentId")
		projects := s.DiscoverAgentProjects(agentID)
		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":       true,
			"projects": projects,
		})
	}))

	s.RegisterAgentHandshakeEndpoints(mux)
}

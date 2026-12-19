package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestClaudeCodeActivityBridgePreservesAndRemovesOnlyItsHooks(t *testing.T) {
	workspace := t.TempDir()
	settingsPath := filepath.Join(workspace, ".claude", "settings.local.json")
	if err := os.MkdirAll(filepath.Dir(settingsPath), 0700); err != nil {
		t.Fatal(err)
	}
	initial := []byte(`{"permissions":{"allow":["Read"]},"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"existing-hook"}]}]}}`)
	if err := os.WriteFile(settingsPath, initial, 0600); err != nil {
		t.Fatal(err)
	}

	if err := provisionClaudeCodeActivityBridge(workspace); err != nil {
		t.Fatal(err)
	}
	if err := provisionClaudeCodeActivityBridge(workspace); err != nil {
		t.Fatal(err)
	}

	settings := readClaudeTestSettings(t, settingsPath)
	if settings["permissions"] == nil {
		t.Fatal("existing project-local settings were lost")
	}
	hooks := settings["hooks"].(map[string]any)
	if _, ok := hooks["PreToolUse"]; !ok {
		t.Fatal("existing PreToolUse hook was lost")
	}
	for _, event := range []string{"SessionStart", "PostToolUse", "Stop", "SessionEnd"} {
		groups, ok := hooks[event].([]any)
		if !ok || countOttoClaudeHooks(groups) != 1 {
			t.Fatalf("%s should contain exactly one Otto hook, got %#v", event, hooks[event])
		}
	}
	postToolUse := hooks["PostToolUse"].([]any)[0].(map[string]any)
	if postToolUse["matcher"] != "Edit|Write" {
		t.Fatalf("PostToolUse matcher = %#v", postToolUse["matcher"])
	}
	activityPath := filepath.Join(workspace, filepath.FromSlash(claudeCodeActivityScriptName))
	script, err := os.ReadFile(activityPath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(script, claudeCodeActivityScript) ||
		!bytes.Contains(script, []byte("X-Otto-Nonce")) ||
		bytes.Contains(script, []byte("currentPrompt")) {
		t.Fatal("activity bridge must use local daemon auth without collecting prompt text")
	}

	if err := removeClaudeCodeActivityBridge(workspace); err != nil {
		t.Fatal(err)
	}
	settings = readClaudeTestSettings(t, settingsPath)
	hooks = settings["hooks"].(map[string]any)
	if _, ok := hooks["PreToolUse"]; !ok {
		t.Fatal("disconnect removed an unrelated hook")
	}
	for _, event := range []string{"SessionStart", "PostToolUse", "Stop", "SessionEnd"} {
		if _, ok := hooks[event]; ok {
			t.Fatalf("disconnect left Otto's %s hooks installed", event)
		}
	}
	if _, err := os.Stat(activityPath); !os.IsNotExist(err) {
		t.Fatalf("activity script remains after disconnect: %v", err)
	}
}

func TestClaudeCodeActivityBridgeLeavesMalformedSettingsUntouched(t *testing.T) {
	workspace := t.TempDir()
	settingsPath := filepath.Join(workspace, ".claude", "settings.local.json")
	if err := os.MkdirAll(filepath.Dir(settingsPath), 0700); err != nil {
		t.Fatal(err)
	}
	invalid := []byte(`{"hooks":`)
	if err := os.WriteFile(settingsPath, invalid, 0600); err != nil {
		t.Fatal(err)
	}
	if err := provisionClaudeCodeActivityBridge(workspace); err == nil {
		t.Fatal("expected malformed Claude settings to be rejected")
	}
	actual, err := os.ReadFile(settingsPath)
	if err != nil || !bytes.Equal(actual, invalid) {
		t.Fatalf("malformed settings changed: %q, %v", actual, err)
	}
	if _, err := os.Stat(filepath.Join(workspace, filepath.FromSlash(claudeCodeActivityScriptName))); !os.IsNotExist(err) {
		t.Fatalf("orphaned activity script was installed: %v", err)
	}
}

func TestClaudeCodeAuthorizationPageExplainsLocalActivityScope(t *testing.T) {
	page := renderAgentAuthPage("claude_code", "Claude Code", `C:\repo`, "handshake-token")
	for _, expected := range []string{"Claude Code", ".claude/settings.local.json", "edited file paths only", "Prompt text and source contents are not sent to Otto"} {
		if !strings.Contains(page, expected) {
			t.Errorf("authorization page missing %q", expected)
		}
	}
	if strings.Contains(page, "Autonomous commit slicing") {
		t.Fatal("authorization page must not imply that connection enables automatic commits")
	}
}

func TestClaudeCodeLocalHandshakeInstallsActivityBridgeAndReportsActivity(t *testing.T) {
	server, mux := setupTestServer(t)
	server.SetNonce("claude-test-nonce")
	workspace := t.TempDir()

	connectBody, _ := json.Marshal(map[string]string{
		"agentId": "claude_code", "workspacePath": workspace,
	})
	connectRequest := httptest.NewRequest(http.MethodPost, "/api/agents/connect", bytes.NewReader(connectBody))
	connectRequest.Header.Set("X-Otto-Nonce", "claude-test-nonce")
	connectResponse := httptest.NewRecorder()
	mux.ServeHTTP(connectResponse, connectRequest)
	if connectResponse.Code != http.StatusOK {
		t.Fatalf("connect returned %d: %s", connectResponse.Code, connectResponse.Body.String())
	}
	var handshake struct {
		Token   string `json:"token"`
		AuthURL string `json:"authUrl"`
	}
	if err := json.Unmarshal(connectResponse.Body.Bytes(), &handshake); err != nil || handshake.Token == "" {
		t.Fatalf("invalid handshake response %s: %v", connectResponse.Body.String(), err)
	}
	parsedURL, err := url.Parse(handshake.AuthURL)
	if err != nil || parsedURL.Host != "127.0.0.1:3000" || parsedURL.Query().Get("agentId") != "claude_code" {
		t.Fatalf("Claude Code handshake should use Otto's local daemon URL, got %q (%v)", handshake.AuthURL, err)
	}

	confirmBody, _ := json.Marshal(map[string]string{"agentId": "claude_code", "token": handshake.Token})
	confirmRequest := httptest.NewRequest(http.MethodPost, "/api/agents/confirm", bytes.NewReader(confirmBody))
	confirmResponse := httptest.NewRecorder()
	mux.ServeHTTP(confirmResponse, confirmRequest)
	if confirmResponse.Code != http.StatusOK {
		t.Fatalf("confirm returned %d: %s", confirmResponse.Code, confirmResponse.Body.String())
	}
	settingsPath := filepath.Join(workspace, ".claude", "settings.local.json")
	settings := readClaudeTestSettings(t, settingsPath)
	if countOttoClaudeHooks(settings["hooks"].(map[string]any)["PostToolUse"].([]any)) != 1 {
		t.Fatal("confirmed Claude Code connection did not install a single file activity hook")
	}

	activityBody, _ := json.Marshal(map[string]any{
		"sourceAgent": "claude_code", "workspacePath": workspace,
		"filesTouched": []string{"src/main.go"}, "agentAction": "working",
	})
	activityRequest := httptest.NewRequest(http.MethodPost, "/api/agents/activity", bytes.NewReader(activityBody))
	activityRequest.Header.Set("X-Otto-Nonce", "claude-test-nonce")
	activityResponse := httptest.NewRecorder()
	mux.ServeHTTP(activityResponse, activityRequest)
	if activityResponse.Code != http.StatusOK {
		t.Fatalf("activity returned %d: %s", activityResponse.Code, activityResponse.Body.String())
	}
	var profile IdeAgentProfile
	for _, candidate := range server.state.IdeProfiles {
		if candidate.ID == "claude_code" {
			profile = candidate
		}
	}
	if !profile.Connected || profile.Status != "working" || len(profile.ActiveFiles) != 1 || profile.ActiveFiles[0] != "src/main.go" {
		t.Fatalf("Claude Code activity was not visible in Otto profile state: %+v", profile)
	}

	disconnectBody, _ := json.Marshal(map[string]string{"agentId": "claude_code"})
	disconnectRequest := httptest.NewRequest(http.MethodPost, "/api/agents/disconnect", bytes.NewReader(disconnectBody))
	disconnectRequest.Header.Set("X-Otto-Nonce", "claude-test-nonce")
	disconnectResponse := httptest.NewRecorder()
	mux.ServeHTTP(disconnectResponse, disconnectRequest)
	if disconnectResponse.Code != http.StatusOK {
		t.Fatalf("disconnect returned %d: %s", disconnectResponse.Code, disconnectResponse.Body.String())
	}
	if _, err := os.Stat(settingsPath); err != nil {
		t.Fatalf("disconnect should preserve unrelated project-local settings: %v", err)
	}
}

func TestEnsureDefaultIdeProfilesMigratesExistingState(t *testing.T) {
	state := AppState{IdeProfiles: []IdeAgentProfile{{ID: "vscode", Name: "My VS Code", Status: "working", Connected: true}}}
	if !ensureDefaultIdeProfiles(&state) {
		t.Fatal("expected missing profiles to be migrated")
	}
	if ensureDefaultIdeProfiles(&state) {
		t.Fatal("expected profile migration to be idempotent")
	}
	if len(state.IdeProfiles) != 4 {
		t.Fatalf("profile migration produced %d profiles, want 4", len(state.IdeProfiles))
	}
	var retained, claude bool
	for _, profile := range state.IdeProfiles {
		if profile.ID == "vscode" {
			retained = profile.Name == "My VS Code" && profile.Connected && profile.Status == "working"
		}
		if profile.ID == "claude_code" && profile.Name == "Claude Code" {
			claude = true
		}
	}
	if !retained || !claude {
		t.Fatalf("profile migration did not preserve existing state and add Claude Code: %+v", state.IdeProfiles)
	}
}

func readClaudeTestSettings(t *testing.T, path string) map[string]any {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var settings map[string]any
	if err := json.Unmarshal(data, &settings); err != nil {
		t.Fatal(err)
	}
	return settings
}

func countOttoClaudeHooks(groups []any) int {
	count := 0
	for _, rawGroup := range groups {
		group, ok := rawGroup.(map[string]any)
		if !ok {
			continue
		}
		entries, ok := group["hooks"].([]any)
		if !ok {
			continue
		}
		for _, rawEntry := range entries {
			entry, ok := rawEntry.(map[string]any)
			if ok && isOttoClaudeActivityHook(entry) {
				count++
			}
		}
	}
	return count
}

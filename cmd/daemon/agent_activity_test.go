package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestAgentActivityRequiresConfirmedWorkspaceAndBounds(t *testing.T) {
	workspace := t.TempDir()
	stateFile := filepath.Join(t.TempDir(), "state.json")
	server := NewDaemonServerWithPath(stateFile)
	server.state.IdeProfiles = []IdeAgentProfile{{
		ID: "vscode", Connected: true, Status: "watching_realtime", PendingWorkspace: workspace,
	}}
	err := server.applyAgentActivity(agentActivityEvent{
		SourceAgent: "vscode", Workspace: workspace, FilesTouched: []string{"internal/parser.go", "internal/parser.go"}, AgentAction: "working",
	})
	if err != nil {
		t.Fatalf("valid activity rejected: %v", err)
	}
	profile := server.state.IdeProfiles[0]
	if profile.Status != "working" || profile.CurrentPrompt != "" || len(profile.ActiveFiles) != 1 || profile.ActiveFiles[0] != "internal/parser.go" || profile.LastActiveAt == nil || time.Since(*profile.LastActiveAt) > time.Minute {
		t.Fatalf("activity snapshot not stored correctly: %+v", profile)
	}
	if err := server.applyAgentActivity(agentActivityEvent{
		SourceAgent: "vscode", Workspace: workspace, FilesTouched: []string{"internal/parser.go"}, AgentAction: "saved",
	}); err != nil {
		t.Fatalf("saved activity rejected: %v", err)
	}
	if got := server.state.IdeProfiles[0].Status; got != "working" {
		t.Fatalf("saved activity status = %q, want working", got)
	}

	for name, event := range map[string]agentActivityEvent{
		"wrong workspace": {SourceAgent: "vscode", Workspace: t.TempDir(), AgentAction: "working"},
		"traversal":       {SourceAgent: "vscode", Workspace: workspace, FilesTouched: []string{"../outside.go"}, AgentAction: "working"},
		"too many files":  {SourceAgent: "vscode", Workspace: workspace, FilesTouched: make([]string, maxAgentActiveFiles+1), AgentAction: "working"},
	} {
		t.Run(name, func(t *testing.T) {
			if err := server.applyAgentActivity(event); err == nil {
				t.Fatal("expected invalid activity to be rejected")
			}
		})
	}

	server.state.IdeProfiles[0].Connected = false
	if err := server.applyAgentActivity(agentActivityEvent{SourceAgent: "vscode", Workspace: workspace, AgentAction: "working"}); err == nil {
		t.Fatal("activity from a disconnected profile was accepted")
	}
}

func TestAgentActivityIdleClearsActiveFilesWithoutDisconnecting(t *testing.T) {
	workspace := t.TempDir()
	server := NewDaemonServerWithPath(filepath.Join(t.TempDir(), "state.json"))
	server.state.IdeProfiles = []IdeAgentProfile{{
		ID: "vscode", Connected: true, Status: "working", PendingWorkspace: workspace,
		ActiveFiles: []string{"src/main.ts"},
	}}

	if err := server.applyAgentActivity(agentActivityEvent{
		SourceAgent: "vscode", Workspace: workspace, AgentAction: "idle",
	}); err != nil {
		t.Fatalf("idle activity was rejected: %v", err)
	}

	profile := server.state.IdeProfiles[0]
	if !profile.Connected || profile.Status != "watching_realtime" || len(profile.ActiveFiles) != 0 {
		t.Fatalf("idle activity should clear files while preserving the connection: %+v", profile)
	}
}

func TestAgentActivityEventUpdatesConnectedProfile(t *testing.T) {
	server, mux := setupTestServer(t)
	workspace := t.TempDir()
	server.SetNonce("test-daemon-nonce")
	server.mu.Lock()
	server.state.IdeProfiles = []IdeAgentProfile{{
		ID: "vscode", Name: "VS Code", Connected: true, Status: "watching_realtime", PendingWorkspace: workspace,
	}}
	server.saveStateLocked()
	server.mu.Unlock()
	events := make(chan string, 1)
	server.clientsMu.Lock()
	server.sseClients[events] = struct{}{}
	server.clientsMu.Unlock()
	t.Cleanup(func() {
		server.clientsMu.Lock()
		delete(server.sseClients, events)
		server.clientsMu.Unlock()
	})

	payload, _ := json.Marshal(map[string]any{
		"sourceAgent": "vscode", "workspacePath": workspace,
		"agentAction":  "working",
		"filesTouched": []string{"lib/parser.dart"},
	})
	recorder := httptest.NewRecorder()
	activityRequest := httptest.NewRequest(http.MethodPost, "/api/agents/activity", bytes.NewReader(payload))
	activityRequest.Header.Set("X-Otto-Nonce", "test-daemon-nonce")
	mux.ServeHTTP(recorder, activityRequest)
	if recorder.Code != http.StatusOK {
		t.Fatalf("activity request returned %d: %s", recorder.Code, recorder.Body.String())
	}
	var envelope struct {
		Payload map[string]any `json:"payload"`
	}
	message := <-events
	data := strings.TrimSpace(strings.TrimPrefix(message, "data: "))
	if err := json.Unmarshal([]byte(data), &envelope); err != nil {
		t.Fatalf("decode activity event: %v", err)
	}
	if got := envelope.Payload["workspacePath"]; got != filepath.Clean(workspace) {
		t.Fatalf("activity SSE workspacePath = %#v, want %q", got, filepath.Clean(workspace))
	}
	server.mu.RLock()
	profile := server.state.IdeProfiles[0]
	server.mu.RUnlock()
	if profile.CurrentPrompt != "" || profile.Status != "working" || len(profile.ActiveFiles) != 1 {
		t.Fatalf("activity event did not update connected profile: %+v", profile)
	}
	status := httptest.NewRecorder()
	mux.ServeHTTP(status, httptest.NewRequest(http.MethodGet, "/api/antigravity/status", nil))
	var response struct {
		Profiles []IdeAgentProfile `json:"ideProfiles"`
	}
	if status.Code != http.StatusOK || json.Unmarshal(status.Body.Bytes(), &response) != nil || len(response.Profiles) != 1 || response.Profiles[0].CurrentPrompt != "" {
		t.Fatalf("status endpoint did not expose current activity: %d %s", status.Code, status.Body.String())
	}

	badPayload, _ := json.Marshal(map[string]any{
		"sourceAgent": "vscode", "workspacePath": filepath.Join(workspace, "other"),
		"agentAction": "working", "filesTouched": []string{"lib/parser.dart"},
	})
	rejected := httptest.NewRecorder()
	badRequest := httptest.NewRequest(http.MethodPost, "/api/agents/activity", bytes.NewReader(badPayload))
	badRequest.Header.Set("X-Otto-Nonce", "test-daemon-nonce")
	mux.ServeHTTP(rejected, badRequest)
	if rejected.Code != http.StatusForbidden {
		t.Fatalf("mismatched workspace returned %d, want forbidden", rejected.Code)
	}
	for name, nonce := range map[string]string{"missing": "", "wrong": "not-the-nonce"} {
		t.Run(name+" token", func(t *testing.T) {
			request := httptest.NewRequest(http.MethodPost, "/api/agents/activity", bytes.NewReader(payload))
			if nonce != "" {
				request.Header.Set("X-Otto-Nonce", nonce)
			}
			response := httptest.NewRecorder()
			mux.ServeHTTP(response, request)
			if response.Code != http.StatusUnauthorized {
				t.Fatalf("invalid daemon nonce returned %d, want unauthorized", response.Code)
			}
		})
	}
	legacy := httptest.NewRecorder()
	mux.ServeHTTP(legacy, httptest.NewRequest(http.MethodPost, "/api/antigravity/events", bytes.NewReader(payload)))
	if legacy.Code != http.StatusBadRequest {
		t.Fatalf("legacy unauthenticated event activity returned %d, want bad request", legacy.Code)
	}
}

func TestAntigravityActivityUsesConnectedLocalWorktree(t *testing.T) {
	workspace := t.TempDir()
	server := NewDaemonServerWithPath(filepath.Join(t.TempDir(), "state.json"))
	server.antigravity.Connected = true
	server.antigravity.WorktreePath = workspace
	server.state.IdeProfiles = []IdeAgentProfile{{
		ID: "antigravity", Name: "Google Antigravity", Connected: true, Status: "watching_realtime",
	}}

	if err := server.applyAgentActivity(agentActivityEvent{
		SourceAgent: "antigravity", Workspace: workspace,
		FilesTouched: []string{"frontend_flutter/lib/main.dart"}, AgentAction: "working",
	}); err != nil {
		t.Fatalf("connected Antigravity local worktree was rejected: %v", err)
	}
	profile := server.state.IdeProfiles[0]
	if profile.Status != "working" || len(profile.ActiveFiles) != 1 || profile.ActiveFiles[0] != "frontend_flutter/lib/main.dart" {
		t.Fatalf("Antigravity activity was not recorded: %+v", profile)
	}

	if err := server.applyAgentActivity(agentActivityEvent{
		SourceAgent: "antigravity", Workspace: t.TempDir(), AgentAction: "working",
	}); err == nil {
		t.Fatal("Antigravity activity from a different workspace was accepted")
	}
	server.antigravity.Connected = false
	if err := server.applyAgentActivity(agentActivityEvent{
		SourceAgent: "antigravity", Workspace: workspace, AgentAction: "working",
	}); err == nil {
		t.Fatal("Antigravity activity was accepted after its local connection closed")
	}
}

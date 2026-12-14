package main

import (
	"path/filepath"
	"testing"
)

func TestWorkspaceSwitchScopesPushedStackHistory(t *testing.T) {
	root := t.TempDir()
	firstRepo := filepath.Join(root, "first")
	secondRepo := filepath.Join(root, "second")
	server := &DaemonServer{
		state: AppState{
			PushedStack: []AtomicCommitUnit{{ID: "first-pr", PrNumber: 11}},
			GitHubConfig: GitHubConfig{
				LastSyncedAt: "2026-12-12T12:00:00Z",
			},
		},
		antigravity: AntigravitySession{WorktreePath: firstRepo},
	}

	server.switchPushedStackWorkspaceLocked(secondRepo)
	if len(server.state.PushedStack) != 0 {
		t.Fatalf("second repository inherited first repository PRs: %+v", server.state.PushedStack)
	}
	if got := server.state.PushedStackByWorkspace[workspaceStackKey(firstRepo)]; len(got) != 1 || got[0].ID != "first-pr" {
		t.Fatalf("first repository PR history was not retained: %+v", got)
	}
	if server.state.GitHubConfig.LastSyncedAt != "" {
		t.Fatalf("last sync time leaked into the second repository: %q", server.state.GitHubConfig.LastSyncedAt)
	}

	server.state.PushedStack = []AtomicCommitUnit{{ID: "second-pr", PrNumber: 22}}
	server.rememberActivePushedStackLocked()
	server.switchPushedStackWorkspaceLocked(firstRepo)

	if len(server.state.PushedStack) != 1 || server.state.PushedStack[0].ID != "first-pr" {
		t.Fatalf("returning to the first repository did not restore its PR history: %+v", server.state.PushedStack)
	}
	if got := server.state.PushedStackByWorkspace[workspaceStackKey(secondRepo)]; len(got) != 1 || got[0].ID != "second-pr" {
		t.Fatalf("second repository PR history was not retained: %+v", got)
	}
}

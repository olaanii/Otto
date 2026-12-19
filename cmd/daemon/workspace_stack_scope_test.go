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

func TestLocalCommitsStayWithTheirWorkspace(t *testing.T) {
	root := t.TempDir()
	first := filepath.Join(root, "first")
	second := filepath.Join(root, "second")
	server := &DaemonServer{antigravity: AntigravitySession{WorktreePath: first}}
	commit := AtomicCommitUnit{ID: "full-sha", Sha: "full-sha", Title: "approved"}
	server.rememberLocalCommitLocked(first, commit)
	server.rememberLocalCommitLocked(first, commit)
	if len(server.state.LocalCommits) != 1 {
		t.Fatalf("local commit was not retained exactly once: %+v", server.state.LocalCommits)
	}
	server.switchPushedStackWorkspaceLocked(second)
	if len(server.state.LocalCommits) != 0 {
		t.Fatal("local commit leaked into another workspace")
	}
	server.switchPushedStackWorkspaceLocked(first)
	if len(server.state.LocalCommits) != 1 || server.state.LocalCommits[0].Sha != commit.Sha {
		t.Fatalf("local commit was not restored: %+v", server.state.LocalCommits)
	}
}

func TestCommitRefreshDoesNotOverwriteAnotherWorkspace(t *testing.T) {
	server, _ := setupTestServer(t)
	first, second := t.TempDir(), t.TempDir()
	server.mu.Lock()
	server.antigravity.WorktreePath = second
	server.state.WorkingTreeHunks = []DiffHunk{{ID: "second-hunk"}}
	server.state.StagedAtomicStack = []AtomicCommitUnit{{ID: "second-plan"}}
	server.mu.Unlock()
	if server.applyCommitRefresh(first, []DiffHunk{{ID: "first-hunk"}}, []AtomicCommitUnit{{ID: "first-plan"}}) {
		t.Fatal("refresh from the previous workspace was applied")
	}
	if server.state.WorkingTreeHunks[0].ID != "second-hunk" || server.state.StagedAtomicStack[0].ID != "second-plan" {
		t.Fatal("the active workspace was overwritten")
	}
	if !server.applyCommitRefresh(second, []DiffHunk{{ID: "new-hunk"}}, []AtomicCommitUnit{{ID: "new-plan"}}) {
		t.Fatal("refresh for the active workspace was rejected")
	}
}

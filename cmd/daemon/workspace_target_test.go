package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestGitRepositoryRootNormalizesNestedDirectories(t *testing.T) {
	repoRoot := initTestGitRepo(t, false)
	nested := filepath.Join(repoRoot, "frontend", "lib")
	if err := os.MkdirAll(nested, 0o755); err != nil {
		t.Fatal(err)
	}

	if got := gitRepositoryRoot(nested); filepath.Clean(got) != filepath.Clean(repoRoot) {
		t.Fatalf("gitRepositoryRoot(%q) = %q, want %q", nested, got, repoRoot)
	}
}

func TestGitRepositoryRootLeavesNonRepositoriesUnselected(t *testing.T) {
	if got := gitRepositoryRoot(t.TempDir()); got != "" {
		t.Fatalf("non-repository directory was selected as a workspace: %q", got)
	}
}

func TestLoadedWorkspacePathIsNormalizedToRepositoryRoot(t *testing.T) {
	repoRoot := initTestGitRepo(t, false)
	nested := filepath.Join(repoRoot, "frontend", "build", "daemon")
	if err := os.MkdirAll(nested, 0o755); err != nil {
		t.Fatal(err)
	}

	stateDir := t.TempDir()
	stateFile := filepath.Join(stateDir, "state.json")
	stateData, err := json.Marshal(AppState{
		Policy:      GuardrailPolicy{MaxLocPerCommit: 80},
		Antigravity: &AntigravitySession{WorktreePath: nested},
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(stateFile, stateData, 0o600); err != nil {
		t.Fatal(err)
	}

	server := NewDaemonServerWithPaths(stateFile, filepath.Join(stateDir, "secrets.bin"))
	if got := filepath.Clean(server.antigravity.WorktreePath); got != filepath.Clean(repoRoot) {
		t.Fatalf("loaded workspace = %q, want Git root %q", got, repoRoot)
	}
	if got := filepath.Clean(server.state.Antigravity.WorktreePath); got != filepath.Clean(repoRoot) {
		t.Fatalf("persisted workspace = %q, want Git root %q", got, repoRoot)
	}
}

func TestResolveTargetDirDoesNotFallBackWhenNoWorkspaceIsSelected(t *testing.T) {
	server := NewDaemonServerWithPath(filepath.Join(t.TempDir(), "state.json"))
	server.antigravity.WorktreePath = ""

	if got := server.resolveTargetDirLocked(); got != "" {
		t.Fatalf("unselected workspace resolved to %q", got)
	}
}

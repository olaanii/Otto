package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestPublishLocalCommitReviewsExactCommitWithoutTouchingWorktree(t *testing.T) {
	server, mux := setupTestServer(t)
	repo, bare := initRepoWithBareOrigin(t)
	if err := os.WriteFile(filepath.Join(repo, "feature.txt"), []byte("feature\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, repo, "add", "feature.txt")
	runGitTestCmd(t, repo, "commit", "-m", "feat: local work")
	sha := runGitTestCmd(t, repo, "rev-parse", "HEAD")
	if err := os.WriteFile(filepath.Join(repo, "editing.txt"), []byte("still working\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, repo, "add", "editing.txt")
	if err := os.WriteFile(filepath.Join(repo, "editing.txt"), []byte("still working\nmore edits\n"), 0644); err != nil {
		t.Fatal(err)
	}
	before := runGitTestCmd(t, repo, "status", "--porcelain=v1")
	server.mu.Lock()
	server.antigravity.WorktreePath = repo
	server.rememberLocalCommitLocked(repo, AtomicCommitUnit{ID: sha, Sha: sha, ConventionalHeader: "feat: local work"})
	server.state.StagedAtomicStack = []AtomicCommitUnit{{ID: "live-proposal"}}
	server.mu.Unlock()
	post := func(payload any) *httptest.ResponseRecorder {
		t.Helper()
		body, _ := json.Marshal(payload)
		response := httptest.NewRecorder()
		mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/publish-local-commit", bytes.NewReader(body)))
		return response
	}
	preview := post(map[string]any{"sha": sha, "dryRun": true})
	if preview.Code != http.StatusOK {
		t.Fatalf("preview: %d %s", preview.Code, preview.Body.String())
	}
	var data struct {
		Plan localPublishPlan `json:"plan"`
	}
	if err := json.Unmarshal(preview.Body.Bytes(), &data); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, repo, "remote", "set-url", "--push", "origin", filepath.Join(t.TempDir(), "other.git"))
	if mismatch := post(map[string]any{"sha": sha, "dryRun": true}); mismatch.Code != http.StatusConflict {
		t.Fatalf("mismatched push destination was accepted: %s", mismatch.Body.String())
	}
	runGitTestCmd(t, repo, "remote", "set-url", "--delete", "--push", "origin", ".*")
	if data.Plan.SHA != sha || data.Plan.Base != "main" || data.Plan.CanCreateDraft {
		t.Fatalf("unexpected plan: %+v", data.Plan)
	}
	stale := data.Plan
	stale.BaseSHA = strings.Repeat("0", len(sha))
	if response := post(map[string]any{"sha": sha, "expected": stale}); response.Code != http.StatusConflict {
		t.Fatalf("stale plan accepted: %s", response.Body.String())
	}
	// A destination created between preview and confirmation is never replaced.
	runGitTestCmd(t, repo, "push", "origin", "HEAD~1:refs/heads/"+data.Plan.Branch)
	if response := post(map[string]any{"sha": sha, "expected": data.Plan}); response.Code != http.StatusConflict {
		t.Fatalf("existing destination accepted: %s", response.Body.String())
	}
	runGitTestCmd(t, repo, "push", "origin", ":refs/heads/"+data.Plan.Branch)
	response := post(map[string]any{"sha": sha, "expected": data.Plan})
	if response.Code != http.StatusOK {
		t.Fatalf("publish: %d %s", response.Code, response.Body.String())
	}
	if got := runGitTestCmd(t, bare, "rev-parse", "refs/heads/"+data.Plan.Branch); got != sha {
		t.Fatalf("wrong pushed SHA: %s", got)
	}
	if got := runGitTestCmd(t, repo, "status", "--porcelain=v1"); got != before {
		t.Fatalf("working state changed: %q -> %q", before, got)
	}
	if branch := runGitTestCmd(t, repo, "branch", "--show-current"); branch != "main" {
		t.Fatalf("checkout changed: %s", branch)
	}
	server.mu.RLock()
	defer server.mu.RUnlock()
	if len(server.state.PushedStack) != 1 || server.state.PushedStack[0].Sha != sha || len(server.state.StagedAtomicStack) != 1 || server.state.StagedAtomicStack[0].ID != "live-proposal" {
		t.Fatalf("wrong state: pushed=%+v staged=%+v", server.state.PushedStack, server.state.StagedAtomicStack)
	}
}

func TestPublishLocalCommitRejectsUnreviewedParentHistory(t *testing.T) {
	server, mux := setupTestServer(t)
	repo, _ := initRepoWithBareOrigin(t)
	for _, name := range []string{"one", "two"} {
		if err := os.WriteFile(filepath.Join(repo, name), []byte(name), 0644); err != nil {
			t.Fatal(err)
		}
		runGitTestCmd(t, repo, "add", name)
		runGitTestCmd(t, repo, "commit", "-m", "feat: "+name)
	}
	sha := runGitTestCmd(t, repo, "rev-parse", "HEAD")
	server.mu.Lock()
	server.antigravity.WorktreePath = repo
	server.rememberLocalCommitLocked(repo, AtomicCommitUnit{ID: sha, Sha: sha})
	server.mu.Unlock()
	body, _ := json.Marshal(map[string]any{"sha": sha, "dryRun": true})
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/publish-local-commit", bytes.NewReader(body)))
	if response.Code != http.StatusConflict || !strings.Contains(response.Body.String(), "not this commit's parent") {
		t.Fatalf("unexpected response: %d %s", response.Code, response.Body.String())
	}
}

func TestPublishLocalCommitCanStackOnPushedBranchWithPendingPR(t *testing.T) {
	server, mux := setupTestServer(t)
	repo, _ := initRepoWithBareOrigin(t)
	for _, name := range []string{"one", "two"} {
		if err := os.WriteFile(filepath.Join(repo, name), []byte(name), 0644); err != nil {
			t.Fatal(err)
		}
		runGitTestCmd(t, repo, "add", name)
		runGitTestCmd(t, repo, "commit", "-m", "feat: "+name)
		if name == "one" {
			runGitTestCmd(t, repo, "push", "origin", "HEAD:refs/heads/otto/first")
		}
	}
	sha := runGitTestCmd(t, repo, "rev-parse", "HEAD")
	parent := runGitTestCmd(t, repo, "rev-parse", "HEAD^")
	server.mu.Lock()
	server.antigravity.WorktreePath = repo
	server.rememberLocalCommitLocked(repo, AtomicCommitUnit{ID: sha, Sha: sha})
	server.state.PushedStack = []AtomicCommitUnit{{Sha: parent, BranchName: "otto/first", PushOutcome: "pr_failed"}}
	server.mu.Unlock()
	body, _ := json.Marshal(map[string]any{"sha": sha, "dryRun": true})
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/publish-local-commit", bytes.NewReader(body)))
	if response.Code != http.StatusOK {
		t.Fatalf("preview: %d %s", response.Code, response.Body.String())
	}
	var result struct {
		Plan localPublishPlan `json:"plan"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &result); err != nil {
		t.Fatal(err)
	}
	if result.Plan.Base != "otto/first" || result.Plan.BaseSHA != parent {
		t.Fatalf("wrong base: %+v", result.Plan)
	}
}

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

func TestGitDeleteBranchGuardsCurrentAndDeletesOther(t *testing.T) {
	server, _ := setupTestServer(t)
	dir := initTestGitRepo(t, true)
	server.mu.Lock()
	server.antigravity.WorktreePath = dir
	server.mu.Unlock()
	runGitTestCmd(t, dir, "branch", "topic")
	call := func(branch string) *httptest.ResponseRecorder {
		b, _ := json.Marshal(map[string]string{"branch": branch})
		r := httptest.NewRequest(http.MethodPost, "/api/git/delete-branch", bytes.NewReader(b))
		w := httptest.NewRecorder()
		server.handleGitDeleteBranch(w, r)
		return w
	}
	if got := call("main").Code; got != http.StatusConflict {
		t.Fatalf("current branch response = %d", got)
	}
	if got := call("topic").Code; got != http.StatusOK {
		t.Fatalf("delete branch response = %d, body=%s", got, call("topic").Body.String())
	}
	if gitBranchExists(httptest.NewRequest("GET", "/", nil).Context(), dir, "topic") {
		t.Fatal("topic branch still exists")
	}
	if got := call("--force").Code; got != http.StatusBadRequest {
		t.Fatalf("invalid branch response = %d", got)
	}
}

func TestGitDeleteBranchLetsGitRefuseUnmergedBranch(t *testing.T) {
	server, _ := setupTestServer(t)
	dir := initTestGitRepo(t, true)
	server.mu.Lock()
	server.antigravity.WorktreePath = dir
	server.mu.Unlock()
	base := runGitTestCmd(t, dir, "branch", "--show-current")
	runGitTestCmd(t, dir, "checkout", "-b", "unmerged-topic")
	if err := os.WriteFile(filepath.Join(dir, "topic-only.txt"), []byte("topic\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, dir, "add", "topic-only.txt")
	runGitTestCmd(t, dir, "-c", "user.name=Otto Test", "-c", "user.email=otto@example.test", "commit", "-m", "topic")
	runGitTestCmd(t, dir, "checkout", base)
	body, _ := json.Marshal(map[string]string{"branch": "unmerged-topic"})
	req := httptest.NewRequest(http.MethodPost, "/api/git/delete-branch", bytes.NewReader(body))
	rec := httptest.NewRecorder()
	server.handleGitDeleteBranch(rec, req)
	if rec.Code != http.StatusConflict {
		t.Fatalf("unmerged branch response = %d: %s", rec.Code, rec.Body.String())
	}
	if !gitBranchExists(req.Context(), dir, "unmerged-topic") {
		t.Fatal("unmerged branch was deleted")
	}
}

func TestGitDiscardWorktreeRestoresTrackedAndRemovesUntrackedPreservingIndex(t *testing.T) {
	server, _ := setupTestServer(t)
	dir := initTestGitRepo(t, true)
	server.mu.Lock()
	server.antigravity.WorktreePath = dir
	server.state.WorkingTreeHunks = []DiffHunk{{FilePath: "tracked.txt"}, {FilePath: "new.txt"}}
	server.mu.Unlock()
	// Stage a change, then add a separate unstaged change to prove the index is preserved.
	if err := os.WriteFile(filepath.Join(dir, "tracked.txt"), []byte("staged\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, dir, "add", "tracked.txt")
	if err := os.WriteFile(filepath.Join(dir, "tracked.txt"), []byte("unstaged\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "new.txt"), []byte("new\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(map[string]any{"paths": []string{"tracked.txt", "new.txt"}})
	req := httptest.NewRequest(http.MethodPost, "/api/git/discard-worktree", bytes.NewReader(body))
	rec := httptest.NewRecorder()
	server.handleGitDiscardWorktree(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("discard response = %d: %s", rec.Code, rec.Body.String())
	}
	got, err := os.ReadFile(filepath.Join(dir, "tracked.txt"))
	if err != nil {
		t.Fatal(err)
	}
	if strings.ReplaceAll(string(got), "\r\n", "\n") != "staged\n" {
		t.Fatalf("tracked file = %q; want staged content", got)
	}
	if _, err := os.Stat(filepath.Join(dir, "new.txt")); !os.IsNotExist(err) {
		t.Fatalf("untracked file remains: %v", err)
	}
	if staged := runGitTestCmd(t, dir, "diff", "--cached", "--", "tracked.txt"); !strings.Contains(staged, "+staged") {
		t.Fatalf("staged index was not preserved: %s", staged)
	}
}

func TestGitDiscardRejectsStaleAndTraversalAndDoesNotFollowSymlink(t *testing.T) {
	server, _ := setupTestServer(t)
	dir := initTestGitRepo(t, true)
	server.mu.Lock()
	server.antigravity.WorktreePath = dir
	server.state.WorkingTreeHunks = []DiffHunk{{FilePath: "link"}}
	server.mu.Unlock()
	outside := filepath.Join(t.TempDir(), "keep.txt")
	if err := os.WriteFile(outside, []byte("safe"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(dir, "link")); err != nil {
		t.Skipf("symlink unavailable: %v", err)
	}
	call := func(path string) *httptest.ResponseRecorder {
		b, _ := json.Marshal(map[string][]string{"paths": {path}})
		r := httptest.NewRequest(http.MethodPost, "/api/git/discard-worktree", bytes.NewReader(b))
		w := httptest.NewRecorder()
		server.handleGitDiscardWorktree(w, r)
		return w
	}
	if got := call("../keep.txt").Code; got != http.StatusBadRequest {
		t.Fatalf("traversal response = %d", got)
	}
	if got := call("stale.txt").Code; got != http.StatusConflict {
		t.Fatalf("stale response = %d", got)
	}
	if got := call("link").Code; got != http.StatusOK {
		t.Fatalf("symlink discard response = %d: %s", got, call("link").Body.String())
	}
	if b, err := os.ReadFile(outside); err != nil || string(b) != "safe" {
		t.Fatalf("symlink target changed: %q, %v", b, err)
	}
}

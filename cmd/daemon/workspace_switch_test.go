package main

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestReopenWorkspacePreservesOnlyCurrentEditedPlan(t *testing.T) {
	server, mux := setupTestServer(t)
	repo := initTestGitRepo(t, true)
	file := filepath.Join(repo, "review.txt")
	if err := os.WriteFile(file, []byte("first change\n"), 0644); err != nil {
		t.Fatal(err)
	}
	server.antigravity.WorktreePath = repo
	diff, _, hunks, stack, _, err := server.analyzeWorkspace(context.Background(), repo, false, "", nil)
	if err != nil || len(stack) == 0 {
		t.Fatalf("analyze fixture: %v", err)
	}
	stack[0].Title = "reviewed custom title"
	key := workingPlanKey(context.Background(), repo, diff, normalizePolicy(server.state.Policy))
	server.state.WorkingTreeHunks = hunks
	server.state.StagedAtomicStack = stack
	server.state.AnalysisKey = key
	server.state.SplitKey = editedPlanKey(key, stack)
	open := func() {
		payload, _ := json.Marshal(map[string]any{"path": repo})
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/workspace/open", bytes.NewReader(payload)))
		if rec.Code != http.StatusOK {
			t.Fatalf("open returned %d: %s", rec.Code, rec.Body.String())
		}
	}
	open()
	if len(server.state.StagedAtomicStack) == 0 || server.state.StagedAtomicStack[0].Title != "reviewed custom title" {
		t.Fatal("reopening the same unchanged workspace discarded its edited plan")
	}
	if err := os.WriteFile(file, []byte("a newer change\n"), 0644); err != nil {
		t.Fatal(err)
	}
	open()
	if len(server.state.StagedAtomicStack) != 0 || server.state.SplitKey != "" {
		t.Fatal("reopening a changed workspace retained a stale edited plan")
	}
}

func TestOpenWorkspaceDoesNotPresentHistoryAsPublishPlan(t *testing.T) {
	server, mux := setupTestServer(t)
	repo := initTestGitRepo(t, true)
	server.mu.Lock()
	server.state.StagedAtomicStack = []AtomicCommitUnit{{ID: "previous-workspace"}}
	server.state.WorkingTreeHunks = []DiffHunk{{ID: "old-hunk"}}
	server.mu.Unlock()
	payload, _ := json.Marshal(map[string]any{"path": repo})
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/workspace/open", bytes.NewReader(payload)))
	if rec.Code != http.StatusOK {
		t.Fatalf("open workspace returned %d: %s", rec.Code, rec.Body.String())
	}
	server.mu.RLock()
	defer server.mu.RUnlock()
	if len(server.state.StagedAtomicStack) != 0 || len(server.state.WorkingTreeHunks) != 0 {
		t.Fatalf("repository history or previous workspace remained in publish state: %+v", server.state.StagedAtomicStack)
	}
}

func TestWorkspaceSwitchBranchValidatesAndSwitchesActiveBranch(t *testing.T) {
	server, mux := setupTestServer(t)
	repo := initTestGitRepo(t, true)
	runGitTestCmd(t, repo, "branch", "develop")
	server.antigravity.WorktreePath = repo

	req := httptest.NewRequest(http.MethodPost, "/api/workspace/switch-branch", bytes.NewBufferString(`{"branch":"develop"}`))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("switch returned %d: %s", rec.Code, rec.Body.String())
	}
	var response map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &response); err != nil {
		t.Fatal(err)
	}
	if response["ok"] != true || response["branch"] != "develop" || workspaceBranch(repo) != "develop" {
		t.Fatalf("switch response/state mismatch: response=%v branch=%q", response, workspaceBranch(repo))
	}
}

func TestWorkspaceSwitchBranchRejectsInvalidTargetsWithoutStartingSession(t *testing.T) {
	t.Run("invalid folder returns to repository selection", func(t *testing.T) {
		server, mux := setupTestServer(t)
		activeRepo := initTestGitRepo(t, true)
		server.antigravity.WorktreePath = activeRepo
		conversationBefore := server.antigravity.ConversationID
		invalidFolder := t.TempDir()
		payload, _ := json.Marshal(map[string]any{"path": invalidFolder, "autoInit": false})
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/workspace/open", bytes.NewReader(payload)))
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("invalid folder returned %d: %s", rec.Code, rec.Body.String())
		}
		if server.antigravity.WorktreePath != activeRepo || server.antigravity.ConversationID != conversationBefore {
			t.Fatal("invalid folder changed the active workspace or session state")
		}
	})

	t.Run("invalid repository", func(t *testing.T) {
		server, mux := setupTestServer(t)
		nonRepo := t.TempDir()
		server.antigravity.WorktreePath = nonRepo
		conversationBefore := server.antigravity.ConversationID
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/workspace/switch-branch", bytes.NewBufferString(`{"branch":"main"}`)))
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("invalid repository returned %d: %s", rec.Code, rec.Body.String())
		}
		if server.antigravity.ConversationID != conversationBefore {
			t.Fatal("invalid repository changed session state")
		}
	})

	t.Run("invalid branch", func(t *testing.T) {
		server, mux := setupTestServer(t)
		repo := initTestGitRepo(t, true)
		server.antigravity.WorktreePath = repo
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/workspace/switch-branch", bytes.NewBufferString(`{"branch":"missing"}`)))
		if rec.Code != http.StatusBadRequest || workspaceBranch(repo) != "main" {
			t.Fatalf("invalid branch response=%d %s branch=%q", rec.Code, rec.Body.String(), workspaceBranch(repo))
		}
	})
}

func TestWorkspaceSwitchBranchPreservesConflictingDirtyChanges(t *testing.T) {
	server, mux := setupTestServer(t)
	repo := initTestGitRepo(t, true)
	if err := os.WriteFile(filepath.Join(repo, "README.md"), []byte("target branch content\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, repo, "add", "README.md")
	runGitTestCmd(t, repo, "commit", "-m", "feat: target version")
	runGitTestCmd(t, repo, "switch", "-c", "develop")
	runGitTestCmd(t, repo, "switch", "main")
	if err := os.WriteFile(filepath.Join(repo, "README.md"), []byte("uncommitted user work\n"), 0644); err != nil {
		t.Fatal(err)
	}
	server.antigravity.WorktreePath = repo

	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/workspace/switch-branch", bytes.NewBufferString(`{"branch":"develop"}`)))
	if rec.Code != http.StatusConflict {
		t.Fatalf("conflicting dirty switch returned %d: %s", rec.Code, rec.Body.String())
	}
	contents, err := os.ReadFile(filepath.Join(repo, "README.md"))
	if err != nil {
		t.Fatal(err)
	}
	if string(contents) != "uncommitted user work\n" || workspaceBranch(repo) != "main" {
		t.Fatalf("failed switch changed user state: contents=%q branch=%q", contents, workspaceBranch(repo))
	}
}

package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func initRepoWithBareOrigin(t *testing.T) (workDir, bareDir string) {
	t.Helper()
	bareDir = filepath.Join(t.TempDir(), "origin.git")
	if out, err := exec.Command("git", "init", "--bare", bareDir).CombinedOutput(); err != nil {
		t.Fatalf("git init --bare failed: %v\n%s", err, string(out))
	}

	workDir = initTestGitRepo(t, true)
	runGitTestCmd(t, workDir, "remote", "add", "origin", bareDir)
	runGitTestCmd(t, workDir, "push", "-u", "origin", "main")
	return workDir, bareDir
}

func TestGitHubRemoteAutoDetection(t *testing.T) {
	t.Run("HTTPS remote URL parsing", func(t *testing.T) {
		rawURL := "https://github.com/olaanii/Otto"
		owner, repo, branch, err := ParseGitRemote(rawURL)
		if err != nil {
			t.Fatalf("ParseGitRemote(%q) returned unexpected error: %v", rawURL, err)
		}
		if owner != "olaanii" {
			t.Errorf("expected owner 'olaanii', got %q", owner)
		}
		if repo != "Otto" {
			t.Errorf("expected repo 'Otto', got %q", repo)
		}
		if branch != "main" {
			t.Errorf("expected default branch 'main', got %q", branch)
		}

		info, err := DetectGitRemote(rawURL)
		if err != nil {
			t.Fatalf("DetectGitRemote(%q) returned unexpected error: %v", rawURL, err)
		}
		if info.Owner != "olaanii" || info.Repo != "Otto" || info.DefaultBranch != "main" {
			t.Errorf("DetectGitRemote(%q) struct mismatch: %+v", rawURL, info)
		}
	})

	t.Run("HTTPS remote URL with .git suffix", func(t *testing.T) {
		rawURL := "https://github.com/olaanii/Otto.git"
		owner, repo, branch, err := ParseGitHubRemote(rawURL)
		if err != nil {
			t.Fatalf("ParseGitHubRemote(%q) returned unexpected error: %v", rawURL, err)
		}
		if owner != "olaanii" || repo != "Otto" || branch != "main" {
			t.Errorf("expected (olaanii, Otto, main), got (%s, %s, %s)", owner, repo, branch)
		}
	})

	t.Run("SSH remote URL parsing", func(t *testing.T) {
		rawURL := "git@github.com:olaanii/Otto.git"
		owner, repo, branch, err := ParseGitRemote(rawURL)
		if err != nil {
			t.Fatalf("ParseGitRemote(%q) returned unexpected error: %v", rawURL, err)
		}
		if owner != "olaanii" || repo != "Otto" || branch != "main" {
			t.Errorf("expected (olaanii, Otto, main), got (%s, %s, %s)", owner, repo, branch)
		}
	})

	t.Run("Auto-detection from repository git context", func(t *testing.T) {
		info, err := DetectGitRemote("")
		if err != nil {
			t.Fatalf("DetectGitRemote(\"\") auto-detection failed: %v", err)
		}
		if info.Owner != "olaanii" {
			t.Errorf("expected auto-detected owner 'olaanii', got %q", info.Owner)
		}
		if info.Repo != "Otto" {
			t.Errorf("expected auto-detected repo 'Otto', got %q", info.Repo)
		}
		if info.DefaultBranch != "main" {
			t.Errorf("expected auto-detected default branch 'main', got %q", info.DefaultBranch)
		}
	})
}

func TestGitHubVerifyEndpoint(t *testing.T) {
	tempStateFile := filepath.Join(t.TempDir(), "test-atomik-state.json")
	server := NewDaemonServerWithPath(tempStateFile)
	router := server.SetupRouter()

	t.Run("POST /api/github/verify with explicit remote URL", func(t *testing.T) {
		reqBody := []byte(`{"remoteUrl":"https://github.com/olaanii/Otto"}`)
		req := httptest.NewRequest(http.MethodPost, "/api/github/verify", bytes.NewReader(reqBody))
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()

		router.ServeHTTP(rec, req)

		if rec.Code != http.StatusOK {
			t.Fatalf("expected status 200, got %d: %s", rec.Code, rec.Body.String())
		}

		var resp map[string]any
		if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
			t.Fatalf("failed to decode JSON response: %v", err)
		}

		if resp["ok"] != true || resp["connected"] != true || resp["owner"] != "olaanii" || resp["repo"] != "Otto" || resp["defaultBranch"] != "main" {
			t.Errorf("unexpected verify response: %+v", resp)
		}

		server.mu.RLock()
		defer server.mu.RUnlock()
		if !server.state.GitHubConfig.Connected || server.state.GitHubConfig.Owner != "olaanii" || server.state.GitHubConfig.Repo != "Otto" {
			t.Errorf("unexpected GitHubConfig in state: %+v", server.state.GitHubConfig)
		}
	})

	t.Run("POST /api/github/verify with empty payload", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodPost, "/api/github/verify", bytes.NewReader([]byte(`{}`)))
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()

		router.ServeHTTP(rec, req)

		if rec.Code != http.StatusOK {
			t.Fatalf("expected status 200, got %d: %s", rec.Code, rec.Body.String())
		}

		var resp map[string]any
		if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
			t.Fatalf("failed to decode JSON response: %v", err)
		}
		if resp["connected"] != true || resp["owner"] != "olaanii" || resp["repo"] != "Otto" {
			t.Errorf("unexpected verify empty payload response: %+v", resp)
		}
	})

	t.Run("GET /api/github/verify method not allowed", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/api/github/verify", nil)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		if rec.Code != http.StatusMethodNotAllowed {
			t.Errorf("expected status 405 Method Not Allowed, got %d", rec.Code)
		}
	})
}

func TestPushStackRealGitAndGitHubSync(t *testing.T) {
	t.Run("Local bare-remote push succeeds without faking PR numbers", func(t *testing.T) {
		workDir, bareDir := initRepoWithBareOrigin(t)
		server, router := setupTestServer(t)

		if err := os.MkdirAll(filepath.Join(workDir, "internal", "auth"), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(workDir, "internal", "auth", "jwt.go"), []byte("package auth\nfunc Verify() bool { return true }\n"), 0644); err != nil {
			t.Fatal(err)
		}

		server.mu.Lock()
		server.antigravity.WorktreePath = workDir
		server.mu.Unlock()

		// Analyze uncommitted changes first
		recAn := httptest.NewRecorder()
		router.ServeHTTP(recAn, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
		if recAn.Code != http.StatusOK {
			t.Fatalf("analyze failed: %d %s", recAn.Code, recAn.Body.String())
		}

		// Dry-run push validates remote without pushing branches
		recDry := httptest.NewRecorder()
		router.ServeHTTP(recDry, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader([]byte(`{"dry_run":true}`))))
		if recDry.Code != http.StatusOK {
			t.Fatalf("dry-run push-stack failed: %d %s", recDry.Code, recDry.Body.String())
		}

		// Real local-only push to bare origin
		recPush := httptest.NewRecorder()
		router.ServeHTTP(recPush, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", nil))
		if recPush.Code != http.StatusOK {
			t.Fatalf("expected 200 OK on local bare push, got %d: %s", recPush.Code, recPush.Body.String())
		}

		var resp map[string]any
		_ = json.Unmarshal(recPush.Body.Bytes(), &resp)
		if resp["ok"] != true || int(resp["pushedCount"].(float64)) != 1 {
			t.Fatalf("unexpected push response: %v", resp)
		}
		if int(resp["latestPrNumber"].(float64)) != 0 {
			t.Fatalf("expected latestPrNumber 0 when GitHub isn't connected (no fake PR numbers), got %v", resp["latestPrNumber"])
		}

		server.mu.RLock()
		if len(server.state.PushedStack) != 1 || server.state.PushedStack[0].Status != "pushed" || server.state.PushedStack[0].Sha == "" {
			t.Fatalf("unexpected pushed stack state: %+v", server.state.PushedStack)
		}
		pushedBranch := server.state.PushedStack[0].BranchName
		server.mu.RUnlock()

		// Verify branch actually exists in bare origin!
		remoteRef := runGitTestCmd(t, bareDir, "show-ref", "--heads", pushedBranch)
		if !strings.Contains(remoteRef, pushedBranch) {
			t.Fatalf("expected branch %q in bare remote, got %q", pushedBranch, remoteRef)
		}
	})

	t.Run("Connected GitHub SyncClient creates stacked PRs and updates PrNumber/PrURL/Sha", func(t *testing.T) {
		workDir, _ := initRepoWithBareOrigin(t)
		nextPR := 200
		ghMock := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Path == "/user" && r.Method == http.MethodGet {
				_ = json.NewEncoder(w).Encode(map[string]any{"login": "olaanii", "name": "Olani", "id": 1})
				return
			}
			if r.URL.Path == "/repos/olaanii/Otto/pulls" && r.Method == http.MethodPost {
				var body map[string]any
				_ = json.NewDecoder(r.Body).Decode(&body)
				nextPR++
				w.WriteHeader(http.StatusCreated)
				_ = json.NewEncoder(w).Encode(map[string]any{
					"id":       int64(nextPR),
					"number":   nextPR,
					"title":    body["title"],
					"state":    "open",
					"html_url": "https://github.com/olaanii/Otto/pull/201",
					"head":     map[string]string{"ref": body["head"].(string)},
					"base":     map[string]string{"ref": body["base"].(string)},
				})
				return
			}
			http.NotFound(w, r)
		}))
		defer ghMock.Close()
		t.Setenv("GITHUB_API_URL", ghMock.URL)

		server, router := setupTestServer(t)
		server.mu.Lock()
		server.antigravity.WorktreePath = workDir
		server.state.GitHubConfig.Owner = "olaanii"
		server.state.GitHubConfig.Repo = "Otto"
		server.mu.Unlock()

		// Connect GitHub PAT
		recConn := httptest.NewRecorder()
		router.ServeHTTP(recConn, httptest.NewRequest(http.MethodPost, "/api/github/connect", bytes.NewReader([]byte(`{"token":"ghp_real_test_token_123"}`))))
		if recConn.Code != http.StatusOK {
			t.Fatalf("github connect failed: %d %s", recConn.Code, recConn.Body.String())
		}

		// Create uncommitted doc + code files
		if err := os.MkdirAll(filepath.Join(workDir, "docs", "plans"), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(workDir, "docs", "plans", "stack.md"), []byte("# Stack Plan\n"), 0644); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(workDir, "service.go"), []byte("package main\nfunc Run() {}\n"), 0644); err != nil {
			t.Fatal(err)
		}

		recAn := httptest.NewRecorder()
		router.ServeHTTP(recAn, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
		if recAn.Code != http.StatusOK {
			t.Fatalf("analyze failed: %d", recAn.Code)
		}

		recPush := httptest.NewRecorder()
		router.ServeHTTP(recPush, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", nil))
		if recPush.Code != http.StatusOK {
			t.Fatalf("push-stack with GitHub failed: %d: %s", recPush.Code, recPush.Body.String())
		}

		var resp map[string]any
		_ = json.Unmarshal(recPush.Body.Bytes(), &resp)
		if int(resp["pushedCount"].(float64)) != 2 || int(resp["latestPrNumber"].(float64)) != 202 {
			t.Fatalf("expected 2 stacked PRs ending at #202, got %v", resp)
		}
		server.mu.RLock()
		for _, u := range server.state.PushedStack {
			if u.Status != "pr_open" || u.PrNumber <= 200 || u.PrURL == "" || u.Sha == "" {
				t.Errorf("expected real PR metadata + SHA on pushed unit, got %+v", u)
			}
		}
		server.mu.RUnlock()
	})

	t.Run("GitHub API PR creation failure fails loudly with 502", func(t *testing.T) {
		workDir, _ := initRepoWithBareOrigin(t)
		ghFail := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Path == "/user" {
				_ = json.NewEncoder(w).Encode(map[string]any{"login": "olaanii"})
				return
			}
			w.WriteHeader(http.StatusUnprocessableEntity)
			_, _ = w.Write([]byte(`{"message":"Validation Failed"}`))
		}))
		defer ghFail.Close()
		t.Setenv("GITHUB_API_URL", ghFail.URL)

		server, router := setupTestServer(t)
		server.mu.Lock()
		server.antigravity.WorktreePath = workDir
		server.state.GitHubConfig.Owner = "olaanii"
		server.state.GitHubConfig.Repo = "Otto"
		server.state.GitHubConfig.Connected = true
		_ = server.setGitHubTokenLocked("ghp_fail_test")
		server.mu.Unlock()

		if err := os.WriteFile(filepath.Join(workDir, "fail.go"), []byte("package main\n"), 0644); err != nil {
			t.Fatal(err)
		}
		router.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))

		recPush := httptest.NewRecorder()
		router.ServeHTTP(recPush, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", nil))
		if recPush.Code != http.StatusBadGateway {
			t.Fatalf("expected 502 Bad Gateway when GitHub PR API fails, got %d: %s", recPush.Code, recPush.Body.String())
		}
		var resp map[string]any
		_ = json.Unmarshal(recPush.Body.Bytes(), &resp)
		if resp["ok"] != false {
			t.Errorf("expected ok=false on GitHub API failure, got %v", resp)
		}
	})

	t.Run("Idempotent push with empty staged stack", func(t *testing.T) {
		_, router := setupTestServer(t)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", nil))
		if rec.Code != http.StatusOK {
			t.Fatalf("expected status 200, got %d: %s", rec.Code, rec.Body.String())
		}
		var resp map[string]any
		_ = json.Unmarshal(rec.Body.Bytes(), &resp)
		if resp["ok"] != true || int(resp["pushedCount"].(float64)) != 0 {
			t.Errorf("expected ok=true and pushedCount=0, got %v", resp)
		}
	})
}

func TestGitHubSyncNowRealPRStatus(t *testing.T) {
	ghMock := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/repos/olaanii/Otto/pulls/101":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"number":   101,
				"state":    "closed",
				"merged":   true,
				"draft":    false,
				"html_url": "https://github.com/olaanii/Otto/pull/101",
			})
		case "/repos/olaanii/Otto/pulls/102":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"number":   102,
				"state":    "open",
				"merged":   false,
				"draft":    true,
				"html_url": "https://github.com/olaanii/Otto/pull/102",
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer ghMock.Close()
	t.Setenv("GITHUB_API_URL", ghMock.URL)

	server, router := setupTestServer(t)

	// Disconnected sync-now fails loudly with 400
	recDisconn := httptest.NewRecorder()
	router.ServeHTTP(recDisconn, httptest.NewRequest(http.MethodPost, "/api/github/sync-now", nil))
	if recDisconn.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 when syncing disconnected GitHub, got %d", recDisconn.Code)
	}

	server.mu.Lock()
	server.state.GitHubConfig = GitHubConfig{
		Owner:     "olaanii",
		Repo:      "Otto",
		Connected: true,
		HasToken:  true,
	}
	_ = server.setGitHubTokenLocked("ghp_sync_secret_token")
	server.state.PushedStack = []AtomicCommitUnit{
		{ID: "p1", PrNumber: 101, Status: "pr_open"},
		{ID: "p2", PrNumber: 102, Status: "pr_open"},
	}
	server.mu.Unlock()

	recSync := httptest.NewRecorder()
	router.ServeHTTP(recSync, httptest.NewRequest(http.MethodPost, "/api/github/sync-now", nil))
	if recSync.Code != http.StatusOK {
		t.Fatalf("expected 200 OK from /api/github/sync-now, got %d: %s", recSync.Code, recSync.Body.String())
	}
	if strings.Contains(recSync.Body.String(), "ghp_sync_secret_token") {
		t.Fatal("Security breach: raw GitHub token leaked in /api/github/sync-now response")
	}

	var resp map[string]any
	_ = json.Unmarshal(recSync.Body.Bytes(), &resp)
	if resp["ok"] != true {
		t.Fatalf("expected ok=true, got %v", resp)
	}
	if syncedAt, _ := resp["syncedAt"].(string); syncedAt == "" || syncedAt == "Just now" {
		t.Errorf("expected RFC3339 syncedAt timestamp, got %q", syncedAt)
	}

	server.mu.RLock()
	defer server.mu.RUnlock()
	if server.state.PushedStack[0].Status != "merged" {
		t.Errorf("expected PR #101 status 'merged', got %q", server.state.PushedStack[0].Status)
	}
	if server.state.PushedStack[1].Status != "draft" {
		t.Errorf("expected PR #102 status 'draft', got %q", server.state.PushedStack[1].Status)
	}
}

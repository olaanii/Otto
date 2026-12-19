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

func createStackCommit(t *testing.T, workDir, branch, parent, file, content, message string) string {
	t.Helper()
	runGitTestCmd(t, workDir, "checkout", "-b", branch, parent)
	path := filepath.Join(workDir, filepath.FromSlash(file))
	if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, workDir, "add", file)
	runGitTestCmd(t, workDir, "commit", "-m", message)
	return runGitTestCmd(t, workDir, "rev-parse", "HEAD")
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

func TestPushStackForceWithLeaseRequiresReviewedRemoteSHA(t *testing.T) {
	workDir, bareDir := initRepoWithBareOrigin(t)
	branch := "otto/lease-review"
	localSHA := createStackCommit(t, workDir, branch, "main", "local.go", "package local\n", "feat: local version")
	runGitTestCmd(t, workDir, "checkout", "main")

	// Add an independent remote commit on the same branch so the local and
	// remote tips have diverged and a force lease is actually required.
	remoteClone := filepath.Join(t.TempDir(), "remote-clone")
	if out, err := exec.Command("git", "clone", bareDir, remoteClone).CombinedOutput(); err != nil {
		t.Fatalf("clone bare remote failed: %v\n%s", err, string(out))
	}
	runGitTestCmd(t, remoteClone, "config", "user.name", "Remote Fixture")
	runGitTestCmd(t, remoteClone, "config", "user.email", "remote@example.test")
	runGitTestCmd(t, remoteClone, "checkout", "-b", branch, "origin/main")
	if err := os.WriteFile(filepath.Join(remoteClone, "remote.go"), []byte("package remote\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, remoteClone, "add", "remote.go")
	runGitTestCmd(t, remoteClone, "commit", "-m", "feat: remote version")
	runGitTestCmd(t, remoteClone, "push", "-u", "origin", branch)
	remoteSHA := runGitTestCmd(t, remoteClone, "rev-parse", "HEAD")

	server, router := setupTestServer(t)
	server.mu.Lock()
	server.antigravity.WorktreePath = workDir
	server.state.StagedAtomicStack = []AtomicCommitUnit{{
		ID: "lease-review", Sha: localSHA[:7], Type: "feat", Title: "local version",
		ConventionalHeader: "feat: local version", BranchName: branch, ParentBranch: "main",
	}}
	server.mu.Unlock()

	request := func(expected string) *httptest.ResponseRecorder {
		t.Helper()
		body, _ := json.Marshal(map[string]any{
			"commit_ids":           []string{"lease-review"},
			"expected_commits":     map[string]any{"lease-review": map[string]string{"branch": branch, "sha": localSHA}},
			"force_with_lease":     true,
			"expected_remote_shas": map[string]string{branch: expected},
		})
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader(body)))
		return rec
	}

	stale := request(strings.Repeat("0", 40))
	if stale.Code != http.StatusConflict {
		t.Fatalf("stale reviewed SHA should be rejected, got %d: %s", stale.Code, stale.Body.String())
	}
	if got := runGitTestCmd(t, workDir, "branch", "--show-current"); got != "main" {
		t.Fatalf("stale lease changed the checked-out branch to %q", got)
	}

	accepted := request(remoteSHA)
	if accepted.Code != http.StatusOK {
		t.Fatalf("reviewed lease push failed: %d: %s", accepted.Code, accepted.Body.String())
	}
	if got := runGitTestCmd(t, bareDir, "rev-parse", "refs/heads/"+branch); got != localSHA {
		t.Fatalf("force-with-lease did not publish the reviewed local tip: got %s want %s", got, localSHA)
	}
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
	t.Run("stale reviewed branch cannot publish a different commit", func(t *testing.T) {
		workDir, bareDir := initRepoWithBareOrigin(t)
		branch := "otto/stale-review"
		reviewed := createStackCommit(t, workDir, branch, "main", "reviewed.go", "package reviewed\n", "feat: reviewed")
		runGitTestCmd(t, workDir, "checkout", "main")
		server, router := setupTestServer(t)
		server.mu.Lock()
		server.antigravity.WorktreePath = workDir
		server.state.StagedAtomicStack = []AtomicCommitUnit{{ID: "stale", Sha: reviewed[:7], BranchName: branch, ParentBranch: "main"}}
		server.mu.Unlock()
		preview := httptest.NewRecorder()
		router.ServeHTTP(preview, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader([]byte(`{"dry_run":true}`))))
		var plan struct {
			Planned []map[string]any `json:"planned"`
		}
		if preview.Code != http.StatusOK || json.Unmarshal(preview.Body.Bytes(), &plan) != nil || len(plan.Planned) != 1 {
			t.Fatalf("publish preview failed: %d %s", preview.Code, preview.Body.String())
		}
		if plan.Planned[0]["blockedReason"] != nil || plan.Planned[0]["sha"] != reviewed || plan.Planned[0]["remoteStatus"] != "not_pushed" || plan.Planned[0]["remoteSha"] != "" {
			t.Fatalf("preview did not return the reviewed local commit: %+v", plan.Planned[0])
		}
		missingReview := httptest.NewRecorder()
		router.ServeHTTP(missingReview, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader([]byte(`{"commit_ids":["stale"]}`))))
		if missingReview.Code != http.StatusConflict || !strings.Contains(missingReview.Body.String(), "exact branch and commit SHA") {
			t.Fatalf("publish without reviewed commit identity should fail: %d %s", missingReview.Code, missingReview.Body.String())
		}
		wrongReviewBody, _ := json.Marshal(map[string]any{
			"commit_ids":       []string{"stale"},
			"expected_commits": map[string]any{"stale": map[string]string{"branch": branch, "sha": strings.Repeat("0", 40)}},
		})
		wrongReview := httptest.NewRecorder()
		router.ServeHTTP(wrongReview, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader(wrongReviewBody)))
		if wrongReview.Code != http.StatusConflict || !strings.Contains(wrongReview.Body.String(), "changed after confirmation") {
			t.Fatalf("publish with a changed reviewed SHA should fail: %d %s", wrongReview.Code, wrongReview.Body.String())
		}
		runGitTestCmd(t, workDir, "checkout", branch)
		if err := os.WriteFile(filepath.Join(workDir, "later.go"), []byte("package later\n"), 0644); err != nil {
			t.Fatal(err)
		}
		runGitTestCmd(t, workDir, "add", "later.go")
		runGitTestCmd(t, workDir, "commit", "-m", "feat: later change")
		runGitTestCmd(t, workDir, "checkout", "main")
		result := httptest.NewRecorder()
		body, _ := json.Marshal(map[string]any{
			"commit_ids":       []string{"stale"},
			"expected_commits": map[string]any{"stale": map[string]string{"branch": branch, "sha": reviewed}},
		})
		router.ServeHTTP(result, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader(body)))
		if result.Code != http.StatusConflict || !strings.Contains(result.Body.String(), "no longer points to the reviewed commit") {
			t.Fatalf("stale publish should fail: %d %s", result.Code, result.Body.String())
		}
		if got := runGitTestCmd(t, workDir, "branch", "--show-current"); got != "main" {
			t.Fatalf("checkout changed: %s", got)
		}
		if out, err := exec.Command("git", "-C", bareDir, "show-ref", "--verify", "refs/heads/"+branch).CombinedOutput(); err == nil {
			t.Fatalf("unexpected remote branch: %s", out)
		}
	})
	t.Run("Uncommitted stack publish is rejected before any branch mutation", func(t *testing.T) {
		workDir, _ := initRepoWithBareOrigin(t)
		server, router := setupTestServer(t)
		if err := os.WriteFile(filepath.Join(workDir, "pending.go"), []byte("package main\nfunc Pending() {}\n"), 0644); err != nil {
			t.Fatal(err)
		}
		server.mu.Lock()
		server.antigravity.WorktreePath = workDir
		server.mu.Unlock()
		analyze := httptest.NewRecorder()
		router.ServeHTTP(analyze, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
		if analyze.Code != http.StatusOK {
			t.Fatalf("analyze failed: %d %s", analyze.Code, analyze.Body.String())
		}
		beforeBranch := runGitTestCmd(t, workDir, "branch", "--show-current")
		beforeStatus := runGitTestCmd(t, workDir, "status", "--porcelain")
		beforeIndex := runGitTestCmd(t, workDir, "diff", "--cached", "--binary")
		preview := httptest.NewRecorder()
		router.ServeHTTP(preview, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader([]byte(`{"dry_run":true}`))))
		var plan struct {
			Planned []map[string]any `json:"planned"`
		}
		if preview.Code != http.StatusOK || json.Unmarshal(preview.Body.Bytes(), &plan) != nil || len(plan.Planned) == 0 || plan.Planned[0]["blockedReason"] == nil {
			t.Fatalf("dry run must identify uncommitted proposals: %d %s", preview.Code, preview.Body.String())
		}
		unitID := plan.Planned[0]["id"].(string)
		branch := plan.Planned[0]["branch"].(string)
		publishBody, _ := json.Marshal(map[string]any{
			"commit_ids": []string{unitID},
			"expected_commits": map[string]any{
				unitID: map[string]string{"branch": branch, "sha": ""},
			},
		})
		response := httptest.NewRecorder()
		router.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader(publishBody)))
		if response.Code != http.StatusConflict || !strings.Contains(response.Body.String(), "No branch, index, or working-tree changes were made") {
			t.Fatalf("expected a safe stack publish rejection, got %d: %s", response.Code, response.Body.String())
		}
		if got := runGitTestCmd(t, workDir, "branch", "--show-current"); got != beforeBranch {
			t.Fatalf("branch changed after rejected publish: %q", got)
		}
		if got := runGitTestCmd(t, workDir, "status", "--porcelain"); got != beforeStatus {
			t.Fatalf("working tree changed after rejected publish: %q", got)
		}
		if got := runGitTestCmd(t, workDir, "diff", "--cached", "--binary"); got != beforeIndex {
			t.Fatalf("index changed after rejected publish: %q", got)
		}
	})
	t.Run("uncommitted dry-run proposal skips remote branch lookup", func(t *testing.T) {
		workDir, _ := initRepoWithBareOrigin(t)
		server, router := setupTestServer(t)
		if err := os.WriteFile(filepath.Join(workDir, "pending.go"), []byte("package main\n"), 0644); err != nil {
			t.Fatal(err)
		}
		server.mu.Lock()
		server.antigravity.WorktreePath = workDir
		server.mu.Unlock()
		analyze := httptest.NewRecorder()
		router.ServeHTTP(analyze, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
		if analyze.Code != http.StatusOK {
			t.Fatalf("analyze failed: %d %s", analyze.Code, analyze.Body.String())
		}
		// Replace the remote URL with a nonexistent local path after analysis;
		// an uncommitted proposal should be blocked without contacting it.
		badRemote := filepath.Join(t.TempDir(), "missing.git")
		runGitTestCmd(t, workDir, "remote", "set-url", "origin", badRemote)
		preview := httptest.NewRecorder()
		router.ServeHTTP(preview, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader([]byte(`{"dry_run":true}`))))
		var plan struct {
			Planned []map[string]any `json:"planned"`
		}
		if preview.Code != http.StatusOK || json.Unmarshal(preview.Body.Bytes(), &plan) != nil || len(plan.Planned) == 0 {
			t.Fatalf("dry-run failed: %d %s", preview.Code, preview.Body.String())
		}
		row := plan.Planned[0]
		if row["blockedReason"] == nil || row["remoteCheckError"] != nil || row["remoteStatus"] != nil || row["remoteSha"] != nil {
			t.Fatalf("uncommitted proposal performed remote lookup: %+v", row)
		}
		// Valid reviewed commits still get current remote status in previews.
	})

	t.Run("Local bare-remote push succeeds without faking PR numbers", func(t *testing.T) {
		workDir, bareDir := initRepoWithBareOrigin(t)
		server, router := setupTestServer(t)
		sha := createStackCommit(t, workDir, "otto/auth-01", "main", "internal/auth/jwt.go", "package auth\nfunc Verify() bool { return true }\n", "feat(auth): add verifier")
		runGitTestCmd(t, workDir, "checkout", "main")
		// This untracked path would be overwritten by checking out the reviewed
		// branch. Publishing must leave it and the existing index untouched.
		if err := os.MkdirAll(filepath.Join(workDir, "internal", "auth"), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(workDir, "internal", "auth", "jwt.go"), []byte("unsaved local work\n"), 0644); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(workDir, "staged.txt"), []byte("staged work\n"), 0644); err != nil {
			t.Fatal(err)
		}
		runGitTestCmd(t, workDir, "add", "staged.txt")
		beforeStatus := runGitTestCmd(t, workDir, "status", "--porcelain")
		beforeIndex := runGitTestCmd(t, workDir, "diff", "--cached", "--binary")

		server.mu.Lock()
		server.antigravity.WorktreePath = workDir
		server.state.StagedAtomicStack = []AtomicCommitUnit{{
			ID: "auth-01", Sha: sha[:7], Type: "feat", Title: "add verifier",
			ConventionalHeader: "feat(auth): add verifier", FullMessage: "feat(auth): add verifier",
			Files: []string{"internal/auth/jwt.go"}, BranchName: "otto/auth-01", ParentBranch: "main",
		}}
		server.mu.Unlock()

		// Dry-run push validates remote without pushing branches
		recDry := httptest.NewRecorder()
		router.ServeHTTP(recDry, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader([]byte(`{"dry_run":true}`))))
		if recDry.Code != http.StatusOK {
			t.Fatalf("dry-run push-stack failed: %d %s", recDry.Code, recDry.Body.String())
		}

		// Real local-only push to bare origin
		recPush := httptest.NewRecorder()
		body, _ := json.Marshal(map[string]any{
			"commit_ids":       []string{"auth-01"},
			"expected_commits": map[string]any{"auth-01": map[string]string{"branch": "otto/auth-01", "sha": sha}},
		})
		router.ServeHTTP(recPush, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader(body)))
		if recPush.Code != http.StatusOK {
			t.Fatalf("expected 200 OK on local bare push, got %d: %s", recPush.Code, recPush.Body.String())
		}
		if got := runGitTestCmd(t, workDir, "branch", "--show-current"); got != "main" {
			t.Fatalf("publishing changed the active checkout: %q", got)
		}
		if got := runGitTestCmd(t, workDir, "status", "--porcelain"); got != beforeStatus {
			t.Fatalf("publishing changed working tree status: %q", got)
		}
		if got := runGitTestCmd(t, workDir, "diff", "--cached", "--binary"); got != beforeIndex {
			t.Fatal("publishing changed the Git index")
		}
		if got, err := os.ReadFile(filepath.Join(workDir, "internal", "auth", "jwt.go")); err != nil || string(got) != "unsaved local work\n" {
			t.Fatalf("publishing changed local work: %q (%v)", got, err)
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

		firstSHA := createStackCommit(t, workDir, "otto/stack-01", "main", "docs/plans/stack.md", "# Stack Plan\n", "docs(stack): add plan")
		secondSHA := createStackCommit(t, workDir, "otto/stack-02", "otto/stack-01", "service.go", "package main\nfunc Run() {}\n", "feat(service): add run")
		runGitTestCmd(t, workDir, "checkout", "main")
		server.mu.Lock()
		server.state.StagedAtomicStack = []AtomicCommitUnit{
			{ID: "stack-01", Sha: firstSHA[:7], Type: "docs", Title: "add plan", ConventionalHeader: "docs(stack): add plan", FullMessage: "docs(stack): add plan", Files: []string{"docs/plans/stack.md"}, BranchName: "otto/stack-01", ParentBranch: "main"},
			{ID: "stack-02", Sha: secondSHA[:7], Type: "feat", Title: "add run", ConventionalHeader: "feat(service): add run", FullMessage: "feat(service): add run", Files: []string{"service.go"}, BranchName: "otto/stack-02", ParentBranch: "otto/stack-01"},
		}
		server.mu.Unlock()

		recPush := httptest.NewRecorder()
		body, _ := json.Marshal(map[string]any{
			"commit_ids": []string{"stack-01", "stack-02"},
			"expected_commits": map[string]any{
				"stack-01": map[string]string{"branch": "otto/stack-01", "sha": firstSHA},
				"stack-02": map[string]string{"branch": "otto/stack-02", "sha": secondSHA},
			},
		})
		router.ServeHTTP(recPush, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader(body)))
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

	t.Run("GitHub API PR creation failure preserves partial push outcomes", func(t *testing.T) {
		workDir, bareDir := initRepoWithBareOrigin(t)
		postCount := 0
		ghFail := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Path == "/user" {
				_ = json.NewEncoder(w).Encode(map[string]any{"login": "olaanii"})
				return
			}
			if r.URL.Path == "/repos/olaanii/Otto/pulls" && r.Method == http.MethodGet {
				_ = json.NewEncoder(w).Encode([]any{})
				return
			}
			if r.URL.Path == "/repos/olaanii/Otto/pulls" && r.Method == http.MethodPost {
				postCount++
				if postCount == 1 {
					w.WriteHeader(http.StatusCreated)
					_ = json.NewEncoder(w).Encode(map[string]any{
						"id": 201, "number": 201, "state": "open", "html_url": "https://github.com/olaanii/Otto/pull/201",
						"head": map[string]string{"ref": "otto/fail-01"}, "base": map[string]string{"ref": "main"},
					})
					return
				}
				w.WriteHeader(http.StatusUnprocessableEntity)
				_, _ = w.Write([]byte(`{"message":"Validation Failed"}`))
				return
			}
			http.NotFound(w, r)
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
		firstSHA := createStackCommit(t, workDir, "otto/fail-01", "main", "first.go", "package first\n", "feat(first): add fixture")
		secondSHA := createStackCommit(t, workDir, "otto/fail-02", "otto/fail-01", "second.go", "package second\n", "feat(second): add fixture")
		runGitTestCmd(t, workDir, "checkout", "main")
		server.mu.Lock()
		server.state.StagedAtomicStack = []AtomicCommitUnit{
			{ID: "fail-01", Sha: firstSHA[:7], Type: "feat", Title: "first fixture", ConventionalHeader: "feat(first): add fixture", FullMessage: "feat(first): add fixture", Files: []string{"first.go"}, BranchName: "otto/fail-01", ParentBranch: "main"},
			{ID: "fail-02", Sha: secondSHA[:7], Type: "feat", Title: "second fixture", ConventionalHeader: "feat(second): add fixture", FullMessage: "feat(second): add fixture", Files: []string{"second.go"}, BranchName: "otto/fail-02", ParentBranch: "otto/fail-01"},
		}
		server.mu.Unlock()

		recPush := httptest.NewRecorder()
		body, _ := json.Marshal(map[string]any{
			"commit_ids": []string{"fail-01", "fail-02"},
			"expected_commits": map[string]any{
				"fail-01": map[string]string{"branch": "otto/fail-01", "sha": firstSHA},
				"fail-02": map[string]string{"branch": "otto/fail-02", "sha": secondSHA},
			},
		})
		router.ServeHTTP(recPush, httptest.NewRequest(http.MethodPost, "/api/git/push-stack", bytes.NewReader(body)))
		if recPush.Code != http.StatusBadGateway {
			t.Fatalf("expected 502 Bad Gateway when GitHub PR API fails, got %d: %s", recPush.Code, recPush.Body.String())
		}
		var resp map[string]any
		_ = json.Unmarshal(recPush.Body.Bytes(), &resp)
		if resp["ok"] != false {
			t.Errorf("expected ok=false on GitHub API failure, got %v", resp)
		}
		recovery, ok := resp["recovery"].(map[string]any)
		if !ok {
			t.Fatalf("partial recovery data missing: %v", resp)
		}
		pushed, _ := recovery["pushed"].([]any)
		pendingPR, _ := recovery["pendingPullRequest"].([]any)
		if len(pushed) != 2 || len(pendingPR) != 1 || pendingPR[0] != "otto/fail-02" {
			t.Fatalf("wrong partial push outcome: %v", recovery)
		}
		server.mu.RLock()
		if len(server.state.PushedStack) != 1 || server.state.PushedStack[0].ID != "fail-01" {
			t.Fatalf("successful first PR was not persisted: %+v", server.state.PushedStack)
		}
		if len(server.state.StagedAtomicStack) != 1 || server.state.StagedAtomicStack[0].ID != "fail-02" || server.state.StagedAtomicStack[0].Status != "push_pending_pr" {
			t.Fatalf("unresolved second PR was not retained for review: %+v", server.state.StagedAtomicStack)
		}
		server.mu.RUnlock()
		if got := runGitTestCmd(t, bareDir, "show-ref", "--heads", "otto/fail-01"); !strings.Contains(got, "otto/fail-01") {
			t.Fatalf("first remote branch missing after partial publish: %q", got)
		}
		if got := runGitTestCmd(t, bareDir, "show-ref", "--heads", "otto/fail-02"); !strings.Contains(got, "otto/fail-02") {
			t.Fatalf("second remote branch missing after PR failure: %q", got)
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

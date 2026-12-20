package main

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestIntegrationsWorkspaceEndpoints(t *testing.T) {
	_, mux := setupTestServer(t)

	// 1. POST /api/workspace/open with non-existent path
	req := httptest.NewRequest(http.MethodPost, "/api/workspace/open", bytes.NewReader([]byte(`{"path": "invalid_non_git_path_12345"}`)))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	var resp map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &resp)
	if resp["ok"] == true {
		t.Errorf("Expected ok: false for non-existent directory, got %v", resp)
	}

	// 2. POST /api/workspace/open with real non-git folder (auto-init) with Windows quotes
	tmpDir := t.TempDir()
	openPayload, _ := json.Marshal(map[string]any{"path": tmpDir, "autoInit": false})
	recOpen := httptest.NewRecorder()
	mux.ServeHTTP(recOpen, httptest.NewRequest(http.MethodPost, "/api/workspace/open", bytes.NewReader(openPayload)))
	if recOpen.Code != http.StatusBadRequest {
		t.Fatalf("opening a non-Git folder without initialization: got %d", recOpen.Code)
	}
	if _, err := os.Stat(filepath.Join(tmpDir, ".git")); !os.IsNotExist(err) {
		t.Fatalf("opening without initialization created .git or failed to inspect it: %v", err)
	}
	initPayload, _ := json.Marshal(map[string]any{
		"path":     "\"" + tmpDir + "\"",
		"autoInit": true,
	})
	reqInit := httptest.NewRequest(http.MethodPost, "/api/workspace/open", bytes.NewReader(initPayload))
	recInit := httptest.NewRecorder()
	mux.ServeHTTP(recInit, reqInit)
	var respInit map[string]any
	_ = json.Unmarshal(recInit.Body.Bytes(), &respInit)
	if respInit["ok"] != true || respInit["isNewRepo"] != true {
		t.Errorf("Expected ok: true and isNewRepo: true for auto-initialized directory, got %v", respInit)
	}

	// 3. GET /api/workspace/recent
	reqRecent := httptest.NewRequest(http.MethodGet, "/api/workspace/recent", nil)
	recRecent := httptest.NewRecorder()
	mux.ServeHTTP(recRecent, reqRecent)
	if recRecent.Code != http.StatusOK {
		t.Errorf("Expected 200 OK for /api/workspace/recent, got %d", recRecent.Code)
	}
	var recent map[string]any
	if err := json.Unmarshal(recRecent.Body.Bytes(), &recent); err != nil {
		t.Fatal(err)
	}
	if recent["currentBranch"] != respInit["activeBranch"] || recent["currentBranch"] == "" {
		t.Errorf("recent branch %v does not match opened branch %v", recent["currentBranch"], respInit["activeBranch"])
	}
}

func TestWorkspaceBranchReportsActualHead(t *testing.T) {
	path := t.TempDir()
	if branch := workspaceBranch(path); branch != "" {
		t.Fatalf("non-repository branch = %q, want unknown", branch)
	}
	if out, err := hiddenCmd("git", "-C", path, "init", "-b", "feature/real").CombinedOutput(); err != nil {
		t.Fatalf("git init: %v: %s", err, out)
	}
	if branch := workspaceBranch(path); branch != "feature/real" {
		t.Fatalf("unborn branch = %q, want feature/real", branch)
	}
	if branches := workspaceBranches(path); len(branches) != 1 || branches[0] != "feature/real" {
		t.Fatalf("unborn branches = %v, want feature/real", branches)
	}
	if out, err := hiddenCmd("git", "-C", path, "-c", "user.name=Otto Test", "-c", "user.email=otto@example.invalid", "commit", "--allow-empty", "-m", "initial").CombinedOutput(); err != nil {
		t.Fatalf("git commit: %v: %s", err, out)
	}
	if out, err := hiddenCmd("git", "-C", path, "branch", "feature/other").CombinedOutput(); err != nil {
		t.Fatalf("git branch: %v: %s", err, out)
	}
	if branches := workspaceBranches(path); len(branches) != 2 || branches[0] != "feature/other" || branches[1] != "feature/real" {
		t.Fatalf("local branches = %v, want feature/other and feature/real", branches)
	}
	if branch := workspaceBranch(path); branch != "feature/real" {
		t.Fatalf("listing branches changed checkout to %q", branch)
	}
	if out, err := hiddenCmd("git", "-C", path, "checkout", "--detach").CombinedOutput(); err != nil {
		t.Fatalf("git checkout --detach: %v: %s", err, out)
	}
	if branch := workspaceBranch(path); branch != "" {
		t.Fatalf("detached HEAD branch = %q, want unknown", branch)
	}
}

func TestIntegrationsGitHubEndpoints(t *testing.T) {
	_, mux := setupTestServer(t)

	// 1. POST /api/github/connect with empty token
	reqConnect := httptest.NewRequest(http.MethodPost, "/api/github/connect", bytes.NewReader([]byte(`{"token": ""}`)))
	recConnect := httptest.NewRecorder()
	mux.ServeHTTP(recConnect, reqConnect)
	if recConnect.Code != http.StatusBadRequest && recConnect.Code != http.StatusUnauthorized {
		t.Errorf("Expected 400 or 401 for empty token connect, got %d", recConnect.Code)
	}

	// 2. GET /api/github/user when disconnected
	reqUser := httptest.NewRequest(http.MethodGet, "/api/github/user", nil)
	recUser := httptest.NewRecorder()
	mux.ServeHTTP(recUser, reqUser)
	if recUser.Code != http.StatusUnauthorized {
		t.Errorf("Expected 401 when disconnected, got %d", recUser.Code)
	}

	// 3. POST /api/github/disconnect
	reqDisc := httptest.NewRequest(http.MethodPost, "/api/github/disconnect", nil)
	recDisc := httptest.NewRecorder()
	mux.ServeHTTP(recDisc, reqDisc)
	if recDisc.Code != http.StatusOK {
		t.Errorf("Expected 200 OK for disconnect, got %d", recDisc.Code)
	}
}

func TestIntegrationsLlmEndpoints(t *testing.T) {
	server, mux := setupTestServer(t)

	// 1. GET /api/llm/providers
	reqProviders := httptest.NewRequest(http.MethodGet, "/api/llm/providers", nil)
	recProviders := httptest.NewRecorder()
	mux.ServeHTTP(recProviders, reqProviders)
	if recProviders.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK for /api/llm/providers, got %d", recProviders.Code)
	}
	var provResp map[string]any
	_ = json.Unmarshal(recProviders.Body.Bytes(), &provResp)
	provList, ok := provResp["providers"].([]any)
	if !ok || len(provList) < 4 {
		t.Errorf("Expected at least 4 providers, got %v", provResp["providers"])
	}
	foundAntigravity := false
	for _, p := range provList {
		if pm, ok := p.(map[string]any); ok && pm["id"] == "antigravity" {
			foundAntigravity = true
			break
		}
	}
	if !foundAntigravity {
		t.Errorf("Expected antigravity provider in /api/llm/providers, got %v", provResp["providers"])
	}

	// 2. POST /api/llm/configure stores key in vault, NOT plaintext in state.json
	configBody := []byte(`{"providerId": "gemini", "apiKey": "test-key-12345"}`)
	reqConfig := httptest.NewRequest(http.MethodPost, "/api/llm/configure", bytes.NewReader(configBody))
	recConfig := httptest.NewRecorder()
	mux.ServeHTTP(recConfig, reqConfig)
	if recConfig.Code != http.StatusOK {
		t.Errorf("Expected 200 OK for /api/llm/configure, got %d", recConfig.Code)
	}
	stateRaw, err := os.ReadFile(server.stateFile)
	if err == nil && strings.Contains(string(stateRaw), "test-key-12345") {
		t.Fatalf("Configured LLM API key must not be persisted plaintext in %s", server.stateFile)
	}

	// 2b. POST /api/llm/test-connection (CLI mode)
	testConnBody := []byte(`{"mode": "cli", "providerId": "antigravity"}`)
	reqTestConn := httptest.NewRequest(http.MethodPost, "/api/llm/test-connection", bytes.NewReader(testConnBody))
	recTestConn := httptest.NewRecorder()
	mux.ServeHTTP(recTestConn, reqTestConn)
	if recTestConn.Code != http.StatusOK {
		t.Errorf("Expected 200 OK for /api/llm/test-connection, got %d", recTestConn.Code)
	}

	// 2c. Real /api/llm/test-connection probes against mock Ollama / OpenAI / Gemini / Anthropic servers
	ollamaSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/tags" {
			_ = json.NewEncoder(w).Encode(map[string]any{"models": []map[string]string{{"name": "qwen2.5-coder"}}})
			return
		}
		http.NotFound(w, r)
	}))
	defer ollamaSrv.Close()

	ollamaReq, _ := json.Marshal(map[string]any{"providerId": "ollama", "baseUrl": ollamaSrv.URL})
	recOllama := httptest.NewRecorder()
	mux.ServeHTTP(recOllama, httptest.NewRequest(http.MethodPost, "/api/llm/test-connection", bytes.NewReader(ollamaReq)))
	var ollamaResp map[string]any
	_ = json.Unmarshal(recOllama.Body.Bytes(), &ollamaResp)
	if ollamaResp["ok"] != true {
		t.Errorf("Expected Ollama /api/tags probe to succeed, got %v", ollamaResp)
	}

	// Unreachable Ollama must fail with ok=false (no fake true!)
	badOllamaReq := []byte(`{"providerId": "ollama", "baseUrl": "http://127.0.0.1:1"}`)
	recBadOllama := httptest.NewRecorder()
	mux.ServeHTTP(recBadOllama, httptest.NewRequest(http.MethodPost, "/api/llm/test-connection", bytes.NewReader(badOllamaReq)))
	var badOllamaResp map[string]any
	_ = json.Unmarshal(recBadOllama.Body.Bytes(), &badOllamaResp)
	if badOllamaResp["ok"] != false {
		t.Errorf("Expected unreachable Ollama probe to fail with ok=false, got %v", badOllamaResp)
	}

	// Real OpenAI-compatible mock server for test-connection, commit-message, refine-stack, and generate-stream
	refinementPrompt := ""
	openAISrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/models":
			if r.Header.Get("Authorization") != "Bearer sk-valid-test-9999" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"data": []map[string]string{{"id": "gpt-4o"}}})
		case "/chat/completions":
			if r.Header.Get("Authorization") != "Bearer sk-valid-test-9999" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			var reqBody struct {
				Messages []struct {
					Role    string `json:"role"`
					Content string `json:"content"`
				} `json:"messages"`
			}
			_ = json.NewDecoder(r.Body).Decode(&reqBody)
			content := "Atomic commit verified via OpenAI stream"
			if len(reqBody.Messages) > 0 && strings.Contains(reqBody.Messages[0].Content, "Principal Systems Architect") {
				if len(reqBody.Messages) > 1 {
					refinementPrompt = reqBody.Messages[1].Content
				}
				content = `[{"type":"feat","scope":"auth","summary":"add jwt verifier","files":["src/auth/jwt.ts"],"rationale":["Enforce token signature verification"]}]`
			} else if len(reqBody.Messages) > 0 && strings.Contains(reqBody.Messages[0].Content, "Conventional Commit") {
				content = `{"type":"feat","scope":"auth","summary":"harden jwt pkce verifier","bullets":["Validate SHA-256 verifier entropy","Couple unit tests"]}`
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id": "chatcmpl-1",
				"choices": []map[string]any{
					{
						"index":   0,
						"message": map[string]string{"role": "assistant", "content": content},
					},
				},
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer openAISrv.Close()

	// Invalid key fails test-connection
	badOpenAI, _ := json.Marshal(map[string]any{"providerId": "openai", "apiKey": "bad-key", "baseUrl": openAISrv.URL})
	recBadOAI := httptest.NewRecorder()
	mux.ServeHTTP(recBadOAI, httptest.NewRequest(http.MethodPost, "/api/llm/test-connection", bytes.NewReader(badOpenAI)))
	var badOAIResp map[string]any
	_ = json.Unmarshal(recBadOAI.Body.Bytes(), &badOAIResp)
	if badOAIResp["ok"] != false {
		t.Errorf("Expected invalid OpenAI key test-connection to fail, got %v", badOAIResp)
	}

	// Valid key passes test-connection
	goodOpenAI, _ := json.Marshal(map[string]any{"providerId": "openai", "apiKey": "sk-valid-test-9999", "baseUrl": openAISrv.URL})
	recGoodOAI := httptest.NewRecorder()
	mux.ServeHTTP(recGoodOAI, httptest.NewRequest(http.MethodPost, "/api/llm/test-connection", bytes.NewReader(goodOpenAI)))
	var goodOAIResp map[string]any
	_ = json.Unmarshal(recGoodOAI.Body.Bytes(), &goodOAIResp)
	if goodOAIResp["ok"] != true {
		t.Errorf("Expected valid OpenAI key test-connection to pass, got %v", goodOAIResp)
	}

	// Configure OpenAI with mock baseUrl, then clear invalid Gemini key to test deterministic fallback first
	server.mu.Lock()
	_ = server.setLlmKeyLocked("gemini", "")
	server.mu.Unlock()

	// 3. POST /llm/commit-message (offline/unconfigured AST fallback)
	hunksBody := []byte(`{"provider_id": "gemini", "hunks": [{"filePath": "src/auth/jwt.ts", "moduleScope": "auth", "intent": "feat", "summary": "enforce PKCE entropy", "additions": 20, "deletions": 2}]}`)
	reqMsg := httptest.NewRequest(http.MethodPost, "/llm/commit-message", bytes.NewReader(hunksBody))
	recMsg := httptest.NewRecorder()
	mux.ServeHTTP(recMsg, reqMsg)
	if recMsg.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK for /llm/commit-message, got %d", recMsg.Code)
	}
	var msgResp map[string]any
	_ = json.Unmarshal(recMsg.Body.Bytes(), &msgResp)
	if title, _ := msgResp["title"].(string); title != "feat(auth): enforce PKCE entropy" {
		t.Errorf("Expected conventional title, got %v", title)
	}
	if prov, _ := msgResp["provider"].(string); prov != "google_antigravity" {
		t.Errorf("Expected fallback provider google_antigravity, got %v", prov)
	}
	if sub, _ := msgResp["subscription"].(string); sub == "" {
		t.Errorf("Expected non-empty subscription, got %v", sub)
	}

	// 4. Configure active OpenAI mock and verify /api/llm/commit-message, /api/ai/refine-stack, and /api/llm/generate-stream
	cfgOAI, _ := json.Marshal(map[string]any{"providerId": "openai", "apiKey": "sk-valid-test-9999", "baseUrl": openAISrv.URL, "model": "gpt-4o"})
	mux.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest(http.MethodPost, "/api/llm/configure", bytes.NewReader(cfgOAI)))

	reqMsgLive := httptest.NewRequest(http.MethodPost, "/api/llm/commit-message", bytes.NewReader([]byte(`{"provider_id":"openai","hunks":[{"filePath":"src/auth/jwt.ts","moduleScope":"auth","intent":"feat","additions":20,"deletions":2}]}`)))
	recMsgLive := httptest.NewRecorder()
	mux.ServeHTTP(recMsgLive, reqMsgLive)
	var liveResp map[string]any
	_ = json.Unmarshal(recMsgLive.Body.Bytes(), &liveResp)
	if liveResp["provider"] != "openai" || liveResp["fallbackUsed"] != false {
		t.Errorf("Expected real openai completion, got %v", liveResp)
	}
	if title, _ := liveResp["title"].(string); title != "feat(auth): harden jwt pkce verifier" {
		t.Errorf("Unexpected AI commit title: %q", title)
	}

	// 5. POST /api/ai/refine-stack returns BOTH "stack" and "refined_commits"
	reqRefine := httptest.NewRequest(http.MethodPost, "/api/ai/refine-stack", bytes.NewReader([]byte(`{"provider_id":"openai","hunks":[{"id":"h1","filePath":"src/auth/jwt.ts","moduleScope":"auth","intent":"feat","additions":20,"deletions":2,"diffSnippet":"func verifyToken() { return true }"}]}`)))
	recRefine := httptest.NewRecorder()
	mux.ServeHTTP(recRefine, reqRefine)
	if recRefine.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK for /api/ai/refine-stack, got %d", recRefine.Code)
	}
	var refResp map[string]any
	_ = json.Unmarshal(recRefine.Body.Bytes(), &refResp)
	if _, ok := refResp["stack"].([]any); !ok {
		t.Errorf("Expected 'stack' array in /api/ai/refine-stack response, got %v", refResp)
	}
	if _, ok := refResp["refined_commits"].([]any); !ok {
		t.Errorf("Expected 'refined_commits' array in /api/ai/refine-stack response, got %v", refResp)
	}
	if !strings.Contains(refinementPrompt, "func verifyToken() { return true }") {
		t.Errorf("Expected the AI grouping prompt to include bounded diff context, got %q (response: %v)", refinementPrompt, refResp)
	}

	// 6. POST /api/llm/generate-stream emits SSE tokens & done event
	reqStream := httptest.NewRequest(http.MethodPost, "/api/llm/generate-stream", bytes.NewReader([]byte(`{"provider_id":"openai","prompt":"Summarize JWT change"}`)))
	recStream := httptest.NewRecorder()
	mux.ServeHTTP(recStream, reqStream)
	if recStream.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK for /api/llm/generate-stream, got %d", recStream.Code)
	}
	if ct := recStream.Header().Get("Content-Type"); !strings.Contains(ct, "text/event-stream") {
		t.Errorf("Expected text/event-stream Content-Type, got %q", ct)
	}
	streamOut := recStream.Body.String()
	if !strings.Contains(streamOut, `"type":"token"`) || !strings.Contains(streamOut, `"type":"done"`) || !strings.Contains(streamOut, "OpenAI") {
		t.Errorf("Unexpected SSE stream payload: %s", streamOut)
	}
}

func TestUninstalledAntigravityIsNotOfferedAsConfiguredProvider(t *testing.T) {
	server, mux := setupTestServer(t)
	server.mu.Lock()
	server.antigravity.Connected = true
	server.antigravity.User = GoogleUserProfile{
		Email: "google-user@example.test", AuthProvider: "google",
	}
	server.linkedAgents = []AgentAccountBinding{{
		AgentID: "antigravity", Name: "Google Antigravity", Installed: false,
	}}
	server.mu.Unlock()

	request := httptest.NewRequest(http.MethodGet, "/api/llm/providers", nil)
	recorder := httptest.NewRecorder()
	mux.ServeHTTP(recorder, request)
	if recorder.Code != http.StatusOK {
		t.Fatalf("GET /api/llm/providers returned %d: %s", recorder.Code, recorder.Body.String())
	}
	var response struct {
		Providers []struct {
			ID           string `json:"id"`
			IsConfigured bool   `json:"isConfigured"`
		} `json:"providers"`
	}
	if err := json.Unmarshal(recorder.Body.Bytes(), &response); err != nil {
		t.Fatal(err)
	}
	for _, provider := range response.Providers {
		if provider.ID == "antigravity" && provider.IsConfigured {
			t.Fatal("an uninstalled Antigravity CLI was reported as configured")
		}
	}
}

func TestIntegrationsAgentRedirectionEndpoints(t *testing.T) {
	isolateBridgeHome(t)
	server, mux := setupTestServer(t)
	server.SetPort(49152)

	tmpDir := t.TempDir()
	body, _ := json.Marshal(map[string]any{"agentId": "antigravity", "workspacePath": tmpDir})
	req := httptest.NewRequest(http.MethodPost, "/api/agents/connect", bytes.NewReader(body))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK for /api/agents/connect, got %d", rec.Code)
	}
	var resp map[string]any
	_ = json.Unmarshal(rec.Body.Bytes(), &resp)
	token, _ := resp["token"].(string)
	if resp["authUrl"] != buildAuthHandshakeURLWithBase("antigravity", tmpDir, token, "http://127.0.0.1:49152") {
		t.Fatal("pairing URL did not use the active daemon port")
	}
	if resp["ok"] != true || resp["status"] != "awaiting_confirmation" || token == "" {
		t.Errorf("Unexpected handshake initiation response: %v", resp)
	}

	reqAuth := httptest.NewRequest(http.MethodGet, "/agents/authorize?agentId=antigravity&token="+token, nil)
	recAuth := httptest.NewRecorder()
	mux.ServeHTTP(recAuth, reqAuth)
	if recAuth.Code != http.StatusOK || !bytes.Contains(recAuth.Body.Bytes(), []byte("AGENT HANDSHAKE")) {
		t.Errorf("Expected 200 OK and auth page for /agents/authorize, got %d", recAuth.Code)
	}

	confirmBody, _ := json.Marshal(map[string]any{"agentId": "antigravity", "token": token})
	reqConf := httptest.NewRequest(http.MethodPost, "/api/agents/confirm", bytes.NewReader(confirmBody))
	recConf := httptest.NewRecorder()
	mux.ServeHTTP(recConf, reqConf)
	if recConf.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK for /api/agents/confirm, got %d", recConf.Code)
	}

	discBody, _ := json.Marshal(map[string]any{"agentId": "antigravity"})
	reqDisc := httptest.NewRequest(http.MethodPost, "/api/agents/disconnect", bytes.NewReader(discBody))
	recDisc := httptest.NewRecorder()
	mux.ServeHTTP(recDisc, reqDisc)
	if recDisc.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK for /api/agents/disconnect, got %d", recDisc.Code)
	}
}

func TestIntegrationsGitCommitSplitAndRebase(t *testing.T) {
	server, mux := setupTestServer(t)
	repoDir := initTestGitRepo(t, true)

	// Create 2 tracked files, commit them, then modify both
	fileA := filepath.Join(repoDir, "a.go")
	fileB := filepath.Join(repoDir, "b.go")
	if err := os.WriteFile(fileA, []byte("package main\nfunc a() int { return 1 }\n"), 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(fileB, []byte("package main\nfunc b() int { return 2 }\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, repoDir, "add", "a.go", "b.go")
	runGitTestCmd(t, repoDir, "commit", "-m", "chore: add a and b")

	if err := os.WriteFile(fileA, []byte("package main\nfunc a() int { return 10 }\n"), 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(fileB, []byte("package main\nfunc b() int { return 20 }\n"), 0644); err != nil {
		t.Fatal(err)
	}

	server.mu.Lock()
	server.antigravity.WorktreePath = repoDir
	server.mu.Unlock()

	// 1. Analyze to populate WorkingTreeHunks and StagedAtomicStack
	recAnalyze := httptest.NewRecorder()
	mux.ServeHTTP(recAnalyze, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
	if recAnalyze.Code != http.StatusOK {
		t.Fatalf("analyze failed: %d %s", recAnalyze.Code, recAnalyze.Body.String())
	}

	server.mu.RLock()
	var hunkA string
	for _, h := range server.state.WorkingTreeHunks {
		if h.FilePath == "a.go" {
			hunkA = h.ID
		}
	}
	server.mu.RUnlock()
	if hunkA == "" {
		t.Fatal("expected hunk for a.go")
	}

	// 2. A selected hunk commits without including an unrelated working-tree hunk.
	commitPayload, _ := json.Marshal(map[string]any{
		"message": "feat(core): update a",
		"hunkIds": []string{hunkA},
	})
	recCommit := httptest.NewRecorder()
	mux.ServeHTTP(recCommit, httptest.NewRequest(http.MethodPost, "/api/git/commit", bytes.NewReader(commitPayload)))
	if recCommit.Code != http.StatusOK {
		t.Fatalf("selected hunk commit failed (%d): %s", recCommit.Code, recCommit.Body.String())
	}
	if got := runGitTestCmd(t, repoDir, "show", "HEAD:a.go"); !strings.Contains(got, "return 10") {
		t.Fatalf("selected hunk was not committed: %q", got)
	}
	statusOut := runGitTestCmd(t, repoDir, "status", "--porcelain")
	if !strings.Contains(statusOut, "b.go") || strings.Contains(statusOut, "a.go") {
		t.Fatalf("expected only b.go dirty after scoped hunk commit, got status: %q", statusOut)
	}

	// 3. Rebase with dirty working tree MUST return 409 Conflict
	recDirtyRebase := httptest.NewRecorder()
	mux.ServeHTTP(recDirtyRebase, httptest.NewRequest(http.MethodPost, "/api/git/rebase", bytes.NewReader([]byte(`{}`))))
	if recDirtyRebase.Code != http.StatusConflict {
		t.Fatalf("expected 409 Conflict for rebase on dirty tree, got %d: %s", recDirtyRebase.Code, recDirtyRebase.Body.String())
	}

	// Commit b.go cleanly so tree is clean
	runGitTestCmd(t, repoDir, "add", "b.go")
	runGitTestCmd(t, repoDir, "commit", "-m", "feat(core): update b")

	// 4. Test /api/git/split with commit_id + partitions
	server.mu.Lock()
	server.state.StagedAtomicStack = []AtomicCommitUnit{
		{
			ID:                 "slice-01",
			Type:               "feat",
			Scope:              "core",
			Title:              "combined module",
			ConventionalHeader: "feat(core): combined module",
			BranchName:         "otto/atomic-01-feat-core",
			ParentBranch:       "main",
			Hunks: []DiffHunk{
				{ID: "h1", FilePath: "x.go", Additions: 20, Deletions: 5},
				{ID: "h2", FilePath: "y.go", Additions: 15, Deletions: 2},
			},
		},
	}
	server.mu.Unlock()

	for name, partitions := range map[string][][]map[string]any{
		"unknown injected hunk": {
			{{"id": "h1", "filePath": "x.go", "additions": 20, "deletions": 5}},
			{{"id": "injected", "filePath": "evil.go", "additions": 15, "deletions": 2}},
		},
		"tampered file path": {
			{{"id": "h1", "filePath": "evil.go", "additions": 20, "deletions": 5}},
			{{"id": "h2", "filePath": "y.go", "additions": 15, "deletions": 2}},
		},
	} {
		invalidBody, _ := json.Marshal(map[string]any{
			"commit_id":  "slice-01",
			"partitions": partitions,
		})
		invalidResponse := httptest.NewRecorder()
		mux.ServeHTTP(invalidResponse, httptest.NewRequest(http.MethodPost, "/api/git/split", bytes.NewReader(invalidBody)))
		if invalidResponse.Code != http.StatusBadRequest {
			t.Fatalf("split accepted %s (%d): %s", name, invalidResponse.Code, invalidResponse.Body.String())
		}
		server.mu.RLock()
		unchanged := len(server.state.StagedAtomicStack) == 1 && server.state.StagedAtomicStack[0].ID == "slice-01"
		server.mu.RUnlock()
		if !unchanged {
			t.Fatalf("stack mutated after rejected %s", name)
		}
	}

	splitBody, _ := json.Marshal(map[string]any{
		"commit_id":       "slice-01",
		"new_slice_title": "test(parser): cover focused split",
		"partitions": [][]map[string]any{
			{{"id": "h1", "filePath": "x.go", "additions": 20, "deletions": 5}},
			{{"id": "h2", "filePath": "y.go", "additions": 15, "deletions": 2}},
		},
	})
	recSplit := httptest.NewRecorder()
	mux.ServeHTTP(recSplit, httptest.NewRequest(http.MethodPost, "/api/git/split", bytes.NewReader(splitBody)))
	if recSplit.Code != http.StatusOK {
		t.Fatalf("POST /api/git/split failed (%d): %s", recSplit.Code, recSplit.Body.String())
	}
	server.mu.RLock()
	if len(server.state.StagedAtomicStack) != 2 {
		t.Fatalf("expected 2 staged slices after split, got %d", len(server.state.StagedAtomicStack))
	}
	p1ID := server.state.StagedAtomicStack[0].ID
	p2ID := server.state.StagedAtomicStack[1].ID
	if got := server.state.StagedAtomicStack[1]; got.Type != "test" || got.Scope != "parser" || got.Title != "cover focused split" || got.ConventionalHeader != "test(parser): cover focused split" {
		server.mu.RUnlock()
		t.Fatalf("new slice title not applied: %#v", got)
	}
	server.mu.RUnlock()

	// 5. Rebase dry_run + ordered_commit_ids reorder
	rebaseDry, _ := json.Marshal(map[string]any{
		"ordered_commit_ids": []string{p2ID, p1ID},
		"dry_run":            true,
	})
	recDry := httptest.NewRecorder()
	mux.ServeHTTP(recDry, httptest.NewRequest(http.MethodPost, "/api/git/rebase", bytes.NewReader(rebaseDry)))
	if recDry.Code != http.StatusOK {
		t.Fatalf("dry_run rebase failed (%d): %s", recDry.Code, recDry.Body.String())
	}
	var dryResp map[string]any
	_ = json.Unmarshal(recDry.Body.Bytes(), &dryResp)
	if dryResp["status"] != "planned" {
		t.Errorf("expected planned status on dry_run rebase, got %v", dryResp)
	}
	confirmationToken, _ := dryResp["confirmation_token"].(string)
	if confirmationToken == "" {
		t.Fatal("dry_run rebase did not issue an approval token")
	}
	missingApproval := httptest.NewRecorder()
	missingBody, _ := json.Marshal(map[string]any{"ordered_commit_ids": []string{p2ID, p1ID}})
	mux.ServeHTTP(missingApproval, httptest.NewRequest(http.MethodPost, "/api/git/rebase", bytes.NewReader(missingBody)))
	if missingApproval.Code != http.StatusConflict {
		t.Fatalf("rebase without approval should be rejected, got %d: %s", missingApproval.Code, missingApproval.Body.String())
	}

	// A preview is bound to the exact staged plan; changing it invalidates the token.
	server.mu.Lock()
	originalStack := append([]AtomicCommitUnit(nil), server.state.StagedAtomicStack...)
	server.state.StagedAtomicStack[0].ConventionalHeader += " (changed)"
	server.mu.Unlock()
	staleApproval := httptest.NewRecorder()
	staleBody, _ := json.Marshal(map[string]any{
		"ordered_commit_ids": []string{p2ID, p1ID},
		"confirmation_token": confirmationToken,
	})
	mux.ServeHTTP(staleApproval, httptest.NewRequest(http.MethodPost, "/api/git/rebase", bytes.NewReader(staleBody)))
	if staleApproval.Code != http.StatusConflict {
		t.Fatalf("rebase with a stale plan token should be rejected, got %d: %s", staleApproval.Code, staleApproval.Body.String())
	}
	server.mu.Lock()
	server.state.StagedAtomicStack = originalStack
	server.mu.Unlock()

	// Re-preview the restored plan and use its one-time confirmation token.
	rebaseDryAgain := httptest.NewRecorder()
	mux.ServeHTTP(rebaseDryAgain, httptest.NewRequest(http.MethodPost, "/api/git/rebase", bytes.NewReader(rebaseDry)))
	if rebaseDryAgain.Code != http.StatusOK {
		t.Fatalf("refreshed dry_run rebase failed (%d): %s", rebaseDryAgain.Code, rebaseDryAgain.Body.String())
	}
	var refreshedDryResp map[string]any
	_ = json.Unmarshal(rebaseDryAgain.Body.Bytes(), &refreshedDryResp)
	confirmationToken, _ = refreshedDryResp["confirmation_token"].(string)
	if confirmationToken == "" {
		t.Fatal("refreshed dry_run did not issue an approval token")
	}

	// Execute clean reorder rebase
	rebaseExec, _ := json.Marshal(map[string]any{
		"ordered_commit_ids": []string{p2ID, p1ID},
		"confirmation_token": confirmationToken,
	})
	recRebase := httptest.NewRecorder()
	mux.ServeHTTP(recRebase, httptest.NewRequest(http.MethodPost, "/api/git/rebase", bytes.NewReader(rebaseExec)))
	if recRebase.Code != http.StatusOK {
		t.Fatalf("clean rebase failed (%d): %s", recRebase.Code, recRebase.Body.String())
	}
	server.mu.RLock()
	if server.state.StagedAtomicStack[0].ID != p2ID || server.state.StagedAtomicStack[1].ID != p1ID {
		t.Errorf("expected reordered stack [%s, %s], got [%s, %s]", p2ID, p1ID, server.state.StagedAtomicStack[0].ID, server.state.StagedAtomicStack[1].ID)
	}
	server.mu.RUnlock()

	// 6. Test real git branch rebase conflict returns 409 and aborts cleanly
	runGitTestCmd(t, repoDir, "checkout", "-b", "feat-conflict")
	if err := os.WriteFile(fileA, []byte("package main\nfunc a() int { return 999 }\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, repoDir, "add", "a.go")
	runGitTestCmd(t, repoDir, "commit", "-m", "feat: conflict branch edit")

	runGitTestCmd(t, repoDir, "checkout", "main")
	if err := os.WriteFile(fileA, []byte("package main\nfunc a() int { return 555 }\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, repoDir, "add", "a.go")
	runGitTestCmd(t, repoDir, "commit", "-m", "feat: main conflicting edit")

	server.mu.Lock()
	server.state.StagedAtomicStack = []AtomicCommitUnit{
		{
			ID:           "c1",
			BranchName:   "feat-conflict",
			ParentBranch: "main",
			Status:       "staged",
		},
	}
	server.mu.Unlock()

	conflictPreview := httptest.NewRecorder()
	conflictPreviewBody := []byte(`{"dry_run":true}`)
	mux.ServeHTTP(conflictPreview, httptest.NewRequest(http.MethodPost, "/api/git/rebase", bytes.NewReader(conflictPreviewBody)))
	if conflictPreview.Code != http.StatusOK {
		t.Fatalf("conflict rebase preview failed (%d): %s", conflictPreview.Code, conflictPreview.Body.String())
	}
	var conflictPlan map[string]any
	_ = json.Unmarshal(conflictPreview.Body.Bytes(), &conflictPlan)
	conflictToken, _ := conflictPlan["confirmation_token"].(string)
	conflictExecBody, _ := json.Marshal(map[string]any{"confirmation_token": conflictToken})
	recConflict := httptest.NewRecorder()
	mux.ServeHTTP(recConflict, httptest.NewRequest(http.MethodPost, "/api/git/rebase", bytes.NewReader(conflictExecBody)))
	if recConflict.Code != http.StatusConflict {
		t.Fatalf("expected 409 Conflict on real rebase conflict, got %d: %s", recConflict.Code, recConflict.Body.String())
	}
	// Ensure git rebase was aborted cleanly (no lingering REBASE_HEAD)
	if _, statErr := os.Stat(filepath.Join(repoDir, ".git", "REBASE_HEAD")); !os.IsNotExist(statErr) {
		t.Fatalf("expected REBASE_HEAD to be cleaned up by RebaseAbort")
	}
}

func TestIntegrationsCommitMetadataOnlyBinaryFileKeepsUnselectedChanges(t *testing.T) {
	server, mux := setupTestServer(t)
	repoDir := initTestGitRepo(t, true)
	asset := []byte{0, 1, 2, 3}
	if err := os.WriteFile(filepath.Join(repoDir, "asset.bin"), asset, 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repoDir, "notes.txt"), []byte("before\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, repoDir, "add", "asset.bin", "notes.txt")
	runGitTestCmd(t, repoDir, "commit", "-m", "chore: add assets")
	asset = []byte{0, 9, 8, 7, 255}
	if err := os.WriteFile(filepath.Join(repoDir, "asset.bin"), asset, 0644); err != nil {
		t.Fatal(err)
	}
	assetHash := runGitTestCmd(t, repoDir, "hash-object", "--path=asset.bin", "asset.bin")
	if err := os.WriteFile(filepath.Join(repoDir, "notes.txt"), []byte("after\n"), 0644); err != nil {
		t.Fatal(err)
	}
	server.mu.Lock()
	server.antigravity.WorktreePath = repoDir
	server.mu.Unlock()
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
	if response.Code != http.StatusOK {
		t.Fatalf("analyze failed (%d): %s", response.Code, response.Body.String())
	}
	payload, _ := json.Marshal(map[string]any{
		"message":            "chore: update binary asset",
		"metadataFiles":      []string{"asset.bin"},
		"metadataFileHashes": map[string]string{"asset.bin": assetHash},
	})
	response = httptest.NewRecorder()
	mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/commit", bytes.NewReader(payload)))
	if response.Code != http.StatusOK {
		t.Fatalf("metadata-only commit failed (%d): %s", response.Code, response.Body.String())
	}
	if got := runGitTestCmd(t, repoDir, "show", "HEAD:asset.bin"); got != string(asset) {
		t.Fatalf("binary asset commit = %v, want %v", []byte(got), asset)
	}
	if got := runGitTestCmd(t, repoDir, "show", "HEAD:notes.txt"); got != "before" {
		t.Fatalf("unselected file entered the commit: %q", got)
	}
	if status := runGitTestCmd(t, repoDir, "status", "--porcelain"); !strings.Contains(status, "notes.txt") || strings.Contains(status, "asset.bin") {
		t.Fatalf("expected only notes.txt to remain dirty, got %q", status)
	}
}

func TestIntegrationsCommitMetadataOnlyRejectsFileChangedAfterReview(t *testing.T) {
	server, mux := setupTestServer(t)
	repoDir := initTestGitRepo(t, true)
	assetPath := filepath.Join(repoDir, "asset.bin")
	if err := os.WriteFile(assetPath, []byte{0, 1, 2, 3}, 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, repoDir, "add", "asset.bin")
	runGitTestCmd(t, repoDir, "commit", "-m", "chore: add binary")
	reviewedHash := runGitTestCmd(t, repoDir, "rev-parse", "HEAD:asset.bin")
	if err := os.WriteFile(assetPath, []byte{0, 9, 8, 7}, 0644); err != nil {
		t.Fatal(err)
	}
	server.mu.Lock()
	server.antigravity.WorktreePath = repoDir
	server.mu.Unlock()
	before := runGitTestCmd(t, repoDir, "rev-parse", "HEAD")
	payload, _ := json.Marshal(map[string]any{
		"message":            "chore: update binary",
		"metadataFiles":      []string{"asset.bin"},
		"metadataFileHashes": map[string]string{"asset.bin": reviewedHash},
	})
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/commit", bytes.NewReader(payload)))
	if response.Code != http.StatusConflict {
		t.Fatalf("stale metadata commit status = %d, body=%s", response.Code, response.Body.String())
	}
	if got := runGitTestCmd(t, repoDir, "rev-parse", "HEAD"); got != before {
		t.Fatalf("stale metadata commit moved HEAD from %s to %s", before, got)
	}
}

func TestCommitMessageDiffContextPreservation(t *testing.T) {
	in := incomingDiffHunk{
		DiffHunk: DiffHunk{
			FilePath: "internal/auth/token_refresh.go",
		},
		Header: "@@ -12,4 +12,7 @@ func RefreshToken(ctx context.Context) error",
		Lines: []incomingDiffLine{
			{Type: "deletion", Content: "return errExpired"},
			{Type: "addition", Content: "if err := retryRefresh(ctx); err != nil {"},
			{Type: "addition", Content: "    return fmt.Errorf(\"refresh failed: %w\", err)"},
			{Type: "addition", Content: "}"},
		},
	}

	norm := normalizeIncomingHunk(in)
	if norm.Additions != 3 || norm.Deletions != 1 {
		t.Fatalf("expected +3/-1 counts, got +%d/-%d", norm.Additions, norm.Deletions)
	}
	if !strings.Contains(norm.DiffSnippet, "+if err := retryRefresh(ctx); err != nil {") {
		t.Fatalf("expected DiffSnippet to retain added diff lines, got %q", norm.DiffSnippet)
	}
	if norm.Intent != "fix" {
		t.Fatalf("expected inferred intent 'fix' from error handling lines, got %q", norm.Intent)
	}

	promptCtx := buildCommitPromptContext(context.Background(), []DiffHunk{norm}, "")
	if !strings.Contains(promptCtx, "retryRefresh(ctx)") || !strings.Contains(promptCtx, "-return errExpired") {
		t.Fatalf("expected prompt context to include full diff lines, got %q", promptCtx)
	}

	_, _, summary, _, bullets := deterministicCommitMessageFromHunks([]DiffHunk{norm})
	if strings.HasPrefix(summary, "update ") {
		t.Fatalf("expected symbol-aware deterministic summary instead of generic update, got %q", summary)
	}
	if len(bullets) == 0 {
		t.Fatalf("expected non-empty rationale bullets")
	}
}

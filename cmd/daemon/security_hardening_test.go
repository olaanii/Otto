package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestSecurityCORSOrigins(t *testing.T) {
	server, mux := setupTestServer(t)
	_ = server

	tests := []struct {
		name       string
		method     string
		origin     string
		wantReject bool
	}{
		{
			name:       "Malicious external origin rejected on OPTIONS",
			method:     http.MethodOptions,
			origin:     "https://malicious.com",
			wantReject: true,
		},
		{
			name:       "Malicious external origin rejected on GET",
			method:     http.MethodGet,
			origin:     "https://malicious.com",
			wantReject: true,
		},
		{
			name:       "Attacker subdomain rejected",
			method:     http.MethodOptions,
			origin:     "http://localhost.evil.com",
			wantReject: true,
		},
		{
			name:       "Localhost loopback allowed",
			method:     http.MethodGet,
			origin:     "http://localhost:3000",
			wantReject: false,
		},
		{
			name:       "IPv4 loopback allowed",
			method:     http.MethodGet,
			origin:     "http://127.0.0.1:3000",
			wantReject: false,
		},
		{
			name:       "Tauri desktop localhost allowed",
			method:     http.MethodGet,
			origin:     "tauri://localhost",
			wantReject: false,
		},
		{
			name:       "Empty origin (desktop client) allowed",
			method:     http.MethodGet,
			origin:     "",
			wantReject: false,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			req := httptest.NewRequest(tt.method, "/api/state", nil)
			if tt.origin != "" {
				req.Header.Set("Origin", tt.origin)
			}
			rec := httptest.NewRecorder()
			mux.ServeHTTP(rec, req)

			allowOrigin := rec.Header().Get("Access-Control-Allow-Origin")
			if tt.wantReject {
				if rec.Code != http.StatusForbidden {
					t.Errorf("Expected status 403 Forbidden for origin %q, got %d", tt.origin, rec.Code)
				}
				if allowOrigin == "*" || allowOrigin == tt.origin {
					t.Errorf("Access-Control-Allow-Origin must not allow %q or *", tt.origin)
				}
			} else {
				if rec.Code == http.StatusForbidden {
					t.Errorf("Expected origin %q to be accepted, but got 403", tt.origin)
				}
				if tt.origin != "" && allowOrigin != tt.origin {
					t.Errorf("Expected Access-Control-Allow-Origin to be %q, got %q", tt.origin, allowOrigin)
				}
				if allowOrigin == "*" {
					t.Errorf("Access-Control-Allow-Origin must never be wildcard *")
				}
			}
		})
	}
}

func TestSecurityHandshakeTokenVerification(t *testing.T) {
	isolateBridgeHome(t)
	server, mux := setupTestServer(t)

	server.mu.Lock()
	server.state.IdeProfiles = []IdeAgentProfile{
		{
			ID:               "antigravity",
			Name:             "Google Antigravity",
			Status:           "pending_auth",
			Connected:        false,
			HandshakeToken:   "super-secret-handshake-token-999",
			PendingWorkspace: t.TempDir(),
		},
	}
	server.mu.Unlock()

	// 1. Empty token rejected
	emptyPayload, _ := json.Marshal(map[string]string{
		"agentId": "antigravity",
		"token":   "",
	})
	recEmpty := httptest.NewRecorder()
	mux.ServeHTTP(recEmpty, httptest.NewRequest(http.MethodPost, "/api/agents/confirm", bytes.NewReader(emptyPayload)))
	if recEmpty.Code != http.StatusBadRequest {
		t.Fatalf("Expected 400 Bad Request for empty handshake token, got %d", recEmpty.Code)
	}

	server.mu.RLock()
	if server.state.IdeProfiles[0].Connected {
		t.Fatalf("Agent profile should NOT be connected after empty token attempt")
	}
	server.mu.RUnlock()

	// 2. Invalid token rejected
	badPayload, _ := json.Marshal(map[string]string{
		"agentId": "antigravity",
		"token":   "wrong-token",
	})
	recBad := httptest.NewRecorder()
	mux.ServeHTTP(recBad, httptest.NewRequest(http.MethodPost, "/api/agents/confirm", bytes.NewReader(badPayload)))
	if recBad.Code != http.StatusBadRequest {
		t.Fatalf("Expected 400 Bad Request for invalid token, got %d", recBad.Code)
	}

	// 3. Valid token succeeds
	goodPayload, _ := json.Marshal(map[string]string{
		"agentId": "antigravity",
		"token":   "super-secret-handshake-token-999",
	})
	recGood := httptest.NewRecorder()
	mux.ServeHTTP(recGood, httptest.NewRequest(http.MethodPost, "/api/agents/confirm", bytes.NewReader(goodPayload)))
	if recGood.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK for valid token, got %d: %s", recGood.Code, recGood.Body.String())
	}

	server.mu.RLock()
	if !server.state.IdeProfiles[0].Connected {
		t.Fatalf("Agent profile should be connected after valid handshake")
	}
	server.mu.RUnlock()
}

func TestSecurityStateTokenExclusionAndVaultPersistence(t *testing.T) {
	tempDir := t.TempDir()
	stateFile := filepath.Join(tempDir, "atomik-state.json")
	secretsFile := filepath.Join(tempDir, "secrets.bin")
	server := NewDaemonServerWithPaths(stateFile, secretsFile)
	mux := server.SetupRouter()

	rawGitHubToken := "ghp_sensitive_secret_token_abcdef123456"
	rawOpenAIKey := "sk-proj-supersecretkey1234"
	rawGeminiKey := "AIzaSySensitiveKey9876"

	server.mu.Lock()
	server.state.GitHubConfig = GitHubConfig{
		Owner:     "octocat",
		Repo:      "hello-world",
		Connected: true,
		HasToken:  true,
	}
	_ = server.setGitHubTokenLocked(rawGitHubToken)
	_ = server.setLlmKeyLocked("openai", rawOpenAIKey)
	_ = server.setLlmKeyLocked("gemini", rawGeminiKey)
	server.state.LlmKeys["openai_model"] = "gpt-4o"
	server.saveStateLocked()
	server.mu.Unlock()

	// Subscribe SSE client to verify state_updated event also scrubs secrets
	sseCh := make(chan string, 4)
	server.clientsMu.Lock()
	server.sseClients[sseCh] = struct{}{}
	server.clientsMu.Unlock()
	defer func() {
		server.clientsMu.Lock()
		delete(server.sseClients, sseCh)
		server.clientsMu.Unlock()
	}()

	// 1. GET /api/state must never leak raw secrets
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/state", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK from /api/state, got %d", rec.Code)
	}
	bodyStr := rec.Body.String()
	for _, secret := range []string{rawGitHubToken, rawOpenAIKey, rawGeminiKey} {
		if strings.Contains(bodyStr, secret) {
			t.Fatalf("Security breach: raw secret %q leaked in GET /api/state: %s", secret, bodyStr)
		}
	}

	var stateResp map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &stateResp); err != nil {
		t.Fatalf("Failed to parse state JSON: %v", err)
	}
	ghCfg := stateResp["githubConfig"].(map[string]any)
	if ghCfg["token"] != nil && ghCfg["token"] != "" {
		t.Fatalf("Expected token omitted or empty, got %v", ghCfg["token"])
	}
	if ghCfg["hasToken"] != true {
		t.Fatalf("Expected hasToken true, got %v", ghCfg["hasToken"])
	}
	llmKeys := stateResp["llmKeys"].(map[string]any)
	openaiMasked, _ := llmKeys["openai"].(string)
	if !strings.Contains(openaiMasked, "...") || !strings.HasSuffix(openaiMasked, "1234") {
		t.Errorf("Expected masked openai key ending in 1234, got %v", llmKeys["openai"])
	}
	if llmKeys["openai_model"] != "gpt-4o" {
		t.Errorf("Expected openai_model gpt-4o preserved, got %v", llmKeys["openai_model"])
	}

	// 2. POST /api/state HTTP response & SSE event must never leak raw secrets
	recPost := httptest.NewRecorder()
	mux.ServeHTTP(recPost, httptest.NewRequest(http.MethodPost, "/api/state", bytes.NewReader([]byte(`{"daemonActive":true}`))))
	if recPost.Code != http.StatusOK {
		t.Fatalf("POST /api/state returned %d", recPost.Code)
	}
	postBody := recPost.Body.String()
	sseMsg := <-sseCh
	for _, secret := range []string{rawGitHubToken, rawOpenAIKey, rawGeminiKey} {
		if strings.Contains(postBody, secret) {
			t.Fatalf("Raw secret leaked in POST /api/state response: %s", postBody)
		}
		if strings.Contains(sseMsg, secret) {
			t.Fatalf("Raw secret leaked in SSE state_updated event: %s", sseMsg)
		}
	}

	// 3. state.json on disk must NEVER contain plaintext GitHub PAT or LLM API keys
	diskStateBytes, err := os.ReadFile(stateFile)
	if err != nil {
		t.Fatalf("ReadFile(stateFile) failed: %v", err)
	}
	for _, secret := range []string{rawGitHubToken, rawOpenAIKey, rawGeminiKey} {
		if strings.Contains(string(diskStateBytes), secret) {
			t.Fatalf("Secret leaked plaintext into atomik-state.json: %s", string(diskStateBytes))
		}
	}

	// 4. Reload server from disk and verify secrets hydrate cleanly from DPAPI SecretVault
	reloaded := NewDaemonServerWithPaths(stateFile, secretsFile)
	reloaded.mu.RLock()
	gotGH := reloaded.getGitHubTokenLocked()
	gotOpenAI := reloaded.getLlmKeyLocked("openai")
	gotGemini := reloaded.getLlmKeyLocked("gemini")
	reloaded.mu.RUnlock()
	if gotGH != rawGitHubToken || gotOpenAI != rawOpenAIKey || gotGemini != rawGeminiKey {
		t.Fatalf("SecretVault failed to hydrate secrets on restart: gh=%q openai=%q gemini=%q", gotGH, gotOpenAI, gotGemini)
	}
}

func TestSecurityClerkSecretKeyUnconfiguredAndNoGlobalUserLookup(t *testing.T) {
	t.Setenv("CLERK_SECRET_KEY", "")
	t.Setenv("CLERK_OAUTH_AUTHORIZE_URL", "https://clerk.example.test/oauth/authorize")
	t.Setenv("CLERK_OAUTH_CLIENT_ID", "client_test")

	server, mux := setupTestServer(t)

	// 1. POST /auth/clerk-verify without CLERK_SECRET_KEY must return 500
	recVerify := httptest.NewRecorder()
	mux.ServeHTTP(recVerify, httptest.NewRequest(http.MethodPost, "/auth/clerk-verify", bytes.NewReader([]byte(`{"ticket":"t123"}`))))
	if recVerify.Code != http.StatusInternalServerError {
		t.Fatalf("Expected 500 for unconfigured CLERK_SECRET_KEY on /auth/clerk-verify, got %d", recVerify.Code)
	}
	var verifyResp map[string]any
	_ = json.Unmarshal(recVerify.Body.Bytes(), &verifyResp)
	if verifyResp["ok"] != false || !strings.Contains(verifyResp["error"].(string), "CLERK_SECRET_KEY environment variable is not configured") {
		t.Fatalf("Unexpected response body: %s", recVerify.Body.String())
	}

	// 2. Spoofed /auth/callback?email=... without state must return 400
	recSpoof := httptest.NewRecorder()
	mux.ServeHTTP(recSpoof, httptest.NewRequest(http.MethodGet, "/auth/callback?email=attacker@evil.com", nil))
	if recSpoof.Code != http.StatusBadRequest {
		t.Fatalf("Expected 400 for missing OAuth state on /auth/callback, got %d", recSpoof.Code)
	}

	// 3. Valid PKCE state + code without CLERK_SECRET_KEY must return 500
	recLogin := httptest.NewRecorder()
	mux.ServeHTTP(recLogin, httptest.NewRequest(http.MethodGet, "/auth/login?format=json", nil))
	var loginResp map[string]any
	_ = json.Unmarshal(recLogin.Body.Bytes(), &loginResp)
	state, _ := loginResp["state"].(string)

	recCb := httptest.NewRecorder()
	mux.ServeHTTP(recCb, httptest.NewRequest(http.MethodGet, "/auth/callback?state="+state+"&code=code123", nil))
	if recCb.Code != http.StatusInternalServerError {
		t.Fatalf("Expected 500 for unconfigured CLERK_SECRET_KEY on /auth/callback, got %d: %s", recCb.Code, recCb.Body.String())
	}

	// 4. POST /auth/clerk-verify with CLERK_SECRET_KEY must verify specific session/user (NEVER global users?order_by=-last_sign_in_at&limit=1)
	var hitGlobalUsers bool
	clerkMock := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v1/users" {
			hitGlobalUsers = true
			w.WriteHeader(http.StatusForbidden)
			return
		}
		if r.URL.Path == "/v1/sessions/sess_abc123" {
			_ = json.NewEncoder(w).Encode(map[string]any{"id": "sess_abc123", "status": "active", "user_id": "user_99"})
			return
		}
		if r.URL.Path == "/v1/users/user_99" {
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":         "user_99",
				"first_name": "Verified",
				"last_name":  "Engineer",
				"email_addresses": []map[string]string{
					{"email_address": "verified@otto.dev"},
				},
			})
			return
		}
		http.NotFound(w, r)
	}))
	defer clerkMock.Close()

	t.Setenv("CLERK_SECRET_KEY", "sk_test_clerk")
	t.Setenv("CLERK_API_URL", clerkMock.URL)
	_ = server

	recAuthVerify := httptest.NewRecorder()
	mux.ServeHTTP(recAuthVerify, httptest.NewRequest(http.MethodPost, "/auth/clerk-verify", bytes.NewReader([]byte(`{"sessionId":"sess_abc123"}`))))
	if recAuthVerify.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK from /auth/clerk-verify, got %d: %s", recAuthVerify.Code, recAuthVerify.Body.String())
	}
	if hitGlobalUsers {
		t.Fatal("Security violation: /auth/clerk-verify queried global /v1/users list")
	}
	var sessOut map[string]any
	_ = json.Unmarshal(recAuthVerify.Body.Bytes(), &sessOut)
	sessObj := sessOut["session"].(map[string]any)
	if tok, _ := sessObj["sessionToken"].(string); tok == "" || strings.HasPrefix(tok, "sess_verified") {
		t.Errorf("Expected random sessionToken, got %q", tok)
	}
}

func TestSecurityLockfileAndNonceGuard(t *testing.T) {
	if runtime.GOOS == "windows" {
		customLocal := filepath.Join(t.TempDir(), "LocalAppData")
		t.Setenv("LOCALAPPDATA", customLocal)
		if got, want := DefaultLockfilePath(), filepath.Join(customLocal, "Otto", "daemon.json"); got != want {
			t.Fatalf("DefaultLockfilePath() = %q, want %q", got, want)
		}
	}

	lockPath := filepath.Join(t.TempDir(), "Otto", "daemon.json")
	nonce, err := generateRandomToken(32)
	if err != nil || len(nonce) != 64 {
		t.Fatalf("generateRandomToken failed: (%q, %v)", nonce, err)
	}
	written, err := WriteLockfile(lockPath, 3456, nonce)
	if err != nil {
		t.Fatalf("WriteLockfile failed: %v", err)
	}
	if written.URL != "http://127.0.0.1:3456" || written.Nonce != nonce || written.PID <= 0 {
		t.Fatalf("Unexpected lockfile metadata: %+v", written)
	}

	raw, err := os.ReadFile(lockPath)
	if err != nil {
		t.Fatalf("ReadFile(lockPath) failed: %v", err)
	}
	var parsed DaemonLockfile
	if err := json.Unmarshal(raw, &parsed); err != nil || parsed.Nonce != nonce || parsed.Port != 3456 {
		t.Fatalf("Invalid persisted lockfile JSON: %s (%v)", string(raw), err)
	}

	if err := RemoveLockfile(lockPath); err != nil {
		t.Fatalf("RemoveLockfile failed: %v", err)
	}
	if _, statErr := os.Stat(lockPath); !os.IsNotExist(statErr) {
		t.Fatalf("Expected lockfile to be removed, stat err = %v", statErr)
	}

	// Verify X-Otto-Nonce / authenticated session / daemon UI cookie guard on mutating routes
	server, mux := setupTestServer(t)
	server.SetNonce(nonce)

	// 1. Unauthenticated mutating request must return 401
	recNoAuth := httptest.NewRecorder()
	mux.ServeHTTP(recNoAuth, httptest.NewRequest(http.MethodPost, "/api/state", bytes.NewReader([]byte(`{"daemonActive":false}`))))
	if recNoAuth.Code != http.StatusUnauthorized {
		t.Fatalf("Expected 401 without X-Otto-Nonce or session, got %d", recNoAuth.Code)
	}

	// 2. Wrong nonce must return 401
	reqBadNonce := httptest.NewRequest(http.MethodPost, "/api/state", bytes.NewReader([]byte(`{"daemonActive":false}`)))
	reqBadNonce.Header.Set("X-Otto-Nonce", "wrong-nonce")
	recBadNonce := httptest.NewRecorder()
	mux.ServeHTTP(recBadNonce, reqBadNonce)
	if recBadNonce.Code != http.StatusUnauthorized {
		t.Fatalf("Expected 401 for wrong X-Otto-Nonce, got %d", recBadNonce.Code)
	}

	// 3. Valid X-Otto-Nonce succeeds
	reqGoodNonce := httptest.NewRequest(http.MethodPost, "/api/state", bytes.NewReader([]byte(`{"daemonActive":true}`)))
	reqGoodNonce.Header.Set("X-Otto-Nonce", nonce)
	recGoodNonce := httptest.NewRecorder()
	mux.ServeHTTP(recGoodNonce, reqGoodNonce)
	if recGoodNonce.Code != http.StatusOK {
		t.Fatalf("Expected 200 with valid X-Otto-Nonce, got %d: %s", recGoodNonce.Code, recGoodNonce.Body.String())
	}

	// 4. Valid Bearer session from local-first connect succeeds
	recConn := httptest.NewRecorder()
	mux.ServeHTTP(recConn, httptest.NewRequest(http.MethodPost, "/api/antigravity/connect", bytes.NewReader([]byte(`{"email":"dev@otto.local"}`))))
	var connOut map[string]any
	_ = json.Unmarshal(recConn.Body.Bytes(), &connOut)
	sessToken, _ := connOut["sessionToken"].(string)

	reqBearer := httptest.NewRequest(http.MethodPost, "/api/state", bytes.NewReader([]byte(`{"daemonActive":true}`)))
	reqBearer.Header.Set("Authorization", "Bearer "+sessToken)
	recBearer := httptest.NewRecorder()
	mux.ServeHTTP(recBearer, reqBearer)
	if recBearer.Code != http.StatusOK {
		t.Fatalf("Expected 200 with valid Bearer session token, got %d", recBearer.Code)
	}

	// 5. Same-origin daemon UI session cookie succeeds
	reqCookie := httptest.NewRequest(http.MethodPost, "/api/state", bytes.NewReader([]byte(`{"daemonActive":true}`)))
	reqCookie.AddCookie(&http.Cookie{Name: "otto_ui_session", Value: server.uiSessionToken})
	reqCookie.Header.Set("Sec-Fetch-Site", "same-origin")
	recCookie := httptest.NewRecorder()
	mux.ServeHTTP(recCookie, reqCookie)
	if recCookie.Code != http.StatusOK {
		t.Fatalf("Expected 200 with valid daemon UI cookie, got %d", recCookie.Code)
	}
}

func TestSecurityClerkVerifyRequiresTicket(t *testing.T) {
	origKey := os.Getenv("CLERK_SECRET_KEY")
	_ = os.Setenv("CLERK_SECRET_KEY", "sk_test_dummy")
	t.Cleanup(func() {
		if origKey != "" {
			_ = os.Setenv("CLERK_SECRET_KEY", origKey)
		} else {
			_ = os.Unsetenv("CLERK_SECRET_KEY")
		}
	})

	_, mux := setupTestServer(t)

	req := httptest.NewRequest(http.MethodPost, "/auth/clerk-verify", bytes.NewReader([]byte(`{"ticket":""}`)))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)

	if rec.Code != http.StatusBadRequest && rec.Code != http.StatusUnauthorized {
		t.Fatalf("Expected 400 or 401 for empty ticket, got %d: %s", rec.Code, rec.Body.String())
	}
}

func TestSecurityPostStateAndSyncNowMaskSecrets(t *testing.T) {
	server, mux := setupTestServer(t)

	server.mu.Lock()
	server.state.GitHubConfig.Connected = true
	server.state.GitHubConfig.Owner = "otto-git"
	server.state.GitHubConfig.Repo = "otto"
	server.state.GitHubConfig.Token = "ghp_secret_1234567890"
	server.state.LlmKeys = map[string]string{
		"openai": "sk-proj-supersecretkey9999",
	}
	server.mu.Unlock()

	reqPost := httptest.NewRequest(http.MethodPost, "/api/state", bytes.NewReader([]byte(`{"daemonActive":true}`)))
	recPost := httptest.NewRecorder()
	mux.ServeHTTP(recPost, reqPost)
	if recPost.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK from POST /api/state, got %d", recPost.Code)
	}
	if strings.Contains(recPost.Body.String(), "sk-proj-supersecretkey9999") || strings.Contains(recPost.Body.String(), "ghp_secret_1234567890") {
		t.Fatalf("POST /api/state leaked raw secret: %s", recPost.Body.String())
	}

	reqSync := httptest.NewRequest(http.MethodPost, "/api/github/sync-now", nil)
	recSync := httptest.NewRecorder()
	mux.ServeHTTP(recSync, reqSync)
	if recSync.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK from POST /api/github/sync-now, got %d", recSync.Code)
	}
	if strings.Contains(recSync.Body.String(), "sk-proj-supersecretkey9999") || strings.Contains(recSync.Body.String(), "ghp_secret_1234567890") {
		t.Fatalf("POST /api/github/sync-now leaked raw secret: %s", recSync.Body.String())
	}
}

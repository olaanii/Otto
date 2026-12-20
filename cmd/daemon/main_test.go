package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	"github.com/otto-git/otto/internal/git"
)

func setupTestServer(t *testing.T) (*DaemonServer, *http.ServeMux) {
	t.Helper()
	tempDir, err := os.MkdirTemp("", "otto-daemon-test-*")
	if err != nil {
		t.Fatalf("Failed to create temp dir: %v", err)
	}
	t.Cleanup(func() {
		_ = os.RemoveAll(tempDir)
	})

	server := NewDaemonServerWithPath(filepath.Join(tempDir, "test-state.json"))
	mux := server.SetupRouter()
	return server, mux
}

func runGitTestCmd(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", append([]string{"-C", dir}, args...)...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %s failed: %v\noutput: %s", strings.Join(args, " "), err, string(out))
	}
	return strings.TrimSpace(string(out))
}

func initTestGitRepo(t *testing.T, withCommit bool) string {
	t.Helper()
	dir := t.TempDir()
	cmd := exec.Command("git", "-C", dir, "init", "-b", "main")
	if out, err := cmd.CombinedOutput(); err != nil {
		// Fallback for older git versions without -b
		runGitTestCmd(t, dir, "init")
		_ = out
	}
	runGitTestCmd(t, dir, "config", "user.name", "Otto Test User")
	runGitTestCmd(t, dir, "config", "user.email", "test@otto.local")

	if withCommit {
		readme := filepath.Join(dir, "README.md")
		if err := os.WriteFile(readme, []byte("# Otto Test Repo\n"), 0644); err != nil {
			t.Fatal(err)
		}
		runGitTestCmd(t, dir, "add", "README.md")
		runGitTestCmd(t, dir, "commit", "-m", "chore: initial commit")
	}
	return dir
}

func TestAnnotateDiffContentHashesTracksBinaryEdits(t *testing.T) {
	repo := initTestGitRepo(t, true)
	asset := filepath.Join(repo, "image.bin")
	if err := os.WriteFile(asset, []byte{0, 1, 2, 3}, 0644); err != nil {
		t.Fatal(err)
	}
	report := &git.DiffReport{Files: []*git.FileDiff{{
		NewPath: "image.bin", IsBinary: true,
	}}}
	annotateDiffContentHashes(repo, report)
	first := report.Files[0].ContentHash
	if first == "" {
		t.Fatal("expected a content hash")
	}
	firstObject := report.Files[0].GitObjectHash
	if firstObject == "" || firstObject != runGitTestCmd(t, repo, "hash-object", "--path=image.bin", "image.bin") {
		t.Fatalf("Git object hash = %q, want the hash-object identity for the file", firstObject)
	}
	if err := os.WriteFile(asset, []byte{0, 1, 2, 4}, 0644); err != nil {
		t.Fatal(err)
	}
	annotateDiffContentHashes(repo, report)
	if report.Files[0].ContentHash == first {
		t.Fatal("binary content edit did not change the fingerprint")
	}
	if report.Files[0].GitObjectHash == firstObject {
		t.Fatal("binary content edit did not change the Git object identity")
	}
}

func TestAntigravityAstSlicerGuardrails(t *testing.T) {
	policy := GuardrailPolicy{
		MaxLocPerCommit:            80,
		MaxFilesPerCommit:          3,
		EnforceConventionalCommits: true,
		IsolateBrainstormingDocs:   true,
		RequireTestsForFeatFix:     true,
		BranchPrefix:               "otto/atomic",
		BaseBranch:                 "main",
	}

	hunks := []DiffHunk{
		{
			ID:          "hunk-code",
			FilePath:    "src/payment/pkceVerifier.ts",
			ModuleScope: "payment",
			Intent:      "feat",
			Summary:     "enforce SHA-256 PKCE code challenge entropy",
			Additions:   48,
			Deletions:   6,
		},
		{
			ID:             "hunk-test",
			FilePath:       "src/payment/pkceVerifier.test.ts",
			ModuleScope:    "payment",
			Intent:         "test",
			Summary:        "add PKCE RFC 7636 challenge entropy test suite",
			Additions:      22,
			Deletions:      2,
			HasCoupledTest: true,
		},
		{
			ID:                 "hunk-doc",
			FilePath:           "docs/antigravity-plan.md",
			ModuleScope:        "docs",
			Intent:             "docs",
			Summary:            "architectural plan for PKCE token exchange",
			Additions:          35,
			Deletions:          0,
			IsBrainstormOrPlan: true,
		},
	}

	slices, metrics := runAntigravityAstSlicer(hunks, policy)

	if len(slices) != 2 {
		t.Fatalf("Expected 2 slices (1 isolated doc(plans) first, 1 code+test), got %d", len(slices))
	}

	// 1. Verify isolated docs(plans) precedes code implementation commits
	docSlice := slices[0]
	if docSlice.Type != "docs" || docSlice.Scope != "plans" {
		t.Errorf("Expected docs(plans), got %s(%s)", docSlice.Type, docSlice.Scope)
	}
	if docSlice.TotalLoc != 35 || docSlice.LOC != 35 {
		t.Errorf("Expected doc LOC 35, got totalLoc=%d loc=%d", docSlice.TotalLoc, docSlice.LOC)
	}
	if len(docSlice.BodyBullets) != 2 {
		t.Errorf("Expected 2 rationale bullets on doc, got %d", len(docSlice.BodyBullets))
	}
	if docSlice.Header == "" || docSlice.FullMessage == "" || len(docSlice.Files) != 1 {
		t.Errorf("Expected compatibility fields header/full_message/files populated on doc slice: %+v", docSlice)
	}

	// 2. Verify code + test coupling and <= 80 LOC / <= 3 files guardrails
	codeSlice := slices[1]
	if codeSlice.Type != "feat" || codeSlice.Scope != "payment" {
		t.Errorf("Expected feat(payment), got %s(%s)", codeSlice.Type, codeSlice.Scope)
	}
	if codeSlice.TotalLoc != 78 || codeSlice.LOC != 78 {
		t.Errorf("Expected coupled LOC 78, got totalLoc=%d loc=%d", codeSlice.TotalLoc, codeSlice.LOC)
	}
	if codeSlice.TotalLoc > 80 {
		t.Errorf("Guardrail violation: commit exceeds 80 LOC (%d)", codeSlice.TotalLoc)
	}
	if len(codeSlice.Files) != 2 || codeSlice.ParentBranch != docSlice.BranchName {
		t.Errorf("Expected 2 coupled files and stacked parent branch %q, got files=%v parent=%q", docSlice.BranchName, codeSlice.Files, codeSlice.ParentBranch)
	}
	if len(codeSlice.BodyBullets) != 2 {
		t.Errorf("Expected 2 rationale bullets, got %d", len(codeSlice.BodyBullets))
	}

	// 3. Verify execution speed < 50ms & guardrailsVerified
	execTime, ok := metrics["executionTimeMs"].(float64)
	if !ok || execTime >= 50.0 {
		t.Errorf("Expected executionTimeMs < 50ms, got %v", execTime)
	}
	if metrics["guardrailsVerified"] != true {
		t.Errorf("Expected guardrailsVerified: true, got %v", metrics["guardrailsVerified"])
	}
}

func TestAstSlicerEnforcesMaxLocAndMaxFilesCaps(t *testing.T) {
	policy := GuardrailPolicy{
		MaxLocPerCommit:          80,
		MaxFilesPerCommit:        3,
		IsolateBrainstormingDocs: true,
		BranchPrefix:             "otto/atomic",
		BaseBranch:               "main",
	}

	// Multi-hunk file > 80 LOC + coupled test > 80 combined + 4 doc files (> 3 max files)
	hunks := []DiffHunk{
		{ID: "d1", FilePath: "docs/plans/a.md", Additions: 10, IsBrainstormOrPlan: true},
		{ID: "d2", FilePath: "docs/plans/b.md", Additions: 10, IsBrainstormOrPlan: true},
		{ID: "d3", FilePath: "docs/plans/c.md", Additions: 10, IsBrainstormOrPlan: true},
		{ID: "d4", FilePath: "docs/plans/d.md", Additions: 10, IsBrainstormOrPlan: true},
		{ID: "c1", FilePath: "internal/auth/session.go", ModuleScope: "auth", Intent: "feat", Additions: 55},
		{ID: "c2", FilePath: "internal/auth/session.go", ModuleScope: "auth", Intent: "feat", Additions: 45},
		{ID: "t1", FilePath: "internal/auth/session_test.go", ModuleScope: "auth", Intent: "test", Additions: 30, HasCoupledTest: true},
	}

	slices, metrics := runAntigravityAstSlicer(hunks, policy)
	if len(slices) < 5 {
		t.Fatalf("Expected >= 5 slices (2 doc batches + 2 impl chunks + 1 test), got %d", len(slices))
	}
	for _, sl := range slices {
		if sl.TotalLoc > 80 {
			t.Errorf("Slice %s (%s) exceeded 80 LOC cap: %d", sl.ID, sl.ConventionalHeader, sl.TotalLoc)
		}
		if len(sl.Files) > 3 {
			t.Errorf("Slice %s exceeded 3 files cap: %d", sl.ID, len(sl.Files))
		}
	}
	if metrics["guardrailsVerified"] != true {
		t.Errorf("Expected guardrailsVerified true after splitting, got %v", metrics["guardrailsVerified"])
	}
}

func TestAntigravityConnectAndStatusEndpoints(t *testing.T) {
	_, mux := setupTestServer(t)

	// 1. Local-first POST /api/antigravity/connect
	connectPayload := []byte(`{"email":"developer@otto.dev","name":"Otto Developer","authProvider":"google"}`)
	req := httptest.NewRequest(http.MethodPost, "/api/antigravity/connect", bytes.NewReader(connectPayload))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/antigravity/connect returned %d", rec.Code)
	}

	var connResp struct {
		Ok           bool               `json:"ok"`
		Connected    bool               `json:"connected"`
		SessionToken string             `json:"sessionToken"`
		Antigravity  AntigravitySession `json:"antigravity"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &connResp); err != nil {
		t.Fatalf("Failed to parse connect response: %v", err)
	}
	if !connResp.Connected || connResp.Antigravity.User.Email != "developer@otto.dev" {
		t.Errorf("Unexpected connect response: %+v", connResp)
	}
	if connResp.SessionToken == "" || strings.HasPrefix(connResp.SessionToken, "sess_") {
		t.Errorf("Expected cryptographic random sessionToken, got %q", connResp.SessionToken)
	}
	if connResp.Antigravity.ConversationID == "" || connResp.Antigravity.ConversationID == "c6929b5d-06c9-4b23-a7ed-1da5724c3c18" {
		t.Errorf("Expected dynamic conversationId, got %q", connResp.Antigravity.ConversationID)
	}
	if connResp.Antigravity.ProjectID == "" || connResp.Antigravity.ProjectID == "otto-enterprise-daemon" {
		t.Errorf("Expected dynamic projectId, got %q", connResp.Antigravity.ProjectID)
	}

	// 2. Empty connect payload rejected with 400
	reqEmpty := httptest.NewRequest(http.MethodPost, "/api/antigravity/connect", bytes.NewReader([]byte(`{}`)))
	recEmpty := httptest.NewRecorder()
	mux.ServeHTTP(recEmpty, reqEmpty)
	if recEmpty.Code != http.StatusBadRequest {
		t.Fatalf("POST /api/antigravity/connect with empty payload should return 400, got %d", recEmpty.Code)
	}

	// 3. Unconfigured Clerk OAuth /auth/login?format=json returns 503 with localFirst: true
	t.Setenv("CLERK_OAUTH_AUTHORIZE_URL", "")
	t.Setenv("CLERK_PUBLISHABLE_KEY", "")
	t.Setenv("CLERK_FRONTEND_API", "")
	t.Setenv("CLERK_OAUTH_CLIENT_ID", "")
	reqLogin := httptest.NewRequest(http.MethodGet, "/auth/login?format=json", nil)
	recLogin := httptest.NewRecorder()
	mux.ServeHTTP(recLogin, reqLogin)
	if recLogin.Code != http.StatusServiceUnavailable {
		t.Fatalf("GET /auth/login without Clerk OAuth config expected 503, got %d", recLogin.Code)
	}

	// A configured authorize endpoint without the OAuth app client ID must not
	// send users to Clerk's generic authorization error page.
	t.Setenv("CLERK_OAUTH_AUTHORIZE_URL", "https://clerk.example.test/oauth/authorize")
	recMissingClientID := httptest.NewRecorder()
	mux.ServeHTTP(recMissingClientID, httptest.NewRequest(http.MethodGet, "/auth/login?format=json", nil))
	if recMissingClientID.Code != http.StatusServiceUnavailable || !strings.Contains(recMissingClientID.Body.String(), "CLERK_OAUTH_CLIENT_ID") {
		t.Fatalf("GET /auth/login without OAuth client ID should return an actionable 503, got %d: %s", recMissingClientID.Code, recMissingClientID.Body.String())
	}

	// 4. GET /api/antigravity/status
	statusReq := httptest.NewRequest(http.MethodGet, "/api/antigravity/status", nil)
	statusRec := httptest.NewRecorder()
	mux.ServeHTTP(statusRec, statusReq)
	if statusRec.Code != http.StatusOK {
		t.Fatalf("GET /api/antigravity/status returned %d", statusRec.Code)
	}

	var statusResp map[string]any
	if err := json.Unmarshal(statusRec.Body.Bytes(), &statusResp); err != nil {
		t.Fatalf("Failed to parse status response: %v", err)
	}
	if statusResp["subscriptionMode"] != "$0 extra token fees" {
		t.Errorf("Expected subscriptionMode '$0 extra token fees', got %v", statusResp["subscriptionMode"])
	}
	if statusResp["model"] != "Gemini 3.8 Flash (High)" {
		t.Errorf("Expected model 'Gemini 3.8 Flash (High)', got %v", statusResp["model"])
	}
}

func TestAntigravityEventsEndpoint(t *testing.T) {
	_, mux := setupTestServer(t)

	payload := []byte(`{
		"id": "evt_12345",
		"timestamp": "2026-11-19T10:00:00Z",
		"promptText": "implement PKCE RFC 7636 verifier",
		"sourceAgent": "antigravity",
		"category": "feature",
		"filesTouched": ["src/payment/pkceVerifier.ts"],
		"locDelta": "+48 -6",
		"agentAction": "turn_completed"
	}`)

	req := httptest.NewRequest(http.MethodPost, "/api/antigravity/events", bytes.NewReader(payload))
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/antigravity/events returned %d", rec.Code)
	}

	var resp map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("Failed to parse response: %v", err)
	}
	if resp["ok"] != true {
		t.Errorf("Expected ok: true, got %v", resp["ok"])
	}
}

func TestAntigravityTestConnectionEndpoint(t *testing.T) {
	_, mux := setupTestServer(t)

	req := httptest.NewRequest(http.MethodPost, "/api/antigravity/test-connection", nil)
	rec := httptest.NewRecorder()
	mux.ServeHTTP(rec, req)

	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/antigravity/test-connection returned %d", rec.Code)
	}

	var resp map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatalf("Failed to parse test-connection response: %v", err)
	}
	if resp["ok"] != true {
		t.Errorf("Expected ok: true, got %v", resp["ok"])
	}
	if resp["guardrailsVerified"] != true {
		t.Errorf("Expected guardrailsVerified: true, got %v", resp["guardrailsVerified"])
	}
}

func TestAuthSessionAndPKCECallbackFlow(t *testing.T) {
	var capturedCodeVerifier string
	clerkMock := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/v1/oauth/token":
			if r.Header.Get("Authorization") != "Bearer sk_test_pkce" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			_ = r.ParseForm()
			capturedCodeVerifier = r.Form.Get("code_verifier")
			if r.Form.Get("code") != "valid_auth_code" || capturedCodeVerifier == "" {
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"access_token": "at_verified_123",
				"user_id":      "user_pkce_42",
			})
		case "/v1/users/user_pkce_42":
			if r.Header.Get("Authorization") != "Bearer sk_test_pkce" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":         "user_pkce_42",
				"first_name": "PKCE",
				"last_name":  "User",
				"image_url":  "https://example.com/avatar.png",
				"email_addresses": []map[string]string{
					{"email_address": "pkce-user@otto.dev"},
				},
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer clerkMock.Close()

	t.Setenv("CLERK_SECRET_KEY", "sk_test_pkce")
	t.Setenv("CLERK_API_URL", clerkMock.URL)
	t.Setenv("CLERK_OAUTH_AUTHORIZE_URL", clerkMock.URL+"/oauth/authorize")
	t.Setenv("CLERK_OAUTH_CLIENT_ID", "client_otto_test")
	t.Setenv("CLERK_OAUTH_TOKEN_URL", clerkMock.URL+"/v1/oauth/token")

	server, mux := setupTestServer(t)

	// 1. Unauthenticated -> 401
	reqSession := httptest.NewRequest(http.MethodGet, "/auth/session", nil)
	recSession := httptest.NewRecorder()
	mux.ServeHTTP(recSession, reqSession)
	if recSession.Code != http.StatusUnauthorized {
		t.Fatalf("Expected /auth/session 401 when disconnected, got %d", recSession.Code)
	}

	// 2. Spoofed email query without PKCE state MUST be rejected (400)
	reqSpoof := httptest.NewRequest(http.MethodGet, "/auth/callback?email=attacker@evil.com&name=Spoof", nil)
	recSpoof := httptest.NewRecorder()
	mux.ServeHTTP(recSpoof, reqSpoof)
	if recSpoof.Code != http.StatusBadRequest {
		t.Fatalf("Expected spoofed /auth/callback without state to fail with 400, got %d", recSpoof.Code)
	}

	// 3. Initiate RFC 8252 PKCE OAuth flow via /auth/login
	reqLogin := httptest.NewRequest(http.MethodGet, "/auth/login?format=json", nil)
	reqLogin.Host = "127.0.0.1:3000"
	recLogin := httptest.NewRecorder()
	mux.ServeHTTP(recLogin, reqLogin)
	if recLogin.Code != http.StatusOK {
		t.Fatalf("Expected 200 OK from /auth/login, got %d: %s", recLogin.Code, recLogin.Body.String())
	}

	var loginResp map[string]any
	if err := json.Unmarshal(recLogin.Body.Bytes(), &loginResp); err != nil {
		t.Fatal(err)
	}
	state, _ := loginResp["state"].(string)
	challenge, _ := loginResp["codeChallenge"].(string)
	authURL, _ := loginResp["url"].(string)
	if state == "" || challenge == "" || !strings.Contains(authURL, "code_challenge_method=S256") {
		t.Fatalf("Invalid PKCE login response: %+v", loginResp)
	}
	parsedAuthURL, err := url.Parse(authURL)
	if err != nil {
		t.Fatalf("Invalid authorization URL: %v", err)
	}
	if got := parsedAuthURL.Query().Get("client_id"); got != "client_otto_test" {
		t.Fatalf("Authorization URL is missing the configured OAuth client ID: %q", got)
	}
	if strings.Contains(authURL, "tough-escargot-7465") {
		t.Fatalf("Hardcoded Clerk URL leaked into authURL: %s", authURL)
	}

	// 4. Complete callback with valid state + code
	cbURL := "/auth/callback?state=" + url.QueryEscape(state) + "&code=valid_auth_code"
	reqCb := httptest.NewRequest(http.MethodGet, cbURL, nil)
	recCb := httptest.NewRecorder()
	mux.ServeHTTP(recCb, reqCb)
	if recCb.Code != http.StatusOK {
		t.Fatalf("Expected /auth/callback to return 200, got %d: %s", recCb.Code, recCb.Body.String())
	}

	// Verify PKCE S256 verifier matches challenge
	sum := sha256.Sum256([]byte(capturedCodeVerifier))
	wantChallenge := base64.RawURLEncoding.EncodeToString(sum[:])
	if wantChallenge != challenge {
		t.Fatalf("PKCE S256 mismatch: verifier hash %s != challenge %s", wantChallenge, challenge)
	}

	// State must be single-use
	recReplay := httptest.NewRecorder()
	mux.ServeHTTP(recReplay, httptest.NewRequest(http.MethodGet, cbURL, nil))
	if recReplay.Code != http.StatusBadRequest {
		t.Fatalf("Expected OAuth state replay to fail with 400, got %d", recReplay.Code)
	}

	// 5. Verify /auth/session returns random crypto tokens (never sess_<email> or jwt_<email>)
	recSession2 := httptest.NewRecorder()
	mux.ServeHTTP(recSession2, reqSession)
	if recSession2.Code != http.StatusOK {
		t.Fatalf("Expected /auth/session 200, got %d", recSession2.Code)
	}
	var sessResp map[string]any
	_ = json.Unmarshal(recSession2.Body.Bytes(), &sessResp)
	if sessResp["authenticated"] != true {
		t.Fatalf("Expected authenticated: true, got %v", sessResp["authenticated"])
	}
	sessMap := sessResp["session"].(map[string]any)
	if sessMap["email"] != "pkce-user@otto.dev" {
		t.Errorf("Expected verified email pkce-user@otto.dev, got %v", sessMap["email"])
	}
	if tok, _ := sessMap["sessionToken"].(string); tok == "" || strings.Contains(tok, "pkce-user@otto.dev") || strings.HasPrefix(tok, "sess_") {
		t.Errorf("Expected cryptographic random sessionToken, got %q", tok)
	}
	if jwtStr, _ := sessMap["jwt"].(string); jwtStr == "" || strings.Contains(jwtStr, "pkce-user@otto.dev") || strings.HasPrefix(jwtStr, "jwt_") {
		t.Errorf("Expected cryptographic random jwt, got %q", jwtStr)
	}

	// 6. Signout clears session
	recSignOut := httptest.NewRecorder()
	mux.ServeHTTP(recSignOut, httptest.NewRequest(http.MethodPost, "/auth/signout", nil))
	if recSignOut.Code != http.StatusOK {
		t.Fatalf("Expected /auth/signout 200, got %d", recSignOut.Code)
	}
	if server.antigravity.Connected {
		t.Errorf("Expected Connected: false after signout")
	}
}

func TestGitAnalyzeRealRepoAndHeadlessUI(t *testing.T) {
	server, mux := setupTestServer(t)
	repoDir := initTestGitRepo(t, true)

	// Add untracked plan doc + new impl/test files
	if err := os.MkdirAll(filepath.Join(repoDir, "docs", "plans"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repoDir, "docs", "plans", "auth.md"), []byte("# Auth Plan\n- step 1\n- step 2\n"), 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(repoDir, "internal", "auth"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repoDir, "internal", "auth", "token.go"), []byte("package auth\nfunc Validate(t string) bool { return t != \"\" }\n"), 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(repoDir, "internal", "auth", "token_test.go"), []byte("package auth\nimport \"testing\"\nfunc TestValidate(t *testing.T) {}\n"), 0644); err != nil {
		t.Fatal(err)
	}

	server.mu.Lock()
	server.antigravity.WorktreePath = repoDir
	server.mu.Unlock()

	for _, method := range []string{http.MethodGet, http.MethodPost} {
		req := httptest.NewRequest(method, "/api/git/analyze", nil)
		rec := httptest.NewRecorder()
		mux.ServeHTTP(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("%s /api/git/analyze returned %d: %s", method, rec.Code, rec.Body.String())
		}
		var resp map[string]any
		if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
			t.Fatal(err)
		}
		if resp["ok"] != true {
			t.Errorf("%s /api/git/analyze expected ok=true, got %v", method, resp)
		}
		if resp["workingTreeClean"] != false {
			t.Errorf("%s /api/git/analyze expected workingTreeClean=false", method)
		}
		if diffStr, _ := resp["diff"].(string); !strings.Contains(diffStr, "internal/auth/token.go") || !strings.Contains(diffStr, "docs/plans/auth.md") {
			t.Errorf("%s /api/git/analyze missing untracked files in diff: %s", method, diffStr)
		}
		for _, key := range []string{"stagedSlices", "commits", "stagedAtomicStack", "stack", "active_stack"} {
			arr, ok := resp[key].([]any)
			if !ok || len(arr) != 2 {
				t.Errorf("%s /api/git/analyze key %q expected 2 slices (docs + coupled auth), got %v", method, key, resp[key])
			}
		}
	}

	// Headless GET / returns clean JSON status when UI assets aren't provided
	reqHeadless := httptest.NewRequest(http.MethodGet, "/", nil)
	recHeadless := httptest.NewRecorder()
	server.handleRootWithFS(nil)(recHeadless, reqHeadless)
	if recHeadless.Code != http.StatusOK {
		t.Fatalf("headless GET / returned %d", recHeadless.Code)
	}
	var headlessResp map[string]any
	if err := json.Unmarshal(recHeadless.Body.Bytes(), &headlessResp); err != nil {
		t.Fatalf("Expected clean JSON status from headless GET /, got %q: %v", recHeadless.Body.String(), err)
	}
	if headlessResp["ok"] != true || headlessResp["ui"] != "not_bundled" {
		t.Errorf("Unexpected headless root payload: %v", headlessResp)
	}

	// Configured GET / serves bundled UI HTML when dist/ is present, or headless JSON otherwise
	reqRoot := httptest.NewRequest(http.MethodGet, "/", nil)
	recRoot := httptest.NewRecorder()
	mux.ServeHTTP(recRoot, reqRoot)
	if recRoot.Code != http.StatusOK {
		t.Fatalf("GET / returned %d", recRoot.Code)
	}
	if getDistFileSystem() != nil {
		if !strings.Contains(strings.ToLower(recRoot.Body.String()), "<!doctype html>") {
			t.Errorf("Expected HTML index from bundled GET /, got %q", recRoot.Body.String())
		}
	} else {
		var rootResp map[string]any
		if err := json.Unmarshal(recRoot.Body.Bytes(), &rootResp); err != nil {
			t.Fatalf("Expected JSON from unbundled GET /, got %q: %v", recRoot.Body.String(), err)
		}
		if rootResp["ok"] != true || rootResp["ui"] != "not_bundled" {
			t.Errorf("Unexpected unbundled root payload: %v", rootResp)
		}
	}
}

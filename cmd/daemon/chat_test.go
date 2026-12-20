package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func chatRequest(t *testing.T, payload string) *httptest.ResponseRecorder {
	t.Helper()
	s := &DaemonServer{}
	return chatRequestWithServer(t, s, payload)
}

func TestChatProviderErrorMessageIsActionableAndDoesNotLeakProviderPayload(t *testing.T) {
	got := chatProviderErrorMessage("gemini", errors.New(`gemini api returned status 400: {"status":"INVALID_ARGUMENT","message":"API key not valid. Please pass a valid API key.","key":"secret-value"}`))
	if !strings.Contains(got, "Google Gemini rejected the saved API key") ||
		!strings.Contains(got, "Settings → AI providers & BYOK") || strings.Contains(got, "secret-value") {
		t.Fatalf("unexpected safe provider guidance: %q", got)
	}
	got = chatProviderErrorMessage("anthropic", errors.New("model claude-opus-4.8 not found"))
	if !strings.Contains(got, "selected Anthropic Claude model is unavailable") {
		t.Fatalf("expected model guidance, got %q", got)
	}
}

func TestChatEndpointReturnsActionableSafeProviderFailure(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1beta/models/test-model:generateContent" {
			t.Errorf("unexpected Gemini request path %q", r.URL.Path)
		}
		w.WriteHeader(http.StatusBadRequest)
		_, _ = w.Write([]byte(`{"error":{"status":"INVALID_ARGUMENT","message":"API key not valid","key":"secret-value"}}`))
	}))
	defer server.Close()
	t.Setenv("GEMINI_API_KEY", "chat-test-key")
	t.Setenv("GEMINI_MODEL", "test-model")
	s := &DaemonServer{rawLlmKeys: map[string]string{"gemini": "chat-test-key"}}
	s.mu.Lock()
	s.state.LlmKeys = map[string]string{"gemini": "chat-test-key", "gemini_url": server.URL, "gemini_model": "test-model"}
	s.mu.Unlock()
	w := chatRequestWithServer(t, s, `{"provider":"gemini","messages":[{"role":"user","content":"test request"}]}`)
	var response map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &response); err != nil {
		t.Fatalf("decode chat error response: %v", err)
	}
	message, _ := response["error"].(string)
	if w.Code != http.StatusBadGateway || !strings.Contains(message, "Google Gemini rejected the saved API key") || strings.Contains(message, "secret-value") {
		t.Fatalf("unexpected chat failure response: HTTP %d %s", w.Code, w.Body.String())
	}
}

func chatRequestWithServer(t *testing.T, s *DaemonServer, payload string) *httptest.ResponseRecorder {
	t.Helper()
	s.SetNonce("chat-test")
	mux := http.NewServeMux()
	s.RegisterIntegrationEndpoints(mux)
	req := httptest.NewRequest(http.MethodPost, "/api/llm/chat", strings.NewReader(payload))
	req.Header.Set("X-Otto-Nonce", "chat-test")
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	return w
}

func TestClaudeCodeCliChatEndpoint(t *testing.T) {
	t.Setenv("ANTHROPIC_API_KEY", "")
	s := &DaemonServer{
		linkedAgents: []AgentAccountBinding{{
			AgentID: "claude", Name: "Claude Code", Installed: true,
			BinaryPath:   `C:\Users\test\.local\bin\claude.exe`,
			AccountEmail: "claude-user@example.test", EmailMatched: true,
			Connected: true, Model: "claude-code-cli",
		}},
		cliHarnessRunner: func(_ context.Context, agentID, _, _, prompt string) (string, error) {
			if agentID != "claude" || !strings.Contains(prompt, "Reply with only the remembered word") {
				t.Fatalf("unexpected CLI prompt for %q: %q", agentID, prompt)
			}
			return "café42", nil
		},
	}
	w := chatRequestWithServer(t, s, strings.Replace(chatPayload, `"anthropic"`, `"claude"`, 1))
	var reply struct{ Provider, Content string }
	if w.Code != http.StatusOK || json.Unmarshal(w.Body.Bytes(), &reply) != nil || reply.Provider != "claude" || reply.Content != "café42" {
		t.Fatalf("unexpected Claude Code CLI chat response (HTTP %d): %s", w.Code, w.Body.String())
	}
}

func TestGoogleAntigravityCliChatEndpoint(t *testing.T) {
	s := &DaemonServer{
		antigravity: AntigravitySession{
			Connected: true,
			User:      GoogleUserProfile{Email: "google-user@example.test", AuthProvider: "google"},
		},
		linkedAgents: []AgentAccountBinding{{
			AgentID: "antigravity", Name: "Google Antigravity", Installed: true,
			BinaryPath: `C:\Users\test\.gemini\bin\agy.exe`, Model: "gemini-3.8-flash",
		}},
		cliHarnessRunner: func(_ context.Context, agentID, _, cwd, prompt string) (string, error) {
			if cwd != "" {
				t.Fatalf("expected empty test workspace, got %q", cwd)
			}
			if agentID != "antigravity" || !strings.Contains(prompt, "Reply with only the remembered word") {
				t.Fatalf("unexpected CLI prompt for %q: %q", agentID, prompt)
			}
			return "café42", nil
		},
	}
	w := chatRequestWithServer(t, s, strings.Replace(chatPayload, `"anthropic"`, `"antigravity"`, 1))
	var reply struct{ Provider, Content string }
	if w.Code != http.StatusOK || json.Unmarshal(w.Body.Bytes(), &reply) != nil || reply.Provider != "antigravity" || reply.Content != "café42" {
		t.Fatalf("unexpected Google Antigravity CLI chat response (HTTP %d): %s", w.Code, w.Body.String())
	}
}

func TestGoogleAntigravityCliChatStreamsTextToClient(t *testing.T) {
	s := &DaemonServer{
		antigravity: AntigravitySession{
			Connected: true,
			User:      GoogleUserProfile{Email: "google-user@example.test", AuthProvider: "google"},
		},
		linkedAgents: []AgentAccountBinding{{
			AgentID: "antigravity", Name: "Google Antigravity", Installed: true,
			BinaryPath: `C:\\Users\\test\\.gemini\\bin\\agy.exe`, Model: "gemini-3.8-flash",
		}},
		cliHarnessStreamRunner: func(_ context.Context, _, _, _ string, onDelta func(string) error) (string, error) {
			for _, delta := range []string{"Streaming ", "reply."} {
				if err := onDelta(delta); err != nil {
					return "", err
				}
			}
			return "Streaming reply.", nil
		},
	}
	s.SetNonce("chat-test")
	mux := http.NewServeMux()
	s.RegisterIntegrationEndpoints(mux)
	req := httptest.NewRequest(http.MethodPost, "/api/llm/chat", strings.NewReader(strings.Replace(chatPayload, `"anthropic"`, `"antigravity"`, 1)))
	req.Header.Set("X-Otto-Nonce", "chat-test")
	req.Header.Set("Accept", "application/x-ndjson")
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("streaming chat returned HTTP %d: %s", w.Code, w.Body.String())
	}
	var deltas strings.Builder
	done := false
	for _, line := range strings.Split(strings.TrimSpace(w.Body.String()), "\n") {
		var event map[string]any
		if err := json.Unmarshal([]byte(line), &event); err != nil {
			t.Fatalf("invalid NDJSON event %q: %v", line, err)
		}
		if delta, ok := event["delta"].(string); ok {
			deltas.WriteString(delta)
		}
		done = done || event["done"] == true
	}
	if deltas.String() != "Streaming reply." || !done {
		t.Fatalf("streamed chat deltas = %q, done = %v; response: %s", deltas.String(), done, w.Body.String())
	}
}

func TestChatRejectsInvalidMessages(t *testing.T) {
	for _, messages := range []string{"[]", `[{"role":"assistant","content":"hello"}]`, `[{"role":"system","content":"hi"},{"role":"user","content":"hello"}]`, `[{"role":"user","content":"  "}]`} {
		w := chatRequest(t, `{"provider":"gemini","messages":`+messages+"}")
		if w.Code != http.StatusBadRequest {
			t.Errorf("%s: got %d", messages, w.Code)
		}
	}
}

const chatPayload = `{"provider":"anthropic","messages":[{"role":"user","content":"Remember the word café."},{"role":"assistant","content":"OK."},{"role":"user","content":"Reply with only the remembered word followed by the sum of 17 and 25, without spaces."}]}`

func checkChatReply(t *testing.T) {
	t.Helper()
	w := chatRequest(t, chatPayload)
	var reply struct{ Provider, Content string }
	if w.Code != http.StatusOK || json.Unmarshal(w.Body.Bytes(), &reply) != nil || reply.Provider != "anthropic" || !strings.Contains(reply.Content, "café42") {
		t.Fatalf("unexpected chat response (HTTP %d)", w.Code)
	}
}

func TestClaudeChatEndpoint(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "POST" || r.URL.Path != "/proxy/v1/messages" || r.Header.Get("x-api-key") != "test-key" {
			t.Error("wrong provider endpoint or header")
			w.WriteHeader(400)
			return
		}
		var request struct {
			Model    string
			Messages []struct{ Role, Content string }
		}
		if json.NewDecoder(r.Body).Decode(&request) != nil || request.Model != "test-model" || len(request.Messages) != 3 || request.Messages[1].Role != "assistant" || request.Messages[0].Content != "Remember the word café." {
			t.Error("unexpected conversation")
			w.WriteHeader(400)
			return
		}
		w.Write([]byte(`{"content":[{"type":"text","text":"café42"}]}`))
	}))
	defer server.Close()
	t.Setenv("ANTHROPIC_API_KEY", "test-key")
	t.Setenv("ANTHROPIC_MODEL", "test-model")
	for _, suffix := range []string{"/proxy", "/proxy/v1/"} {
		t.Setenv("ANTHROPIC_BASE_URL", server.URL+suffix)
		checkChatReply(t)
	}
}

func TestLiveClaudeChat(t *testing.T) {
	if os.Getenv("OTTO_TEST_LIVE_CLAUDE") != "1" {
		t.Skip("opt in with OTTO_TEST_LIVE_CLAUDE=1 and Anthropic settings")
	}
	checkChatReply(t)
}

func TestLiveCodexChat(t *testing.T) {
	if os.Getenv("OTTO_TEST_LIVE_CODEX") != "1" {
		t.Skip("opt in with OTTO_TEST_LIVE_CODEX=1 and sign in to Codex using ChatGPT")
	}
	w := chatRequest(t, strings.Replace(chatPayload, "anthropic", "codex-chatgpt", 1))
	var reply struct{ Provider, Content string }
	if w.Code != http.StatusOK || json.Unmarshal(w.Body.Bytes(), &reply) != nil || reply.Provider != "codex-chatgpt" || !strings.Contains(reply.Content, "café42") {
		t.Fatalf("unexpected Codex chat response (HTTP %d)", w.Code)
	}
}

package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func chatRequest(t *testing.T, payload string) *httptest.ResponseRecorder {
	t.Helper()
	s := &DaemonServer{}
	s.SetNonce("chat-test")
	mux := http.NewServeMux()
	s.RegisterIntegrationEndpoints(mux)
	req := httptest.NewRequest(http.MethodPost, "/api/llm/chat", strings.NewReader(payload))
	req.Header.Set("X-Otto-Nonce", "chat-test")
	w := httptest.NewRecorder()
	mux.ServeHTTP(w, req)
	return w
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

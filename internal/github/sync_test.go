package github

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestCreateStackedPRSendsDraftAndParsesResult(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.URL.Path != "/repos/acme/otto/pulls" {
			t.Fatalf("unexpected request: %s %s", r.Method, r.URL)
		}
		if got := r.Header.Get("Authorization"); got != "Bearer test-token" {
			t.Fatalf("authorization header = %q", got)
		}
		var payload map[string]any
		if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
			t.Fatal(err)
		}
		if payload["draft"] != true || payload["head"] != "otto/commit-abc" || payload["base"] != "main" {
			t.Fatalf("unexpected create payload: %#v", payload)
		}
		w.WriteHeader(http.StatusCreated)
		_, _ = w.Write([]byte(`{"id":7,"number":42,"title":"feat: add parser","body":"Details","state":"open","draft":true,"html_url":"https://github.com/acme/otto/pull/42","head":{"ref":"otto/commit-abc"},"base":{"ref":"main"}}`))
	}))
	defer server.Close()

	client := NewSyncClient("test-token", "acme", "otto")
	client.baseURL = server.URL
	pr, err := client.CreateStackedPR(context.Background(), "feat: add parser", "Details", "otto/commit-abc", "main", true)
	if err != nil {
		t.Fatal(err)
	}
	if pr.Number != 42 || !pr.IsDraft || pr.State != "open" || pr.HeadRef != "otto/commit-abc" || pr.BaseRef != "main" {
		t.Fatalf("unexpected pull request: %+v", pr)
	}
}

func TestFindOpenPRByHeadEncodesHeadAndReturnsMatchingBase(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet || r.URL.Path != "/repos/acme/otto/pulls" {
			t.Fatalf("unexpected request: %s %s", r.Method, r.URL)
		}
		if got := r.URL.Query().Get("head"); got != "acme:otto/commit-abc" {
			t.Fatalf("head query = %q", got)
		}
		if r.URL.Query().Get("state") != "open" {
			t.Fatalf("state query = %q", r.URL.Query().Get("state"))
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`[{"number":42,"title":"feat: add parser","state":"open","draft":true,"html_url":"https://github.com/acme/otto/pull/42","head":{"ref":"otto/commit-abc"},"base":{"ref":"main"}}]`))
	}))
	defer server.Close()

	client := NewSyncClient("test-token", "acme", "otto")
	client.baseURL = server.URL
	pr, err := client.FindOpenPRByHead(context.Background(), "otto/commit-abc")
	if err != nil {
		t.Fatal(err)
	}
	if pr == nil || pr.Number != 42 || !pr.IsDraft || pr.HeadRef != "otto/commit-abc" || pr.BaseRef != "main" {
		t.Fatalf("unexpected pull request: %+v", pr)
	}
}

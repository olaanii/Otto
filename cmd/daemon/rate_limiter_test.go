package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestRateLimiterTokenBucketRefillAndIsolation(t *testing.T) {
	now := time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC)
	rl := newRateLimiterWithClock(2, 3, func() time.Time { return now })

	// Burst of 3 requests should pass immediately for IP-A.
	for i := 0; i < 3; i++ {
		allowed, retry := rl.Allow("127.0.0.1")
		if !allowed || retry != 0 {
			t.Fatalf("request %d for 127.0.0.1 expected allowed, got (%v, %v)", i+1, allowed, retry)
		}
	}

	// 4th request from IP-A must be denied with >= 1s Retry-After.
	allowed, retry := rl.Allow("127.0.0.1")
	if allowed {
		t.Fatal("expected 4th request beyond burst to be rate-limited")
	}
	if retry < time.Second {
		t.Fatalf("expected retryAfter >= 1s, got %v", retry)
	}

	// Independent IP-B must still have full burst capacity.
	if okB, _ := rl.Allow("10.0.0.2"); !okB {
		t.Fatal("expected separate client IP bucket to remain unaffected")
	}

	// Advancing clock by 500ms at 2 tokens/sec refills 1 token.
	now = now.Add(500 * time.Millisecond)
	if okRefill, _ := rl.Allow("127.0.0.1"); !okRefill {
		t.Fatal("expected refilled token after 500ms")
	}

	// Advancing clock past 10m cleans up stale buckets without error.
	now = now.Add(11 * time.Minute)
	if okFresh, _ := rl.Allow("10.0.0.3"); !okFresh {
		t.Fatal("expected new IP to succeed after cleanup")
	}
	rl.mu.Lock()
	_, staleExists := rl.buckets["10.0.0.2"]
	rl.mu.Unlock()
	if staleExists {
		t.Fatal("expected stale bucket 10.0.0.2 to be evicted on cleanup")
	}
}

func TestRateLimiterMiddlewareSensitiveRoutes(t *testing.T) {
	now := time.Date(2026, 11, 30, 12, 0, 0, 0, time.UTC)
	rl := newRateLimiterWithClock(1, 2, func() time.Time { return now })

	okHandler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"ok":true}`))
	})
	wrapped := rl.Middleware(okHandler)

	sensitivePaths := []string{
		"/api/git/analyze",
		"/api/llm/test-connection",
		"/api/ai/refine-stack",
		"/auth/login",
		"/llm/commit-message",
	}

	for _, p := range sensitivePaths {
		t.Run("throttles_"+p, func(t *testing.T) {
			localRL := newRateLimiterWithClock(1, 2, func() time.Time { return now })
			h := localRL.Middleware(okHandler)

			for i := 0; i < 2; i++ {
				req := httptest.NewRequest(http.MethodPost, p, nil)
				req.RemoteAddr = "127.0.0.1:50001"
				rec := httptest.NewRecorder()
				h.ServeHTTP(rec, req)
				if rec.Code != http.StatusOK {
					t.Fatalf("burst request %d to %s got %d, want 200", i+1, p, rec.Code)
				}
			}

			reqBlocked := httptest.NewRequest(http.MethodPost, p, nil)
			reqBlocked.RemoteAddr = "127.0.0.1:50001"
			recBlocked := httptest.NewRecorder()
			h.ServeHTTP(recBlocked, reqBlocked)
			if recBlocked.Code != http.StatusTooManyRequests {
				t.Fatalf("expected 429 on %s, got %d", p, recBlocked.Code)
			}
			if recBlocked.Header().Get("Retry-After") == "" {
				t.Fatalf("expected Retry-After header on 429 response for %s", p)
			}
			var body map[string]any
			if err := json.Unmarshal(recBlocked.Body.Bytes(), &body); err != nil {
				t.Fatalf("failed to decode 429 JSON: %v", err)
			}
			if body["ok"] != false {
				t.Fatalf("expected ok=false on 429 response, got %v", body)
			}
		})
	}

	// Non-sensitive routes and OPTIONS preflight must never be throttled.
	for i := 0; i < 10; i++ {
		reqState := httptest.NewRequest(http.MethodGet, "/api/state", nil)
		reqState.RemoteAddr = "127.0.0.1:50002"
		recState := httptest.NewRecorder()
		wrapped.ServeHTTP(recState, reqState)
		if recState.Code != http.StatusOK {
			t.Fatalf("non-sensitive route /api/state was throttled on attempt %d: %d", i+1, recState.Code)
		}

		reqOpts := httptest.NewRequest(http.MethodOptions, "/api/git/analyze", nil)
		reqOpts.RemoteAddr = "127.0.0.1:50002"
		recOpts := httptest.NewRecorder()
		wrapped.ServeHTTP(recOpts, reqOpts)
		if recOpts.Code != http.StatusOK {
			t.Fatalf("OPTIONS preflight was throttled on attempt %d: %d", i+1, recOpts.Code)
		}
	}
}

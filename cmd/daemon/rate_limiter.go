package main

import (
	"encoding/json"
	"math"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

type rateLimitBucket struct {
	tokens     float64
	lastRefill time.Time
}

// RateLimiter enforces per-IP token-bucket rate limits for sensitive daemon endpoints.
type RateLimiter struct {
	mu          sync.Mutex
	buckets     map[string]*rateLimitBucket
	rate        float64
	burst       float64
	lastCleanup time.Time
	nowFn       func() time.Time
}

// NewRateLimiter constructs a token-bucket rate limiter with steady refill rate/sec and burst capacity.
func NewRateLimiter(ratePerSec, burst float64) *RateLimiter {
	return newRateLimiterWithClock(ratePerSec, burst, time.Now)
}

func newRateLimiterWithClock(ratePerSec, burst float64, nowFn func() time.Time) *RateLimiter {
	if ratePerSec <= 0 {
		ratePerSec = 15
	}
	if burst <= 0 {
		burst = 30
	}
	if nowFn == nil {
		nowFn = time.Now
	}
	return &RateLimiter{
		buckets:     make(map[string]*rateLimitBucket),
		rate:        ratePerSec,
		burst:       burst,
		lastCleanup: nowFn(),
		nowFn:       nowFn,
	}
}

// Allow checks whether the client IP has sufficient tokens and consumes one token if allowed.
func (l *RateLimiter) Allow(ip string) (bool, time.Duration) {
	return l.allowAt(ip, l.nowFn())
}

func (l *RateLimiter) allowAt(ip string, now time.Time) (bool, time.Duration) {
	if ip == "" {
		ip = "unknown"
	}
	l.mu.Lock()
	defer l.mu.Unlock()

	if now.Sub(l.lastCleanup) > 5*time.Minute {
		for k, b := range l.buckets {
			if now.Sub(b.lastRefill) > 10*time.Minute {
				delete(l.buckets, k)
			}
		}
		l.lastCleanup = now
	}

	b, ok := l.buckets[ip]
	if !ok {
		b = &rateLimitBucket{
			tokens:     l.burst,
			lastRefill: now,
		}
		l.buckets[ip] = b
	} else {
		elapsed := now.Sub(b.lastRefill).Seconds()
		if elapsed > 0 {
			b.tokens = math.Min(l.burst, b.tokens+elapsed*l.rate)
			b.lastRefill = now
		}
	}

	if b.tokens >= 1.0 {
		b.tokens -= 1.0
		return true, 0
	}

	needed := (1.0 - b.tokens) / l.rate
	retryAfter := time.Duration(math.Ceil(needed * float64(time.Second)))
	if retryAfter < time.Second {
		retryAfter = time.Second
	}
	return false, retryAfter
}

func isSensitiveRateLimitedPath(reqPath string) bool {
	return strings.HasPrefix(reqPath, "/api/git/") ||
		strings.HasPrefix(reqPath, "/api/llm/") ||
		strings.HasPrefix(reqPath, "/api/ai/") ||
		strings.HasPrefix(reqPath, "/auth/") ||
		reqPath == "/llm/commit-message"
}

func extractClientIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(strings.TrimSpace(r.RemoteAddr))
	if err == nil && host != "" {
		return host
	}
	if addr := strings.TrimSpace(r.RemoteAddr); addr != "" {
		return addr
	}
	return "unknown"
}

// Middleware wraps an http.Handler to enforce per-IP rate limiting on sensitive routes.
func (l *RateLimiter) Middleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if l == nil || r.Method == http.MethodOptions || !isSensitiveRateLimitedPath(r.URL.Path) {
			next.ServeHTTP(w, r)
			return
		}

		allowed, retryAfter := l.Allow(extractClientIP(r))
		if !allowed {
			retrySecs := int(math.Ceil(retryAfter.Seconds()))
			if retrySecs < 1 {
				retrySecs = 1
			}
			w.Header().Set("Retry-After", strconv.Itoa(retrySecs))
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusTooManyRequests)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"ok":     false,
				"error":  "Rate limit exceeded; please retry shortly",
				"status": http.StatusTooManyRequests,
			})
			return
		}

		next.ServeHTTP(w, r)
	})
}

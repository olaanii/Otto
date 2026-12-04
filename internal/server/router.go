package server

import (
	"compress/gzip"
	"encoding/json"
	"io"
	"math"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/otto-git/otto/internal/auth"
	"github.com/otto-git/otto/internal/git"
	"github.com/otto-git/otto/internal/github"
	"github.com/otto-git/otto/internal/llm"
)

// Server encapsulates HTTP routes, dependencies, and middleware for the Otto daemon.
type Server struct {
	gitExec         *git.Executor
	watcher         *git.Watcher
	llmGateway      *llm.Gateway
	githubClient    *github.SyncClient
	eventBroker     *EventBroker
	stateStore      *StateStore
	clerkMiddleware *auth.ClerkMiddleware
	handler         http.Handler
}

// ServerConfig configures Server creation.
type ServerConfig struct {
	RepoDir         string
	GitExec         *git.Executor
	Watcher         *git.Watcher
	LLMGateway      *llm.Gateway
	GitHubClient    *github.SyncClient
	ClerkMiddleware *auth.ClerkMiddleware
}

// NewServer constructs the complete Server with all handlers and middlewares attached.
func NewServer(cfg ServerConfig) *Server {
	s := &Server{
		gitExec:         cfg.GitExec,
		watcher:         cfg.Watcher,
		llmGateway:      cfg.LLMGateway,
		githubClient:    cfg.GitHubClient,
		eventBroker:     NewEventBroker(),
		stateStore:      NewStateStore(cfg.RepoDir),
		clerkMiddleware: cfg.ClerkMiddleware,
	}

	mux := http.NewServeMux()

	// Public health endpoints
	mux.HandleFunc("GET /api/health", s.handleHealth)
	mux.HandleFunc("GET /healthz", s.handleHealth)

	// State endpoints
	mux.HandleFunc("GET /api/state", s.HandleGetState)
	mux.HandleFunc("POST /api/state", s.HandleUpdateState)
	mux.HandleFunc("POST /api/reset", s.HandleResetState)

	// Git operations
	mux.HandleFunc("POST /api/git/analyze", s.HandleGitAnalyze)
	mux.HandleFunc("POST /api/git/split", s.HandleGitSplit)
	mux.HandleFunc("POST /api/git/rebase", s.HandleGitRebase)
	mux.HandleFunc("POST /api/git/push-stack", s.HandleGitPushStack)

	// AI Refinement
	mux.HandleFunc("POST /api/ai/refine-stack", s.HandleAIRefineStack)

	// Server-Sent Events stream
	mux.HandleFunc("GET /api/events", s.eventBroker.HandleEvents)

	// LLM Providers status
	mux.HandleFunc("GET /api/llm/providers", s.HandleGetProviders)

	// Pipe watcher file change events into SSE broker
	if s.watcher != nil {
		go func() {
			for ev := range s.watcher.Events() {
				s.eventBroker.Broadcast("file_changed", ev)
			}
		}()
	}

	// Middleware chain: CORS -> Compression -> Rate Limit -> Clerk Auth -> Router
	limiter := newIPRateLimiter(10, 20)
	var rootHandler http.Handler = mux

	if s.clerkMiddleware != nil {
		rootHandler = s.clerkMiddleware.Middleware(rootHandler)
	}

	rootHandler = rateLimitMiddleware(limiter, rootHandler)
	rootHandler = gzipMiddleware(rootHandler)
	rootHandler = corsMiddleware(rootHandler)

	s.handler = rootHandler
	return s
}

// ServeHTTP satisfies http.Handler interface.
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	s.handler.ServeHTTP(w, r)
}

// Close cleans up server resources and brokers.
func (s *Server) Close() {
	if s.eventBroker != nil {
		s.eventBroker.Close()
	}
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"status":    "healthy",
		"service":   "otto-daemon",
		"version":   "1.0.0",
		"timestamp": time.Now().UTC().Format(time.RFC3339),
	})
}

// isAllowedOrigin restricts CORS to local loopback origins and native IDE/desktop webviews.
func isAllowedOrigin(origin string) bool {
	u, err := url.Parse(origin)
	if err != nil || u.User != nil || u.Path != "" || u.RawQuery != "" || u.Fragment != "" {
		return false
	}

	switch strings.ToLower(u.Scheme) {
	case "http":
		host := strings.ToLower(u.Hostname())
		if host != "localhost" && host != "127.0.0.1" && host != "::1" {
			return false
		}
		if port := u.Port(); port != "" {
			p, err := strconv.Atoi(port)
			if err != nil || p < 1 || p > 65535 {
				return false
			}
		}
		return true
	case "tauri":
		return strings.EqualFold(u.Hostname(), "localhost") && u.Port() == ""
	case "vscode-webview":
		return u.Host != ""
	default:
		return false
	}
}

// corsMiddleware restricts browser origins to loopback/webview allowlists and echoes allowed Origin with Vary: Origin.
func corsMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Add("Vary", "Origin")

		origin := strings.TrimSpace(r.Header.Get("Origin"))
		if origin != "" {
			if !isAllowedOrigin(origin) {
				writeJSONError(w, http.StatusForbidden, "Origin not allowed")
				return
			}
			w.Header().Set("Access-Control-Allow-Origin", origin)
			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
			w.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type, Accept, X-Requested-With, Origin")
			w.Header().Set("Access-Control-Max-Age", "86400")
		}

		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}

		next.ServeHTTP(w, r)
	})
}

type tokenBucket struct {
	tokens     float64
	lastRefill time.Time
}

type ipRateLimiter struct {
	mu          sync.Mutex
	buckets     map[string]*tokenBucket
	rate        float64
	burst       float64
	lastCleanup time.Time
}

func newIPRateLimiter(ratePerSec, burst float64) *ipRateLimiter {
	return &ipRateLimiter{
		buckets:     make(map[string]*tokenBucket),
		rate:        ratePerSec,
		burst:       burst,
		lastCleanup: time.Now(),
	}
}

func (l *ipRateLimiter) allow(ip string, now time.Time) (bool, time.Duration) {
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

	bucket, ok := l.buckets[ip]
	if !ok {
		bucket = &tokenBucket{
			tokens:     l.burst,
			lastRefill: now,
		}
		l.buckets[ip] = bucket
	} else {
		elapsed := now.Sub(bucket.lastRefill).Seconds()
		if elapsed > 0 {
			bucket.tokens = math.Min(l.burst, bucket.tokens+elapsed*l.rate)
			bucket.lastRefill = now
		}
	}

	if bucket.tokens >= 1.0 {
		bucket.tokens -= 1.0
		return true, 0
	}

	needed := (1.0 - bucket.tokens) / l.rate
	retryAfter := time.Duration(math.Ceil(needed * float64(time.Second)))
	if retryAfter < time.Second {
		retryAfter = time.Second
	}
	return false, retryAfter
}

func isRateLimitedPath(path string) bool {
	return strings.HasPrefix(path, "/api/git/") ||
		strings.HasPrefix(path, "/api/ai/") ||
		strings.HasPrefix(path, "/api/llm/")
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

func rateLimitMiddleware(limiter *ipRateLimiter, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if limiter == nil || r.Method == http.MethodOptions || !isRateLimitedPath(r.URL.Path) {
			next.ServeHTTP(w, r)
			return
		}

		ip := extractClientIP(r)
		allowed, retryAfter := limiter.allow(ip, time.Now())
		if !allowed {
			retrySecs := int(math.Ceil(retryAfter.Seconds()))
			if retrySecs < 1 {
				retrySecs = 1
			}
			w.Header().Set("Retry-After", strconv.Itoa(retrySecs))
			writeJSONError(w, http.StatusTooManyRequests, "Rate limit exceeded; please retry shortly")
			return
		}

		next.ServeHTTP(w, r)
	})
}

var gzipWriterPool = sync.Pool{
	New: func() any {
		return gzip.NewWriter(io.Discard)
	},
}

type gzipResponseWriter struct {
	http.ResponseWriter
	gz          *gzip.Writer
	wroteHeader bool
	decided     bool
	useGzip     bool
}

// Unwrap exposes the underlying ResponseWriter for http.ResponseController.
func (g *gzipResponseWriter) Unwrap() http.ResponseWriter {
	return g.ResponseWriter
}

func (g *gzipResponseWriter) shouldSkipGzip(statusCode int) bool {
	if statusCode == http.StatusNoContent ||
		statusCode == http.StatusNotModified ||
		(statusCode >= 100 && statusCode < 200) {
		return true
	}
	ct := strings.ToLower(g.Header().Get("Content-Type"))
	if strings.Contains(ct, "text/event-stream") {
		return true
	}
	if g.Header().Get("Content-Encoding") != "" {
		return true
	}
	return false
}

func (g *gzipResponseWriter) initDecision(statusCode int) {
	if g.decided {
		return
	}
	g.decided = true
	if g.shouldSkipGzip(statusCode) {
		g.useGzip = false
		return
	}

	g.useGzip = true
	g.Header().Set("Content-Encoding", "gzip")
	g.Header().Add("Vary", "Accept-Encoding")
	g.Header().Del("Content-Length")

	gz := gzipWriterPool.Get().(*gzip.Writer)
	gz.Reset(g.ResponseWriter)
	g.gz = gz
}

func (g *gzipResponseWriter) WriteHeader(statusCode int) {
	if g.wroteHeader {
		return
	}
	g.wroteHeader = true
	g.initDecision(statusCode)
	g.ResponseWriter.WriteHeader(statusCode)
}

func (g *gzipResponseWriter) Write(b []byte) (int, error) {
	if !g.wroteHeader {
		g.WriteHeader(http.StatusOK)
	}
	if g.useGzip && g.gz != nil {
		return g.gz.Write(b)
	}
	return g.ResponseWriter.Write(b)
}

// Flush satisfies http.Flusher, flushing buffered gzip data before flushing the underlying writer.
func (g *gzipResponseWriter) Flush() {
	if g.useGzip && g.gz != nil {
		_ = g.gz.Flush()
	}
	if f, ok := g.ResponseWriter.(http.Flusher); ok {
		f.Flush()
	}
}

func (g *gzipResponseWriter) Close() {
	if g.gz != nil {
		_ = g.gz.Flush()
		_ = g.gz.Close()
		g.gz.Reset(io.Discard)
		gzipWriterPool.Put(g.gz)
		g.gz = nil
	}
}

// gzipMiddleware compresses eligible responses if client supports gzip, skipping SSE streams and 204 responses.
func gzipMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/events" ||
			strings.Contains(strings.ToLower(r.Header.Get("Accept")), "text/event-stream") ||
			!strings.Contains(strings.ToLower(r.Header.Get("Accept-Encoding")), "gzip") {
			next.ServeHTTP(w, r)
			return
		}

		gzw := &gzipResponseWriter{ResponseWriter: w}
		defer gzw.Close()
		next.ServeHTTP(gzw, r)
	})
}

func writeJSON(w http.ResponseWriter, status int, data any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(data)
}

func writeJSONError(w http.ResponseWriter, status int, message string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{
		"error":     message,
		"status":    status,
		"timestamp": time.Now().UnixMilli(),
	})
}

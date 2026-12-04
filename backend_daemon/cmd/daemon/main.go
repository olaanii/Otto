package main

import (
	"context"
	"errors"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"time"

	"github.com/otto-git/otto/internal/auth"
	"github.com/otto-git/otto/internal/config"
	"github.com/otto-git/otto/internal/git"
	"github.com/otto-git/otto/internal/github"
	"github.com/otto-git/otto/internal/llm"
	"github.com/otto-git/otto/internal/server"
)

func main() {
	log.Println("ðŸš€ Initializing Otto High-Performance Backend Daemon...")

	// Load fail-closed runtime config (default port 3000 aligned across daemon/IDE/Flutter clients).
	cfg := config.LoadConfig()

	repoPath := os.Getenv("REPO_PATH")
	if repoPath == "" {
		cwd, err := os.Getwd()
		if err != nil {
			log.Fatalf("Failed to detect working directory: %v", err)
		}
		repoPath = cwd
	}

	absRepoPath, err := filepath.Abs(repoPath)
	if err != nil {
		log.Fatalf("Invalid repository path %q: %v", repoPath, err)
	}

	log.Printf("ðŸ“‚ Monitored repository: %s", absRepoPath)

	// 1. Initialize Git Executor
	gitExec := git.NewExecutor(absRepoPath)
	if !gitExec.IsGitRepo(context.Background()) {
		log.Printf("âš ï¸ Warning: %s is not currently an initialized git repository; running in standby mode", absRepoPath)
	} else {
		branch, _ := gitExec.CurrentBranch(context.Background())
		log.Printf("ðŸŒ¿ Active git branch: %s", branch)
	}

	// 2. Initialize File System Watcher with 30ms debounce
	watcher, err := git.NewWatcher(absRepoPath)
	if err != nil {
		log.Printf("âš ï¸ Could not start filesystem watcher on %s: %v", absRepoPath, err)
	} else {
		log.Println("ðŸ‘€ Debounced file system watcher active (30ms debounce window)")
	}

	// 3. Initialize Clerk JWT Authentication Middleware (fail-closed unless explicitly opted in)
	clerkMiddleware := auth.NewClerkMiddleware(auth.ClerkConfig{
		SecretKey: cfg.ClerkSecretKey,
		JWKSURL:   cfg.ClerkJWKSURL,
		DevMode:   cfg.DevMode,
	})
	if cfg.ClerkSecretKey != "" {
		log.Println("ðŸ” Clerk Auth: running in Production Mode (strict JWT / JWKS verification)")
	} else if cfg.DevMode {
		log.Println("âš ï¸ Clerk Auth: running in explicit Local/Dev Mode (OTTO_ALLOW_INSECURE_DEV=true or OTTO_LOCAL_FIRST=true)")
	} else {
		log.Println("ðŸ”’ Clerk Auth: FAIL-CLOSED mode (CLERK_SECRET_KEY unset and dev opt-in not enabled; protected endpoints require auth)")
	}

	// 4. Initialize Multi-Model LLM Gateway
	gateway := llm.NewGateway()
	gateway.RegisterProvider(llm.NewGeminiProvider("", "gemini-3.8-flash"))
	gateway.RegisterProvider(llm.NewClaudeProvider("", "claude-3-5-sonnet-20241022"))
	gateway.RegisterProvider(llm.NewOpenAIProvider("", "", "gpt-4o"))
	gateway.RegisterProvider(llm.NewOllamaProvider("", "qwen2.5-coder"))
	gateway.RegisterProvider(llm.NewLMStudioProvider("", "local-model"))
	log.Println("ðŸ§  Multi-model LLM Gateway initialized (Gemini, Claude, OpenAI, Ollama, LM Studio)")

	// 5. Initialize GitHub Sync Client
	githubToken := os.Getenv("GITHUB_TOKEN")
	githubOwner := os.Getenv("GITHUB_OWNER")
	githubRepo := os.Getenv("GITHUB_REPO")
	var ghClient *github.SyncClient
	if githubToken != "" {
		ghClient = github.NewSyncClient(githubToken, githubOwner, githubRepo)
		log.Printf("ðŸ™ GitHub client configured for repo %s/%s", githubOwner, githubRepo)
	}

	// 6. Initialize HTTP Router
	srvHandler := server.NewServer(server.ServerConfig{
		RepoDir:         absRepoPath,
		GitExec:         gitExec,
		Watcher:         watcher,
		LLMGateway:      gateway,
		GitHubClient:    ghClient,
		ClerkMiddleware: clerkMiddleware,
	})

	listenAddr := net.JoinHostPort(cfg.Host, strconv.Itoa(cfg.Port))
	httpServer := &http.Server{
		Addr:              listenAddr,
		Handler:           srvHandler,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
	}

	// Start server in background goroutine
	go func() {
		log.Printf("âœ¨ Otto daemon listening on http://%s", listenAddr)
		log.Printf("ðŸ“¡ Real-time SSE stream available at http://%s/api/events", listenAddr)
		if err := httpServer.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Fatalf("HTTP server fatal error: %v", err)
		}
	}()

	// 7. Handle Graceful Shutdown (cross-platform os.Interrupt works on Windows and Unix)
	quit := make(chan os.Signal, 1)
	signal.Notify(quit, os.Interrupt)
	sig := <-quit
	log.Printf("ðŸ›‘ Received shutdown signal (%s), terminating gracefully...", sig)

	shutdownCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	if err := httpServer.Shutdown(shutdownCtx); err != nil {
		log.Printf("Error during HTTP server shutdown: %v", err)
	}

	if watcher != nil {
		_ = watcher.Close()
	}

	srvHandler.Close()
	log.Println("ðŸ‘‹ Otto daemon shutdown completed successfully")
}

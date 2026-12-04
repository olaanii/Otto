package config

import (
	"os"
	"strconv"
	"strings"
)

// DefaultPort aligns the backend daemon with the Flutter frontend, IDE extension,
// and Otto agent notification rules (all expect http://localhost:3000 by default).
const DefaultPort = 3000

// DefaultHost binds strictly to IPv4 loopback to prevent unintended LAN exposure.
const DefaultHost = "127.0.0.1"

type Config struct {
	Host                string
	Port                int
	RepoPath            string
	ClerkSecretKey      string
	ClerkPublishableKey string
	ClerkJWKSURL        string
	DevMode             bool
	GeminiApiKey        string
	AnthropicApiKey     string
	OpenAiApiKey        string
	OllamaURL           string
	LmStudioURL         string
	MaxLocDefault       int
	BaseBranch          string
}

func isEnvTrue(key string) bool {
	return strings.EqualFold(strings.TrimSpace(os.Getenv(key)), "true")
}

func LoadConfig() *Config {
	host := strings.TrimSpace(os.Getenv("HOST"))
	if host == "" {
		host = DefaultHost
	}

	port := DefaultPort
	if pStr := strings.TrimSpace(os.Getenv("PORT")); pStr != "" {
		if p, err := strconv.Atoi(pStr); err == nil && p >= 1 && p <= 65535 {
			port = p
		}
	}

	repoPath := os.Getenv("REPO_PATH")
	if repoPath == "" {
		repoPath = "."
	}

	ollamaURL := os.Getenv("OLLAMA_URL")
	if ollamaURL == "" {
		ollamaURL = "http://localhost:11434"
	}

	lmStudioURL := os.Getenv("LMSTUDIO_URL")
	if lmStudioURL == "" {
		lmStudioURL = "http://localhost:1234/v1"
	}

	maxLoc := 80
	if locStr := os.Getenv("MAX_LOC_DEFAULT"); locStr != "" {
		if l, err := strconv.Atoi(locStr); err == nil && l > 0 {
			maxLoc = l
		}
	}

	baseBranch := os.Getenv("BASE_BRANCH")
	if baseBranch == "" {
		baseBranch = "main"
	}

	// Fail-closed by default: never silently enable DevMode when CLERK_SECRET_KEY is empty.
	// Require explicit opt-in via OTTO_ALLOW_INSECURE_DEV=true or OTTO_LOCAL_FIRST=true.
	devMode := isEnvTrue("OTTO_ALLOW_INSECURE_DEV") || isEnvTrue("OTTO_LOCAL_FIRST")

	return &Config{
		Host:                host,
		Port:                port,
		RepoPath:            repoPath,
		ClerkSecretKey:      strings.TrimSpace(os.Getenv("CLERK_SECRET_KEY")),
		ClerkPublishableKey: strings.TrimSpace(os.Getenv("CLERK_PUBLISHABLE_KEY")),
		ClerkJWKSURL:        strings.TrimSpace(os.Getenv("CLERK_JWKS_URL")),
		DevMode:             devMode,
		GeminiApiKey:        os.Getenv("GEMINI_API_KEY"),
		AnthropicApiKey:     os.Getenv("ANTHROPIC_API_KEY"),
		OpenAiApiKey:        os.Getenv("OPENAI_API_KEY"),
		OllamaURL:           ollamaURL,
		LmStudioURL:         lmStudioURL,
		MaxLocDefault:       maxLoc,
		BaseBranch:          baseBranch,
	}
}

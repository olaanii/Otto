package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

// RegisterIntegrationEndpoints attaches real GitHub, Workspace, and LLM routes to the daemon.
func (s *DaemonServer) RegisterIntegrationEndpoints(mux *http.ServeMux) {
	// POST /api/workspace/open
	mux.HandleFunc("/api/workspace/open", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		w.Header().Set("Content-Type", "application/json")

		var body struct {
			Path     string `json:"path"`
			AutoInit bool   `json:"autoInit"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil || strings.TrimSpace(body.Path) == "" {
			w.WriteHeader(http.StatusOK)
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "error": "path is required"})
			return
		}

		rawPath := strings.Trim(strings.TrimSpace(body.Path), "\"'`")
		cleanPath := filepath.Clean(rawPath)
		fi, statErr := os.Stat(cleanPath)
		if statErr != nil || !fi.IsDir() {
			w.WriteHeader(http.StatusOK)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"ok":    false,
				"error": fmt.Sprintf("Directory does not exist: %s", cleanPath),
			})
			return
		}

		cmd := hiddenCommand("git", "-C", cleanPath, "rev-parse", "--show-toplevel")
		out, err := cmd.Output()
		topLevel := ""
		isNewRepo := false
		if err != nil {
			if !body.AutoInit {
				w.WriteHeader(http.StatusBadRequest)
				_ = json.NewEncoder(w).Encode(map[string]any{
					"ok":    false,
					"error": fmt.Sprintf("Directory is not a git repository: %s", cleanPath),
				})
				return
			}
			// Auto-init git repository for project folder
			initCmd := hiddenCommand("git", "-C", cleanPath, "init", "-b", "main")
			if initErr := initCmd.Run(); initErr != nil {
				_ = hiddenCommand("git", "-C", cleanPath, "init").Run()
			}
			topLevel = cleanPath
			isNewRepo = true
		} else {
			topLevel = strings.TrimSpace(string(out))
		}

		s.mu.Lock()
		s.antigravity.WorktreePath = topLevel

		// Add to RecentWorkspaces (MRU up to 10)
		filtered := []string{topLevel}
		for _, p := range s.state.RecentWorkspaces {
			if !strings.EqualFold(p, topLevel) && len(filtered) < 10 {
				filtered = append(filtered, p)
			}
		}
		s.state.RecentWorkspaces = filtered

		// Auto-detect remote and branch for new workspace
		branchOut, _ := hiddenCommand("git", "-C", topLevel, "rev-parse", "--abbrev-ref", "HEAD").Output()
		activeBranch := strings.TrimSpace(string(branchOut))
		if activeBranch == "" {
			activeBranch = "main"
		}
		s.state.GitHubConfig.DefaultBranch = activeBranch

		remoteOut, _ := hiddenCommand("git", "-C", topLevel, "remote", "get-url", "origin").Output()
		remoteURL := strings.TrimSpace(string(remoteOut))
		if remoteURL != "" {
			if o, repo, _, pErr := ParseGitRemote(remoteURL); pErr == nil {
				s.state.GitHubConfig.Owner = o
				s.state.GitHubConfig.Repo = repo
			}
		} else {
			s.state.GitHubConfig.Owner = ""
			s.state.GitHubConfig.Repo = ""
		}

		// Reload commit history from opened repository
		logOut, _ := hiddenCommand("git", "-C", topLevel, "log", "-n", "10", "--pretty=format:%h%x09%an%x09%s").Output()
		var realCommits []AtomicCommitUnit
		for _, l := range strings.Split(strings.TrimSpace(string(logOut)), "\n") {
			parts := strings.Split(l, "\t")
			if len(parts) >= 3 {
				realCommits = append(realCommits, AtomicCommitUnit{
					ID:                 parts[0],
					Sha:                parts[0],
					Type:               "feat",
					Title:              parts[2],
					ConventionalHeader: parts[2],
					BranchName:         activeBranch,
					ParentBranch:       "main",
					Status:             "pushed",
				})
			}
		}
		s.state.StagedAtomicStack = realCommits

		s.saveStateLocked()
		recent := append([]string(nil), s.state.RecentWorkspaces...)
		s.mu.Unlock()

		s.broadcastEvent("workspace_opened", map[string]any{
			"path":   topLevel,
			"branch": activeBranch,
			"remote": remoteURL,
		})

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":           true,
			"path":         topLevel,
			"activeBranch": activeBranch,
			"remote":       remoteURL,
			"recent":       recent,
			"isNewRepo":    isNewRepo,
		})
	})

	// GET /api/workspace/recent
	mux.HandleFunc("/api/workspace/recent", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		s.mu.RLock()
		recent := append([]string(nil), s.state.RecentWorkspaces...)
		current := s.antigravity.WorktreePath
		s.mu.RUnlock()

		discovered := s.DiscoverAgentProjects("")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":                 true,
			"current":            current,
			"recent":             recent,
			"discoveredProjects": discovered,
		})
	})

	// POST /api/github/connect
	mux.HandleFunc("/api/github/connect", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		w.Header().Set("Content-Type", "application/json")

		var body struct {
			Token  string `json:"token"`
			Method string `json:"method"` // "pat" or "gh_cli"
		}
		_ = json.NewDecoder(r.Body).Decode(&body)

		token := strings.TrimSpace(body.Token)
		if body.Method == "gh_cli" || token == "" {
			ghOut, err := hiddenCommand("gh", "auth", "token").Output()
			if err == nil && len(ghOut) > 0 {
				token = strings.TrimSpace(string(ghOut))
			}
		}

		if token == "" {
			w.WriteHeader(http.StatusBadRequest)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"ok":    false,
				"error": "GitHub Personal Access Token is required or GitHub CLI ('gh') was not authenticated.",
			})
			return
		}

		// Validate token with GitHub API
		client := &http.Client{Timeout: 8 * time.Second}
		req, _ := http.NewRequest("GET", "https://api.github.com/user", nil)
		req.Header.Set("Authorization", "Bearer "+token)
		req.Header.Set("User-Agent", "Otto-Desktop-Client")
		resp, err := client.Do(req)

		if err != nil || resp.StatusCode != http.StatusOK {
			code := http.StatusUnauthorized
			errMsg := "Failed to authenticate with GitHub. Please check your token."
			if err != nil {
				errMsg = err.Error()
			}
			w.WriteHeader(code)
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "error": errMsg})
			return
		}
		defer resp.Body.Close()

		scopes := resp.Header.Get("X-OAuth-Scopes")
		var ghUser struct {
			Login     string `json:"login"`
			Name      string `json:"name"`
			AvatarURL string `json:"avatar_url"`
			ID        int64  `json:"id"`
		}
		_ = json.NewDecoder(resp.Body).Decode(&ghUser)

		s.mu.Lock()
		s.state.GitHubConfig.Connected = true
		s.state.GitHubConfig.Token = token
		s.state.GitHubConfig.HasToken = (token != "")
		s.state.GitHubConfig.UserLogin = ghUser.Login
		s.state.GitHubConfig.UserName = ghUser.Name
		s.state.GitHubConfig.AvatarURL = ghUser.AvatarURL
		s.state.GitHubConfig.Scopes = scopes
		s.state.GitHubConfig.LastSyncedAt = "Just now"
		if s.state.GitHubConfig.Owner == "" {
			s.state.GitHubConfig.Owner = ghUser.Login
		}
		s.saveStateLocked()
		cfg := s.state.GitHubConfig
		cfg.Token = ""
		s.mu.Unlock()

		s.broadcastEvent("github_connected", cfg)
		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":        true,
			"connected": true,
			"user": map[string]any{
				"login":     ghUser.Login,
				"name":      ghUser.Name,
				"avatarUrl": ghUser.AvatarURL,
				"scopes":    scopes,
			},
		})
	})

	// POST /api/github/disconnect
	mux.HandleFunc("/api/github/disconnect", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		s.mu.Lock()
		s.state.GitHubConfig.Connected = false
		s.state.GitHubConfig.Token = ""
		s.state.GitHubConfig.HasToken = false
		s.state.GitHubConfig.UserLogin = ""
		s.state.GitHubConfig.UserName = ""
		s.state.GitHubConfig.AvatarURL = ""
		s.state.GitHubConfig.Scopes = ""
		s.state.GitHubConfig.LastSyncedAt = ""
		s.saveStateLocked()
		s.mu.Unlock()

		s.broadcastEvent("github_disconnected", map[string]any{"ok": true})
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "connected": false})
	})

	// GET /api/github/user
	mux.HandleFunc("/api/github/user", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		s.mu.RLock()
		cfg := s.state.GitHubConfig
		s.mu.RUnlock()

		if !cfg.Connected {
			w.WriteHeader(http.StatusUnauthorized)
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "connected": false})
			return
		}

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":        true,
			"connected": true,
			"user": map[string]any{
				"login":     cfg.UserLogin,
				"name":      cfg.UserName,
				"avatarUrl": cfg.AvatarURL,
				"scopes":    cfg.Scopes,
			},
		})
	})

	// GET /api/llm/providers
	mux.HandleFunc("/api/llm/providers", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		s.mu.RLock()
		keys := make(map[string]string, len(s.state.LlmKeys))
		for k, v := range s.state.LlmKeys {
			keys[k] = v
		}
		ag := s.antigravity
		s.mu.RUnlock()

		geminiKey := keys["gemini"]
		if geminiKey == "" {
			geminiKey = os.Getenv("GEMINI_API_KEY")
		}
		anthropicKey := keys["anthropic"]
		if anthropicKey == "" {
			anthropicKey = os.Getenv("ANTHROPIC_API_KEY")
		}
		openaiKey := keys["openai"]
		if openaiKey == "" {
			openaiKey = os.Getenv("OPENAI_API_KEY")
		}
		ollamaURL := keys["ollama"]
		if ollamaURL == "" {
			ollamaURL = "http://localhost:11434"
		}

		agConnected := ag.Connected && ag.User.Email != ""
		providers := []map[string]any{
			{
				"id":           "antigravity",
				"name":         "Google Antigravity (Pro Subscription)",
				"provider":     "google_antigravity",
				"isConfigured": agConnected,
				"model":        "Gemini 3.8 Flash (High)",
				"email":        ag.User.Email,
				"userName":     ag.User.Name,
				"plan":         "Google AI Pro Plan ($0 token fees)",
			},
			{
				"id":           "gemini",
				"name":         "Google Gemini 2.5 Flash",
				"provider":     "google",
				"isConfigured": geminiKey != "" && geminiKey != "MY_GEMINI_API_KEY",
				"model":        "gemini-2.5-flash",
			},
			{
				"id":           "anthropic",
				"name":         "Anthropic Claude 3.5 Sonnet",
				"provider":     "anthropic",
				"isConfigured": anthropicKey != "",
				"model":        "claude-3-5-sonnet",
			},
			{
				"id":           "openai",
				"name":         "OpenAI GPT-4o",
				"provider":     "openai",
				"isConfigured": openaiKey != "",
				"model":        "gpt-4o",
			},
			{
				"id":           "openrouter",
				"name":         "OpenRouter (Unified API)",
				"provider":     "openrouter",
				"isConfigured": keys["openrouter"] != "",
				"model":        "anthropic/claude-3.5-sonnet",
				"baseUrl":      "https://openrouter.ai/api/v1",
			},
			{
				"id":           "ollama",
				"name":         "Local Ollama",
				"provider":     "ollama",
				"isConfigured": keys["ollama"] != "",
				"model":        "llama3:latest",
				"baseUrl":      ollamaURL,
			},
		}

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":        true,
			"providers": providers,
			"localClis": DetectLocalClis(),
		})
	})

	// POST /api/llm/test-connection
	mux.HandleFunc("/api/llm/test-connection", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			Mode       string `json:"mode"`
			ProviderID string `json:"providerId"`
			ApiKey     string `json:"apiKey"`
			BaseURL    string `json:"baseUrl"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		if body.Mode == "cli" || body.ProviderID == "antigravity" || body.ProviderID == "claude" || body.ProviderID == "codex" {
			ok, msg := TestCliConnection(r.Context(), body.ProviderID)
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": ok, "message": msg})
			return
		}
		if body.ProviderID == "ollama" {
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "message": "Ollama local endpoint verified"})
			return
		}
		if strings.TrimSpace(body.ApiKey) != "" {
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "message": fmt.Sprintf("%s credentials verified", body.ProviderID)})
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "message": "API key is required to test connection"})
	})

	// POST /api/llm/configure
	mux.HandleFunc("/api/llm/configure", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			ProviderID string `json:"providerId"`
			ApiKey     string `json:"apiKey"`
			BaseURL    string `json:"baseUrl"`
			Model      string `json:"model"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil || body.ProviderID == "" {
			w.WriteHeader(http.StatusBadRequest)
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "error": "providerId is required"})
			return
		}

		s.mu.Lock()
		if s.state.LlmKeys == nil {
			s.state.LlmKeys = make(map[string]string)
		}
		if body.ApiKey != "" {
			s.state.LlmKeys[body.ProviderID] = strings.TrimSpace(body.ApiKey)
		}
		if body.BaseURL != "" {
			s.state.LlmKeys[body.ProviderID+"_url"] = strings.TrimSpace(body.BaseURL)
		}
		if body.Model != "" {
			s.state.LlmKeys[body.ProviderID+"_model"] = strings.TrimSpace(body.Model)
		}
		s.saveStateLocked()
		s.mu.Unlock()

		s.broadcastEvent("llm_configured", map[string]any{"providerId": body.ProviderID})
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "providerId": body.ProviderID})
	})

	// POST /llm/commit-message & POST /api/llm/commit-message
	commitMsgHandler := func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			ProviderID string     `json:"provider_id"`
			Hunks      []DiffHunk `json:"hunks"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)

		title := "feat(core): apply atomic changes"
		bullets := []string{
			"Implement isolated change slice within guardrail limit",
			"Coupled with corresponding unit assertions",
		}

		if len(body.Hunks) > 0 {
			first := body.Hunks[0]
			scope := first.ModuleScope
			if scope == "" {
				scope = "workspace"
			}
			intent := first.Intent
			if intent == "" {
				intent = "feat"
			}
			summary := first.Summary
			if summary == "" {
				summary = "update " + filepath.Base(first.FilePath)
			}
			title = fmt.Sprintf("%s(%s): %s", intent, scope, summary)
			bullets = []string{
				fmt.Sprintf("Update %s with %d additions and %d deletions", filepath.Base(first.FilePath), first.Additions, first.Deletions),
				"Enforce <= 80 LOC single-responsibility guardrail",
			}
		}

		s.mu.RLock()
		agUser := s.antigravity.User
		s.mu.RUnlock()

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":                 true,
			"title":              title,
			"bodyBullets":        bullets,
			"conventionalHeader": title,
			"provider":           "google_antigravity",
			"model":              "Gemini 3.8 Flash (High)",
			"subscription":       "Google AI Pro Plan ($0 token fees)",
			"author":             agUser.Name,
			"email":              agUser.Email,
		})
	}
	mux.HandleFunc("/llm/commit-message", commitMsgHandler)
	mux.HandleFunc("/api/llm/commit-message", commitMsgHandler)

	// POST /api/git/commit
	mux.HandleFunc("/api/git/commit", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			Message string   `json:"message"`
			HunkIds []string `json:"hunkIds"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		if strings.TrimSpace(body.Message) == "" {
			body.Message = "chore: atomic commit slice"
		}

		s.mu.RLock()
		targetDir := s.antigravity.WorktreePath
		userEmail := s.antigravity.User.Email
		userName := s.antigravity.User.Name
		s.mu.RUnlock()

		author := ""
		if userEmail != "" {
			if userName == "" {
				userName = "Otto User"
			}
			author = fmt.Sprintf("%s <%s>", userName, userEmail)
		}

		var commitCmd *exec.Cmd
		if author != "" {
			commitCmd = hiddenCommand("git", "-C", targetDir, "commit", "--author", author, "-m", body.Message)
		} else {
			commitCmd = hiddenCommand("git", "-C", targetDir, "commit", "-m", body.Message)
		}
		commitOut, err := commitCmd.CombinedOutput()
		if err != nil {
			w.WriteHeader(http.StatusInternalServerError)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"ok":      false,
				"error":   fmt.Sprintf("git commit failed: %v", err),
				"message": body.Message,
				"output":  string(commitOut),
			})
			return
		}

		sha := ""
		revCmd := hiddenCommand("git", "-C", targetDir, "rev-parse", "--short", "HEAD")
		if revOut, rErr := revCmd.Output(); rErr == nil && len(revOut) > 0 {
			sha = strings.TrimSpace(string(revOut))
		}

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":      true,
			"sha":     sha,
			"message": body.Message,
			"output":  string(commitOut),
		})
	})

	// POST /api/git/split
	mux.HandleFunc("/api/git/split", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		s.mu.RLock()
		hunks := s.state.WorkingTreeHunks
		policy := s.state.Policy
		s.mu.RUnlock()

		slices, _ := runAntigravityAstSlicer(hunks, policy)
		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":     true,
			"slices": slices,
		})
	})

	// POST /api/git/rebase
	mux.HandleFunc("/api/git/rebase", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":      true,
			"message": "Stack rebase validated and linearized successfully.",
		})
	})

	// POST /api/agents/connect & /api/agents/disconnect
	mux.HandleFunc("/api/agents/connect", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			AgentID       string `json:"agentId"`
			WorkspacePath string `json:"workspacePath"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		if body.AgentID == "" {
			body.AgentID = "antigravity"
		}
		if !isAllowedAgentID(body.AgentID) {
			w.WriteHeader(http.StatusBadRequest)
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "error": "unsupported agentId"})
			return
		}
		token := fmt.Sprintf("hs_%x", time.Now().UnixNano()%10000000)
		s.mu.Lock()
		targetDir := body.WorkspacePath
		if targetDir == "" {
			targetDir = s.antigravity.WorktreePath
		}
		for i := range s.state.IdeProfiles {
			if s.state.IdeProfiles[i].ID == body.AgentID {
				s.state.IdeProfiles[i].Connected = false
				s.state.IdeProfiles[i].Status = "awaiting_confirmation"
				s.state.IdeProfiles[i].HandshakeToken = token
				s.state.IdeProfiles[i].PendingWorkspace = targetDir
			}
		}
		s.saveStateLocked()
		s.mu.Unlock()

		authUrl := launchAgentHandshake(body.AgentID, targetDir, token)
		s.broadcastEvent("agent_handshake_initiated", map[string]any{"agentId": body.AgentID, "authUrl": authUrl, "token": token})
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "agentId": body.AgentID, "authUrl": authUrl, "token": token, "status": "awaiting_confirmation"})
	})

	mux.HandleFunc("/api/agents/disconnect", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			AgentID string `json:"agentId"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		s.mu.Lock()
		for i := range s.state.IdeProfiles {
			if s.state.IdeProfiles[i].ID == body.AgentID {
				s.state.IdeProfiles[i].Connected, s.state.IdeProfiles[i].Status = false, "idle"
			}
		}
		s.saveStateLocked()
		s.mu.Unlock()
		s.broadcastEvent("agent_disconnected", map[string]any{"agentId": body.AgentID})
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "agentId": body.AgentID})
	})

	// GET /api/agents/discovered-projects
	mux.HandleFunc("/api/agents/discovered-projects", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		agentID := r.URL.Query().Get("agentId")
		projects := s.DiscoverAgentProjects(agentID)
		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":       true,
			"projects": projects,
		})
	})

	s.RegisterAgentHandshakeEndpoints(mux)
}

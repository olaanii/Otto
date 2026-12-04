package main

import (
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

type DiscoveredProject struct {
	AgentID     string `json:"agentId"`
	AgentName   string `json:"agentName"`
	Name        string `json:"name"`
	Path        string `json:"path"`
	IsGitRepo   bool   `json:"isGitRepo"`
	LastUpdated string `json:"lastUpdated,omitempty"`
}

func discoveredPathKey(clean string) string {
	if runtime.GOOS == "windows" {
		return strings.ToLower(clean)
	}
	return clean
}

// DiscoverAgentProjects scans the local system for projects started in connected agents.
func (s *DaemonServer) DiscoverAgentProjects(agentID string) []DiscoveredProject {
	results := make([]DiscoveredProject, 0)
	seen := make(map[string]bool)

	addProject := func(id, name, path string) {
		if strings.TrimSpace(path) == "" {
			return
		}
		clean := filepath.Clean(path)
		key := discoveredPathKey(clean)
		if seen[key] {
			return
		}
		fi, err := os.Stat(clean)
		if err != nil || !fi.IsDir() {
			return
		}
		seen[key] = true
		isGit := false
		if _, gErr := os.Stat(filepath.Join(clean, ".git")); gErr == nil {
			isGit = true
		}
		results = append(results, DiscoveredProject{
			AgentID:   id,
			AgentName: name,
			Name:      filepath.Base(clean),
			Path:      clean,
			IsGitRepo: isGit,
		})
	}

	homeDir, _ := os.UserHomeDir()
	configDir := os.Getenv("APPDATA")
	if configDir == "" {
		configDir, _ = os.UserConfigDir()
	}

	// 1. Claude Projects
	if (agentID == "" || agentID == "claude") && homeDir != "" {
		claudeDir := filepath.Join(homeDir, ".claude", "projects")
		if entries, err := os.ReadDir(claudeDir); err == nil {
			for _, e := range entries {
				if e.IsDir() {
					if decoded, ok := DecodeClaudeProjectPath(e.Name()); ok {
						addProject("claude", "Claude Code", decoded)
					}
				}
			}
		}
	}

	// 2. Antigravity Worktrees
	if agentID == "" || agentID == "antigravity" {
		if homeDir != "" {
			agDir := filepath.Join(homeDir, ".gemini", "antigravity", "worktrees")
			if entries, err := os.ReadDir(agDir); err == nil {
				for _, e := range entries {
					if e.IsDir() {
						subDir := filepath.Join(agDir, e.Name())
						if subEntries, sErr := os.ReadDir(subDir); sErr == nil {
							for _, se := range subEntries {
								if se.IsDir() {
									addProject("antigravity", "Google Antigravity", filepath.Join(subDir, se.Name()))
								}
							}
						}
					}
				}
			}
		}
		s.mu.RLock()
		if s.antigravity.WorktreePath != "" {
			addProject("antigravity", "Google Antigravity", s.antigravity.WorktreePath)
		}
		s.mu.RUnlock()
	}

	// 3. VS Code / Cursor / Codex
	if configDir != "" {
		if agentID == "" || agentID == "codex" || agentID == "cursor" {
			cursorDb := filepath.Join(configDir, "Cursor", "User", "globalStorage", "state.vscdb")
			for _, p := range ExtractPathsFromVscDb(cursorDb) {
				addProject("cursor", "Cursor IDE", p)
			}
		}
		if agentID == "" || agentID == "codex" || agentID == "vscode" {
			codeDb := filepath.Join(configDir, "Code", "User", "globalStorage", "state.vscdb")
			for _, p := range ExtractPathsFromVscDb(codeDb) {
				addProject("vscode", "VS Code Copilot", p)
			}
		}
	}

	return results
}

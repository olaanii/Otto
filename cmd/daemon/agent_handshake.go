package main

import (
	"crypto/subtle"
	"encoding/json"
	"net/http"
	"path/filepath"
	"strings"
)

// focusOttoDesktopWindow brings the Otto desktop app into active OS foreground focus.
func focusOttoDesktopWindow() {
	go focusOttoWindowPlatform()
}

// RegisterAgentHandshakeEndpoints registers /agents/authorize and confirmation routes.
func (s *DaemonServer) RegisterAgentHandshakeEndpoints(mux *http.ServeMux) {
	mux.HandleFunc("/api/agents/activity", s.wrapHandler(false, true, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSONError(w, http.StatusMethodNotAllowed, "POST required")
			return
		}
		var event agentActivityEvent
		if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxAgentActiveFiles*maxAgentPathBytes+4096)).Decode(&event); err != nil {
			writeJSONError(w, http.StatusBadRequest, "invalid or oversized agent activity")
			return
		}
		if err := s.applyAgentActivity(event); err != nil {
			writeJSONError(w, http.StatusForbidden, err.Error())
			return
		}
		s.broadcastEvent("agent_activity", map[string]any{
			"agentId":       strings.ToLower(strings.TrimSpace(event.SourceAgent)),
			"workspacePath": filepath.Clean(strings.TrimSpace(event.Workspace)),
			"files":         event.FilesTouched,
			"status":        strings.ToLower(strings.TrimSpace(event.AgentAction)),
		})
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "agentId": strings.ToLower(strings.TrimSpace(event.SourceAgent))})
	}))

	mux.HandleFunc("/agents/authorize", func(w http.ResponseWriter, r *http.Request) {
		agentID := r.URL.Query().Get("agentId")
		token := r.URL.Query().Get("token")
		workspace := r.URL.Query().Get("workspace")
		agentName := "Google Antigravity"
		if agentID == "cursor" {
			agentName = "Cursor"
		} else if agentID == "vscode" {
			agentName = "VS Code"
		} else if agentID == "claude_code" {
			agentName = "Claude Code"
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(renderAgentAuthPage(agentID, agentName, workspace, token)))
	})

	mux.HandleFunc("/api/agents/confirm", func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		w.Header().Set("Content-Type", "application/json")
		var body struct {
			AgentID    string `json:"agentId"`
			Token      string `json:"token"`
			OpenEditor bool   `json:"openEditor"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		s.mu.Lock()
		confirmed := false
		targetDir := ""
		for i := range s.state.IdeProfiles {
			if s.state.IdeProfiles[i].ID == body.AgentID {
				if body.Token != "" && s.state.IdeProfiles[i].HandshakeToken != "" &&
					subtle.ConstantTimeCompare([]byte(s.state.IdeProfiles[i].HandshakeToken), []byte(body.Token)) == 1 {
					s.state.IdeProfiles[i].Connected = true
					s.state.IdeProfiles[i].Status = "watching_realtime"
					s.state.IdeProfiles[i].HandshakeToken = ""
					targetDir = s.state.IdeProfiles[i].PendingWorkspace
					confirmed = true
				}
			}
		}
		s.saveStateLocked()
		s.mu.Unlock()

		if confirmed {
			if body.AgentID == "claude_code" {
				if err := provisionClaudeCodeActivityBridge(targetDir); err != nil {
					s.mu.Lock()
					for i := range s.state.IdeProfiles {
						if s.state.IdeProfiles[i].ID == body.AgentID {
							s.state.IdeProfiles[i].Connected = false
							s.state.IdeProfiles[i].Status = "error"
							s.state.IdeProfiles[i].HandshakeToken = ""
							break
						}
					}
					s.saveStateLocked()
					s.mu.Unlock()
					w.WriteHeader(http.StatusInternalServerError)
					_ = json.NewEncoder(w).Encode(map[string]any{
						"ok": false, "connected": false,
						"error": "Claude Code activity hooks could not be installed: " + err.Error(),
					})
					return
				}
			} else {
				provisionOttoBridge(targetDir, s.activeBaseURL())
			}
			if body.OpenEditor {
				launchLocalEditor(body.AgentID, targetDir)
			} else if r.Referer() != "" {
				focusOttoDesktopWindow()
			}
			discovered := s.DiscoverAgentProjects(body.AgentID)
			s.mu.Lock()
			for _, dp := range discovered {
				found := false
				for _, rw := range s.state.RecentWorkspaces {
					if strings.EqualFold(rw, dp.Path) {
						found = true
						break
					}
				}
				if !found && len(s.state.RecentWorkspaces) < 15 {
					s.state.RecentWorkspaces = append(s.state.RecentWorkspaces, dp.Path)
				}
			}
			s.saveStateLocked()
			s.mu.Unlock()

			s.broadcastEvent("agent_connected", map[string]any{"agentId": body.AgentID, "confirmed": true, "discoveredProjects": discovered})
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "agentId": body.AgentID, "connected": true, "discoveredProjects": discovered})
			return
		}
		w.WriteHeader(http.StatusBadRequest)
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": false, "error": "Invalid or expired token"})
	})
}

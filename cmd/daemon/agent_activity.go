package main

import (
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"time"
)

const (
	maxAgentActiveFiles = 40
	maxAgentPathBytes   = 512
)

type agentActivityEvent struct {
	SourceAgent  string   `json:"sourceAgent"`
	Workspace    string   `json:"workspacePath"`
	FilesTouched []string `json:"filesTouched"`
	AgentAction  string   `json:"agentAction"`
}

// applyAgentActivity accepts activity only for an already-confirmed agent and
// the exact workspace it was authorized to use. Paths are kept relative so the
// activity feed never needs to inspect source contents or expose absolute file
// names from another workspace.
func (s *DaemonServer) applyAgentActivity(event agentActivityEvent) error {
	agentID := strings.ToLower(strings.TrimSpace(event.SourceAgent))
	if !isAllowedAgentID(agentID) {
		return errors.New("unsupported agent")
	}
	workspace := strings.TrimSpace(event.Workspace)
	if workspace == "" || !filepath.IsAbs(workspace) {
		return errors.New("absolute authorized workspace path required")
	}
	if len(event.FilesTouched) > maxAgentActiveFiles {
		return fmt.Errorf("at most %d active files may be reported", maxAgentActiveFiles)
	}
	files := make([]string, 0, len(event.FilesTouched))
	seen := make(map[string]struct{}, len(event.FilesTouched))
	for _, file := range event.FilesTouched {
		file = strings.TrimSpace(file)
		if file == "" || len(file) > maxAgentPathBytes || strings.ContainsRune(file, '\x00') || filepath.IsAbs(file) || filepath.VolumeName(file) != "" {
			return errors.New("active file paths must be bounded workspace-relative paths")
		}
		slashed := filepath.ToSlash(file)
		for _, segment := range strings.Split(slashed, "/") {
			if segment == ".." {
				return errors.New("active file path escapes the workspace")
			}
		}
		cleaned := filepath.ToSlash(filepath.Clean(file))
		if cleaned == "." || cleaned == ".." || strings.HasPrefix(cleaned, "../") {
			return errors.New("active file path escapes the workspace")
		}
		if _, ok := seen[cleaned]; !ok {
			files = append(files, cleaned)
			seen[cleaned] = struct{}{}
		}
	}

	absWorkspace, err := filepath.Abs(filepath.Clean(workspace))
	if err != nil {
		return errors.New("invalid workspace path")
	}
	now := time.Now().UTC()
	status := "working"
	switch strings.ToLower(strings.TrimSpace(event.AgentAction)) {
	case "completed", "complete", "idle", "paused":
		status = "watching_realtime"
	case "started", "working", "running", "updated", "saved", "":
		status = "working"
	case "active":
		status = "watching_realtime"
	default:
		return errors.New("unsupported agent activity status")
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	for i := range s.state.IdeProfiles {
		profile := &s.state.IdeProfiles[i]
		if profile.ID != agentID {
			continue
		}
		if !profile.Connected {
			return errors.New("agent is not connected to an authorized workspace")
		}
		authorizedPath := strings.TrimSpace(profile.PendingWorkspace)
		// Antigravity's account connection binds the editor profile to its
		// current local worktree rather than an IDE handshake workspace.
		// Keep the same exact-workspace requirement for activity reports.
		if authorizedPath == "" && agentID == "antigravity" && s.antigravity.Connected {
			authorizedPath = strings.TrimSpace(s.antigravity.WorktreePath)
		}
		if authorizedPath == "" {
			return errors.New("agent is not connected to an authorized workspace")
		}
		authorizedWorkspace, absErr := filepath.Abs(filepath.Clean(authorizedPath))
		if absErr != nil || !strings.EqualFold(absWorkspace, authorizedWorkspace) {
			return errors.New("activity workspace does not match the confirmed workspace")
		}
		profile.Status = status
		profile.CurrentPrompt = ""
		profile.ActiveFiles = files
		profile.LastActiveAt = &now
		s.saveStateLocked()
		return nil
	}
	return errors.New("agent profile not found")
}

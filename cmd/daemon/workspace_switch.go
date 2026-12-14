package main

import (
	"encoding/json"
	"net/http"
	"strings"
)

// handleWorkspaceSwitchBranch changes the active repository's local branch.
// Git's switch command refuses to overwrite conflicting working tree changes;
// this handler never stashes, resets, or discards user files.
func (s *DaemonServer) handleWorkspaceSwitchBranch(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	var body struct {
		Branch string `json:"branch"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 16*1024)).Decode(&body); err != nil || strings.TrimSpace(body.Branch) == "" {
		writeJSONError(w, http.StatusBadRequest, "branch is required")
		return
	}
	branch := strings.TrimSpace(body.Branch)

	// Hold the state lock through checkout so another workspace-open request
	// cannot change the daemon's active path between validation and the switch.
	s.mu.Lock()
	defer s.mu.Unlock()
	repoPath := strings.TrimSpace(s.antigravity.WorktreePath)
	if repoPath == "" {
		writeJSONError(w, http.StatusConflict, "no active repository is selected")
		return
	}

	rootOut, err := hiddenCmdContext(r.Context(), "git", "-C", repoPath, "rev-parse", "--show-toplevel").Output()
	if err != nil || strings.TrimSpace(string(rootOut)) == "" {
		writeJSONError(w, http.StatusBadRequest, "active workspace is not a Git working tree")
		return
	}
	if err := hiddenCmdContext(r.Context(), "git", "-C", repoPath, "check-ref-format", "--branch", branch).Run(); err != nil {
		writeJSONError(w, http.StatusBadRequest, "branch name is invalid")
		return
	}
	if err := hiddenCmdContext(r.Context(), "git", "-C", repoPath, "show-ref", "--verify", "--quiet", "refs/heads/"+branch).Run(); err != nil {
		writeJSONError(w, http.StatusBadRequest, "branch is not available in this repository")
		return
	}
	statusOut, err := hiddenCmdContext(r.Context(), "git", "-C", repoPath, "status", "--porcelain", "--untracked-files=all").Output()
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "could not verify working tree status")
		return
	}
	if strings.TrimSpace(string(statusOut)) != "" {
		writeJSONError(w, http.StatusConflict, "working tree has uncommitted changes; review or save them before switching branches")
		return
	}
	if err := hiddenCmdContext(r.Context(), "git", "-C", repoPath, "switch", "--", branch).Run(); err != nil {
		writeJSONError(w, http.StatusConflict, "could not switch branches without overwriting working tree changes: "+err.Error())
		return
	}
	if workspaceBranch(repoPath) != branch {
		writeJSONError(w, http.StatusConflict, "branch switch could not be verified")
		return
	}
	s.state.GitHubConfig.DefaultBranch = branch
	s.saveStateLocked()
	s.broadcastEvent("workspace_changed", map[string]any{"path": repoPath, "branch": branch})
	_ = json.NewEncoder(w).Encode(map[string]any{"ok": true, "path": repoPath, "branch": branch})
}

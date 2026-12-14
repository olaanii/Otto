package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/otto-git/otto/internal/git"
)

func (s *DaemonServer) handleGitDeleteBranch(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	var req struct {
		Branch string `json:"branch"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || strings.TrimSpace(req.Branch) == "" {
		writeJSONError(w, http.StatusBadRequest, "branch is required")
		return
	}
	branch := strings.TrimSpace(req.Branch)
	s.mu.RLock()
	dir := s.resolveTargetDirLocked()
	s.mu.RUnlock()
	ctx := r.Context()
	if err := hiddenCmdContext(ctx, "git", "-C", dir, "check-ref-format", "--branch", branch).Run(); err != nil {
		writeJSONError(w, http.StatusBadRequest, "invalid branch name")
		return
	}
	if !gitBranchExists(ctx, dir, branch) {
		writeJSONError(w, http.StatusNotFound, "branch does not exist")
		return
	}
	current, err := git.NewExecutor(dir).CurrentBranch(ctx)
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "could not determine current branch: "+err.Error())
		return
	}
	if current == branch {
		writeJSONError(w, http.StatusConflict, "cannot delete the currently checked out branch")
		return
	}
	out, err := hiddenCmdContext(ctx, "git", "-C", dir, "branch", "-d", "--", branch).CombinedOutput()
	if err != nil {
		writeJSONResponse(w, http.StatusConflict, map[string]any{"ok": false, "error": strings.TrimSpace(string(out))})
		return
	}
	s.broadcastEvent("git_operation", map[string]any{"operation": "delete-branch", "branch": branch})
	writeJSONResponse(w, http.StatusOK, map[string]any{"ok": true, "deleted_branch": branch})
}

func (s *DaemonServer) handleGitDiscardWorktree(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	var req struct {
		Paths     []string `json:"paths"`
		FilePaths []string `json:"file_paths"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSONError(w, http.StatusBadRequest, "paths are required")
		return
	}
	paths := append(req.Paths, req.FilePaths...)
	if len(paths) == 0 {
		writeJSONError(w, http.StatusBadRequest, "at least one path is required")
		return
	}
	s.mu.RLock()
	dir := s.resolveTargetDirLocked()
	hunks := append([]DiffHunk(nil), s.state.WorkingTreeHunks...)
	s.mu.RUnlock()
	ctx := r.Context()
	exec := git.NewExecutor(dir)
	if !exec.IsGitRepo(ctx) {
		writeJSONError(w, http.StatusBadRequest, "active workspace is not a git repository")
		return
	}
	status, err := exec.Status(ctx)
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "could not inspect working tree: "+err.Error())
		return
	}
	live := make(map[string]bool)
	for _, h := range hunks {
		if h.FilePath != "" {
			live[filepath.ToSlash(filepath.Clean(filepath.FromSlash(h.FilePath)))] = true
		}
	}
	unstaged, untracked := make(map[string]bool), make(map[string]bool)
	for _, p := range status.UnstagedFiles {
		unstaged[filepath.ToSlash(filepath.Clean(p))] = true
	}
	for _, p := range status.UntrackedFiles {
		untracked[filepath.ToSlash(filepath.Clean(p))] = true
	}
	cleanPaths := make([]string, 0, len(paths))
	seen := make(map[string]bool)
	for _, raw := range paths {
		rel, e := cleanDiscardPath(raw)
		if e != nil {
			writeJSONError(w, http.StatusBadRequest, e.Error())
			return
		}
		if seen[rel] {
			continue
		}
		seen[rel] = true
		if !live[rel] {
			writeJSONError(w, http.StatusConflict, "path is not present in the live working-tree hunks: "+rel)
			return
		}
		if !unstaged[rel] && !untracked[rel] {
			writeJSONError(w, http.StatusConflict, "path has no discardable working-tree changes: "+rel)
			return
		}
		cleanPaths = append(cleanPaths, rel)
	}
	root, err := filepath.EvalSymlinks(dir)
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "could not resolve workspace path: "+err.Error())
		return
	}
	var discarded, restored []string
	for _, rel := range cleanPaths {
		if untracked[rel] {
			if err := removeUntrackedNoFollow(root, rel); err != nil {
				writeJSONResponse(w, http.StatusConflict, map[string]any{"ok": false, "error": err.Error(), "discarded": discarded, "restored": restored})
				return
			}
			discarded = append(discarded, rel)
			continue
		}
		// --worktree restores from the index and leaves staged changes intact.
		out, err := hiddenCmdContext(ctx, "git", "-C", dir, "restore", "--worktree", "--", filepath.FromSlash(rel)).CombinedOutput()
		if err != nil {
			writeJSONResponse(w, http.StatusConflict, map[string]any{"ok": false, "error": strings.TrimSpace(string(out)), "discarded": discarded, "restored": restored})
			return
		}
		restored = append(restored, rel)
	}
	s.mu.Lock()
	kept := s.state.WorkingTreeHunks[:0]
	for _, h := range s.state.WorkingTreeHunks {
		if !seen[filepath.ToSlash(filepath.Clean(filepath.FromSlash(h.FilePath)))] {
			kept = append(kept, h)
		}
	}
	s.state.WorkingTreeHunks = kept
	s.saveStateLocked()
	s.mu.Unlock()
	s.broadcastEvent("git_operation", map[string]any{"operation": "discard-worktree", "discarded": discarded, "restored": restored})
	writeJSONResponse(w, http.StatusOK, map[string]any{"ok": true, "discarded": discarded, "restored": restored})
}

func cleanDiscardPath(raw string) (string, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" || strings.ContainsRune(raw, '\x00') {
		return "", fmt.Errorf("invalid file path")
	}
	if filepath.IsAbs(raw) || filepath.VolumeName(raw) != "" {
		return "", fmt.Errorf("path must be relative to the workspace")
	}
	rel := filepath.Clean(filepath.FromSlash(raw))
	if rel == "." || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return "", fmt.Errorf("path must stay inside the workspace")
	}
	return filepath.ToSlash(rel), nil
}

func removeUntrackedNoFollow(root, rel string) error {
	parts := strings.Split(filepath.FromSlash(rel), string(filepath.Separator))
	current := root
	for i, part := range parts {
		current = filepath.Join(current, part)
		info, err := os.Lstat(current)
		if err != nil {
			return fmt.Errorf("untracked path %q changed before discard: %w", rel, err)
		}
		if i < len(parts)-1 {
			if !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
				return fmt.Errorf("untracked path %q traverses a non-directory or symlink", rel)
			}
		} else {
			if info.IsDir() && info.Mode()&os.ModeSymlink == 0 {
				return fmt.Errorf("refusing to recursively remove untracked directory %q", rel)
			}
			if err := os.Remove(current); err != nil {
				return fmt.Errorf("remove untracked path %q: %w", rel, err)
			}
		}
	}
	return nil
}

package main

import (
	"path/filepath"
	"runtime"
	"strings"
)

func workspaceStackKey(repoPath string) string {
	repoPath = strings.TrimSpace(repoPath)
	if repoPath == "" {
		return ""
	}
	key := filepath.Clean(repoPath)
	if key == "." {
		return ""
	}
	if runtime.GOOS == "windows" {
		key = strings.ToLower(key)
	}
	return key
}

func copyPushedStack(stack []AtomicCommitUnit) []AtomicCommitUnit {
	return append([]AtomicCommitUnit(nil), stack...)
}

// switchPushedStackWorkspaceLocked keeps PR history scoped to the selected
// folder and preserves it when the user returns to an earlier workspace.
func (s *DaemonServer) switchPushedStackWorkspaceLocked(repoPath string) {
	if s.state.PushedStackByWorkspace == nil {
		s.state.PushedStackByWorkspace = make(map[string][]AtomicCommitUnit)
	}
	currentKey := workspaceStackKey(s.antigravity.WorktreePath)
	nextKey := workspaceStackKey(repoPath)
	if currentKey != nextKey {
		s.state.PushedStackByWorkspace[currentKey] = copyPushedStack(s.state.PushedStack)
		s.state.PushedStack = copyPushedStack(s.state.PushedStackByWorkspace[nextKey])
		s.state.GitHubConfig.LastSyncedAt = ""
	}
	s.antigravity.WorktreePath = repoPath
}

func (s *DaemonServer) rememberActivePushedStackLocked() {
	key := workspaceStackKey(s.antigravity.WorktreePath)
	if key == "" {
		return
	}
	if s.state.PushedStackByWorkspace == nil {
		s.state.PushedStackByWorkspace = make(map[string][]AtomicCommitUnit)
	}
	s.state.PushedStackByWorkspace[key] = copyPushedStack(s.state.PushedStack)
}

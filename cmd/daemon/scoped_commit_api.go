package main

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/otto-git/otto/internal/git"
)

func resolveScopedCommitSelection(liveHunks []DiffHunk, requestedIDs, requestedFiles []string) ([]DiffHunk, map[string]bool, error) {
	wantedIDs := make(map[string]bool, len(requestedIDs))
	for _, raw := range requestedIDs {
		id := strings.TrimSpace(raw)
		if id == "" {
			return nil, nil, errors.New("selected hunk ID is empty")
		}
		wantedIDs[id] = true
	}
	wantedFiles := make(map[string]bool, len(requestedFiles))
	for _, raw := range requestedFiles {
		path, err := cleanDiscardPath(raw)
		if err != nil {
			return nil, nil, fmt.Errorf("invalid selected file: %w", err)
		}
		wantedFiles[path] = true
	}
	if len(wantedIDs) == 0 && len(wantedFiles) == 0 {
		return nil, nil, errors.New("no selected hunks or files")
	}

	liveIDs := make(map[string]bool, len(liveHunks))
	matchedFiles := make(map[string]bool, len(wantedFiles))
	selected := make([]DiffHunk, 0, len(wantedIDs))
	selectedIDs := make(map[string]bool, len(wantedIDs))
	for _, hunk := range liveHunks {
		if hunk.ID == "" || hunk.FilePath == "" {
			continue
		}
		liveIDs[hunk.ID] = true
		path := filepath.ToSlash(filepath.Clean(filepath.FromSlash(hunk.FilePath)))
		_, fileSelected := wantedFiles[path]
		if fileSelected {
			matchedFiles[path] = true
		}
		if (wantedIDs[hunk.ID] || fileSelected) && !selectedIDs[hunk.ID] {
			selected = append(selected, hunk)
			selectedIDs[hunk.ID] = true
		}
	}
	for id := range wantedIDs {
		if !liveIDs[id] {
			return nil, nil, fmt.Errorf("selected hunk %q is stale or not part of the current working tree", id)
		}
	}
	for path := range wantedFiles {
		if !matchedFiles[path] {
			return nil, nil, fmt.Errorf("selected file %q has no current working tree changes", path)
		}
	}
	if len(selected) == 0 {
		return nil, nil, errors.New("no current working tree changes matched the selection")
	}
	return selected, selectedIDs, nil
}

func validateScopedMetadataFiles(
	report *git.DiffReport,
	requested []string,
	expectedHashes map[string]string,
) ([]string, map[string]string, error) {
	result := make([]string, 0, len(requested))
	snapshots := make(map[string]string, len(requested))
	seen := make(map[string]bool, len(requested))
	for _, raw := range requested {
		path, err := cleanDiscardPath(raw)
		if err != nil || path == "" || seen[path] {
			return nil, nil, fmt.Errorf("invalid or duplicate metadata-only file %q", raw)
		}
		seen[path] = true
		expectedHash, hasSnapshot := expectedHashes[path]
		if !hasSnapshot {
			return nil, nil, fmt.Errorf("metadata-only file %q is missing its reviewed snapshot", path)
		}
		found := false
		if report != nil {
			for _, file := range report.Files {
				livePath := filepath.ToSlash(file.NewPath)
				if livePath == "" {
					livePath = filepath.ToSlash(file.OldPath)
				}
				if livePath == path && len(file.Hunks) == 0 {
					found = true
					if file.Status == git.FileStatusDeleted {
						if expectedHash != "" {
							return nil, nil, fmt.Errorf("deleted metadata-only file %q changed after review", path)
						}
					} else if file.GitObjectHash == "" || expectedHash != file.GitObjectHash {
						return nil, nil, fmt.Errorf("metadata-only file %q changed after review", path)
					}
					snapshots[path] = expectedHash
					if file.OldPath != "" {
						oldPath, oldErr := cleanDiscardPath(file.OldPath)
						if oldErr != nil {
							return nil, nil, fmt.Errorf("invalid old path for metadata-only rename %q", path)
						}
						if oldPath != path && !seen[oldPath] {
							seen[oldPath] = true
							result = append(result, oldPath)
							snapshots[oldPath] = ""
						}
					}
					break
				}
			}
		}
		if !found {
			return nil, nil, fmt.Errorf("metadata-only file %q is stale or contains text hunks", path)
		}
		result = append(result, path)
	}
	return result, snapshots, nil
}

func recoverScopedCommitIfNeeded(ctx context.Context, repo string) error {
	indexOut, err := scopedGitCmd(ctx, repo, "rev-parse", "--path-format=absolute", "--git-path", "index").Output()
	if err != nil {
		return fmt.Errorf("resolve Git index for recovery: %w", err)
	}
	indexPath := strings.TrimSpace(string(indexOut))
	if indexPath == "" {
		return errors.New("Git returned an empty index path")
	}
	journalPath := filepath.Join(filepath.Dir(indexPath), "otto-scoped-commit.json")
	if _, err := os.Lstat(journalPath); errors.Is(err, os.ErrNotExist) {
		return nil
	} else if err != nil {
		return fmt.Errorf("inspect scoped commit journal: %w", err)
	}
	return recoverScopedCommit(ctx, repo, indexPath, journalPath)
}

func finishCommitResponse(
	w http.ResponseWriter,
	server *DaemonServer,
	ctx context.Context,
	repo, message, commitType, scope string,
	hunks []DiffHunk,
	selectedIDs map[string]bool,
	shortSHA, fullSHA, output string,
) {
	files := make([]string, 0)
	fileSeen := make(map[string]bool)
	additions, deletions := 0, 0
	for _, hunk := range hunks {
		additions += hunk.Additions
		deletions += hunk.Deletions
		if hunk.FilePath != "" && !fileSeen[hunk.FilePath] {
			fileSeen[hunk.FilePath] = true
			files = append(files, hunk.FilePath)
		}
	}
	if len(files) == 0 && fullSHA != "" {
		if changed, err := hiddenCmdContext(ctx, "git", "-C", repo, "show", "--format=", "--name-only", fullSHA).Output(); err == nil {
			for _, file := range strings.Split(strings.TrimSpace(string(changed)), "\n") {
				file = filepath.ToSlash(strings.TrimSpace(file))
				if file != "" && !fileSeen[file] {
					fileSeen[file] = true
					files = append(files, file)
				}
			}
		}
	}
	if commitType == "" {
		commitType = "feat"
	}
	header, _, _ := strings.Cut(message, "\n")
	prefix := commitType
	if scope != "" {
		prefix += "(" + scope + ")"
	}
	summary := strings.TrimPrefix(header, prefix+": ")
	unit := AtomicCommitUnit{
		ID:                 shortSHA,
		Sha:                shortSHA,
		Type:               CommitType(commitType),
		Scope:              scope,
		Title:              summary,
		Summary:            summary,
		ConventionalHeader: header,
		Header:             header,
		FullMessage:        message,
		Files:              files,
		Hunks:              hunks,
		TotalAdditions:     additions,
		TotalDeletions:     deletions,
		TotalLoc:           additions + deletions,
		LOC:                additions + deletions,
		Status:             "staged",
		CreatedAt:          time.Now().UTC().Format(time.RFC3339),
	}
	if current, err := git.NewExecutor(repo).CurrentBranch(ctx); err == nil {
		unit.BranchName = current
	}
	// Keep completed commits separate from the mutable uncommitted proposal.
	// Store the full Git object ID and metadata, not the diff contents.
	committed := unit
	committed.ID = fullSHA
	committed.Sha = fullSHA
	committed.Status = "committed"
	committed.Hunks = nil
	server.mu.Lock()
	server.rememberLocalCommitLocked(repo, committed)
	server.saveStateLocked()
	server.mu.Unlock()

	if _, _, refreshedHunks, refreshedSlices, metrics, err := server.analyzeWorkspace(ctx, repo, false, "", nil); err == nil {
		if server.applyCommitRefresh(repo, refreshedHunks, refreshedSlices) {
			server.broadcastEvent("stack_updated", map[string]any{
				"stagedSlices":        refreshedSlices,
				"totalUncommittedLoc": totalUncommittedLoc(refreshedHunks),
				"workingTreeClean":    len(refreshedHunks) == 0,
				"engine":              metrics["engine"],
			})
		}
	} else {
		server.mu.Lock()
		if workspaceStackKey(server.resolveTargetDirLocked()) == workspaceStackKey(repo) {
			remaining := make([]DiffHunk, 0, len(server.state.WorkingTreeHunks))
			for _, hunk := range server.state.WorkingTreeHunks {
				if !selectedIDs[hunk.ID] {
					remaining = append(remaining, hunk)
				}
			}
			server.state.WorkingTreeHunks = remaining
			server.saveStateLocked()
		}
		server.mu.Unlock()
	}

	server.broadcastEvent("commit_created", unit)
	writeJSONResponse(w, http.StatusOK, map[string]any{
		"ok":      true,
		"sha":     shortSHA,
		"fullSha": fullSHA,
		"message": message,
		"output":  output,
		"commit":  unit,
	})
}

// A commit can finish after the user has switched repositories. Never apply its
// background analysis to the newly selected workspace.
func (server *DaemonServer) applyCommitRefresh(repo string, hunks []DiffHunk, slices []AtomicCommitUnit) bool {
	server.mu.Lock()
	defer server.mu.Unlock()
	if workspaceStackKey(server.resolveTargetDirLocked()) != workspaceStackKey(repo) {
		return false
	}
	server.state.WorkingTreeHunks = hunks
	server.state.StagedAtomicStack = slices
	server.saveStateLocked()
	return true
}

func totalUncommittedLoc(hunks []DiffHunk) int {
	total := 0
	for _, hunk := range hunks {
		total += hunk.Additions + hunk.Deletions
	}
	return total
}

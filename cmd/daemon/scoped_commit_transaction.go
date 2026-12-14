package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// commitScopedIndexes commits only the prepared tree, then reconciles the
// ordinary index with the same selected changes. It deliberately leaves any
// journaled interrupted transaction for recoverScopedCommit.
func commitScopedIndexes(ctx context.Context, dir string, prepared scopedPreparedIndexes, message string, user GoogleUserProfile, connected bool) (string, error) {
	return commitScopedIndexesWithHook(ctx, dir, prepared, message, user, connected, nil)
}

func commitScopedIndexesWithHook(ctx context.Context, dir string, prepared scopedPreparedIndexes, message string, user GoogleUserProfile, connected bool, step func(string) error) (string, error) {
	checkpoint := func(name string) error {
		if step != nil {
			return step(name)
		}
		return nil
	}
	if strings.TrimSpace(message) == "" {
		return "", errors.New("commit message is required")
	}
	if err := checkScopedCommitPolicy(ctx, dir); err != nil {
		return "", err
	}
	guardPath, err := scopedRecoveryLockPath(ctx, dir)
	if err != nil {
		return "", err
	}
	guard, err := acquireScopedRecoveryLock(guardPath)
	if err != nil {
		return "", err
	}
	defer guard.close()
	journalPath := filepath.Join(filepath.Dir(prepared.IndexPath), "otto-scoped-commit.json")
	if _, err := os.Lstat(journalPath); err == nil {
		return "", errors.New("an interrupted scoped commit requires recovery")
	} else if !errors.Is(err, os.ErrNotExist) {
		return "", err
	}
	currentHead, err := scopedHead(ctx, dir)
	if err != nil || strings.TrimSpace(string(currentHead)) != prepared.BaseHEAD {
		return "", errors.New("HEAD changed after scoped commit preparation")
	}
	currentRef, err := scopedGitCmd(ctx, dir, "symbolic-ref", "-q", "HEAD").Output()
	if err != nil || strings.TrimSpace(string(currentRef)) != prepared.HeadRef {
		return "", errors.New("checked-out branch changed after scoped commit preparation")
	}
	indexBytes, err := scopedIndexBytes(prepared.IndexPath, prepared.BaseHEAD)
	if err != nil || scopedFileHash(indexBytes) != prepared.OriginalHash {
		return "", errors.New("Git index changed after scoped commit preparation")
	}
	if _, err := os.Lstat(prepared.IndexPath + ".lock"); err == nil {
		return "", errors.New("Git index is locked by another process")
	} else if !errors.Is(err, os.ErrNotExist) {
		return "", err
	}
	var treeOut []byte
	cmd := scopedGitWriteIndexCmd(ctx, dir, prepared.CommitIndex, "write-tree")
	treeOut, err = cmd.Output()
	if err != nil {
		return "", fmt.Errorf("write scoped tree: %w", err)
	}
	name, email, useAuthor, err := buildScopedGitAuthorArgs(ctx, dir, user, connected)
	if err != nil {
		return "", err
	}
	args := []string{}
	if useAuthor {
		args = append(args, "-c", "user.name="+name, "-c", "user.email="+email)
	}
	args = append(args, "commit-tree", strings.TrimSpace(string(treeOut)))
	if strings.Trim(prepared.BaseHEAD, "0") != "" {
		args = append(args, "-p", prepared.BaseHEAD)
	}
	args = append(args, "-m", message)
	commitCmd := scopedGitWriteCmd(ctx, dir, args...)
	commitOut, err := commitCmd.Output()
	if err != nil {
		return "", fmt.Errorf("create scoped commit object: %w", err)
	}
	newHead := strings.TrimSpace(string(commitOut))
	if !validHex(newHead, 40, 64) || newHead == prepared.BaseHEAD {
		return "", errors.New("git returned an invalid scoped commit id")
	}
	preparedBytes, err := os.ReadFile(prepared.ReconciledIndex)
	if err != nil || scopedFileHash(preparedBytes) != prepared.PreparedHash {
		return "", errors.New("prepared reconciliation index changed")
	}
	var randomID [16]byte
	if _, err := rand.Read(randomID[:]); err != nil {
		return "", err
	}
	id := hex.EncodeToString(randomID[:])
	lockPath := prepared.IndexPath + ".lock"
	ownedPath := filepath.Join(filepath.Dir(prepared.IndexPath), "otto-index-"+id)
	j := scopedCommitJournal{Version: 1, TransactionID: id, OldHEAD: prepared.BaseHEAD, NewHEAD: newHead, OriginalIndex: prepared.OriginalHash, PreparedIndex: prepared.PreparedHash}
	if err := writeScopedJournal(journalPath, j); err != nil {
		return "", err
	}
	if err := syncScopedDirectory(filepath.Dir(journalPath)); err != nil {
		return newHead, fmt.Errorf("sync scoped transaction journal: %w", err)
	}
	if err := checkpoint("journal-durable"); err != nil {
		return newHead, err
	}
	if err := checkpoint("before-index-lock"); err != nil {
		return newHead, err
	}
	stage, err := os.CreateTemp(filepath.Dir(prepared.IndexPath), "otto-index-stage-*")
	if err != nil {
		return "", fmt.Errorf("create staged index payload: %w", err)
	}
	stagePath := stage.Name()
	stageCreated := true
	stageInfo, err := stage.Stat()
	if err != nil {
		stage.Close()
		return "", err
	}
	ownedCreated := false
	lockCreated := false
	refUpdateStarted := false
	defer func() {
		if !refUpdateStarted {
			// Remove only the exact lock inode created here. If the process crashes
			// or the path is replaced, recovery must preserve the unknown artifact.
			if current, statErr := os.Lstat(lockPath); lockCreated && statErr == nil && os.SameFile(stageInfo, current) {
				_ = os.Remove(lockPath)
			}
			if owner, statErr := os.Lstat(ownedPath); ownedCreated && statErr == nil && os.SameFile(stageInfo, owner) {
				_ = os.Remove(ownedPath)
			}
			if stageCreated {
				if current, statErr := os.Lstat(stagePath); statErr == nil && os.SameFile(stageInfo, current) {
					_ = os.Remove(stagePath)
				}
			}
		}
	}()
	if _, err := stage.Write(preparedBytes); err != nil {
		stage.Close()
		return "", err
	}
	if err := stage.Sync(); err != nil {
		stage.Close()
		return "", err
	}
	if err := stage.Close(); err != nil {
		return "", err
	}
	// Establish the ownership name before creating the standard Git lock name.
	// A crash between these links leaves either a harmless owned marker or a
	// provably-owned index.lock, never an unmarked transaction lock.
	if err := os.Link(stagePath, ownedPath); err != nil {
		return "", fmt.Errorf("mark transaction-owned index payload: %w", err)
	}
	ownedCreated = true
	if err := syncScopedDirectory(filepath.Dir(lockPath)); err != nil {
		return "", fmt.Errorf("sync transaction-owned index marker: %w", err)
	}
	if err := os.Link(stagePath, lockPath); err != nil {
		return "", fmt.Errorf("acquire Git index lock: %w", err)
	}
	lockCreated = true
	if err := os.Remove(stagePath); err != nil {
		return "", fmt.Errorf("remove staged index payload: %w", err)
	}
	stageCreated = false
	if err := syncScopedDirectory(filepath.Dir(lockPath)); err != nil {
		return "", fmt.Errorf("sync transaction-owned index lock: %w", err)
	}
	// The index can be replaced after preparation but before this process wins
	// the standard Git lock. Revalidate while holding that lock, and recheck the
	// symbolic HEAD so a completed checkout cannot redirect this transaction.
	currentIndex, err := scopedIndexBytes(prepared.IndexPath, prepared.BaseHEAD)
	if err != nil || scopedFileHash(currentIndex) != prepared.OriginalHash {
		return "", errors.New("Git index changed after scoped commit preparation")
	}
	currentHead, err = scopedHead(ctx, dir)
	if err != nil || strings.TrimSpace(string(currentHead)) != prepared.BaseHEAD {
		return "", errors.New("HEAD changed after scoped commit preparation")
	}
	currentRef, err = scopedGitCmd(ctx, dir, "symbolic-ref", "-q", "HEAD").Output()
	if err != nil || strings.TrimSpace(string(currentRef)) != prepared.HeadRef {
		return "", errors.New("checked-out branch changed after scoped commit preparation")
	}
	if err := checkScopedCommitPolicy(ctx, dir); err != nil {
		return "", err
	}
	if err := checkpoint("index-lock-acquired"); err != nil {
		return newHead, err
	}
	refUpdateStarted = true
	refHookPath := filepath.Join(filepath.Dir(prepared.IndexPath), "otto-no-hooks-"+id)
	if err := scopedGitWriteCmdWithHooksPath(ctx, dir, refHookPath, "update-ref", prepared.HeadRef, newHead, prepared.BaseHEAD).Run(); err != nil {
		return "", fmt.Errorf("update branch for scoped commit: %w", err)
	}
	if err := checkpoint("ref-updated"); err != nil {
		return newHead, err
	}
	if err := os.Rename(lockPath, prepared.IndexPath); err != nil {
		return newHead, fmt.Errorf("install reconciled index; recovery required: %w", err)
	}
	lockCreated = false
	if err := syncScopedDirectory(filepath.Dir(prepared.IndexPath)); err != nil {
		return newHead, fmt.Errorf("sync installed index; recovery required: %w", err)
	}
	if err := checkpoint("index-installed"); err != nil {
		return newHead, err
	}
	if err := os.Remove(ownedPath); err != nil {
		return newHead, fmt.Errorf("remove transaction ownership marker: %w", err)
	}
	if err := os.Remove(journalPath); err != nil {
		return newHead, fmt.Errorf("remove completed transaction journal: %w", err)
	}
	if err := syncScopedDirectory(filepath.Dir(prepared.IndexPath)); err != nil {
		return newHead, fmt.Errorf("sync scoped transaction cleanup: %w", err)
	}
	return newHead, nil
}

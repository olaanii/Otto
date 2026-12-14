package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// recoverScopedCommit only acts on journaled states with a provable index-lock
// identity. Unknown states are preserved for manual recovery.
func recoverScopedCommit(ctx context.Context, repo, indexPath, journalPath string) error {
	guardPath, err := scopedRecoveryLockPath(ctx, repo)
	if err != nil {
		return err
	}
	mutex, err := acquireScopedRecoveryLock(guardPath)
	if err != nil {
		return err
	}
	defer mutex.close()
	j, err := readScopedJournal(journalPath)
	if err != nil {
		return err
	}
	headBytes, err := scopedHead(ctx, repo)
	if err != nil {
		return fmt.Errorf("read HEAD during recovery: %w", err)
	}
	index, err := scopedIndexBytes(indexPath, j.OldHEAD)
	if err != nil {
		return fmt.Errorf("read index during recovery: %w", err)
	}
	lockPath := indexPath + ".lock"
	ownedPath := filepath.Join(filepath.Dir(indexPath), "otto-index-"+j.TransactionID)
	lockHash := ""
	owned := false
	if _, statErr := os.Lstat(lockPath); statErr == nil {
		lockHash, err = ownedIndexLockHash(lockPath, ownedPath)
		if err != nil {
			return err
		}
		owned = true
	} else if !errors.Is(statErr, os.ErrNotExist) {
		return statErr
	}
	action, err := classifyScopedRecovery(j, strings.TrimSpace(string(headBytes)), scopedFileHash(index), lockHash, owned)
	if err != nil {
		return err
	}
	if action == scopedRecoveryComplete {
		freshHead, err := scopedHead(ctx, repo)
		if err != nil {
			return fmt.Errorf("recheck HEAD during recovery: %w", err)
		}
		freshIndex, err := os.ReadFile(indexPath)
		if err != nil {
			return fmt.Errorf("recheck index during recovery: %w", err)
		}
		if strings.TrimSpace(string(freshHead)) != j.NewHEAD || scopedFileHash(freshIndex) != j.PreparedIndex {
			return errors.New("HEAD or index changed during scoped recovery")
		}
		owner, ownerErr := os.Lstat(ownedPath)
		if ownerErr == nil {
			installed, statErr := os.Lstat(indexPath)
			if statErr != nil || !owner.Mode().IsRegular() || !installed.Mode().IsRegular() || !os.SameFile(owner, installed) {
				return errors.New("installed index is not owned by this transaction")
			}
		} else if !errors.Is(ownerErr, os.ErrNotExist) {
			return ownerErr
		}
	}
	if action == scopedRecoveryAbort || action == scopedRecoveryInstallIndex {
		// Recheck HEAD and the installed index after classification. The standard
		// index lock excludes ordinary Git writers while the recovery decision is
		// applied; unexpected external ref/index changes remain a hard conflict.
		freshHead, err := scopedHead(ctx, repo)
		if err != nil {
			return fmt.Errorf("recheck HEAD during recovery: %w", err)
		}
		freshIndex, err := scopedIndexBytes(indexPath, j.OldHEAD)
		if err != nil {
			return fmt.Errorf("recheck index during recovery: %w", err)
		}
		wantHead := j.OldHEAD
		if action == scopedRecoveryInstallIndex {
			wantHead = j.NewHEAD
		}
		if strings.TrimSpace(string(freshHead)) != wantHead || scopedFileHash(freshIndex) != j.OriginalIndex {
			return errors.New("HEAD or index changed during scoped recovery")
		}
		// Recheck ownership and content immediately before touching Git's lock.
		if action == scopedRecoveryAbort && lockHash == "" {
			// Idempotent retry after an earlier recovery removed the lock.
			if _, err := os.Lstat(lockPath); !errors.Is(err, os.ErrNotExist) {
				return errors.New("Git index lock appeared during recovery")
			}
		} else {
			hash, err := ownedIndexLockHash(lockPath, ownedPath)
			if err != nil || hash != j.PreparedIndex {
				return errors.New("Git index lock changed during recovery")
			}
			if action == scopedRecoveryAbort {
				err = os.Remove(lockPath)
			} else {
				err = os.Rename(lockPath, indexPath)
			}
			if err != nil {
				return fmt.Errorf("complete scoped recovery: %w", err)
			}
		}
		if err := syncScopedDirectory(filepath.Dir(indexPath)); err != nil {
			return fmt.Errorf("sync scoped recovery index: %w", err)
		}
	}
	// Leaving the journal on cleanup failure is safe: the classifier recognizes
	// both the old HEAD after abort and the installed index after completion.
	if err := os.Remove(ownedPath); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if err := syncScopedDirectory(filepath.Dir(journalPath)); err != nil {
		return fmt.Errorf("sync scoped recovery cleanup: %w", err)
	}
	if err := os.Remove(journalPath); err != nil {
		return err
	}
	return syncScopedDirectory(filepath.Dir(journalPath))
}

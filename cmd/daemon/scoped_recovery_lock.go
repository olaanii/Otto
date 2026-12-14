package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// scopedRecoveryLock serializes Otto recovery attempts. The lock file remains
// on disk so a new process cannot lock a different inode after a crash. Git's
// own index.lock is still required to exclude ordinary Git writers.
type scopedRecoveryLock struct{ file *os.File }

func scopedRecoveryLockPath(ctx context.Context, repo string) (string, error) {
	commonDir, err := scopedGitCmd(ctx, repo, "rev-parse", "--path-format=absolute", "--git-common-dir").Output()
	if err != nil {
		return "", fmt.Errorf("resolve common Git directory for recovery lock: %w", err)
	}
	path := strings.TrimSpace(string(commonDir))
	if path == "" {
		return "", fmt.Errorf("Git returned an empty common directory")
	}
	return filepath.Join(path, "otto-recovery.lock"), nil
}

func acquireScopedRecoveryLock(path string) (*scopedRecoveryLock, error) {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return nil, err
	}
	if err := lockScopedRecoveryFile(f); err != nil {
		f.Close()
		return nil, fmt.Errorf("scoped recovery is already in progress: %w", err)
	}
	return &scopedRecoveryLock{file: f}, nil
}

func (l *scopedRecoveryLock) close() error {
	if l == nil || l.file == nil {
		return nil
	}
	err := unlockScopedRecoveryFile(l.file)
	closeErr := l.file.Close()
	l.file = nil
	if err != nil {
		return err
	}
	return closeErr
}

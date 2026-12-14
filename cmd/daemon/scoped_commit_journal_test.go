package main

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestScopedGitVersionSupportsFsync(t *testing.T) {
	for _, tc := range []struct {
		version string
		want    bool
	}{
		{"git version 2.35.4.windows.1", false},
		{"git version 2.36.0", true},
		{"git version 2.56.0.windows.2", true},
		{"git version 3.0.0", true},
		{"unknown", false},
	} {
		if got := scopedGitVersionSupportsFsync(tc.version); got != tc.want {
			t.Errorf("scopedGitVersionSupportsFsync(%q) = %v, want %v", tc.version, got, tc.want)
		}
	}
}

func TestScopedJournalExclusiveWriteAndValidation(t *testing.T) {
	path := filepath.Join(t.TempDir(), "journal")
	j := scopedCommitJournal{Version: 1, TransactionID: strings.Repeat("a", 32), OldHEAD: strings.Repeat("b", 40), NewHEAD: strings.Repeat("c", 40), OriginalIndex: strings.Repeat("d", 64), PreparedIndex: strings.Repeat("e", 64)}
	if err := writeScopedJournal(path, j); err != nil {
		t.Fatal(err)
	}
	if err := writeScopedJournal(path, j); err == nil {
		t.Fatal("existing journal was overwritten")
	}
	got, err := readScopedJournal(path)
	if err != nil || got != j {
		t.Fatalf("journal round trip: %#v %v", got, err)
	}
	for _, bad := range []string{"{", "{} {}", strings.Repeat(" ", 4097)} {
		if err := os.WriteFile(path, []byte(bad), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := readScopedJournal(path); err == nil {
			t.Fatalf("accepted invalid journal of length %d", len(bad))
		}
	}
}

func TestScopedRecoveryLockSerializesAndReleases(t *testing.T) {
	path := filepath.Join(t.TempDir(), "recovery.lock")
	first, err := acquireScopedRecoveryLock(path)
	if err != nil {
		t.Fatal(err)
	}
	if second, err := acquireScopedRecoveryLock(path); err == nil {
		second.close()
		first.close()
		t.Fatal("concurrent recovery acquired the lock")
	}
	if err := first.close(); err != nil {
		t.Fatal(err)
	}
	third, err := acquireScopedRecoveryLock(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := third.close(); err != nil {
		t.Fatal(err)
	}
}

func TestScopedRecoveryLockSerializesLinkedWorktrees(t *testing.T) {
	repo := initTestGitRepo(t, true)
	worktree := filepath.Join(t.TempDir(), "linked-worktree")
	runGitTestCmd(t, repo, "worktree", "add", "--detach", worktree, "HEAD")
	firstPath, err := scopedRecoveryLockPath(context.Background(), repo)
	if err != nil {
		t.Fatal(err)
	}
	secondPath, err := scopedRecoveryLockPath(context.Background(), worktree)
	if err != nil {
		t.Fatal(err)
	}
	if firstPath != secondPath {
		t.Fatalf("linked worktrees got different transaction locks: %s vs %s", firstPath, secondPath)
	}
	first, err := acquireScopedRecoveryLock(firstPath)
	if err != nil {
		t.Fatal(err)
	}
	defer first.close()
	if second, err := acquireScopedRecoveryLock(secondPath); err == nil {
		second.close()
		t.Fatal("concurrent linked-worktree transaction acquired a separate lock")
	}
}

func TestOwnedIndexLockRequiresSameFile(t *testing.T) {
	dir := t.TempDir()
	lock := filepath.Join(dir, "index.lock")
	owned := filepath.Join(dir, "owned")
	if err := os.WriteFile(lock, []byte("prepared index"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Link(lock, owned); err != nil {
		t.Skipf("hard links unavailable: %v", err)
	}
	if _, err := ownedIndexLockHash(lock, owned); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(lock); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(lock, []byte("prepared index"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := ownedIndexLockHash(lock, owned); err == nil {
		t.Fatal("accepted different file with matching contents")
	}
}

func TestClassifyScopedRecovery(t *testing.T) {
	j := scopedCommitJournal{OldHEAD: "old", NewHEAD: "new", OriginalIndex: "before", PreparedIndex: "after"}
	for _, tc := range []struct {
		name, head, index, lock string
		want                    scopedRecoveryAction
		failure                 bool
	}{
		{"abort before ref update", "old", "before", "after", scopedRecoveryAbort, false},
		{"finish after ref update", "new", "before", "after", scopedRecoveryInstallIndex, false},
		{"already installed", "new", "after", "", scopedRecoveryComplete, false},
		{"another commit", "other", "before", "after", scopedRecoveryConflict, true},
		{"changed index", "new", "other", "after", scopedRecoveryConflict, true},
		{"foreign lock", "new", "before", "other", scopedRecoveryConflict, true},
		{"missing lock", "new", "before", "", scopedRecoveryConflict, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got, err := classifyScopedRecovery(j, tc.head, tc.index, tc.lock, tc.lock == "after")
			if got != tc.want || (err != nil) != tc.failure {
				t.Fatalf("got %v, %v; want %v failure=%v", got, err, tc.want, tc.failure)
			}
		})
	}
	if action, err := classifyScopedRecovery(j, "new", "before", "after", false); action != scopedRecoveryConflict || err == nil {
		t.Fatal("accepted a matching but unowned lock")
	}
}

package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestStageHunksRejectsMissingOrInvalidPatchWithoutStagingFile(t *testing.T) {
	dir := initTestGitRepo(t, true)
	if err := os.WriteFile(filepath.Join(dir, "new.txt"), []byte("one\ntwo\n"), 0644); err != nil {
		t.Fatal(err)
	}
	for _, hunk := range []DiffHunk{
		{ID: "missing", FilePath: "new.txt"},
		{ID: "invalid", FilePath: "new.txt", DiffSnippet: "@@ -1,1 +1,1 @@\n-old\n+one\n"},
	} {
		if err := stageHunksInRepo(context.Background(), dir, []DiffHunk{hunk}, nil); err == nil {
			t.Fatalf("expected hunk %s to be rejected", hunk.ID)
		}
		if got := runGitTestCmd(t, dir, "diff", "--cached", "--name-only"); strings.TrimSpace(got) != "" {
			t.Fatalf("hunk %s staged files: %s", hunk.ID, got)
		}
	}
}

func TestPrepareScopedIndexesLeavesRealIndexUntouched(t *testing.T) {
	dir := initTestGitRepo(t, true)
	if err := os.WriteFile(filepath.Join(dir, "unrelated.txt"), []byte("staged\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, dir, "add", "unrelated.txt")
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("changed\n"), 0644); err != nil {
		t.Fatal(err)
	}
	before := runGitTestCmd(t, dir, "diff", "--cached", "--binary")
	diff := runGitTestCmd(t, dir, "diff", "--", "README.md")
	start := strings.Index(diff, "@@ ")
	if start < 0 {
		t.Fatalf("missing hunk in %q", diff)
	}
	prepared, err := prepareScopedIndexes(context.Background(), dir, []DiffHunk{{ID: "one", FilePath: "README.md", DiffSnippet: diff[start:]}})
	if err != nil {
		t.Fatal(err)
	}
	defer os.Remove(prepared.CommitIndex)
	defer os.Remove(prepared.ReconciledIndex)
	if got := runGitTestCmd(t, dir, "diff", "--cached", "--binary"); got != before {
		t.Fatal("real index changed during preflight")
	}
	for _, tc := range []struct{ path, want string }{{prepared.CommitIndex, "README.md"}, {prepared.ReconciledIndex, "unrelated.txt"}} {
		cmd := hiddenCmdContext(context.Background(), "git", "-C", dir, "diff", "--cached", "--name-only")
		cmd.Env = append(os.Environ(), "GIT_INDEX_FILE="+tc.path)
		out, err := cmd.CombinedOutput()
		if err != nil || !strings.Contains(string(out), tc.want) {
			t.Fatalf("index %s: %s %v", tc.path, out, err)
		}
	}
}

func TestPrepareScopedIndexesIncludesOnlySelectedMetadataFile(t *testing.T) {
	dir := initTestGitRepo(t, true)
	selected := filepath.Join(dir, "asset.bin")
	unselected := filepath.Join(dir, "other.bin")
	if err := os.WriteFile(selected, []byte{0, 1, 2, 255}, 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(unselected, []byte{9, 8, 7}, 0644); err != nil {
		t.Fatal(err)
	}
	prepared, err := prepareScopedIndexes(context.Background(), dir, nil, "asset.bin")
	if err != nil {
		t.Fatal(err)
	}
	defer os.Remove(prepared.CommitIndex)
	defer os.Remove(prepared.ReconciledIndex)
	for _, index := range []string{prepared.CommitIndex, prepared.ReconciledIndex} {
		cmd := hiddenCmdContext(context.Background(), "git", "-C", dir, "diff", "--cached", "--name-only")
		cmd.Env = append(os.Environ(), "GIT_INDEX_FILE="+index)
		out, runErr := cmd.CombinedOutput()
		if runErr != nil {
			t.Fatalf("list prepared index: %s: %v", out, runErr)
		}
		if got := strings.TrimSpace(string(out)); got != "asset.bin" {
			t.Fatalf("unexpected prepared files %q", got)
		}
	}
	if got := runGitTestCmd(t, dir, "diff", "--cached", "--name-only"); strings.TrimSpace(got) != "" {
		t.Fatalf("real index changed: %s", got)
	}
}

func TestPrepareScopedIndexesRejectsMetadataBlobChangedAfterReview(t *testing.T) {
	dir := initTestGitRepo(t, true)
	asset := filepath.Join(dir, "asset.bin")
	if err := os.WriteFile(asset, []byte{0, 1, 2, 3}, 0644); err != nil {
		t.Fatal(err)
	}
	reviewedHash := runGitTestCmd(t, dir, "hash-object", "--path=asset.bin", "asset.bin")
	if err := os.WriteFile(asset, []byte{0, 9, 8, 7}, 0644); err != nil {
		t.Fatal(err)
	}
	if _, err := prepareScopedIndexesWithSnapshots(context.Background(), dir, nil, map[string]string{
		"asset.bin": reviewedHash,
	}); err == nil || !strings.Contains(err.Error(), "changed while preparing") {
		t.Fatalf("expected changed reviewed blob to be rejected, got %v", err)
	}
	if got := strings.TrimSpace(runGitTestCmd(t, dir, "diff", "--cached", "--name-only")); got != "" {
		t.Fatalf("real index changed after rejected metadata snapshot: %s", got)
	}
}

func TestScopedCommitIgnoresInheritedGitRepositorySelectors(t *testing.T) {
	dir := initTestGitRepo(t, true)
	other := initTestGitRepo(t, true)
	otherHead := strings.TrimSpace(runGitTestCmd(t, other, "rev-parse", "HEAD"))
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("# selected change\n"), 0644); err != nil {
		t.Fatal(err)
	}
	diff := runGitTestCmd(t, dir, "diff", "--", "README.md")
	start := strings.Index(diff, "@@ ")
	if start < 0 {
		t.Fatalf("missing hunk in %q", diff)
	}
	beforeHead := strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD"))
	t.Setenv("GIT_DIR", filepath.Join(other, ".git"))
	t.Setenv("GIT_INDEX_FILE", filepath.Join(other, ".git", "index"))
	prepared, err := prepareScopedIndexes(context.Background(), dir, []DiffHunk{{ID: "selected", FilePath: "README.md", DiffSnippet: diff[start:]}})
	if err != nil {
		t.Fatal(err)
	}
	defer os.Remove(prepared.CommitIndex)
	defer os.Remove(prepared.ReconciledIndex)
	if prepared.BaseHEAD != beforeHead || filepath.Clean(prepared.IndexPath) != filepath.Join(dir, ".git", "index") {
		t.Fatalf("Git environment redirected preparation: head=%s index=%s", prepared.BaseHEAD, prepared.IndexPath)
	}
	if _, err := commitScopedIndexes(context.Background(), dir, prepared, "feat: selected", GoogleUserProfile{}, false); err != nil {
		t.Fatal(err)
	}
	if err := os.Unsetenv("GIT_DIR"); err != nil {
		t.Fatal(err)
	}
	if err := os.Unsetenv("GIT_INDEX_FILE"); err != nil {
		t.Fatal(err)
	}
	if got := strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD")); got == beforeHead {
		t.Fatal("scoped transaction did not update its requested repository")
	}
	if got := strings.TrimSpace(runGitTestCmd(t, other, "rev-parse", "HEAD")); got != otherHead {
		t.Fatalf("inherited GIT_DIR repository was modified: got %s want %s", got, otherHead)
	}
}

func TestCommitScopedIndexesCommitsSelectionAndPreservesStagedIndex(t *testing.T) {
	dir := initTestGitRepo(t, true)
	if err := os.WriteFile(filepath.Join(dir, "staged.txt"), []byte("keep staged\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, dir, "add", "staged.txt")
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("# selected change\n"), 0644); err != nil {
		t.Fatal(err)
	}
	diff := runGitTestCmd(t, dir, "diff", "--", "README.md")
	start := strings.Index(diff, "@@ ")
	if start < 0 {
		t.Fatalf("missing hunk in %q", diff)
	}
	prepared, err := prepareScopedIndexes(context.Background(), dir, []DiffHunk{{ID: "selected", FilePath: "README.md", DiffSnippet: diff[start:]}})
	if err != nil {
		t.Fatal(err)
	}
	defer os.Remove(prepared.CommitIndex)
	defer os.Remove(prepared.ReconciledIndex)
	oldHead := prepared.BaseHEAD
	newHead, err := commitScopedIndexes(context.Background(), dir, prepared, "feat: selected change", GoogleUserProfile{}, false)
	if err != nil {
		t.Fatal(err)
	}
	if got := strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD")); got != newHead || got == oldHead {
		t.Fatalf("unexpected HEAD %q (returned %q, old %q)", got, newHead, oldHead)
	}
	if got := strings.TrimSpace(runGitTestCmd(t, dir, "show", "--format=", "--name-only", "HEAD")); got != "README.md" {
		t.Fatalf("commit included unexpected files: %q", got)
	}
	if got := strings.TrimSpace(runGitTestCmd(t, dir, "diff", "--cached", "--name-only")); got != "staged.txt" {
		t.Fatalf("existing staged path was not preserved: %q", got)
	}
	if err := hiddenCmdContext(context.Background(), "git", "-C", dir, "diff", "--quiet").Run(); err != nil {
		t.Fatalf("selected working tree change remains after reconciliation: %v", err)
	}
}

func TestCommitScopedIndexesRecoversInjectedInterruptions(t *testing.T) {
	for _, point := range []string{"journal-durable", "ref-updated", "index-installed"} {
		t.Run(point, func(t *testing.T) {
			dir := initTestGitRepo(t, true)
			if err := os.WriteFile(filepath.Join(dir, "staged.txt"), []byte("keep staged\n"), 0644); err != nil {
				t.Fatal(err)
			}
			runGitTestCmd(t, dir, "add", "staged.txt")
			if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("# selected change\n"), 0644); err != nil {
				t.Fatal(err)
			}
			diff := runGitTestCmd(t, dir, "diff", "--", "README.md")
			start := strings.Index(diff, "@@ ")
			if start < 0 {
				t.Fatalf("missing hunk in %q", diff)
			}
			prepared, err := prepareScopedIndexes(context.Background(), dir, []DiffHunk{{ID: "selected", FilePath: "README.md", DiffSnippet: diff[start:]}})
			if err != nil {
				t.Fatal(err)
			}
			defer os.Remove(prepared.CommitIndex)
			defer os.Remove(prepared.ReconciledIndex)
			preparedIndex, err := os.ReadFile(prepared.ReconciledIndex)
			if err != nil {
				t.Fatal(err)
			}
			originalIndex, err := os.ReadFile(prepared.IndexPath)
			if err != nil {
				t.Fatal(err)
			}
			oldHead := prepared.BaseHEAD
			interrupted := errors.New("injected interruption")
			if _, err := commitScopedIndexesWithHook(context.Background(), dir, prepared, "feat: selected change", GoogleUserProfile{}, false, func(at string) error {
				if at == point {
					return interrupted
				}
				return nil
			}); !errors.Is(err, interrupted) {
				t.Fatalf("expected interruption at %s, got %v", point, err)
			}
			journal := filepath.Join(filepath.Dir(prepared.IndexPath), "otto-scoped-commit.json")
			if err := recoverScopedCommit(context.Background(), dir, prepared.IndexPath, journal); err != nil {
				t.Fatal(err)
			}
			wantHead := oldHead
			wantIndex := originalIndex
			if point != "journal-durable" {
				wantHead = strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD"))
				wantIndex = preparedIndex
			}
			if got := strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD")); got != wantHead {
				t.Fatalf("HEAD after recovery = %s, want %s", got, wantHead)
			}
			gotIndex, err := os.ReadFile(prepared.IndexPath)
			if err != nil || !bytes.Equal(gotIndex, wantIndex) {
				t.Fatalf("index after recovery mismatch: %v", err)
			}
			if _, err := os.Lstat(journal); !os.IsNotExist(err) {
				t.Fatalf("journal remains after recovery: %v", err)
			}
		})
	}
}

func TestPrepareScopedIndexesRejectsExtraPatchAndUnsafePaths(t *testing.T) {
	dir := initTestGitRepo(t, true)
	before := runGitTestCmd(t, dir, "diff", "--cached", "--binary")
	for _, h := range []DiffHunk{
		{ID: "traversal", FilePath: "../outside", DiffSnippet: "@@ -1 +1 @@\n-a\n+b\n"},
		{ID: "second hunk", FilePath: "README.md", DiffSnippet: "@@ -1 +1 @@\n-a\n+b\n@@ -4 +4 @@\n-c\n+d\n"},
		{ID: "second file", FilePath: "README.md", DiffSnippet: "@@ -1 +1 @@\n-a\n+b\n--- a/other\n+++ b/other\n@@ -1 +1 @@\n-c\n+d\n"},
	} {
		if _, err := prepareScopedIndexes(context.Background(), dir, []DiffHunk{h}); err == nil {
			t.Fatalf("accepted %s", h.ID)
		}
		if got := runGitTestCmd(t, dir, "diff", "--cached", "--binary"); got != before {
			t.Fatalf("real index changed for %s", h.ID)
		}
	}
}

func TestScopedCommitPolicyRejectsHooksAndSigning(t *testing.T) {
	dir := initTestGitRepo(t, true)
	if err := checkScopedCommitPolicy(context.Background(), dir); err != nil {
		t.Fatal(err)
	}
	hook := filepath.Join(dir, ".git", "hooks", "pre-commit")
	if err := os.WriteFile(hook, []byte("#!/bin/sh\n"), 0644); err != nil {
		t.Fatal(err)
	}
	if err := checkScopedCommitPolicy(context.Background(), dir); err == nil {
		t.Fatal("accepted commit hook")
	}
	if err := os.Remove(hook); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, dir, "config", "commit.gpgsign", "true")
	if err := checkScopedCommitPolicy(context.Background(), dir); err == nil {
		t.Fatal("accepted signed commit configuration")
	}
}

func TestScopedCommitPolicyRejectsConfiguredHookPathAndRefTransactionHook(t *testing.T) {
	dir := initTestGitRepo(t, true)
	customHooks := filepath.Join(t.TempDir(), "hooks")
	if err := os.MkdirAll(customHooks, 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(customHooks, "pre-commit"), []byte("#!/bin/sh\n"), 0755); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, dir, "config", "core.hooksPath", customHooks)
	if err := checkScopedCommitPolicy(context.Background(), dir); err == nil || !strings.Contains(err.Error(), "core.hooksPath") {
		t.Fatalf("configured core.hooksPath was not rejected: %v", err)
	}
	runGitTestCmd(t, dir, "config", "--unset", "core.hooksPath")
	hooksDir := filepath.Join(dir, ".git", "hooks")
	if err := os.WriteFile(filepath.Join(hooksDir, "reference-transaction"), []byte("#!/bin/sh\n"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := checkScopedCommitPolicy(context.Background(), dir); err == nil || !strings.Contains(err.Error(), "reference-transaction") {
		t.Fatalf("reference-transaction hook was not rejected: %v", err)
	}
}

func TestCommitScopedIndexesRevalidatesIndexAfterLockAcquisition(t *testing.T) {
	dir := initTestGitRepo(t, true)
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("# selected change\n"), 0644); err != nil {
		t.Fatal(err)
	}
	diff := runGitTestCmd(t, dir, "diff", "--", "README.md")
	start := strings.Index(diff, "@@ ")
	prepared, err := prepareScopedIndexes(context.Background(), dir, []DiffHunk{{ID: "selected", FilePath: "README.md", DiffSnippet: diff[start:]}})
	if err != nil {
		t.Fatal(err)
	}
	defer os.Remove(prepared.CommitIndex)
	defer os.Remove(prepared.ReconciledIndex)
	oldHead := prepared.BaseHEAD
	extra := filepath.Join(dir, "concurrent.txt")
	_, err = commitScopedIndexesWithHook(context.Background(), dir, prepared, "feat: selected", GoogleUserProfile{}, false, func(point string) error {
		if point == "before-index-lock" {
			if writeErr := os.WriteFile(extra, []byte("preserve this staged change\n"), 0644); writeErr != nil {
				return writeErr
			}
			runGitTestCmd(t, dir, "add", "concurrent.txt")
		}
		return nil
	})
	if err == nil || !strings.Contains(err.Error(), "index changed") {
		t.Fatalf("stale prepared index was not rejected: %v", err)
	}
	if got := strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD")); got != oldHead {
		t.Fatalf("HEAD changed after stale-index rejection: %s", got)
	}
	if got := strings.TrimSpace(runGitTestCmd(t, dir, "diff", "--cached", "--name-only")); got != "concurrent.txt" {
		t.Fatalf("new staged change was not preserved: %q", got)
	}
	if _, statErr := os.Lstat(prepared.IndexPath + ".lock"); !os.IsNotExist(statErr) {
		t.Fatalf("owned index lock was not removed after pre-ref rejection: %v", statErr)
	}
}

func TestCommitScopedIndexesRevalidatesSymbolicHEADAfterLockAcquisition(t *testing.T) {
	dir := initTestGitRepo(t, true)
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("# selected change\n"), 0644); err != nil {
		t.Fatal(err)
	}
	diff := runGitTestCmd(t, dir, "diff", "--", "README.md")
	start := strings.Index(diff, "@@ ")
	prepared, err := prepareScopedIndexes(context.Background(), dir, []DiffHunk{{ID: "selected", FilePath: "README.md", DiffSnippet: diff[start:]}})
	if err != nil {
		t.Fatal(err)
	}
	defer os.Remove(prepared.CommitIndex)
	defer os.Remove(prepared.ReconciledIndex)
	runGitTestCmd(t, dir, "branch", "other")
	_, err = commitScopedIndexesWithHook(context.Background(), dir, prepared, "feat: selected", GoogleUserProfile{}, false, func(point string) error {
		if point == "before-index-lock" {
			runGitTestCmd(t, dir, "symbolic-ref", "HEAD", "refs/heads/other")
		}
		return nil
	})
	if err == nil || !strings.Contains(err.Error(), "branch changed") {
		t.Fatalf("checkout branch change was not rejected: %v", err)
	}
	if got := strings.TrimSpace(runGitTestCmd(t, dir, "symbolic-ref", "-q", "HEAD")); got != "refs/heads/other" {
		t.Fatalf("checked-out branch was overwritten: %s", got)
	}
	if got := strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "refs/heads/main")); got != prepared.BaseHEAD {
		t.Fatalf("original branch was modified: %s", got)
	}
}

func TestCommitScopedIndexesUsesCompareAndSwapForConcurrentRefUpdate(t *testing.T) {
	dir := initTestGitRepo(t, true)
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("# selected change\n"), 0644); err != nil {
		t.Fatal(err)
	}
	diff := runGitTestCmd(t, dir, "diff", "--", "README.md")
	start := strings.Index(diff, "@@ ")
	prepared, err := prepareScopedIndexes(context.Background(), dir, []DiffHunk{{ID: "selected", FilePath: "README.md", DiffSnippet: diff[start:]}})
	if err != nil {
		t.Fatal(err)
	}
	defer os.Remove(prepared.CommitIndex)
	defer os.Remove(prepared.ReconciledIndex)
	originalIndex, err := os.ReadFile(prepared.IndexPath)
	if err != nil {
		t.Fatal(err)
	}
	var concurrentHead string
	_, err = commitScopedIndexesWithHook(context.Background(), dir, prepared, "feat: selected", GoogleUserProfile{}, false, func(point string) error {
		if point != "index-lock-acquired" {
			return nil
		}
		tree := strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD^{tree}"))
		concurrentHead = strings.TrimSpace(runGitTestCmd(t, dir, "commit-tree", tree, "-p", prepared.BaseHEAD, "-m", "concurrent ref update"))
		runGitTestCmd(t, dir, "update-ref", prepared.HeadRef, concurrentHead, prepared.BaseHEAD)
		return nil
	})
	if err == nil || !strings.Contains(err.Error(), "update branch") {
		t.Fatalf("concurrent branch update did not stop scoped commit: %v", err)
	}
	if got := strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD")); got != concurrentHead {
		t.Fatalf("concurrent ref was overwritten: got %s want %s", got, concurrentHead)
	}
	indexAfter, err := os.ReadFile(prepared.IndexPath)
	if err != nil || !bytes.Equal(indexAfter, originalIndex) {
		t.Fatalf("index changed after ref CAS failure: %v", err)
	}
	if _, statErr := os.Lstat(prepared.IndexPath + ".lock"); statErr != nil {
		t.Fatalf("uncertain ref-update failure did not preserve its recovery lock: %v", statErr)
	}
	journal := filepath.Join(filepath.Dir(prepared.IndexPath), "otto-scoped-commit.json")
	if err := recoverScopedCommit(context.Background(), dir, prepared.IndexPath, journal); err == nil {
		t.Fatal("recovery accepted a branch changed by an external ref update")
	}
	for _, path := range []string{prepared.IndexPath + ".lock", journal} {
		if _, statErr := os.Lstat(path); statErr != nil {
			t.Fatalf("recovery removed unknown ref conflict artifact %s: %v", path, statErr)
		}
	}
}

func TestRecoverScopedCommitAbortsBeforeRefUpdate(t *testing.T) {
	dir := initTestGitRepo(t, true)
	index := filepath.Join(dir, ".git", "index")
	indexBytes, err := os.ReadFile(index)
	if err != nil {
		t.Fatal(err)
	}
	id := strings.Repeat("a", 32)
	lock := index + ".lock"
	owned := filepath.Join(dir, ".git", "otto-index-"+id)
	if err := os.WriteFile(lock, []byte("prepared"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Link(lock, owned); err != nil {
		t.Skipf("hard links unavailable: %v", err)
	}
	journal := filepath.Join(dir, ".git", "otto-journal")
	j := scopedCommitJournal{Version: 1, TransactionID: id, OldHEAD: runGitTestCmd(t, dir, "rev-parse", "HEAD"), NewHEAD: strings.Repeat("b", 40), OriginalIndex: scopedFileHash(indexBytes), PreparedIndex: scopedFileHash([]byte("prepared"))}
	if err := writeScopedJournal(journal, j); err != nil {
		t.Fatal(err)
	}
	if err := recoverScopedCommit(context.Background(), dir, index, journal); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(lock); !os.IsNotExist(err) {
		t.Fatalf("lock still present: %v", err)
	}
	after, err := os.ReadFile(index)
	if err != nil || !bytes.Equal(indexBytes, after) {
		t.Fatalf("index changed: %v", err)
	}
}

func TestRecoverScopedCommitInstallsIndexAfterRefUpdate(t *testing.T) {
	dir := initTestGitRepo(t, true)
	index := filepath.Join(dir, ".git", "index")
	indexBytes, err := os.ReadFile(index)
	if err != nil {
		t.Fatal(err)
	}
	// A real, reachable new HEAD makes this the crash window after update-ref
	// succeeded but before the prepared index was installed.
	newHead := strings.TrimSpace(runGitTestCmd(t, dir, "commit-tree", runGitTestCmd(t, dir, "rev-parse", "HEAD^{tree}"), "-p", runGitTestCmd(t, dir, "rev-parse", "HEAD"), "-m", "recovery test"))
	oldHead := strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD"))
	runGitTestCmd(t, dir, "update-ref", "HEAD", newHead, oldHead)

	id := strings.Repeat("b", 32)
	lock := index + ".lock"
	owned := filepath.Join(dir, ".git", "otto-index-"+id)
	preparedBytes := []byte("prepared index payload")
	if err := os.WriteFile(lock, preparedBytes, 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Link(lock, owned); err != nil {
		t.Skipf("hard links unavailable: %v", err)
	}
	journal := filepath.Join(dir, ".git", "otto-journal")
	j := scopedCommitJournal{Version: 1, TransactionID: id, OldHEAD: oldHead, NewHEAD: newHead, OriginalIndex: scopedFileHash(indexBytes), PreparedIndex: scopedFileHash(preparedBytes)}
	if err := writeScopedJournal(journal, j); err != nil {
		t.Fatal(err)
	}
	if err := recoverScopedCommit(context.Background(), dir, index, journal); err != nil {
		t.Fatal(err)
	}
	gotIndex, err := os.ReadFile(index)
	if err != nil || !bytes.Equal(gotIndex, preparedBytes) {
		t.Fatalf("prepared index was not installed: %v", err)
	}
	for _, path := range []string{lock, owned, journal} {
		if _, err := os.Lstat(path); !os.IsNotExist(err) {
			t.Fatalf("recovery artifact %s remains: %v", path, err)
		}
	}
}

func TestRecoverScopedCommitPreservesUnrecognizedState(t *testing.T) {
	dir := initTestGitRepo(t, true)
	index := filepath.Join(dir, ".git", "index")
	indexBytes, err := os.ReadFile(index)
	if err != nil {
		t.Fatal(err)
	}
	id := strings.Repeat("c", 32)
	lock := index + ".lock"
	owned := filepath.Join(dir, ".git", "otto-index-"+id)
	preparedBytes := []byte("prepared index payload")
	if err := os.WriteFile(lock, preparedBytes, 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Link(lock, owned); err != nil {
		t.Skipf("hard links unavailable: %v", err)
	}
	journal := filepath.Join(dir, ".git", "otto-journal")
	j := scopedCommitJournal{Version: 1, TransactionID: id, OldHEAD: strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD")), NewHEAD: strings.Repeat("d", 40), OriginalIndex: scopedFileHash(indexBytes), PreparedIndex: scopedFileHash(preparedBytes)}
	if err := writeScopedJournal(journal, j); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(index, []byte("concurrent index change"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := recoverScopedCommit(context.Background(), dir, index, journal); err == nil {
		t.Fatal("recovery accepted an index changed since the journal was written")
	}
	for _, path := range []string{lock, owned, journal} {
		if _, err := os.Lstat(path); err != nil {
			t.Fatalf("recovery removed artifact %s on conflict: %v", path, err)
		}
	}
}

func TestRecoverScopedCommitPreservesUnownedGitIndexLock(t *testing.T) {
	dir := initTestGitRepo(t, true)
	index := filepath.Join(dir, ".git", "index")
	indexBytes, err := os.ReadFile(index)
	if err != nil {
		t.Fatal(err)
	}
	lock := index + ".lock"
	lockBytes := []byte("another Git process owns this lock")
	if err := os.WriteFile(lock, lockBytes, 0600); err != nil {
		t.Fatal(err)
	}
	journal := filepath.Join(dir, ".git", "otto-scoped-commit.json")
	j := scopedCommitJournal{
		Version: 1, TransactionID: strings.Repeat("a", 32),
		OldHEAD: strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD")),
		NewHEAD: strings.Repeat("b", 40), OriginalIndex: scopedFileHash(indexBytes),
		PreparedIndex: scopedFileHash([]byte("prepared")),
	}
	if err := writeScopedJournal(journal, j); err != nil {
		t.Fatal(err)
	}
	if err := recoverScopedCommit(context.Background(), dir, index, journal); err == nil {
		t.Fatal("recovery accepted an index lock without the transaction ownership marker")
	}
	if got, err := os.ReadFile(lock); err != nil || !bytes.Equal(got, lockBytes) {
		t.Fatalf("recovery altered an unowned lock: %v", err)
	}
	if _, err := os.Lstat(journal); err != nil {
		t.Fatalf("recovery removed the conflict journal: %v", err)
	}
	if got, err := os.ReadFile(index); err != nil || !bytes.Equal(got, indexBytes) {
		t.Fatalf("recovery altered the real index: %v", err)
	}
}

func TestRecoverScopedCommitCleansOwnerMarkerCreatedBeforeIndexLock(t *testing.T) {
	dir := initTestGitRepo(t, true)
	index := filepath.Join(dir, ".git", "index")
	indexBytes, err := os.ReadFile(index)
	if err != nil {
		t.Fatal(err)
	}
	id := strings.Repeat("a", 32)
	stage := filepath.Join(dir, ".git", "otto-index-stage-crash")
	owned := filepath.Join(dir, ".git", "otto-index-"+id)
	if err := os.WriteFile(stage, []byte("prepared index"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Link(stage, owned); err != nil {
		t.Skipf("hard links unavailable: %v", err)
	}
	journal := filepath.Join(dir, ".git", "otto-scoped-commit.json")
	j := scopedCommitJournal{
		Version: 1, TransactionID: id,
		OldHEAD: strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD")),
		NewHEAD: strings.Repeat("b", 40), OriginalIndex: scopedFileHash(indexBytes),
		PreparedIndex: scopedFileHash([]byte("prepared index")),
	}
	if err := writeScopedJournal(journal, j); err != nil {
		t.Fatal(err)
	}
	if err := recoverScopedCommit(context.Background(), dir, index, journal); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Lstat(owned); !os.IsNotExist(err) {
		t.Fatalf("pre-lock owner marker remains after abort recovery: %v", err)
	}
	if _, err := os.Lstat(index + ".lock"); !os.IsNotExist(err) {
		t.Fatalf("recovery created or retained an index lock: %v", err)
	}
}

func TestScopedGitWriteCmdForcesObjectAndRefFsync(t *testing.T) {
	dir := initTestGitRepo(t, true)
	fsync, err := scopedGitWriteCmd(context.Background(), dir, "config", "--get", "core.fsync").Output()
	if err != nil || strings.TrimSpace(string(fsync)) != "all" {
		t.Fatalf("scoped write command did not force core.fsync=all: %q %v", fsync, err)
	}
	method, err := scopedGitWriteCmd(context.Background(), dir, "config", "--get", "core.fsyncMethod").Output()
	if err != nil || strings.TrimSpace(string(method)) != "fsync" {
		t.Fatalf("scoped write command did not force core.fsyncMethod=fsync: %q %v", method, err)
	}
}

func TestRecoverScopedCommitCompletesCleanupAfterPriorAbort(t *testing.T) {
	dir := initTestGitRepo(t, true)
	index := filepath.Join(dir, ".git", "index")
	indexBytes, err := os.ReadFile(index)
	if err != nil {
		t.Fatal(err)
	}
	journal := filepath.Join(dir, ".git", "otto-journal")
	j := scopedCommitJournal{Version: 1, TransactionID: strings.Repeat("e", 32), OldHEAD: strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD")), NewHEAD: strings.Repeat("f", 40), OriginalIndex: scopedFileHash(indexBytes), PreparedIndex: scopedFileHash([]byte("prepared"))}
	if err := writeScopedJournal(journal, j); err != nil {
		t.Fatal(err)
	}
	// This is the state after recovery already removed index.lock, but before
	// deleting the journal. It should be safe to finish cleanup idempotently.
	if err := recoverScopedCommit(context.Background(), dir, index, journal); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Lstat(journal); !os.IsNotExist(err) {
		t.Fatalf("journal remains after idempotent abort cleanup: %v", err)
	}
}

func TestRecoverScopedCommitCleansAlreadyInstalledIndex(t *testing.T) {
	dir := initTestGitRepo(t, true)
	index := filepath.Join(dir, ".git", "index")
	oldIndex, err := os.ReadFile(index)
	if err != nil {
		t.Fatal(err)
	}
	oldHead := strings.TrimSpace(runGitTestCmd(t, dir, "rev-parse", "HEAD"))
	newHead := strings.TrimSpace(runGitTestCmd(t, dir, "commit-tree", runGitTestCmd(t, dir, "rev-parse", "HEAD^{tree}"), "-p", oldHead, "-m", "recovery complete"))
	runGitTestCmd(t, dir, "update-ref", "HEAD", newHead, oldHead)
	preparedIndex := append([]byte(nil), oldIndex...)
	if err := os.WriteFile(index, preparedIndex, 0600); err != nil {
		t.Fatal(err)
	}
	id := strings.Repeat("9", 32)
	owned := filepath.Join(dir, ".git", "otto-index-"+id)
	if err := os.Link(index, owned); err != nil {
		t.Skipf("hard links unavailable: %v", err)
	}
	journal := filepath.Join(dir, ".git", "otto-journal")
	j := scopedCommitJournal{Version: 1, TransactionID: id, OldHEAD: oldHead, NewHEAD: newHead, OriginalIndex: scopedFileHash(oldIndex), PreparedIndex: scopedFileHash(preparedIndex)}
	if err := writeScopedJournal(journal, j); err != nil {
		t.Fatal(err)
	}
	if err := recoverScopedCommit(context.Background(), dir, index, journal); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{owned, journal} {
		if _, err := os.Lstat(path); !os.IsNotExist(err) {
			t.Fatalf("recovery artifact %s remains: %v", path, err)
		}
	}
}

func TestScopedCommitStagedHunkLeavesUnstagedEditInSameFile(t *testing.T) {
	server, mux := setupTestServer(t)
	dir := initTestGitRepo(t, false)
	runGitTestCmd(t, dir, "config", "core.autocrlf", "false")
	const target = "mixed.txt"
	middle := strings.Repeat("context\n", 16)
	write := func(content string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(dir, target), []byte(content), 0644); err != nil {
			t.Fatal(err)
		}
	}
	write("first\n" + middle + "last\n")
	runGitTestCmd(t, dir, "add", target)
	runGitTestCmd(t, dir, "commit", "-m", "chore: seed")
	write("staged\n" + middle + "last\n")
	runGitTestCmd(t, dir, "add", target)
	write("staged\n" + middle + "unstaged\n")
	server.mu.Lock()
	server.antigravity.WorktreePath = dir
	server.mu.Unlock()
	analyze := httptest.NewRecorder()
	mux.ServeHTTP(analyze, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
	if analyze.Code != http.StatusOK {
		t.Fatalf("analyze: %s", analyze.Body.String())
	}
	var id string
	server.mu.RLock()
	for _, h := range server.state.WorkingTreeHunks {
		if h.FilePath == target && strings.Contains(h.DiffSnippet, "+staged") {
			id = h.ID
			break
		}
	}
	server.mu.RUnlock()
	if id == "" {
		t.Fatal("staged hunk missing")
	}
	payload, _ := json.Marshal(map[string]any{"message": "chore: staged edit", "hunkIds": []string{id}})
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/commit", bytes.NewReader(payload)))
	if response.Code != http.StatusOK {
		t.Fatalf("commit: %d %s", response.Code, response.Body.String())
	}
	fullSHA := runGitTestCmd(t, dir, "rev-parse", "HEAD")
	server.mu.RLock()
	localCommits := append([]AtomicCommitUnit(nil), server.state.LocalCommits...)
	server.mu.RUnlock()
	if len(localCommits) != 1 || localCommits[0].Sha != fullSHA || len(localCommits[0].Hunks) != 0 {
		t.Fatalf("created local commit was not retained with its full SHA: %+v", localCommits)
	}
	if got := runGitTestCmd(t, dir, "show", "HEAD:"+target); got != "staged\n"+middle+"last" {
		t.Fatalf("wrong commit: %q", got)
	}
	if got := runGitTestCmd(t, dir, "diff", "--cached", "--name-only"); got != "" {
		t.Fatalf("unexpected staged files: %q", got)
	}
	if got := runGitTestCmd(t, dir, "diff", "--", target); !strings.Contains(got, "+unstaged") || strings.Contains(got, "+staged") {
		t.Fatalf("unstaged edit changed: %q", got)
	}
}

func TestScopedCommitLiveUnicodeHunkInThirtyFiles(t *testing.T) {
	server, mux := setupTestServer(t)
	dir := initTestGitRepo(t, false)
	runGitTestCmd(t, dir, "config", "core.autocrlf", "false")
	const target = "東京 café.txt"
	write := func(name, content string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(dir, name), []byte(content), 0644); err != nil {
			t.Fatal(err)
		}
	}
	middle := strings.Repeat("context\n", 16)
	write(target, "first\n"+middle+"last\n")
	runGitTestCmd(t, dir, "add", "--", target)
	runGitTestCmd(t, dir, "commit", "-m", "chore: initial fixture")
	write(target, "approved\n"+middle+"still editing\n")
	for i := 1; i < 30; i++ {
		write(fmt.Sprintf("edit-%02d.txt", i), "draft\n")
	}
	runGitTestCmd(t, dir, "add", "edit-01.txt")
	server.mu.Lock()
	server.antigravity.WorktreePath = dir
	server.mu.Unlock()
	analyze := httptest.NewRecorder()
	mux.ServeHTTP(analyze, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
	if analyze.Code != http.StatusOK {
		t.Fatal(analyze.Body.String())
	}
	var id string
	files := map[string]bool{}
	server.mu.RLock()
	for _, h := range server.state.WorkingTreeHunks {
		files[h.FilePath] = true
		if h.FilePath == target && strings.Contains(h.DiffSnippet, "+approved") {
			id = h.ID
		}
	}
	server.mu.RUnlock()
	if id == "" || len(files) != 30 {
		t.Fatalf("missing selection or files: %q, %v", id, files)
	}
	payload, _ := json.Marshal(map[string]any{"message": "chore: update first line", "hunkIds": []string{id}})
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/commit", bytes.NewReader(payload)))
	if response.Code != http.StatusOK {
		t.Fatalf("commit: %d %s", response.Code, response.Body.String())
	}
	if got := runGitTestCmd(t, dir, "show", "HEAD:"+target); got != "approved\n"+middle+"last" {
		t.Fatalf("unexpected committed text: %q", got)
	}
	if got := runGitTestCmd(t, dir, "diff", "--cached", "--name-only"); got != "edit-01.txt" {
		t.Fatalf("staged files changed: %q", got)
	}
	if got := runGitTestCmd(t, dir, "diff", "--", target); !strings.Contains(got, "+still editing") || strings.Contains(got, "+approved") {
		t.Fatalf("wrong remaining edits: %q", got)
	}
	if got := runGitTestCmd(t, dir, "ls-files", "--others", "--exclude-standard"); len(strings.Fields(got)) != 28 {
		t.Fatalf("untracked files changed: %q", got)
	}
}

func TestScopedCommitAcceptsStagedTrackedChanges(t *testing.T) {
	for _, deleted := range []bool{false, true} {
		t.Run(fmt.Sprintf("deleted=%t", deleted), func(t *testing.T) {
			server, mux := setupTestServer(t)
			dir := initTestGitRepo(t, true)
			if deleted {
				runGitTestCmd(t, dir, "rm", "README.md")
			} else {
				if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("staged modification\n"), 0644); err != nil {
					t.Fatal(err)
				}
				runGitTestCmd(t, dir, "add", "README.md")
			}
			if err := os.WriteFile(filepath.Join(dir, "other.txt"), []byte("other\n"), 0644); err != nil {
				t.Fatal(err)
			}
			runGitTestCmd(t, dir, "add", "other.txt")
			server.mu.Lock()
			server.antigravity.WorktreePath = dir
			server.mu.Unlock()
			analyze := httptest.NewRecorder()
			mux.ServeHTTP(analyze, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
			if analyze.Code != http.StatusOK {
				t.Fatalf("analyze failed: %s", analyze.Body.String())
			}
			server.mu.RLock()
			var id string
			for _, h := range server.state.WorkingTreeHunks {
				if h.FilePath == "README.md" {
					id = h.ID
					break
				}
			}
			server.mu.RUnlock()
			if id == "" {
				t.Fatal("staged change missing")
			}
			payload, _ := json.Marshal(map[string]any{"message": "test selected commit", "hunkIds": []string{id}})
			response := httptest.NewRecorder()
			mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/commit", bytes.NewReader(payload)))
			if response.Code != http.StatusOK {
				t.Fatalf("commit failed: %d %s", response.Code, response.Body.String())
			}
			if got := runGitTestCmd(t, dir, "diff", "--cached", "--name-only"); got != "other.txt" {
				t.Fatalf("wrong staged files: %q", got)
			}
			if deleted {
				if got := runGitTestCmd(t, dir, "ls-tree", "--name-only", "HEAD", "README.md"); got != "" {
					t.Fatalf("deleted file remains: %q", got)
				}
			} else if got := runGitTestCmd(t, dir, "show", "HEAD:README.md"); got != "staged modification" {
				t.Fatalf("wrong content: %q", got)
			}
		})
	}
}

func TestScopedCommitAcceptsSelectedStagedNewFile(t *testing.T) {
	server, mux := setupTestServer(t)
	dir := initTestGitRepo(t, true)
	if err := os.WriteFile(filepath.Join(dir, "selected.txt"), []byte("selected\n"), 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "other.txt"), []byte("other\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, dir, "add", "selected.txt", "other.txt")
	server.mu.Lock()
	server.antigravity.WorktreePath = dir
	server.mu.Unlock()
	analyze := httptest.NewRecorder()
	mux.ServeHTTP(analyze, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
	if analyze.Code != http.StatusOK {
		t.Fatalf("analyze failed: %s", analyze.Body.String())
	}
	server.mu.RLock()
	var id string
	for _, h := range server.state.WorkingTreeHunks {
		if h.FilePath == "selected.txt" {
			id = h.ID
			break
		}
	}
	server.mu.RUnlock()
	if id == "" {
		t.Fatal("selected staged file missing from analysis")
	}
	payload, _ := json.Marshal(map[string]any{"message": "test selected commit", "hunkIds": []string{id}})
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/commit", bytes.NewReader(payload)))
	if response.Code != http.StatusOK {
		t.Fatalf("commit failed: %d %s", response.Code, response.Body.String())
	}
	if got := runGitTestCmd(t, dir, "show", "HEAD:selected.txt"); got != "selected" {
		t.Fatalf("wrong committed content: %q", got)
	}
	if got := runGitTestCmd(t, dir, "diff", "--cached", "--name-only"); got != "other.txt" {
		t.Fatalf("wrong staged files: %q", got)
	}
}

func TestScopedCommitPreservesExistingStagedChangesAndWorkingTree(t *testing.T) {
	server, mux := setupTestServer(t)
	dir := initTestGitRepo(t, true)
	if err := os.WriteFile(filepath.Join(dir, "staged.txt"), []byte("keep staged\n"), 0644); err != nil {
		t.Fatal(err)
	}
	runGitTestCmd(t, dir, "add", "staged.txt")
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("# changed\n"), 0644); err != nil {
		t.Fatal(err)
	}
	server.mu.Lock()
	server.antigravity.WorktreePath = dir
	server.mu.Unlock()
	analyze := httptest.NewRecorder()
	mux.ServeHTTP(analyze, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
	if analyze.Code != http.StatusOK {
		t.Fatalf("analyze failed: %d %s", analyze.Code, analyze.Body.String())
	}
	server.mu.RLock()
	var selectedID string
	for _, h := range server.state.WorkingTreeHunks {
		if h.FilePath == "README.md" {
			selectedID = h.ID
			break
		}
	}
	server.mu.RUnlock()
	if selectedID == "" {
		t.Fatal("expected a fresh README.md hunk")
	}
	payload, _ := json.Marshal(map[string]any{"message": "test selected commit", "hunkIds": []string{selectedID}})
	response := httptest.NewRecorder()
	mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/commit", bytes.NewReader(payload)))
	if response.Code != http.StatusOK {
		t.Fatalf("scoped commit failed: %d %s", response.Code, response.Body.String())
	}
	if got := runGitTestCmd(t, dir, "show", "HEAD:README.md"); got != "# changed" {
		t.Fatalf("selected worktree change was not committed: %q", got)
	}
	if got := runGitTestCmd(t, dir, "diff", "--cached", "--name-only"); got != "staged.txt" {
		t.Fatalf("scoped commit did not preserve the user's staged index: %q", got)
	}
	if got := runGitTestCmd(t, dir, "status", "--porcelain"); !strings.Contains(got, "staged.txt") || strings.Contains(got, "README.md") {
		t.Fatalf("expected staged.txt to remain pending and README.md to be clean: %q", got)
	}
}

func TestScopedCommitRejectsStaleAndUnmatchedSelectionsWithoutMutation(t *testing.T) {
	server, mux := setupTestServer(t)
	dir := initTestGitRepo(t, true)
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("# old\n"), 0644); err != nil {
		t.Fatal(err)
	}
	server.mu.Lock()
	server.antigravity.WorktreePath = dir
	server.mu.Unlock()
	analyze := httptest.NewRecorder()
	mux.ServeHTTP(analyze, httptest.NewRequest(http.MethodPost, "/api/git/analyze", nil))
	if analyze.Code != http.StatusOK {
		t.Fatalf("analyze failed: %d %s", analyze.Code, analyze.Body.String())
	}
	server.mu.RLock()
	var staleID string
	for _, h := range server.state.WorkingTreeHunks {
		if h.FilePath == "README.md" {
			staleID = h.ID
			break
		}
	}
	server.mu.RUnlock()
	if staleID == "" {
		t.Fatal("expected a fresh README.md hunk")
	}
	if err := os.WriteFile(filepath.Join(dir, "README.md"), []byte("# newer worktree\n"), 0644); err != nil {
		t.Fatal(err)
	}
	beforeHead := runGitTestCmd(t, dir, "rev-parse", "HEAD")
	beforeIndex := runGitTestCmd(t, dir, "diff", "--cached", "--binary")
	beforeWorktree := runGitTestCmd(t, dir, "diff", "--binary")
	for _, selection := range []map[string]any{
		{"hunkIds": []string{staleID}},
		{"hunks": []map[string]any{{"id": "forged", "filePath": "README.md", "diffSnippet": "@@ -1,1 +1,1 @@\\n-# Otto Test Repo\\n+# attacker change\\n"}}},
	} {
		selection["message"] = "test selected commit"
		payload, err := json.Marshal(selection)
		if err != nil {
			t.Fatal(err)
		}
		response := httptest.NewRecorder()
		mux.ServeHTTP(response, httptest.NewRequest(http.MethodPost, "/api/git/commit", bytes.NewReader(payload)))
		if response.Code != http.StatusConflict {
			t.Fatalf("expected stale selection rejection, got %d: %s", response.Code, response.Body.String())
		}
		if got := runGitTestCmd(t, dir, "rev-parse", "HEAD"); got != beforeHead {
			t.Fatal("HEAD changed after stale selection")
		}
		if got := runGitTestCmd(t, dir, "diff", "--cached", "--binary"); got != beforeIndex {
			t.Fatal("staged changes changed after stale selection")
		}
		if got := runGitTestCmd(t, dir, "diff", "--binary"); got != beforeWorktree {
			t.Fatal("working tree changed after stale selection")
		}
	}
}

func TestNormalizeFlutterHunkReconstructsPatchHeader(t *testing.T) {
	start, count := 1, 1
	hunk := normalizeIncomingHunk(incomingDiffHunk{
		DiffHunk: DiffHunk{ID: "one", FilePath: "README.md"},
		Header:   "section", OldStart: &start, OldLines: &count, NewStart: &start, NewLines: &count,
		Lines: []incomingDiffLine{{Type: "deletion", Content: "old"}, {Type: "addition", Content: "new"}},
	})
	if want := "@@ -1,1 +1,1 @@ section\n-old\n+new"; hunk.DiffSnippet != want {
		t.Fatalf("got %q, want %q", hunk.DiffSnippet, want)
	}
}

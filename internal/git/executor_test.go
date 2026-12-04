package git

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

func TestParseStatusPorcelainV2Z_SpacePathsAndEntries(t *testing.T) {
	raw := strings.Join([]string{
		"# branch.oid 0123456789abcdef0123456789abcdef01234567",
		"# branch.head feat/space-paths",
		"# branch.upstream origin/feat/space-paths",
		"# branch.ab +3 -1",
		"1 M. N... 100644 100644 100644 aaaa bbbb e:/my files/foo bar.ts",
		"1 .M N... 100644 100644 100644 aaaa bbbb dir with spaces/sub dir/unstaged file.go",
		"1 MM N... 100644 100644 100644 aaaa bbbb both dir/my spaced file.dart",
		"2 R. N... 100644 100644 100644 aaaa aaaa R100 new dir/renamed file.ts",
		"old dir/original file.ts",
		"2 CM N... 100644 100644 100644 aaaa bbbb C100 copy dir/copied file.ts",
		"source dir/source file.ts",
		"u UU N... 100644 100644 100644 100644 aaaa bbbb cccc conflict dir/conflict file.ts",
		"? untracked dir/new notes file.md",
		"",
	}, "\x00")

	status := parseStatusPorcelainV2Z(raw)

	if status.CurrentBranch != "feat/space-paths" {
		t.Errorf("CurrentBranch = %q, want %q", status.CurrentBranch, "feat/space-paths")
	}
	if status.Upstream != "origin/feat/space-paths" {
		t.Errorf("Upstream = %q, want %q", status.Upstream, "origin/feat/space-paths")
	}
	if status.Ahead != 3 || status.Behind != 1 {
		t.Errorf("Ahead/Behind = %d/%d, want 3/1", status.Ahead, status.Behind)
	}
	if status.IsClean {
		t.Errorf("expected IsClean=false")
	}

	wantStaged := []string{
		"e:/my files/foo bar.ts",
		"both dir/my spaced file.dart",
		"new dir/renamed file.ts",
		"copy dir/copied file.ts",
		"conflict dir/conflict file.ts",
	}
	if !reflect.DeepEqual(status.StagedFiles, wantStaged) {
		t.Errorf("StagedFiles = %#v, want %#v", status.StagedFiles, wantStaged)
	}

	wantUnstaged := []string{
		"dir with spaces/sub dir/unstaged file.go",
		"both dir/my spaced file.dart",
		"copy dir/copied file.ts",
		"conflict dir/conflict file.ts",
	}
	if !reflect.DeepEqual(status.UnstagedFiles, wantUnstaged) {
		t.Errorf("UnstagedFiles = %#v, want %#v", status.UnstagedFiles, wantUnstaged)
	}

	wantUntracked := []string{
		"untracked dir/new notes file.md",
	}
	if !reflect.DeepEqual(status.UntrackedFiles, wantUntracked) {
		t.Errorf("UntrackedFiles = %#v, want %#v", status.UntrackedFiles, wantUntracked)
	}

	cleanRaw := strings.Join([]string{
		"# branch.oid 0123456789abcdef0123456789abcdef01234567",
		"# branch.head main",
		"",
	}, "\x00")
	cleanStatus := parseStatusPorcelainV2Z(cleanRaw)
	if !cleanStatus.IsClean {
		t.Errorf("expected cleanStatus.IsClean=true, got false: %+v", cleanStatus)
	}
}

func runTestGit(t *testing.T, dir string, args ...string) string {
	t.Helper()
	cmd := exec.Command("git", args...)
	cmd.Dir = dir
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("git %s failed: %v\n%s", strings.Join(args, " "), err, string(out))
	}
	return string(out)
}

func initTempGitRepoWithSpaces(t *testing.T) string {
	t.Helper()
	repoDir := filepath.Join(t.TempDir(), "my files repo")
	if err := os.MkdirAll(repoDir, 0o755); err != nil {
		t.Fatalf("mkdir repo: %v", err)
	}

	runTestGit(t, repoDir, "init", "-b", "main")
	runTestGit(t, repoDir, "config", "user.email", "otto-test@example.com")
	runTestGit(t, repoDir, "config", "user.name", "Otto Test")

	subDir := filepath.Join(repoDir, "dir one")
	if err := os.MkdirAll(subDir, 0o755); err != nil {
		t.Fatalf("mkdir subdir: %v", err)
	}

	baseFile := filepath.Join(subDir, "foo bar.ts")
	renameSrc := filepath.Join(subDir, "rename me.ts")
	if err := os.WriteFile(baseFile, []byte("export const a = 1;\n"), 0o644); err != nil {
		t.Fatalf("write baseFile: %v", err)
	}
	if err := os.WriteFile(renameSrc, []byte("export const b = 2;\n"), 0o644); err != nil {
		t.Fatalf("write renameSrc: %v", err)
	}

	runTestGit(t, repoDir, "add", ".")
	runTestGit(t, repoDir, "commit", "-m", "chore(init): seed repo with space paths")
	return repoDir
}

func TestExecutor_Status_RealTempRepoWithSpaces(t *testing.T) {
	ctx := context.Background()
	repoDir := initTempGitRepoWithSpaces(t)
	exec := NewExecutor(repoDir)

	// 1. Clean repo status
	status, err := exec.Status(ctx)
	if err != nil {
		t.Fatalf("clean Status failed: %v", err)
	}
	if !status.IsClean {
		t.Fatalf("expected clean repo, got %+v", status)
	}
	if status.CurrentBranch != "main" {
		t.Errorf("CurrentBranch = %q, want %q", status.CurrentBranch, "main")
	}

	// 2. Create staged+unstaged modification, rename with spaces, and untracked file with spaces
	fooPath := filepath.Join(repoDir, "dir one", "foo bar.ts")
	if err := os.WriteFile(fooPath, []byte("export const a = 2;\n"), 0o644); err != nil {
		t.Fatalf("modify foo bar.ts: %v", err)
	}
	runTestGit(t, repoDir, "add", "dir one/foo bar.ts")
	if err := os.WriteFile(fooPath, []byte("export const a = 3;\n"), 0o644); err != nil {
		t.Fatalf("re-modify foo bar.ts: %v", err)
	}

	dirTwo := filepath.Join(repoDir, "dir two")
	if err := os.MkdirAll(dirTwo, 0o755); err != nil {
		t.Fatalf("mkdir dir two: %v", err)
	}
	runTestGit(t, repoDir, "mv", "dir one/rename me.ts", "dir two/renamed target.ts")

	untrackedPath := filepath.Join(dirTwo, "untracked note.md")
	if err := os.WriteFile(untrackedPath, []byte("# notes\n"), 0o644); err != nil {
		t.Fatalf("write untracked: %v", err)
	}

	dirtyStatus, err := exec.Status(ctx)
	if err != nil {
		t.Fatalf("dirty Status failed: %v", err)
	}
	if dirtyStatus.IsClean {
		t.Fatalf("expected dirtyStatus.IsClean=false")
	}

	wantStaged := []string{"dir one/foo bar.ts", "dir two/renamed target.ts"}
	if !reflect.DeepEqual(dirtyStatus.StagedFiles, wantStaged) {
		t.Errorf("StagedFiles = %#v, want %#v", dirtyStatus.StagedFiles, wantStaged)
	}
	wantUnstaged := []string{"dir one/foo bar.ts"}
	if !reflect.DeepEqual(dirtyStatus.UnstagedFiles, wantUnstaged) {
		t.Errorf("UnstagedFiles = %#v, want %#v", dirtyStatus.UnstagedFiles, wantUnstaged)
	}
	wantUntracked := []string{"dir two/untracked note.md"}
	if !reflect.DeepEqual(dirtyStatus.UntrackedFiles, wantUntracked) {
		t.Errorf("UntrackedFiles = %#v, want %#v", dirtyStatus.UntrackedFiles, wantUntracked)
	}
}

func TestExecutor_Commit_NothingToCommitVsRealError(t *testing.T) {
	ctx := context.Background()
	repoDir := initTempGitRepoWithSpaces(t)
	exec := NewExecutor(repoDir)

	headSHA, err := exec.HeadSHA(ctx)
	if err != nil {
		t.Fatalf("HeadSHA failed: %v", err)
	}
	if len(headSHA) != 40 {
		t.Fatalf("expected 40-char SHA, got %q", headSHA)
	}

	// Clean working tree -> ErrNothingToCommit
	_, err = exec.Commit(ctx, "chore: noop commit", []string{"dir one/foo bar.ts"})
	if !errors.Is(err, ErrNothingToCommit) {
		t.Fatalf("expected ErrNothingToCommit on clean file, got %v", err)
	}

	// Unrelated file dirty while scoped file is clean -> still ErrNothingToCommit
	if err := os.WriteFile(filepath.Join(repoDir, "dir one", "rename me.ts"), []byte("dirty\n"), 0o644); err != nil {
		t.Fatalf("modify rename me.ts: %v", err)
	}
	_, err = exec.Commit(ctx, "chore: scoped noop commit", []string{"dir one/foo bar.ts"})
	if !errors.Is(err, ErrNothingToCommit) {
		t.Fatalf("expected ErrNothingToCommit when scoped file is clean and unrelated file is dirty, got %v", err)
	}

	// Nonexistent pathspec -> genuine error, NOT ErrNothingToCommit
	_, err = exec.Commit(ctx, "chore: bad pathspec", []string{"nonexistent dir/missing file.ts"})
	if err == nil {
		t.Fatalf("expected error for missing file")
	}
	if errors.Is(err, ErrNothingToCommit) {
		t.Fatalf("missing file error should not be classified as ErrNothingToCommit: %v", err)
	}
}

func TestWatcher_IgnoresDirsAndPrunesDeletedDirs(t *testing.T) {
	root := filepath.Join(t.TempDir(), "watched repo")
	dirs := []string{
		filepath.Join(root, "src", "nested", "deep"),
		filepath.Join(root, ".git", "objects"),
		filepath.Join(root, "node_modules", "pkg"),
		filepath.Join(root, "build", "outputs"),
		filepath.Join(root, ".dart_tool", "cache"),
		filepath.Join(root, "dist", "bundle"),
		filepath.Join(root, ".worktrees", "wt1"),
		filepath.Join(root, "ephemeral", "flutter"),
	}
	for _, d := range dirs {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatalf("mkdir %s: %v", d, err)
		}
	}

	w, err := NewWatcher(root)
	if err != nil {
		t.Fatalf("NewWatcher failed: %v", err)
	}
	defer func() { _ = w.Close() }()

	// Only root, src, src/nested, src/nested/deep should be watched (4 dirs).
	if got := w.WatchedDirCount(); got != 4 {
		t.Fatalf("initial WatchedDirCount = %d, want 4", got)
	}

	waitForCount := func(want int, msg string) {
		t.Helper()
		deadline := time.Now().Add(3 * time.Second)
		for time.Now().Before(deadline) {
			if w.WatchedDirCount() == want {
				return
			}
			time.Sleep(25 * time.Millisecond)
		}
		t.Fatalf("%s: WatchedDirCount = %d, want %d", msg, w.WatchedDirCount(), want)
	}

	// Creating a new nested directory under src should increase watched dirs.
	addedLeaf := filepath.Join(root, "src", "added", "leaf")
	if err := os.MkdirAll(addedLeaf, 0o755); err != nil {
		t.Fatalf("mkdir addedLeaf: %v", err)
	}
	waitForCount(6, "after creating src/added/leaf")

	// Creating files inside ignored dirs must not add watches or emit events.
	if err := os.WriteFile(filepath.Join(root, ".worktrees", "wt1", "temp.txt"), []byte("x"), 0o644); err != nil {
		t.Fatalf("write ignored worktree file: %v", err)
	}
	if err := os.WriteFile(filepath.Join(root, "ephemeral", "flutter", "gen.h"), []byte("x"), 0o644); err != nil {
		t.Fatalf("write ignored ephemeral file: %v", err)
	}

	// Removing src/nested should prune both src/nested and src/nested/deep from watchedDirs.
	if err := os.RemoveAll(filepath.Join(root, "src", "nested")); err != nil {
		t.Fatalf("remove src/nested: %v", err)
	}
	waitForCount(4, "after removing src/nested")

	// Pruning a renamed directory (and its descendants) should drop both from watchedDirs.
	w.pruneWatchedDir(filepath.Join(root, "src", "added"))
	waitForCount(2, "after pruning src/added")

	// Also verify renaming inside an ignored dir (which holds no fsnotify handle) succeeds without leaking watches.
	if err := os.Rename(filepath.Join(root, "build", "outputs"), filepath.Join(root, "build", "outputs_renamed")); err != nil {
		t.Fatalf("rename inside ignored build dir: %v", err)
	}
	waitForCount(2, "after renaming inside ignored build dir")
}

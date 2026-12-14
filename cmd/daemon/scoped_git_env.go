package main

import (
	"context"
	"os"
	"os/exec"
	"strings"
)

// scopedGitEnv strips inherited repository selectors that could redirect a
// `git -C repo` invocation to a different repository, index, or object store.
// Config overrides remain in place so scoped commit policy can observe and
// reject hook/signing settings supplied through Git's supported env config.
func scopedGitEnv(indexPath string) []string {
	blocked := map[string]struct{}{
		"GIT_DIR": {}, "GIT_WORK_TREE": {}, "GIT_COMMON_DIR": {},
		"GIT_INDEX_FILE": {}, "GIT_PREFIX": {}, "GIT_CEILING_DIRECTORIES": {},
		"GIT_DISCOVERY_ACROSS_FILESYSTEM": {}, "GIT_OBJECT_DIRECTORY": {},
		"GIT_ALTERNATE_OBJECT_DIRECTORIES": {}, "GIT_QUARANTINE_PATH": {},
		"GIT_REPLACE_REF_BASE": {}, "GIT_SHALLOW_FILE": {},
	}
	env := make([]string, 0, len(os.Environ())+1)
	for _, entry := range os.Environ() {
		key, _, ok := strings.Cut(entry, "=")
		if !ok {
			continue
		}
		if _, skip := blocked[strings.ToUpper(key)]; !skip {
			env = append(env, entry)
		}
	}
	if indexPath != "" {
		env = append(env, "GIT_INDEX_FILE="+indexPath)
	}
	return env
}

func scopedGitCmd(ctx context.Context, dir string, args ...string) *exec.Cmd {
	cmd := hiddenCmdContext(ctx, "git", append([]string{"-C", dir}, args...)...)
	cmd.Env = scopedGitEnv("")
	return cmd
}

// scopedGitWriteCmd forces durability for every object and ref written by the
// isolated transaction. Git 2.36 introduced core.fsync/core.fsyncMethod; the
// policy gate rejects older Git rather than silently accepting unknown -c keys.
func scopedGitWriteCmd(ctx context.Context, dir string, args ...string) *exec.Cmd {
	gitArgs := []string{"-c", "core.fsync=all", "-c", "core.fsyncMethod=fsync", "-C", dir}
	gitArgs = append(gitArgs, args...)
	cmd := hiddenCmdContext(ctx, "git", gitArgs...)
	cmd.Env = scopedGitEnv("")
	return cmd
}

// scopedGitWriteCmdWithHooksPath pins the hook directory for the duration of a
// plumbing operation. Scoped commits reject hooks during preflight; this
// override also prevents a hook installed concurrently after preflight from
// running during the ref update.
func scopedGitWriteCmdWithHooksPath(ctx context.Context, dir, hooksPath string, args ...string) *exec.Cmd {
	gitArgs := []string{"-c", "core.fsync=all", "-c", "core.fsyncMethod=fsync", "-c", "core.hooksPath=" + hooksPath, "-C", dir}
	gitArgs = append(gitArgs, args...)
	cmd := hiddenCmdContext(ctx, "git", gitArgs...)
	cmd.Env = scopedGitEnv("")
	return cmd
}

func scopedGitIndexCmd(ctx context.Context, dir, indexPath string, args ...string) *exec.Cmd {
	cmd := scopedGitCmd(ctx, dir, args...)
	cmd.Env = scopedGitEnv(indexPath)
	return cmd
}

func scopedGitWriteIndexCmd(ctx context.Context, dir, indexPath string, args ...string) *exec.Cmd {
	cmd := scopedGitWriteCmd(ctx, dir, args...)
	cmd.Env = scopedGitEnv(indexPath)
	return cmd
}

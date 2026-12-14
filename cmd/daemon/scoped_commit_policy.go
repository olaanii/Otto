package main

import (
	"context"
	"fmt"
	"os"
	"strings"
)

func scopedGitVersionSupportsFsync(version string) bool {
	var major, minor int
	count, err := fmt.Sscanf(strings.TrimSpace(version), "git version %d.%d", &major, &minor)
	return err == nil && count == 2 && (major > 2 || (major == 2 && minor >= 36))
}

func buildScopedGitAuthorArgs(ctx context.Context, dir string, user GoogleUserProfile, connected bool) (name, email string, useAuthor bool, err error) {
	if connected && strings.TrimSpace(user.Email) != "" {
		email = strings.TrimSpace(user.Email)
		name = strings.TrimSpace(user.Name)
		if name == "" {
			name = strings.Split(email, "@")[0]
		}
		return name, email, true, nil
	}
	nameOut, nameErr := scopedGitCmd(ctx, dir, "config", "user.name").Output()
	emailOut, emailErr := scopedGitCmd(ctx, dir, "config", "user.email").Output()
	if nameErr != nil || emailErr != nil {
		return "", "", false, fmt.Errorf("read Git author identity: user.name and user.email are required")
	}
	name = strings.TrimSpace(string(nameOut))
	email = strings.TrimSpace(string(emailOut))
	if name == "" || email == "" {
		return "", "", false, fmt.Errorf("Git author identity (user.name and user.email) is not configured and no user is signed in")
	}
	return name, email, false, nil
}

// checkScopedCommitPolicy rejects configurations a commit-tree transaction
// cannot faithfully honor. The caller must also prevent concurrent changes to
// Git configuration and hooks before this can be used as an authorization.
func checkScopedCommitPolicy(ctx context.Context, dir string) error {
	version, err := scopedGitCmd(ctx, dir, "version").Output()
	if err != nil {
		return fmt.Errorf("check Git durability support: %w", err)
	}
	if !scopedGitVersionSupportsFsync(string(version)) {
		return fmt.Errorf("scoped commits require Git 2.36 or newer for durable object and ref writes")
	}
	// commit-tree does not run the commit hooks that `git commit` runs, and
	// update-ref can invoke reference-transaction. Reject all hooks locations
	// configured by Git (including global/system config and env overrides) since
	// resolving only $GIT_DIR/hooks would miss core.hooksPath.
	hooksPathCmd := scopedGitCmd(ctx, dir, "config", "--path", "--get", "core.hooksPath")
	hooksPath, hooksPathErr := hooksPathCmd.Output()
	if hooksPathErr == nil {
		return fmt.Errorf("scoped commits cannot yet honor configured core.hooksPath %q", strings.TrimSpace(string(hooksPath)))
	}
	if hooksPathCmd.ProcessState == nil || hooksPathCmd.ProcessState.ExitCode() != 1 {
		return fmt.Errorf("inspect configured hook path: %w", hooksPathErr)
	}
	for _, hook := range []string{"pre-commit", "prepare-commit-msg", "commit-msg", "post-commit", "post-rewrite", "reference-transaction"} {
		out, err := scopedGitCmd(ctx, dir, "rev-parse", "--path-format=absolute", "--git-path", "hooks/"+hook).Output()
		if err != nil {
			return fmt.Errorf("resolve %s hook: %w", hook, err)
		}
		path := strings.TrimSpace(string(out))
		if path == "" {
			return fmt.Errorf("cannot resolve %s hook", hook)
		}
		if _, err := os.Lstat(path); err == nil {
			return fmt.Errorf("scoped commits cannot yet honor the %s hook", hook)
		} else if !os.IsNotExist(err) {
			return fmt.Errorf("inspect %s hook: %w", hook, err)
		}
	}
	cmd := scopedGitCmd(ctx, dir, "config", "--bool", "--get", "commit.gpgsign")
	out, err := cmd.Output()
	if err != nil {
		// An absent config value exits 1; other failures must not be ignored.
		if cmd.ProcessState == nil || cmd.ProcessState.ExitCode() != 1 {
			return fmt.Errorf("inspect commit signing configuration: %w", err)
		}
		return nil
	}
	if strings.TrimSpace(string(out)) != "false" {
		return fmt.Errorf("scoped commits cannot yet honor commit signing")
	}
	return nil
}

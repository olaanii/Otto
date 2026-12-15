package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/otto-git/otto/internal/llm"
)

var errCodexLogin = errors.New("Codex ChatGPT sign-in required")
var errCodexUnavailable = errors.New("Codex CLI unavailable")

// Use the local CLI's own login. Never pass Otto's API keys or repository
// directory to this conversation, or substitute a different provider.
func codexChat(ctx context.Context, messages []llm.Message) (string, error) {
	bin, err := exec.LookPath("codex")
	if err != nil || !filepath.IsAbs(bin) {
		return "", errCodexUnavailable
	}
	dir, err := os.MkdirTemp("", "otto-chat-*")
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(dir)
	command := func(args ...string) *exec.Cmd {
		cmd := buildCliCommand(ctx, bin, args...)
		cmd.Dir = dir
		cmd.WaitDelay = 2 * time.Second
		cmd.Env = []string{}
		for _, key := range []string{"PATH", "HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "SYSTEMROOT", "TEMP", "TMP", "CODEX_HOME", "LANG", "PATHEXT", "COMSPEC", "HOMEDRIVE", "HOMEPATH"} {
			if value, ok := os.LookupEnv(key); ok {
				cmd.Env = append(cmd.Env, key+"="+value)
			}
		}
		return cmd
	}
	status, err := command("login", "status").CombinedOutput()
	if err != nil || !strings.Contains(strings.ToLower(string(status)), "logged in using chatgpt") {
		return "", errCodexLogin
	}
	transcript, err := json.Marshal(messages)
	if err != nil {
		return "", err
	}
	result := filepath.Join(dir, "reply.txt")
	cmd := command("exec", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config",
		"--sandbox", "read-only", "--disable", "shell_tool", "--disable", "apps", "--disable", "plugins",
		"--disable", "hooks", "-c", `web_search="disabled"`, "-c", `forced_login_method="chatgpt"`,
		"--output-last-message", result, "-")
	cmd.Stdin = strings.NewReader("Answer the last user message in this JSON conversation using text only. Do not use tools or access files.\n" + string(transcript))
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		detail := strings.TrimSpace(stderr.String())
		if detail == "" {
			detail = err.Error()
		}
		return "", errors.New("Codex request failed: " + detail)
	}
	raw, err := os.ReadFile(result)
	return strings.TrimSpace(string(raw)), err
}

package main

import (
	"errors"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"

	"github.com/otto-git/otto/internal/git"
)

var startDetachedCmd = func(cmd *exec.Cmd) error {
	git.HideWindow(cmd)
	return cmd.Start()
}

// hasShellMetacharacters checks for characters that could lead to command injection in shell commands.
func hasShellMetacharacters(s string) bool {
	return strings.ContainsAny(s, "&|;`\"'<>^%!\r\n\x00$")
}

func hasURLControlChars(s string) bool {
	for _, r := range s {
		if r < 0x20 || r == 0x7f || r == ' ' {
			return true
		}
	}
	return strings.ContainsAny(s, "|;`\"'<>^!\\\r\n$")
}

// validateBrowserURL enforces safe http(s) schemes, localhost/127.0.0.1 for HTTP, and blocks shell injection chars.
func validateBrowserURL(rawURL string) (*url.URL, error) {
	if rawURL == "" {
		return nil, errors.New("browser URL is required")
	}
	if hasURLControlChars(rawURL) {
		return nil, errors.New("browser URL contains disallowed control or shell characters")
	}

	parsed, err := url.Parse(rawURL)
	if err != nil {
		return nil, err
	}
	if parsed.User != nil {
		return nil, errors.New("browser URL must not contain userinfo")
	}
	if strings.Contains(parsed.Scheme+parsed.Host+parsed.Path, "&") {
		return nil, errors.New("browser URL contains disallowed ampersand outside query")
	}

	host := strings.ToLower(parsed.Hostname())
	if host == "" {
		return nil, errors.New("browser URL host is required")
	}

	switch strings.ToLower(parsed.Scheme) {
	case "https":
		return parsed, nil
	case "http":
		if host != "localhost" && host != "127.0.0.1" {
			return nil, errors.New("http browser URLs are restricted to localhost or 127.0.0.1")
		}
		return parsed, nil
	default:
		return nil, errors.New("unsupported browser URL scheme")
	}
}

func buildBrowserCommand(goos, rawURL string) (*exec.Cmd, error) {
	if _, err := validateBrowserURL(rawURL); err != nil {
		return nil, err
	}

	switch goos {
	case "windows":
		return exec.Command("rundll32.exe", "url.dll,FileProtocolHandler", rawURL), nil
	case "darwin":
		return exec.Command("open", rawURL), nil
	default:
		return exec.Command("xdg-open", rawURL), nil
	}
}

func isLauncherFile(p string) bool {
	if p == "" {
		return false
	}
	fi, err := os.Stat(p)
	return err == nil && !fi.IsDir()
}

func resolveIdeExecutable(agentID string) (string, bool) {
	return resolveIdeExecutableWithEnv(agentID, runtime.GOOS, os.Getenv("LOCALAPPDATA"), os.Getenv("ProgramFiles"), exec.LookPath)
}

func resolveIdeExecutableWithEnv(
	agentID, goos, localAppData, programFiles string,
	lookPath func(string) (string, error),
) (string, bool) {
	var cliName, exeName string
	var knownPaths []string

	switch agentID {
	case "vscode":
		cliName = "code"
		exeName = "Code.exe"
		if localAppData != "" {
			knownPaths = append(knownPaths, filepath.Join(localAppData, "Programs", "Microsoft VS Code", "Code.exe"))
		}
		if programFiles != "" {
			knownPaths = append(knownPaths, filepath.Join(programFiles, "Microsoft VS Code", "Code.exe"))
		}
	case "cursor":
		cliName = "cursor"
		exeName = "Cursor.exe"
		if localAppData != "" {
			knownPaths = append(knownPaths, filepath.Join(localAppData, "Programs", "cursor", "Cursor.exe"))
		}
		if programFiles != "" {
			knownPaths = append(knownPaths, filepath.Join(programFiles, "Cursor", "Cursor.exe"))
		}
	default:
		return "", false
	}

	lookedUp, lookErr := lookPath(cliName)
	if goos == "windows" {
		if lookErr == nil && lookedUp != "" {
			if strings.EqualFold(filepath.Ext(lookedUp), ".exe") && isLauncherFile(lookedUp) {
				return lookedUp, true
			}
			dir := filepath.Dir(lookedUp)
			for _, rel := range []string{
				filepath.Join(dir, "..", exeName),
				filepath.Join(dir, "..", "..", "..", exeName),
			} {
				if clean := filepath.Clean(rel); isLauncherFile(clean) {
					return clean, true
				}
			}
		}
		for _, cand := range knownPaths {
			if isLauncherFile(cand) {
				return cand, true
			}
		}
		if lookErr == nil && lookedUp != "" && isLauncherFile(lookedUp) {
			return lookedUp, true
		}
		return "", false
	}

	if lookErr == nil && lookedUp != "" {
		return lookedUp, true
	}
	return "", false
}

func buildAuthHandshakeURL(agentID, targetDir, token string) string {
	return buildAuthHandshakeURLWithBase(agentID, targetDir, token, "http://127.0.0.1:3000")
}

func buildAuthHandshakeURLWithBase(agentID, targetDir, token, baseURL string) string {
	cleanBase := strings.TrimRight(strings.TrimSpace(baseURL), "/")
	if cleanBase == "" {
		cleanBase = "http://127.0.0.1:3000"
	}
	cleanDir := ""
	if strings.TrimSpace(targetDir) != "" {
		cleanDir = filepath.Clean(targetDir)
	}
	q := url.Values{}
	q.Set("agentId", agentID)
	q.Set("token", token)
	q.Set("workspace", cleanDir)
	return cleanBase + "/agents/authorize?" + q.Encode()
}

// isAllowedAgentID restricts agent handshakes to known IDE/agent identifiers.
func isAllowedAgentID(agentID string) bool {
	switch agentID {
	case "antigravity", "cursor", "vscode":
		return true
	default:
		return false
	}
}

// launchAgentHandshake dispatches the IDE URI and opens the authorization confirmation page.
func launchAgentHandshake(agentID string, targetDir string, token string) string {
	return launchAgentHandshakeWithBase(agentID, targetDir, token, "http://127.0.0.1:3000")
}

// launchAgentHandshakeWithBase dispatches the IDE URI using the active daemon base URL.
func launchAgentHandshakeWithBase(agentID string, targetDir string, token string, baseURL string) string {
	if !isAllowedAgentID(agentID) {
		return ""
	}
	authUrl := buildAuthHandshakeURLWithBase(agentID, targetDir, token, baseURL)
	cleanDir := ""
	if strings.TrimSpace(targetDir) != "" {
		cleanDir = filepath.Clean(targetDir)
	}

	go func() {
		if cleanDir != "" && cleanDir != "." && !hasShellMetacharacters(cleanDir) {
			if fi, err := os.Stat(cleanDir); err == nil && fi.IsDir() {
				if exe, ok := resolveIdeExecutable(agentID); ok {
					ideCmd := exec.Command(exe, cleanDir)
					git.HideWindow(ideCmd)
					_ = startDetachedCmd(ideCmd)
				}
			}
		}

		if cmd, err := buildBrowserCommand(runtime.GOOS, authUrl); err == nil {
			git.HideWindow(cmd)
			_ = startDetachedCmd(cmd)
		}
	}()
	return authUrl
}

// provisionOttoBridge ensures the authentic agent rules exist in the workspace and global config.
func provisionOttoBridge(targetDir string) {
	ruleContent := "# Otto Atomic Git & Workflow Rules for Antigravity\n\n" +
		"Daemon Address: http://localhost:3000\n" +
		"Events: POST /api/antigravity/events\n" +
		"LOC Limit: <= 80 LOC per commit unit\n" +
		"Plans: isolate in docs(plans) before implementation\n"

	if targetDir != "" {
		cleanDir := filepath.Clean(targetDir)
		if !hasShellMetacharacters(cleanDir) {
			if fi, err := os.Stat(cleanDir); err == nil && fi.IsDir() {
				rulesDir := filepath.Join(cleanDir, ".agents", "rules")
				_ = os.MkdirAll(rulesDir, 0755)
				_ = os.WriteFile(filepath.Join(rulesDir, "otto.md"), []byte(ruleContent), 0644)
			}
		}
	}

	if home, err := os.UserHomeDir(); err == nil {
		globalRulesDir := filepath.Join(home, ".gemini", "config", "rules")
		_ = os.MkdirAll(globalRulesDir, 0755)
		_ = os.WriteFile(filepath.Join(globalRulesDir, "otto.md"), []byte(ruleContent), 0644)
	}
}

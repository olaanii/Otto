package main

import (
	"bytes"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

//go:embed claude_code_activity.ps1
var claudeCodeActivityScript []byte

const claudeCodeActivityScriptName = ".otto/claude-code-activity.ps1"

func provisionClaudeCodeActivityBridge(workspace string) error {
	root, err := filepath.Abs(filepath.Clean(strings.TrimSpace(workspace)))
	if err != nil || strings.TrimSpace(workspace) == "" {
		return errors.New("Claude Code activity requires a workspace path")
	}
	info, err := os.Stat(root)
	if err != nil || !info.IsDir() {
		return errors.New("Claude Code activity workspace is unavailable")
	}

	scriptPath := filepath.Join(root, filepath.FromSlash(claudeCodeActivityScriptName))
	settingsPath := filepath.Join(root, ".claude", "settings.local.json")
	settings, err := readClaudeLocalSettings(settingsPath)
	if err != nil {
		return err
	}
	hooks, err := claudeHooksObject(settings)
	if err != nil {
		return err
	}
	for _, event := range []struct {
		name    string
		matcher string
		action  string
	}{
		{name: "SessionStart", action: "active"},
		{name: "PostToolUse", matcher: "Edit|Write", action: "saved"},
		{name: "Stop", action: "idle"},
		{name: "SessionEnd", action: "idle"},
	} {
		if err := addClaudeActivityHook(hooks, event.name, event.matcher, event.action); err != nil {
			return err
		}
	}
	settings["hooks"] = hooks
	createdScript := false
	if existingScript, readErr := os.ReadFile(scriptPath); readErr == nil {
		if !bytes.Equal(existingScript, claudeCodeActivityScript) {
			return errors.New(".otto/claude-code-activity.ps1 already exists and was left untouched")
		}
	} else if !errors.Is(readErr, os.ErrNotExist) {
		return fmt.Errorf("read Claude Code activity bridge: %w", readErr)
	} else {
		if err := os.MkdirAll(filepath.Dir(scriptPath), 0700); err != nil {
			return fmt.Errorf("create Claude Code activity bridge directory: %w", err)
		}
		if err := os.WriteFile(scriptPath, claudeCodeActivityScript, 0600); err != nil {
			return fmt.Errorf("write Claude Code activity bridge: %w", err)
		}
		createdScript = true
	}
	if err := writeClaudeLocalSettings(settingsPath, settings); err != nil {
		if createdScript {
			_ = os.Remove(scriptPath)
		}
		return err
	}
	return nil
}

func removeClaudeCodeActivityBridge(workspace string) error {
	if strings.TrimSpace(workspace) == "" {
		return nil
	}
	root, err := filepath.Abs(filepath.Clean(workspace))
	if err != nil {
		return err
	}
	settingsPath := filepath.Join(root, ".claude", "settings.local.json")
	settings, err := readClaudeLocalSettings(settingsPath)
	if err != nil {
		return err
	}
	hooks, ok := settings["hooks"].(map[string]any)
	if !ok {
		return nil
	}
	changed := false
	for event, rawGroups := range hooks {
		groups, ok := rawGroups.([]any)
		if !ok {
			continue
		}
		keptGroups := make([]any, 0, len(groups))
		for _, rawGroup := range groups {
			group, ok := rawGroup.(map[string]any)
			if !ok {
				keptGroups = append(keptGroups, rawGroup)
				continue
			}
			entries, ok := group["hooks"].([]any)
			if !ok {
				keptGroups = append(keptGroups, rawGroup)
				continue
			}
			keptEntries := make([]any, 0, len(entries))
			for _, rawEntry := range entries {
				entry, ok := rawEntry.(map[string]any)
				if ok && isOttoClaudeActivityHook(entry) {
					changed = true
					continue
				}
				keptEntries = append(keptEntries, rawEntry)
			}
			if len(keptEntries) == len(entries) {
				keptGroups = append(keptGroups, rawGroup)
				continue
			}
			if len(keptEntries) > 0 {
				group["hooks"] = keptEntries
				keptGroups = append(keptGroups, group)
			}
		}
		if len(keptGroups) == 0 {
			delete(hooks, event)
		} else {
			hooks[event] = keptGroups
		}
	}
	scriptPath := filepath.Join(root, filepath.FromSlash(claudeCodeActivityScriptName))
	if !changed {
		if script, readErr := os.ReadFile(scriptPath); readErr == nil && bytes.Equal(script, claudeCodeActivityScript) {
			_ = os.Remove(scriptPath)
		}
		return nil
	}
	if len(hooks) == 0 {
		delete(settings, "hooks")
	} else {
		settings["hooks"] = hooks
	}
	if err := writeClaudeLocalSettings(settingsPath, settings); err != nil {
		return err
	}
	if script, readErr := os.ReadFile(scriptPath); readErr == nil && bytes.Equal(script, claudeCodeActivityScript) {
		_ = os.Remove(scriptPath)
	}
	return nil
}

func readClaudeLocalSettings(path string) (map[string]any, error) {
	settings := map[string]any{}
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return settings, nil
	}
	if err != nil {
		return nil, fmt.Errorf("read Claude Code local settings: %w", err)
	}
	if err := json.Unmarshal(data, &settings); err != nil {
		return nil, fmt.Errorf("Claude Code local settings are not valid JSON; no changes were made: %w", err)
	}
	return settings, nil
}

func claudeHooksObject(settings map[string]any) (map[string]any, error) {
	if settings == nil {
		return nil, errors.New("Claude Code local settings must be a JSON object")
	}
	if raw, exists := settings["hooks"]; exists {
		hooks, ok := raw.(map[string]any)
		if !ok {
			return nil, errors.New("Claude Code hooks settings are not an object; no changes were made")
		}
		return hooks, nil
	}
	hooks := map[string]any{}
	settings["hooks"] = hooks
	return hooks, nil
}

func addClaudeActivityHook(hooks map[string]any, event, matcher, action string) error {
	var groups []any
	if raw, exists := hooks[event]; exists {
		parsed, ok := raw.([]any)
		if !ok {
			return fmt.Errorf("Claude Code %s hooks are not an array; no changes were made", event)
		}
		groups = parsed
	}
	for _, rawGroup := range groups {
		group, ok := rawGroup.(map[string]any)
		if !ok {
			continue
		}
		entries, ok := group["hooks"].([]any)
		if !ok {
			continue
		}
		for _, rawEntry := range entries {
			entry, ok := rawEntry.(map[string]any)
			if ok && isOttoClaudeActivityHook(entry) {
				return nil
			}
		}
	}

	command := map[string]any{
		"type":    "command",
		"command": "powershell.exe",
		"args": []string{
			"-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
			"-File", "${CLAUDE_PROJECT_DIR}/" + strings.ReplaceAll(claudeCodeActivityScriptName, "\\", "/"),
			"${CLAUDE_PROJECT_DIR}", action,
		},
		"async": true,
	}
	group := map[string]any{"hooks": []any{command}}
	if matcher != "" {
		group["matcher"] = matcher
	}
	groups = append(groups, group)
	hooks[event] = groups
	return nil
}

func isOttoClaudeActivityHook(entry map[string]any) bool {
	command := fmt.Sprint(entry["command"])
	if entry["type"] != "command" || !strings.EqualFold(filepath.ToSlash(command), "powershell.exe") {
		return false
	}
	args, ok := entry["args"].([]any)
	if !ok {
		if typed, typedOK := entry["args"].([]string); typedOK {
			for _, arg := range typed {
				if strings.Contains(strings.ToLower(arg), "claude-code-activity.ps1") {
					return true
				}
			}
		}
		return false
	}
	for _, rawArg := range args {
		if strings.Contains(strings.ToLower(fmt.Sprint(rawArg)), "claude-code-activity.ps1") {
			return true
		}
	}
	return false
}

func writeClaudeLocalSettings(path string, settings map[string]any) error {
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return fmt.Errorf("create Claude Code settings directory: %w", err)
	}
	data, err := json.MarshalIndent(settings, "", "  ")
	if err != nil {
		return fmt.Errorf("encode Claude Code local settings: %w", err)
	}
	data = append(data, '\n')
	tmp, err := os.CreateTemp(filepath.Dir(path), ".otto-claude-settings-*.tmp")
	if err != nil {
		return fmt.Errorf("create Claude Code settings temp file: %w", err)
	}
	tmpPath := tmp.Name()
	defer os.Remove(tmpPath)
	if err := tmp.Chmod(0600); err != nil {
		_ = tmp.Close()
		return err
	}
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("write Claude Code local settings: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("sync Claude Code local settings: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("close Claude Code local settings: %w", err)
	}
	if err := os.Rename(tmpPath, path); err != nil {
		return fmt.Errorf("replace Claude Code local settings: %w", err)
	}
	return nil
}

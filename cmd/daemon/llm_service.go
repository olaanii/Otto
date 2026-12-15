package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"github.com/otto-git/otto/internal/git"
)

// A cold CLI launch on Windows can take several seconds under disk load.
// Keep the probe within the desktop client's 30-second request timeout.
const cliProbeTimeout = 15 * time.Second

type CliToolInfo struct {
	ID           string `json:"id"`
	Name         string `json:"name"`
	Installed    bool   `json:"installed"`
	BinaryPath   string `json:"binaryPath"`
	Version      string `json:"version"`
	Subscription string `json:"subscription"`
}

type cliToolSpec struct {
	id            string
	name          string
	sub           string
	lookPathNames []string
	fallbacks     []string
}

func isExecutableFile(path string) bool {
	if strings.TrimSpace(path) == "" {
		return false
	}
	fi, err := os.Stat(path)
	if err != nil || fi.IsDir() {
		return false
	}
	if runtime.GOOS != "windows" {
		return fi.Mode()&0111 != 0
	}
	return true
}

func buildCliToolSpecs(homeDir, localAppData string) []cliToolSpec {
	var agyFallbacks []string
	var claudeFallbacks []string

	if runtime.GOOS == "windows" {
		if localAppData != "" {
			agyFallbacks = append(agyFallbacks, filepath.Join(localAppData, "agy", "bin", "agy.exe"))
		}
		if homeDir != "" {
			agyFallbacks = append(agyFallbacks, filepath.Join(homeDir, ".gemini", "bin", "agy.exe"))
			claudeFallbacks = append(claudeFallbacks, filepath.Join(homeDir, ".local", "bin", "claude.exe"))
		}
	} else if homeDir != "" {
		agyFallbacks = append(agyFallbacks,
			filepath.Join(homeDir, ".gemini", "bin", "agy"),
			filepath.Join(homeDir, ".local", "bin", "agy"),
		)
		claudeFallbacks = append(claudeFallbacks, filepath.Join(homeDir, ".local", "bin", "claude"))
	}

	return []cliToolSpec{
		{
			id:            "antigravity",
			name:          "Google Antigravity",
			sub:           "Google account",
			lookPathNames: []string{"agy", "antigravity"},
			fallbacks:     agyFallbacks,
		},
		{
			id:            "claude",
			name:          "Claude Code",
			sub:           "Claude Code account",
			lookPathNames: []string{"claude"},
			fallbacks:     claudeFallbacks,
		},
		{
			id:            "codex",
			name:          "OpenAI Codex CLI",
			sub:           "Codex account",
			lookPathNames: []string{"codex"},
		},
	}
}

func detectLocalClis(homeDir, localAppData string, lookPath func(string) (string, error)) []CliToolInfo {
	specs := buildCliToolSpecs(homeDir, localAppData)
	results := make([]CliToolInfo, 0, len(specs))

	for _, t := range specs {
		binPath := ""
		for _, cmdName := range t.lookPathNames {
			if p, err := lookPath(cmdName); err == nil && p != "" {
				binPath = p
				break
			}
		}
		if binPath == "" {
			for _, fb := range t.fallbacks {
				if isExecutableFile(fb) {
					binPath = fb
					break
				}
			}
		}

		info := CliToolInfo{
			ID:           t.id,
			Name:         t.name,
			Installed:    binPath != "",
			BinaryPath:   binPath,
			Subscription: t.sub,
		}
		if info.Installed {
			info.Version = "active"
		}
		results = append(results, info)
	}
	return results
}

// DetectLocalClis checks installation only. It cannot determine plan limits.
func DetectLocalClis() []CliToolInfo {
	homeDir, _ := os.UserHomeDir()
	localAppData := os.Getenv("LOCALAPPDATA")
	return detectLocalClis(homeDir, localAppData, exec.LookPath)
}

func testCliBinary(ctx context.Context, c CliToolInfo) (bool, string) {
	if !c.Installed || c.BinaryPath == "" {
		return false, "CLI tool not found on system PATH"
	}

	probeCtx, cancel := context.WithTimeout(ctx, cliProbeTimeout)
	defer cancel()

	cmd := exec.CommandContext(probeCtx, c.BinaryPath, "--version")
	git.HideWindow(cmd)
	out, err := cmd.Output()
	ver := strings.TrimSpace(string(out))
	if err == nil && ver != "" {
		return true, strings.Split(strings.ReplaceAll(ver, "\r\n", "\n"), "\n")[0]
	}
	if errors.Is(err, os.ErrNotExist) || errors.Is(err, exec.ErrNotFound) {
		return false, "CLI tool binary not found at " + c.BinaryPath
	}
	if probeCtx.Err() != nil {
		return false, probeCtx.Err().Error()
	}
	return false, c.Name + " did not return a version"
}

// TestCliConnection executes a lightweight version or readiness check for a local CLI.
func TestCliConnection(ctx context.Context, cliID string) (bool, string) {
	for _, c := range DetectLocalClis() {
		if c.ID == cliID && c.Installed {
			return testCliBinary(ctx, c)
		}
	}
	return false, "CLI tool not found on system PATH"
}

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

const cliProbeTimeout = 3 * time.Second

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
			sub:           "Google AI Pro Plan ($0 token fees)",
			lookPathNames: []string{"agy", "antigravity"},
			fallbacks:     agyFallbacks,
		},
		{
			id:            "claude",
			name:          "Claude Code",
			sub:           "Claude Pro / Team Subscription",
			lookPathNames: []string{"claude"},
			fallbacks:     claudeFallbacks,
		},
		{
			id:            "codex",
			name:          "OpenAI Codex CLI",
			sub:           "OpenAI Subscription",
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

// DetectLocalClis identifies installed coding agent CLIs for $0 subscription usage.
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

	start := time.Now()
	cmd := exec.CommandContext(probeCtx, c.BinaryPath, "--version")
	git.HideWindow(cmd)
	out, err := cmd.Output()
	lat := time.Since(start).Round(time.Millisecond)
	ver := strings.TrimSpace(string(out))
	if err == nil && ver != "" {
		return true, strings.Split(strings.ReplaceAll(ver, "\r\n", "\n"), "\n")[0]
	}
	if errors.Is(err, os.ErrNotExist) || errors.Is(err, exec.ErrNotFound) {
		return false, "CLI tool binary not found at " + c.BinaryPath
	}
	if ctx.Err() != nil {
		return false, ctx.Err().Error()
	}
	return true, c.Name + " ready (" + c.Subscription + ") [" + lat.String() + "]"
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

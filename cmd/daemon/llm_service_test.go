package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"
)

func init() {
	if os.Getenv("GO_WANT_CLI_VERSION_HELPER") == "1" && len(os.Args) > 1 && os.Args[1] == "--version" {
		fmt.Println("mock-cli 2.4.1")
		fmt.Println("commit deadbeef")
		os.Exit(0)
	}
}

func TestDetectLocalClis(t *testing.T) {
	clis := DetectLocalClis()
	if len(clis) == 0 {
		t.Fatal("Expected at least one CLI tool in detection list")
	}

	foundAntigravity := false
	for _, c := range clis {
		if c.ID == "antigravity" {
			foundAntigravity = true
			if !c.Installed {
				t.Log("Antigravity binary not found in standard paths")
			}
		}
	}
	if !foundAntigravity {
		t.Error("Expected antigravity tool definition in DetectLocalClis")
	}
}

func TestDetectLocalClisDynamicPathsAndMissingFallbacks(t *testing.T) {
	notFoundLookPath := func(string) (string, error) {
		return "", errors.New("not found")
	}

	emptyHome := t.TempDir()
	emptyLocal := t.TempDir()

	// Missing fallback files must NOT be reported as installed (catches old filepath.IsAbs bug).
	clis := detectLocalClis(emptyHome, emptyLocal, notFoundLookPath)
	for _, c := range clis {
		if c.Installed || c.BinaryPath != "" {
			t.Fatalf("expected %s to not be installed when absent, got installed=%v path=%q", c.ID, c.Installed, c.BinaryPath)
		}
	}

	// A directory at the fallback path must NOT be treated as a binary.
	var agyFallback, geminiFallback, claudeFallback string
	if runtime.GOOS == "windows" {
		agyFallback = filepath.Join(emptyLocal, "agy", "bin", "agy.exe")
		geminiFallback = filepath.Join(emptyHome, ".gemini", "bin", "agy.exe")
		claudeFallback = filepath.Join(emptyHome, ".local", "bin", "claude.exe")
	} else {
		agyFallback = filepath.Join(emptyHome, ".gemini", "bin", "agy")
		geminiFallback = agyFallback
		claudeFallback = filepath.Join(emptyHome, ".local", "bin", "claude")
	}

	if err := os.MkdirAll(agyFallback, 0755); err != nil {
		t.Fatal(err)
	}
	clis = detectLocalClis(emptyHome, emptyLocal, notFoundLookPath)
	for _, c := range clis {
		if c.ID == "antigravity" && c.Installed {
			t.Fatalf("directory at %s must not be detected as an installed binary", agyFallback)
		}
	}
	_ = os.RemoveAll(agyFallback)

	// Real files in dynamic user paths must be detected cleanly.
	createExec := func(p string) {
		t.Helper()
		if err := os.MkdirAll(filepath.Dir(p), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte("stub"), 0755); err != nil {
			t.Fatal(err)
		}
	}

	createExec(agyFallback)
	createExec(claudeFallback)
	clis = detectLocalClis(emptyHome, emptyLocal, notFoundLookPath)
	byID := make(map[string]CliToolInfo, len(clis))
	for _, c := range clis {
		byID[c.ID] = c
	}
	if !byID["antigravity"].Installed || byID["antigravity"].BinaryPath != agyFallback {
		t.Fatalf("antigravity detection mismatch: got %+v, want path %s", byID["antigravity"], agyFallback)
	}
	if byID["antigravity"].Version != "" {
		t.Fatalf("installation detection must not claim a verified version, got %q", byID["antigravity"].Version)
	}
	if !byID["claude"].Installed || byID["claude"].BinaryPath != claudeFallback {
		t.Fatalf("claude detection mismatch: got %+v, want path %s", byID["claude"], claudeFallback)
	}
	if byID["claude"].Version != "" {
		t.Fatalf("installation detection must not claim a verified version, got %q", byID["claude"].Version)
	}
	if byID["codex"].Installed {
		t.Fatalf("codex should not be installed without LookPath hit: %+v", byID["codex"])
	}

	// On Windows, verify %USERPROFILE%\.gemini\bin\agy.exe fallback works when LOCALAPPDATA lacks agy.
	if runtime.GOOS == "windows" {
		noLocalHome := t.TempDir()
		geminiFallback = filepath.Join(noLocalHome, ".gemini", "bin", "agy.exe")
		createExec(geminiFallback)
		res := detectLocalClis(noLocalHome, t.TempDir(), notFoundLookPath)
		if res[0].ID != "antigravity" || !res[0].Installed || res[0].BinaryPath != geminiFallback {
			t.Fatalf("expected .gemini/bin/agy.exe fallback, got %+v", res[0])
		}
	}

	// LookPath resolution for agy, claude, codex takes precedence over fallbacks.
	resolvedLookPath := func(name string) (string, error) {
		switch name {
		case "agy", "claude", "codex":
			return filepath.Join(emptyHome, "bin", name), nil
		default:
			return "", errors.New("not found")
		}
	}
	res := detectLocalClis(emptyHome, emptyLocal, resolvedLookPath)
	for _, c := range res {
		if !c.Installed {
			t.Fatalf("expected %s installed via LookPath", c.ID)
		}
	}
}

func TestTestCliBinaryDirectExec(t *testing.T) {
	t.Setenv("GO_WANT_CLI_VERSION_HELPER", "1")
	ctx := context.Background()

	ok, msg := testCliBinary(ctx, CliToolInfo{
		ID:           "claude",
		Name:         "Claude Code",
		Installed:    true,
		BinaryPath:   os.Args[0],
		Subscription: "Claude Pro",
	})
	if !ok || msg != "mock-cli 2.4.1" {
		t.Fatalf("testCliBinary = (%v, %q), want (true, %q)", ok, msg, "mock-cli 2.4.1")
	}

	missingPath := filepath.Join(t.TempDir(), "does-not-exist-cli")
	okMissing, msgMissing := testCliBinary(ctx, CliToolInfo{
		ID:         "claude",
		Name:       "Claude Code",
		Installed:  true,
		BinaryPath: missingPath,
	})
	if okMissing {
		t.Fatalf("expected failure for missing binary path, got ok=true: %s", msgMissing)
	}
}

func TestCLIProbeHonorsCallerCancellation(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	ok, msg := testCliBinary(ctx, CliToolInfo{Installed: true, BinaryPath: os.Args[0]})
	if ok || msg != context.Canceled.Error() {
		t.Fatalf("cancelled probe returned (%v, %q)", ok, msg)
	}
}

func TestTestCliConnectionNonExistent(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()

	ok, msg := TestCliConnection(ctx, "non_existent_cli_12345")
	if ok {
		t.Errorf("Expected failure for non-existent CLI, got ok=true: %s", msg)
	}
}

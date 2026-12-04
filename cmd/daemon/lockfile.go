package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

// DaemonLockfile describes the active Otto daemon runtime metadata written for IDE/CLI discovery.
type DaemonLockfile struct {
	PID       int    `json:"pid"`
	Port      int    `json:"port"`
	URL       string `json:"url"`
	Nonce     string `json:"nonce"`
	StartedAt string `json:"startedAt"`
}

// DefaultLockfilePath returns the OS-appropriate path to Otto's daemon discovery lockfile.
func DefaultLockfilePath() string {
	homeDir, _ := os.UserHomeDir()
	switch runtime.GOOS {
	case "windows":
		base := strings.TrimSpace(os.Getenv("LOCALAPPDATA"))
		if base == "" {
			if homeDir != "" {
				base = filepath.Join(homeDir, "AppData", "Local")
			} else {
				base, _ = os.UserConfigDir()
			}
		}
		return filepath.Join(base, "Otto", "daemon.json")
	case "darwin":
		if homeDir != "" {
			return filepath.Join(homeDir, "Library", "Application Support", "Otto", "daemon.json")
		}
		base, _ := os.UserConfigDir()
		return filepath.Join(base, "Otto", "daemon.json")
	default:
		base := strings.TrimSpace(os.Getenv("XDG_RUNTIME_DIR"))
		if base == "" {
			base = strings.TrimSpace(os.Getenv("XDG_STATE_HOME"))
		}
		if base == "" && homeDir != "" {
			base = filepath.Join(homeDir, ".local", "state")
		}
		return filepath.Join(base, "otto", "daemon.json")
	}
}

func generateRandomToken(numBytes int) (string, error) {
	if numBytes <= 0 {
		numBytes = 32
	}
	buf := make([]byte, numBytes)
	if _, err := rand.Read(buf); err != nil {
		return "", fmt.Errorf("generate cryptographic token: %w", err)
	}
	return hex.EncodeToString(buf), nil
}

// WriteLockfile atomically writes daemon runtime metadata (PID, port, loopback URL, nonce) to path.
func WriteLockfile(path string, port int, nonce string) (*DaemonLockfile, error) {
	if strings.TrimSpace(path) == "" {
		return nil, errors.New("lockfile path is required")
	}
	if port < 1 || port > 65535 {
		return nil, fmt.Errorf("invalid port %d", port)
	}
	if strings.TrimSpace(nonce) == "" {
		return nil, errors.New("daemon nonce is required")
	}

	info := &DaemonLockfile{
		PID:       os.Getpid(),
		Port:      port,
		URL:       fmt.Sprintf("http://127.0.0.1:%d", port),
		Nonce:     nonce,
		StartedAt: time.Now().UTC().Format(time.RFC3339),
	}

	payload, err := json.MarshalIndent(info, "", "  ")
	if err != nil {
		return nil, fmt.Errorf("encode lockfile: %w", err)
	}

	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, fmt.Errorf("create lockfile dir: %w", err)
	}

	tmp, err := os.CreateTemp(dir, ".daemon-*.tmp")
	if err != nil {
		return nil, fmt.Errorf("create temp lockfile: %w", err)
	}
	tmpName := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpName)
		}
	}()

	if _, err := tmp.Write(payload); err != nil {
		_ = tmp.Close()
		return nil, fmt.Errorf("write temp lockfile: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return nil, fmt.Errorf("sync temp lockfile: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return nil, fmt.Errorf("close temp lockfile: %w", err)
	}
	_ = os.Chmod(tmpName, 0600)

	if err := os.Rename(tmpName, path); err != nil {
		return nil, fmt.Errorf("commit lockfile: %w", err)
	}
	cleanup = false
	return info, nil
}

// RemoveLockfile deletes the daemon lockfile if present.
func RemoveLockfile(path string) error {
	if strings.TrimSpace(path) == "" {
		return nil
	}
	err := os.Remove(path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	return err
}

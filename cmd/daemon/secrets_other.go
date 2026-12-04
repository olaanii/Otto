//go:build !windows

package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
)

// SaveEncryptedSecrets writes secrets atomically with 0600 permissions on non-Windows platforms.
func SaveEncryptedSecrets(path string, payload []byte) error {
	if strings.TrimSpace(path) == "" {
		return errors.New("secrets path is required")
	}

	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return fmt.Errorf("create secrets dir: %w", err)
	}

	tmp, err := os.CreateTemp(dir, ".secrets-*.tmp")
	if err != nil {
		return fmt.Errorf("create temp secrets file: %w", err)
	}
	tmpName := tmp.Name()
	cleanup := true
	defer func() {
		if cleanup {
			_ = os.Remove(tmpName)
		}
	}()

	if err := tmp.Chmod(0600); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("chmod temp secrets file: %w", err)
	}
	if _, err := tmp.Write(payload); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("write secrets file: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("sync secrets file: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("close secrets file: %w", err)
	}

	if err := os.Rename(tmpName, path); err != nil {
		return fmt.Errorf("commit secrets file: %w", err)
	}
	cleanup = false
	return nil
}

// LoadEncryptedSecrets reads secret payload bytes from a restricted file on non-Windows platforms.
func LoadEncryptedSecrets(path string) ([]byte, error) {
	if strings.TrimSpace(path) == "" {
		return nil, errors.New("secrets path is required")
	}
	return os.ReadFile(path)
}

// DefaultSecretsPath returns the default per-user secret vault path on non-Windows platforms.
func DefaultSecretsPath() string {
	base, err := os.UserConfigDir()
	if err != nil || base == "" {
		if home, hErr := os.UserHomeDir(); hErr == nil && home != "" {
			base = filepath.Join(home, ".config")
		}
	}
	return filepath.Join(base, "Otto", "secrets.bin")
}

// SecretVault stores key-value secrets persisted to a restricted 0600 file on non-Windows platforms.
type SecretVault struct {
	mu   sync.RWMutex
	path string
	data map[string]string
}

// NewSecretVault opens or initializes a SecretVault at path (defaulting to DefaultSecretsPath when empty).
func NewSecretVault(path string) (*SecretVault, error) {
	if strings.TrimSpace(path) == "" {
		path = DefaultSecretsPath()
	}
	v := &SecretVault{
		path: path,
		data: make(map[string]string),
	}

	plain, err := LoadEncryptedSecrets(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return v, nil
		}
		return nil, err
	}
	if len(plain) > 0 {
		if err := json.Unmarshal(plain, &v.data); err != nil {
			return nil, fmt.Errorf("decode secret vault: %w", err)
		}
		if v.data == nil {
			v.data = make(map[string]string)
		}
	}
	return v, nil
}

// Path returns the backing file path for the secret vault.
func (v *SecretVault) Path() string {
	return v.path
}

// Get retrieves a secret value by key.
func (v *SecretVault) Get(key string) (string, bool) {
	v.mu.RLock()
	defer v.mu.RUnlock()
	val, ok := v.data[key]
	return val, ok
}

// Set stores or updates a secret value and persists the vault to disk.
func (v *SecretVault) Set(key, val string) error {
	if key == "" {
		return errors.New("secret key cannot be empty")
	}
	v.mu.Lock()
	defer v.mu.Unlock()

	next := cloneSecretMap(v.data)
	next[key] = val
	if err := persistSecretMap(v.path, next); err != nil {
		return err
	}
	v.data = next
	return nil
}

// Delete removes a secret key and persists the updated vault to disk.
func (v *SecretVault) Delete(key string) error {
	v.mu.Lock()
	defer v.mu.Unlock()

	if _, exists := v.data[key]; !exists {
		return nil
	}
	next := cloneSecretMap(v.data)
	delete(next, key)
	if err := persistSecretMap(v.path, next); err != nil {
		return err
	}
	v.data = next
	return nil
}

// Keys returns the sorted list of stored secret keys.
func (v *SecretVault) Keys() []string {
	v.mu.RLock()
	defer v.mu.RUnlock()

	keys := make([]string, 0, len(v.data))
	for k := range v.data {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

func cloneSecretMap(src map[string]string) map[string]string {
	dst := make(map[string]string, len(src))
	for k, val := range src {
		dst[k] = val
	}
	return dst
}

func persistSecretMap(path string, data map[string]string) error {
	payload, err := json.Marshal(data)
	if err != nil {
		return fmt.Errorf("encode secret vault: %w", err)
	}
	return SaveEncryptedSecrets(path, payload)
}

// focusOttoWindowPlatform activates the Otto desktop window on macOS.
func focusOttoWindowPlatform() {
	if runtime.GOOS == "darwin" {
		_ = exec.Command("osascript", "-e", `tell application "Otto" to activate`).Run()
	}
}

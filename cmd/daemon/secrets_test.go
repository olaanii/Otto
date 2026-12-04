package main

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"runtime"
	"sync"
	"testing"
)

func TestEncryptedSecretsRoundTrip(t *testing.T) {
	path := filepath.Join(t.TempDir(), "nested", "secrets.bin")
	plaintext := []byte(`{"openai":"secret-api-key","github":"ghp_sensitive_token_987"}`)

	if err := SaveEncryptedSecrets(path, plaintext); err != nil {
		t.Fatalf("SaveEncryptedSecrets failed: %v", err)
	}

	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("ReadFile failed: %v", err)
	}
	if len(raw) == 0 {
		t.Fatal("expected non-empty encrypted secrets file")
	}

	if runtime.GOOS == "windows" {
		if bytes.Contains(raw, []byte("secret-api-key")) {
			t.Fatal("ciphertext on disk must not contain plaintext API key")
		}
		if bytes.Contains(raw, []byte("ghp_sensitive_token_987")) {
			t.Fatal("ciphertext on disk must not contain plaintext GitHub token")
		}
		if bytes.Equal(raw, plaintext) {
			t.Fatal("ciphertext on disk must differ from plaintext")
		}
	}

	loaded, err := LoadEncryptedSecrets(path)
	if err != nil {
		t.Fatalf("LoadEncryptedSecrets failed: %v", err)
	}
	if !bytes.Equal(loaded, plaintext) {
		t.Fatalf("decrypted payload mismatch: got %q, want %q", string(loaded), string(plaintext))
	}
}

func TestEncryptedSecretsEmptyAndErrors(t *testing.T) {
	path := filepath.Join(t.TempDir(), "empty.bin")

	if err := SaveEncryptedSecrets(path, []byte{}); err != nil {
		t.Fatalf("SaveEncryptedSecrets(empty) failed: %v", err)
	}
	loaded, err := LoadEncryptedSecrets(path)
	if err != nil {
		t.Fatalf("LoadEncryptedSecrets(empty) failed: %v", err)
	}
	if len(loaded) != 0 {
		t.Fatalf("expected empty decrypted payload, got %d bytes", len(loaded))
	}

	missingPath := filepath.Join(t.TempDir(), "missing.bin")
	if _, err := LoadEncryptedSecrets(missingPath); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("expected os.ErrNotExist for missing file, got %v", err)
	}

	if err := SaveEncryptedSecrets("", []byte("abc")); err == nil {
		t.Fatal("expected error for empty save path")
	}
	if _, err := LoadEncryptedSecrets(""); err == nil {
		t.Fatal("expected error for empty load path")
	}

	if runtime.GOOS == "windows" {
		corruptPath := filepath.Join(t.TempDir(), "corrupt.bin")
		if err := os.WriteFile(corruptPath, []byte("not-a-valid-dpapi-blob"), 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := LoadEncryptedSecrets(corruptPath); err == nil {
			t.Fatal("expected error when decrypting corrupted DPAPI blob")
		}
	}
}

func TestSecretVaultCRUDAndPersistence(t *testing.T) {
	vaultPath := filepath.Join(t.TempDir(), "vault", "secrets.bin")

	vault, err := NewSecretVault(vaultPath)
	if err != nil {
		t.Fatalf("NewSecretVault failed: %v", err)
	}
	if vault.Path() != vaultPath {
		t.Fatalf("unexpected vault path: got %q, want %q", vault.Path(), vaultPath)
	}
	if got := vault.Keys(); len(got) != 0 {
		t.Fatalf("expected empty initial Keys, got %v", got)
	}
	if _, ok := vault.Get("missing"); ok {
		t.Fatal("expected missing key lookup to return ok=false")
	}
	if err := vault.Set("", "value"); err == nil {
		t.Fatal("expected error when setting empty secret key")
	}

	if err := vault.Set("openai", "secret-api-key"); err != nil {
		t.Fatalf("Set(openai) failed: %v", err)
	}
	if err := vault.Set("github", "ghp_secret_abc123"); err != nil {
		t.Fatalf("Set(github) failed: %v", err)
	}

	if runtime.GOOS == "windows" {
		raw, err := os.ReadFile(vaultPath)
		if err != nil {
			t.Fatalf("ReadFile(vaultPath) failed: %v", err)
		}
		if bytes.Contains(raw, []byte("secret-api-key")) || bytes.Contains(raw, []byte("ghp_secret_abc123")) {
			t.Fatal("SecretVault persisted plaintext secret to disk")
		}
	}

	wantKeys := []string{"github", "openai"}
	if got := vault.Keys(); !reflect.DeepEqual(got, wantKeys) {
		t.Fatalf("Keys() mismatch: got %v, want %v", got, wantKeys)
	}

	// Re-open vault from disk to verify full persistence across instances.
	reopened, err := NewSecretVault(vaultPath)
	if err != nil {
		t.Fatalf("NewSecretVault(reopen) failed: %v", err)
	}
	if val, ok := reopened.Get("openai"); !ok || val != "secret-api-key" {
		t.Fatalf("reopened Get(openai) = (%q, %v), want (%q, true)", val, ok, "secret-api-key")
	}
	if val, ok := reopened.Get("github"); !ok || val != "ghp_secret_abc123" {
		t.Fatalf("reopened Get(github) = (%q, %v), want (%q, true)", val, ok, "ghp_secret_abc123")
	}

	if err := reopened.Delete("openai"); err != nil {
		t.Fatalf("Delete(openai) failed: %v", err)
	}
	if err := reopened.Delete("nonexistent"); err != nil {
		t.Fatalf("Delete(nonexistent) failed: %v", err)
	}
	if _, ok := reopened.Get("openai"); ok {
		t.Fatal("expected deleted key openai to be absent")
	}

	reopened2, err := NewSecretVault(vaultPath)
	if err != nil {
		t.Fatalf("NewSecretVault(reopen2) failed: %v", err)
	}
	if got := reopened2.Keys(); !reflect.DeepEqual(got, []string{"github"}) {
		t.Fatalf("persisted Keys() after delete = %v, want [github]", got)
	}
}

func TestSecretVaultConcurrency(t *testing.T) {
	vaultPath := filepath.Join(t.TempDir(), "concurrent.bin")
	vault, err := NewSecretVault(vaultPath)
	if err != nil {
		t.Fatalf("NewSecretVault failed: %v", err)
	}

	const workers = 6
	var wg sync.WaitGroup
	errs := make(chan error, workers)
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func(id int) {
			defer wg.Done()
			key := fmt.Sprintf("key-%d", id)
			val := fmt.Sprintf("secret-val-%d", id)
			if err := vault.Set(key, val); err != nil {
				errs <- err
				return
			}
			got, ok := vault.Get(key)
			if !ok || got != val {
				errs <- fmt.Errorf("key %s mismatch: got (%q, %v), want (%q, true)", key, got, ok, val)
			}
		}(i)
	}
	wg.Wait()
	close(errs)

	for err := range errs {
		t.Fatal(err)
	}
	if len(vault.Keys()) != workers {
		t.Fatalf("expected %d keys, got %d", workers, len(vault.Keys()))
	}
}

func TestDefaultSecretsPath(t *testing.T) {
	if runtime.GOOS == "windows" {
		customLocal := filepath.Join(t.TempDir(), "LocalAppData")
		t.Setenv("LOCALAPPDATA", customLocal)
		got := DefaultSecretsPath()
		want := filepath.Join(customLocal, "Otto", "secrets.bin")
		if got != want {
			t.Fatalf("DefaultSecretsPath() = %q, want %q", got, want)
		}
	} else {
		got := DefaultSecretsPath()
		suffix := filepath.Join("Otto", "secrets.bin")
		if len(got) < len(suffix) || got[len(got)-len(suffix):] != suffix {
			t.Fatalf("DefaultSecretsPath() = %q, expected suffix %q", got, suffix)
		}
	}
}

func TestFocusOttoWindowPlatformSafe(t *testing.T) {
	// Should safely no-op if Otto window is not open without spawning errors or panicking.
	focusOttoWindowPlatform()
}

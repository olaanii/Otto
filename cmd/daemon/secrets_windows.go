//go:build windows

package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
	"syscall"
	"unsafe"
)

const (
	cryptProtectUIForbidden = 0x1
	swRestore               = 9
)

var (
	crypt32DLL             = syscall.NewLazyDLL("crypt32.dll")
	procCryptProtectData   = crypt32DLL.NewProc("CryptProtectData")
	procCryptUnprotectData = crypt32DLL.NewProc("CryptUnprotectData")

	kernel32DLL   = syscall.NewLazyDLL("kernel32.dll")
	procLocalFree = kernel32DLL.NewProc("LocalFree")

	user32DLL               = syscall.NewLazyDLL("user32.dll")
	procFindWindowW         = user32DLL.NewProc("FindWindowW")
	procIsIconic            = user32DLL.NewProc("IsIconic")
	procShowWindow          = user32DLL.NewProc("ShowWindow")
	procSetForegroundWindow = user32DLL.NewProc("SetForegroundWindow")
)

type dataBlob struct {
	cbData uint32
	pbData *byte
}

func protectBytes(plaintext []byte) ([]byte, error) {
	var dummy byte
	inBlob := dataBlob{
		cbData: uint32(len(plaintext)),
		pbData: &dummy,
	}
	if len(plaintext) > 0 {
		inBlob.pbData = &plaintext[0]
	}

	var outBlob dataBlob
	r1, _, callErr := procCryptProtectData.Call(
		uintptr(unsafe.Pointer(&inBlob)),
		0,
		0,
		0,
		0,
		cryptProtectUIForbidden,
		uintptr(unsafe.Pointer(&outBlob)),
	)
	runtime.KeepAlive(plaintext)
	if r1 == 0 {
		return nil, fmt.Errorf("CryptProtectData failed: %w", callErr)
	}
	if outBlob.pbData != nil {
		defer procLocalFree.Call(uintptr(unsafe.Pointer(outBlob.pbData)))
	}
	if outBlob.cbData == 0 || outBlob.pbData == nil {
		return []byte{}, nil
	}

	out := make([]byte, outBlob.cbData)
	copy(out, unsafe.Slice(outBlob.pbData, outBlob.cbData))
	return out, nil
}

func unprotectBytes(ciphertext []byte) ([]byte, error) {
	if len(ciphertext) == 0 {
		return nil, errors.New("encrypted secret payload is empty")
	}

	inBlob := dataBlob{
		cbData: uint32(len(ciphertext)),
		pbData: &ciphertext[0],
	}
	var outBlob dataBlob
	r1, _, callErr := procCryptUnprotectData.Call(
		uintptr(unsafe.Pointer(&inBlob)),
		0,
		0,
		0,
		0,
		cryptProtectUIForbidden,
		uintptr(unsafe.Pointer(&outBlob)),
	)
	runtime.KeepAlive(ciphertext)
	if r1 == 0 {
		return nil, fmt.Errorf("CryptUnprotectData failed: %w", callErr)
	}
	if outBlob.pbData != nil {
		defer procLocalFree.Call(uintptr(unsafe.Pointer(outBlob.pbData)))
	}
	if outBlob.cbData == 0 || outBlob.pbData == nil {
		return []byte{}, nil
	}

	out := make([]byte, outBlob.cbData)
	copy(out, unsafe.Slice(outBlob.pbData, outBlob.cbData))
	return out, nil
}

// SaveEncryptedSecrets encrypts payload with Windows DPAPI (current user scope) and writes it atomically to path.
func SaveEncryptedSecrets(path string, payload []byte) error {
	if strings.TrimSpace(path) == "" {
		return errors.New("secrets path is required")
	}
	encrypted, err := protectBytes(payload)
	if err != nil {
		return err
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

	if _, err := tmp.Write(encrypted); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("write encrypted secrets: %w", err)
	}
	if err := tmp.Sync(); err != nil {
		_ = tmp.Close()
		return fmt.Errorf("sync encrypted secrets: %w", err)
	}
	if err := tmp.Close(); err != nil {
		return fmt.Errorf("close encrypted secrets: %w", err)
	}
	_ = os.Chmod(tmpName, 0600)

	if err := os.Rename(tmpName, path); err != nil {
		return fmt.Errorf("commit secrets file: %w", err)
	}
	cleanup = false
	return nil
}

// LoadEncryptedSecrets reads and decrypts a Windows DPAPI-protected secret blob from path.
func LoadEncryptedSecrets(path string) ([]byte, error) {
	if strings.TrimSpace(path) == "" {
		return nil, errors.New("secrets path is required")
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return unprotectBytes(raw)
}

// DefaultSecretsPath returns the default per-user Windows secret vault path under %LOCALAPPDATA%\Otto\secrets.bin.
func DefaultSecretsPath() string {
	base := os.Getenv("LOCALAPPDATA")
	if base == "" {
		if home, err := os.UserHomeDir(); err == nil && home != "" {
			base = filepath.Join(home, "AppData", "Local")
		} else {
			base, _ = os.UserConfigDir()
		}
	}
	return filepath.Join(base, "Otto", "secrets.bin")
}

// SecretVault stores key-value secrets encrypted at rest via Windows DPAPI.
type SecretVault struct {
	mu   sync.RWMutex
	path string
	data map[string]string
}

// NewSecretVault opens or initializes an encrypted SecretVault at path (defaulting to DefaultSecretsPath when empty).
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

// Set stores or updates a secret value and persists the encrypted vault to disk.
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

// Delete removes a secret key and persists the updated encrypted vault to disk.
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

func findWindowHandle(titles ...string) uintptr {
	for _, title := range titles {
		ptr, err := syscall.UTF16PtrFromString(title)
		if err != nil {
			continue
		}
		hwnd, _, _ := procFindWindowW.Call(0, uintptr(unsafe.Pointer(ptr)))
		runtime.KeepAlive(ptr)
		if hwnd != 0 {
			return hwnd
		}
	}
	return 0
}

// focusOttoWindowPlatform activates an open Otto desktop window via direct Win32 calls without spawning PowerShell.
func focusOttoWindowPlatform() {
	hwnd := findWindowHandle("Otto", "otto_frontend")
	if hwnd == 0 {
		return
	}
	iconic, _, _ := procIsIconic.Call(hwnd)
	if iconic != 0 {
		_, _, _ = procShowWindow.Call(hwnd, swRestore)
	}
	_, _, _ = procSetForegroundWindow.Call(hwnd)
}

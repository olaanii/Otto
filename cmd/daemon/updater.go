package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

// appVersion is injected at build time via:
// -ldflags="-X main.appVersion=1.0.1"
var appVersion = "1.0.0"

const defaultUpdateManifestURL = "https://github.com/olaanii/Otto/releases/latest/download/latest.json"

// UpdateManifest describes the latest published Windows installer release.
type UpdateManifest struct {
	Version      string `json:"version"`
	InstallerURL string `json:"installerUrl"`
	SHA256       string `json:"sha256"`
	FileName     string `json:"fileName,omitempty"`
	ReleaseNotes string `json:"releaseNotes,omitempty"`
	ReleasedAt   string `json:"releasedAt,omitempty"`
}

// UpdateStatus represents the current auto-update state exposed to the UI.
type UpdateStatus struct {
	State          string `json:"status"`
	CurrentVersion string `json:"currentVersion"`
	LatestVersion  string `json:"latestVersion,omitempty"`
	ReleaseNotes   string `json:"releaseNotes,omitempty"`
	InstallerPath  string `json:"installerPath,omitempty"`
	ReleaseURL     string `json:"releaseUrl,omitempty"`
	Error          string `json:"error,omitempty"`
	UpdatedAt      string `json:"updatedAt,omitempty"`
}

// UpdateManager checks for new Otto releases, downloads and verifies installers
// silently in the background, and spawns the silent upgrader on user request.
type UpdateManager struct {
	mu             sync.RWMutex
	currentVersion string
	manifestURL    string
	updatesDir     string
	httpClient     *http.Client
	status         UpdateStatus
	onReady        func(UpdateStatus)
	checkMu        sync.Mutex
}

// NewUpdateManager constructs an UpdateManager with sensible defaults.
func NewUpdateManager(onReady func(UpdateStatus)) *UpdateManager {
	manifestURL := strings.TrimSpace(os.Getenv("OTTO_UPDATE_MANIFEST_URL"))
	if manifestURL == "" {
		manifestURL = defaultUpdateManifestURL
	}
	return NewUpdateManagerWithConfig(appVersion, manifestURL, defaultUpdatesDir(), nil, onReady)
}

// NewUpdateManagerWithConfig constructs an UpdateManager with explicit settings (useful for tests).
func NewUpdateManagerWithConfig(
	currentVersion string,
	manifestURL string,
	updatesDir string,
	client *http.Client,
	onReady func(UpdateStatus),
) *UpdateManager {
	if strings.TrimSpace(currentVersion) == "" {
		currentVersion = "1.0.0"
	}
	if client == nil {
		client = &http.Client{Timeout: 5 * time.Minute}
	}
	return &UpdateManager{
		currentVersion: normalizeSemverString(currentVersion),
		manifestURL:    strings.TrimSpace(manifestURL),
		updatesDir:     updatesDir,
		httpClient:     client,
		onReady:        onReady,
		status: UpdateStatus{
			State:          "idle",
			CurrentVersion: normalizeSemverString(currentVersion),
			ReleaseURL:     "https://github.com/olaanii/Otto/releases",
		},
	}
}

func defaultUpdatesDir() string {
	if localAppData := strings.TrimSpace(os.Getenv("LOCALAPPDATA")); localAppData != "" {
		return filepath.Join(localAppData, "Otto", "updates")
	}
	home, err := os.UserHomeDir()
	if err != nil || strings.TrimSpace(home) == "" {
		return filepath.Join(".", ".data", "updates")
	}
	return filepath.Join(home, ".otto", "updates")
}

// Status returns a thread-safe snapshot of the current update state.
func (m *UpdateManager) Status() UpdateStatus {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.status
}

func (m *UpdateManager) setStatus(fn func(*UpdateStatus)) UpdateStatus {
	m.mu.Lock()
	fn(&m.status)
	m.status.UpdatedAt = time.Now().UTC().Format(time.RFC3339)
	snap := m.status
	m.mu.Unlock()
	return snap
}

// StartBackgroundLoop periodically checks for updates without blocking the caller.
func (m *UpdateManager) StartBackgroundLoop(ctx context.Context) {
	if strings.EqualFold(strings.TrimSpace(os.Getenv("OTTO_DISABLE_AUTO_UPDATE")), "1") {
		return
	}
	go func() {
		// Short startup delay so initial UI/workspace startup is never contended.
		select {
		case <-ctx.Done():
			return
		case <-time.After(10 * time.Second):
		}

		if _, err := m.CheckAndDownload(ctx); err != nil {
			log.Printf("Otto auto-update check notice: %v", err)
		}

		ticker := time.NewTicker(4 * time.Hour)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				if _, err := m.CheckAndDownload(ctx); err != nil {
					log.Printf("Otto periodic auto-update check notice: %v", err)
				}
			}
		}
	}()
}

// CheckAndDownload queries the manifest URL, compares semver, and downloads + verifies
// the installer if a newer version is available.
func (m *UpdateManager) CheckAndDownload(ctx context.Context) (UpdateStatus, error) {
	if m.manifestURL == "" {
		return m.Status(), errors.New("update manifest URL is not configured")
	}

	m.checkMu.Lock()
	defer m.checkMu.Unlock()

	curSnap := m.Status()
	if curSnap.State == "applying" {
		return curSnap, nil
	}

	m.setStatus(func(s *UpdateStatus) {
		s.State = "checking"
		s.Error = ""
	})

	manifest, err := m.fetchManifest(ctx)
	if err != nil {
		snap := m.setStatus(func(s *UpdateStatus) {
			if s.InstallerPath != "" {
				s.State = "ready"
			} else {
				s.State = "error"
			}
			s.Error = err.Error()
		})
		return snap, err
	}

	latestVer := normalizeSemverString(manifest.Version)
	if compareSemver(latestVer, m.currentVersion) <= 0 {
		snap := m.setStatus(func(s *UpdateStatus) {
			s.State = "idle"
			s.LatestVersion = latestVer
			s.ReleaseNotes = manifest.ReleaseNotes
			s.Error = ""
		})
		return snap, nil
	}

	// If we already verified this exact version's installer on disk, reuse it.
	safeVer := sanitizeVersionFilename(latestVer)
	targetName := fmt.Sprintf("Otto-Setup-%s.exe", safeVer)
	targetPath := filepath.Join(m.updatesDir, targetName)
	if expectedHash := strings.ToLower(strings.TrimSpace(manifest.SHA256)); expectedHash != "" {
		if ok, _ := verifyFileSHA256(targetPath, expectedHash); ok {
			snap := m.setStatus(func(s *UpdateStatus) {
				s.State = "ready"
				s.LatestVersion = latestVer
				s.ReleaseNotes = manifest.ReleaseNotes
				s.InstallerPath = targetPath
				s.Error = ""
			})
			if m.onReady != nil {
				m.onReady(snap)
			}
			return snap, nil
		}
	}

	m.setStatus(func(s *UpdateStatus) {
		s.State = "downloading"
		s.LatestVersion = latestVer
		s.ReleaseNotes = manifest.ReleaseNotes
		s.Error = ""
	})

	if err := m.downloadAndVerify(ctx, manifest, targetPath); err != nil {
		snap := m.setStatus(func(s *UpdateStatus) {
			s.State = "error"
			s.Error = err.Error()
		})
		return snap, err
	}

	cleanupStaleInstallers(m.updatesDir, targetName)

	snap := m.setStatus(func(s *UpdateStatus) {
		s.State = "ready"
		s.LatestVersion = latestVer
		s.ReleaseNotes = manifest.ReleaseNotes
		s.InstallerPath = targetPath
		s.Error = ""
	})
	if m.onReady != nil {
		m.onReady(snap)
	}
	return snap, nil
}

func (m *UpdateManager) fetchManifest(ctx context.Context) (UpdateManifest, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, m.manifestURL, nil)
	if err != nil {
		return UpdateManifest{}, err
	}
	req.Header.Set("Accept", "application/json")
	req.Header.Set("User-Agent", "Otto-Updater/"+m.currentVersion)

	resp, err := m.httpClient.Do(req)
	if err != nil {
		return UpdateManifest{}, fmt.Errorf("failed to fetch update manifest: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return UpdateManifest{}, fmt.Errorf("update manifest returned HTTP %d", resp.StatusCode)
	}

	var manifest UpdateManifest
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&manifest); err != nil {
		return UpdateManifest{}, fmt.Errorf("invalid update manifest JSON: %w", err)
	}
	if strings.TrimSpace(manifest.Version) == "" || strings.TrimSpace(manifest.InstallerURL) == "" {
		return UpdateManifest{}, errors.New("update manifest missing required version or installerUrl")
	}
	parsedURL, err := url.Parse(strings.TrimSpace(manifest.InstallerURL))
	if err != nil || (parsedURL.Scheme != "https" && parsedURL.Scheme != "http") {
		return UpdateManifest{}, errors.New("update manifest contains invalid installerUrl scheme")
	}
	return manifest, nil
}

func (m *UpdateManager) downloadAndVerify(ctx context.Context, manifest UpdateManifest, targetPath string) error {
	if err := os.MkdirAll(m.updatesDir, 0755); err != nil {
		return fmt.Errorf("failed to create updates directory: %w", err)
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, strings.TrimSpace(manifest.InstallerURL), nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", "Otto-Updater/"+m.currentVersion)

	resp, err := m.httpClient.Do(req)
	if err != nil {
		return fmt.Errorf("failed to download update installer: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("installer download returned HTTP %d", resp.StatusCode)
	}

	partPath := targetPath + ".part"
	_ = os.Remove(partPath)

	out, err := os.OpenFile(partPath, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0755)
	if err != nil {
		return fmt.Errorf("failed to open staging installer file: %w", err)
	}

	hasher := sha256.New()
	writer := io.MultiWriter(out, hasher)
	_, copyErr := io.Copy(writer, resp.Body)
	closeErr := out.Close()

	if copyErr != nil {
		_ = os.Remove(partPath)
		return fmt.Errorf("failed writing update installer: %w", copyErr)
	}
	if closeErr != nil {
		_ = os.Remove(partPath)
		return fmt.Errorf("failed closing update installer: %w", closeErr)
	}

	expectedHash := strings.ToLower(strings.TrimSpace(manifest.SHA256))
	if expectedHash == "" {
		_ = os.Remove(partPath)
		return errors.New("update manifest missing required sha256 checksum")
	}
	actualHash := hex.EncodeToString(hasher.Sum(nil))
	if actualHash != expectedHash {
		_ = os.Remove(partPath)
		return fmt.Errorf("installer sha256 mismatch: expected %s, got %s", expectedHash, actualHash)
	}

	_ = os.Remove(targetPath)
	if err := os.Rename(partPath, targetPath); err != nil {
		_ = os.Remove(partPath)
		return fmt.Errorf("failed finalizing update installer: %w", err)
	}
	return nil
}

// ApplyUpdate spawns the verified Inno Setup installer silently and detached so
// Otto can exit cleanly, upgrade in place, and automatically relaunch.
func (m *UpdateManager) ApplyUpdate() (UpdateStatus, error) {
	snap := m.Status()
	if snap.State != "ready" || strings.TrimSpace(snap.InstallerPath) == "" {
		return snap, errors.New("no verified update is ready to apply")
	}
	if _, err := os.Stat(snap.InstallerPath); err != nil {
		return snap, fmt.Errorf("staged update installer missing: %w", err)
	}

	cmd := detachedCommand(
		snap.InstallerPath,
		"/VERYSILENT",
		"/SUPPRESSMSGBOXES",
		"/NORESTART",
		"/CLOSEAPPLICATIONS",
		"/FORCECLOSEAPPLICATIONS",
		"/AUTOUPDATE=1",
	)
	if err := cmd.Start(); err != nil {
		errSnap := m.setStatus(func(s *UpdateStatus) {
			s.State = "error"
			s.Error = fmt.Sprintf("failed to launch installer: %v", err)
		})
		return errSnap, err
	}

	return m.setStatus(func(s *UpdateStatus) {
		s.State = "applying"
		s.Error = ""
	}), nil
}

func verifyFileSHA256(path, expectedHex string) (bool, error) {
	f, err := os.Open(path)
	if err != nil {
		return false, err
	}
	defer f.Close()

	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return false, err
	}
	return hex.EncodeToString(h.Sum(nil)) == strings.ToLower(strings.TrimSpace(expectedHex)), nil
}

func cleanupStaleInstallers(dir, keepFile string) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		name := entry.Name()
		if name == keepFile {
			continue
		}
		if strings.HasPrefix(name, "Otto-Setup-") && (strings.HasSuffix(name, ".exe") || strings.HasSuffix(name, ".part")) {
			_ = os.Remove(filepath.Join(dir, name))
		}
	}
}

func normalizeSemverString(v string) string {
	v = strings.TrimSpace(v)
	v = strings.TrimPrefix(v, "v")
	v = strings.TrimPrefix(v, "V")
	if idx := strings.IndexByte(v, '+'); idx >= 0 {
		v = v[:idx]
	}
	return v
}

func sanitizeVersionFilename(v string) string {
	var b strings.Builder
	for _, r := range v {
		if (r >= '0' && r <= '9') || (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || r == '.' || r == '-' || r == '_' {
			b.WriteRune(r)
		}
	}
	if b.Len() == 0 {
		return "latest"
	}
	return b.String()
}

// compareSemver returns 1 if a > b, -1 if a < b, 0 if equal.
func compareSemver(a, b string) int {
	aCore, aPre := splitPreRelease(normalizeSemverString(a))
	bCore, bPre := splitPreRelease(normalizeSemverString(b))

	aParts := parseSemverParts(aCore)
	bParts := parseSemverParts(bCore)
	for i := 0; i < 3; i++ {
		if aParts[i] > bParts[i] {
			return 1
		}
		if aParts[i] < bParts[i] {
			return -1
		}
	}

	if aPre == "" && bPre != "" {
		return 1
	}
	if aPre != "" && bPre == "" {
		return -1
	}
	if aPre > bPre {
		return 1
	}
	if aPre < bPre {
		return -1
	}
	return 0
}

func splitPreRelease(v string) (string, string) {
	if idx := strings.IndexByte(v, '-'); idx >= 0 {
		return v[:idx], v[idx+1:]
	}
	return v, ""
}

func parseSemverParts(core string) [3]int {
	var out [3]int
	parts := strings.Split(core, ".")
	for i := 0; i < 3 && i < len(parts); i++ {
		n, err := strconv.Atoi(strings.TrimSpace(parts[i]))
		if err == nil && n >= 0 {
			out[i] = n
		}
	}
	return out
}

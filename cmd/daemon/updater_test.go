package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestCompareSemver(t *testing.T) {
	cases := []struct {
		a, b string
		want int
	}{
		{"1.0.0", "1.0.0", 0},
		{"v1.0.1", "1.0.0", 1},
		{"1.0.10", "1.0.2", 1},
		{"1.0.0", "1.1.0", -1},
		{"2.0.0", "1.9.9", 1},
		{"1.0.1-rc.1", "1.0.1", -1},
		{"1.0.1+build.4", "1.0.1", 0},
	}

	for _, tc := range cases {
		if got := compareSemver(tc.a, tc.b); got != tc.want {
			t.Errorf("compareSemver(%q, %q) = %d, want %d", tc.a, tc.b, got, tc.want)
		}
	}
}

func TestUpdateManagerCheckAndDownloadValidAndTampered(t *testing.T) {
	payload := []byte("fake-inno-setup-installer-bytes")
	sum := sha256.Sum256(payload)
	validHash := hex.EncodeToString(sum[:])

	var manifest UpdateManifest
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/latest.json":
			manifest.InstallerURL = srv.URL + "/Otto-Setup-1.0.1.exe"
			w.Header().Set("Content-Type", "application/json")
			_ = json.NewEncoder(w).Encode(manifest)
		case "/Otto-Setup-1.0.1.exe":
			_, _ = w.Write(payload)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()

	// 1. Valid SHA-256 download -> status becomes "ready"
	updatesDir := t.TempDir()
	manifest = UpdateManifest{
		Version:      "1.0.1",
		SHA256:       validHash,
		ReleaseNotes: "Bug fixes",
	}
	readyCalled := false
	mgr := NewUpdateManagerWithConfig("1.0.0", srv.URL+"/latest.json", updatesDir, srv.Client(), func(s UpdateStatus) {
		readyCalled = true
	})

	snap, err := mgr.CheckAndDownload(context.Background())
	if err != nil {
		t.Fatalf("CheckAndDownload valid failed: %v", err)
	}
	if snap.State != "ready" {
		t.Fatalf("expected state=ready, got %q", snap.State)
	}
	if !readyCalled {
		t.Fatalf("expected onReady callback to fire")
	}
	if _, statErr := os.Stat(snap.InstallerPath); statErr != nil {
		t.Fatalf("expected downloaded installer at %s: %v", snap.InstallerPath, statErr)
	}

	// 2. Tampered SHA-256 -> rejected with error and no installer kept
	tamperDir := t.TempDir()
	manifest.SHA256 = "0000000000000000000000000000000000000000000000000000000000000000"
	tamperMgr := NewUpdateManagerWithConfig("1.0.0", srv.URL+"/latest.json", tamperDir, srv.Client(), nil)
	snap, err = tamperMgr.CheckAndDownload(context.Background())
	if err == nil {
		t.Fatalf("expected sha256 mismatch error, got nil")
	}
	if snap.State != "error" {
		t.Fatalf("expected state=error on tampered download, got %q", snap.State)
	}
	if _, statErr := os.Stat(filepath.Join(tamperDir, "Otto-Setup-1.0.1.exe")); !os.IsNotExist(statErr) {
		t.Fatalf("expected tampered installer not to be finalized")
	}
}

func TestUpdateEndpoints(t *testing.T) {
	srv := NewDaemonServerWithPath(filepath.Join(t.TempDir(), "state.json"))
	router := srv.SetupRouter()

	req := httptest.NewRequest(http.MethodGet, "/api/updates/status", nil)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /api/updates/status code = %d, want 200", rec.Code)
	}

	var status UpdateStatus
	if err := json.Unmarshal(rec.Body.Bytes(), &status); err != nil {
		t.Fatalf("invalid status JSON: %v", err)
	}
	if status.State != "idle" {
		t.Fatalf("expected initial update state idle, got %q", status.State)
	}
}

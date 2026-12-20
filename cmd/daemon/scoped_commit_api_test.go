package main

import (
	"reflect"
	"testing"

	"github.com/otto-git/otto/internal/git"
)

func TestValidateScopedMetadataFilesRequiresFreshHunklessPaths(t *testing.T) {
	report := &git.DiffReport{Files: []*git.FileDiff{
		{OldPath: "assets/icon.webp", NewPath: "assets/icon.webp", Status: git.FileStatusBinary, GitObjectHash: "blob-icon"},
		{OldPath: "old/icon.webp", NewPath: "new/icon.webp", Status: git.FileStatusRenamed, IsBinary: true, GitObjectHash: "blob-new"},
		{OldPath: "removed.bin", NewPath: "removed.bin", Status: git.FileStatusDeleted},
		{OldPath: "README.md", NewPath: "README.md", Status: git.FileStatusModified,
			Hunks: []git.Hunk{{Header: "@@ -1 +1 @@"}}},
	}}
	got, snapshots, err := validateScopedMetadataFiles(report, []string{"assets/icon.webp", "new/icon.webp"}, map[string]string{
		"assets/icon.webp": "blob-icon",
		"new/icon.webp":    "blob-new",
	})
	if err != nil {
		t.Fatal(err)
	}
	if want := []string{"assets/icon.webp", "old/icon.webp", "new/icon.webp"}; !reflect.DeepEqual(got, want) {
		t.Fatalf("metadata paths = %#v, want %#v", got, want)
	}
	if snapshots["old/icon.webp"] != "" {
		t.Fatalf("rename source snapshot = %q, want absent sentinel", snapshots["old/icon.webp"])
	}
	for _, tc := range []struct {
		path string
		hash string
	}{
		{path: "missing.bin", hash: "blob"},
		{path: "README.md", hash: "blob"},
		{path: "../escape.bin", hash: "blob"},
		{path: "assets/icon.webp", hash: "stale-blob"},
		{path: "removed.bin", hash: "unexpected-blob"},
	} {
		if _, _, err := validateScopedMetadataFiles(report, []string{tc.path}, map[string]string{tc.path: tc.hash}); err == nil {
			t.Errorf("expected %q with stale snapshot to be rejected", tc.path)
		}
	}
}

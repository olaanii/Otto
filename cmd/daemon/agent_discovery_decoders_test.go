package main

import (
	"encoding/json"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func encodeClaudePathForTest(absPath string) string {
	clean := filepath.Clean(absPath)
	var prefix, rest string
	if runtime.GOOS == "windows" {
		prefix = strings.ToUpper(clean[:1]) + "--"
		rest = filepath.ToSlash(clean[3:])
	} else {
		prefix = "-"
		rest = strings.TrimPrefix(filepath.ToSlash(clean), "/")
	}
	replacer := strings.NewReplacer("/", "-", " ", "-", "_", "-", ".", "-")
	return prefix + replacer.Replace(rest)
}

func TestDecodeClaudeProjectPath(t *testing.T) {
	home, err := os.UserHomeDir()
	if err != nil {
		t.Skip("no home dir")
	}
	encoded := encodeClaudePathForTest(home)
	decoded, ok := DecodeClaudeProjectPath(encoded)
	if !ok {
		t.Fatalf("expected home path %q (encoded %q) to decode", home, encoded)
	}
	if _, statErr := os.Stat(decoded); statErr != nil {
		t.Errorf("decoded path does not exist: %s", decoded)
	}
}

func TestDecodeClaudeProjectPathWithSpaces(t *testing.T) {
	base := t.TempDir()
	if resolved, err := filepath.EvalSymlinks(base); err == nil {
		base = resolved
	}
	// Create both an ambiguous shorter prefix ("my") and a space-containing path ("my files").
	if err := os.MkdirAll(filepath.Join(base, "my", "other"), 0755); err != nil {
		t.Fatal(err)
	}
	spaceRepo := filepath.Join(base, "my files", "flutter", "mmm", "Otto")
	if err := os.MkdirAll(spaceRepo, 0755); err != nil {
		t.Fatal(err)
	}

	encoded := encodeClaudePathForTest(spaceRepo)
	decoded, ok := DecodeClaudeProjectPath(encoded)
	if !ok {
		t.Fatalf("DecodeClaudeProjectPath(%q) returned false, want %q", encoded, spaceRepo)
	}
	if !strings.EqualFold(decoded, filepath.Clean(spaceRepo)) {
		t.Fatalf("DecodeClaudeProjectPath(%q) = %q, want %q", encoded, decoded, filepath.Clean(spaceRepo))
	}

	// Hyphenated directory alongside space directory must also decode accurately.
	hyphenRepo := filepath.Join(base, "my files", "otto-core")
	if err := os.MkdirAll(hyphenRepo, 0755); err != nil {
		t.Fatal(err)
	}
	encodedHyphen := encodeClaudePathForTest(hyphenRepo)
	decodedHyphen, ok := DecodeClaudeProjectPath(encodedHyphen)
	if !ok || !strings.EqualFold(decodedHyphen, filepath.Clean(hyphenRepo)) {
		t.Fatalf("DecodeClaudeProjectPath(%q) = (%q, %v), want %q", encodedHyphen, decodedHyphen, ok, hyphenRepo)
	}

	for _, bad := range []string{"", "abc", "C--", "Z--definitely-missing-otto-dir-999"} {
		if got, ok := DecodeClaudeProjectPath(bad); ok {
			t.Fatalf("expected invalid/missing %q to fail, got %q", bad, got)
		}
	}
}

func encodeFileURIForTest(absPath string, escapeSpaces bool) string {
	slash := filepath.ToSlash(filepath.Clean(absPath))
	if runtime.GOOS == "windows" && len(slash) >= 2 && slash[1] == ':' {
		drive := strings.ToLower(slash[:1])
		rest := slash[2:]
		if escapeSpaces {
			parts := strings.Split(rest, "/")
			for i := range parts {
				parts[i] = url.PathEscape(parts[i])
			}
			return "file:///" + drive + "%3A" + strings.Join(parts, "/")
		}
		return "file:///" + drive + ":" + rest
	}
	if escapeSpaces {
		parts := strings.Split(strings.TrimPrefix(slash, "/"), "/")
		for i := range parts {
			parts[i] = url.PathEscape(parts[i])
		}
		return "file:///" + strings.Join(parts, "/")
	}
	return "file:///" + strings.TrimPrefix(slash, "/")
}

func TestExtractPathsFromVscDb(t *testing.T) {
	base := t.TempDir()

	dirEncoded := filepath.Join(base, "my files", "flutter", "mmm", "Otto")
	dirLiteral := filepath.Join(base, "my files", "space workspace")
	dirNested := filepath.Join(base, "my files", "escaped json", "app")
	dirSubpath := filepath.Join(base, "my files", "with subpath", "Project One")

	for _, d := range []string{dirEncoded, dirLiteral, dirNested, dirSubpath} {
		if err := os.MkdirAll(d, 0755); err != nil {
			t.Fatal(err)
		}
	}

	nestedJSON, _ := json.Marshal(map[string]any{
		"entries": []map[string]string{
			{"folderUri": encodeFileURIForTest(dirNested, true)},
		},
	})
	payload, _ := json.Marshal(map[string]any{
		"entries": []any{
			map[string]string{"folderUri": encodeFileURIForTest(dirEncoded, true)},
			map[string]string{"folderUri": encodeFileURIForTest(dirLiteral, false)},
			map[string]string{"folderUri": encodeFileURIForTest(filepath.Join(dirSubpath, "missing_child", "file.go"), true)},
			map[string]string{"folderUri": "file:///nonexistent/path/123"},
			map[string]string{"folderUri": "file:///C:/otto_nonexistent_test_root_98765/sub"},
			string(nestedJSON),
		},
	})

	// Simulate SQLite binary framing around JSON records (forces both regex & unescaping paths).
	dbPath := filepath.Join(t.TempDir(), "state.vscdb")
	escapedLiteral := strings.ReplaceAll(encodeFileURIForTest(dirLiteral, false), `"`, `\"`)
	blob := append([]byte("SQLite format 3\x00\x01\x02"), payload...)
	blob = append(blob, []byte("\x00\x00\"folderUri\":\""+escapedLiteral+"\"\x00")...)
	if err := os.WriteFile(dbPath, blob, 0644); err != nil {
		t.Fatal(err)
	}

	paths := ExtractPathsFromVscDb(dbPath)
	got := make(map[string]bool, len(paths))
	for _, p := range paths {
		got[pathDedupKey(p)] = true
	}

	for _, want := range []string{dirEncoded, dirLiteral, dirNested, dirSubpath} {
		if !got[pathDedupKey(filepath.Clean(want))] {
			t.Fatalf("expected ExtractPathsFromVscDb to find %q; got %v", want, paths)
		}
	}
	if len(paths) != 4 {
		t.Fatalf("expected exactly 4 deduplicated paths, got %d: %v", len(paths), paths)
	}
}

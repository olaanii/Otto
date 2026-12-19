package main

import "testing"

func TestRenameWithEmbeddedPrefixKeepsRawPatch(t *testing.T) {
	patch := "diff --git a/old.go b/dir b/file.go\nsimilarity index 80%\nrename from old.go\nrename to dir b/file.go\n--- a/old.go\n+++ b/dir b/file.go\t\n@@ -1 +1 @@\n-old\n+++ b/source text\n"
	got := extractRawHunkPatches(patch)
	if len(got) != 1 || len(got["dir b/file.go"]) != 1 || got["dir b/file.go"][0] != patch {
		t.Fatalf("misassigned patch: %q", got)
	}
}

func TestUnicodeRawPatchesStayWithTheirOwnFile(t *testing.T) {
	first := `diff --git "a/caf\303\251.go" "b/caf\303\251.go"
--- "a/caf\303\251.go"
+++ "b/caf\303\251.go"
@@ -1 +1 @@
-old
+new
`
	second := "diff --git a/plain.go b/plain.go\n--- a/plain.go\n+++ b/plain.go\n@@ -0,0 +1 @@\n+plain\n"
	patches := extractRawHunkPatches(first + second)
	for path, want := range map[string]string{"café.go": first, "plain.go": second} {
		if got := patches[path]; len(got) != 1 || got[0] != want {
			t.Errorf("unexpected patch for %q: %q", path, got)
		}
	}
}

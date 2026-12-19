package main

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// scopedPreparedIndexes contains temporary indexes only. The caller owns
// cleanup; no commit or modification of the real index occurs here.
type scopedPreparedIndexes struct {
	CommitIndex, ReconciledIndex, IndexPath string
	OriginalHash, PreparedHash              string
	BaseHEAD, HeadRef                       string
}

func scopedIndexCommand(ctx context.Context, dir, index string, args ...string) error {
	cmd := scopedGitWriteIndexCmd(ctx, dir, index, args...)
	out, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("git %s: %s: %w", args[0], strings.TrimSpace(string(out)), err)
	}
	return nil
}

// An unborn branch has no parent. Git update-ref accepts a zero OID as
// a compare-and-swap requirement that the reference must still be absent.
func scopedHead(ctx context.Context, dir string) ([]byte, error) {
	head, err := scopedGitCmd(ctx, dir, "rev-parse", "--verify", "HEAD").Output()
	if err == nil {
		return head, nil
	}
	ref, refErr := scopedGitCmd(ctx, dir, "symbolic-ref", "-q", "HEAD").Output()
	name := strings.TrimSpace(string(ref))
	if refErr != nil || !strings.HasPrefix(name, "refs/heads/") {
		return nil, err
	}
	var exit *exec.ExitError
	if e := scopedGitCmd(ctx, dir, "show-ref", "--verify", "--quiet", name).Run(); !errors.As(e, &exit) || exit.ExitCode() != 1 {
		return nil, err
	}
	format, e := scopedGitCmd(ctx, dir, "rev-parse", "--show-object-format").Output()
	if e != nil {
		return nil, e
	}
	switch strings.TrimSpace(string(format)) {
	case "sha1":
		return []byte(strings.Repeat("0", 40)), nil
	case "sha256":
		return []byte(strings.Repeat("0", 64)), nil
	}
	return nil, err
}

func scopedIndexBytes(path, base string) ([]byte, error) {
	data, err := os.ReadFile(path)
	if os.IsNotExist(err) && base != "" && strings.Trim(base, "0") == "" {
		if _, statErr := os.Lstat(path); os.IsNotExist(statErr) {
			return nil, nil
		}
	}
	return data, err
}

func scopedFileHash(data []byte) string {
	sum := sha256.Sum256(data)
	return fmt.Sprintf("%x", sum)
}

// prepareScopedIndexes preflights selected exact tracked-file patches against
// both HEAD and the existing staging area. A patch that depends on staged
// changes or overlaps them fails rather than broadening the selection.
func prepareScopedIndexes(ctx context.Context, dir string, hunks []DiffHunk) (result scopedPreparedIndexes, err error) {
	if len(hunks) == 0 {
		return result, fmt.Errorf("no selected hunks")
	}
	head, err := scopedHead(ctx, dir)
	if err != nil {
		return result, fmt.Errorf("resolve HEAD: %w", err)
	}
	result.BaseHEAD = strings.TrimSpace(string(head))
	ref, err := scopedGitCmd(ctx, dir, "symbolic-ref", "-q", "HEAD").Output()
	if err != nil {
		return result, fmt.Errorf("scoped commit requires an attached HEAD: %w", err)
	}
	result.HeadRef = strings.TrimSpace(string(ref))
	out, err := scopedGitCmd(ctx, dir, "rev-parse", "--path-format=absolute", "--git-path", "index").Output()
	if err != nil {
		return result, fmt.Errorf("resolve Git index: %w", err)
	}
	result.IndexPath = strings.TrimSpace(string(out))
	index, err := scopedIndexBytes(result.IndexPath, result.BaseHEAD)
	if err != nil {
		return result, fmt.Errorf("read Git index: %w", err)
	}
	result.OriginalHash = scopedFileHash(index)
	create := func() (string, error) {
		f, e := os.CreateTemp(filepath.Dir(result.IndexPath), "otto-index-*")
		if e != nil {
			return "", e
		}
		name := f.Name()
		if e = f.Close(); e != nil {
			os.Remove(name)
			return "", e
		}
		return name, nil
	}
	result.CommitIndex, err = create()
	if err != nil {
		return result, err
	}
	defer func() {
		if err != nil {
			os.Remove(result.CommitIndex)
			if result.ReconciledIndex != "" {
				os.Remove(result.ReconciledIndex)
			}
		}
	}()
	result.ReconciledIndex, err = create()
	if err != nil {
		return result, err
	}
	// Git treats an empty index file as corrupt; read-tree needs a missing path.
	if err = os.Remove(result.CommitIndex); err != nil {
		return result, err
	}
	base := result.BaseHEAD
	if strings.Trim(base, "0") == "" {
		base = "--empty"
	}
	if err = scopedIndexCommand(ctx, dir, result.CommitIndex, "read-tree", base); err != nil {
		return result, err
	}
	if index == nil {
		index, err = os.ReadFile(result.CommitIndex)
		if err != nil {
			return result, err
		}
	}
	if err = os.WriteFile(result.ReconciledIndex, index, 0600); err != nil {
		return result, err
	}
	for _, h := range hunks {
		path := filepath.ToSlash(h.FilePath)
		if path == "" || strings.HasPrefix(path, "/") || strings.ContainsAny(path, "\x00\t\r\n\\\":") || filepath.IsAbs(h.FilePath) {
			return result, fmt.Errorf("unsupported or unsafe hunk path %q", h.FilePath)
		}
		for _, component := range strings.Split(path, "/") {
			if component == "" || component == "." || component == ".." || strings.EqualFold(component, ".git") {
				return result, fmt.Errorf("unsafe hunk path %q", h.FilePath)
			}
		}
		snippet := h.DiffSnippet
		// Analyzer-produced snippets may retain the leading file metadata from
		// the complete diff. Keep only this exact hunk; the transaction builds
		// its own single-file patch header from the server-validated path.
		header := ""
		if !strings.HasPrefix(snippet, "@@ ") {
			if offset := strings.Index(snippet, "\n@@ "); offset >= 0 {
				header, snippet = snippet[:offset+1], snippet[offset+1:]
			}
		}
		if !strings.HasPrefix(snippet, "@@ ") || strings.Contains(snippet, "\ndiff --git ") || strings.Contains(snippet, "\n@@ ") || strings.Contains(snippet, "\n--- ") && strings.Contains(snippet, "\n+++ ") {
			return result, fmt.Errorf("hunk %q lacks an exact patch", h.ID)
		}
		// Quote both complete labels so a space or embedded " b/" in a
		// validated filename cannot be parsed as a header delimiter.
		old, next := "\"a/"+path+"\"", "\"b/"+path+"\""
		patch := fmt.Sprintf("diff --git %s %s\n--- %s\n+++ %s\n%s", old, next, old, next, snippet)
		if strings.Contains(header, "--- /dev/null\n") {
			mode := "100644"
			if strings.Contains(header, "new file mode 100755\n") {
				mode = "100755"
			}
			patch = fmt.Sprintf("diff --git %s %s\nnew file mode %s\n--- /dev/null\n+++ %s\n%s", old, next, mode, next, snippet)
		} else if strings.Contains(header, "+++ /dev/null\n") {
			patch = fmt.Sprintf("diff --git %s %s\ndeleted file mode 100644\n--- %s\n+++ /dev/null\n%s", old, next, old, snippet)
		}
		if !strings.HasSuffix(patch, "\n") {
			patch += "\n"
		}
		for _, temp := range []string{result.CommitIndex, result.ReconciledIndex} {
			cmd := scopedGitWriteIndexCmd(ctx, dir, temp, "apply", "--cached", "--whitespace=nowarn", "-")
			cmd.Stdin = strings.NewReader(patch)
			if output, e := cmd.CombinedOutput(); e != nil {
				// The original index may already contain this selected change.
				// Only accept that case when the entire patch can be reversed
				// against that index. Never skip a failed patch in the commit index.
				if temp == result.ReconciledIndex {
					check := scopedGitWriteIndexCmd(ctx, dir, temp, "apply", "--cached", "--reverse", "--check", "-")
					check.Stdin = strings.NewReader(patch)
					if check.Run() == nil {
						continue
					}
				}
				return result, fmt.Errorf("apply hunk %q: %s: %w", h.ID, strings.TrimSpace(string(output)), e)
			}
		}
	}
	prepared, err := os.ReadFile(result.ReconciledIndex)
	if err != nil {
		return result, err
	}
	result.PreparedHash = scopedFileHash(prepared)
	// Reject a checkout or ref change during preparation; the transaction must
	// still recheck under its own HEAD/ref locks immediately before updating.
	head, err = scopedHead(ctx, dir)
	if err != nil || strings.TrimSpace(string(head)) != result.BaseHEAD {
		return result, fmt.Errorf("HEAD changed during scoped commit preparation")
	}
	ref, err = scopedGitCmd(ctx, dir, "symbolic-ref", "-q", "HEAD").Output()
	if err != nil || strings.TrimSpace(string(ref)) != result.HeadRef {
		return result, fmt.Errorf("checked-out branch changed during scoped commit preparation")
	}
	return result, nil
}

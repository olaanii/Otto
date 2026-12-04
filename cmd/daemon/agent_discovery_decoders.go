package main

import (
	"bytes"
	"encoding/json"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strings"
	"unicode"
)

const maxClaudeDecodeSteps = 512

func isASCIILetter(b byte) bool {
	return (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z')
}

func isDirStat(p string) bool {
	fi, err := os.Stat(p)
	return err == nil && fi.IsDir()
}

func normalizeClaudeNonAlnum(name string) string {
	var b strings.Builder
	b.Grow(len(name))
	for _, r := range name {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '-' {
			b.WriteRune(r)
		} else if unicode.IsLetter(r) || unicode.IsDigit(r) {
			b.WriteRune(r)
		} else {
			b.WriteByte('-')
		}
	}
	return b.String()
}

type claudeSegmentMatch struct {
	entryName string
	nextRem   string
	matchLen  int
	exactCase bool
}

func matchClaudeSegment(entryName, rem string) (claudeSegmentMatch, bool) {
	variants := []string{
		entryName,
		strings.ReplaceAll(entryName, " ", "-"),
		normalizeClaudeNonAlnum(entryName),
	}

	best := claudeSegmentMatch{}
	matched := false
	seen := make(map[string]bool, len(variants))
	for _, v := range variants {
		if v == "" || seen[v] {
			continue
		}
		seen[v] = true
		if len(rem) < len(v) {
			continue
		}
		if len(rem) > len(v) && rem[len(v)] != '-' {
			continue
		}

		prefix := rem[:len(v)]
		exactCase := prefix == v
		if !exactCase && (runtime.GOOS != "windows" || !strings.EqualFold(prefix, v)) {
			continue
		}

		nextRem := ""
		if len(rem) > len(v) {
			nextRem = rem[len(v)+1:]
		}
		cand := claudeSegmentMatch{
			entryName: entryName,
			nextRem:   nextRem,
			matchLen:  len(v),
			exactCase: exactCase,
		}
		if !matched ||
			(cand.exactCase && !best.exactCase) ||
			(cand.exactCase == best.exactCase && cand.matchLen > best.matchLen) {
			best = cand
			matched = true
		}
	}
	return best, matched
}

func decodeClaudeSegmentDFS(dir, rem string, steps *int) (string, bool) {
	if rem == "" {
		clean := filepath.Clean(dir)
		if isDirStat(clean) {
			return clean, true
		}
		return "", false
	}

	*steps++
	if *steps > maxClaudeDecodeSteps {
		return "", false
	}

	entries, err := os.ReadDir(dir)
	if err != nil {
		return "", false
	}

	var matches []claudeSegmentMatch
	for _, entry := range entries {
		if !entry.IsDir() {
			if entry.Type()&os.ModeSymlink == 0 || !isDirStat(filepath.Join(dir, entry.Name())) {
				continue
			}
		}
		if m, ok := matchClaudeSegment(entry.Name(), rem); ok {
			matches = append(matches, m)
		}
	}

	sort.SliceStable(matches, func(i, j int) bool {
		if matches[i].exactCase != matches[j].exactCase {
			return matches[i].exactCase
		}
		if matches[i].matchLen != matches[j].matchLen {
			return matches[i].matchLen > matches[j].matchLen
		}
		return matches[i].entryName < matches[j].entryName
	})

	for _, m := range matches {
		nextDir := filepath.Join(dir, m.entryName)
		if resolved, ok := decodeClaudeSegmentDFS(nextDir, m.nextRem, steps); ok {
			return resolved, true
		}
	}
	return "", false
}

// DecodeClaudeProjectPath decodes Claude project dir names (e.g., E--my-files-flutter-mmm-Otto).
func DecodeClaudeProjectPath(encoded string) (string, bool) {
	var root, rem string
	switch {
	case len(encoded) >= 4 && isASCIILetter(encoded[0]) && encoded[1] == '-' && encoded[2] == '-':
		root = strings.ToUpper(encoded[:1]) + `:\`
		rem = encoded[3:]
	case runtime.GOOS != "windows" && len(encoded) >= 2 && encoded[0] == '-':
		root = "/"
		rem = encoded[1:]
	default:
		return "", false
	}

	if rem == "" {
		return "", false
	}
	steps := 0
	return decodeClaudeSegmentDFS(root, rem, &steps)
}

var vscUriRegex = regexp.MustCompile(`file:///[a-zA-Z](?:%3A|:)/[^\r\n"'<>|\x00-\x1F]+`)

func collectJSONFileURIs(val any, out *[]string) {
	switch v := val.(type) {
	case string:
		trimmed := strings.TrimSpace(v)
		if strings.HasPrefix(strings.ToLower(trimmed), "file:///") {
			*out = append(*out, trimmed)
			return
		}
		if strings.HasPrefix(trimmed, "{") || strings.HasPrefix(trimmed, "[") {
			var nested any
			if err := json.Unmarshal([]byte(trimmed), &nested); err == nil {
				collectJSONFileURIs(nested, out)
			}
		}
	case []any:
		for _, item := range v {
			collectJSONFileURIs(item, out)
		}
	case map[string]any:
		for _, item := range v {
			collectJSONFileURIs(item, out)
		}
	}
}

func extractURIsFromJSON(content []byte) []string {
	trimmed := bytes.TrimSpace(content)
	if len(trimmed) == 0 || (trimmed[0] != '{' && trimmed[0] != '[') {
		return nil
	}
	var parsed any
	if err := json.Unmarshal(trimmed, &parsed); err != nil {
		return nil
	}
	var uris []string
	collectJSONFileURIs(parsed, &uris)
	return uris
}

func decodeVscUriToPath(rawURI string) (string, bool) {
	cleaned := strings.TrimSpace(rawURI)
	cleaned = strings.TrimRight(cleaned, `\`)
	if !strings.HasPrefix(strings.ToLower(cleaned), "file:///") {
		return "", false
	}

	var rawPath string
	if parsed, err := url.Parse(cleaned); err == nil && strings.EqualFold(parsed.Scheme, "file") && parsed.Path != "" {
		rawPath = parsed.Path
	} else {
		trimmed := cleaned[len("file://"):]
		if unescaped, uErr := url.PathUnescape(trimmed); uErr == nil {
			rawPath = unescaped
		} else {
			rawPath = trimmed
		}
	}

	rawPath = strings.ReplaceAll(rawPath, "%3A", ":")
	rawPath = strings.ReplaceAll(rawPath, "%3a", ":")

	if len(rawPath) >= 3 && rawPath[0] == '/' && isASCIILetter(rawPath[1]) && rawPath[2] == ':' {
		rawPath = strings.ToUpper(rawPath[1:2]) + rawPath[2:]
	} else if len(rawPath) >= 2 && isASCIILetter(rawPath[0]) && rawPath[1] == ':' {
		rawPath = strings.ToUpper(rawPath[:1]) + rawPath[1:]
	} else if runtime.GOOS == "windows" {
		return "", false
	}

	return filepath.Clean(filepath.FromSlash(rawPath)), true
}

func isVolumeOrRoot(p string) bool {
	if p == "" || p == "." || p == string(filepath.Separator) {
		return true
	}
	vol := filepath.VolumeName(p)
	return vol != "" && (p == vol || p == vol+string(filepath.Separator))
}

func pathDedupKey(p string) string {
	if runtime.GOOS == "windows" {
		return strings.ToLower(p)
	}
	return p
}

// ExtractPathsFromVscDb extracts verified folder paths from VS Code / Cursor state.vscdb files.
func ExtractPathsFromVscDb(vscdbPath string) []string {
	content, err := os.ReadFile(vscdbPath)
	if err != nil {
		return nil
	}

	candidates := extractURIsFromJSON(content)
	candidates = append(candidates, vscUriRegex.FindAllString(string(content), -1)...)

	seen := make(map[string]bool)
	var paths []string

	for _, rawURI := range candidates {
		p, ok := decodeVscUriToPath(rawURI)
		if !ok {
			continue
		}

		for !isVolumeOrRoot(p) {
			if isDirStat(p) {
				key := pathDedupKey(p)
				if !seen[key] {
					seen[key] = true
					paths = append(paths, p)
				}
				break
			}
			parent := filepath.Dir(p)
			if parent == p {
				break
			}
			p = parent
		}
	}
	return paths
}

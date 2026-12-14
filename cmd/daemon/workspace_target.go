package main

import (
	"path/filepath"
	"strings"
)

// gitRepositoryRoot returns the actual Git root for a selected directory. An
// empty result keeps the daemon from treating its install directory as a user
// workspace when Otto starts outside a repository.
func gitRepositoryRoot(directory string) string {
	directory = strings.TrimSpace(directory)
	if directory == "" {
		return ""
	}

	absDirectory, err := filepath.Abs(directory)
	if err != nil {
		return ""
	}
	out, err := hiddenCmd("git", "-C", absDirectory, "rev-parse", "--show-toplevel").Output()
	if err != nil {
		return ""
	}
	root := strings.TrimSpace(string(out))
	if root == "" {
		return ""
	}
	absRoot, err := filepath.Abs(root)
	if err != nil {
		return filepath.Clean(root)
	}
	return filepath.Clean(absRoot)
}

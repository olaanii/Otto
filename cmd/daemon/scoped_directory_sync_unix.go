//go:build linux || darwin || freebsd

package main

import "os"

func syncScopedDirectory(path string) error {
	dir, err := os.Open(path)
	if err != nil {
		return err
	}
	defer dir.Close()
	return dir.Sync()
}

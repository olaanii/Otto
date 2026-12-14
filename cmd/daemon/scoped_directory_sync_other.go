//go:build !windows && !linux && !darwin && !freebsd

package main

import "errors"

func syncScopedDirectory(string) error { return errors.New("directory sync is not supported on this platform") }

//go:build !windows && !linux && !darwin && !freebsd

package main

import (
	"errors"
	"os"
)

func lockScopedRecoveryFile(_ *os.File) error {
	return errors.New("scoped recovery lock is not supported on this platform")
}
func unlockScopedRecoveryFile(_ *os.File) error { return nil }

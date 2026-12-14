package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
)

// ownedIndexLockHash checks that the standard Git lock and the journal's
// transaction-specific hard link still name the same regular file. The caller
// must hold the recovery mutex, keep the lock in place, and revalidate before
// acting; matching content alone is not proof of ownership.
func ownedIndexLockHash(lockPath, ownedPath string) (string, error) {
	lockInfo, err := os.Lstat(lockPath)
	if err != nil {
		return "", err
	}
	ownedInfo, err := os.Lstat(ownedPath)
	if err != nil {
		return "", err
	}
	if !lockInfo.Mode().IsRegular() || !ownedInfo.Mode().IsRegular() || !os.SameFile(lockInfo, ownedInfo) {
		return "", errors.New("Git index lock is not owned by this transaction")
	}
	f, err := os.Open(lockPath)
	if err != nil {
		return "", err
	}
	defer f.Close()
	opened, err := f.Stat()
	if err != nil {
		return "", err
	}
	if !os.SameFile(lockInfo, opened) {
		return "", errors.New("Git index lock changed while opening")
	}
	hash := sha256.New()
	if _, err := io.Copy(hash, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(hash.Sum(nil)), nil
}

// scopedCommitJournal records identities needed to decide whether an
// interrupted transaction can be recovered without overwriting new work.
// Hashes are of the index file bytes, not Git tree object IDs.
type scopedCommitJournal struct {
	Version       int    `json:"version"`
	TransactionID string `json:"transactionId"`
	OldHEAD       string `json:"oldHead"`
	NewHEAD       string `json:"newHead"`
	OriginalIndex string `json:"originalIndex"`
	PreparedIndex string `json:"preparedIndex"`
}

func validHex(s string, lengths ...int) bool {
	validLength := false
	for _, length := range lengths {
		validLength = validLength || len(s) == length
	}
	if !validLength {
		return false
	}
	_, err := hex.DecodeString(s)
	return err == nil
}

func (j scopedCommitJournal) validate() error {
	if j.Version != 1 || !validHex(j.TransactionID, 32) ||
		!validHex(j.OldHEAD, 40, 64) || !validHex(j.NewHEAD, 40, 64) ||
		j.OldHEAD == j.NewHEAD || !validHex(j.OriginalIndex, 64) ||
		!validHex(j.PreparedIndex, 64) {
		return errors.New("invalid scoped commit journal")
	}
	return nil
}

// writeScopedJournal creates a new journal without replacing an existing one.
// An incomplete file after a crash is intentionally retained for manual
// recovery. The caller owns transaction locking and parent-directory syncing.
func writeScopedJournal(path string, j scopedCommitJournal) error {
	if err := j.validate(); err != nil {
		return err
	}
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	encodeErr := json.NewEncoder(f).Encode(j)
	if encodeErr == nil {
		encodeErr = f.Sync()
	}
	closeErr := f.Close()
	if encodeErr != nil {
		return fmt.Errorf("write scoped commit journal: %w", encodeErr)
	}
	return closeErr
}

// readScopedJournal rejects truncated, oversized, or unexpected data. Callers
// must hold their exclusive recovery lock before reading and acting on it.
func readScopedJournal(path string) (scopedCommitJournal, error) {
	var j scopedCommitJournal
	f, err := os.Open(path)
	if err != nil {
		return j, err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return j, err
	}
	if !info.Mode().IsRegular() || info.Size() > 4096 {
		return j, errors.New("invalid scoped commit journal file")
	}
	data, err := io.ReadAll(io.LimitReader(f, 4097))
	if err != nil {
		return j, err
	}
	if len(data) > 4096 {
		return j, errors.New("invalid scoped commit journal file")
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&j); err != nil {
		return j, fmt.Errorf("read scoped commit journal: %w", err)
	}
	var extra any
	if err := dec.Decode(&extra); err != io.EOF {
		return j, errors.New("invalid trailing journal data")
	}
	if err := j.validate(); err != nil {
		return j, err
	}
	return j, nil
}

type scopedRecoveryAction int

const (
	scopedRecoveryConflict scopedRecoveryAction = iota
	scopedRecoveryAbort
	scopedRecoveryInstallIndex
	scopedRecoveryComplete
)

// classifyScopedRecovery is deliberately pure: callers must hold the index
// lock and recheck these observations immediately before changing any files.
// An unrecognized state always requires manual recovery.
func classifyScopedRecovery(j scopedCommitJournal, head, indexHash, lockHash string, lockOwned bool) (scopedRecoveryAction, error) {
	if j.OldHEAD == "" || j.NewHEAD == "" || j.OldHEAD == j.NewHEAD ||
		j.OriginalIndex == "" || j.PreparedIndex == "" {
		return scopedRecoveryConflict, errors.New("invalid scoped commit journal")
	}
	switch {
	case head == j.OldHEAD && indexHash == j.OriginalIndex && !lockOwned && lockHash == "":
		// Recovery may itself have removed the transaction lock and then
		// stopped before cleaning its journal. No ref or index content changed.
		return scopedRecoveryAbort, nil
	case head == j.OldHEAD && indexHash == j.OriginalIndex && lockOwned && lockHash == j.PreparedIndex:
		return scopedRecoveryAbort, nil
	case head == j.NewHEAD && indexHash == j.OriginalIndex && lockOwned && lockHash == j.PreparedIndex:
		return scopedRecoveryInstallIndex, nil
	case head == j.NewHEAD && indexHash == j.PreparedIndex && lockHash == "":
		return scopedRecoveryComplete, nil
	default:
		return scopedRecoveryConflict, errors.New("scoped commit recovery found changed HEAD or index; manual recovery required")
	}
}

package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"strings"
	"sync"
	"time"
)

const rebaseApprovalTTL = 5 * time.Minute

type rebaseApproval struct {
	fingerprint string
	expiresAt   time.Time
}

type rebaseApprovals struct {
	mu      sync.Mutex
	byToken map[string]rebaseApproval
}

func rebaseFingerprint(value any) (string, error) {
	encoded, err := json.Marshal(value)
	if err != nil {
		return "", err
	}
	sum := sha256.Sum256(encoded)
	return hex.EncodeToString(sum[:]), nil
}

func (s *DaemonServer) issueRebaseApproval(fingerprint string) (string, time.Time, error) {
	token, err := generateRandomToken(32)
	if err != nil {
		return "", time.Time{}, err
	}
	expires := time.Now().Add(rebaseApprovalTTL)
	s.rebaseApprovalStore.mu.Lock()
	defer s.rebaseApprovalStore.mu.Unlock()
	if s.rebaseApprovalStore.byToken == nil {
		s.rebaseApprovalStore.byToken = make(map[string]rebaseApproval)
	}
	for existing, approval := range s.rebaseApprovalStore.byToken {
		if !approval.expiresAt.After(time.Now()) {
			delete(s.rebaseApprovalStore.byToken, existing)
		}
	}
	s.rebaseApprovalStore.byToken[token] = rebaseApproval{fingerprint: fingerprint, expiresAt: expires}
	return token, expires, nil
}

func (s *DaemonServer) consumeRebaseApproval(token, fingerprint string) bool {
	token = strings.TrimSpace(token)
	if token == "" {
		return false
	}
	s.rebaseApprovalStore.mu.Lock()
	defer s.rebaseApprovalStore.mu.Unlock()
	approval, ok := s.rebaseApprovalStore.byToken[token]
	delete(s.rebaseApprovalStore.byToken, token)
	return ok && approval.expiresAt.After(time.Now()) && approval.fingerprint == fingerprint
}

package main

import (
	"testing"

	"github.com/otto-git/otto/internal/github"
)

func TestReviewedLocalPRRequiresMatchingOpenDraft(t *testing.T) {
	pr := &github.PullRequest{Number: 7, State: "open", IsDraft: true, HeadRef: "otto/commit-123", BaseRef: "main"}
	if !reviewedLocalPR(pr, "otto/commit-123", "main") {
		t.Fatal("matching draft rejected")
	}
	if reviewedLocalPR(pr, "other", "main") || reviewedLocalPR(pr, "otto/commit-123", "other") {
		t.Fatal("mismatched branch accepted")
	}
	pr.IsDraft = false
	if reviewedLocalPR(pr, "otto/commit-123", "main") {
		t.Fatal("non-draft PR accepted")
	}
	pr.IsDraft, pr.State = true, "closed"
	if reviewedLocalPR(pr, "otto/commit-123", "main") {
		t.Fatal("closed PR accepted")
	}
}

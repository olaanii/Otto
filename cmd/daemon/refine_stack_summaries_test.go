package main

import (
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/otto-git/otto/internal/slicer"
)

func TestMakeProposalSummariesUniqueUsesSpecificFileTopics(t *testing.T) {
	proposals := []aiStackProposal{
		{
			Type: "feat", Scope: "editor", Summary: "implement editor with tests",
			Files: []string{"lib/editor/format.mjs", "test/editor/format.test.mjs"},
		},
		{
			Type: "feat", Scope: "editor", Summary: "implement editor with tests",
			Files: []string{"lib/editor/index.mjs", "test/editor/index.test.mjs"},
		},
		{
			Type: "feat", Scope: "editor", Summary: "implement editor with tests",
			Files: []string{"lib/editor/parser.mjs", "test/editor/parser.test.mjs"},
		},
	}

	makeProposalSummariesUnique(proposals)

	want := []string{
		"implement editor with tests",
		"implement editor index with tests",
		"implement editor parser with tests",
	}
	seen := make(map[string]bool, len(proposals))
	for i, proposal := range proposals {
		if proposal.Summary != want[i] {
			t.Errorf("proposal %d summary = %q, want %q", i, proposal.Summary, want[i])
		}
		header := slicer.FormatHeader(proposal.Type, proposal.Scope, proposal.Summary)
		if seen[header] {
			t.Errorf("duplicate commit header: %q", header)
		}
		seen[header] = true
	}
}

func TestMakeProposalSummariesUniquePreservesUTF8AndBoundsHeaders(t *testing.T) {
	proposals := []aiStackProposal{
		{Type: "feat", Scope: "editor", Summary: strings.Repeat("é", 90), Files: []string{"lib/editor/a.go"}},
		{Type: "feat", Scope: "editor", Summary: strings.Repeat("é", 90), Files: []string{"lib/editor/b.go"}},
		{Type: "feat", Scope: "editor", Summary: "implement parser K with tests", Files: []string{"lib/editor/parser.go"}},
		{Type: "feat", Scope: "editor", Summary: "implement parser K with tests", Files: []string{"lib/editor/lexer.go"}},
	}

	makeProposalSummariesUnique(proposals)

	seen := make(map[string]bool, len(proposals))
	for _, proposal := range proposals {
		header := slicer.FormatHeader(proposal.Type, proposal.Scope, proposal.Summary)
		if len(header) > 68 || !utf8.ValidString(header) {
			t.Errorf("invalid or oversized header %q (%d bytes)", header, len(header))
		}
		if seen[header] {
			t.Errorf("duplicate commit header %q", header)
		}
		seen[header] = true
	}
}

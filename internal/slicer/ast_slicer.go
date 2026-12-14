package slicer

import (
	"fmt"
	"path/filepath"
	"strings"

	"github.com/otto-git/otto/internal/git"
)

// SlicerGuardrails defines constraints for atomic commits.
type SlicerGuardrails struct {
	MaxLOCPerCommit   int  `json:"max_loc_per_commit"`
	MaxFilesPerCommit int  `json:"max_files_per_commit"`
	CoupleTests       bool `json:"couple_tests"`
	IsolateDocs       bool `json:"isolate_docs"`
}

// DefaultGuardrails provides Otto's strict atomic PR guardrails.
func DefaultGuardrails() SlicerGuardrails {
	return SlicerGuardrails{
		MaxLOCPerCommit:   80,
		MaxFilesPerCommit: 3,
		CoupleTests:       true,
		IsolateDocs:       true,
	}
}

// AtomicCommitUnit represents an isolated, single-responsibility commit.
type AtomicCommitUnit struct {
	Index       int        `json:"index"`
	BranchName  string     `json:"branch_name"`
	BaseBranch  string     `json:"base_branch"`
	Header      string     `json:"header"`
	Type        string     `json:"type"`
	Scope       string     `json:"scope"`
	Summary     string     `json:"summary"`
	FullMessage string     `json:"full_message"`
	Files       []string   `json:"files"`
	LOC         int        `json:"loc"`
	Hunks       []git.Hunk `json:"hunks"`
	Rationale   []string   `json:"rationale"`
	PRTitle     string     `json:"pr_title"`
}

// ASTSlicer decomposes git diff reports into atomic commit stacks.
type ASTSlicer struct {
	guardrails SlicerGuardrails
}

// NewASTSlicer creates an ASTSlicer with specified or default guardrails.
func NewASTSlicer(g *SlicerGuardrails) *ASTSlicer {
	if g == nil {
		def := DefaultGuardrails()
		g = &def
	}
	return &ASTSlicer{
		guardrails: *g,
	}
}

// SliceDiffReport splits a DiffReport into an ordered stack of AtomicCommitUnits.
func (s *ASTSlicer) SliceDiffReport(report *git.DiffReport, baseBranch string) []*AtomicCommitUnit {
	if baseBranch == "" {
		baseBranch = "main"
	}

	if report == nil || len(report.Files) == 0 {
		return []*AtomicCommitUnit{}
	}

	var (
		docFiles       []*git.FileDiff
		testFilesByKey = make(map[string][]*git.FileDiff)
		allTestFiles   []*git.FileDiff
		implFiles      []*git.FileDiff
	)

	// Step 1: Categorize files
	for _, f := range report.Files {
		path := diffFilePath(f)

		if s.guardrails.IsolateDocs && isDocPlan(path) {
			docFiles = append(docFiles, f)
		} else if isTestFile(path) {
			implKey := getCorrespondingImplKey(path)
			testFilesByKey[implKey] = append(testFilesByKey[implKey], f)
			allTestFiles = append(allTestFiles, f)
		} else {
			implFiles = append(implFiles, f)
		}
	}

	var units []*AtomicCommitUnit
	unitIndex := 1
	currentBase := baseBranch

	// Step 2: Emit isolated doc plan commits first
	if len(docFiles) > 0 {
		docBatches := s.batchFiles(docFiles)
		for _, batch := range docBatches {
			scope, summary := "", fmt.Sprintf("update %d documents", len(batch))
			for _, file := range batch {
				if strings.Contains(strings.ToLower(diffFilePath(file)), "plan") {
					scope = "plans"
				}
			}
			if len(batch) == 1 {
				summary = fileChangeSummary(batch[0])
			}
			unit := s.createCommitUnit(unitIndex, "docs", scope, summary, batch, currentBase)
			units = append(units, unit)
			currentBase = unit.BranchName
			unitIndex++
		}
	}

	// Step 3: Process implementation files, coupling with tests when possible
	usedTestPaths := make(map[string]bool)

	for _, impl := range implFiles {
		path := diffFilePath(impl)
		implKey := getImplKey(path)
		scope := impl.Scope
		if scope == "" {
			scope = git.ExtractModuleScope(path)
		}
		intent := string(impl.Intent)
		if intent == "" {
			intent = "feat"
		}

		testFile, hasMatchingTest := pickMatchingTest(testFilesByKey[implKey], scope, usedTestPaths)

		// Check if we can couple impl + test
		canCouple := s.guardrails.CoupleTests &&
			hasMatchingTest &&
			(impl.LOC+testFile.LOC) <= s.guardrails.MaxLOCPerCommit

		if canCouple {
			usedTestPaths[diffFilePath(testFile)] = true
			coupledBatch := []*git.FileDiff{impl, testFile}

			summary := fmt.Sprintf("implement %s with tests", scope)
			unit := s.createCommitUnit(unitIndex, intent, scope, summary, coupledBatch, currentBase)
			units = append(units, unit)
			currentBase = unit.BranchName
			unitIndex++
		} else {
			// Single impl commit or chunked if > MaxLOC
			chunks := s.splitFileDiff(impl)
			for _, chunk := range chunks {
				chunkScope := chunk.Scope
				if chunkScope == "" {
					chunkScope = scope
				}
				chunkIntent := string(chunk.Intent)
				if chunkIntent == "" {
					chunkIntent = intent
				}
				summary := fileChangeSummary(impl)
				if strings.EqualFold(filepath.Ext(path), ".txt") {
					chunkIntent, chunkScope = "chore", ""
				}
				unit := s.createCommitUnit(unitIndex, chunkIntent, chunkScope, summary, []*git.FileDiff{chunk}, currentBase)
				units = append(units, unit)
				currentBase = unit.BranchName
				unitIndex++
			}

			// If test file exists but couldn't be coupled due to LOC, add it right after
			if hasMatchingTest {
				testPath := diffFilePath(testFile)
				usedTestPaths[testPath] = true
				testScope := testFile.Scope
				if testScope == "" {
					testScope = git.ExtractModuleScope(testPath)
				}
				testSummary := fmt.Sprintf("add unit tests for %s", testScope)
				unit := s.createCommitUnit(unitIndex, "test", testScope, testSummary, []*git.FileDiff{testFile}, currentBase)
				units = append(units, unit)
				currentBase = unit.BranchName
				unitIndex++
			}
		}
	}

	// Step 4: Any standalone tests remaining without matched impl (in deterministic order)
	for _, testFile := range allTestFiles {
		testPath := diffFilePath(testFile)
		if !usedTestPaths[testPath] {
			usedTestPaths[testPath] = true
			scope := testFile.Scope
			if scope == "" {
				scope = git.ExtractModuleScope(testPath)
			}
			if strings.EqualFold(scope, strings.TrimPrefix(filepath.Ext(testPath), ".")) {
				scope = ""
			}
			summary := fileChangeSummary(testFile)
			unit := s.createCommitUnit(unitIndex, "test", scope, summary, []*git.FileDiff{testFile}, currentBase)
			units = append(units, unit)
			currentBase = unit.BranchName
			unitIndex++
		}
	}

	return units
}

func diffFilePath(f *git.FileDiff) string {
	if f.NewPath != "" {
		return f.NewPath
	}
	return f.OldPath
}

func pickMatchingTest(candidates []*git.FileDiff, implScope string, used map[string]bool) (*git.FileDiff, bool) {
	var fallback *git.FileDiff
	for _, candidate := range candidates {
		path := diffFilePath(candidate)
		if used[path] {
			continue
		}
		candScope := candidate.Scope
		if candScope == "" {
			candScope = git.ExtractModuleScope(path)
		}
		if candScope == implScope {
			return candidate, true
		}
		if fallback == nil {
			fallback = candidate
		}
	}
	if fallback != nil {
		return fallback, true
	}
	return nil, false
}

func (s *ASTSlicer) batchFiles(files []*git.FileDiff) [][]*git.FileDiff {
	var batches [][]*git.FileDiff
	var current []*git.FileDiff
	currentLOC := 0

	for _, f := range files {
		if len(current) > 0 && (len(current) >= s.guardrails.MaxFilesPerCommit || currentLOC+f.LOC > s.guardrails.MaxLOCPerCommit) {
			batches = append(batches, current)
			current = []*git.FileDiff{}
			currentLOC = 0
		}
		current = append(current, f)
		currentLOC += f.LOC
	}

	if len(current) > 0 {
		batches = append(batches, current)
	}
	return batches
}

func (s *ASTSlicer) splitFileDiff(fd *git.FileDiff) []*git.FileDiff {
	if fd.LOC <= s.guardrails.MaxLOCPerCommit || len(fd.Hunks) <= 1 {
		return []*git.FileDiff{fd}
	}

	// Split hunks across multiple units if necessary
	var chunks []*git.FileDiff
	var currentHunks []git.Hunk
	currentLOC := 0

	for _, hunk := range fd.Hunks {
		hunkLOC := hunk.Additions + hunk.Deletions
		if len(currentHunks) > 0 && currentLOC+hunkLOC > s.guardrails.MaxLOCPerCommit {
			chunks = append(chunks, &git.FileDiff{
				OldPath: fd.OldPath,
				NewPath: fd.NewPath,
				Status:  fd.Status,
				Scope:   fd.Scope,
				Intent:  fd.Intent,
				LOC:     currentLOC,
				Hunks:   currentHunks,
			})
			currentHunks = []git.Hunk{}
			currentLOC = 0
		}
		currentHunks = append(currentHunks, hunk)
		currentLOC += hunkLOC
	}

	if len(currentHunks) > 0 {
		chunks = append(chunks, &git.FileDiff{
			OldPath: fd.OldPath,
			NewPath: fd.NewPath,
			Status:  fd.Status,
			Scope:   fd.Scope,
			Intent:  fd.Intent,
			LOC:     currentLOC,
			Hunks:   currentHunks,
		})
	}

	return chunks
}

func (s *ASTSlicer) createCommitUnit(index int, commitType, scope, summary string, files []*git.FileDiff, baseBranch string) *AtomicCommitUnit {
	header := FormatHeader(commitType, scope, summary)

	var filePaths []string
	var hunks []git.Hunk
	totalLOC := 0

	for _, f := range files {
		path := f.NewPath
		if path == "" {
			path = f.OldPath
		}
		filePaths = append(filePaths, path)
		totalLOC += f.LOC
		hunks = append(hunks, f.Hunks...)
	}

	bullets := GenerateRationaleBullets(commitType, scope, filePaths, totalLOC, "")
	fullMsg := BuildFullCommitMessage(header, bullets)

	branchSlug := strings.TrimSuffix(strings.ToLower(fmt.Sprintf("%s-%s", commitType, scope)), "-")
	branchSlug = strings.ReplaceAll(branchSlug, "/", "-")
	branchSlug = strings.ReplaceAll(branchSlug, "_", "-")
	branchName := fmt.Sprintf("otto/%d-%s", index, branchSlug)

	return &AtomicCommitUnit{
		Index:       index,
		BranchName:  branchName,
		BaseBranch:  baseBranch,
		Header:      header,
		Type:        commitType,
		Scope:       scope,
		Summary:     summary,
		FullMessage: fullMsg,
		Files:       filePaths,
		LOC:         totalLOC,
		Hunks:       hunks,
		Rationale:   bullets,
		PRTitle:     header,
	}
}

func fileChangeSummary(file *git.FileDiff) string {
	verb := "update"
	switch file.Status {
	case git.FileStatusAdded:
		verb = "add"
	case git.FileStatusDeleted:
		verb = "remove"
	case git.FileStatusRenamed:
		verb = "rename"
	}
	return verb + " " + filepath.Base(diffFilePath(file))
}

func isDocPlan(path string) bool {
	clean := strings.ReplaceAll(strings.ToLower(path), "\\", "/")
	return strings.HasPrefix(clean, "docs/") ||
		strings.Contains(clean, "/docs/") ||
		strings.HasSuffix(clean, ".md")
}

func isTestFile(path string) bool {
	clean := strings.ReplaceAll(strings.ToLower(path), "\\", "/")
	return strings.Contains(clean, "_test.") ||
		strings.Contains(clean, ".test.") ||
		strings.Contains(clean, ".spec.") ||
		strings.HasPrefix(clean, "test/") ||
		strings.HasPrefix(clean, "tests/") ||
		strings.Contains(clean, "/test/") ||
		strings.Contains(clean, "/tests/")
}

func getCorrespondingImplKey(testPath string) string {
	normalized := strings.ReplaceAll(testPath, "\\", "/")
	clean := filepath.ToSlash(filepath.Clean(normalized))
	clean = strings.TrimPrefix(clean, "test/")
	clean = strings.TrimPrefix(clean, "tests/")

	base := filepath.Base(clean)
	ext := filepath.Ext(base)

	noExt := strings.TrimSuffix(base, ext)
	noExt = strings.TrimSuffix(noExt, "_test")
	noExt = strings.TrimSuffix(noExt, ".test")
	noExt = strings.TrimSuffix(noExt, ".spec")

	return noExt
}

func getImplKey(implPath string) string {
	normalized := strings.ReplaceAll(implPath, "\\", "/")
	base := filepath.Base(normalized)
	ext := filepath.Ext(base)
	return strings.TrimSuffix(base, ext)
}

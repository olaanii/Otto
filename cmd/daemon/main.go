package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"math"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"os/signal"
	"path"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
	"unicode/utf8"

	"github.com/otto-git/otto/internal/auth"
	"github.com/otto-git/otto/internal/git"
	"github.com/otto-git/otto/internal/github"
	"github.com/otto-git/otto/internal/slicer"
)

const (
	defaultPortStr    = "3000"
	maxUntrackedBytes = 512 * 1024
)

func findDiskDistFS() http.FileSystem {
	candidates := []string{"dist"}
	if exe, err := os.Executable(); err == nil && exe != "" {
		candidates = append(candidates, filepath.Join(filepath.Dir(exe), "dist"))
	}
	for _, cand := range candidates {
		if info, err := os.Stat(cand); err == nil && info.IsDir() {
			return http.Dir(cand)
		}
	}
	return nil
}

type CommitType string

type DiffHunk struct {
	ID                 string     `json:"id"`
	FilePath           string     `json:"filePath"`
	ModuleScope        string     `json:"moduleScope"`
	Intent             CommitType `json:"intent"`
	Summary            string     `json:"summary"`
	Additions          int        `json:"additions"`
	Deletions          int        `json:"deletions"`
	DiffSnippet        string     `json:"diffSnippet"`
	PromptContext      string     `json:"promptContext,omitempty"`
	SourceAgent        string     `json:"sourceAgent,omitempty"`
	IsBrainstormOrPlan bool       `json:"isBrainstormOrPlan,omitempty"`
	HasCoupledTest     bool       `json:"hasCoupledTest,omitempty"`
}

type AtomicCommitUnit struct {
	ID                 string     `json:"id"`
	Type               CommitType `json:"type"`
	Scope              string     `json:"scope"`
	Title              string     `json:"title"`
	Summary            string     `json:"summary,omitempty"`
	ConventionalHeader string     `json:"conventionalHeader"`
	Header             string     `json:"header,omitempty"`
	FullMessage        string     `json:"full_message,omitempty"`
	BodyBullets        []string   `json:"bodyBullets"`
	BranchName         string     `json:"branchName"`
	ParentBranch       string     `json:"parentBranch"`
	Files              []string   `json:"files,omitempty"`
	Hunks              []DiffHunk `json:"hunks"`
	TotalAdditions     int        `json:"totalAdditions"`
	TotalDeletions     int        `json:"totalDeletions"`
	TotalLoc           int        `json:"totalLoc"`
	LOC                int        `json:"loc,omitempty"`
	ReviewMinutes      int        `json:"reviewMinutes"`
	ComplianceScore    int        `json:"complianceScore"`
	Violations         []string   `json:"violations"`
	Status             string     `json:"status"` // staged, queued, pushed, pr_open, merged, closed, draft
	Sha                string     `json:"sha,omitempty"`
	PrNumber           int        `json:"prNumber,omitempty"`
	PrURL              string     `json:"prUrl,omitempty"`
	PushOutcome        string     `json:"pushOutcome,omitempty"`
	PushError          string     `json:"pushError,omitempty"`
	PublishRemoteURL   string     `json:"publishRemoteUrl,omitempty"`
	PublishBaseSHA     string     `json:"publishBaseSha,omitempty"`
	CreatedAt          string     `json:"createdAt"`
	PromptOrigin       string     `json:"promptOrigin,omitempty"`
	SourceAgent        string     `json:"sourceAgent,omitempty"`
}

type GuardrailPolicy struct {
	MaxLocPerCommit            int    `json:"maxLocPerCommit"`
	MaxFilesPerCommit          int    `json:"maxFilesPerCommit"`
	EnforceConventionalCommits bool   `json:"enforceConventionalCommits"`
	IsolateBrainstormingDocs   bool   `json:"isolateBrainstormingDocs"`
	RequireTestsForFeatFix     bool   `json:"requireTestsForFeatFix"`
	AutoCommitCadenceMinutes   int    `json:"autoCommitCadenceMinutes"`
	AutoPushToGitHub           bool   `json:"autoPushToGitHub"`
	BranchPrefix               string `json:"branchPrefix"`
	BaseBranch                 string `json:"baseBranch"`
}

type GitHubConfig struct {
	Owner         string `json:"owner"`
	Repo          string `json:"repo"`
	DefaultBranch string `json:"defaultBranch"`
	Connected     bool   `json:"connected"`
	LastSyncedAt  string `json:"lastSyncedAt,omitempty"`
	Mode          string `json:"mode,omitempty"`
	Token         string `json:"-"`
	HasToken      bool   `json:"hasToken"`
	UserLogin     string `json:"userLogin,omitempty"`
	UserName      string `json:"userName,omitempty"`
	AvatarURL     string `json:"avatarUrl,omitempty"`
	Scopes        string `json:"scopes,omitempty"`
}

type GoogleUserProfile struct {
	Email        string `json:"email"`
	Name         string `json:"name"`
	AuthProvider string `json:"authProvider"`
	AvatarURL    string `json:"avatarUrl,omitempty"`
}

type AntigravitySession struct {
	Connected      bool              `json:"connected"`
	ActiveAgent    string            `json:"activeAgent"`
	ConversationID string            `json:"conversationId"`
	ProjectID      string            `json:"projectId"`
	Model          string            `json:"model"`
	WorktreePath   string            `json:"worktreePath"`
	Version        string            `json:"version"`
	User           GoogleUserProfile `json:"user"`
	ConnectedAt    string            `json:"connectedAt,omitempty"`
}

type IdeAgentProfile struct {
	ID               string     `json:"id"`
	Name             string     `json:"name"`
	Status           string     `json:"status"`
	Connected        bool       `json:"connected"`
	Model            string     `json:"model,omitempty"`
	HandshakeToken   string     `json:"handshakeToken,omitempty"`
	PendingWorkspace string     `json:"pendingWorkspace,omitempty"`
	CurrentPrompt    string     `json:"currentPrompt,omitempty"`
	ActiveFiles      []string   `json:"activeFiles,omitempty"`
	LastActiveAt     *time.Time `json:"lastActiveAt,omitempty"`
}

type AppState struct {
	Policy                  GuardrailPolicy               `json:"policy"`
	GitHubConfig            GitHubConfig                  `json:"githubConfig"`
	IdeProfiles             []IdeAgentProfile             `json:"ideProfiles"`
	WorkingTreeHunks        []DiffHunk                    `json:"workingTreeHunks"`
	StagedAtomicStack       []AtomicCommitUnit            `json:"stagedAtomicStack"`
	AnalysisKey             string                        `json:"analysisKey,omitempty"`
	SplitKey                string                        `json:"splitKey,omitempty"`
	PushedStack             []AtomicCommitUnit            `json:"pushedStack"`
	PushedStackByWorkspace  map[string][]AtomicCommitUnit `json:"pushedStackByWorkspace,omitempty"`
	LocalCommitsByWorkspace map[string][]AtomicCommitUnit `json:"localCommitsByWorkspace,omitempty"`
	LocalCommits            []AtomicCommitUnit            `json:"localCommits,omitempty"`
	DaemonActive            bool                          `json:"daemonActive"`
	Antigravity             *AntigravitySession           `json:"antigravity,omitempty"`
	RecentWorkspaces        []string                      `json:"recentWorkspaces,omitempty"`
	LlmKeys                 map[string]string             `json:"llmKeys,omitempty"`
}

type oauthChallenge struct {
	CodeVerifier string
	RedirectURI  string
	Provider     string
	ExpiresAt    time.Time
}

type localSession struct {
	Token     string
	JWT       string
	UserID    string
	Email     string
	Name      string
	Provider  string
	AvatarURL string
	CreatedAt time.Time
	ExpiresAt time.Time
}

type DaemonServer struct {
	mu                     sync.RWMutex
	state                  AppState
	stateFile              string
	vault                  *SecretVault
	rawLlmKeys             map[string]string
	antigravity            AntigravitySession
	clientsMu              sync.Mutex
	sseClients             map[chan string]struct{}
	nonce                  string
	uiSessionToken         string
	sessions               map[string]localSession
	activeSession          string
	oauthPending           map[string]oauthChallenge
	rateLimiter            *RateLimiter
	httpClient             *http.Client
	clerkMiddleware        *auth.ClerkMiddleware
	listenPort             int
	linkedAgents           []AgentAccountBinding
	cliHarnessRunner       func(context.Context, string, string, string, string) (string, error)
	cliHarnessStreamRunner func(context.Context, string, string, string, func(string) error) (string, error)
	updater                *UpdateManager
	rebaseApprovalStore    rebaseApprovals
}

func hiddenCmd(name string, args ...string) *exec.Cmd {
	cmd := exec.Command(name, args...)
	git.HideWindow(cmd)
	return cmd
}

func hiddenCmdContext(ctx context.Context, name string, args ...string) *exec.Cmd {
	cmd := exec.CommandContext(ctx, name, args...)
	git.HideWindow(cmd)
	return cmd
}

func (s *DaemonServer) SetPort(port int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.listenPort = port
}

func (s *DaemonServer) activeBaseURL() string {
	s.mu.RLock()
	port := s.listenPort
	s.mu.RUnlock()
	if port <= 0 {
		port = 3000
	}
	return fmt.Sprintf("http://127.0.0.1:%d", port)
}

// GitRemoteInfo holds parsed remote repository information.
type GitRemoteInfo struct {
	Owner         string `json:"owner"`
	Repo          string `json:"repo"`
	DefaultBranch string `json:"defaultBranch"`
}

// detectAntigravityEnv resolves runtime agent identifiers dynamically without hardcoded IDs.
func detectAntigravityEnv() (agent, convID, projID, version string) {
	agent = strings.TrimSpace(os.Getenv("ANTIGRAVITY_AGENT"))
	if agent == "" {
		agent = "antigravity"
	}
	convID = strings.TrimSpace(os.Getenv("ANTIGRAVITY_CONVERSATION_ID"))
	if convID == "" {
		if tok, err := generateRandomToken(16); err == nil {
			convID = fmt.Sprintf("%s-%s-%s-%s-%s", tok[:8], tok[8:12], tok[12:16], tok[16:20], tok[20:32])
		}
	}
	projID = strings.TrimSpace(os.Getenv("ANTIGRAVITY_PROJECT_ID"))
	if projID == "" {
		if cwd, err := os.Getwd(); err == nil && cwd != "" {
			projID = strings.ToLower(strings.ReplaceAll(filepath.Base(cwd), " ", "-"))
		}
		if projID == "" || projID == "." || projID == "/" || projID == `\` {
			projID = "local-workspace"
		}
	}
	version = "2.0"
	return
}

// detectModelFromSettings resolves the active Antigravity model.
func detectModelFromSettings() string {
	home, err := os.UserHomeDir()
	if err == nil {
		settingsPath := filepath.Join(home, ".gemini", "antigravity-cli", "settings.json")
		if data, readErr := os.ReadFile(settingsPath); readErr == nil {
			var parsed map[string]any
			if unmarshalErr := json.Unmarshal(data, &parsed); unmarshalErr == nil {
				if m, ok := parsed["model"].(string); ok && m != "" {
					return m
				}
			}
		}
	}
	return "Gemini 3.8 Flash (High)"
}

// runAntigravityAstSlicer decomposes diff hunks via internal/slicer and internal/git while enforcing atomic guardrails.
func runAntigravityAstSlicer(hunks []DiffHunk, policy GuardrailPolicy) ([]AtomicCommitUnit, map[string]any) {
	start := time.Now()

	normalizedPolicy := normalizePolicy(policy)
	if len(hunks) == 0 {
		return []AtomicCommitUnit{}, map[string]any{
			"executionTimeMs":    float64(time.Since(start).Microseconds()) / 1000.0,
			"guardrailsVerified": true,
			"engine":             "otto-ast-slicer-v2",
		}
	}

	report, hunksByFile := buildDiffReportFromHunks(hunks)
	slicerUnits := slicer.NewASTSlicer(&slicer.SlicerGuardrails{
		MaxLOCPerCommit:   normalizedPolicy.MaxLocPerCommit,
		MaxFilesPerCommit: normalizedPolicy.MaxFilesPerCommit,
		CoupleTests:       true,
		IsolateDocs:       normalizedPolicy.IsolateBrainstormingDocs,
	}).SliceDiffReport(report, normalizedPolicy.BaseBranch)

	slices := mapSlicerUnitsToDaemonUnits(slicerUnits, hunksByFile, normalizedPolicy)
	guardrailsVerified := true
	for _, u := range slices {
		if len(u.Violations) > 0 || u.TotalLoc > normalizedPolicy.MaxLocPerCommit || len(u.Files) > normalizedPolicy.MaxFilesPerCommit {
			guardrailsVerified = false
			break
		}
	}

	elapsedMs := float64(time.Since(start).Microseconds()) / 1000.0
	metrics := map[string]any{
		"executionTimeMs":    elapsedMs,
		"guardrailsVerified": guardrailsVerified,
		"engine":             "otto-ast-slicer-v2",
	}
	return slices, metrics
}

func normalizePolicy(p GuardrailPolicy) GuardrailPolicy {
	if p.MaxLocPerCommit <= 0 {
		p.MaxLocPerCommit = 80
	}
	if p.MaxFilesPerCommit <= 0 {
		p.MaxFilesPerCommit = 3
	}
	if strings.TrimSpace(p.BaseBranch) == "" {
		p.BaseBranch = "main"
	}
	if strings.TrimSpace(p.BranchPrefix) == "" {
		p.BranchPrefix = "otto/atomic"
	}
	return p
}

func isDocPlanPath(fp string) bool {
	clean := strings.ReplaceAll(strings.ToLower(fp), "\\", "/")
	return strings.HasPrefix(clean, "docs/") ||
		strings.Contains(clean, "/docs/") ||
		strings.HasSuffix(clean, ".md")
}

func isTestFilePath(fp string) bool {
	clean := strings.ReplaceAll(strings.ToLower(fp), "\\", "/")
	return strings.Contains(clean, "_test.") ||
		strings.Contains(clean, ".test.") ||
		strings.Contains(clean, ".spec.") ||
		strings.HasPrefix(clean, "test/") ||
		strings.HasPrefix(clean, "tests/") ||
		strings.Contains(clean, "/test/") ||
		strings.Contains(clean, "/tests/")
}

func buildDiffReportFromHunks(hunks []DiffHunk) (*git.DiffReport, map[string][]DiffHunk) {
	fileOrder := make([]string, 0)
	hunksByFile := make(map[string][]DiffHunk)

	for _, h := range hunks {
		fp := filepath.ToSlash(strings.TrimSpace(h.FilePath))
		if fp == "" {
			fp = "workspace/changes.txt"
		}
		h.FilePath = fp
		if _, exists := hunksByFile[fp]; !exists {
			fileOrder = append(fileOrder, fp)
		}
		hunksByFile[fp] = append(hunksByFile[fp], h)
	}

	report := &git.DiffReport{
		Files: make([]*git.FileDiff, 0, len(fileOrder)),
	}

	for _, fp := range fileOrder {
		fh := hunksByFile[fp]
		fd := &git.FileDiff{
			OldPath: fp,
			NewPath: fp,
			Status:  git.FileStatusModified,
			Hunks:   make([]git.Hunk, 0, len(fh)),
		}

		for _, dh := range fh {
			gh := git.Hunk{
				Header:      fmt.Sprintf("@@ -1,%d +1,%d @@ %s", dh.Deletions, dh.Additions, dh.ID),
				OldStart:    1,
				OldLines:    dh.Deletions,
				NewStart:    1,
				NewLines:    dh.Additions,
				SectionInfo: dh.Summary,
				Additions:   dh.Additions,
				Deletions:   dh.Deletions,
			}
			if dh.DiffSnippet != "" {
				parsed := parseSingleFileDiffSnippet(fp, dh.DiffSnippet)
				if parsed != nil && len(parsed.Hunks) > 0 {
					gh = parsed.Hunks[0]
					if gh.Additions == 0 && gh.Deletions == 0 {
						gh.Additions = dh.Additions
						gh.Deletions = dh.Deletions
					}
					if parsed.Status != "" {
						fd.Status = parsed.Status
					}
				}
			}
			fd.Hunks = append(fd.Hunks, gh)
			fd.Additions += dh.Additions
			fd.Deletions += dh.Deletions
			fd.LOC += dh.Additions + dh.Deletions

			if fd.Scope == "" && dh.ModuleScope != "" {
				fd.Scope = dh.ModuleScope
			}
			if fd.Intent == "" && dh.Intent != "" {
				fd.Intent = git.Intent(dh.Intent)
			}
			if dh.IsBrainstormOrPlan {
				fd.Intent = git.IntentDocs
				fd.Scope = "plans"
			}
			if dh.HasCoupledTest {
				fd.Intent = git.IntentTest
			}
		}

		if fd.Scope == "" {
			fd.Scope = git.ExtractModuleScope(fp)
		}
		if fd.Intent == "" {
			fd.Intent = git.ClassifyFileIntent(fd)
		}

		report.Files = append(report.Files, fd)
		report.TotalAdditions += fd.Additions
		report.TotalDeletions += fd.Deletions
		report.TotalLOC += fd.LOC
	}

	return report, hunksByFile
}

func parseSingleFileDiffSnippet(fp, snippet string) *git.FileDiff {
	text := snippet
	if !strings.Contains(text, "diff --git ") {
		text = fmt.Sprintf("diff --git a/%s b/%s\n--- a/%s\n+++ b/%s\n%s\n", fp, fp, fp, fp, strings.TrimSpace(snippet))
	}
	r := git.ParseDiff(text)
	if len(r.Files) > 0 {
		return r.Files[0]
	}
	return nil
}

func mapSlicerUnitsToDaemonUnits(
	slicerUnits []*slicer.AtomicCommitUnit,
	hunksByFile map[string][]DiffHunk,
	policy GuardrailPolicy,
) []AtomicCommitUnit {
	slices := make([]AtomicCommitUnit, 0, len(slicerUnits))
	fileCursor := make(map[string]int)
	branchMap := make(map[string]string, len(slicerUnits))

	prefix := strings.TrimRight(policy.BranchPrefix, "/-")
	nowStr := time.Now().UTC().Format(time.RFC3339)

	for _, su := range slicerUnits {
		branchName := su.BranchName
		if prefix != "" && strings.HasPrefix(su.BranchName, "otto/") {
			slug := strings.TrimPrefix(su.BranchName, "otto/")
			branchName = fmt.Sprintf("%s-%s", prefix, slug)
		}
		branchMap[su.BranchName] = branchName

		parentBranch := su.BaseBranch
		if mappedParent, ok := branchMap[su.BaseBranch]; ok {
			parentBranch = mappedParent
		} else if parentBranch == "" {
			parentBranch = policy.BaseBranch
		}

		mappedHunks := make([]DiffHunk, 0, len(su.Hunks))
		fileSet := make(map[string]bool)
		uniqueFiles := make([]string, 0, len(su.Files))
		for _, fp := range su.Files {
			norm := filepath.ToSlash(fp)
			if !fileSet[norm] {
				fileSet[norm] = true
				uniqueFiles = append(uniqueFiles, norm)
			}
		}

		// Re-associate git.Hunks back to original DiffHunks cleanly per file.
		if len(su.Files) == 1 {
			fp := filepath.ToSlash(su.Files[0])
			allFileHunks := hunksByFile[fp]
			startIdx := fileCursor[fp]
			count := len(su.Hunks)
			if count == 0 && startIdx < len(allFileHunks) {
				count = len(allFileHunks) - startIdx
			}
			endIdx := startIdx + count
			if endIdx > len(allFileHunks) {
				endIdx = len(allFileHunks)
			}
			if startIdx < endIdx {
				mappedHunks = append(mappedHunks, allFileHunks[startIdx:endIdx]...)
				fileCursor[fp] = endIdx
			}
		} else {
			for _, fp := range uniqueFiles {
				allFileHunks := hunksByFile[fp]
				startIdx := fileCursor[fp]
				if startIdx < len(allFileHunks) {
					mappedHunks = append(mappedHunks, allFileHunks[startIdx:]...)
					fileCursor[fp] = len(allFileHunks)
				}
			}
		}

		totalAdd := 0
		totalDel := 0
		for _, h := range mappedHunks {
			totalAdd += h.Additions
			totalDel += h.Deletions
		}
		totalLoc := totalAdd + totalDel
		if totalLoc == 0 && su.LOC > 0 {
			totalLoc = su.LOC
			totalAdd = su.LOC
		}

		violations := make([]string, 0)
		score := 100
		if policy.MaxLocPerCommit > 0 && totalLoc > policy.MaxLocPerCommit {
			violations = append(violations, fmt.Sprintf("Exceeds max %d LOC guardrail (%d LOC)", policy.MaxLocPerCommit, totalLoc))
			score -= 30
		}
		if policy.MaxFilesPerCommit > 0 && len(uniqueFiles) > policy.MaxFilesPerCommit {
			violations = append(violations, fmt.Sprintf("Exceeds max %d files guardrail (%d files)", policy.MaxFilesPerCommit, len(uniqueFiles)))
			score -= 25
		}
		if score < 0 {
			score = 0
		}

		reviewMins := (totalLoc + 39) / 40
		if reviewMins < 1 {
			reviewMins = 1
		}

		slices = append(slices, AtomicCommitUnit{
			ID:                 fmt.Sprintf("slice-%02d", su.Index),
			Type:               CommitType(su.Type),
			Scope:              su.Scope,
			Title:              su.Summary,
			Summary:            su.Summary,
			ConventionalHeader: su.Header,
			Header:             su.Header,
			FullMessage:        su.FullMessage,
			BodyBullets:        su.Rationale,
			BranchName:         branchName,
			ParentBranch:       parentBranch,
			Files:              uniqueFiles,
			Hunks:              mappedHunks,
			TotalAdditions:     totalAdd,
			TotalDeletions:     totalDel,
			TotalLoc:           totalLoc,
			LOC:                totalLoc,
			ReviewMinutes:      reviewMins,
			ComplianceScore:    score,
			Violations:         violations,
			Status:             "staged",
			CreatedAt:          nowStr,
		})
	}

	return slices
}

// ParseGitRemote parses a git remote URL into owner, repo, and default branch (defaulting to "main").
func ParseGitRemote(remoteURL string) (owner string, repo string, defaultBranch string, err error) {
	trimmed := strings.TrimSpace(remoteURL)
	if trimmed == "" {
		out, execErr := hiddenCmd("git", "remote", "get-url", "origin").Output()
		if execErr == nil && len(out) > 0 {
			trimmed = strings.TrimSpace(string(out))
		} else {
			return "", "", "main", fmt.Errorf("no git remote found")
		}
	}

	trimmed = strings.TrimSuffix(trimmed, "/")
	trimmed = strings.TrimSuffix(trimmed, ".git")
	trimmed = strings.TrimSuffix(trimmed, "/")

	var pathPart string
	if strings.Contains(trimmed, "github.com/") {
		idx := strings.Index(trimmed, "github.com/")
		pathPart = trimmed[idx+len("github.com/"):]
	} else if strings.Contains(trimmed, "github.com:") {
		idx := strings.Index(trimmed, "github.com:")
		pathPart = trimmed[idx+len("github.com:"):]
	} else if strings.Contains(trimmed, "://") {
		parts := strings.Split(trimmed, "://")
		if len(parts) > 1 {
			slashIdx := strings.Index(parts[1], "/")
			if slashIdx != -1 {
				pathPart = parts[1][slashIdx+1:]
			}
		}
	} else if strings.Contains(trimmed, ":") {
		colonIdx := strings.Index(trimmed, ":")
		pathPart = trimmed[colonIdx+1:]
	} else {
		pathPart = trimmed
	}

	pathPart = strings.Trim(pathPart, "/")
	segments := strings.Split(pathPart, "/")
	if len(segments) >= 2 {
		owner = segments[len(segments)-2]
		repo = segments[len(segments)-1]
		defaultBranch = "main"
		return owner, repo, defaultBranch, nil
	}

	return "", "", "", fmt.Errorf("unable to parse git remote URL: %s", remoteURL)
}

// ParseGitHubRemote is an alias for ParseGitRemote.
func ParseGitHubRemote(remoteURL string) (owner string, repo string, defaultBranch string, err error) {
	return ParseGitRemote(remoteURL)
}

// DetectGitRemote returns a GitRemoteInfo struct parsed from remoteURL or the local repository origin.
func DetectGitRemote(remoteURL string) (GitRemoteInfo, error) {
	owner, repo, branch, err := ParseGitRemote(remoteURL)
	if err != nil {
		return GitRemoteInfo{}, err
	}
	return GitRemoteInfo{
		Owner:         owner,
		Repo:          repo,
		DefaultBranch: branch,
	}, nil
}

// DetectGitRemote method on DaemonServer.
func (s *DaemonServer) DetectGitRemote(remoteURL string) (GitRemoteInfo, error) {
	return DetectGitRemote(remoteURL)
}

func NewDaemonServer() *DaemonServer {
	dataDir := ".data"
	_ = os.MkdirAll(dataDir, 0755)
	return NewDaemonServerWithPaths(filepath.Join(dataDir, "atomik-state.json"), DefaultSecretsPath())
}

func NewDaemonServerWithPath(stateFile string) *DaemonServer {
	secretsFile := filepath.Join(filepath.Dir(stateFile), "secrets.bin")
	return NewDaemonServerWithPaths(stateFile, secretsFile)
}

func NewDaemonServerWithPaths(stateFile, secretsFile string) *DaemonServer {
	dir := filepath.Dir(stateFile)
	if dir != "" && dir != "." {
		_ = os.MkdirAll(dir, 0755)
	}

	agent, convID, projID, version := detectAntigravityEnv()
	model := detectModelFromSettings()
	worktree := ""
	if cwd, err := os.Getwd(); err == nil {
		worktree = gitRepositoryRoot(cwd)
	}

	uiTok, err := generateRandomToken(24)
	if err != nil {
		uiTok = ""
	}

	vault, vErr := NewSecretVault(secretsFile)
	if vErr != nil {
		log.Printf("Warning: could not initialize secret vault at %s: %v", secretsFile, vErr)
	}

	s := &DaemonServer{
		stateFile:      stateFile,
		vault:          vault,
		rawLlmKeys:     make(map[string]string),
		sseClients:     make(map[chan string]struct{}),
		uiSessionToken: uiTok,
		sessions:       make(map[string]localSession),
		oauthPending:   make(map[string]oauthChallenge),
		rateLimiter:    NewRateLimiter(20, 30),
		httpClient:     &http.Client{Timeout: 10 * time.Second},
		antigravity: AntigravitySession{
			Connected:      false,
			ActiveAgent:    agent,
			ConversationID: convID,
			ProjectID:      projID,
			Model:          model,
			WorktreePath:   worktree,
			Version:        version,
			User: GoogleUserProfile{
				Email:        "",
				Name:         "",
				AuthProvider: "google",
			},
			ConnectedAt: "",
		},
	}
	s.loadOrInitState()
	s.updater = NewUpdateManager(func(snap UpdateStatus) {
		s.broadcastEvent("update_ready", snap)
	})
	return s
}

// SetNonce configures the daemon's IPC lockfile nonce and activates mutating-route auth enforcement.
func (s *DaemonServer) SetNonce(nonce string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.nonce = strings.TrimSpace(nonce)
}

// SetRateLimiter overrides the server rate limiter (primarily for deterministic testing).
func (s *DaemonServer) SetRateLimiter(rl *RateLimiter) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.rateLimiter = rl
}

func (s *DaemonServer) loadOrInitState() {
	s.mu.Lock()
	defer s.mu.Unlock()

	loaded := false
	migratedSecrets := false
	workspacePathChanged := false
	data, err := os.ReadFile(s.stateFile)
	if err == nil {
		if err := json.Unmarshal(data, &s.state); err == nil && s.state.Policy.MaxLocPerCommit > 0 {
			loaded = true
			if s.state.Antigravity != nil {
				s.antigravity = *s.state.Antigravity
			}
			// Migrate any legacy plaintext LLM keys out of state.json into DPAPI SecretVault.
			for k, v := range s.state.LlmKeys {
				if isNonSecretLlmConfigKey(k) || strings.TrimSpace(v) == "" {
					continue
				}
				if !strings.Contains(v, "...") {
					s.rawLlmKeys[k] = v
					if s.vault != nil {
						_ = s.vault.Set("llm_key_"+k, v)
					}
					migratedSecrets = true
				}
				delete(s.state.LlmKeys, k)
			}
		}
	}
	if loaded {
		persistedPath := strings.TrimSpace(s.antigravity.WorktreePath)
		s.antigravity.WorktreePath = gitRepositoryRoot(persistedPath)
		workspacePathChanged = persistedPath != s.antigravity.WorktreePath
	}

	if !loaded {
		s.state = AppState{
			Policy: GuardrailPolicy{
				MaxLocPerCommit:            80,
				MaxFilesPerCommit:          3,
				EnforceConventionalCommits: true,
				IsolateBrainstormingDocs:   true,
				RequireTestsForFeatFix:     true,
				AutoCommitCadenceMinutes:   15,
				AutoPushToGitHub:           true,
				BranchPrefix:               "otto/atomic",
				BaseBranch:                 "main",
			},
			GitHubConfig: GitHubConfig{
				Owner:         "",
				Repo:          "",
				DefaultBranch: "main",
				Connected:     false,
				LastSyncedAt:  "",
				Mode:          "realtime_antigravity_bridge",
			},
			IdeProfiles: []IdeAgentProfile{
				{
					ID:        "antigravity",
					Name:      "Google Antigravity",
					Status:    "idle",
					Connected: false,
					Model:     "Gemini 3.8 Flash (High)",
				},
				{
					ID:        "cursor",
					Name:      "Cursor IDE",
					Status:    "idle",
					Connected: false,
				},
				{
					ID:        "vscode",
					Name:      "VS Code Copilot",
					Status:    "idle",
					Connected: false,
				},
				{
					ID:        "claude_code",
					Name:      "Claude Code",
					Status:    "idle",
					Connected: false,
				},
			},
			WorkingTreeHunks:  []DiffHunk{},
			StagedAtomicStack: []AtomicCommitUnit{},
			PushedStack:       []AtomicCommitUnit{},
			DaemonActive:      true,
			RecentWorkspaces:  []string{},
			LlmKeys:           make(map[string]string),
		}
	}
	profilesChanged := ensureDefaultIdeProfiles(&s.state)

	if s.state.LlmKeys == nil {
		s.state.LlmKeys = make(map[string]string)
	}

	// Hydrate decrypted secrets from SecretVault into memory only.
	if s.vault != nil {
		if tok, ok := s.vault.Get("github_token"); ok && strings.TrimSpace(tok) != "" {
			s.state.GitHubConfig.Token = tok
			s.state.GitHubConfig.HasToken = true
		}
		for _, vk := range s.vault.Keys() {
			if strings.HasPrefix(vk, "llm_key_") {
				provider := strings.TrimPrefix(vk, "llm_key_")
				if val, ok := s.vault.Get(vk); ok && strings.TrimSpace(val) != "" {
					s.rawLlmKeys[provider] = val
				}
			}
		}
	}
	if s.state.GitHubConfig.Connected || s.state.GitHubConfig.Token != "" {
		s.state.GitHubConfig.HasToken = s.state.GitHubConfig.Token != "" || s.state.GitHubConfig.Connected
	}

	if !loaded || migratedSecrets || workspacePathChanged || profilesChanged {
		s.saveStateLocked()
	}
}

func ensureDefaultIdeProfiles(state *AppState) bool {
	if state == nil {
		return false
	}
	defaults := []IdeAgentProfile{
		{ID: "antigravity", Name: "Google Antigravity", Status: "idle"},
		{ID: "cursor", Name: "Cursor IDE", Status: "idle"},
		{ID: "vscode", Name: "VS Code Copilot", Status: "idle"},
		{ID: "claude_code", Name: "Claude Code", Status: "idle"},
	}
	known := make(map[string]struct{}, len(state.IdeProfiles))
	for _, profile := range state.IdeProfiles {
		known[strings.ToLower(strings.TrimSpace(profile.ID))] = struct{}{}
	}
	changed := false
	for _, profile := range defaults {
		id := strings.ToLower(profile.ID)
		if _, exists := known[id]; exists {
			continue
		}
		state.IdeProfiles = append(state.IdeProfiles, profile)
		known[id] = struct{}{}
		changed = true
	}
	return changed
}

func isNonSecretLlmConfigKey(key string) bool {
	return strings.HasSuffix(key, "_url") || strings.HasSuffix(key, "_model")
}

func nonSecretLlmConfig(src map[string]string) map[string]string {
	if len(src) == 0 {
		return map[string]string{}
	}
	out := make(map[string]string)
	for k, v := range src {
		if isNonSecretLlmConfigKey(k) {
			out[k] = v
		}
	}
	return out
}

func (s *DaemonServer) setGitHubTokenLocked(token string) error {
	trimmed := strings.TrimSpace(token)
	s.state.GitHubConfig.Token = trimmed
	s.state.GitHubConfig.HasToken = trimmed != ""
	if s.vault == nil {
		return nil
	}
	if trimmed == "" {
		return s.vault.Delete("github_token")
	}
	return s.vault.Set("github_token", trimmed)
}

func (s *DaemonServer) getGitHubTokenLocked() string {
	if tok := strings.TrimSpace(s.state.GitHubConfig.Token); tok != "" {
		return tok
	}
	if s.vault != nil {
		if tok, ok := s.vault.Get("github_token"); ok && strings.TrimSpace(tok) != "" {
			return strings.TrimSpace(tok)
		}
	}
	return strings.TrimSpace(os.Getenv("GITHUB_TOKEN"))
}

func (s *DaemonServer) setLlmKeyLocked(providerID, apiKey string) error {
	if s.rawLlmKeys == nil {
		s.rawLlmKeys = make(map[string]string)
	}
	trimmed := strings.TrimSpace(apiKey)
	if trimmed == "" {
		delete(s.rawLlmKeys, providerID)
		delete(s.state.LlmKeys, providerID)
		if s.vault != nil {
			return s.vault.Delete("llm_key_" + providerID)
		}
		return nil
	}
	s.rawLlmKeys[providerID] = trimmed
	delete(s.state.LlmKeys, providerID)
	if s.vault != nil {
		return s.vault.Set("llm_key_"+providerID, trimmed)
	}
	return nil
}

func (s *DaemonServer) getLlmKeyLocked(providerID string) string {
	if s.rawLlmKeys != nil {
		if val := strings.TrimSpace(s.rawLlmKeys[providerID]); val != "" {
			return val
		}
	}
	if s.state.LlmKeys != nil {
		if val := strings.TrimSpace(s.state.LlmKeys[providerID]); val != "" {
			return val
		}
	}
	if s.vault != nil {
		if val, ok := s.vault.Get("llm_key_" + providerID); ok && strings.TrimSpace(val) != "" {
			return strings.TrimSpace(val)
		}
	}
	switch providerID {
	case "gemini":
		return strings.TrimSpace(os.Getenv("GEMINI_API_KEY"))
	case "anthropic", "claude":
		return strings.TrimSpace(os.Getenv("ANTHROPIC_API_KEY"))
	case "openai":
		return strings.TrimSpace(os.Getenv("OPENAI_API_KEY"))
	case "openrouter":
		return strings.TrimSpace(os.Getenv("OPENROUTER_API_KEY"))
	default:
		return ""
	}
}

func (s *DaemonServer) getLlmConfigValueLocked(key, envVar, defaultVal string) string {
	if s.state.LlmKeys != nil {
		if v := strings.TrimSpace(s.state.LlmKeys[key]); v != "" {
			return v
		}
	}
	if envVar != "" {
		if v := strings.TrimSpace(os.Getenv(envVar)); v != "" {
			return v
		}
	}
	return defaultVal
}

func (s *DaemonServer) saveStateLocked() {
	agCopy := s.antigravity
	s.state.Antigravity = &agCopy

	diskState := s.state
	diskState.Antigravity = &agCopy
	diskState.GitHubConfig.Token = ""
	diskState.LlmKeys = nonSecretLlmConfig(s.state.LlmKeys)

	data, err := json.MarshalIndent(diskState, "", "  ")
	if err != nil {
		return
	}

	dir := filepath.Dir(s.stateFile)
	if dir != "" && dir != "." {
		_ = os.MkdirAll(dir, 0755)
	}
	tmp, err := os.CreateTemp(dir, ".state-*.tmp")
	if err != nil {
		_ = os.WriteFile(s.stateFile, data, 0600)
		return
	}
	tmpName := tmp.Name()
	if _, err := tmp.Write(data); err != nil {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
		return
	}
	_ = tmp.Sync()
	_ = tmp.Close()
	_ = os.Chmod(tmpName, 0600)
	if err := os.Rename(tmpName, s.stateFile); err != nil {
		_ = os.Remove(tmpName)
		_ = os.WriteFile(s.stateFile, data, 0600)
	}
}

func (s *DaemonServer) maskedStateLocked() AppState {
	safe := s.state
	agCopy := s.antigravity
	safe.Antigravity = &agCopy
	safe.PushedStackByWorkspace = nil
	safe.LocalCommitsByWorkspace = nil
	safe.GitHubConfig.Token = ""
	if s.state.GitHubConfig.Token != "" || s.state.GitHubConfig.HasToken || s.state.GitHubConfig.Connected {
		safe.GitHubConfig.HasToken = true
	}

	mergedKeys := make(map[string]string, len(s.state.LlmKeys)+len(s.rawLlmKeys))
	for k, v := range s.state.LlmKeys {
		mergedKeys[k] = v
	}
	for k, v := range s.rawLlmKeys {
		mergedKeys[k] = v
	}
	safe.LlmKeys = maskLlmKeys(mergedKeys)
	return safe
}

func maskAppState(st AppState) AppState {
	st.GitHubConfig.Token = ""
	st.LlmKeys = maskLlmKeys(st.LlmKeys)
	st.PushedStackByWorkspace = nil
	st.LocalCommitsByWorkspace = nil
	return st
}

func (s *DaemonServer) sanitizedStateLocked() AppState {
	safeState := s.state
	safeState.GitHubConfig.Token = ""
	safeState.PushedStackByWorkspace = nil
	safeState.LocalCommitsByWorkspace = nil
	if s.state.GitHubConfig.Token != "" || s.state.GitHubConfig.Connected {
		safeState.GitHubConfig.HasToken = true
	}
	safeState.LlmKeys = maskLlmKeys(s.state.LlmKeys)
	if s.state.RecentWorkspaces != nil {
		safeState.RecentWorkspaces = append([]string(nil), s.state.RecentWorkspaces...)
	}
	return safeState
}

func (s *DaemonServer) broadcastEvent(eventType string, payload any) {
	s.clientsMu.Lock()
	defer s.clientsMu.Unlock()

	switch v := payload.(type) {
	case GitHubConfig:
		v.Token = ""
		payload = v
	case AppState:
		payload = maskAppState(v)
	case *AppState:
		if v != nil {
			masked := maskAppState(*v)
			payload = &masked
		}
	}

	msgData, _ := json.Marshal(map[string]any{
		"type":      eventType,
		"timestamp": time.Now().UTC().Format(time.RFC3339),
		"payload":   payload,
	})
	msg := fmt.Sprintf("data: %s\n\n", string(msgData))

	for ch := range s.sseClients {
		select {
		case ch <- msg:
		default:
		}
	}
}

func maskSecretKey(key string) string {
	if key == "" {
		return ""
	}
	if len(key) <= 8 {
		return "sk-...****"
	}
	prefix := "..."
	if strings.HasPrefix(key, "sk-") {
		prefix = "sk-..."
	} else if len(key) > 6 {
		prefix = key[:3] + "..."
	}
	return prefix + key[len(key)-4:]
}

func maskLlmKeys(keys map[string]string) map[string]string {
	if keys == nil {
		return nil
	}
	masked := make(map[string]string, len(keys))
	for k, v := range keys {
		if isNonSecretLlmConfigKey(k) {
			masked[k] = v
		} else {
			masked[k] = maskSecretKey(v)
		}
	}
	return masked
}

func isLoopbackOrigin(origin string) bool {
	if origin == "" {
		return true
	}
	u, err := url.Parse(origin)
	if err != nil || u.User != nil {
		return false
	}
	if u.Scheme == "tauri" && (u.Host == "localhost" || u.Hostname() == "localhost") {
		return true
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return false
	}
	h := u.Hostname()
	return h == "localhost" || h == "127.0.0.1" || h == "::1" || h == "[::1]"
}

func (s *DaemonServer) enableCORS(w http.ResponseWriter, r *http.Request) bool {
	w.Header().Add("Vary", "Origin")
	origin := r.Header.Get("Origin")
	if origin != "" {
		if !isLoopbackOrigin(origin) {
			http.Error(w, "Forbidden origin", http.StatusForbidden)
			return true
		}
		w.Header().Set("Access-Control-Allow-Origin", origin)
	}
	w.Header().Set("Access-Control-Allow-Methods", "GET, POST, OPTIONS, PUT, DELETE")
	w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Requested-With, X-Otto-Nonce, X-Skip-Auth")
	if r.Method == http.MethodOptions {
		w.WriteHeader(http.StatusOK)
		return true
	}
	return false
}

func isMutatingMethod(method string) bool {
	switch method {
	case http.MethodPost, http.MethodPut, http.MethodPatch, http.MethodDelete:
		return true
	default:
		return false
	}
}

func extractBearerFromRequest(r *http.Request) string {
	authHeader := strings.TrimSpace(r.Header.Get("Authorization"))
	if authHeader == "" {
		return ""
	}
	parts := strings.SplitN(authHeader, " ", 2)
	if len(parts) == 2 && strings.EqualFold(parts[0], "Bearer") {
		return strings.TrimSpace(parts[1])
	}
	return ""
}

func (s *DaemonServer) isAuthorizedMutation(r *http.Request) bool {
	s.mu.RLock()
	nonce := s.nonce
	uiToken := s.uiSessionToken
	agConnected := s.antigravity.Connected
	agConvID := s.antigravity.ConversationID
	s.mu.RUnlock()

	// If daemon was initialized without a lockfile nonce (legacy embedded unit tests), allow local test calls.
	if nonce == "" {
		return true
	}

	if reqNonce := strings.TrimSpace(r.Header.Get("X-Otto-Nonce")); reqNonce != "" {
		if subtle.ConstantTimeCompare([]byte(reqNonce), []byte(nonce)) == 1 {
			return true
		}
	}

	if bearer := extractBearerFromRequest(r); bearer != "" {
		s.mu.RLock()
		sess, ok := s.sessions[bearer]
		s.mu.RUnlock()
		if ok && time.Now().Before(sess.ExpiresAt) {
			return true
		}
		if agConnected && agConvID != "" && subtle.ConstantTimeCompare([]byte(bearer), []byte(agConvID)) == 1 {
			return true
		}
		if strings.Count(bearer, ".") == 2 && s.verifyClerkJWT(r.Context(), bearer) != nil {
			return true
		}
	}

	// Browser UI served directly by the daemon itself carries an HttpOnly SameSite=Strict cookie.
	if cookie, err := r.Cookie("otto_ui_session"); err == nil && uiToken != "" {
		if subtle.ConstantTimeCompare([]byte(cookie.Value), []byte(uiToken)) == 1 {
			secFetch := strings.ToLower(strings.TrimSpace(r.Header.Get("Sec-Fetch-Site")))
			if secFetch == "" || secFetch == "same-origin" {
				return true
			}
		}
	}

	return false
}

func (s *DaemonServer) wrapHandler(sensitive, requireAuth bool, fn http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		if sensitive && r.Method != http.MethodOptions {
			s.mu.RLock()
			rl := s.rateLimiter
			s.mu.RUnlock()
			if rl != nil {
				if allowed, retryAfter := rl.Allow(extractClientIP(r)); !allowed {
					retrySecs := int(math.Ceil(retryAfter.Seconds()))
					if retrySecs < 1 {
						retrySecs = 1
					}
					w.Header().Set("Retry-After", strconv.Itoa(retrySecs))
					writeJSONError(w, http.StatusTooManyRequests, "Rate limit exceeded; please retry shortly")
					return
				}
			}
		}
		if requireAuth && isMutatingMethod(r.Method) && !s.isAuthorizedMutation(r) {
			writeJSONError(w, http.StatusUnauthorized, "Unauthorized: valid X-Otto-Nonce or authenticated session required")
			return
		}
		fn(w, r)
	}
}

func writeJSONResponse(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeJSONError(w http.ResponseWriter, status int, message string) {
	writeJSONResponse(w, status, map[string]any{
		"ok":     false,
		"error":  message,
		"status": status,
	})
}

func (s *DaemonServer) resolveTargetDir() string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.resolveTargetDirLocked()
}

func (s *DaemonServer) resolveTargetDirLocked() string {
	return strings.TrimSpace(s.antigravity.WorktreePath)
}

func (s *DaemonServer) issueLocalSessionLocked(email, name, provider, avatar, externalJWT string) localSession {
	tok, err := generateRandomToken(32)
	if err != nil {
		tok = fmt.Sprintf("%d", time.Now().UnixNano())
	}
	jwtTok := strings.TrimSpace(externalJWT)
	if jwtTok == "" {
		jwtTok, err = generateRandomToken(32)
		if err != nil {
			jwtTok = tok
		}
	}
	now := time.Now().UTC()
	sess := localSession{
		Token:     tok,
		JWT:       jwtTok,
		UserID:    email,
		Email:     email,
		Name:      name,
		Provider:  provider,
		AvatarURL: avatar,
		CreatedAt: now,
		ExpiresAt: now.Add(7 * 24 * time.Hour),
	}
	if s.sessions == nil {
		s.sessions = make(map[string]localSession)
	}
	s.sessions[tok] = sess
	s.activeSession = tok
	return sess
}

func (s *DaemonServer) clearSessionsLocked() {
	s.sessions = make(map[string]localSession)
	s.activeSession = ""
	s.linkedAgents = nil
}

func (s *DaemonServer) applyConnectedUserLocked(email, name, provider, avatar string) {
	s.antigravity.Connected = true
	s.antigravity.User = GoogleUserProfile{
		Email:        email,
		Name:         name,
		AuthProvider: provider,
		AvatarURL:    avatar,
	}
	s.antigravity.ConnectedAt = time.Now().UTC().Format(time.RFC3339)
	s.linkedAgents = discoverConnectedAgentBindings(email, provider)

	matchedByID := make(map[string]AgentAccountBinding, len(s.linkedAgents))
	for _, b := range s.linkedAgents {
		matchedByID[b.AgentID] = b
		if b.AgentID == "claude" && b.EmailMatched && b.Connected {
			s.antigravity.ActiveAgent = "claude"
		}
	}

	foundAntigravity := false
	for i := range s.state.IdeProfiles {
		id := s.state.IdeProfiles[i].ID
		if b, ok := matchedByID[id]; ok && (b.EmailMatched || (id == "antigravity" && strings.EqualFold(provider, "google"))) {
			s.state.IdeProfiles[i].Connected = true
			s.state.IdeProfiles[i].Status = "watching_realtime"
			if b.Model != "" {
				s.state.IdeProfiles[i].Model = b.Model
			}
		}
		if id == "antigravity" {
			s.state.IdeProfiles[i].Connected = true
			s.state.IdeProfiles[i].Status = "watching_realtime"
			if s.antigravity.Model != "" {
				s.state.IdeProfiles[i].Model = s.antigravity.Model
			}
			foundAntigravity = true
		}
	}
	if !foundAntigravity {
		s.state.IdeProfiles = append(s.state.IdeProfiles, IdeAgentProfile{
			ID:        "antigravity",
			Name:      "Google Antigravity",
			Status:    "watching_realtime",
			Connected: true,
			Model:     s.antigravity.Model,
		})
	}
}

// --- Clerk & RFC 8252 PKCE OAuth helpers ---

func resolveClerkFrontendHost() string {
	if fapi := strings.TrimSpace(os.Getenv("CLERK_FRONTEND_API")); fapi != "" {
		host := strings.TrimPrefix(strings.TrimPrefix(fapi, "https://"), "http://")
		host = strings.TrimRight(host, "/")
		if host != "" {
			return host
		}
	}
	if pk := strings.TrimSpace(os.Getenv("CLERK_PUBLISHABLE_KEY")); pk != "" {
		encoded := ""
		switch {
		case strings.HasPrefix(pk, "pk_test_"):
			encoded = strings.TrimPrefix(pk, "pk_test_")
		case strings.HasPrefix(pk, "pk_live_"):
			encoded = strings.TrimPrefix(pk, "pk_live_")
		}
		if encoded != "" {
			decoded, err := base64.RawStdEncoding.DecodeString(encoded)
			if err != nil {
				decoded, err = base64.StdEncoding.DecodeString(encoded)
			}
			if err == nil {
				host := strings.TrimRight(strings.TrimSpace(string(decoded)), "$/")
				if host != "" && strings.Contains(host, ".") && !strings.ContainsAny(host, " \t\r\n") {
					return host
				}
			}
		}
	}
	return ""
}

func resolveClerkAuthorizeURL() string {
	if explicit := strings.TrimSpace(os.Getenv("CLERK_OAUTH_AUTHORIZE_URL")); explicit != "" {
		return explicit
	}
	if host := resolveClerkFrontendHost(); host != "" {
		return "https://" + host + "/oauth/authorize"
	}
	return ""
}

func resolveClerkAPIBaseURL() string {
	if base := strings.TrimSpace(os.Getenv("CLERK_API_URL")); base != "" {
		return strings.TrimRight(base, "/")
	}
	return "https://api.clerk.com"
}

func resolveClerkTokenURL() string {
	if tokURL := strings.TrimSpace(os.Getenv("CLERK_OAUTH_TOKEN_URL")); tokURL != "" {
		return tokURL
	}
	if host := resolveClerkFrontendHost(); host != "" {
		return "https://" + host + "/oauth/token"
	}
	return resolveClerkAPIBaseURL() + "/v1/oauth/token"
}

func resolveClerkUserInfoURL() string {
	if uiURL := strings.TrimSpace(os.Getenv("CLERK_OAUTH_USERINFO_URL")); uiURL != "" {
		return uiURL
	}
	if host := resolveClerkFrontendHost(); host != "" {
		return "https://" + host + "/oauth/userinfo"
	}
	return ""
}

func generatePKCEVerifier() (string, error) {
	buf := make([]byte, 32)
	if _, err := io.ReadFull(rand.Reader, buf); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(buf), nil
}

func computePKCEChallenge(verifier string) string {
	sum := sha256.Sum256([]byte(verifier))
	return base64.RawURLEncoding.EncodeToString(sum[:])
}

func (s *DaemonServer) consumeOAuthState(state string) (oauthChallenge, bool) {
	if state == "" {
		return oauthChallenge{}, false
	}
	s.mu.Lock()
	defer s.mu.Unlock()

	now := time.Now()
	for k, v := range s.oauthPending {
		if now.After(v.ExpiresAt) {
			delete(s.oauthPending, k)
		}
	}
	ch, ok := s.oauthPending[state]
	if !ok {
		return oauthChallenge{}, false
	}
	delete(s.oauthPending, state)
	if now.After(ch.ExpiresAt) {
		return oauthChallenge{}, false
	}
	return ch, true
}

func (s *DaemonServer) verifyClerkJWT(ctx context.Context, rawToken string) *auth.UserClaims {
	secretKey := strings.TrimSpace(os.Getenv("CLERK_SECRET_KEY"))
	if secretKey == "" {
		return nil
	}
	jwksURL := strings.TrimSpace(os.Getenv("CLERK_JWKS_URL"))
	if jwksURL == "" {
		jwksURL = resolveClerkAPIBaseURL() + "/v1/jwks"
	}
	s.mu.Lock()
	if s.clerkMiddleware == nil {
		s.clerkMiddleware = auth.NewClerkMiddleware(auth.ClerkConfig{
			SecretKey: secretKey,
			JWKSURL:   jwksURL,
		})
	}
	mw := s.clerkMiddleware
	s.mu.Unlock()

	// Verify via ClerkMiddleware wrapper using a synthetic Authorization header.
	var verified *auth.UserClaims
	probe := mw.Middleware(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		if claims, ok := auth.UserFromContext(r.Context()); ok {
			verified = claims
		}
	}))
	req, _ := http.NewRequestWithContext(ctx, http.MethodGet, "/api/state", nil)
	req.Header.Set("Authorization", "Bearer "+rawToken)
	rec := newDiscardRecorder()
	probe.ServeHTTP(rec, req)
	return verified
}

type discardRecorder struct {
	header http.Header
	status int
}

func newDiscardRecorder() *discardRecorder {
	return &discardRecorder{header: make(http.Header)}
}
func (d *discardRecorder) Header() http.Header         { return d.header }
func (d *discardRecorder) Write(p []byte) (int, error) { return len(p), nil }
func (d *discardRecorder) WriteHeader(code int)        { d.status = code }

type clerkUserResponse struct {
	ID             string `json:"id"`
	FirstName      string `json:"first_name"`
	LastName       string `json:"last_name"`
	ImageURL       string `json:"image_url"`
	Email          string `json:"email"`
	Name           string `json:"name"`
	EmailAddresses []struct {
		EmailAddress string `json:"email_address"`
	} `json:"email_addresses"`
}

func extractClerkUserProfile(u clerkUserResponse) (email, name, avatar string) {
	email = strings.TrimSpace(u.Email)
	if email == "" && len(u.EmailAddresses) > 0 {
		email = strings.TrimSpace(u.EmailAddresses[0].EmailAddress)
	}
	name = strings.TrimSpace(u.Name)
	if name == "" {
		name = strings.TrimSpace(u.FirstName + " " + u.LastName)
	}
	if name == "" && email != "" {
		name = strings.Split(email, "@")[0]
	}
	avatar = strings.TrimSpace(u.ImageURL)
	return
}

func (s *DaemonServer) fetchClerkUserByID(ctx context.Context, secretKey, userID string) (email, name, avatar string, err error) {
	endpoint := fmt.Sprintf("%s/v1/users/%s", resolveClerkAPIBaseURL(), url.PathEscape(userID))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return "", "", "", err
	}
	req.Header.Set("Authorization", "Bearer "+secretKey)
	resp, err := s.httpClient.Do(req)
	if err != nil {
		return "", "", "", err
	}
	defer resp.Body.Close()

	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode != http.StatusOK {
		return "", "", "", fmt.Errorf("Clerk user lookup returned %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}
	var u clerkUserResponse
	if err := json.Unmarshal(body, &u); err != nil {
		return "", "", "", fmt.Errorf("decode Clerk user: %w", err)
	}
	email, name, avatar = extractClerkUserProfile(u)
	if email == "" {
		return "", "", "", errors.New("Clerk user record missing email address")
	}
	return email, name, avatar, nil
}

func (s *DaemonServer) exchangeOAuthCode(
	ctx context.Context,
	secretKey, code string,
	ch oauthChallenge,
) (email, name, avatar, idToken string, err error) {
	form := url.Values{}
	form.Set("grant_type", "authorization_code")
	form.Set("code", code)
	form.Set("code_verifier", ch.CodeVerifier)
	if ch.RedirectURI != "" {
		form.Set("redirect_uri", ch.RedirectURI)
	}
	if clientID := strings.TrimSpace(os.Getenv("CLERK_OAUTH_CLIENT_ID")); clientID != "" {
		form.Set("client_id", clientID)
	}
	if clientSecret := strings.TrimSpace(os.Getenv("CLERK_OAUTH_CLIENT_SECRET")); clientSecret != "" {
		form.Set("client_secret", clientSecret)
	}

	tokenURL := resolveClerkTokenURL()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, tokenURL, strings.NewReader(form.Encode()))
	if err != nil {
		return "", "", "", "", err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	if strings.Contains(tokenURL, "api.clerk.com") || strings.Contains(tokenURL, "/v1/oauth/token") {
		req.Header.Set("Authorization", "Bearer "+secretKey)
	}

	resp, err := s.httpClient.Do(req)
	if err != nil {
		return "", "", "", "", fmt.Errorf("OAuth token exchange failed: %w", err)
	}
	defer resp.Body.Close()

	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", "", "", "", fmt.Errorf("OAuth token exchange status %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}

	var tokResp struct {
		AccessToken string `json:"access_token"`
		IDToken     string `json:"id_token"`
		UserID      string `json:"user_id"`
		Sub         string `json:"sub"`
		Email       string `json:"email"`
		Name        string `json:"name"`
		AvatarURL   string `json:"avatar_url"`
	}
	if err := json.Unmarshal(body, &tokResp); err != nil {
		return "", "", "", "", fmt.Errorf("decode OAuth token response: %w", err)
	}

	email = strings.TrimSpace(tokResp.Email)
	name = strings.TrimSpace(tokResp.Name)
	avatar = strings.TrimSpace(tokResp.AvatarURL)
	idToken = strings.TrimSpace(tokResp.IDToken)

	if email == "" && tokResp.AccessToken != "" {
		if uiURL := resolveClerkUserInfoURL(); uiURL != "" {
			uiReq, uiErr := http.NewRequestWithContext(ctx, http.MethodGet, uiURL, nil)
			if uiErr == nil {
				uiReq.Header.Set("Authorization", "Bearer "+tokResp.AccessToken)
				if uiResp, doErr := s.httpClient.Do(uiReq); doErr == nil {
					defer uiResp.Body.Close()
					if uiResp.StatusCode == http.StatusOK {
						var ui struct {
							Sub     string `json:"sub"`
							Email   string `json:"email"`
							Name    string `json:"name"`
							Picture string `json:"picture"`
						}
						if json.NewDecoder(uiResp.Body).Decode(&ui) == nil {
							email = strings.TrimSpace(ui.Email)
							if name == "" {
								name = strings.TrimSpace(ui.Name)
							}
							if avatar == "" {
								avatar = strings.TrimSpace(ui.Picture)
							}
							if tokResp.UserID == "" {
								tokResp.UserID = ui.Sub
							}
						}
					}
				}
			}
		}
	}

	uid := strings.TrimSpace(tokResp.UserID)
	if uid == "" {
		uid = strings.TrimSpace(tokResp.Sub)
	}
	if email == "" && idToken != "" {
		if claims := s.verifyClerkJWT(ctx, idToken); claims != nil {
			email = strings.TrimSpace(claims.Email)
			if uid == "" {
				uid = strings.TrimSpace(claims.UserID)
			}
		}
	}
	if email == "" && uid != "" {
		e, n, a, uErr := s.fetchClerkUserByID(ctx, secretKey, uid)
		if uErr != nil {
			return "", "", "", "", uErr
		}
		email, name, avatar = e, n, a
	}

	if email == "" {
		return "", "", "", "", errors.New("OAuth provider did not return a verified user email")
	}
	if name == "" {
		name = strings.Split(email, "@")[0]
	}
	return email, name, avatar, idToken, nil
}

func (s *DaemonServer) verifyClerkCredential(ctx context.Context, secretKey, ticket, sessionID, token string) (email, name, avatar, verifiedJWT string, err error) {
	apiBase := resolveClerkAPIBaseURL()

	// 1. Direct Clerk JWT verification via JWKS.
	if token != "" && strings.Count(token, ".") == 2 {
		claims := s.verifyClerkJWT(ctx, token)
		if claims == nil {
			return "", "", "", "", errors.New("invalid or expired Clerk JWT")
		}
		verifiedJWT = token
		email = strings.TrimSpace(claims.Email)
		name = strings.TrimSpace(claims.Username)
		if email == "" && claims.UserID != "" {
			e, n, a, uErr := s.fetchClerkUserByID(ctx, secretKey, claims.UserID)
			if uErr != nil {
				return "", "", "", "", uErr
			}
			email, name, avatar = e, n, a
		}
		if email == "" {
			return "", "", "", "", errors.New("verified JWT missing user email")
		}
		return email, name, avatar, verifiedJWT, nil
	}

	// 2. Clerk Session ID verification against /v1/sessions/{id}.
	sessID := strings.TrimSpace(sessionID)
	if sessID == "" && strings.HasPrefix(ticket, "sess_") {
		sessID = ticket
	}
	if sessID != "" {
		endpoint := fmt.Sprintf("%s/v1/sessions/%s", apiBase, url.PathEscape(sessID))
		req, reqErr := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
		if reqErr != nil {
			return "", "", "", "", reqErr
		}
		req.Header.Set("Authorization", "Bearer "+secretKey)
		resp, doErr := s.httpClient.Do(req)
		if doErr != nil {
			return "", "", "", "", doErr
		}
		defer resp.Body.Close()
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
		if resp.StatusCode != http.StatusOK {
			return "", "", "", "", fmt.Errorf("Clerk session verify returned %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
		}
		var sessObj struct {
			ID     string `json:"id"`
			Status string `json:"status"`
			UserID string `json:"user_id"`
		}
		if uErr := json.Unmarshal(body, &sessObj); uErr != nil {
			return "", "", "", "", uErr
		}
		if sessObj.Status != "" && sessObj.Status != "active" {
			return "", "", "", "", fmt.Errorf("Clerk session status is %q", sessObj.Status)
		}
		if sessObj.UserID == "" {
			return "", "", "", "", errors.New("Clerk session missing user_id")
		}
		e, n, a, uErr := s.fetchClerkUserByID(ctx, secretKey, sessObj.UserID)
		return e, n, a, "", uErr
	}

	// 3. Sign-in / verification ticket exchange via /v1/tokens/verify.
	payloadBytes, _ := json.Marshal(map[string]string{"token": ticket})
	req, reqErr := http.NewRequestWithContext(ctx, http.MethodPost, apiBase+"/v1/tokens/verify", bytes.NewReader(payloadBytes))
	if reqErr != nil {
		return "", "", "", "", reqErr
	}
	req.Header.Set("Authorization", "Bearer "+secretKey)
	req.Header.Set("Content-Type", "application/json")
	resp, doErr := s.httpClient.Do(req)
	if doErr != nil {
		return "", "", "", "", doErr
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", "", "", "", fmt.Errorf("Clerk ticket verification failed (%d): %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}

	var verObj struct {
		UserID    string `json:"user_id"`
		Email     string `json:"email"`
		Name      string `json:"name"`
		AvatarURL string `json:"avatar_url"`
	}
	if err := json.Unmarshal(body, &verObj); err != nil {
		return "", "", "", "", err
	}
	if verObj.Email == "" && verObj.UserID != "" {
		e, n, a, uErr := s.fetchClerkUserByID(ctx, secretKey, verObj.UserID)
		return e, n, a, "", uErr
	}
	if verObj.Email == "" {
		return "", "", "", "", errors.New("Clerk verification response missing email")
	}
	name = strings.TrimSpace(verObj.Name)
	if name == "" {
		name = strings.Split(verObj.Email, "@")[0]
	}
	return verObj.Email, name, verObj.AvatarURL, "", nil
}

// --- Real Git Diff & Analysis Helpers ---

func gitHeadExists(ctx context.Context, targetDir string) bool {
	cmd := hiddenCmdContext(ctx, "git", "-C", targetDir, "rev-parse", "--verify", "HEAD")
	return cmd.Run() == nil
}

func buildUntrackedFileDiff(targetDir, relPath string) string {
	slashPath := filepath.ToSlash(relPath)
	absPath := filepath.Join(targetDir, filepath.FromSlash(slashPath))
	info, err := os.Lstat(absPath)
	if err != nil || info.IsDir() || strings.ContainsAny(slashPath, "\r\n") {
		return ""
	}
	header := fmt.Sprintf("diff --git a/%s b/%s\nnew file mode 100644\n--- /dev/null\n+++ b/%s\n", slashPath, slashPath, slashPath)
	// Preserve file visibility without following links or reading large blobs.
	if !info.Mode().IsRegular() || info.Size() > maxUntrackedBytes {
		return header
	}
	data, err := os.ReadFile(absPath)
	if err != nil {
		return header
	}
	if bytes.IndexByte(data, 0) != -1 || !utf8.Valid(data) {
		return header + fmt.Sprintf("Binary files /dev/null and b/%s differ\n", slashPath)
	}
	if len(data) == 0 {
		return header
	}

	normalized := strings.ReplaceAll(string(data), "\r\n", "\n")
	hasTrailingNewline := strings.HasSuffix(normalized, "\n")
	trimmed := strings.TrimSuffix(normalized, "\n")
	lines := strings.Split(trimmed, "\n")

	var sb strings.Builder
	sb.WriteString(header)
	sb.WriteString(fmt.Sprintf("@@ -0,0 +1,%d @@\n", len(lines)))
	for _, l := range lines {
		sb.WriteByte('+')
		sb.WriteString(l)
		sb.WriteByte('\n')
	}
	if !hasTrailingNewline {
		sb.WriteString("\\ No newline at end of file\n")
	}
	return sb.String()
}

func extractRawHunkPatches(diffText string) map[string][]string {
	result := make(map[string][]string)
	if strings.TrimSpace(diffText) == "" {
		return result
	}
	lines := strings.SplitAfter(diffText, "\n")
	var currentPath string
	var fileHeader strings.Builder
	var currentHunk strings.Builder
	inHunk := false

	flushHunk := func() {
		if inHunk {
			if currentPath != "" {
				result[currentPath] = append(result[currentPath], fileHeader.String()+currentHunk.String())
			}
			currentHunk.Reset()
			inHunk = false
		}
	}

	for _, line := range lines {
		trimmed := strings.TrimRight(line, "\r\n")
		if strings.HasPrefix(trimmed, "diff --git ") {
			flushHunk()
			fileHeader.Reset()
			_, path := git.DiffHeaderPaths(trimmed)
			currentPath = filepath.ToSlash(path)
			fileHeader.WriteString(line)
			continue
		}
		if strings.HasPrefix(trimmed, "@@ ") {
			flushHunk()
			inHunk = true
			currentHunk.WriteString(line)
			continue
		}
		if inHunk {
			currentHunk.WriteString(line)
		} else {
			fileHeader.WriteString(line)
			if path := git.DiffDestination(trimmed); path != "" {
				currentPath = filepath.ToSlash(path)
			}
		}
	}
	flushHunk()
	return result
}

func buildPatchForHunk(fd *git.FileDiff, h git.Hunk) string {
	oldPath := filepath.ToSlash(fd.OldPath)
	newPath := filepath.ToSlash(fd.NewPath)
	if newPath == "" {
		newPath = oldPath
	}
	if oldPath == "" {
		oldPath = newPath
	}

	var sb strings.Builder
	sb.WriteString(fmt.Sprintf("diff --git a/%s b/%s\n", oldPath, newPath))
	switch fd.Status {
	case git.FileStatusAdded:
		sb.WriteString("new file mode 100644\n--- /dev/null\n")
		sb.WriteString(fmt.Sprintf("+++ b/%s\n", newPath))
	case git.FileStatusDeleted:
		sb.WriteString("deleted file mode 100644\n")
		sb.WriteString(fmt.Sprintf("--- a/%s\n+++ /dev/null\n", oldPath))
	default:
		sb.WriteString(fmt.Sprintf("--- a/%s\n+++ b/%s\n", oldPath, newPath))
	}
	sb.WriteString(h.Header)
	sb.WriteByte('\n')
	for _, l := range h.Lines {
		sb.WriteString(string(l.Type))
		sb.WriteString(l.Content)
		sb.WriteByte('\n')
	}
	return sb.String()
}

func collectWorkingTreeDiff(ctx context.Context, targetDir string, staged bool, baseRef string) (string, error) {
	gitExec := git.NewExecutor(targetDir)
	if !gitExec.IsGitRepo(ctx) {
		return "", errors.New("target directory is not a git repository")
	}

	var combined strings.Builder
	if staged {
		out, err := hiddenCmdContext(ctx, "git", "-C", targetDir, "diff", "--no-color", "--unified=3", "--cached").Output()
		if err != nil {
			return "", fmt.Errorf("git diff --cached failed: %w", err)
		}
		combined.Write(out)
		return combined.String(), nil
	}

	var diffArgs []string
	if baseRef != "" {
		diffArgs = []string{"-C", targetDir, "diff", "--no-color", "--unified=3", baseRef}
	} else if gitHeadExists(ctx, targetDir) {
		diffArgs = []string{"-C", targetDir, "diff", "--no-color", "--unified=3", "HEAD"}
	} else {
		// Repository has no commits yet; combine staged + unstaged tracked diffs.
		cachedOut, _ := hiddenCmdContext(ctx, "git", "-C", targetDir, "diff", "--no-color", "--unified=3", "--cached").Output()
		if len(cachedOut) > 0 {
			combined.Write(cachedOut)
			if !strings.HasSuffix(string(cachedOut), "\n") {
				combined.WriteByte('\n')
			}
		}
		diffArgs = []string{"-C", targetDir, "diff", "--no-color", "--unified=3"}
	}

	trackedOut, err := hiddenCmdContext(ctx, "git", diffArgs...).Output()
	if err != nil {
		return "", fmt.Errorf("git diff failed: %w", err)
	}
	combined.Write(trackedOut)

	untrackedOut, uErr := hiddenCmdContext(ctx, "git", "-C", targetDir, "ls-files", "--others", "--exclude-standard", "-z").Output()
	if uErr == nil && len(untrackedOut) > 0 {
		for _, entry := range strings.Split(string(untrackedOut), "\x00") {
			if strings.TrimSpace(entry) == "" {
				continue
			}
			if patch := buildUntrackedFileDiff(targetDir, entry); patch != "" {
				if combined.Len() > 0 && !strings.HasSuffix(combined.String(), "\n") {
					combined.WriteByte('\n')
				}
				combined.WriteString(patch)
			}
		}
	}

	return combined.String(), nil
}

func convertDiffReportToHunks(diffText string, report *git.DiffReport) []DiffHunk {
	if report == nil || len(report.Files) == 0 {
		return []DiffHunk{}
	}
	rawPatches := extractRawHunkPatches(diffText)
	hunks := make([]DiffHunk, 0)

	for _, fd := range report.Files {
		fp := filepath.ToSlash(fd.NewPath)
		if fp == "" {
			fp = filepath.ToSlash(fd.OldPath)
		}
		filePatches := rawPatches[fp]

		if len(fd.Hunks) == 0 {
			snippet := ""
			if len(filePatches) > 0 {
				snippet = filePatches[0]
			}
			hunks = append(hunks, DiffHunk{
				ID:                 stableDiffHunkID(fp, snippet),
				FilePath:           fp,
				ModuleScope:        fd.Scope,
				Intent:             CommitType(fd.Intent),
				Summary:            fmt.Sprintf("%s %s", fd.Intent, filepath.Base(fp)),
				Additions:          fd.Additions,
				Deletions:          fd.Deletions,
				DiffSnippet:        snippet,
				IsBrainstormOrPlan: fd.Intent == git.IntentDocs && isDocPlanPath(fp),
				HasCoupledTest:     fd.Intent == git.IntentTest || isTestFilePath(fp),
			})
			continue
		}

		for idx, h := range fd.Hunks {
			snippet := ""
			if idx < len(filePatches) {
				snippet = filePatches[idx]
			} else {
				snippet = buildPatchForHunk(fd, h)
			}
			summary := strings.TrimSpace(h.SectionInfo)
			if summary == "" {
				summary = fmt.Sprintf("update %s", filepath.Base(fp))
			}
			hunks = append(hunks, DiffHunk{
				ID:                 stableDiffHunkID(fp, snippet),
				FilePath:           fp,
				ModuleScope:        fd.Scope,
				Intent:             CommitType(fd.Intent),
				Summary:            summary,
				Additions:          h.Additions,
				Deletions:          h.Deletions,
				DiffSnippet:        snippet,
				IsBrainstormOrPlan: fd.Intent == git.IntentDocs && isDocPlanPath(fp),
				HasCoupledTest:     fd.Intent == git.IntentTest || isTestFilePath(fp),
			})
		}
	}

	return hunks
}

// stableDiffHunkID binds a selection to its path and exact diff contents so a
// stale UI selection cannot silently select a newer hunk at the same ordinal.
func stableDiffHunkID(filePath, snippet string) string {
	sum := sha256.Sum256([]byte(filePath + "\x00" + snippet))
	return fmt.Sprintf("hunk-%x", sum[:8])
}

func (s *DaemonServer) analyzeWorkspace(ctx context.Context, targetDir string, staged bool, baseRef string, fallbackHunks []DiffHunk) (
	diffText string,
	report *git.DiffReport,
	hunks []DiffHunk,
	slices []AtomicCommitUnit,
	metrics map[string]any,
	err error,
) {
	s.mu.RLock()
	policy := normalizePolicy(s.state.Policy)
	s.mu.RUnlock()

	diffText, err = collectWorkingTreeDiff(ctx, targetDir, staged, baseRef)
	if err != nil {
		return "", nil, nil, nil, nil, err
	}

	report = git.ParseDiff(diffText)
	hunks = convertDiffReportToHunks(diffText, report)

	if len(hunks) == 0 && len(fallbackHunks) > 0 {
		hunks = fallbackHunks
		report, _ = buildDiffReportFromHunks(hunks)
	}
	annotateDiffContentHashes(targetDir, report)

	slices, metrics = runAntigravityAstSlicer(hunks, policy)
	return diffText, report, hunks, slices, metrics, nil
}

// annotateDiffContentHashes binds binary and hunkless changes to their current
// working-tree bytes so live snapshots notice edits that Git cannot render as text.
func annotateDiffContentHashes(repo string, report *git.DiffReport) {
	if report == nil {
		return
	}
	root, err := filepath.Abs(repo)
	if err != nil {
		return
	}
	for _, file := range report.Files {
		if file == nil || (!file.IsBinary && len(file.Hunks) != 0) || file.Status == git.FileStatusDeleted {
			continue
		}
		name := file.NewPath
		if name == "" {
			name = file.OldPath
		}
		if name == "" || filepath.IsAbs(name) {
			continue
		}
		full := filepath.Join(root, filepath.FromSlash(name))
		rel, err := filepath.Rel(root, full)
		if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
			continue
		}
		f, err := os.Open(full)
		if err != nil {
			continue
		}
		h := sha256.New()
		_, copyErr := io.Copy(h, f)
		closeErr := f.Close()
		if copyErr == nil && closeErr == nil {
			file.ContentHash = fmt.Sprintf("%x", h.Sum(nil))
		}
		if output, hashErr := hiddenCmd("git", "-C", root, "hash-object", "--path="+filepath.ToSlash(name), full).Output(); hashErr == nil {
			file.GitObjectHash = strings.TrimSpace(string(output))
		}
	}
}

// Only reuse an explicitly edited stack for the same complete working tree.
// A detached HEAD or a partial analysis cannot identify a reusable plan.
func workingPlanKey(ctx context.Context, repo, diff string, policy GuardrailPolicy) string {
	branch := workspaceBranch(repo)
	if branch == "" {
		return ""
	}
	tip := branchTipSHA(ctx, repo, branch)
	if tip == "" {
		return ""
	}
	h := sha256.New()
	_ = json.NewEncoder(h).Encode([]any{filepath.Clean(repo), branch, tip, policy})
	_, _ = io.WriteString(h, diff)
	return fmt.Sprintf("%x", h.Sum(nil))
}

func editedPlanKey(key string, stack []AtomicCommitUnit) string {
	if key == "" || len(stack) == 0 {
		return ""
	}
	h := sha256.New()
	_ = json.NewEncoder(h).Encode([]any{key, stack})
	return fmt.Sprintf("%x", h.Sum(nil))
}

// SetupRouter registers all HTTP handlers on a new ServeMux.
func (s *DaemonServer) SetupRouter() *http.ServeMux {
	mux := http.NewServeMux()

	// Health checks
	healthHandler := s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		writeJSONResponse(w, http.StatusOK, map[string]any{
			"ok":         true,
			"status":     "healthy",
			"service":    "otto-daemon",
			"appVersion": appVersion,
			"timestamp":  time.Now().UTC().Format(time.RFC3339),
		})
	})
	mux.HandleFunc("/api/health", healthHandler)
	mux.HandleFunc("/healthz", healthHandler)

	// GET /api/state & POST /api/state
	mux.HandleFunc("/api/state", s.wrapHandler(false, true, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")

		if r.Method == http.MethodGet {
			s.mu.RLock()
			safeState := s.maskedStateLocked()
			s.mu.RUnlock()
			_ = json.NewEncoder(w).Encode(safeState)
			return
		}

		if r.Method == http.MethodPost {
			var patch map[string]any
			if err := json.NewDecoder(r.Body).Decode(&patch); err != nil {
				writeJSONError(w, http.StatusBadRequest, err.Error())
				return
			}
			s.mu.Lock()
			if d, ok := patch["daemonActive"].(bool); ok {
				s.state.DaemonActive = d
			}
			if rawPolicy, ok := patch["policy"]; ok {
				if b, err := json.Marshal(rawPolicy); err == nil {
					var p GuardrailPolicy
					if json.Unmarshal(b, &p) == nil && p.MaxLocPerCommit > 0 {
						s.state.Policy = normalizePolicy(p)
					}
				}
			}
			s.saveStateLocked()
			safeState := s.maskedStateLocked()
			s.mu.Unlock()

			s.broadcastEvent("state_updated", safeState)
			_ = json.NewEncoder(w).Encode(safeState)
			return
		}
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
	}))

	// POST /api/antigravity/connect (local-first session & Antigravity bridge login)
	mux.HandleFunc("/api/antigravity/connect", s.wrapHandler(true, false, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		w.Header().Set("Content-Type", "application/json")

		var reqBody struct {
			Email        string `json:"email"`
			Name         string `json:"name"`
			AuthProvider string `json:"authProvider"`
			AvatarURL    string `json:"avatarUrl"`
		}
		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&reqBody)
		}

		if strings.TrimSpace(reqBody.Email) == "" {
			writeJSONError(w, http.StatusBadRequest, "Email is required to connect account")
			return
		}
		if strings.TrimSpace(reqBody.Name) == "" {
			reqBody.Name = strings.Split(reqBody.Email, "@")[0]
		}
		if strings.TrimSpace(reqBody.AuthProvider) == "" {
			reqBody.AuthProvider = "google"
		}

		agent, convID, projID, version := detectAntigravityEnv()
		model := detectModelFromSettings()
		worktree := s.resolveTargetDir()

		s.mu.Lock()
		s.antigravity = AntigravitySession{
			Connected:      true,
			ActiveAgent:    agent,
			ConversationID: convID,
			ProjectID:      projID,
			Model:          model,
			WorktreePath:   worktree,
			Version:        version,
			User: GoogleUserProfile{
				Email:        reqBody.Email,
				Name:         reqBody.Name,
				AuthProvider: reqBody.AuthProvider,
				AvatarURL:    reqBody.AvatarURL,
			},
			ConnectedAt: time.Now().UTC().Format(time.RFC3339),
		}
		s.applyConnectedUserLocked(reqBody.Email, reqBody.Name, reqBody.AuthProvider, reqBody.AvatarURL)
		sess := s.issueLocalSessionLocked(reqBody.Email, reqBody.Name, reqBody.AuthProvider, reqBody.AvatarURL, "")
		s.saveStateLocked()
		currentState := s.maskedStateLocked()
		agSession := s.antigravity
		s.mu.Unlock()

		s.broadcastEvent("antigravity_connected", agSession)

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":           true,
			"connected":    true,
			"sessionToken": sess.Token,
			"antigravity":  agSession,
			"ideProfiles":  currentState.IdeProfiles,
		})
	}))

	// POST /api/antigravity/signout, /api/antigravity/disconnect & /auth/signout
	signoutHandler := s.wrapHandler(true, false, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		w.Header().Set("Content-Type", "application/json")

		s.mu.Lock()
		s.antigravity.Connected = false
		s.antigravity.User = GoogleUserProfile{}
		s.antigravity.ConnectedAt = ""
		s.clearSessionsLocked()
		for i := range s.state.IdeProfiles {
			if s.state.IdeProfiles[i].ID == "antigravity" {
				s.state.IdeProfiles[i].Connected = false
				s.state.IdeProfiles[i].Status = "idle"
			}
		}
		s.saveStateLocked()
		s.mu.Unlock()

		s.broadcastEvent("antigravity_disconnected", map[string]any{"ok": true})
		_ = json.NewEncoder(w).Encode(map[string]any{"ok": true})
	})
	mux.HandleFunc("/api/antigravity/signout", signoutHandler)
	mux.HandleFunc("/api/antigravity/disconnect", signoutHandler)
	mux.HandleFunc("/auth/signout", signoutHandler)

	// GET /auth/login, /auth/login/google & /auth/google (RFC 8252 Loopback PKCE OAuth initiation)
	authLoginHandler := s.wrapHandler(true, false, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		wantsJSON := strings.Contains(r.Header.Get("Accept"), "application/json") || r.URL.Query().Get("format") == "json"

		authBase := resolveClerkAuthorizeURL()
		if authBase == "" {
			msg := "Clerk OAuth is not configured (set CLERK_OAUTH_AUTHORIZE_URL or CLERK_PUBLISHABLE_KEY). Local-first mode remains available via /api/antigravity/connect."
			if wantsJSON {
				writeJSONResponse(w, http.StatusServiceUnavailable, map[string]any{
					"ok":         false,
					"localFirst": true,
					"error":      msg,
				})
				return
			}
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			w.WriteHeader(http.StatusServiceUnavailable)
			_, _ = w.Write([]byte("<!DOCTYPE html><html><body><h2>Clerk OAuth Not Configured</h2><p>" + msg + "</p></body></html>"))
			return
		}
		clientID := strings.TrimSpace(os.Getenv("CLERK_OAUTH_CLIENT_ID"))
		if clientID == "" {
			msg := "Clerk OAuth is missing CLERK_OAUTH_CLIENT_ID. Configure the client ID for the Otto OAuth application."
			if wantsJSON {
				writeJSONResponse(w, http.StatusServiceUnavailable, map[string]any{
					"ok":    false,
					"error": msg,
				})
				return
			}
			http.Error(w, msg, http.StatusServiceUnavailable)
			return
		}

		state, err := generateRandomToken(24)
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, "Failed to generate OAuth state")
			return
		}
		verifier, err := generatePKCEVerifier()
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, "Failed to generate PKCE code verifier")
			return
		}
		challenge := computePKCEChallenge(verifier)

		host := strings.TrimSpace(r.Host)
		if host == "" {
			host = "127.0.0.1:" + defaultPortStr
		}
		redirectURI := "http://" + host + "/auth/callback"
		provider := strings.TrimSpace(r.URL.Query().Get("provider"))
		if provider == "" {
			provider = "google"
		}

		parsedAuth, pErr := url.Parse(authBase)
		if pErr != nil {
			writeJSONError(w, http.StatusInternalServerError, "Invalid CLERK_OAUTH_AUTHORIZE_URL configuration")
			return
		}
		q := parsedAuth.Query()
		q.Set("response_type", "code")
		if scopes := strings.TrimSpace(os.Getenv("CLERK_OAUTH_SCOPES")); scopes != "" {
			q.Set("scope", scopes)
		}
		q.Set("state", state)
		q.Set("code_challenge", challenge)
		q.Set("code_challenge_method", "S256")
		q.Set("redirect_uri", redirectURI)
		q.Set("client_id", clientID)
		parsedAuth.RawQuery = q.Encode()
		fullURL := parsedAuth.String()

		s.mu.Lock()
		if s.oauthPending == nil {
			s.oauthPending = make(map[string]oauthChallenge)
		}
		s.oauthPending[state] = oauthChallenge{
			CodeVerifier: verifier,
			RedirectURI:  redirectURI,
			Provider:     provider,
			ExpiresAt:    time.Now().Add(10 * time.Minute),
		}
		s.mu.Unlock()

		if wantsJSON {
			writeJSONResponse(w, http.StatusOK, map[string]any{
				"ok":                  true,
				"url":                 fullURL,
				"state":               state,
				"codeChallenge":       challenge,
				"codeChallengeMethod": "S256",
				"redirectUri":         redirectURI,
			})
			return
		}
		http.Redirect(w, r, fullURL, http.StatusTemporaryRedirect)
	})
	mux.HandleFunc("/auth/login", authLoginHandler)
	mux.HandleFunc("/auth/login/google", authLoginHandler)
	mux.HandleFunc("/auth/google", authLoginHandler)

	// GET /auth/callback (RFC 8252 PKCE OAuth callback — validates state & exchanges code via Clerk Backend API)
	mux.HandleFunc("/auth/callback", s.wrapHandler(true, false, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}

		q := r.URL.Query()
		if oauthErr := strings.TrimSpace(q.Get("error")); oauthErr != "" {
			errDesc := strings.TrimSpace(q.Get("error_description"))
			msg := "OAuth authorization failed: " + oauthErr
			if errDesc != "" {
				msg += " (" + errDesc + ")"
			}
			writeJSONError(w, http.StatusBadRequest, msg)
			return
		}

		state := strings.TrimSpace(q.Get("state"))
		code := strings.TrimSpace(q.Get("code"))
		challenge, ok := s.consumeOAuthState(state)
		if !ok {
			writeJSONError(w, http.StatusBadRequest, "Invalid or expired OAuth PKCE state")
			return
		}
		if code == "" {
			writeJSONError(w, http.StatusBadRequest, "Missing authorization code")
			return
		}

		secretKey := strings.TrimSpace(os.Getenv("CLERK_SECRET_KEY"))
		if secretKey == "" {
			writeJSONError(w, http.StatusInternalServerError, "CLERK_SECRET_KEY environment variable is not configured")
			return
		}

		email, name, avatar, idToken, err := s.exchangeOAuthCode(r.Context(), secretKey, code, challenge)
		if err != nil {
			writeJSONError(w, http.StatusUnauthorized, err.Error())
			return
		}

		provider := challenge.Provider
		if provider == "" {
			provider = "clerk"
		}

		s.mu.Lock()
		s.applyConnectedUserLocked(email, name, provider, avatar)
		sess := s.issueLocalSessionLocked(email, name, provider, avatar, idToken)
		s.saveStateLocked()
		userCopy := s.antigravity.User
		linkedAgents := append([]AgentAccountBinding(nil), s.linkedAgents...)
		s.mu.Unlock()

		s.broadcastEvent("auth_success", userCopy)

		if strings.Contains(r.Header.Get("Accept"), "application/json") || q.Get("format") == "json" {
			writeJSONResponse(w, http.StatusOK, map[string]any{
				"ok": true,
				"session": map[string]any{
					"userId":       sess.UserID,
					"email":        sess.Email,
					"fullName":     sess.Name,
					"avatarUrl":    sess.AvatarURL,
					"provider":     sess.Provider,
					"sessionToken": sess.Token,
					"jwt":          sess.JWT,
					"expiresAt":    sess.ExpiresAt.Format(time.RFC3339),
					"linkedAgents": linkedAgents,
				},
			})
			return
		}

		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		htmlBody := `<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <title>Otto - Authentication Successful</title>
  <style>
    body { background: #0f172a; color: #f8fafc; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; display: flex; align-items: center; justify-content: center; height: 100vh; margin: 0; }
    .card { background: #1e293b; padding: 40px; border-radius: 16px; border: 1px solid #334155; text-align: center; max-width: 440px; box-shadow: 0 10px 25px rgba(0,0,0,0.5); }
    h1 { font-size: 22px; margin-bottom: 8px; color: #60cdff; }
    p { color: #94a3b8; font-size: 14px; margin-bottom: 24px; line-height: 1.5; }
    .btn { background: #2563eb; color: white; border: none; padding: 12px 24px; border-radius: 8px; font-weight: 600; cursor: pointer; text-decoration: none; font-size: 14px; }
    .btn:hover { background: #1d4ed8; }
  </style>
</head>
<body>
  <div class="card">
    <h1>Authentication Successful</h1>
    <p>You have successfully authenticated with Otto. You can now close this tab and return to your Otto desktop application.</p>
    <button class="btn" onclick="window.close()">Close Tab</button>
  </div>
  <script>setTimeout(function(){ window.close(); }, 2500);</script>
</body>
</html>`
		_, _ = w.Write([]byte(htmlBody))
	}))

	// POST /auth/clerk-verify
	mux.HandleFunc("/auth/clerk-verify", s.wrapHandler(true, false, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		var body struct {
			Ticket    string `json:"ticket"`
			SessionID string `json:"sessionId"`
			Token     string `json:"token"`
		}
		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&body)
		}

		secretKey := strings.TrimSpace(os.Getenv("CLERK_SECRET_KEY"))
		if secretKey == "" {
			writeJSONError(w, http.StatusInternalServerError, "CLERK_SECRET_KEY environment variable is not configured")
			return
		}
		if strings.TrimSpace(body.Ticket) == "" && strings.TrimSpace(body.SessionID) == "" && strings.TrimSpace(body.Token) == "" {
			writeJSONError(w, http.StatusBadRequest, "ticket, sessionId, or token is required")
			return
		}

		email, name, avatar, verifiedJWT, err := s.verifyClerkCredential(r.Context(), secretKey, body.Ticket, body.SessionID, body.Token)
		if err != nil {
			writeJSONError(w, http.StatusUnauthorized, err.Error())
			return
		}

		s.mu.Lock()
		s.applyConnectedUserLocked(email, name, "clerk", avatar)
		sess := s.issueLocalSessionLocked(email, name, "clerk", avatar, verifiedJWT)
		s.saveStateLocked()
		ghConnected := s.state.GitHubConfig.Connected
		userCopy := s.antigravity.User
		linkedAgents := append([]AgentAccountBinding(nil), s.linkedAgents...)
		s.mu.Unlock()

		s.broadcastEvent("auth_success", userCopy)

		writeJSONResponse(w, http.StatusOK, map[string]any{
			"ok": true,
			"session": map[string]any{
				"userId":            sess.UserID,
				"email":             sess.Email,
				"fullName":          sess.Name,
				"avatarUrl":         sess.AvatarURL,
				"provider":          sess.Provider,
				"sessionToken":      sess.Token,
				"jwt":               sess.JWT,
				"expiresAt":         sess.ExpiresAt.Format(time.RFC3339),
				"isGithubConnected": ghConnected,
				"linkedAgents":      linkedAgents,
			},
		})
	}))

	// GET /auth/session
	mux.HandleFunc("/auth/session", s.wrapHandler(true, false, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		s.mu.Lock()
		ag := s.antigravity
		ghConnected := s.state.GitHubConfig.Connected
		ghOwner := s.state.GitHubConfig.Owner
		activeTok := s.activeSession
		sess, hasSess := s.sessions[activeTok]
		if (!hasSess || time.Now().After(sess.ExpiresAt)) && ag.Connected && ag.User.Email != "" {
			sess = s.issueLocalSessionLocked(ag.User.Email, ag.User.Name, ag.User.AuthProvider, ag.User.AvatarURL, "")
			hasSess = true
		}
		if len(s.linkedAgents) == 0 && ag.Connected && ag.User.Email != "" {
			s.linkedAgents = discoverConnectedAgentBindings(ag.User.Email, ag.User.AuthProvider)
		} else {
			s.linkedAgents = connectAgentBindings(s.linkedAgents, ag.User.AuthProvider, ag.Connected)
		}
		linkedAgents := append([]AgentAccountBinding(nil), s.linkedAgents...)
		s.mu.Unlock()

		if !ag.Connected || ag.User.Email == "" || !hasSess {
			w.WriteHeader(http.StatusUnauthorized)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"ok":            false,
				"authenticated": false,
				"session":       nil,
			})
			return
		}

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":            true,
			"authenticated": true,
			"session": map[string]any{
				"userId":            ag.User.Email,
				"email":             ag.User.Email,
				"fullName":          ag.User.Name,
				"avatarUrl":         ag.User.AvatarURL,
				"provider":          ag.User.AuthProvider,
				"sessionToken":      sess.Token,
				"jwt":               sess.JWT,
				"expiresAt":         sess.ExpiresAt.Format(time.RFC3339),
				"isGithubConnected": ghConnected,
				"githubUsername":    ghOwner,
				"linkedAgents":      linkedAgents,
			},
		})
	}))

	// GET /api/antigravity/status
	mux.HandleFunc("/api/antigravity/status", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")

		s.mu.RLock()
		ag := s.antigravity
		profiles := append([]IdeAgentProfile(nil), s.state.IdeProfiles...)
		s.mu.RUnlock()

		var userObj any = nil
		if ag.Connected && ag.User.Email != "" {
			userObj = ag.User
		}

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":               true,
			"connected":        ag.Connected && ag.User.Email != "",
			"activeAgent":      ag.ActiveAgent,
			"version":          ag.Version,
			"model":            ag.Model,
			"worktreePath":     ag.WorktreePath,
			"subscriptionMode": "$0 extra token fees",
			"features": map[string]any{
				"astSlicer":     "active",
				"realtimeWatch": true,
				"docIsolation":  true,
			},
			"user":        userObj,
			"ideProfiles": profiles,
		})
	}))

	// POST /api/antigravity/test-connection
	mux.HandleFunc("/api/antigravity/test-connection", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")

		s.mu.RLock()
		policy := s.state.Policy
		s.mu.RUnlock()

		sampleHunks := []DiffHunk{
			{
				ID:          "hunk-01",
				FilePath:    "src/payment/pkceVerifier.ts",
				ModuleScope: "payment",
				Intent:      "feat",
				Summary:     "enforce SHA-256 PKCE code challenge entropy",
				Additions:   48,
				Deletions:   6,
			},
			{
				ID:             "hunk-02",
				FilePath:       "src/payment/pkceVerifier.test.ts",
				ModuleScope:    "payment",
				Intent:         "test",
				Summary:        "add PKCE RFC 7636 challenge entropy test suite",
				Additions:      22,
				Deletions:      2,
				HasCoupledTest: true,
			},
			{
				ID:                 "hunk-03",
				FilePath:           "docs/antigravity-plan.md",
				ModuleScope:        "docs",
				Intent:             "docs",
				Summary:            "architectural plan for PKCE token exchange",
				Additions:          35,
				Deletions:          0,
				IsBrainstormOrPlan: true,
			},
		}

		slices, metrics := runAntigravityAstSlicer(sampleHunks, policy)

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":                 true,
			"slices":             slices,
			"executionTimeMs":    metrics["executionTimeMs"],
			"guardrailsVerified": metrics["guardrailsVerified"],
			"engine":             metrics["engine"],
		})
	}))

	// POST /api/antigravity/events
	mux.HandleFunc("/api/antigravity/events", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}
		w.Header().Set("Content-Type", "application/json")

		var evt struct {
			ID            string   `json:"id"`
			Timestamp     string   `json:"timestamp"`
			PromptText    string   `json:"promptText"`
			SourceAgent   string   `json:"sourceAgent"`
			WorkspacePath string   `json:"workspacePath"`
			Category      string   `json:"category"`
			FilesTouched  []string `json:"filesTouched"`
			LocDelta      string   `json:"locDelta"`
			AgentAction   string   `json:"agentAction"`
		}
		if r.Body != nil {
			if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxAgentActiveFiles*maxAgentPathBytes+4096)).Decode(&evt); err != nil {
				writeJSONError(w, http.StatusBadRequest, "invalid or oversized agent event")
				return
			}
		}
		if strings.TrimSpace(evt.WorkspacePath) != "" {
			writeJSONError(w, http.StatusBadRequest, "Use the authenticated /api/agents/activity endpoint for live editor activity")
			return
		}

		s.broadcastEvent("agent_turn_completed", evt)

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":         true,
			"receivedAt": time.Now().UTC().Format(time.RFC3339),
			"event":      evt,
		})
	}))

	// GET /api/github/sync-status
	mux.HandleFunc("/api/github/sync-status", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")

		s.mu.RLock()
		stagedCount := len(s.state.StagedAtomicStack)
		openPrCount := 0
		latestPr := 0
		latestSha := ""
		for _, p := range s.state.PushedStack {
			if p.Status == "pr_open" {
				openPrCount++
			}
			if p.PrNumber > latestPr {
				latestPr = p.PrNumber
			}
			if latestSha == "" && p.Sha != "" {
				latestSha = p.Sha
			}
		}
		cfg := s.state.GitHubConfig
		daemonActive := s.state.DaemonActive
		s.mu.RUnlock()

		syncState := "disconnected"
		if cfg.Connected {
			syncState = "synced"
		}

		activeBranch := cfg.DefaultBranch
		if activeBranch == "" {
			activeBranch = "main"
		}

		_ = json.NewEncoder(w).Encode(map[string]any{
			"connected":          cfg.Connected,
			"owner":              cfg.Owner,
			"repo":               cfg.Repo,
			"defaultBranch":      cfg.DefaultBranch,
			"activeBranch":       activeBranch,
			"pendingPrSyncCount": stagedCount,
			"stagedCount":        stagedCount,
			"openPrCount":        openPrCount,
			"latestPrNumber":     latestPr,
			"latestSha":          latestSha,
			"daemonActive":       daemonActive,
			"syncState":          syncState,
			"lastSyncedAt":       cfg.LastSyncedAt,
			"checkedAt":          time.Now().UTC().Format(time.RFC3339),
		})
	}))

	// POST /api/github/verify
	mux.HandleFunc("/api/github/verify", s.wrapHandler(false, true, func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")

		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}

		var req struct {
			RemoteURL     string `json:"remoteUrl,omitempty"`
			Remote        string `json:"remote,omitempty"`
			Owner         string `json:"owner,omitempty"`
			Repo          string `json:"repo,omitempty"`
			DefaultBranch string `json:"defaultBranch,omitempty"`
		}

		if r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&req)
		}

		s.mu.Lock()
		defer s.mu.Unlock()

		remote := req.RemoteURL
		if remote == "" {
			remote = req.Remote
		}

		if remote != "" {
			if owner, repo, branch, err := ParseGitRemote(remote); err == nil {
				s.state.GitHubConfig.Owner = owner
				s.state.GitHubConfig.Repo = repo
				if req.DefaultBranch != "" {
					s.state.GitHubConfig.DefaultBranch = req.DefaultBranch
				} else if branch != "" {
					s.state.GitHubConfig.DefaultBranch = branch
				}
			}
		}

		if req.Owner != "" {
			s.state.GitHubConfig.Owner = req.Owner
		}
		if req.Repo != "" {
			s.state.GitHubConfig.Repo = req.Repo
		}
		if req.DefaultBranch != "" {
			s.state.GitHubConfig.DefaultBranch = req.DefaultBranch
		}

		if s.state.GitHubConfig.Owner == "" {
			if owner, repo, branch, err := ParseGitRemote(""); err == nil {
				s.state.GitHubConfig.Owner = owner
				s.state.GitHubConfig.Repo = repo
				if s.state.GitHubConfig.DefaultBranch == "" {
					s.state.GitHubConfig.DefaultBranch = branch
				}
			}
		}

		if s.state.GitHubConfig.Owner == "" || s.state.GitHubConfig.Repo == "" {
			writeJSONError(w, http.StatusBadRequest, "Unable to determine GitHub owner and repository")
			return
		}

		if s.state.GitHubConfig.DefaultBranch == "" {
			s.state.GitHubConfig.DefaultBranch = "main"
		}
		s.state.GitHubConfig.Connected = true
		s.state.GitHubConfig.LastSyncedAt = time.Now().UTC().Format(time.RFC3339)
		s.saveStateLocked()

		_ = json.NewEncoder(w).Encode(map[string]any{
			"ok":            true,
			"connected":     s.state.GitHubConfig.Connected,
			"status":        "connected",
			"owner":         s.state.GitHubConfig.Owner,
			"repo":          s.state.GitHubConfig.Repo,
			"defaultBranch": s.state.GitHubConfig.DefaultBranch,
			"branch":        s.state.GitHubConfig.DefaultBranch,
			"activeBranch":  s.state.GitHubConfig.DefaultBranch,
			"verifiedAt":    s.state.GitHubConfig.LastSyncedAt,
		})
	}))

	// POST /api/github/sync-now (queries real GitHub PR states via internal/github.SyncClient)
	mux.HandleFunc("/api/github/sync-now", s.wrapHandler(false, true, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}

		s.mu.RLock()
		cfg := s.state.GitHubConfig
		ghToken := s.getGitHubTokenLocked()
		pushedSnapshot := append([]AtomicCommitUnit{}, s.state.PushedStack...)
		s.mu.RUnlock()

		if !cfg.Connected || ghToken == "" || cfg.Owner == "" || cfg.Repo == "" {
			writeJSONError(w, http.StatusBadRequest, "GitHub authentication token and repository owner/repo are required to sync PR states")
			return
		}

		ghClient := github.NewSyncClient(ghToken, cfg.Owner, cfg.Repo)
		updatedPRs := make([]map[string]any, 0)
		for i := range pushedSnapshot {
			u := &pushedSnapshot[i]
			if u.PrNumber <= 0 {
				continue
			}
			pr, err := ghClient.GetPRStatus(r.Context(), u.PrNumber)
			if err != nil {
				writeJSONError(w, http.StatusBadGateway, fmt.Sprintf("Failed to sync PR #%d from GitHub: %v", u.PrNumber, err))
				return
			}
			if pr.HTMLURL != "" {
				u.PrURL = pr.HTMLURL
			}
			switch {
			case pr.Merged:
				u.Status = "merged"
			case pr.State == "closed":
				u.Status = "closed"
			case pr.IsDraft:
				u.Status = "draft"
			default:
				u.Status = "pr_open"
			}
			updatedPRs = append(updatedPRs, map[string]any{
				"prNumber": u.PrNumber,
				"status":   u.Status,
				"merged":   pr.Merged,
				"state":    pr.State,
				"prUrl":    u.PrURL,
			})
		}

		nowStr := time.Now().UTC().Format(time.RFC3339)
		s.mu.Lock()
		s.state.PushedStack = pushedSnapshot
		s.rememberActivePushedStackLocked()
		s.state.GitHubConfig.LastSyncedAt = nowStr
		s.saveStateLocked()
		safeState := s.maskedStateLocked()
		s.mu.Unlock()

		s.broadcastEvent("state_updated", safeState)
		writeJSONResponse(w, http.StatusOK, map[string]any{
			"ok":         true,
			"syncedAt":   nowStr,
			"updatedPrs": updatedPRs,
			"state":      safeState,
		})
	}))

	// GET & POST /api/git/analyze
	mux.HandleFunc("/api/git/analyze", s.wrapHandler(true, true, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet && r.Method != http.MethodPost {
			http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
			return
		}

		var req struct {
			BaseRef      string     `json:"base_ref"`
			Staged       bool       `json:"staged"`
			Hunks        []DiffHunk `json:"hunks"`
			WorktreePath string     `json:"worktreePath"`
		}
		if r.Method == http.MethodPost && r.Body != nil {
			_ = json.NewDecoder(r.Body).Decode(&req)
		}

		targetDir := strings.TrimSpace(req.WorktreePath)
		if targetDir == "" {
			targetDir = s.resolveTargetDir()
		}

		s.mu.RLock()
		planPolicy := normalizePolicy(s.state.Policy)
		s.mu.RUnlock()
		diffText, report, hunks, slices, metrics, err := s.analyzeWorkspace(r.Context(), targetDir, req.Staged, req.BaseRef, req.Hunks)
		if err != nil {
			writeJSONError(w, http.StatusBadRequest, err.Error())
			return
		}

		totalLoc := 0
		for _, h := range hunks {
			totalLoc += h.Additions + h.Deletions
		}
		workingClean := len(hunks) == 0 && len(slices) == 0 && strings.TrimSpace(diffText) == ""

		key := ""
		if !workingClean && !req.Staged && req.BaseRef == "" && len(req.Hunks) == 0 {
			key = workingPlanKey(r.Context(), targetDir, diffText, planPolicy)
		}
		s.mu.Lock()
		if planPolicy != normalizePolicy(s.state.Policy) || targetDir != s.resolveTargetDirLocked() {
			key = ""
		}
		if key != "" && s.state.SplitKey != "" && s.state.SplitKey == editedPlanKey(key, s.state.StagedAtomicStack) {
			slices = s.state.StagedAtomicStack
		} else {
			s.state.SplitKey = ""
		}
		s.state.AnalysisKey = key
		s.state.WorkingTreeHunks = hunks
		s.state.StagedAtomicStack = slices
		s.saveStateLocked()
		s.mu.Unlock()

		s.broadcastEvent("stack_updated", map[string]any{
			"stagedSlices":        slices,
			"totalUncommittedLoc": totalLoc,
			"workingTreeClean":    workingClean,
		})

		writeJSONResponse(w, http.StatusOK, map[string]any{
			"ok":                  true,
			"diff":                diffText,
			"report":              report,
			"workingTreeHunks":    hunks,
			"stagedSlices":        slices,
			"commits":             slices,
			"stagedAtomicStack":   slices,
			"stack":               slices,
			"active_stack":        slices,
			"totalUncommittedLoc": totalLoc,
			"workingTreeClean":    workingClean,
			"engine":              metrics["engine"],
			"guardrailsVerified":  metrics["guardrailsVerified"],
			"worktree":            targetDir,
		})
	}))

	// POST /api/git/push-stack
	mux.HandleFunc("/api/git/push-stack", s.wrapHandler(true, true, s.handleGitPushStack))
	mux.HandleFunc("/api/git/publish-local-commit", s.wrapHandler(true, true, s.handlePublishLocalCommit))
	mux.HandleFunc("/api/git/review-local-pr", s.wrapHandler(true, true, s.handleReviewLocalPR))

	// POST /api/ai/refine-stack
	mux.HandleFunc("/api/ai/refine-stack", s.wrapHandler(true, true, s.handleAIRefineStack))

	// Auto-update endpoints
	mux.HandleFunc("/api/updates/status", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		writeJSONResponse(w, http.StatusOK, s.updater.Status())
	}))

	mux.HandleFunc("/api/updates/check", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		snap, err := s.updater.CheckAndDownload(r.Context())
		if err != nil {
			writeJSONResponse(w, http.StatusOK, snap)
			return
		}
		writeJSONResponse(w, http.StatusOK, snap)
	}))

	mux.HandleFunc("/api/updates/apply", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
			return
		}
		snap, err := s.updater.ApplyUpdate()
		if err != nil {
			writeJSONError(w, http.StatusConflict, err.Error())
			return
		}
		writeJSONResponse(w, http.StatusAccepted, snap)
	}))

	// SSE /api/events
	mux.HandleFunc("/api/events", s.wrapHandler(false, false, func(w http.ResponseWriter, r *http.Request) {
		flusher, ok := w.(http.Flusher)
		if !ok {
			http.Error(w, "Streaming unsupported!", http.StatusInternalServerError)
			return
		}

		w.Header().Set("Content-Type", "text/event-stream")
		w.Header().Set("Cache-Control", "no-cache")
		w.Header().Set("Connection", "keep-alive")

		ch := make(chan string, 16)
		s.clientsMu.Lock()
		s.sseClients[ch] = struct{}{}
		s.clientsMu.Unlock()

		defer func() {
			s.clientsMu.Lock()
			delete(s.sseClients, ch)
			s.clientsMu.Unlock()
			close(ch)
		}()

		fmt.Fprintf(w, "data: {\"type\":\"connected\",\"timestamp\":\"%s\"}\n\n", time.Now().UTC().Format(time.RFC3339))
		flusher.Flush()

		for {
			select {
			case <-r.Context().Done():
				return
			case msg := <-ch:
				fmt.Fprint(w, msg)
				flusher.Flush()
			}
		}
	}))

	// Static file handler for Otto desktop app frontend (or JSON headless status when UI assets aren't bundled)
	mux.HandleFunc("/", s.handleRootWithFS(getDistFileSystem()))

	s.RegisterIntegrationEndpoints(mux)

	return mux
}

func (s *DaemonServer) handleRootWithFS(distHttpFS http.FileSystem) http.HandlerFunc {
	var fileServer http.Handler
	if distHttpFS != nil {
		fileServer = http.FileServer(distHttpFS)
	}

	return func(w http.ResponseWriter, r *http.Request) {
		if s.enableCORS(w, r) {
			return
		}
		if strings.HasPrefix(r.URL.Path, "/api/") || strings.HasPrefix(r.URL.Path, "/auth/") {
			http.NotFound(w, r)
			return
		}

		if distHttpFS == nil || fileServer == nil {
			writeJSONResponse(w, http.StatusOK, map[string]any{
				"ok":      true,
				"service": "otto-daemon",
				"status":  "running",
				"ui":      "not_bundled",
				"message": "Otto daemon is running in headless mode; UI assets not found.",
			})
			return
		}

		cleanPath := strings.TrimPrefix(path.Clean(r.URL.Path), "/")
		if cleanPath == "" || cleanPath == "." {
			cleanPath = "index.html"
		}

		if cleanPath == "index.html" && s.uiSessionToken != "" {
			http.SetCookie(w, &http.Cookie{
				Name:     "otto_ui_session",
				Value:    s.uiSessionToken,
				Path:     "/",
				HttpOnly: true,
				SameSite: http.SameSiteStrictMode,
			})
		}

		f, err := distHttpFS.Open(cleanPath)
		if err == nil {
			_ = f.Close()
			fileServer.ServeHTTP(w, r)
			return
		}

		if idxFile, idxErr := distHttpFS.Open("index.html"); idxErr == nil {
			_ = idxFile.Close()
			if s.uiSessionToken != "" {
				http.SetCookie(w, &http.Cookie{
					Name:     "otto_ui_session",
					Value:    s.uiSessionToken,
					Path:     "/",
					HttpOnly: true,
					SameSite: http.SameSiteStrictMode,
				})
			}
			r.URL.Path = "/"
			fileServer.ServeHTTP(w, r)
			return
		}

		writeJSONResponse(w, http.StatusOK, map[string]any{
			"ok":      true,
			"service": "otto-daemon",
			"status":  "running",
			"ui":      "not_bundled",
		})
	}
}

func findAvailablePort(preferredPort string) string {
	ln, err := net.Listen("tcp", "127.0.0.1:"+preferredPort)
	if err == nil {
		_ = ln.Close()
		return preferredPort
	}
	ln, err = net.Listen("tcp", "127.0.0.1:0")
	if err == nil {
		defer ln.Close()
		addr := ln.Addr().(*net.TCPAddr)
		return fmt.Sprintf("%d", addr.Port)
	}
	return preferredPort
}

func loadDotEnvFromPath(path string) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return
	}
	for _, line := range strings.Split(string(raw), "\n") {
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		trimmed = strings.TrimPrefix(trimmed, "export ")
		eq := strings.IndexByte(trimmed, '=')
		if eq <= 0 {
			continue
		}
		key := strings.TrimSpace(trimmed[:eq])
		val := strings.TrimSpace(trimmed[eq+1:])
		if len(val) >= 2 && ((val[0] == '"' && val[len(val)-1] == '"') || (val[0] == '\'' && val[len(val)-1] == '\'')) {
			val = val[1 : len(val)-1]
		}
		if key != "" && os.Getenv(key) == "" {
			_ = os.Setenv(key, val)
		}
	}
}

func loadDotEnvFiles() {
	candidates := make([]string, 0, 10)
	if cwd, err := os.Getwd(); err == nil && cwd != "" {
		dir := cwd
		for i := 0; i < 10; i++ {
			candidates = append(candidates, filepath.Join(dir, ".env"))
			parent := filepath.Dir(dir)
			if parent == dir {
				break
			}
			dir = parent
		}
	}
	if exe, err := os.Executable(); err == nil && exe != "" {
		dir := filepath.Dir(exe)
		for i := 0; i < 10; i++ {
			candidates = append(candidates, filepath.Join(dir, ".env"))
			parent := filepath.Dir(dir)
			if parent == dir {
				break
			}
			dir = parent
		}
	}
	if localAppData := strings.TrimSpace(os.Getenv("LOCALAPPDATA")); localAppData != "" {
		candidates = append(candidates, filepath.Join(localAppData, "Otto", ".env"))
	}
	if homeDir, err := os.UserHomeDir(); err == nil && homeDir != "" {
		candidates = append(candidates, filepath.Join(homeDir, ".config", "otto", ".env"))
	}

	seen := make(map[string]bool, len(candidates))
	for _, p := range candidates {
		clean := filepath.Clean(p)
		if seen[clean] {
			continue
		}
		seen[clean] = true
		loadDotEnvFromPath(clean)
	}
}

// DaemonRuntime holds the running HTTP server, lockfile, and background context.
type DaemonRuntime struct {
	server     *DaemonServer
	httpServer *http.Server
	lockPath   string
	cancel     context.CancelFunc
	errCh      chan error
}

// Shutdown gracefully stops the HTTP server, background updater, and removes the lockfile.
func (rt *DaemonRuntime) Shutdown() {
	if rt == nil {
		return
	}
	if rt.cancel != nil {
		rt.cancel()
	}
	if rt.httpServer != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if sErr := rt.httpServer.Shutdown(ctx); sErr != nil {
			log.Printf("HTTP shutdown warning: %v", sErr)
		}
	}
	if rt.lockPath != "" {
		_ = RemoveLockfile(rt.lockPath)
	}
}

func startDaemonRuntime() (*DaemonRuntime, error) {
	loadDotEnvFiles()
	port := strings.TrimSpace(os.Getenv("PORT"))
	if port == "" {
		port = findAvailablePort(defaultPortStr)
	}
	portNum, err := strconv.Atoi(port)
	if err != nil || portNum <= 0 || portNum > 65535 {
		portNum = 3000
		port = defaultPortStr
	}

	server := NewDaemonServer()
	server.SetPort(portNum)
	nonce, err := generateRandomToken(32)
	if err != nil {
		return nil, fmt.Errorf("failed to generate daemon nonce: %w", err)
	}
	server.SetNonce(nonce)

	// Advertise the endpoint only once the socket accepts connections.
	listenAddr := net.JoinHostPort("127.0.0.1", port)
	listener, err := net.Listen("tcp", listenAddr)
	if err != nil {
		return nil, fmt.Errorf("listen for Otto desktop: %w", err)
	}
	lockPath := DefaultLockfilePath()
	if _, lErr := WriteLockfile(lockPath, portNum, nonce); lErr != nil {
		_ = listener.Close()
		return nil, fmt.Errorf("publish daemon endpoint: %w", lErr)
	}

	mux := server.SetupRouter()
	httpServer := &http.Server{
		Addr:              listenAddr,
		Handler:           mux,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
	}

	ctx, cancel := context.WithCancel(context.Background())
	server.updater.StartBackgroundLoop(ctx)

	errCh := make(chan error, 1)
	go func() {
		log.Printf("Otto Native Go Daemon listening on http://%s\n", listenAddr)
		if srvErr := httpServer.Serve(listener); srvErr != nil && !errors.Is(srvErr, http.ErrServerClosed) {
			errCh <- srvErr
		}
		close(errCh)
	}()

	return &DaemonRuntime{
		server:     server,
		httpServer: httpServer,
		lockPath:   lockPath,
		cancel:     cancel,
		errCh:      errCh,
	}, nil
}

func main() {
	rt, err := startDaemonRuntime()
	if err != nil {
		log.Fatalf("%v", err)
	}
	defer rt.Shutdown()

	quit := make(chan os.Signal, 1)
	signal.Notify(quit, os.Interrupt, syscall.SIGTERM)

	select {
	case srvErr := <-rt.errCh:
		if srvErr != nil {
			rt.Shutdown()
			log.Fatalf("Server stopped: %v", srvErr)
		}
	case sig := <-quit:
		log.Printf("Received signal (%s), shutting down Otto daemon...", sig)
		rt.Shutdown()
	}
}

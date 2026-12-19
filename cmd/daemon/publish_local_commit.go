package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"strings"

	"github.com/otto-git/otto/internal/github"
)

type localPublishPlan struct {
	ID             string `json:"id"`
	SHA            string `json:"sha"`
	Branch         string `json:"branch"`
	Base           string `json:"base"`
	BaseSHA        string `json:"baseSha"`
	Remote         string `json:"remote"`
	RemoteURL      string `json:"remoteUrl"`
	Workspace      string `json:"workspace"`
	Title          string `json:"title"`
	CanCreateDraft bool   `json:"canCreateDraft"`
}

func isGitHubRemote(raw string) bool {
	if strings.HasPrefix(raw, "git@github.com:") {
		return true
	}
	u, err := url.Parse(raw)
	return err == nil && strings.EqualFold(u.Hostname(), "github.com") && (u.Scheme == "https" || u.Scheme == "ssh")
}

// remoteHead returns the exact advertised ref, distinguishing absence from a
// transport error. It never relies on a potentially stale tracking branch.
func remoteHead(ctx context.Context, repo, remote, branch string) (string, error) {
	ref := "refs/heads/" + branch
	out, err := hiddenCmdContext(ctx, "git", "-C", repo, "ls-remote", "--heads", remote, ref).Output()
	if err != nil {
		return "", err
	}
	for _, line := range strings.Split(string(out), "\n") {
		fields := strings.Fields(line)
		if len(fields) == 2 && fields[1] == ref {
			return fields[0], nil
		}
	}
	return "", nil
}

func (s *DaemonServer) handlePublishLocalCommit(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}
	var req struct {
		SHA      string            `json:"sha"`
		DryRun   bool              `json:"dryRun"`
		Expected *localPublishPlan `json:"expected"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSONError(w, http.StatusBadRequest, "Invalid publish request")
		return
	}
	s.mu.RLock()
	repo := s.resolveTargetDirLocked()
	local := copyPushedStack(s.state.LocalCommits)
	pushed := copyPushedStack(s.state.PushedStack)
	policy := normalizePolicy(s.state.Policy)
	cfg := s.state.GitHubConfig
	token := s.getGitHubTokenLocked()
	s.mu.RUnlock()
	var unit AtomicCommitUnit
	found := false
	for _, item := range local {
		if item.Sha == req.SHA && item.ID == req.SHA {
			unit = item
			found = true
			break
		}
	}
	if !found || (len(req.SHA) != 40 && len(req.SHA) != 64) || strings.Trim(req.SHA, "0123456789abcdef") != "" {
		writeJSONError(w, http.StatusConflict, "This commit is not recorded in the active workspace. Refresh and review it again.")
		return
	}
	ctx := r.Context()
	out, err := hiddenCmdContext(ctx, "git", "--no-replace-objects", "-C", repo, "rev-list", "--parents", "-n", "1", req.SHA).Output()
	parents := strings.Fields(string(out))
	if err != nil || len(parents) != 2 || parents[0] != req.SHA {
		writeJSONError(w, http.StatusConflict, "The recorded commit is missing or does not have exactly one parent.")
		return
	}
	base := policy.BaseBranch
	for _, item := range pushed {
		if item.Sha == parents[1] && item.BranchName != "" && (item.PushOutcome == "pushed" || item.PushOutcome == "pr_failed") {
			base = item.BranchName
			break
		}
	}
	if err := hiddenCmdContext(ctx, "git", "check-ref-format", "--branch", base).Run(); err != nil {
		writeJSONError(w, http.StatusBadRequest, "The base branch is invalid.")
		return
	}
	remote := "origin"
	urlBytes, err := hiddenCmdContext(ctx, "git", "-C", repo, "remote", "get-url", remote).Output()
	if err != nil || strings.TrimSpace(string(urlBytes)) == "" {
		writeJSONError(w, http.StatusBadRequest, "Git remote origin is not configured.")
		return
	}
	remoteURL := strings.TrimSpace(string(urlBytes))
	if parsed, parseErr := url.Parse(remoteURL); parseErr == nil && parsed.Scheme != "" &&
		((parsed.User != nil && parsed.Scheme != "ssh") || parsed.RawQuery != "" || parsed.Fragment != "") {
		writeJSONError(w, http.StatusConflict, "Origin contains credentials or URL parameters. Use a credential helper and a plain remote URL before publishing.")
		return
	}
	pushURLs, err := hiddenCmdContext(ctx, "git", "-C", repo, "remote", "get-url", "--push", "--all", remote).Output()
	// A named remote may push to a different server (or several servers) than
	// the one ls-remote reads. Refuse to review an ambiguous destination.
	if err != nil || strings.TrimSpace(string(pushURLs)) != remoteURL {
		writeJSONError(w, http.StatusConflict, "Origin has a different or multiple push destinations. Configure a single matching fetch and push URL before publishing.")
		return
	}
	baseSHA, err := remoteHead(ctx, repo, remote, base)
	if err != nil {
		writeJSONError(w, http.StatusBadGateway, "Could not check the remote base branch.")
		return
	}
	if baseSHA != parents[1] {
		writeJSONError(w, http.StatusConflict, "The remote base is not this commit's parent. Publish its parent first or update the base before reviewing this commit.")
		return
	}
	branch := "otto/commit-" + req.SHA[:12]
	remoteSHA, err := remoteHead(ctx, repo, remote, branch)
	if err != nil {
		writeJSONError(w, http.StatusBadGateway, "Could not check the destination branch.")
		return
	}
	if remoteSHA != "" {
		writeJSONError(w, http.StatusConflict, "The destination branch already exists. Review its status before publishing.")
		return
	}
	owner, name, _, parseErr := ParseGitRemote(remoteURL)
	canDraft := cfg.Connected && token != "" && isGitHubRemote(remoteURL) && parseErr == nil && strings.EqualFold(owner, cfg.Owner) && strings.EqualFold(name, cfg.Repo)
	plan := localPublishPlan{ID: req.SHA, SHA: req.SHA, Branch: branch, Base: base, BaseSHA: baseSHA, Remote: remote, RemoteURL: remoteURL, Workspace: workspaceStackKey(repo), Title: unit.ConventionalHeader, CanCreateDraft: canDraft}
	if req.DryRun {
		writeJSONResponse(w, http.StatusOK, map[string]any{"ok": true, "plan": plan})
		return
	}
	if req.Expected == nil || *req.Expected != plan {
		writeJSONError(w, http.StatusConflict, "The publish plan changed. Refresh and confirm it again.")
		return
	}
	// The empty lease prevents overwriting a branch created after the preview.
	s.mu.RLock()
	if workspaceStackKey(s.resolveTargetDirLocked()) != workspaceStackKey(repo) {
		s.mu.RUnlock()
		writeJSONError(w, http.StatusConflict, "The active workspace changed. Review the commit again.")
		return
	}
	pushOut, err := hiddenCmdContext(ctx, "git", "-C", repo, "push", "--force-with-lease=refs/heads/"+branch+":", remote, req.SHA+":refs/heads/"+branch).CombinedOutput()
	s.mu.RUnlock()
	if err != nil {
		writeJSONError(w, http.StatusBadGateway, fmt.Sprintf("Push failed; check remote status before retrying: %s", strings.TrimSpace(string(pushOut))))
		return
	}
	unit.BranchName, unit.ParentBranch, unit.Status, unit.PushOutcome = branch, base, "pushed", "pushed"
	unit.PublishRemoteURL, unit.PublishBaseSHA = remoteURL, baseSHA
	unit.PushError = ""
	// Persist the confirmed push before attempting the separate PR operation.
	s.recordLocalPublish(repo, unit)
	if canDraft {
		currentBase, baseErr := remoteHead(ctx, repo, remote, base)
		if baseErr != nil || currentBase != baseSHA {
			unit.Status, unit.PushOutcome = "push_pending_pr", "pr_failed"
			unit.PushError = "Branch was pushed, but the base changed or could not be checked. No draft PR was requested; review the remote before continuing."
			s.recordLocalPublish(repo, unit)
			writeJSONResponse(w, http.StatusOK, map[string]any{"ok": true, "pushed": unit, "warning": unit.PushError})
			return
		}
		client := github.NewSyncClient(token, owner, name)
		pr, prErr := client.CreateStackedPR(ctx, unit.ConventionalHeader, unit.FullMessage, branch, base, true)
		if prErr != nil || pr == nil || pr.Number <= 0 {
			unit.Status, unit.PushOutcome = "push_pending_pr", "pr_failed"
			unit.PushError = "Branch was pushed, but draft PR creation could not be confirmed. Check GitHub before retrying."
			s.recordLocalPublish(repo, unit)
			writeJSONResponse(w, http.StatusOK, map[string]any{"ok": true, "pushed": unit, "warning": unit.PushError})
			return
		}
		unit.PrNumber, unit.PrURL, unit.Status = pr.Number, pr.HTMLURL, "pr_open"
		s.recordLocalPublish(repo, unit)
	}
	writeJSONResponse(w, http.StatusOK, map[string]any{"ok": true, "pushed": unit})
}

func (s *DaemonServer) recordLocalPublish(repo string, unit AtomicCommitUnit) {
	s.mu.Lock()
	defer s.mu.Unlock()
	key := workspaceStackKey(repo)
	if s.state.PushedStackByWorkspace == nil {
		s.state.PushedStackByWorkspace = make(map[string][]AtomicCommitUnit)
	}
	stack := copyPushedStack(s.state.PushedStackByWorkspace[key])
	if workspaceStackKey(s.resolveTargetDirLocked()) == key {
		stack = copyPushedStack(s.state.PushedStack)
	}
	updated := false
	for i := range stack {
		if stack[i].ID == unit.ID {
			stack[i] = unit
			updated = true
			break
		}
	}
	if !updated {
		stack = append([]AtomicCommitUnit{unit}, stack...)
	}
	s.state.PushedStackByWorkspace[key] = stack
	if workspaceStackKey(s.resolveTargetDirLocked()) == key {
		s.state.PushedStack = copyPushedStack(stack)
	}
	s.saveStateLocked()
}

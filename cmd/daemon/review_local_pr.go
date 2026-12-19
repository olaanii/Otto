package main

import (
	"encoding/json"
	"net/http"
	"strings"

	"github.com/otto-git/otto/internal/github"
)

type localPRPlan struct {
	SHA            string `json:"sha"`
	Branch         string `json:"branch"`
	Base           string `json:"base"`
	BaseSHA        string `json:"baseSha"`
	RemoteURL      string `json:"remoteUrl"`
	Workspace      string `json:"workspace"`
	Title          string `json:"title"`
	ExistingNumber int    `json:"existingNumber"`
	ExistingURL    string `json:"existingUrl"`
}

func reviewedLocalPR(pr *github.PullRequest, branch, base string) bool {
	return pr != nil && pr.Number > 0 && pr.State == "open" && pr.IsDraft && pr.HeadRef == branch && pr.BaseRef == base
}

// handleReviewLocalPR never pushes. It rechecks the recorded remote refs and
// searches GitHub before either linking an existing draft or creating one.
func (s *DaemonServer) handleReviewLocalPR(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}
	var req struct {
		SHA      string       `json:"sha"`
		DryRun   bool         `json:"dryRun"`
		Expected *localPRPlan `json:"expected"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSONError(w, http.StatusBadRequest, "Invalid draft PR request.")
		return
	}
	s.mu.RLock()
	repo := s.resolveTargetDirLocked()
	stack := copyPushedStack(s.state.PushedStack)
	cfg := s.state.GitHubConfig
	token := s.getGitHubTokenLocked()
	s.mu.RUnlock()
	var unit AtomicCommitUnit
	found := false
	for _, item := range stack {
		if item.ID == req.SHA && item.Sha == req.SHA {
			unit = item
			found = true
			break
		}
	}
	if !found || (len(req.SHA) != 40 && len(req.SHA) != 64) || strings.Trim(req.SHA, "0123456789abcdef") != "" || unit.PublishRemoteURL == "" || unit.PublishBaseSHA == "" || unit.BranchName != "otto/commit-"+req.SHA[:12] {
		writeJSONError(w, http.StatusConflict, "This commit has no recorded publish destination. Review its remote status manually.")
		return
	}
	if unit.PrNumber > 0 {
		writeJSONError(w, http.StatusConflict, "A pull request is already recorded for this commit.")
		return
	}
	ctx := r.Context()
	remoteURL, err := hiddenCmdContext(ctx, "git", "-C", repo, "remote", "get-url", "origin").Output()
	pushURLs, pushErr := hiddenCmdContext(ctx, "git", "-C", repo, "remote", "get-url", "--push", "--all", "origin").Output()
	if err != nil || pushErr != nil || strings.TrimSpace(string(remoteURL)) != unit.PublishRemoteURL || strings.TrimSpace(string(pushURLs)) != unit.PublishRemoteURL {
		writeJSONError(w, http.StatusConflict, "The remote destination changed since this commit was pushed. Review it manually.")
		return
	}
	owner, name, _, parseErr := ParseGitRemote(unit.PublishRemoteURL)
	if !cfg.Connected || token == "" || !isGitHubRemote(unit.PublishRemoteURL) || parseErr != nil || !strings.EqualFold(owner, cfg.Owner) || !strings.EqualFold(name, cfg.Repo) {
		writeJSONError(w, http.StatusConflict, "Connect the matching GitHub repository before reviewing a draft pull request.")
		return
	}
	head, headErr := remoteHead(ctx, repo, "origin", unit.BranchName)
	base, baseErr := remoteHead(ctx, repo, "origin", unit.ParentBranch)
	if headErr != nil || baseErr != nil || head != unit.Sha || base != unit.PublishBaseSHA {
		writeJSONError(w, http.StatusConflict, "The remote branch or base changed, or could not be checked. Review it before opening a pull request.")
		return
	}
	client := github.NewSyncClient(token, owner, name)
	existing, err := client.FindOpenPRByHead(ctx, unit.BranchName)
	if err != nil {
		writeJSONError(w, http.StatusBadGateway, "Could not check GitHub for an existing pull request. No request was created.")
		return
	}
	if existing != nil && !reviewedLocalPR(existing, unit.BranchName, unit.ParentBranch) {
		writeJSONError(w, http.StatusConflict, "An open pull request already uses this branch, but its base or draft status differs. Review it on GitHub.")
		return
	}
	plan := localPRPlan{SHA: unit.Sha, Branch: unit.BranchName, Base: unit.ParentBranch, BaseSHA: unit.PublishBaseSHA, RemoteURL: unit.PublishRemoteURL, Workspace: workspaceStackKey(repo), Title: unit.ConventionalHeader}
	if existing != nil {
		plan.ExistingNumber, plan.ExistingURL = existing.Number, existing.HTMLURL
	}
	if req.DryRun {
		writeJSONResponse(w, http.StatusOK, map[string]any{"ok": true, "plan": plan})
		return
	}
	if req.Expected == nil || *req.Expected != plan {
		writeJSONError(w, http.StatusConflict, "The draft PR plan changed. Review it again.")
		return
	}
	s.mu.RLock()
	if workspaceStackKey(s.resolveTargetDirLocked()) != workspaceStackKey(repo) {
		s.mu.RUnlock()
		writeJSONError(w, http.StatusConflict, "The active workspace changed. Review the draft again.")
		return
	}
	if existing == nil {
		existing, err = client.CreateStackedPR(ctx, unit.ConventionalHeader, unit.FullMessage, unit.BranchName, unit.ParentBranch, true)
		if err != nil || !reviewedLocalPR(existing, unit.BranchName, unit.ParentBranch) {
			// A timeout can follow a successful create. Search before suggesting a retry.
			existing, err = client.FindOpenPRByHead(ctx, unit.BranchName)
			if err != nil || !reviewedLocalPR(existing, unit.BranchName, unit.ParentBranch) {
				s.mu.RUnlock()
				writeJSONError(w, http.StatusBadGateway, "Draft PR status could not be confirmed. Check GitHub before retrying.")
				return
			}
		}
	}
	s.mu.RUnlock()
	unit.PrNumber, unit.PrURL, unit.Status, unit.PushOutcome, unit.PushError = existing.Number, existing.HTMLURL, "pr_open", "pushed", ""
	s.recordLocalPublish(repo, unit)
	writeJSONResponse(w, http.StatusOK, map[string]any{"ok": true, "pushed": unit, "linkedExisting": plan.ExistingNumber > 0})
}

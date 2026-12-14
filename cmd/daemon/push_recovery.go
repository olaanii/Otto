package main

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/otto-git/otto/internal/git"
)

type remoteBranchState struct {
	LocalSHA  string
	RemoteSHA string
	Status    string
}

func inspectRemoteBranch(ctx context.Context, repo, remote, branch string) (remoteBranchState, error) {
	state := remoteBranchState{}
	branchRef := "refs/heads/" + strings.TrimSpace(branch)
	if strings.TrimSpace(branch) == "" {
		return state, fmt.Errorf("branch name is empty")
	}
	local, localErr := hiddenCmdContext(ctx, "git", "-C", repo, "rev-parse", "--verify", "refs/heads/"+branch).Output()
	if localErr == nil {
		state.LocalSHA = strings.TrimSpace(string(local))
	}
	remoteOut, remoteErr := hiddenCmdContext(ctx, "git", "-C", repo, "ls-remote", "--heads", remote, branchRef).Output()
	if remoteErr != nil {
		state.Status = "unknown"
		return state, remoteErr
	}
	fields := strings.Fields(string(remoteOut))
	if len(fields) > 0 {
		state.RemoteSHA = fields[0]
	}
	if localErr != nil || state.LocalSHA == "" {
		state.Status = "local_branch_missing"
	} else if state.RemoteSHA == state.LocalSHA {
		state.Status = "pushed"
	} else if state.RemoteSHA == "" {
		state.Status = "not_pushed"
	} else {
		state.Status = "remote_diverged"
	}
	return state, nil
}

func branchTipSHA(ctx context.Context, repo, branch string) string {
	out, err := hiddenCmdContext(ctx, "git", "-C", repo, "rev-parse", "--verify", "refs/heads/"+branch).Output()
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(out))
}

func restoreOriginalBranch(ctx context.Context, gitExec *git.Executor, branch string) error {
	if branch == "" || branch == "HEAD" {
		return nil
	}
	status, err := gitExec.Status(ctx)
	if err != nil {
		return err
	}
	if !status.IsClean {
		return fmt.Errorf("working tree is not clean; stayed on branch %s", branch)
	}
	return gitExec.Checkout(ctx, branch, false)
}

func savePartialPushState(server *DaemonServer, confirmed []AtomicCommitUnit, pending []AtomicCommitUnit, remaining []AtomicCommitUnit) []AtomicCommitUnit {
	server.mu.Lock()
	for _, unit := range confirmed {
		updated := false
		for index := range server.state.PushedStack {
			if server.state.PushedStack[index].ID == unit.ID {
				server.state.PushedStack[index] = unit
				updated = true
				break
			}
		}
		if !updated {
			server.state.PushedStack = append([]AtomicCommitUnit{unit}, server.state.PushedStack...)
		}
	}
	server.state.StagedAtomicStack = append(append([]AtomicCommitUnit{}, remaining...), pending...)
	pushedHunkIDs := make(map[string]bool)
	for _, unit := range confirmed {
		for _, hunk := range unit.Hunks {
			if hunk.ID != "" {
				pushedHunkIDs[hunk.ID] = true
			}
		}
	}
	if len(pushedHunkIDs) > 0 {
		left := server.state.WorkingTreeHunks[:0]
		for _, hunk := range server.state.WorkingTreeHunks {
			if !pushedHunkIDs[hunk.ID] {
				left = append(left, hunk)
			}
		}
		server.state.WorkingTreeHunks = left
	}
	server.rememberActivePushedStackLocked()
	server.saveStateLocked()
	stack := append([]AtomicCommitUnit{}, server.state.PushedStack...)
	server.mu.Unlock()
	return stack
}

func failStackPush(
	server *DaemonServer,
	w http.ResponseWriter,
	ctx context.Context,
	repo string,
	gitExec *git.Executor,
	originalBranch, remote string,
	remaining []AtomicCommitUnit,
	toPush []AtomicCommitUnit,
	index int,
	current AtomicCommitUnit,
	confirmed []AtomicCommitUnit,
	outcome, message string,
	statusCode int,
) {
	current.PushOutcome = outcome
	current.PushError = message
	switch outcome {
	case "failed":
		current.Status = "push_failed"
	case "unknown":
		current.Status = "push_unknown"
	case "pr_failed":
		current.Status = "push_pending_pr"
	}
	if current.CreatedAt == "" {
		current.CreatedAt = time.Now().UTC().Format(time.RFC3339)
	}
	pendingByID := make(map[string]AtomicCommitUnit)
	for _, unit := range toPush[index+1:] {
		pendingByID[unit.ID] = unit
	}
	pendingByID[current.ID] = current
	pending := make([]AtomicCommitUnit, 0, len(pendingByID))
	for _, unit := range toPush[index:] {
		if value, ok := pendingByID[unit.ID]; ok {
			pending = append(pending, value)
			delete(pendingByID, unit.ID)
		}
	}
	for _, unit := range pendingByID {
		pending = append(pending, unit)
	}

	restoreError := restoreOriginalBranch(ctx, gitExec, originalBranch)
	stack := savePartialPushState(server, confirmed, pending, remaining)
	failed, unknown, pendingPR := []string{}, []string{}, []string{}
	switch outcome {
	case "failed":
		failed = append(failed, current.BranchName)
	case "unknown":
		unknown = append(unknown, current.BranchName)
	case "pr_failed":
		pendingPR = append(pendingPR, current.BranchName)
	}
	pushed := make([]string, 0, len(confirmed)+1)
	for _, unit := range confirmed {
		pushed = append(pushed, unit.BranchName)
	}
	if outcome == "pr_failed" {
		pushed = append(pushed, current.BranchName)
	}
	if restoreError != nil {
		message += "; could not restore the original branch: " + restoreError.Error()
	}
	server.broadcastEvent("stack_push_partial", map[string]any{
		"pushed": pushed, "failed": failed, "unknown": unknown,
		"pendingPullRequest": pendingPR,
	})
	writeJSONResponse(w, statusCode, map[string]any{
		"ok": false, "error": message,
		"recovery": map[string]any{
			"pushed": pushed, "failed": failed, "unknown": unknown,
			"pendingPullRequest": pendingPR,
			"retryableCommitIds": idsForUnits(pending),
		},
		"state": map[string]any{"pushedStack": stack, "stagedAtomicStack": append(append([]AtomicCommitUnit{}, remaining...), pending...)},
	})
}

func idsForUnits(units []AtomicCommitUnit) []string {
	ids := make([]string, 0, len(units))
	for _, unit := range units {
		ids = append(ids, unit.ID)
	}
	return ids
}

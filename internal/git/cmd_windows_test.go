//go:build windows

package git

import (
	"os/exec"
	"testing"
)

func TestHideWindowSetsNoWindowFlags(t *testing.T) {
	cmd := exec.Command("git", "--version")
	HideWindow(cmd)
	if cmd.SysProcAttr == nil {
		t.Fatal("expected SysProcAttr to be initialized")
	}
	if !cmd.SysProcAttr.HideWindow {
		t.Fatal("expected HideWindow=true")
	}
	if cmd.SysProcAttr.CreationFlags&createNoWindowFlag == 0 {
		t.Fatalf("expected CREATE_NO_WINDOW (0x%x) in CreationFlags, got 0x%x", createNoWindowFlag, cmd.SysProcAttr.CreationFlags)
	}
}

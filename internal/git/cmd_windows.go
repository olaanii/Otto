//go:build windows

package git

import (
	"os/exec"
	"syscall"
)

const createNoWindowFlag = 0x08000000

// HideWindow configures a child process on Windows so console binaries (git, gh,
// .cmd shims) never allocate or flash a visible console window under GUI apps.
func HideWindow(cmd *exec.Cmd) {
	if cmd == nil {
		return
	}
	if cmd.SysProcAttr == nil {
		cmd.SysProcAttr = &syscall.SysProcAttr{}
	}
	cmd.SysProcAttr.HideWindow = true
	cmd.SysProcAttr.CreationFlags |= createNoWindowFlag
}

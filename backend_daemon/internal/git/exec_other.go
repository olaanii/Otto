//go:build !windows

package git

import "os/exec"

func applyHideWindow(_ *exec.Cmd) {}

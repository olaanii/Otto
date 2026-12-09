//go:build cgo

package main

import "C"
import (
	"log"
	"sync"
)

var (
	capiMu      sync.Mutex
	capiRuntime *DaemonRuntime
)

//export StartOttoDaemon
func StartOttoDaemon() C.int {
	capiMu.Lock()
	defer capiMu.Unlock()

	if capiRuntime != nil {
		return 0
	}

	rt, err := startDaemonRuntime()
	if err != nil {
		log.Printf("StartOttoDaemon error: %v", err)
		return 1
	}
	capiRuntime = rt
	return 0
}

//export StopOttoDaemon
func StopOttoDaemon() {
	capiMu.Lock()
	rt := capiRuntime
	capiRuntime = nil
	capiMu.Unlock()

	if rt != nil {
		rt.Shutdown()
	}
}

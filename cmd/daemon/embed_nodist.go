//go:build !embed_ui

package main

import "net/http"

func getDistFileSystem() http.FileSystem {
	return findDiskDistFS()
}

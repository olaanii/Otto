//go:build embed_ui

package main

import (
	"embed"
	"io/fs"
	"net/http"
)

//go:embed dist/*
var embeddedDist embed.FS

func getDistFileSystem() http.FileSystem {
	sub, err := fs.Sub(embeddedDist, "dist")
	if err == nil {
		return http.FS(sub)
	}
	return findDiskDistFS()
}

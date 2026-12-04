# Otto Windows Production-Readiness Implementation Plan

> Canonical approved execution blueprint for hardening Otto (`cmd/daemon`, `backend_daemon`, `frontend_flutter`, `ide_extension`, and root tooling) for production use on Windows PCs.

## Execution Strategy (10 Parallel Subagents in 2 Waves)
1. **Wave 1 (Foundations, Security, Git/Discovery Engines & Extension)**:
   - Agent 1 (`repo-hygiene-and-ts-fixes`): `.gitattributes`, cross-platform `package.json`, `seedData.ts`, null-safe `atomicEngine.ts`, fixture-backed `atomicEngine.test.ts`.
   - Agent 2 (`backend-auth-crypto-hardening`): Eliminate JWT signature bypass and insecure `DevMode` default in `backend_daemon/internal/auth/clerk_middleware.go`; harden loopback CORS, rate limiting, signal handling, and SSE-safe gzip middleware in `backend_daemon/internal/server/router.go`.
   - Agent 3 (`backend-git-rebase-hardening`): NUL-delimited space-safe `git status --porcelain=v2 -z` parsing in `executor.go`, directory prune/ignore in `watcher.go`, clean-worktree preflight + error propagation in `handlers_git.go`.
   - Agent 4 (`daemon-windows-discovery-and-secrets`): Windows DPAPI secret storage (`crypt32.dll`), dynamic `%LOCALAPPDATA%` / `%PATH%` CLI detection in `llm_service.go`, safe URL launching (`rundll32`) & Win32 `FindWindowW` focus in `agent_launcher.go` / `agent_handshake.go`, space-safe VS Code/Claude project decoders.
   - Agent 5 (`ide-extension-security-and-packaging`): CSP header, `escapeHtml` on `${h.filePath}`, remove raw `clerkToken` leakage, selective checkbox commit integration, compile & `.vsix` packaging in `ide_extension/`.
2. **Checkpoint 1**: Install Dart Windows packages strictly with `PUB_CACHE=D:\pub-cache` and unify Go module imports so zero logic is duplicated across `backend_daemon` and `cmd/daemon`.
3. **Wave 2 (Canonical Daemon Wiring, Flutter Windows App & Installer/CI)**:
   - Agent 6 (`canonical-daemon-git-ai-auth`): Build-tagged optional `embed dist/*`, unify `cmd/daemon` with real AST `<= 80 LOC` slicer, hunk staging/push-stack/rebase/split, real LLM providers + SSE stream, DPAPI secret store, RFC 8252 PKCE OAuth + local-first mode, rate limiter, and `%LOCALAPPDATA%\Otto\daemon.json` discovery.
   - Agent 7 (`express-dev-proxy-hardening-and-state-cleanup`): Loopback-only hardening on `server.ts`, scrub `.data/atomik-state.json`, align modal docs.
   - Agent 8 (`flutter-daemon-lifecycle-and-contracts`): Supervised `Otto.exe` lifecycle, `%LOCALAPPDATA%\Otto\daemon.json` dynamic port resolution, `tray_manager` system tray, `Ctrl+Shift+K` focus restore, and unified Dart/Go schema alignment.
   - Agent 9 (`flutter-windows-ui-rewiring`): Replace `cmd /c start` with `url_launcher`, genuine PR URL launch, Rebase `ReorderableListView`, live CLI detection UI, and scrub hardcoded personal identity fallbacks.
   - Agent 10 (`windows-runner-packaging-and-ci`): `Runner.rc` branding, single-instance Win32 mutex + URI forwarding + Job Object / flash-free launch in `main.cpp`, `scripts/build-windows.ps1`, Inno Setup `installer/otto-setup.iss`, and `.github/workflows/windows-ci.yml`.
4. **Final Verification & Atomic Commit Slicing (<= 80 LOC per commit)**:
   - Full `npm run lint`, `bun test`, `npm run build`, `go test -race ./...`, `go build`, `ide_extension` compile & `.vsix`, `flutter analyze`, `flutter test`, `flutter build windows --release`, live Windows daemon & app smoke verification.

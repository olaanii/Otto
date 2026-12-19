param([string]$WorkspacePath, [string]$Action = 'working')

$ErrorActionPreference = 'Stop'

try {
  $rawEvent = [Console]::In.ReadToEnd()
  if ([string]::IsNullOrWhiteSpace($rawEvent)) { exit 0 }
  $event = $rawEvent | ConvertFrom-Json
  $workspace = $WorkspacePath
  if ([string]::IsNullOrWhiteSpace($workspace)) { exit 0 }

  $files = @()
  if ($Action -in @('working', 'saved') -and $event.tool_name -in @('Edit', 'Write')) {
    $candidate = [string]$event.tool_input.file_path
    if (-not [string]::IsNullOrWhiteSpace($candidate)) {
      $root = [System.IO.Path]::GetFullPath($workspace)
      $workingDirectory = [System.IO.Path]::GetFullPath([string]$event.cwd)
      if ([System.IO.Path]::IsPathRooted($candidate)) {
        $target = [System.IO.Path]::GetFullPath($candidate)
      } else {
        $target = [System.IO.Path]::GetFullPath((Join-Path $workingDirectory $candidate))
      }
      $relative = [System.IO.Path]::GetRelativePath($root, $target)
      if (-not [System.IO.Path]::IsPathRooted($relative) -and
          $relative -ne '..' -and
          -not $relative.StartsWith('..' + [System.IO.Path]::DirectorySeparatorChar)) {
        $files = @($relative.Replace('\', '/'))
      }
    }
  }

  $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
  if ([string]::IsNullOrWhiteSpace($localAppData)) { exit 0 }
  $lockPath = Join-Path $localAppData 'Otto\daemon.json'
  if (-not (Test-Path -LiteralPath $lockPath -PathType Leaf)) { exit 0 }
  $lock = Get-Content -LiteralPath $lockPath -Raw | ConvertFrom-Json
  if ($lock.url -notmatch '^http://127\.0\.0\.1:[0-9]{1,5}$' -or
      $lock.nonce -notmatch '^[a-fA-F0-9]{64}$') { exit 0 }

  $body = @{
    sourceAgent = 'claude_code'
    workspacePath = $workspace
    filesTouched = $files
    agentAction = $Action
  } | ConvertTo-Json -Compress
  Invoke-RestMethod -Method Post `
    -Uri ($lock.url.TrimEnd('/') + '/api/agents/activity') `
    -Headers @{ 'X-Otto-Nonce' = $lock.nonce } `
    -ContentType 'application/json' `
    -Body $body | Out-Null
} catch {
  # Activity reporting is observational and must never interrupt Claude Code.
  exit 0
}

exit 0

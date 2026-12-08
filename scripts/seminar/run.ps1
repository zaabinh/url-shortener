[CmdletBinding()]
param(
    [ValidateRange(0, 11)][int]$Phase,
    [ValidateRange(1, 20)][int]$FromStep = 1,
    [switch]$ListSteps,
    [switch]$SourceOnly,
    [switch]$ShowDiff,
    [switch]$NonInteractive,
    [ValidatePattern('^url-shortener-[a-z0-9-]+$')][string]$ProjectName = 'url-shortener-replay',
    [ValidatePattern('^seminar(?:-[a-z0-9]+)*$')][string]$Prefix = 'seminar-replay',
    [ValidateRange(1024, 65535)][int]$HttpPort = 18080,
    [ValidateRange(1024, 65535)][int]$BackendPort = 18001,
    [ValidateRange(1024, 65535)][int]$DatabasePort = 15433
)
. "$PSScriptRoot/common.ps1"
$checkpointNames = @('00-local', '01-problem', '02-concepts', '03-image', '04-ports',
    '05-registry-db', '06-network', '07-volume', '08-compose', '09-redis', '10-architecture', '11-final')
$source = Join-Path $SeminarControllerRoot '.seminar/source'

if (-not $PSBoundParameters.ContainsKey('Phase')) {
    $available = @(Invoke-DemoCommand git @('-C', $SeminarControllerRoot, 'tag', '--list', 'seminar/*') -Capture)
    for ($i = 0; $i -lt $checkpointNames.Count; $i++) {
        $tagName = 'seminar/' + $checkpointNames[$i]
        $state = if ($available -ccontains $tagName) { 'available' } else { 'missing tag' }
        Write-Host ('{0,2}: {1} [{2}]' -f $i, $tagName, $state)
    }
    if ($ListSteps) { return }
    if ($NonInteractive) { throw 'Pass -Phase when using -NonInteractive.' }
    $selection = Read-Host 'Phase 0-11 (Q to quit)'
    if ($selection -eq 'q') { return }
    $number = 0
    if (-not [int]::TryParse($selection, [ref]$number) -or $number -lt 0 -or $number -gt 11) { throw 'Choose a phase from 0 to 11.' }
    $Phase = $number
}
$replayLock = $null
if (-not $ListSteps) {
    $stateDirectory = Split-Path $source
    New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null
    try {
        $replayLock = [IO.File]::Open((Join-Path $stateDirectory 'replay.lock'), [IO.FileMode]::OpenOrCreate,
            [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    } catch { throw 'Another replay is using this source. Finish that run before starting another phase.' }
}
try {
$name = $checkpointNames[$Phase]
$tag = "refs/tags/seminar/$name"
$phaseScript = Join-Path $PSScriptRoot "$name.ps1"
Invoke-DemoCommand git @('-C', $SeminarControllerRoot, 'rev-parse', '--verify', "$tag^{commit}")
Write-Host "CHECKPOINT: seminar/$name" -ForegroundColor Yellow
Write-Host "SOURCE: $source"
Write-Host "CONTROLLER: $SeminarControllerRoot (its HEAD is retained)"

$checkoutArgs = @('-C', $SeminarControllerRoot, 'worktree', 'add', '--detach', $source, $tag)
if (Test-Path -LiteralPath $source) {
    # Never switch an unrelated folder or discard edits in the replay worktree.
    if (-not (Test-Path -LiteralPath (Join-Path $source '.git') -PathType Leaf)) { throw "Replay folder is not a linked Git worktree: $source" }
    $commonDir = Invoke-DemoCommand git @('-C', $source, 'rev-parse', '--git-common-dir') -Capture
    if (-not [IO.Path]::IsPathRooted($commonDir)) { $commonDir = Join-Path $source $commonDir }
    $controllerGit = Invoke-DemoCommand git @('-C', $SeminarControllerRoot, 'rev-parse', '--git-common-dir') -Capture
    if (-not [IO.Path]::IsPathRooted($controllerGit)) { $controllerGit = Join-Path $SeminarControllerRoot $controllerGit }
    if ((Resolve-Path -LiteralPath $commonDir).Path -ne (Resolve-Path -LiteralPath $controllerGit).Path) { throw 'Replay worktree belongs to a different repository.' }
    $changes = @(Invoke-DemoCommand git @('-C', $source, 'status', '--porcelain') -Capture)
    if ($changes.Count -gt 0) { throw 'Replay source has edits. Commit or stash them there before changing checkpoints.' }
    $checkoutArgs = @('-C', $source, 'switch', '--detach', $tag)
}

if ($ListSteps) {
    Write-Host '[PREVIEW: checkout and demos are not executed]'
    Show-DemoCommand git $checkoutArgs
} else {
    Show-DemoCommand git $checkoutArgs
    if (-not $NonInteractive -and (Read-Host 'Enter to prepare this source snapshot (Q to stop)') -eq 'q') { return }
    if (-not (Test-Path -LiteralPath (Split-Path $source))) {
        New-Item -ItemType Directory -Path (Split-Path $source) | Out-Null
    }
    Invoke-DemoCommand git $checkoutArgs
    Invoke-DemoCommand git @('-C', $source, 'log', '-1', '--oneline', '--decorate')
    if ($Phase -gt 0) {
        $previous = 'refs/tags/seminar/' + $checkpointNames[$Phase - 1]
        Invoke-DemoCommand git @('-C', $source, 'diff', '--stat', $previous, $tag)
        if ($ShowDiff) { Invoke-DemoCommand git @('-C', $source, 'diff', $previous, $tag, '--', 'backend', 'frontend', 'compose.yaml', 'docker', '.github') }
    }
    if ($SourceOnly) { Write-Host "Source ready. Open $source to inspect this checkpoint."; return }
}

$oldSource = $env:SEMINAR_SOURCE_ROOT
$oldPort = $env:SEMINAR_HTTP_PORT
$oldOverride = $env:SEMINAR_COMPOSE_OVERRIDE
try {
    $env:SEMINAR_COMPOSE_OVERRIDE = $null
    if (-not $ListSteps) {
        $env:SEMINAR_SOURCE_ROOT = $source
        if ($Phase -ge 8) {
            # Phase 8 hardcodes port 8080. Keep the historical file intact.
            $override = Join-Path $SeminarControllerRoot '.seminar/compose.replay.yaml'
            $overrideContent = @"
services:
  frontend:
    ports: !override
      - "127.0.0.1:${HttpPort}:8080"
  backend:
    environment:
      BASE_URL: "http://localhost:$HttpPort"
      CORS_ORIGINS: "http://localhost:$HttpPort"
"@
            Write-Host "Writing replay-only port configuration: $override"
            [IO.File]::WriteAllText($override, $overrideContent, (New-Object Text.UTF8Encoding($false)))
            Show-DemoFile $override
            $env:SEMINAR_COMPOSE_OVERRIDE = $override
        }
        # Reuse local configuration without displaying its contents or replacing it.
        $localEnv = Join-Path $SeminarControllerRoot 'backend/.env'
        $replayEnv = Join-Path $source 'backend/.env'
        if ((Test-Path -LiteralPath $localEnv) -and -not (Test-Path -LiteralPath $replayEnv)) {
            Write-Host "PS> Copy-Item -LiteralPath '$localEnv' -Destination '$replayEnv'"
            Copy-Item -LiteralPath $localEnv -Destination $replayEnv
        }
    } else { $env:SEMINAR_SOURCE_ROOT = $null }
    $env:SEMINAR_HTTP_PORT = "$HttpPort"
    $childArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $phaseScript, '-FromStep', "$FromStep")
    $parameters = (Get-Command $phaseScript).Parameters
    $values = @{ ProjectName = $ProjectName; Prefix = $Prefix; BackendPort = "$BackendPort"; DatabasePort = "$DatabasePort" }
    $values.BaseUrl = if ($Phase -eq 0) { 'http://localhost:8000' } else { "http://localhost:$HttpPort" }
    foreach ($key in $values.Keys) { if ($parameters.ContainsKey($key)) { $childArgs += @("-$key", $values[$key]) } }
    if ($ListSteps) { $childArgs += '-ListSteps' }
    if ($NonInteractive) { $childArgs += '-NonInteractive' }
    $shell = (Get-Process -Id $PID).Path
    Write-Host "Demo resources: project=$ProjectName; prefix=$Prefix; HTTP=$HttpPort; backend=$BackendPort; database=$DatabasePort"
    Invoke-DemoCommand $shell $childArgs -HideCommand
} finally {
    $env:SEMINAR_SOURCE_ROOT = $oldSource
    $env:SEMINAR_HTTP_PORT = $oldPort
    $env:SEMINAR_COMPOSE_OVERRIDE = $oldOverride
}
} finally {
    if ($replayLock) { $replayLock.Dispose() }
}

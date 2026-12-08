# Real Git/worktree integration, with a disposable repository and a fake Docker command.
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/common.ps1"
$shell = (Get-Process -Id $PID).Path
$tempBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$fixture = Join-Path $tempBase ('seminar-runner-test-' + [guid]::NewGuid().ToString('N'))

function Invoke-FixtureGit {
    Invoke-DemoCommand git (@('-C', $fixture) + $args)
}
function Invoke-FixtureRunner([string[]]$RunnerArguments, [switch]$ExpectFailure) {
    $oldPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $lines = @(& $shell -NoProfile -ExecutionPolicy Bypass -File "$fixture/scripts/seminar/run.ps1" @RunnerArguments 2>&1)
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldPreference }
    if (($ExpectFailure -and $code -eq 0) -or (-not $ExpectFailure -and $code -ne 0)) {
        throw "Unexpected runner exit $code`: $($lines -join [Environment]::NewLine)"
    }
    return ($lines -join [Environment]::NewLine)
}

try {
    # Captured results stay data-only, but the presenter still sees command/output/exit.
    $transcript = @(& {
        $script:capturedProbe = @(Invoke-DemoCommand $shell @('-NoProfile', '-Command', "Write-Output 'visible result'; exit 0") -Capture)
    } 6>&1)
    Assert-Equal ($script:capturedProbe -join ',') 'visible result' 'Captured native output'
    $display = $transcript -join "`n"
    foreach ($marker in @('PS> &', '[OUTPUT]', 'visible result', '[EXIT 0]')) {
        if (-not $display.Contains($marker)) { throw "Presentation output missing: $marker" }
    }
    $stdinResult = Invoke-DemoCommand $shell @('-NoProfile', '-Command', '[Console]::In.ReadToEnd()') -InputText "SELECT 'quoted value';" -Capture
    Assert-Equal ([string]$stdinResult).Trim() "SELECT 'quoted value';" 'SQL-style stdin preserves quotes'
    $stderrResult = @(Invoke-DemoCommand $shell @('-NoProfile', '-Command', "[Console]::Error.WriteLine('stderr line'); [Console]::Error.WriteLine(); exit 0") -Capture)
    if (($stderrResult -join "`n") -notmatch 'stderr line' -or ($stderrResult -join "`n") -match 'System.Management.Automation.RemoteException') {
        throw 'Native stderr should display its text, including blank lines, without PowerShell exception type names.'
    }
    $null = Invoke-DemoCommand $shell @('-NoProfile', '-Command', 'exit 9') -AllowFailure
    Assert-Equal $LASTEXITCODE 9 'Expected failures retain their exit code'
    $failed = $false
    try { Invoke-DemoCommand $shell @('-NoProfile', '-Command', 'exit 9') }
    catch { $failed = $_.Exception.Message -like 'Command failed (exit 9)*' }
    Assert-Equal $failed $true 'Unexpected native failures stop execution'

    New-Item -ItemType Directory -Path "$fixture/scripts/seminar", "$fixture/backend" -Force | Out-Null
    Copy-Item "$PSScriptRoot/*.ps1" "$fixture/scripts/seminar/"
    Set-Content "$fixture/.gitignore" ".seminar/`n.runner-result.json"
    Set-Content "$fixture/backend/checkpoint.txt" 'local source'
    # Exercise real child-process parameter/env forwarding without running Docker.
    Set-Content "$fixture/scripts/seminar/08-compose.ps1" @'
param([int]$FromStep = 1, [switch]$ListSteps, [switch]$NonInteractive,
      [string]$ProjectName, [string]$Prefix, [string]$BaseUrl)
. "$PSScriptRoot/common.ps1"
function docker {
    $global:LASTEXITCODE = 0
    $args | ConvertTo-Json | Set-Content "$DemoRoot/.runner-result.json"
    Write-Output 'fixture compose output'
}
Invoke-DemoStep 'Fixture Compose' { Invoke-Compose config --quiet }
'@
    Invoke-FixtureGit init
    Invoke-FixtureGit config user.email seminar-test@example.invalid
    Invoke-FixtureGit config user.name 'Seminar runner test'
    Invoke-FixtureGit config commit.gpgsign false
    Invoke-FixtureGit config core.autocrlf false
    Invoke-FixtureGit add .
    Invoke-FixtureGit commit -m 'Local checkpoint fixture'
    Invoke-FixtureGit tag seminar/00-local
    Invoke-FixtureGit tag seminar/07-volume
    Set-Content "$fixture/backend/checkpoint.txt" 'compose source'
    Invoke-FixtureGit add .
    Invoke-FixtureGit commit -m 'Compose checkpoint fixture'
    Invoke-FixtureGit tag seminar/08-compose
    $controllerHead = & git -C $fixture rev-parse HEAD

    $preview = Invoke-FixtureRunner @('-Phase', '8', '-ListSteps')
    if (Test-Path "$fixture/.seminar") { throw 'Preview created replay files.' }
    if (-not $preview.Contains('[PREVIEW: checkout and demos are not executed]')) { throw 'Preview did not explain its behavior.' }
    $null = Invoke-FixtureRunner @('-Phase', '0', '-SourceOnly', '-NonInteractive')
    Assert-Equal (Get-Content "$fixture/.seminar/source/backend/checkpoint.txt") 'local source' 'Historical local source is checked out'
    $null = Invoke-FixtureRunner @('-Phase', '8', '-SourceOnly', '-ShowDiff', '-NonInteractive')
    Assert-Equal (Get-Content "$fixture/.seminar/source/backend/checkpoint.txt") 'compose source' 'Replay switches to selected checkpoint'
    Assert-Equal (& git -C $fixture rev-parse HEAD) $controllerHead 'Controller checkout is retained'

    $execution = Invoke-FixtureRunner @('-Phase', '8', '-NonInteractive', '-HttpPort', '18089')
    $composeArgs = @(Get-Content "$fixture/.seminar/source/.runner-result.json" -Raw | ConvertFrom-Json)
    foreach ($value in @('compose', 'url-shortener-replay', "$fixture/.seminar/source", "$fixture/.seminar/compose.replay.yaml")) {
        # Normalize slash style: Join-Path can use either separator on Windows.
        if (-not ($composeArgs | Where-Object { $_.Replace('\', '/') -eq $value.Replace('\', '/') })) { throw "Compose did not receive: $value" }
    }
    if (-not $execution.Contains('fixture compose output')) { throw 'Child command output was lost.' }
    if ((Get-Content "$fixture/.seminar/compose.replay.yaml" -Raw) -notmatch '127.0.0.1:18089:8080') { throw 'Historical port override was not generated.' }
    Set-Content "$fixture/.seminar/source/backend/checkpoint.txt" 'presenter edits'
    $dirty = Invoke-FixtureRunner @('-Phase', '0', '-SourceOnly', '-NonInteractive') -ExpectFailure
    if (-not $dirty.Contains('Replay source has edits')) { throw 'Dirty-worktree refusal was not explained.' }
    Assert-Equal (Get-Content "$fixture/.seminar/source/backend/checkpoint.txt") 'presenter edits' 'Dirty replay edits are preserved'
    $missing = Invoke-FixtureRunner @('-Phase', '9', '-SourceOnly', '-NonInteractive') -ExpectFailure
    if (-not $missing.Contains('Command failed')) { throw 'Missing tag did not stop execution.' }
    $noPhase = Invoke-FixtureRunner @('-NonInteractive') -ExpectFailure
    if (-not $noPhase.Contains('Pass -Phase')) { throw 'Noninteractive selection must not prompt.' }
    Write-Host 'PASS: checkpoint preview, historical checkout, source preservation, child output and Compose port configuration'
} finally {
    # Delete only the unique fixture rooted in the OS temporary directory.
    $fullFixture = [IO.Path]::GetFullPath($fixture)
    if ((Split-Path $fullFixture) -ne $tempBase.TrimEnd('\', '/') -or (Split-Path $fullFixture -Leaf) -notmatch '^seminar-runner-test-[a-f0-9]{32}$') {
        throw "Refusing cleanup outside the temporary fixture: $fullFixture"
    }
    if (Test-Path -LiteralPath $fullFixture) { Remove-Item -LiteralPath $fullFixture -Recurse -Force }
}

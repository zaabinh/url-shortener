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
    foreach ($marker in @('PS> ', '[OUTPUT]', 'visible result', '[EXIT 0]')) {
        if (-not $display.Contains($marker)) { throw "Presentation output missing: $marker" }
    }
    $plainCommand = @(Show-DemoCommand docker @('compose', 'up', '-d') 6>&1) -join "`n"
    Assert-Equal $plainCommand 'PS> docker compose up -d' 'Simple commands have no unnecessary quotes'
    function Test-DisplayedArguments { return (ConvertTo-Json -InputObject @($args) -Compress) }
    try {
        $literalArguments = @('plain', 'with space', "O'Reilly", '$HOME', 'x; Write-Output injected', '@value', 'a,b', '')
        $commandDisplay = @(Show-DemoCommand Test-DisplayedArguments $literalArguments 6>&1) -join "`n"
        $roundTrip = & ([scriptblock]::Create($commandDisplay.Substring(4)))
        Assert-Equal $roundTrip (ConvertTo-Json -InputObject $literalArguments -Compress) 'Displayed arguments preserve literal PowerShell characters'
    } finally { Remove-Item Function:Test-DisplayedArguments }
    $shortPath = @(Show-DemoCommand git @('-C', (Get-Location).Path, 'status') 6>&1) -join "`n"
    Assert-Equal $shortPath 'PS> git -C . status' 'Current-directory paths are shortened'
    $quietOutput = @(Invoke-DemoCommand $shell @('-NoProfile', '-Command', "Write-Output 'child result'; exit 0") -HideCommand 6>&1) -join "`n"
    Assert-Equal $quietOutput 'child result' 'Internal launchers retain child output without duplicate headers'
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
    Copy-Item "$SeminarControllerRoot/demo.cmd" "$fixture/demo.cmd"
    Set-Content "$fixture/.gitignore" ".seminar/`n.runner-result.json"
    Set-Content "$fixture/backend/checkpoint.txt" 'local source'

    $originalRoot = $DemoRoot
    $originalBase = $BaseUrl
    $DemoRoot = $fixture
    $BaseUrl = 'http://fixture.invalid'
    $script:httpCalls = @()
    $script:ownedReply = $false
    function Invoke-RestMethod {
        param($Method, $Uri, $WebSession, $Body, $TimeoutSec, $ContentType)
        if ($WebSession -ne $script:DemoSession) { throw 'HTTP request lost the shared browser session.' }
        $script:httpCalls += "$Method $Uri"
        if ($Uri.EndsWith('/api/urls')) {
            $reply = [pscustomobject]@{ id = '33333333-3333-4333-8333-333333333333'; short_code = 'abc' }
            if ($script:ownedReply) { $reply | Add-Member short_path '/u/12345678901234567890123456789012/abc' }
            return $reply
        }
    }
    try {
        $null = New-DemoUrl
        Assert-Equal (Get-DemoPath abc) '/abc' 'Historical API redirect path'
        Assert-Equal (Get-DemoCacheKey abc) 'url:abc' 'Historical API cache key'
        Assert-Equal $script:httpCalls.Count 1 'Historical API does not initialize an ownership session'
        New-Item -ItemType Directory "$fixture/backend/app/api" -Force | Out-Null
        Set-Content "$fixture/backend/app/api/ownership.py" '# Fixture feature marker'
        $script:ownedReply = $true
        $null = New-DemoUrl
        Assert-Equal (Get-DemoPath abc) '/u/12345678901234567890123456789012/abc' 'Current API preserves owner-scoped redirect'
        Assert-Equal (Get-DemoCacheKey abc) 'url:u/12345678901234567890123456789012/abc' 'Current API preserves owner-scoped cache key'
        Assert-Equal $script:httpCalls[1] 'Post http://fixture.invalid/api/session' 'Current API initializes cookies'
        Invoke-DemoHttp -Method Delete -Uri "$BaseUrl/api/urls/abc"
    } finally {
        Remove-Item Function:Invoke-RestMethod
        $DemoRoot = $originalRoot
        $BaseUrl = $originalBase
        Remove-Item -LiteralPath "$fixture/backend/app/api/ownership.py" -ErrorAction SilentlyContinue
    }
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
    $heldLock = [IO.File]::Open("$fixture/.seminar/replay.lock", [IO.FileMode]::Open,
        [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    try {
        $busy = Invoke-FixtureRunner @('-Phase', '0', '-SourceOnly', '-NonInteractive') -ExpectFailure
        if (-not $busy.Contains('Another replay is using this source')) { throw 'Concurrent replay did not explain its refusal.' }
        Assert-Equal (Get-Content "$fixture/.seminar/source/backend/checkpoint.txt") 'compose source' 'Concurrent replay cannot switch active source'
    } finally { $heldLock.Dispose() }
    Set-Content "$fixture/.seminar/source/backend/checkpoint.txt" 'presenter edits'
    $dirty = Invoke-FixtureRunner @('-Phase', '0', '-SourceOnly', '-NonInteractive') -ExpectFailure
    if (-not $dirty.Contains('Replay source has edits')) { throw 'Dirty-worktree refusal was not explained.' }
    Assert-Equal (Get-Content "$fixture/.seminar/source/backend/checkpoint.txt") 'presenter edits' 'Dirty replay edits are preserved'
    $missing = Invoke-FixtureRunner @('-Phase', '9', '-SourceOnly', '-NonInteractive') -ExpectFailure
    if (-not $missing.Contains('Command failed')) { throw 'Missing tag did not stop execution.' }
    $noPhase = Invoke-FixtureRunner @('-NonInteractive') -ExpectFailure
    if (-not $noPhase.Contains('Pass -Phase')) { throw 'Noninteractive selection must not prompt.' }

    # The slide controller must group phases, preserve preview, and stop on failure.
    Set-Content "$fixture/scripts/seminar/run.ps1" @'
param([int]$Phase, [switch]$ListSteps, [switch]$NonInteractive, [switch]$ShowDiff,
      [string]$ProjectName, [string]$Prefix, [int]$HttpPort, [int]$BackendPort, [int]$DatabasePort)
if ($ListSteps) { return }
if ($ProjectName -ne 'url-shortener-slides-test' -or $HttpPort -ne 18089) { exit 8 }
Add-Content "$PSScriptRoot/../../chapter-calls.txt" $Phase
if ($Phase -eq 8) { exit 7 }
'@
    $chapterArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$fixture/scripts/seminar/present.ps1",
        '-ProjectName', 'url-shortener-slides-test', '-HttpPort', '18089')
    $null = & $shell @chapterArgs -Chapter 3 -ListSteps
    Assert-Equal $LASTEXITCODE 0 'Chapter preview succeeds'
    Assert-Equal (Test-Path "$fixture/chapter-calls.txt") $false 'Chapter preview does not execute phases'
    $null = & $shell @chapterArgs -Chapter 2 -NonInteractive
    Assert-Equal $LASTEXITCODE 0 'Chapter execution succeeds'
    Assert-Equal ((Get-Content "$fixture/chapter-calls.txt") -join ',') '5,6,7' 'Network/volume demo runs at one chapter boundary'
    $oldPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $null = & $shell @chapterArgs -Chapter 3 -NonInteractive 2>&1
        $chapterExit = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldPreference }
    if ($chapterExit -eq 0) { throw 'Chapter ignored a phase failure.' }
    Assert-Equal ((Get-Content "$fixture/chapter-calls.txt") -join ',') '5,6,7,8' 'Failed phase stops the remaining chapter'
    $null = & $shell @chapterArgs -Chapter 5 -NonInteractive
    Assert-Equal $LASTEXITCODE 0 'Conclusion needs no demo'
    Assert-Equal ((Get-Content "$fixture/chapter-calls.txt") -join ',') '5,6,7,8' 'Conclusion does not execute phases'
    $null = & "$fixture/demo.cmd" 5 -NonInteractive
    Assert-Equal $LASTEXITCODE 0 'Short launcher accepts a positional chapter'
    $oldPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $null = & "$fixture/demo.cmd" 3 -NonInteractive -ProjectName url-shortener-slides-test -HttpPort 18089 2>&1
        $launcherExit = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldPreference }
    if ($launcherExit -eq 0) { throw 'Short launcher swallowed a failed chapter exit.' }
    Write-Host 'PASS: short launcher forwards options and failure exit codes'
    Write-Host 'PASS: checkpoint preview, historical checkout, source preservation, child output and Compose port configuration'
} finally {
    # Delete only the unique fixture rooted in the OS temporary directory.
    $fullFixture = [IO.Path]::GetFullPath($fixture)
    if ((Split-Path $fullFixture) -ne $tempBase.TrimEnd('\', '/') -or (Split-Path $fullFixture -Leaf) -notmatch '^seminar-runner-test-[a-f0-9]{32}$') {
        throw "Refusing cleanup outside the temporary fixture: $fullFixture"
    }
    if (Test-Path -LiteralPath $fullFixture) { Remove-Item -LiteralPath $fullFixture -Recurse -Force }
}

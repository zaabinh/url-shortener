# Shared presentation helpers. Windows PowerShell 5.1 and PowerShell 7.
$ErrorActionPreference = 'Stop'
$SeminarControllerRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$DemoRoot = $SeminarControllerRoot
if ($env:SEMINAR_SOURCE_ROOT) { $DemoRoot = (Resolve-Path -LiteralPath $env:SEMINAR_SOURCE_ROOT).Path }
$script:DemoStep = 0
$script:DemoSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
$script:DemoUrls = @{}

function Show-DemoCommand([string]$FilePath, [string[]]$CommandArguments, [string]$InputText, [string]$Suffix) {
    $tokens = @($FilePath) + @($CommandArguments)
    $directory = (Get-Location).Path.TrimEnd('\', '/')
    $formatted = @($tokens | ForEach-Object {
        $token = [string]$_
        if ($token.Equals($directory, [StringComparison]::OrdinalIgnoreCase)) { $token = '.' }
        elseif ($token.StartsWith($directory + '\', [StringComparison]::OrdinalIgnoreCase) -or
                $token.StartsWith($directory + '/', [StringComparison]::OrdinalIgnoreCase)) {
            $token = '.' + $token.Substring($directory.Length)
        }
        if ($token -cmatch '^[A-Za-z0-9_./:\\=+-]+$') { $token }
        else { "'" + $token.Replace("'", "''") + "'" }
    })
    $command = $formatted -join ' '
    if ($formatted[0].StartsWith("'")) { $command = '& ' + $command }
    if ($InputText) {
        Write-Host "@'" -ForegroundColor DarkCyan
        Write-Host $InputText
        Write-Host "'@ | $command" -ForegroundColor Cyan
    } else { Write-Host "PS> $command$Suffix" -ForegroundColor Cyan }
}

function Invoke-DemoCommand {
    param([string]$FilePath, [string[]]$CommandArguments, [string]$InputText,
          [switch]$Capture, [switch]$AllowFailure, [switch]$HideCommand)
    if (-not (Get-Command $FilePath -ErrorAction SilentlyContinue)) { throw "Command not found: $FilePath" }
    if (-not $HideCommand) {
        Show-DemoCommand $FilePath $CommandArguments $InputText
        Write-Host '[OUTPUT]' -ForegroundColor DarkCyan
    }
    $captured = New-Object 'System.Collections.Generic.List[object]'
    $seen = $false
    $oldPreference = $ErrorActionPreference
    try {
        # Native stderr is displayed too; the exit code determines success.
        $ErrorActionPreference = 'Continue'
        $global:LASTEXITCODE = 0
        $emit = {
            $line = if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message } else { [string]$_ }
            Write-Host $line
            if ($Capture) { $captured.Add($line) }
        }
        if ($PSBoundParameters.ContainsKey('InputText')) {
            $InputText | & $FilePath @CommandArguments 2>&1 | ForEach-Object { $seen = $true; & $emit }
        } else {
            & $FilePath @CommandArguments 2>&1 | ForEach-Object { $seen = $true; & $emit }
        }
        $commandExit = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldPreference }
    if (-not $HideCommand) {
        if (-not $seen) { Write-Host '(no output)' -ForegroundColor DarkGray }
        Write-Host "[EXIT $commandExit]" -ForegroundColor $(if ($commandExit -eq 0) { 'Green' } else { 'Yellow' })
    }
    if ($commandExit -ne 0 -and -not $AllowFailure) { throw "Command failed (exit $commandExit): $FilePath" }
    if ($Capture) { $captured.ToArray() }
}

function Invoke-DemoStep([string]$Title, [scriptblock]$Action) {
    $script:DemoStep++
    Write-Host ("[{0}] {1}" -f $script:DemoStep, $Title) -ForegroundColor Cyan
    if ($script:DemoStep -lt $FromStep) { Write-Host '[SKIPPED]'; return }
    if ($ListSteps) {
        Write-Host '[STEP SCRIPT]' -ForegroundColor DarkCyan
        Write-Host $Action.ToString().Trim()
        Write-Host '[PREVIEW: not executed]'
        return
    }
    if (-not $NonInteractive) {
        $answer = Read-Host 'Enter to run (Q to stop)'
        if ($answer -eq 'q') { throw 'Demo stopped by presenter. No later steps were run.' }
    }
    # Helpers display their output even when it is captured by assertions/variables.
    $null = & $Action
    Write-Host '[STEP COMPLETE]' -ForegroundColor Green
}

function Get-DemoNativeOptions([object[]]$Arguments) {
    # PowerShell parameter abbreviations would otherwise consume native -c/-a flags.
    $options = @{ Capture = $false; AllowFailure = $false; Arguments = @() }
    $index = 0
    while ($index -lt $Arguments.Count -and $Arguments[$index] -in @('-Capture', '-AllowFailure')) {
        $options[([string]$Arguments[$index]).Substring(1)] = $true
        $index++
    }
    if ($index -lt $Arguments.Count) { $options.Arguments = @($Arguments[$index..($Arguments.Count - 1)]) }
    return $options
}

function Invoke-Docker {
    $options = Get-DemoNativeOptions $args
    Invoke-DemoCommand -FilePath docker -CommandArguments $options.Arguments -Capture:$options.Capture -AllowFailure:$options.AllowFailure
}

function Invoke-Compose {
    $options = Get-DemoNativeOptions $args
    $files = @('-f', "$DemoRoot/compose.yaml")
    if ($env:SEMINAR_COMPOSE_OVERRIDE) { $files += @('-f', $env:SEMINAR_COMPOSE_OVERRIDE) }
    $composeArgs = @('compose', '--project-directory', $DemoRoot) + $files + @('-p', $ProjectName) + $options.Arguments
    Invoke-DemoCommand -FilePath docker -CommandArguments $composeArgs -Capture:$options.Capture -AllowFailure:$options.AllowFailure
}

function Show-DemoFile([string]$Path) {
    Show-DemoCommand Get-Content @('-LiteralPath', $Path)
    Write-Host '[OUTPUT]' -ForegroundColor DarkCyan
    Get-Content -LiteralPath $Path | Out-Host
}

function Invoke-DemoHttp {
    param([string]$Method = 'Get', [string]$Uri, [string]$Body, [int]$TimeoutSec = 10, [switch]$Capture)
    $httpArgs = @{ Method = $Method; Uri = $Uri; TimeoutSec = $TimeoutSec; WebSession = $script:DemoSession }
    $displayArgs = @('-Method', $Method, '-Uri', $Uri, '-TimeoutSec', "$TimeoutSec")
    if ($PSBoundParameters.ContainsKey('Body')) {
        $httpArgs.ContentType = 'application/json'; $httpArgs.Body = $Body
        $displayArgs += @('-ContentType', 'application/json', '-Body', $Body)
    }
    Show-DemoCommand Invoke-RestMethod $displayArgs -Suffix ' -WebSession $script:DemoSession'
    Write-Host '[OUTPUT]' -ForegroundColor DarkCyan
    try { $result = Invoke-RestMethod @httpArgs } catch { Write-Host $_.Exception.Message -ForegroundColor Red; throw }
    if ($null -eq $result -or $result -eq '') { Write-Host '(empty response body)' }
    else { Write-Host ($result | ConvertTo-Json -Depth 10) }
    if ($Capture) { return $result }
}

function Assert-Equal($Actual, $Expected, [string]$Message) {
    if ([string]$Actual -cne [string]$Expected) { throw "$Message (expected $Expected, got $Actual)" }
    Write-Host "PASS: $Message = $Expected" -ForegroundColor Green
}

function Get-DemoStatus([string]$Url) {
    Invoke-DemoCommand -FilePath curl.exe -CommandArguments @('--silent', '--show-error', '--max-time', '20', '--output', 'NUL', '--write-out', '%{http_code}', $Url) -Capture
}

function New-DemoUrl([int]$Seconds = 86400) {
    # Historical tags predate anonymous ownership; the current checkout needs cookies.
    if (Test-Path -LiteralPath "$DemoRoot/backend/app/api/ownership.py") {
        Invoke-DemoHttp -Method Post -Uri "$BaseUrl/api/session"
    }
    $payload = @{
        original_url = 'https://example.com/docker-seminar'
        expires_at = [DateTimeOffset]::UtcNow.AddSeconds($Seconds).ToString('o')
    } | ConvertTo-Json
    $created = Invoke-DemoHttp -Method Post -Uri "$BaseUrl/api/urls" -Body $payload -Capture
    if (-not $created.short_path) { $created | Add-Member -NotePropertyName short_path -NotePropertyValue "/$($created.short_code)" }
    $script:DemoUrls[$created.short_code] = $created
    return $created
}

function Get-DemoPath([string]$Code) {
    if (-not $script:DemoUrls.ContainsKey($Code)) { throw 'Create this demo URL in the current session first.' }
    return $script:DemoUrls[$Code].short_path
}

function Get-DemoCacheKey([string]$Code) {
    return 'url:' + (Get-DemoPath $Code).TrimStart('/')
}

function Invoke-DemoSql([string]$Sql) {
    $pgUser = Invoke-Compose -Capture exec -T postgres printenv POSTGRES_USER
    $pgDatabase = Invoke-Compose -Capture exec -T postgres printenv POSTGRES_DB
    Invoke-DemoCommand -FilePath docker -CommandArguments @('compose', '--project-directory', $DemoRoot, '-f', "$DemoRoot/compose.yaml", '-p', $ProjectName, 'exec', '-T', 'postgres', 'psql', '-v', 'ON_ERROR_STOP=1', '-U', $pgUser, '-d', $pgDatabase, '-At') -InputText $Sql -Capture
}

function Get-DemoClicks([string]$Code) {
    if ($Code -cnotmatch '^[A-Za-z0-9]{1,32}$') { throw 'Invalid short code in SQL check.' }
    $rowId = $script:DemoUrls[$Code].id
    if ($rowId -notmatch '^[a-fA-F0-9-]{36}$') { throw 'Invalid demo row ID.' }
    [int](Invoke-DemoSql "SELECT click_count FROM urls WHERE id='$rowId';")
}

function Wait-DemoRedis {
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        $pong = Invoke-Compose -Capture -AllowFailure exec -T redis redis-cli ping
        if ($LASTEXITCODE -eq 0 -and $pong -eq 'PONG') { return }
        Start-Sleep -Seconds 1
    }
    throw 'Redis did not recover within 30 seconds.'
}

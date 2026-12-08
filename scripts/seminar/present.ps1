[CmdletBinding()]
param(
    [ValidateRange(1, 5)][int]$Chapter,
    [switch]$ListSteps,
    [switch]$NonInteractive,
    [switch]$ShowDiff,
    [ValidatePattern('^url-shortener-[a-z0-9-]+$')][string]$ProjectName = 'url-shortener-replay',
    [ValidatePattern('^seminar(?:-[a-z0-9]+)*$')][string]$Prefix = 'seminar-replay',
    [ValidateRange(1024, 65535)][int]$HttpPort = 18080,
    [ValidateRange(1024, 65535)][int]$BackendPort = 18001,
    [ValidateRange(1024, 65535)][int]$DatabasePort = 15433
)
. "$PSScriptRoot/common.ps1"
$chapters = @{
    1 = @{ Title = 'Docker Fundamentals'; AfterSlide = 13; Phases = @(1, 2, 3, 4) }
    2 = @{ Title = 'Network and Volume'; AfterSlide = 18; Phases = @(5, 6, 7) }
    3 = @{ Title = 'Compose and Integration'; AfterSlide = 23; Phases = @(8, 9, 10) }
    4 = @{ Title = 'Application Demo'; AfterSlide = 24; Phases = @(11) }
    5 = @{ Title = 'Conclusion and Q&A'; AfterSlide = 30; Phases = @() }
}
if (-not $PSBoundParameters.ContainsKey('Chapter')) {
    foreach ($number in 1..5) {
        $item = $chapters[$number]
        Write-Host "Chapter $number`: $($item.Title); after slide $($item.AfterSlide); phases $($item.Phases -join ', ')"
    }
    if ($NonInteractive -and -not $ListSteps) { throw 'Choose a chapter, for example: .\demo 1 -NonInteractive.' }
    Write-Host 'Run .\demo 1 through .\demo 4 in order, only after finishing each chapter''s slides.'
    return
}
$selected = $chapters[$Chapter]
Write-Host "CHAPTER $Chapter`: $($selected.Title)" -ForegroundColor Yellow
Write-Host "Run this demo after slide $($selected.AfterSlide). Source: $SeminarControllerRoot/.seminar/source"
if ($Chapter -eq 5) { Write-Host 'No new demo. Return to slides 25-30 for the conclusion and Q&A.'; return }

$shell = (Get-Process -Id $PID).Path
foreach ($phase in $selected.Phases) {
    Write-Host "--- Historical phase $phase ---" -ForegroundColor Yellow
    $runnerArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "$PSScriptRoot/run.ps1",
        '-Phase', "$phase", '-ProjectName', $ProjectName, '-Prefix', $Prefix,
        '-HttpPort', "$HttpPort", '-BackendPort', "$BackendPort", '-DatabasePort', "$DatabasePort")
    if ($ListSteps) { $runnerArgs += '-ListSteps' }
    if ($NonInteractive) { $runnerArgs += '-NonInteractive' }
    if ($ShowDiff) { $runnerArgs += '-ShowDiff' }
    # A failed phase must stop the chapter before dependent phases are run.
    Invoke-DemoCommand $shell $runnerArgs -HideCommand
}
Write-Host "Chapter $Chapter complete. Return to the slides; start the next chapter's demo only at its end." -ForegroundColor Green

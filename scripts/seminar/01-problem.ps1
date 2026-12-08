[CmdletBinding()]
param([int]$FromStep = 1, [switch]$ListSteps, [switch]$NonInteractive)
. "$PSScriptRoot/common.ps1"

Invoke-DemoStep 'Create an empty Python environment without changing the working environment' {
    Invoke-DemoCommand python @('-m', 'venv', "$DemoRoot/.venv-empty")
}
Invoke-DemoStep 'Run Uvicorn with the empty interpreter; missing uvicorn is the expected failure' {
    $oldPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = Invoke-DemoCommand -FilePath "$DemoRoot/.venv-empty/Scripts/python.exe" -CommandArguments @('-m', 'uvicorn', 'app.main:app') -Capture -AllowFailure
        $result = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldPreference }
    if ($result -eq 0 -or "$output" -notmatch 'No module named uvicorn') {
        throw 'Expected missing uvicorn. This environment may already contain packages.'
    }
    Write-Host 'Expected failure reproduced. Explain runtime + dependency packaging with Docker.'
}

# Run from PowerShell 7 or Windows PowerShell. The password is only read by Python.
[CmdletBinding(DefaultParameterSetName='Read')]
param(
    [Parameter(Mandatory,Position=0,ParameterSetName='Read')][string]$Source,
    [Parameter(ParameterSetName='Read')][string]$OutputDirectory,
    [Parameter(ParameterSetName='Read')][string]$LibraryId,
    [Parameter(ParameterSetName='Read')][ValidateRange(0,9007199254740991)][long]$MinimumRevision,
    [Parameter(ParameterSetName='Read')][switch]$Local,
    [Parameter(Mandatory,ParameterSetName='Trial')][switch]$TestKit,
    [Parameter(ParameterSetName='Trial')][switch]$IncludeProtected
)
$ErrorActionPreference = 'Stop'
$python = $null
$prefix = @()
$choices = if ($env:OS -eq 'Windows_NT') { @('py','python','python3') } else { @('python3','python') }
foreach ($candidate in $choices) {
    $tool = Get-Command -Name $candidate -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($tool) {
        $python = $tool.Source
        if ($candidate -eq 'py') { $prefix = @('-3') }
        break
    }
}
if (-not $python) { throw 'Python 3.10 or later is required.' }
if ($TestKit) {
    $trial = Join-Path $PSScriptRoot 'verify_trial.py'
    if (-not (Test-Path -LiteralPath $trial -PathType Leaf)) { throw 'Run -TestKit from the separate example kit.' }
    $parameters = @('-B', '-X', 'utf8', $trial)
    if ($IncludeProtected) { $parameters += '--protected' }
} else {
    $inputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Source)
    $parameters = @('-B', '-X', 'utf8', (Join-Path $PSScriptRoot 'recover.py'), $inputPath)
    if ($OutputDirectory) {
        $dest = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
        $parameters += @('--output', $dest)
    }
    if ($LibraryId) { $parameters += "--expect-library=$LibraryId" }
    if ($PSBoundParameters.ContainsKey('MinimumRevision')) { $parameters += @('--min-revision', "$MinimumRevision") }
    if ($Local) { $parameters += '--local' }
}
& $python @prefix @parameters
if ($LASTEXITCODE -ne 0) { throw 'OpenMarks recovery check did not complete.' }

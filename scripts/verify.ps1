#Requires -Version 7.0
<#
.SYNOPSIS
  Quiet-on-pass verification runner for firestrip.
#>
[CmdletBinding()]
param(
    [switch]$VerboseOutput,
    [ValidateRange(1, 300)][int]$MaxErrorLines = 30
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$passedGates = [System.Collections.Generic.List[string]]::new()

function Invoke-QuietGate {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Action
    )

    $global:LASTEXITCODE = 0
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $raw = & $Action 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }

    $lines = @($raw | ForEach-Object { $_.ToString() })

    if ($code -ne 0) {
        Write-Output "[FAIL] $Name (exit $code)"
        $nonEmpty = @($lines | Where-Object { $_.Trim().Length -gt 0 })
        if ($nonEmpty.Count -gt $MaxErrorLines) {
            $skipped = $nonEmpty.Count - $MaxErrorLines
            Write-Output "... ($skipped earlier lines omitted)"
            $nonEmpty = $nonEmpty[($nonEmpty.Count - $MaxErrorLines)..($nonEmpty.Count - 1)]
        }
        foreach ($line in $nonEmpty) {
            Write-Output $line
        }
        exit $code
    }

    if ($VerboseOutput) {
        Write-Output "=== $Name ==="
        foreach ($line in $lines) {
            Write-Output $line
        }
    }

    $passedGates.Add($Name)
}

Push-Location $root
try {
    foreach ($tool in 'python') {
        if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
            Write-Output "[FAIL] $tool (not found in PATH)"
            exit 1
        }
    }
    Invoke-QuietGate 'py-syntax' {
        $code = @'
import os, py_compile, sys
skip = {'venv', '.git', '__pycache__', '.venv'}
errs = []
for r, ds, fs in os.walk('.'):
    ds[:] = [d for d in ds if d not in skip]
    for f in fs:
        if f.endswith('.py'):
            p = os.path.join(r, f)
            try:
                py_compile.compile(p, doraise=True)
            except Exception as e:
                errs.append(f'{p}: {e}')
if errs:
    print('\n'.join(errs))
    sys.exit(1)
'@
        python -c $code
    }
    $hasPyTests = @(Get-ChildItem -LiteralPath 'tests' -Filter 'test_*.py' -Recurse -ErrorAction SilentlyContinue).Count -gt 0
    python -m pytest --version 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Invoke-QuietGate 'pytest' { python -m pytest -q }
    } elseif ($hasPyTests) {
        Write-Output '[FAIL] pytest (tests exist but pytest is not installed: pip install pytest)'
        exit 1
    }
} finally {
    Pop-Location
}

$elapsed = [math]::Round($sw.Elapsed.TotalSeconds, 1)
Write-Output "[PASS] verify ($($passedGates.Count) gates, ${elapsed}s): $($passedGates -join ', ')"

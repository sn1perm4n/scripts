# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script checks a directory of PowerShell scripts to determine which ones likely require administrator rights, which already include an admin check, and which are missing #Requires -RunAsAdministrator

# Optional flags:
#     -NoConsoleOutput:    Suppress console output (requires -SaveResults)
#     -Path <PATH>:        Path to a .ps1 file or a folder (prompts if not specified)
#     -Recurse:            Include files in subdirectories
#     -SaveResults <PATH>: Save results to a text file (overwrites if file exists, with a hostname header identifying the machine the script was run from)
#     -Table:              Display results as a formatted table instead of per-script output
#     -Help / -?:          Display this help message

[CmdletBinding(PositionalBinding=$false)]
param (
	[switch]$NoConsoleOutput,
	[string]$Path,
	[switch]$Recurse,
	[string]$SaveResults,
	[switch]$Table,
	[switch]$Help
)

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName [-NoConsoleOutput] [-Path <PATH>] [-Recurse] [-SaveResults <PATH>] [-Table] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -NoConsoleOutput     Suppress console output (requires -SaveResults)" -ForegroundColor Cyan
	Write-Host "  -Path <PATH>         Path to a .ps1 file or a folder (prompts if not specified)" -ForegroundColor Cyan
	Write-Host "  -Recurse             Include files in subdirectories" -ForegroundColor Cyan
	Write-Host "  -SaveResults <PATH>  Save results to a text file (overwrites if file exists, with a hostname header identifying the machine the script was run from)" -ForegroundColor Cyan
	Write-Host "  -Table               Display results as a formatted table instead of per-script output" -ForegroundColor Cyan
	Write-Host "  -Help                Display this help message" -ForegroundColor Cyan
	Write-Host ""
	exit 0
}

# Resolve -SaveResults against the current PowerShell location, since the .NET file methods used below resolve relative paths against the process working directory instead
if ($SaveResults) {
	$SaveResults = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($SaveResults)
}

# Validate -SaveResults path if specified
if ($SaveResults) {
	$saveDir = Split-Path $SaveResults -Parent
	if ($saveDir -and -not (Test-Path $saveDir)) {
		Write-Host ""
		Write-Error "$ScriptName`: The directory for -SaveResults does not exist: '$saveDir'"
		exit 1
	}
}

# -NoConsoleOutput requires -SaveResults, since without it there's nowhere to record results
if ($NoConsoleOutput -and -not $SaveResults) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput requires -SaveResults."
	exit 1
}

# Prompt user for folder path if not specified
if (-not $Path) {
	$Path = Read-Host "`nEnter the full path to a .ps1 file or a folder containing scripts"
}
$ScriptPath = $Path

if (-not (Test-Path -LiteralPath $ScriptPath)) {
	$errorMessage = "The path '$ScriptPath' does not exist."
	if ($NoConsoleOutput) {
		try {
			[System.IO.File]::AppendAllText($SaveResults, "$errorMessage`n")
		}
		catch {
			Write-Host ""
			Write-Error $errorMessage
		}
	}
	else {
		Write-Host ""
		Write-Error $errorMessage
	}
	exit 1
}

# Command classifications
$ReadOps = 'Get-Content|Test-Path|Get-Item|Get-ChildItem|Select-String'
$WriteOps = 'New-Item|Set-Content|Add-Content|Out-File|Remove-Item|Copy-Item|Move-Item|Set-ItemProperty|Remove-ItemProperty|New-ItemProperty'
$AclOps = 'Set-Acl|Get-Acl|icacls'
$RegistryWriteOps = 'Set-ItemProperty|New-Item|Remove-Item|New-ItemProperty|Remove-ItemProperty'

$StrongAdminIndicators = @(
	'New-Service',
	'Set-Service',
	'Start-Service',
	'Stop-Service',
	'Register-ScheduledTask',
	'Enable-WindowsOptionalFeature',
	'\bdism(\.exe)?\b',
	'\bbcdedit\b',
	'\bnetsh\b',
	'\bwevtutil\b',
	'\bpnputil\b',
	'Remove-AppxPackage'
)

$Results = @()
$FileOutputLines = @("$env:COMPUTERNAME`:")

# Collect scripts (a single .ps1 file or a folder)
$scriptFiles = if ((Get-Item -LiteralPath $ScriptPath).PSIsContainer) {
	Get-ChildItem -LiteralPath $ScriptPath -Filter *.ps1 -Recurse:$Recurse
}
else {
	Get-Item -LiteralPath $ScriptPath | Where-Object { $_.Extension -eq '.ps1' }
}

$scriptFiles | Where-Object { $_.FullName -ne $PSCommandPath } | ForEach-Object {

	$content = Get-Content -LiteralPath $_.FullName -Raw
	$flags = @()

	# Detect inline admin-rights check block or #Requires -RunAsAdministrator
	$hasInlineAdminCheck =
		($content -match 'WindowsPrincipal' -and
		$content -match 'WindowsIdentity\]::GetCurrent' -and
		$content -match 'IsInRole' -and
		$content -match 'WindowsBuiltInRole\]::Administrator') -or
		($content -match '(?im)^\s*#\s*Requires\s+-RunAsAdministrator\b')

	# ProgramData analysis
	$programDataLines = ($content -split "`n") | Where-Object { $_ -match 'ProgramData' }
	$programDataContent = $programDataLines -join "`n"

	if ($programDataContent) {
		if ($programDataContent -match $AclOps) {
			$flags += 'ProgramData ACL modification'
		}
		elseif ($programDataContent -match $WriteOps) {
			$flags += 'ProgramData write operation'
		}
		elseif ($programDataContent -match $ReadOps) {
			$flags += 'ProgramData read-only access'
		}
		else {
			$flags += 'ProgramData access (unclassified)'
		}
	}

	# Registry hive analysis (HKLM/HKCR write requires admin; read does not)
	foreach ($hive in @('HKLM:', 'HKCR:')) {
		if ($content -match [regex]::Escape($hive)) {
			if ($content -match $RegistryWriteOps) {
				$flags += "Admin indicator: $hive write operation"
			}
			else {
				$flags += "$hive read-only access"
			}
		}
	}

	# Strong admin indicators
	foreach ($indicator in $StrongAdminIndicators) {
		if ($content -match $indicator) {
			$flags += "Admin indicator: $indicator"
		}
	}

	# Final verdict
	$needsAdmin =
		$flags -match 'ACL modification' -or
		$flags -match 'write operation' -or
		$flags -match 'Admin indicator'

	# Missing #Requires check
	if (
		$needsAdmin -and
		$content -notmatch '(?im)^\s*#\s*Requires\s+-RunAsAdministrator\b'
	) {
		$flags += 'Missing #Requires -RunAsAdministrator'
	}

	$Results += [PSCustomObject]@{
		Script = $_.Name
		NeedsAdmin = if ($needsAdmin) { 'Likely' } else { 'No' }
		AlreadyContainsAdminRights = if ($hasInlineAdminCheck) { 'Yes' } else { 'No' }
		Findings = if ($flags) { $flags -join '; ' } else { 'None detected' }
		FindingsArray = $flags
	}
}

# Summary counts
$totalScripts = $Results.Count
$likelyNeedsAdmin = ($Results | Where-Object { $_.NeedsAdmin -eq 'Likely' }).Count
$actionableCount = ($Results | Where-Object { $_.NeedsAdmin -eq 'Likely' -and $_.AlreadyContainsAdminRights -eq 'No' }).Count
$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] $totalScripts script(s) checked, $likelyNeedsAdmin likely need(s) admin rights, $actionableCount missing admin check."

# Display results
if (-not $NoConsoleOutput) {
	Write-Host ""

	if ($Table) {
		# Table output mode
		$Results | Sort-Object NeedsAdmin, Script |
			Format-Table Script, NeedsAdmin, AlreadyContainsAdminRights, Findings -Wrap

		if ($actionableCount -gt 0) {
			Write-Host ""
			Write-Warning $summaryLine
		}
		else {
			Write-Host $summaryLine -ForegroundColor Green
		}
	}
	else {
		# Per-script output mode
		$sorted = $Results | Sort-Object NeedsAdmin, Script
		foreach ($result in $sorted) {
			$color = if ($result.NeedsAdmin -eq 'Likely' -and $result.AlreadyContainsAdminRights -eq 'No') { 'Yellow' } else { 'Green' }

			Write-Host $result.Script -ForegroundColor $color
			Write-Host "  Needs Admin:    $($result.NeedsAdmin)" -ForegroundColor $color
			Write-Host "  Admin Check:    $($result.AlreadyContainsAdminRights)" -ForegroundColor $color

			if ($result.FindingsArray.Count -gt 1) {
				Write-Host "  Findings:" -ForegroundColor $color
				foreach ($finding in $result.FindingsArray) {
					Write-Host "    - $finding" -ForegroundColor $color
				}
			}
			else {
				Write-Host "  Findings:       $($result.Findings)" -ForegroundColor $color
			}

			Write-Host ""
		}

		if ($actionableCount -gt 0) {
			Write-Host ""
			Write-Warning $summaryLine
		}
		else {
			Write-Host $summaryLine -ForegroundColor Green
		}
	}
}

# Save results to text file if requested
if ($SaveResults) {
	foreach ($result in ($Results | Sort-Object NeedsAdmin, Script)) {
		$FileOutputLines += $result.Script
		$FileOutputLines += "  Needs Admin:    $($result.NeedsAdmin)"
		$FileOutputLines += "  Admin Check:    $($result.AlreadyContainsAdminRights)"

		if ($result.FindingsArray.Count -gt 1) {
			$FileOutputLines += "  Findings:"
			foreach ($finding in $result.FindingsArray) {
				$FileOutputLines += "    - $finding"
			}
		}
		else {
			$FileOutputLines += "  Findings:       $($result.Findings)"
		}

		$FileOutputLines += ""
	}

	while ($FileOutputLines[-1] -eq '') {
		$FileOutputLines = @($FileOutputLines | Select-Object -First ($FileOutputLines.Count - 1))
	}

	$FileOutputLines += ""
	$FileOutputLines += $summaryLine

	try {
		$outputString = ($FileOutputLines -join "`n")
		[System.IO.File]::WriteAllText($SaveResults, $outputString)
		if (-not $NoConsoleOutput) { Write-Host "`n$ScriptName`: Results saved to text file: $SaveResults" -ForegroundColor Green }
	}
	catch {
		# This warning covers a failure to write to -SaveResults itself, so there's no file left to redirect it into - it always prints to console, even with -NoConsoleOutput, since otherwise it would vanish with no record anywhere
		Write-Host ""
		Write-Warning "Could not save results to '$SaveResults': $($_.Exception.Message)"
	}
}

exit 0

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.
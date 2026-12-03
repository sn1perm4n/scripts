# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script disables Windows Recall in Windows 11

# NOTE: -RemoveFeature goes further than the policy-level disable by also disabling the Recall optional feature through DISM. It requires a restart and only applies on Copilot+ PCs where Recall is present. Run Dism /Online /Enable-Feature /FeatureName:"Recall" to reverse it.

# NOTE2: The script checks the current Recall state first and only changes what is needed, so running it again after Recall is already disabled makes no changes. "Disabled" here means DisableAIDataAnalysis is 1 and AllowRecallEnablement is 0 under HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI.

# Optional flags:
#     -Backup <PATH>:      Export the WindowsAI policy key to a .reg file before making changes (nothing is exported if the key does not exist yet or no changes are needed)
#     -NoConsoleOutput:    Suppress console output (requires -SaveResults)
#     -Preview:            Report the current Recall state and what would change without making any changes
#     -RemoveFeature:      Also disable the Recall optional feature through DISM, which goes further than the policy-level disable (requires a restart and only applies on Copilot+ PCs where Recall is present)
#     -SaveResults <PATH>: Save results to a text file (overwrites if file exists, with a hostname header identifying the machine the script was run from)
#     -Help / -?:          Display this help message

#Requires -RunAsAdministrator

[CmdletBinding(PositionalBinding=$false)]
param (
	[string]$Backup,
	[switch]$NoConsoleOutput,
	[switch]$Preview,
	[switch]$RemoveFeature,
	[string]$SaveResults,
	[switch]$Help
)

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName [-Backup <PATH>] [-NoConsoleOutput] [-Preview] [-RemoveFeature] [-SaveResults <PATH>] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -Backup <PATH>       Export the WindowsAI policy key to a .reg file before making changes (nothing is exported if the key does not exist yet or no changes are needed)" -ForegroundColor Cyan
	Write-Host "  -NoConsoleOutput     Suppress console output (requires -SaveResults)" -ForegroundColor Cyan
	Write-Host "  -Preview             Report the current Recall state and what would change without making any changes" -ForegroundColor Cyan
	Write-Host "  -RemoveFeature       Also disable the Recall optional feature through DISM, which goes further than the policy-level disable (requires a restart and only applies on Copilot+ PCs where Recall is present)" -ForegroundColor Cyan
	Write-Host "  -SaveResults <PATH>  Save results to a text file (overwrites if file exists, with a hostname header identifying the machine the script was run from)" -ForegroundColor Cyan
	Write-Host "  -Help                Display this help message" -ForegroundColor Cyan
	Write-Host ""
	exit 0
}

# Resolve -Backup and -SaveResults against the current PowerShell location, since the .NET file methods and reg.exe resolve relative paths against the process working directory instead
if ($Backup) {
	$Backup = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Backup)
}
if ($SaveResults) {
	$SaveResults = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($SaveResults)
}

# Validate -SaveResults path if specified
if ($SaveResults) {
	$saveDir = Split-Path $SaveResults -Parent
	if ($saveDir -and -not (Test-Path -LiteralPath $saveDir)) {
		Write-Host ""
		Write-Error "$ScriptName`: The directory for -SaveResults does not exist: '$saveDir'"
		exit 1
	}
}

# Validate -Backup path if specified
if ($Backup) {
	if (Test-Path -LiteralPath $Backup -PathType Container) {
		Write-Host ""
		Write-Error "$ScriptName`: -Backup must be a file path, not a folder: '$Backup'"
		exit 1
	}
	$backupDir = Split-Path $Backup -Parent
	if ($backupDir -and -not (Test-Path -LiteralPath $backupDir)) {
		Write-Host ""
		Write-Error "$ScriptName`: The directory for -Backup does not exist: '$backupDir'"
		exit 1
	}
}

if ($NoConsoleOutput -and -not $SaveResults) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput requires -SaveResults."
	exit 1
}

if ($Backup -and $Preview) {
	Write-Host ""
	Write-Warning "-Backup has no effect with -Preview."
}

$FileOutputLines = @("$env:COMPUTERNAME`:")
$hadErrors = $false
$changesMade = $false
$wouldChange = $false

if (-not $NoConsoleOutput) { Write-Host "`nChecking Windows Recall..." -ForegroundColor Cyan }

try {
	$recallPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'

	# Check the current policy values first so nothing is written if Recall is already disabled
	$currentDisableAIDataAnalysis = (Get-ItemProperty -Path $recallPath -Name "DisableAIDataAnalysis" -ErrorAction SilentlyContinue).DisableAIDataAnalysis
	$currentAllowRecallEnablement = (Get-ItemProperty -Path $recallPath -Name "AllowRecallEnablement" -ErrorAction SilentlyContinue).AllowRecallEnablement

	if ($currentDisableAIDataAnalysis -eq 1 -and $currentAllowRecallEnablement -eq 0) {
		$statusLine = "Windows Recall is already disabled."
		if (-not $NoConsoleOutput) { Write-Host $statusLine -ForegroundColor Green }
		if ($SaveResults) { $FileOutputLines += $statusLine }
		if ($Backup -and -not $Preview) {
			$statusLine = "Backup skipped: no changes are needed, so any existing backup is left untouched."
			if (-not $NoConsoleOutput) { Write-Host $statusLine }
			if ($SaveResults) { $FileOutputLines += $statusLine }
		}
	}
	elseif ($Preview) {
		$wouldChange = $true
		$statusLine = "Windows Recall would be disabled (DisableAIDataAnalysis would be set to 1 and AllowRecallEnablement to 0)."
		if (-not $NoConsoleOutput) { Write-Host $statusLine -ForegroundColor Yellow }
		if ($SaveResults) { $FileOutputLines += $statusLine }
	}
	else {
		# Export the existing policy key before changing anything, and stop if the export fails
		if ($Backup) {
			if (Test-Path -Path $recallPath) {
				reg export 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' $Backup /y | Out-Null
				if ($LASTEXITCODE -ne 0) {
					Write-Host ""
					Write-Error "$ScriptName`: Backup failed (reg.exe exit code $LASTEXITCODE), so nothing was changed."
					exit 1
				}
				$statusLine = "Backup saved to: $Backup"
			}
			else {
				$statusLine = "No existing WindowsAI policy key to back up."
			}
			if (-not $NoConsoleOutput) { Write-Host $statusLine }
			if ($SaveResults) { $FileOutputLines += $statusLine }
		}

		# Only create the key if it is missing, so an existing key is left untouched
		if (-not (Test-Path -Path $recallPath)) {
			New-Item -Path $recallPath -Force | Out-Null
		}
		New-ItemProperty -Path $recallPath -Name "DisableAIDataAnalysis" -Type DWord -Value 1 -Force | Out-Null
		New-ItemProperty -Path $recallPath -Name "AllowRecallEnablement" -Type DWord -Value 0 -Force | Out-Null
		$changesMade = $true
		$statusLine = "Windows Recall disabled."
		if (-not $NoConsoleOutput) { Write-Host $statusLine -ForegroundColor Green }
		if ($SaveResults) { $FileOutputLines += $statusLine }
	}
}
catch {
	$warningLine = "Windows Recall section failed: $($_.Exception.Message)"
	if (-not $NoConsoleOutput) {
		Write-Host ""
		Write-Warning $warningLine
	}
	if ($SaveResults) { $FileOutputLines += $warningLine }
	$hadErrors = $true
}

# OPTIONAL: Remove the Recall optional feature entirely (goes further than the policy-level disable above)
if ($RemoveFeature) {
	try {
		# Check the feature state first, since the feature only exists on Copilot+ PCs where Recall is present
		$recallFeature = $null
		$featureQueryMessage = ""
		try {
			$recallFeature = Get-WindowsOptionalFeature -Online -FeatureName "Recall" -ErrorAction Stop
		}
		catch {
			$featureQueryMessage = $_.Exception.Message
		}

		if (-not $recallFeature) {
			$featureDetail = if ($featureQueryMessage) { " ($featureQueryMessage)" } else { "" }
			$statusLine = "The Recall optional feature was not found on this system$featureDetail, so there is nothing to remove."
			if (-not $NoConsoleOutput) { Write-Host $statusLine }
		}
		elseif ($recallFeature.State -in 'Disabled', 'DisabledWithPayloadRemoved') {
			$statusLine = "The Recall optional feature is already disabled."
			if (-not $NoConsoleOutput) { Write-Host $statusLine -ForegroundColor Green }
		}
		elseif ($recallFeature.State -eq 'DisablePending') {
			$statusLine = "The Recall optional feature is already pending removal. A reboot is required."
			if (-not $NoConsoleOutput) { Write-Host $statusLine -ForegroundColor Green }
		}
		elseif ($Preview) {
			$wouldChange = $true
			$statusLine = "The Recall optional feature would be disabled through DISM."
			if (-not $NoConsoleOutput) { Write-Host $statusLine -ForegroundColor Yellow }
		}
		else {
			# DISM returns 3010 when the change succeeded but a restart is required
			Dism /Online /Disable-Feature /FeatureName:"Recall" /NoRestart | Out-Null
			if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq 3010) {
				$changesMade = $true
				$statusLine = "The Recall optional feature disabled."
				if (-not $NoConsoleOutput) { Write-Host $statusLine -ForegroundColor Green }
			}
			else {
				$statusLine = "DISM failed to disable the Recall optional feature (exit code $LASTEXITCODE)."
				if (-not $NoConsoleOutput) {
					Write-Host ""
					Write-Warning $statusLine
				}
				$hadErrors = $true
			}
		}
		if ($SaveResults) { $FileOutputLines += $statusLine }
	}
	catch {
		$warningLine = "Recall optional feature section failed: $($_.Exception.Message)"
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Warning $warningLine
		}
		if ($SaveResults) { $FileOutputLines += $warningLine }
		$hadErrors = $true
	}
}

# Summary
if ($Preview) {
	$summaryLine = if ($wouldChange) { "$ScriptName`: [$env:COMPUTERNAME] Preview complete. Changes would be made." } else { "$ScriptName`: [$env:COMPUTERNAME] Preview complete. No changes are needed." }
	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Cyan }
}
elseif ($hadErrors) {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Windows Recall disabled with errors — some settings may not have taken effect. A reboot is required."
	if (-not $NoConsoleOutput) {
		Write-Host ""
		Write-Error $summaryLine
	}
}
elseif ($changesMade) {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Windows Recall disabled successfully. A reboot is required."
	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Green }
}
else {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Windows Recall was already disabled, no changes were made."
	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Green }
}
if ($SaveResults) { $FileOutputLines += ""; $FileOutputLines += $summaryLine }

# Save results to text file if requested
if ($SaveResults) {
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

if ($hadErrors) {
	exit 1
}

exit 0

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.
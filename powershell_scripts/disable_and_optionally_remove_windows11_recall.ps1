# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script disables Windows Recall in Windows 11

# NOTE: Please read the DISM removal comment later in this script as it could directly impact you

#Requires -RunAsAdministrator

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

$hadErrors = $false
$changesMade = $false

Write-Host "`nChecking Windows Recall..." -ForegroundColor Cyan

try {
	$recallPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'

	# Check the current policy values first so nothing is written if Recall is already disabled
	$currentDisableAIDataAnalysis = (Get-ItemProperty -Path $recallPath -Name "DisableAIDataAnalysis" -ErrorAction SilentlyContinue).DisableAIDataAnalysis
	$currentAllowRecallEnablement = (Get-ItemProperty -Path $recallPath -Name "AllowRecallEnablement" -ErrorAction SilentlyContinue).AllowRecallEnablement

	if ($currentDisableAIDataAnalysis -eq 1 -and $currentAllowRecallEnablement -eq 0) {
		Write-Host "Windows Recall is already disabled." -ForegroundColor Green
	}
	else {
		# Only create the key if it is missing, so an existing key is left untouched
		if (-not (Test-Path -Path $recallPath)) {
			New-Item -Path $recallPath -Force | Out-Null
		}
		New-ItemProperty -Path $recallPath -Name "DisableAIDataAnalysis" -Type DWord -Value 1 -Force | Out-Null
		New-ItemProperty -Path $recallPath -Name "AllowRecallEnablement" -Type DWord -Value 0 -Force | Out-Null
		$changesMade = $true
		Write-Host "Windows Recall disabled." -ForegroundColor Green
	}
}
catch {
	Write-Host ""
	Write-Warning "Windows Recall section failed: $($_.Exception.Message)"
	$hadErrors = $true
}

# OPTIONAL: Remove the Recall optional feature entirely (goes further than the policy-level disable above)
# IMPORTANT: THIS REQUIRES A RESTART AND ONLY APPLIES ON COPILOT+ PCS WHERE RECALL IS PRESENT. IF YOU
# WANT TO GO BEYOND THE POLICY-LEVEL DISABLE AND REMOVE THE FEATURE'S PAYLOAD FROM THE SYSTEM, UNCOMMENT
# THE LINE BELOW. TO REVERSE, RUN: Dism /Online /Enable-Feature /FeatureName:"Recall"
# Dism /Online /Disable-Feature /FeatureName:"Recall" /NoRestart

# Summary
if ($hadErrors) {
	Write-Host ""
	Write-Error "$ScriptName`: [$env:COMPUTERNAME] Windows Recall disabled with errors — some settings may not have taken effect. A reboot is required."
	exit 1
}
else {
	if ($changesMade) {
		Write-Host "`n$ScriptName`: [$env:COMPUTERNAME] Windows Recall disabled successfully. A reboot is required." -ForegroundColor Green
	}
	else {
		Write-Host "`n$ScriptName`: [$env:COMPUTERNAME] Windows Recall was already disabled, no changes were made." -ForegroundColor Green
	}
	exit 0
}

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.
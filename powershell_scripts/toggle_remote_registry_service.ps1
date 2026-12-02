# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script enables or disables the RemoteRegistry service

# Optional flags:
#     -Disable:   Disable the RemoteRegistry service without prompting
#     -Enable:    Enable the RemoteRegistry service without prompting
#     -Preview:   Report current RemoteRegistry service status without changing anything
#     -Help / -?: Display this help message

#Requires -RunAsAdministrator

[CmdletBinding(PositionalBinding=$false)]
param (
	[switch]$Disable,
	[switch]$Enable,
	[switch]$Preview,
	[switch]$Help
)

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName [-Disable] [-Enable] [-Preview] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -Disable  Disable the RemoteRegistry service without prompting" -ForegroundColor Cyan
	Write-Host "  -Enable   Enable the RemoteRegistry service without prompting" -ForegroundColor Cyan
	Write-Host "  -Preview  Report current RemoteRegistry service status without changing anything" -ForegroundColor Cyan
	Write-Host "  -Help     Display this help message" -ForegroundColor Cyan
	Write-Host ""
	exit 0
}

$serviceName = "RemoteRegistry"

# -Enable and -Disable are mutually exclusive
if ($Enable -and $Disable) {
	Write-Host ""
	Write-Error "$ScriptName`: -Enable and -Disable are mutually exclusive."
	exit 1
}

# -Preview reports current status and bypasses the interactive menu entirely
if ($Preview) {
	$svc = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
	if (-not $svc) {
		Write-Host "Service '$serviceName' not found."
	}
	else {
		Write-Host "Service '$serviceName': StartType=$($svc.StartType), Status=$($svc.Status)"
	}
	exit 0
}

# If neither flag is passed, fall through to interactive menu
if (-not $Enable -and -not $Disable) {
	Write-Host "`n1. Enable RemoteRegistry service"
	Write-Host "2. Disable RemoteRegistry service"
	Write-Host "`nPress 1 or 2 to continue..." -ForegroundColor Cyan

	while ($true) {
		$key = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown").Character
		if ($key -eq '1' -or $key -eq '2') { break }
		Write-Host ""
		Write-Warning "Invalid input. Please press 1 or 2..."
	}

	$Enable = $key -eq '1'
	$Disable = $key -eq '2'
}

$enabling = $Enable -eq $true
$serviceChanged = $false

Write-Host "`nChecking RemoteRegistry service status..." -ForegroundColor Cyan

$svc = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if (-not $svc) {
	Write-Host ""
	Write-Warning "Service '$serviceName' not found."
	exit 0
}

if ($enabling) {
	# Enable the service (Windows default is Manual)
	if ($svc.StartType -eq 'Manual') {
		Write-Host ""
		Write-Warning "Service '$serviceName' is already enabled."
	}
	else {
		try {
			Set-Service -Name $serviceName -StartupType Manual -ErrorAction Stop
			Write-Host "`nService '$serviceName' startup type set to Manual successfully." -ForegroundColor Green
			$serviceChanged = $true
		}
		catch {
			Write-Host ""
			Write-Warning "$ScriptName`: Could not enable service '$serviceName': $($_.Exception.Message)"
		}
	}
	# Start the service
	if ($svc.Status -eq 'Running') {
		Write-Host ""
		Write-Warning "Service '$serviceName' is already running."
	}
	else {
		try {
			Start-Service -Name $serviceName -ErrorAction Stop
			Write-Host "Service '$serviceName' started successfully." -ForegroundColor Green
			$serviceChanged = $true
		}
		catch {
			Write-Host ""
			Write-Warning "$ScriptName`: Could not start service '$serviceName': $($_.Exception.Message)"
		}
	}
}
else {
	# Disable the service
	if ($svc.StartType -eq 'Disabled') {
		Write-Host ""
		Write-Warning "Service '$serviceName' is already disabled."
	}
	else {
		try {
			Set-Service -Name $serviceName -StartupType Disabled -ErrorAction Stop
			Write-Host "`nService '$serviceName' startup type set to Disabled successfully." -ForegroundColor Green
			$serviceChanged = $true
		}
		catch {
			Write-Host ""
			Write-Warning "$ScriptName`: Could not disable service '$serviceName': $($_.Exception.Message)"
		}
	}
	# Stop the service if it's currently running
	if ($svc.Status -eq 'Stopped') {
		Write-Host ""
		Write-Warning "Service '$serviceName' is already stopped."
	}
	else {
		try {
			Stop-Service -Name $serviceName -Force -ErrorAction Stop
			Write-Host "Service '$serviceName' stopped successfully." -ForegroundColor Green
			$serviceChanged = $true
		}
		catch {
			Write-Host ""
			Write-Warning "$ScriptName`: Could not stop service '$serviceName': $($_.Exception.Message)"
		}
	}
}

if ($enabling) {
	if ($serviceChanged) {
		Write-Host "`n$ScriptName`: [$env:COMPUTERNAME] RemoteRegistry service enabled and started successfully." -ForegroundColor Green
	}
	else {
		Write-Host ""
		Write-Warning "$ScriptName`: [$env:COMPUTERNAME] RemoteRegistry service was already enabled and running. No changes made."
	}
}
else {
	if ($serviceChanged) {
		Write-Host "`n$ScriptName`: [$env:COMPUTERNAME] RemoteRegistry service disabled and stopped successfully." -ForegroundColor Green
	}
	else {
		Write-Host ""
		Write-Warning "$ScriptName`: [$env:COMPUTERNAME] RemoteRegistry service was already disabled and stopped. No changes made."
	}
}

exit 0

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.
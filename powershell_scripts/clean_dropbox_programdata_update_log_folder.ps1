# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script stops Dropbox's update services/process, deletes its update log files, then relaunches Dropbox if it was running

# NOTE: This script requires elevation via #Requires -RunAsAdministrator, since stopping services requires admin rights

# NOTE2: -Force governs closing Dropbox without prompting if it's running; -DeleteAll separately governs deleting the found log files without a bulk confirmation prompt - these are two independent consent points for two independent actions

# NOTE3: Dropbox.exe is only relaunched at the end if the script itself had to stop it; if Dropbox wasn't running to begin with, it's left that way

# NOTE4: The DropboxUpdate and DropboxUpdateTaskMachineUA services are stopped (not disabled) and are not explicitly restarted, since they're expected to resume on their own per their own startup configuration; only the main Dropbox.exe client is explicitly relaunched

# NOTE5: If some log files cannot be deleted (i.e. they are owned by SYSTEM), the script takes ownership of the log folder recursively and grants Administrators full control on it, then retries once; this changes the folder's permissions and happens without a separate prompt

# NOTE6: Dropbox is only stopped once there is something to delete and the deletion is confirmed (or -DeleteAll is used), and it is relaunched through Explorer so it starts with normal user rights instead of the administrator rights of this session

# Optional flags:
#     -DeleteAll:          Delete all found log files without a confirmation prompt
#     -Force:              Automatically close Dropbox if running, without prompting
#     -NoConsoleOutput:    Suppress console output (requires -SaveResults, and either -Preview or both -Force and -DeleteAll)
#     -Preview:            Show current state and what would happen without making any changes
#     -SaveResults <PATH>: Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)
#     -Help / -?:          Display this help message

#Requires -RunAsAdministrator

[CmdletBinding(PositionalBinding=$false)]
param (
	[switch]$DeleteAll,
	[switch]$Force,
	[switch]$NoConsoleOutput,
	[switch]$Preview,
	[string]$SaveResults,
	[switch]$Help
)

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName [-DeleteAll] [-Force] [-NoConsoleOutput] [-Preview] [-SaveResults <PATH>] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -DeleteAll           Delete all found log files without a confirmation prompt" -ForegroundColor Cyan
	Write-Host "  -Force               Automatically close Dropbox if running, without prompting" -ForegroundColor Cyan
	Write-Host "  -NoConsoleOutput     Suppress console output (requires -SaveResults, and either -Preview or both -Force and -DeleteAll)" -ForegroundColor Cyan
	Write-Host "  -Preview             Show current state and what would happen without making any changes" -ForegroundColor Cyan
	Write-Host "  -SaveResults <PATH>  Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)" -ForegroundColor Cyan
	Write-Host "  -Help                Display this help message" -ForegroundColor Cyan
	Write-Host ""
	exit 0
}

# -NoConsoleOutput requires -SaveResults, and either -Preview or both -Force and -DeleteAll, since without
# those this script can still block on an interactive prompt with no visible context if output is suppressed
if ($NoConsoleOutput -and (-not $SaveResults -or -not ($Preview -or ($Force -and $DeleteAll)))) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput requires -SaveResults, and either -Preview or both -Force and -DeleteAll."
	exit 1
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

# Write the hostname as a header line the first time -SaveResults is created, so a fleet of per-machine files can be identified at a glance
if ($SaveResults -and -not (Test-Path $SaveResults)) {
	try {
		[System.IO.File]::AppendAllText($SaveResults, "$env:COMPUTERNAME`:`n")
	}
	catch {
		Write-Host ""
		Write-Warning "Could not write hostname header to '$SaveResults': $($_.Exception.Message)"
	}
}

$resultLines = @()
$hadFailure = $false

# Change this if your Dropbox log folder differs
$LogPath = "C:\ProgramData\Dropbox\Update\Log"

# Dropbox.exe is looked for in both Program Files folders (64-bit first), since the install location varies; change these if your Dropbox installation differs
$dropboxExeCandidates = @("C:\Program Files\Dropbox\Client\Dropbox.exe", "C:\Program Files (x86)\Dropbox\Client\Dropbox.exe")
$dropboxExePath = $dropboxExeCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

$updateService1 = Get-Service -Name "DropboxUpdate" -ErrorAction SilentlyContinue
$updateService2 = Get-Service -Name "DropboxUpdateTaskMachineUA" -ErrorAction SilentlyContinue
$dropboxProcess = Get-Process -Name "Dropbox" -ErrorAction SilentlyContinue
$isRunning = ($updateService1.Status -eq 'Running') -or ($updateService2.Status -eq 'Running') -or $dropboxProcess

$logFileCount = 0
$totalLogBytes = 0
if (Test-Path -LiteralPath $LogPath) {
	$logFiles = @(Get-ChildItem -LiteralPath $LogPath -Filter "DropboxUpdate.log*" -File -ErrorAction SilentlyContinue)
	$logFileCount = $logFiles.Count
	$totalLogBytes = ($logFiles | Measure-Object -Property Length -Sum).Sum
	if (-not $totalLogBytes) { $totalLogBytes = 0 }
}

if ($Preview) {
	$totalLogMB = [math]::Round($totalLogBytes / 1MB, 2)
	$totalLogGB = [math]::Round($totalLogBytes / 1GB, 2)
	$totalLogDisplay = if ($totalLogBytes -ge 1GB) { "$totalLogGB GB" }
	else { "$totalLogMB MB" }

	$runningStateLine = if ($isRunning -and $logFileCount -gt 0) { "Dropbox update services/process are currently active and would be stopped." } elseif ($isRunning) { "Dropbox update services/process are currently active but would be left running, since there are no log files to delete." } else { "Dropbox update services/process are not currently active." }
	$logCountLine = "$logFileCount matching log file(s) found in '$LogPath' ($totalLogDisplay)."
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Preview complete. $runningStateLine $logCountLine No changes were made."

	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
	$resultLines += $summaryLine

	if ($SaveResults) {
		try {
			$content = ($resultLines -join "`n") + "`n"
			[System.IO.File]::AppendAllText($SaveResults, $content)
			if (-not $NoConsoleOutput) { Write-Host "`n$ScriptName`: Results saved to text file: $SaveResults" -ForegroundColor Green }
		}
		catch {
			Write-Host ""
			Write-Warning "Could not save results to '$SaveResults': $($_.Exception.Message)"
		}
	}

	exit 0
}

$wasDropboxProcessRunning = $false
$proceedWithDelete = $true

if ($logFileCount -eq 0) {
	$proceedWithDelete = $false
	$deleteSummaryLine = "$ScriptName`: [$env:COMPUTERNAME] No log files found to delete."
	if (-not $NoConsoleOutput) { Write-Host "`n$deleteSummaryLine" -ForegroundColor Green }
	$resultLines += $deleteSummaryLine
}
elseif (-not $DeleteAll) {
	$response = Read-Host "`nFound $logFileCount log file(s) in '$LogPath'. Delete them now? (Y/N)"
	if ($response -notmatch '^[Yy]$') {
		$proceedWithDelete = $false
		$deleteSummaryLine = "$ScriptName`: [$env:COMPUTERNAME] Deletion skipped by user. $logFileCount log file(s) left in place."
		if (-not $NoConsoleOutput) { Write-Host "`n$deleteSummaryLine" -ForegroundColor Yellow }
		$resultLines += $deleteSummaryLine
	}
}

# Prompt before stopping Dropbox's services/process, unless -Force was specified
if ($proceedWithDelete -and $isRunning -and -not $Force) {
	$response = Read-Host "`nDropbox update services/process are currently active. Stop them now to proceed? (Y/N)"
	if ($response -notmatch '^[Yy]$') {
		$proceedWithDelete = $false
		$hadFailure = $true
		$abortLine = "$ScriptName`: [$env:COMPUTERNAME] Aborted: Dropbox update services/process must be stopped to clean the log folder."
		Write-Host ""
		Write-Error $abortLine
		$resultLines += $abortLine
	}
}

if ($proceedWithDelete) {
	# Captured before stopping, since this determines whether Dropbox gets relaunched at the end - see NOTE3 above
	$wasDropboxProcessRunning = [bool]$dropboxProcess

	if (-not $NoConsoleOutput) { Write-Host "`nStopping Dropbox update services and processes..." -ForegroundColor Cyan }
	Stop-Service -Name "DropboxUpdate" -ErrorAction SilentlyContinue
	Stop-Service -Name "DropboxUpdateTaskMachineUA" -ErrorAction SilentlyContinue
	Get-Process -Name "DropboxUpdate", "Dropbox" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
	Start-Sleep -Seconds 2

	if (-not $NoConsoleOutput) { Write-Host "`nDeleting $logFileCount log file(s)..." -ForegroundColor Cyan }
	Get-ChildItem -LiteralPath $LogPath -Filter "DropboxUpdate.log*" -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue -ErrorVariable removeErrors

	$remainingFiles = @(Get-ChildItem -LiteralPath $LogPath -Filter "DropboxUpdate.log*" -File -ErrorAction SilentlyContinue)
	$remainingCount = $remainingFiles.Count

	# A remaining access-denied failure usually means the files are owned by SYSTEM (DropboxUpdate's service account) with an ACL that doesn't grant Administrators delete rights, even when elevated - -Force only overrides read-only/hidden attributes, not ACL permissions. Retry once after taking ownership and granting Administrators full control, using the well-known SID (S-1-5-32-544) rather than the localized group name, which avoids breaking on non-English Windows installs.
	if ($remainingCount -gt 0) {
		if (-not $NoConsoleOutput) { Write-Host "`n$remainingCount file(s) remain; taking ownership and granting permissions, then retrying..." -ForegroundColor Yellow }
		takeown.exe /F $LogPath /A /R /D Y *>$null
		$takeownExit = $LASTEXITCODE
		icacls.exe $LogPath /grant *S-1-5-32-544:F /T /C /Q *>$null
		$icaclsExit = $LASTEXITCODE

		Get-ChildItem -LiteralPath $LogPath -Filter "DropboxUpdate.log*" -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue -ErrorVariable removeErrors
		$remainingFiles = @(Get-ChildItem -LiteralPath $LogPath -Filter "DropboxUpdate.log*" -File -ErrorAction SilentlyContinue)
		$remainingCount = $remainingFiles.Count
	}

	$remainingBytes = ($remainingFiles | Measure-Object -Property Length -Sum).Sum
	if (-not $remainingBytes) { $remainingBytes = 0 }

	$deletedCount = $logFileCount - $remainingCount
	$freedBytes = $totalLogBytes - $remainingBytes
	$freedMB = [math]::Round($freedBytes / 1MB, 2)
	$freedGB = [math]::Round($freedBytes / 1GB, 2)
	$freedDisplay = if ($freedBytes -ge 1GB) { "$freedGB GB" }
	else { "$freedMB MB" }

	if ($remainingCount -eq 0) {
		$deleteSummaryLine = "$ScriptName`: [$env:COMPUTERNAME] All $deletedCount log file(s) deleted successfully ($freedDisplay freed)."
		if (-not $NoConsoleOutput) { Write-Host "`n$deleteSummaryLine" -ForegroundColor Green }
	}
	else {
		$hadFailure = $true
		$firstErrorMessage = if ($removeErrors) { $removeErrors[0].Exception.Message } else { "Unknown error" }
		$permissionNote = if ($takeownExit -ne 0 -or $icaclsExit -ne 0) { " Permission fix failed (takeown exit code $takeownExit, icacls exit code $icaclsExit)." } else { "" }
		$deleteSummaryLine = "$ScriptName`: [$env:COMPUTERNAME] $deletedCount of $logFileCount log file(s) deleted ($freedDisplay freed); $remainingCount remain. First error: $firstErrorMessage$permissionNote"
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Warning $deleteSummaryLine
		}
	}
	$resultLines += $deleteSummaryLine
}

# Only relaunch Dropbox if this script was the one that stopped it - see NOTE3 above
if ($wasDropboxProcessRunning) {
	if (-not $NoConsoleOutput) { Write-Host "`nRestarting Dropbox client..." -ForegroundColor Cyan }

	if ($dropboxExePath) {
		try {
			# Relaunch Dropbox through Explorer, since Start-Process from this elevated session would start it as administrator; Explorer starts it with the normal user rights instead (this drops the /home argument, so Dropbox simply starts in the tray)
			Start-Process -FilePath "explorer.exe" -ArgumentList "`"$dropboxExePath`"" -ErrorAction Stop

			# Explorer returns immediately, so wait up to 10 seconds for Dropbox to actually appear
			$dropboxStarted = $false
			for ($i = 0; $i -lt 10 -and -not $dropboxStarted; $i++) {
				Start-Sleep -Seconds 1
				$dropboxStarted = [bool](Get-Process -Name "Dropbox" -ErrorAction SilentlyContinue)
			}

			if ($dropboxStarted) {
				$restartSummaryLine = "$ScriptName`: [$env:COMPUTERNAME] Dropbox client restarted."
				if (-not $NoConsoleOutput) { Write-Host $restartSummaryLine -ForegroundColor Green }
			}
			else {
				$restartSummaryLine = "$ScriptName`: [$env:COMPUTERNAME] Dropbox client was launched but did not appear within 10 seconds."
				if (-not $NoConsoleOutput) {
					Write-Host ""
					Write-Warning $restartSummaryLine
				}
			}
		}
		catch {
			$restartSummaryLine = "$ScriptName`: [$env:COMPUTERNAME] Could not restart Dropbox client: $($_.Exception.Message)"
			if (-not $NoConsoleOutput) {
				Write-Host ""
				Write-Warning $restartSummaryLine
			}
		}
	}
	else {
		$restartSummaryLine = "$ScriptName`: [$env:COMPUTERNAME] Dropbox client executable not found in: $($dropboxExeCandidates -join ', ')"
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Warning $restartSummaryLine
		}
	}
	$resultLines += $restartSummaryLine
}

if ($resultLines.Count -eq 0) {
	$resultLines += "$ScriptName`: [$env:COMPUTERNAME] No changes were made."
}

# Save results
if ($SaveResults) {
	try {
		$content = ($resultLines -join "`n") + "`n"
		[System.IO.File]::AppendAllText($SaveResults, $content)
		if (-not $NoConsoleOutput) { Write-Host "`n$ScriptName`: Results saved to text file: $SaveResults" -ForegroundColor Green }
	}
	catch {
		# This warning covers a failure to write to -SaveResults itself, so there's no file left to redirect it into - it always prints to console, even with -NoConsoleOutput, since otherwise it would vanish with no record anywhere
		Write-Host ""
		Write-Warning "Could not save results to '$SaveResults': $($_.Exception.Message)"
	}
}

if ($hadFailure) { exit 1 }

exit 0

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.

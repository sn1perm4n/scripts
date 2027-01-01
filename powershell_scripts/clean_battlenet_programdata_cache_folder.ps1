# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script deletes the contents of a specific folder:
# C:\ProgramData\Blizzard Entertainment\Battle.net\Cache

# NOTE: If Battle.net or its Agent is still running, the script asks whether to close it before deleting, since a running app can keep files open in a previous versioned folder or in the Cache; answering N skips the deletion, and -Force closes it without asking (with -NoConsoleOutput there is no way to ask, so the deletion is skipped unless -Force is specified)

# Optional flags:
#     -DeleteAll:          Automatically delete without prompting
#     -Force:              Automatically close Battle.net without prompting if it is running
#     -NoConsoleOutput:    Suppress console output (requires -SaveResults and -DeleteAll)
#     -Preview:            Show what would be deleted without making any changes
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
	Write-Host "  -DeleteAll           Automatically delete without prompting" -ForegroundColor Cyan
	Write-Host "  -Force               Automatically close Battle.net without prompting if it is running" -ForegroundColor Cyan
	Write-Host "  -NoConsoleOutput     Suppress console output (requires -SaveResults and -DeleteAll)" -ForegroundColor Cyan
	Write-Host "  -Preview             Show what would be deleted without making any changes" -ForegroundColor Cyan
	Write-Host "  -SaveResults <PATH>  Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)" -ForegroundColor Cyan
	Write-Host "  -Help                Display this help message" -ForegroundColor Cyan
	Write-Host ""
	exit 0
}

# -NoConsoleOutput requires -SaveResults and -DeleteAll, since without -DeleteAll this script
# can still block on an interactive prompt with no visible context if output is suppressed
if ($NoConsoleOutput -and (-not $SaveResults -or -not $DeleteAll)) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput requires -SaveResults and -DeleteAll."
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
$failedCount = 0

# Specify the directory to process
$battlenetCacheFolder = 'C:\ProgramData\Blizzard Entertainment\Battle.net\Cache'

# Battle.net is the app that uses this folder, so it is the one to close first if it is running
$appDisplayName = 'Battle.net'

# A process counts as Battle.net if it was started from inside either of its program folders
$appPathPrefixes = @('C:\ProgramData\Battle.net\', 'C:\Program Files (x86)\Battle.net\')
$isInAppFolder = { $p = $_.Path; $p -and ($appPathPrefixes | Where-Object { $p.StartsWith($_, [System.StringComparison]::OrdinalIgnoreCase) }) }

if (-not $NoConsoleOutput) { Write-Host "`nChecking '$battlenetCacheFolder'..." -ForegroundColor Cyan }

# Check if the directory exists
if (-not (Test-Path -LiteralPath $battlenetCacheFolder)) {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] The directory '$battlenetCacheFolder' does not exist."
	if (-not $NoConsoleOutput) {
		Write-Host ""
		Write-Warning $summaryLine
	}
	$resultLines += $summaryLine
}
else {
	# Check if the directory has any items
	$items = @(Get-ChildItem -LiteralPath $battlenetCacheFolder -Force)

	# Guard clause that activates and exits if the directory is empty
	if ($items.Count -eq 0) {
		$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] The directory '$battlenetCacheFolder' exists but is empty."
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Warning $summaryLine
		}
		$resultLines += $summaryLine
	}
	else {
		# Calculate size before deletion
		$items = @($items | ForEach-Object {
			if ($_.PSIsContainer) { $itemSize = (Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum }
			else { $itemSize = $_.Length }
			if (-not $itemSize) { $itemSize = 0 }
			[PSCustomObject]@{
				FullName = $_.FullName
				Size = $itemSize
			}
		})
		$bytesToFree = ($items | Measure-Object -Property Size -Sum).Sum
		if (-not $bytesToFree) { $bytesToFree = 0 }
		$freeMB = [math]::Round($bytesToFree / 1MB, 2)
		$freeGB = [math]::Round($bytesToFree / 1GB, 2)
		$freeDisplay = if ($bytesToFree -ge 1GB) { "$freeGB GB" }
		else { "$freeMB MB" }

		if ($Preview) {
			# -Preview simulates answering Y (or using -Force), so it only reports that the app would be closed and still shows everything that would be deleted
			$runningNote = ''
			$runningState = ''
			if (@(Get-Process -ErrorAction SilentlyContinue | Where-Object -FilterScript $isInAppFolder).Count -gt 0) {
				$runningState = if ($Force) { 'would be closed first' } else { 'would prompt to close it first' }
				$runningNote = "$appDisplayName is running ($runningState). "
			}

			# The console gets a readable multi-line breakdown; $summaryLine stays a single compact line for -SaveResults, matching every other script's one-line-per-log-entry convention
			$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Preview complete. Would delete $($items.Count) item(s) ($freeDisplay). $($runningNote)No changes were made."
			if (-not $NoConsoleOutput) {
				Write-Host "`nPreview complete:" -ForegroundColor Yellow
				if ($runningState) { Write-Host "  Note:   $appDisplayName is running ($runningState)" -ForegroundColor Yellow }
				Write-Host "  Delete: $($items.Count) item(s):" -ForegroundColor Yellow
				# Output what will be deleted
				$items | ForEach-Object { Write-Host " - $($_.FullName)" }
				Write-Host "  Total:  $freeDisplay" -ForegroundColor Yellow
			}
			$resultLines += $summaryLine
		}
		else {
			$proceedWithDelete = $true
			if (-not $DeleteAll) {
				if (-not $NoConsoleOutput) {
					Write-Host "`nFound the following items:" -ForegroundColor Cyan
					$items | ForEach-Object { Write-Host " - $($_.FullName)" }
				}
				$response = Read-Host "`nDelete them now? (Y/N)"
				if ($response -notmatch '^[Yy]$') {
					$proceedWithDelete = $false
					$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Deletion skipped by user."
					if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
					$resultLines += $summaryLine
				}
			}

			# Close the app first if it is running, since a running app can keep files open in this folder and block their deletion
			if ($proceedWithDelete) {
				$runningProcesses = @(Get-Process -ErrorAction SilentlyContinue | Where-Object -FilterScript $isInAppFolder)
				if ($runningProcesses.Count -gt 0) {
					$skipReason = $null
					if (-not $Force) {
						if ($NoConsoleOutput) {
							# There is no way to ask with console output suppressed, so the deletion is skipped instead of closing the app
							$skipReason = "still running, use -Force to close it automatically"
						}
						else {
							$response = Read-Host "`n'$appDisplayName' is still running. Close it now? (Y/N)"
							if ($response -notmatch '^[Yy]$') { $skipReason = "not closed" }
						}
					}

					if (-not $skipReason) {
						$runningProcesses | Stop-Process -Force -ErrorAction SilentlyContinue
						# Give Windows a moment to release the file handles of the closed processes
						Start-Sleep -Seconds 2
						if (@(Get-Process -ErrorAction SilentlyContinue | Where-Object -FilterScript $isInAppFolder).Count -gt 0) {
							$skipReason = "could not be closed"
							$failedCount++
						}
						else {
							$closedLine = "Closed: $appDisplayName"
							if (-not $NoConsoleOutput) { Write-Host "`n$closedLine" -ForegroundColor Yellow }
							$resultLines += "$ScriptName`: [$env:COMPUTERNAME] $closedLine"
						}
					}

					if ($skipReason) {
						$proceedWithDelete = $false
						$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Deletion skipped: '$appDisplayName' ($skipReason)."
						if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
						$resultLines += $summaryLine
					}
				}
			}
			if ($proceedWithDelete) {
				$totalBytesFreed = 0
				$deletedCount = 0

				# Output what will be deleted
				if ($DeleteAll -and -not $NoConsoleOutput) {
					Write-Host "`nDeleting the following items:" -ForegroundColor Cyan
					$items | ForEach-Object { Write-Host " - $($_.FullName)" }
				}

				# Delete all files and folders within the directory
				# Each item gets its own try/catch, so one item that cannot be deleted (i.e. a locked file) is counted as a failure and the script moves on to the next item
				foreach ($item in $items) {
					try {
						Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
						$totalBytesFreed += $item.Size
						$deletedCount++
					}
					catch {
						$failedCount++
						$errorLine = "Could not delete $($item.FullName): $($_.Exception.Message)"
						if (-not $NoConsoleOutput) {
							Write-Host ""
							Write-Warning $errorLine
						}
						$resultLines += $errorLine
					}
				}

				# Summary
				$totalFreedMB = [math]::Round($totalBytesFreed / 1MB, 2)
				$totalFreedGB = [math]::Round($totalBytesFreed / 1GB, 2)
				$freedDisplay = if ($totalBytesFreed -ge 1GB) { "$totalFreedGB GB" }
				else { "$totalFreedMB MB" }
				$failedNote = if ($failedCount -gt 0) { ", $failedCount failure(s)" } else { '' }
				$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Cleanup complete, $freedDisplay freed$failedNote."
				if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Green }
				$resultLines += $summaryLine
			}
		}
	}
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

# Exit with an error code if any item could not be deleted or the app could not be closed
if ($failedCount -gt 0) {
	exit 1
}

exit 0

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.

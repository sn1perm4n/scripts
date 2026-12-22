# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script cleans a specific folder: it searches for subfolders that start with the characters "app-" and keeps the one with the highest number, and/or deletes all *.log files in the folder (see -Target):
# $env:LOCALAPPDATA\Discord (resolves to C:\Users\<username>\AppData\Local\Discord)

# NOTE: If Discord is still running, the script asks whether to close it before deleting, since a running app can keep files open in a previous app-* folder; answering N skips the deletion, and -Force closes it without asking (with -NoConsoleOutput there is no way to ask, so the deletion is skipped unless -Force is specified); Discord is only closed when old app-* folders are being deleted, i.e. not with -Target Logs

# Optional flags:
#     -DeleteAll:                   Automatically delete without prompting
#     -Force:                       Automatically close Discord without prompting if it is running
#     -NoConsoleOutput:             Suppress console output (requires -SaveResults and -DeleteAll)
#     -Preview:                     Show what would be deleted without making any changes
#     -SaveResults <PATH>:          Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)
#     -Target <Versions|Logs|Both>: Which items to clean: Versions (old app-* folders), Logs (*.log files), or Both (default: Versions)
#     -Help / -?:                   Display this help message

[CmdletBinding(PositionalBinding=$false)]
param (
	[switch]$DeleteAll,
	[switch]$Force,
	[switch]$NoConsoleOutput,
	[switch]$Preview,
	[string]$SaveResults,
	[ValidateSet('Versions', 'Logs', 'Both')]
	[string]$Target = 'Versions',
	[switch]$Help
)

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName [-DeleteAll] [-Force] [-NoConsoleOutput] [-Preview] [-SaveResults <PATH>] [-Target <Versions|Logs|Both>] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -DeleteAll                    Automatically delete without prompting" -ForegroundColor Cyan
	Write-Host "  -Force                        Automatically close Discord without prompting if it is running" -ForegroundColor Cyan
	Write-Host "  -NoConsoleOutput              Suppress console output (requires -SaveResults and -DeleteAll)" -ForegroundColor Cyan
	Write-Host "  -Preview                      Show what would be deleted without making any changes" -ForegroundColor Cyan
	Write-Host "  -SaveResults <PATH>           Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)" -ForegroundColor Cyan
	Write-Host "  -Target <Versions|Logs|Both>  Which items to clean: Versions (old app-* folders), Logs (*.log files), or Both (default: Versions)" -ForegroundColor Cyan
	Write-Host "  -Help                         Display this help message" -ForegroundColor Cyan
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

# Specify the target directory
$appdataLocalDiscordFolder = "$env:LOCALAPPDATA\Discord"

# Discord is the app that uses this folder, so it is the one to close first if it is running
$appDisplayName = 'Discord'

# Check whether Discord is still running (i.e. any process started from inside its folder), since a running app can keep files open in a previous app-* folder and block its deletion
$appPathPrefix = "$($appdataLocalDiscordFolder)\"
$isInAppFolder = { $_.Path -and $_.Path.StartsWith($appPathPrefix, [System.StringComparison]::OrdinalIgnoreCase) }

if (-not $NoConsoleOutput) { Write-Host "`nChecking '$appdataLocalDiscordFolder'..." -ForegroundColor Cyan }

# Check if the directory exists
if (-not (Test-Path -LiteralPath $appdataLocalDiscordFolder)) {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] The directory '$appdataLocalDiscordFolder' does not exist."
	if (-not $NoConsoleOutput) {
		Write-Host ""
		Write-Warning $summaryLine
	}
	$resultLines += $summaryLine
}
else {
	$deleteItems = @()
	$keep = $null

	if ($Target -eq 'Versions' -or $Target -eq 'Both') {
		# Get all directories starting with "app-"
		$appDirs = @(Get-ChildItem -LiteralPath $appdataLocalDiscordFolder -Directory -Force | Where-Object { $_.Name -like 'app-*' })

		# Extract numeric part and sort
		$appNumbers = @($appDirs | ForEach-Object {
			$name = $_.Name
			$path = $_.FullName
			$parsedVersion = $null
			if ($name -match '^app-(\d+(?:\.\d+)*)$' -and [version]::TryParse($matches[1], [ref]$parsedVersion)) {
				[PSCustomObject]@{
					Name = $name
					Path = $path
					Version = $parsedVersion
				}
			}
		} | Sort-Object Version -Descending)

		# Guard clause that activates and exits if there's only 0 or 1 "app-" folder
		if ($appNumbers.Count -le 1) {
			$fewLine = "$ScriptName`: [$env:COMPUTERNAME] Only $($appNumbers.Count) 'app-' folder found, nothing to delete."
			if (-not $NoConsoleOutput) {
				Write-Host ""
				Write-Warning $fewLine
			}
			$resultLines += $fewLine
		}
		else {
			# Keep the highest "app-" version
			$keep = $appNumbers | Select-Object -First 1

			# Calculate and delete all other "app-" versions
			foreach ($older in @($appNumbers | Where-Object { $_.Path -ne $keep.Path })) {
				$folderSize = (Get-ChildItem -LiteralPath $older.Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
				if (-not $folderSize) { $folderSize = 0 }
				$deleteItems += [PSCustomObject]@{
					Name = $older.Name
					Path = $older.Path
					Size = $folderSize
					Kind = 'folder'
				}
			}
		}
	}

	if ($Target -eq 'Logs' -or $Target -eq 'Both') {
		# Get all *.log files in the specified directory
		$logFiles = @(Get-ChildItem -LiteralPath $appdataLocalDiscordFolder -Filter *.log -File -Force)

		# Guard clause that activates and exits if no .log files are found
		if ($logFiles.Count -eq 0) {
			$noLogsLine = "$ScriptName`: [$env:COMPUTERNAME] No .log files exist in '$appdataLocalDiscordFolder'."
			if (-not $NoConsoleOutput) {
				Write-Host ""
				Write-Warning $noLogsLine
			}
			$resultLines += $noLogsLine
		}
		else {
			# Calculate size before deletion
			foreach ($log in $logFiles) {
				$deleteItems += [PSCustomObject]@{
					Name = $log.Name
					Path = $log.FullName
					Size = $log.Length
					Kind = 'log'
				}
			}
		}
	}

	$deleteFolders = @($deleteItems | Where-Object { $_.Kind -eq 'folder' })
	$deleteLogs = @($deleteItems | Where-Object { $_.Kind -eq 'log' })

	if ($deleteItems.Count -eq 0) {
		$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Nothing to delete."
		if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
		$resultLines += $summaryLine
	}
	else {
		$bytesToFree = ($deleteItems | Measure-Object -Property Size -Sum).Sum
		if (-not $bytesToFree) { $bytesToFree = 0 }
		$folderNames = ($deleteFolders | ForEach-Object { $_.Name }) -join ', '

		if ($Preview) {
			$freeMB = [math]::Round($bytesToFree / 1MB, 2)
			$freeGB = [math]::Round($bytesToFree / 1GB, 2)
			$freeDisplay = if ($bytesToFree -ge 1GB) { "$freeGB GB" }
			else { "$freeMB MB" }

			# -Preview simulates answering Y (or using -Force), so it only reports that the app would be closed and still shows everything that would be deleted
			$runningNote = ''
			$runningState = ''
			if ($deleteFolders.Count -gt 0 -and @(Get-Process -ErrorAction SilentlyContinue | Where-Object -FilterScript $isInAppFolder).Count -gt 0) {
				$runningState = if ($Force) { 'would be closed first' } else { 'would prompt to close it first' }
				$runningNote = "$appDisplayName is running ($runningState). "
			}

			# The console gets a readable multi-line breakdown; $summaryLine stays a single compact line for -SaveResults, matching every other script's one-line-per-log-entry convention
			$keepNote = if ($keep) { "Would keep: $($keep.Name). " } else { '' }
			$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Preview complete. $($keepNote)Would delete $($deleteItems.Count) item(s) ($($deleteFolders.Count) folder(s), $($deleteLogs.Count) log file(s)), freeing $freeDisplay. $($runningNote)No changes were made."
			if (-not $NoConsoleOutput) {
				Write-Host "`nPreview complete:" -ForegroundColor Yellow
				if ($keep) { Write-Host "  Keep:   $($keep.Name)" -ForegroundColor Yellow }
				if ($deleteFolders.Count -gt 0) { Write-Host "  Delete: $($deleteFolders.Count) folder(s): $folderNames" -ForegroundColor Yellow }
				if ($deleteLogs.Count -gt 0) { Write-Host "  Logs:   $($deleteLogs.Count) .log file(s)" -ForegroundColor Yellow }
				if ($runningState) { Write-Host "  Note:   $appDisplayName is running ($runningState)" -ForegroundColor Yellow }
				Write-Host "  Total:  $freeDisplay" -ForegroundColor Yellow
			}
			$resultLines += $summaryLine
		}
		else {
			if ($keep -and -not $NoConsoleOutput) { Write-Host "`nKeeping folder: $($keep.Name)" -ForegroundColor Green }

			$proceedWithDelete = $true
			if (-not $DeleteAll) {
				if (-not $NoConsoleOutput) {
					if ($deleteFolders.Count -gt 0) { Write-Host "`nFound: $($deleteFolders.Count) folder(s): $folderNames" -ForegroundColor Cyan }
					if ($deleteLogs.Count -gt 0) { Write-Host "Found: $($deleteLogs.Count) .log file(s)" -ForegroundColor Cyan }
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
			if ($proceedWithDelete -and $deleteFolders.Count -gt 0) {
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
				$deletedFolders = 0
				$deletedLogs = 0

				# Delete each log file
				# Each item gets its own try/catch, so one item that cannot be deleted (i.e. a locked file) is counted as a failure and the script moves on to the next item
				foreach ($item in $deleteItems) {
					try {
						if (-not $NoConsoleOutput) {
							if ($item.Kind -eq 'folder') { Write-Host "Deleting folder: $($item.Path)" -ForegroundColor Yellow }
							else { Write-Host "Deleting log file: $($item.Path)" -ForegroundColor Yellow }
						}
						Remove-Item -LiteralPath $item.Path -Recurse -Force -ErrorAction Stop
						$totalBytesFreed += $item.Size
						if ($item.Kind -eq 'folder') { $deletedFolders++ }
						else { $deletedLogs++ }
					}
					catch {
						$failedCount++
						$errorLine = "Could not delete $($item.Path): $($_.Exception.Message)"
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
				$deletedCount = $deletedFolders + $deletedLogs
				$failedNote = if ($failedCount -gt 0) { ", $failedCount failure(s)" } else { '' }
				$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] $deletedCount item(s) deleted ($deletedFolders folder(s), $deletedLogs log file(s)), $freedDisplay freed$failedNote."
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
# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script deletes all folders and all files except the *.aiu file in:
# C:\ProgramData\Patch My PC\Patch My PC Home Updater\updates

# NOTE: If Patch My PC Home Updater is still running, the script asks whether to close it before deleting, since a running updater can keep files open in this folder; answering N skips the deletion, and -Force closes it without asking (with -NoConsoleOutput there is no way to ask, so the deletion is skipped unless -Force is specified)

# Optional flags:
#     -DeleteAll:          Automatically delete without prompting
#     -Force:              Automatically close Patch My PC Home Updater without prompting if it is running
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
	Write-Host "  -Force               Automatically close Patch My PC Home Updater without prompting if it is running" -ForegroundColor Cyan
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
$programdataPatchmypcFolder = 'C:\ProgramData\Patch My PC\Patch My PC Home Updater\updates'

# Patch My PC Home Updater is the app that uses this folder, so it is the one to close first if it is running
$updaterProcessName = 'PatchMyPC-HomeUpdater'
$updaterDisplayName = 'Patch My PC Home Updater'

if (-not $NoConsoleOutput) { Write-Host "`nChecking '$programdataPatchmypcFolder'..." -ForegroundColor Cyan }

# Guard clauses
if (-not (Test-Path $programdataPatchmypcFolder)) {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] The directory '$programdataPatchmypcFolder' does not exist."
	if (-not $NoConsoleOutput) {
		Write-Host ""
		Write-Warning $summaryLine
	}
	$resultLines += $summaryLine
}
elseif (-not (Get-ChildItem -Path $programdataPatchmypcFolder -Force)) {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] The directory '$programdataPatchmypcFolder' is empty."
	if (-not $NoConsoleOutput) {
		Write-Host ""
		Write-Warning $summaryLine
	}
	$resultLines += $summaryLine
}
else {
	$files = @(Get-ChildItem -Path $programdataPatchmypcFolder -File -Force)
	$folders = @(Get-ChildItem -Path $programdataPatchmypcFolder -Directory -Force)

	# Keep only the *.aiu file (the update-check metadata the program actually needs); everything else here is disposable installer/artifact content
	$aiuFiles = @($files | Where-Object { $_.Extension -eq '.aiu' })
	$latestAiuFile = $null
	if ($aiuFiles.Count -gt 0) {
		$latestAiuFile = $aiuFiles | Sort-Object LastWriteTime -Descending | Select-Object -First 1
	}

	$filesToDelete = @($files | Where-Object { -not $latestAiuFile -or $_.FullName -ne $latestAiuFile.FullName })

	if ($Preview) {
		$bytesToFree = ($filesToDelete | Measure-Object -Property Length -Sum).Sum
		foreach ($folder in $folders) {
			$folderSize = (Get-ChildItem -Path $folder.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
			if ($folderSize) { $bytesToFree += $folderSize }
		}
		if (-not $bytesToFree) { $bytesToFree = 0 }

		$freeMB = [math]::Round($bytesToFree / 1MB, 2)
		$freeGB = [math]::Round($bytesToFree / 1GB, 2)
		$freeDisplay = if ($bytesToFree -ge 1GB) { "$freeGB GB" }
		else { "$freeMB MB" }

		# -Preview simulates answering Y (or using -Force), so it only reports that the updater would be closed and still shows everything that would be deleted
		$runningNote = ''
		$runningState = ''
		if (@(Get-Process -Name $updaterProcessName -ErrorAction SilentlyContinue).Count -gt 0) {
			$runningState = if ($Force) { 'would be closed first' } else { 'would prompt to close it first' }
			$runningNote = "$updaterDisplayName is running ($runningState). "
		}

		# The console gets a readable multi-line breakdown; $summaryLine stays a single compact line for -SaveResults, matching every other script's one-line-per-log-entry convention
		$keepLine = if ($latestAiuFile) { "Would keep: $($latestAiuFile.FullName)." } else { "No .aiu file found - nothing would be kept." }
		$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Preview complete. $keepLine Would delete $($filesToDelete.Count) file(s) and $($folders.Count) folder(s) ($freeDisplay). $($runningNote)No changes were made."

		if (-not $NoConsoleOutput) {
			# Name lists are capped at 3 with an "and N more" suffix, so this stays readable even when deleting hundreds or thousands of items
			$fileNamesPreview = ''
			if ($filesToDelete.Count -gt 0) {
				$fileNamesList = ($filesToDelete | Select-Object -First 3 -ExpandProperty Name) -join ', '
				if ($filesToDelete.Count -gt 3) { $fileNamesList += ", and $($filesToDelete.Count - 3) more" }
				$fileNamesPreview = ": $fileNamesList"
			}
			$folderNamesPreview = ''
			if ($folders.Count -gt 0) {
				$folderNamesList = ($folders | Select-Object -First 3 -ExpandProperty Name) -join ', '
				if ($folders.Count -gt 3) { $folderNamesList += ", and $($folders.Count - 3) more" }
				$folderNamesPreview = ": $folderNamesList"
			}

			Write-Host "`nPreview complete:" -ForegroundColor Yellow
			Write-Host "  Keep:   $(if ($latestAiuFile) { $latestAiuFile.Name } else { '(no .aiu file found)' })" -ForegroundColor Yellow
			if ($runningState) { Write-Host "  Note:   $updaterDisplayName is running ($runningState)" -ForegroundColor Yellow }
			Write-Host "  Delete: $($filesToDelete.Count) file(s)$fileNamesPreview" -ForegroundColor Yellow
			Write-Host "  Delete: $($folders.Count) folder(s)$folderNamesPreview" -ForegroundColor Yellow
			Write-Host "  Total:  $freeDisplay" -ForegroundColor Yellow
		}
		$resultLines += $summaryLine
	}
	else {
		$totalToDelete = $filesToDelete.Count + $folders.Count

		$proceedWithDelete = $true
		if ($totalToDelete -gt 0 -and -not $DeleteAll) {
			if (-not $NoConsoleOutput) {
				# Name lists are capped at 3 with an "and N more" suffix, so this stays readable even when deleting hundreds or thousands of items
				$fileNamesPreview = ''
				if ($filesToDelete.Count -gt 0) {
					$fileNamesList = ($filesToDelete | Select-Object -First 3 -ExpandProperty Name) -join ', '
					if ($filesToDelete.Count -gt 3) { $fileNamesList += ", and $($filesToDelete.Count - 3) more" }
					$fileNamesPreview = ": $fileNamesList"
				}
				$folderNamesPreview = ''
				if ($folders.Count -gt 0) {
					$folderNamesList = ($folders | Select-Object -First 3 -ExpandProperty Name) -join ', '
					if ($folders.Count -gt 3) { $folderNamesList += ", and $($folders.Count - 3) more" }
					$folderNamesPreview = ": $folderNamesList"
				}

				Write-Host "`nFound:" -ForegroundColor Cyan
				Write-Host "  $($filesToDelete.Count) file(s)$fileNamesPreview" -ForegroundColor Cyan
				Write-Host "  $($folders.Count) folder(s)$folderNamesPreview" -ForegroundColor Cyan
			}
			$response = Read-Host "`nDelete them now? (Y/N)"
			if ($response -notmatch '^[Yy]$') {
				$proceedWithDelete = $false
				$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Deletion skipped by user."
				if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
				$resultLines += $summaryLine
			}
		}

		# Close the updater first if it is running, since a running updater can keep files open in this folder and block their deletion
		if ($proceedWithDelete -and $totalToDelete -gt 0) {
			$runningProcesses = @(Get-Process -Name $updaterProcessName -ErrorAction SilentlyContinue)
			if ($runningProcesses.Count -gt 0) {
				$skipReason = $null
				if (-not $Force) {
					if ($NoConsoleOutput) {
						# There is no way to ask with console output suppressed, so the deletion is skipped instead of closing the updater
						$skipReason = "still running, use -Force to close it automatically"
					}
					else {
						$response = Read-Host "`n'$updaterDisplayName' is still running. Close it now? (Y/N)"
						if ($response -notmatch '^[Yy]$') { $skipReason = "not closed" }
					}
				}

				if (-not $skipReason) {
					$runningProcesses | Stop-Process -Force -ErrorAction SilentlyContinue
					# Give Windows a moment to release the file handles of the closed process
					Start-Sleep -Seconds 2
					if (@(Get-Process -Name $updaterProcessName -ErrorAction SilentlyContinue).Count -gt 0) {
						$skipReason = "could not be closed"
						$failedCount++
					}
					else {
						$closedLine = "Closed: $updaterDisplayName"
						if (-not $NoConsoleOutput) { Write-Host "`n$closedLine" -ForegroundColor Yellow }
						$resultLines += "$ScriptName`: [$env:COMPUTERNAME] $closedLine"
					}
				}

				if ($skipReason) {
					$proceedWithDelete = $false
					$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Deletion skipped: '$updaterDisplayName' ($skipReason)."
					if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
					$resultLines += $summaryLine
				}
			}
		}

		if ($proceedWithDelete) {
			if (-not $aiuFiles) {
				$noAiuLine = "No .aiu file found in '$programdataPatchmypcFolder' - nothing will be kept."
				if (-not $NoConsoleOutput) {
					Write-Host ""
					Write-Warning $noAiuLine
				}
				$resultLines += "$ScriptName`: [$env:COMPUTERNAME] $noAiuLine"
			}
			elseif (-not $NoConsoleOutput) {
				Write-Host "`nKeeping file: $($latestAiuFile.FullName)" -ForegroundColor Green
			}

			$totalBytesFreed = 0
			$deletedFilesCount = 0
			$deletedFoldersCount = 0

			# Each item gets its own try/catch, so one item that cannot be deleted (i.e. a locked file) is counted as a failure and the script moves on to the next item
			foreach ($file in $filesToDelete) {
				try {
					if (-not $NoConsoleOutput) { Write-Host "Deleting file: $($file.FullName)" -ForegroundColor Yellow }
					Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
					$totalBytesFreed += $file.Length
					$deletedFilesCount++
				}
				catch {
					$failedCount++
					$errorLine = "Could not delete $($file.FullName): $($_.Exception.Message)"
					if (-not $NoConsoleOutput) {
						Write-Host ""
						Write-Warning $errorLine
					}
					$resultLines += $errorLine
				}
			}

			foreach ($folder in $folders) {
				try {
					$folderSize = (Get-ChildItem -Path $folder.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
					if (-not $folderSize) { $folderSize = 0 }
					if (-not $NoConsoleOutput) { Write-Host "Deleting folder: $($folder.FullName)" -ForegroundColor Yellow }
					Remove-Item -LiteralPath $folder.FullName -Recurse -Force -ErrorAction Stop
					$totalBytesFreed += $folderSize
					$deletedFoldersCount++
				}
				catch {
					$failedCount++
					$errorLine = "Could not delete $($folder.FullName): $($_.Exception.Message)"
					if (-not $NoConsoleOutput) {
						Write-Host ""
						Write-Warning $errorLine
					}
					$resultLines += $errorLine
				}
			}

			$totalDeleted = $deletedFilesCount + $deletedFoldersCount
			if ($totalDeleted -gt 0 -or $failedCount -gt 0) {
				$totalFreedMB = [math]::Round($totalBytesFreed / 1MB, 2)
				$totalFreedGB = [math]::Round($totalBytesFreed / 1GB, 2)
				$freedDisplay = if ($totalBytesFreed -ge 1GB) { "$totalFreedGB GB" }
				else { "$totalFreedMB MB" }
				$fileWord = if ($deletedFilesCount -eq 1) { "file" } else { "files" }
				$folderWord = if ($deletedFoldersCount -eq 1) { "folder" } else { "folders" }
				$failedNote = if ($failedCount -gt 0) { ", $failedCount failure(s)" } else { '' }
				$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] $deletedFilesCount $fileWord and $deletedFoldersCount $folderWord deleted, $freedDisplay freed$failedNote."
				if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Green }
			}
			else {
				$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] No deletions were necessary."
				if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
			}
			$resultLines += $summaryLine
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

# Exit with an error code if any item could not be deleted or the updater could not be closed
if ($failedCount -gt 0) {
	exit 1
}

exit 0

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.
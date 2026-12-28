# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script deletes all but the highest-numbered versioned folder (i.e. Agent.8223 or Battle.net.17986) in each of these directories:
# C:\ProgramData\Battle.net\Agent
# C:\Program Files (x86)\Battle.net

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

# Specify the directories to process
$targets = @(
	[PSCustomObject]@{ Label = 'Agent'; Path = 'C:\ProgramData\Battle.net\Agent'; Pattern = '^Agent\.\d+$'; Prefix = 'Agent.' }
	[PSCustomObject]@{ Label = 'Battle.net'; Path = 'C:\Program Files (x86)\Battle.net'; Pattern = '^Battle\.net\.\d+$'; Prefix = 'Battle.net.' }
)

# Battle.net is the app that uses this folder, so it is the one to close first if it is running
$appDisplayName = 'Battle.net'

# Check whether Battle.net is still running (i.e. any process started from inside either directory), since a running app can keep files open in a previous versioned folder and block its deletion
$isInAppFolder = { $p = $_.Path; $p -and ($targets | Where-Object { $p.StartsWith("$($_.Path)\", [System.StringComparison]::OrdinalIgnoreCase) }) }

$plans = @()
foreach ($target in $targets) {
	if (-not $NoConsoleOutput) { Write-Host "`nChecking '$($target.Path)'..." -ForegroundColor Cyan }

	# Check if the directory exists
	if (-not (Test-Path -LiteralPath $target.Path)) {
		$missingLine = "$ScriptName`: [$env:COMPUTERNAME] The directory '$($target.Path)' does not exist."
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Warning $missingLine
		}
		$resultLines += $missingLine
		continue
	}

	# Get all versioned folders in the directory (i.e. Agent.8223 or Battle.net.17986), each paired with the build number at the end of its name
	$versioned = @(Get-ChildItem -LiteralPath $target.Path -Directory -Force | Where-Object { $_.Name -cmatch $target.Pattern } | ForEach-Object {
		[PSCustomObject]@{
			Folder = $_
			Build = [long]$_.Name.Substring($target.Prefix.Length)
		}
	})

	# Guard clause that activates and skips this directory if no versioned folders exist
	if ($versioned.Count -eq 0) {
		$noneLine = "$ScriptName`: [$env:COMPUTERNAME] No versioned $($target.Label) folders found in '$($target.Path)'."
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Warning $noneLine
		}
		$resultLines += $noneLine
		continue
	}

	# Sort folders by build number descending (highest first), since LastWriteTime is unreliable here - a folder's LastWriteTime changes whenever its contents are added or removed, so an old folder emptied during an update can look newer than the real one
	$sortedFolders = @($versioned | Sort-Object Build -Descending)

	# Keep the folder with the highest build number
	$keep = $sortedFolders[0].Folder

	# Never delete anything if the folder being kept is empty (i.e. an update is in progress or has failed), since an older folder may still be the only complete copy
	$keepHasFiles = Get-ChildItem -LiteralPath $keep.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Select-Object -First 1
	if (-not $keepHasFiles) {
		$failedCount++
		$emptyLine = "The highest-numbered folder '$($keep.FullName)' is empty, so nothing was deleted."
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Warning $emptyLine
		}
		$resultLines += $emptyLine
		continue
	}

	# Skip the kept folder and delete the rest
	$foldersToDelete = @($sortedFolders | Select-Object -Skip 1 | ForEach-Object {
		$folderSize = (Get-ChildItem -LiteralPath $_.Folder.FullName -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
		if (-not $folderSize) { $folderSize = 0 }
		[PSCustomObject]@{
			Name = $_.Folder.Name
			Path = $_.Folder.FullName
			Size = $folderSize
		}
	})

	if ($foldersToDelete.Count -eq 0) {
		$onlyLine = "$ScriptName`: [$env:COMPUTERNAME] Only one versioned $($target.Label) folder exists in '$($target.Path)', nothing to delete."
		if (-not $NoConsoleOutput) { Write-Host "`n$onlyLine" -ForegroundColor Yellow }
		$resultLines += $onlyLine
		continue
	}

	$plans += [PSCustomObject]@{
		Keep = $keep
		Folders = $foldersToDelete
	}
}

if ($plans.Count -eq 0) {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Nothing to delete."
	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
	$resultLines += $summaryLine
}
else {
	$allFolders = @($plans | ForEach-Object { $_.Folders })
	$bytesToFree = ($allFolders | Measure-Object -Property Size -Sum).Sum
	if (-not $bytesToFree) { $bytesToFree = 0 }
	$folderNames = ($allFolders | ForEach-Object { $_.Name }) -join ', '

	if ($Preview) {
		$freeMB = [math]::Round($bytesToFree / 1MB, 2)
		$freeGB = [math]::Round($bytesToFree / 1GB, 2)
		$freeDisplay = if ($bytesToFree -ge 1GB) { "$freeGB GB" }
		else { "$freeMB MB" }

		# -Preview simulates answering Y (or using -Force), so it only reports that the app would be closed and still shows everything that would be deleted
		$runningNote = ''
		$runningState = ''
		if (@(Get-Process -ErrorAction SilentlyContinue | Where-Object -FilterScript $isInAppFolder).Count -gt 0) {
			$runningState = if ($Force) { 'would be closed first' } else { 'would prompt to close it first' }
			$runningNote = "$appDisplayName is running ($runningState). "
		}

		# The console gets a readable multi-line breakdown; $summaryLine stays a single compact line for -SaveResults, matching every other script's one-line-per-log-entry convention
		$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Preview complete. Would delete $($allFolders.Count) folder(s) from $($plans.Count) director(ies) ($freeDisplay). $($runningNote)No changes were made."
		if (-not $NoConsoleOutput) {
			Write-Host "`nPreview complete:" -ForegroundColor Yellow
			foreach ($plan in $plans) {
				Write-Host "  Keep:   $($plan.Keep.FullName)" -ForegroundColor Yellow
				Write-Host "  Delete: $(($plan.Folders | ForEach-Object { $_.Name }) -join ', ')" -ForegroundColor Yellow
			}
			if ($runningState) { Write-Host "  Note:   $appDisplayName is running ($runningState)" -ForegroundColor Yellow }
			Write-Host "  Total:  $freeDisplay" -ForegroundColor Yellow
		}
		$resultLines += $summaryLine
	}
	else {
		if (-not $NoConsoleOutput) {
			Write-Host ""
			foreach ($plan in $plans) {
				Write-Host "Keeping folder: $($plan.Keep.FullName)" -ForegroundColor Green
			}
		}

		$proceedWithDelete = $true
		if (-not $DeleteAll) {
			if (-not $NoConsoleOutput) { Write-Host "`nFound: $($allFolders.Count) folder(s): $folderNames" -ForegroundColor Cyan }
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

			# Delete all versioned folders with the exception of the highest-numbered one in each directory
			# Each folder gets its own try/catch, so one folder that cannot be deleted (i.e. a locked file inside it) is counted as a failure and the script moves on to the next folder
			foreach ($folder in $allFolders) {
				try {
					if (-not $NoConsoleOutput) { Write-Host "Deleting folder: $($folder.Path)" -ForegroundColor Yellow }
					Remove-Item -LiteralPath $folder.Path -Recurse -Force -ErrorAction Stop
					$totalBytesFreed += $folder.Size
					$deletedCount++
				}
				catch {
					$failedCount++
					$errorLine = "Could not delete $($folder.Path): $($_.Exception.Message)"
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
			$folderWord = if ($deletedCount -eq 1) { "folder" }
			else { "folders" }
			$failedNote = if ($failedCount -gt 0) { ", $failedCount failure(s)" } else { '' }
			$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] $deletedCount $folderWord deleted, $freedDisplay freed$failedNote."
			if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Green }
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

# Exit with an error code if any item could not be deleted or the app could not be closed
if ($failedCount -gt 0) {
	exit 1
}

exit 0

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.

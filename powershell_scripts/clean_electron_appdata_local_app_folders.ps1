# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script scans AppData\Local for app-* versioned folders and removes all but the newest version within each application directory

# NOTE: Electron-based apps (i.e. Claude, Discord, Slack, GitHub Desktop, etc.) commonly leave previous app-* folders behind after updates

# NOTE2: A running app can keep files open in a previous app-* folder and block its deletion, so if an app is still running the script asks whether to close it first; answering N skips that app and moves on to the next one, and -Force closes it without asking (with -NoConsoleOutput there is no way to ask, so a running app is skipped unless -Force is specified)

# Optional flags:
#     -DeleteAll:          Automatically delete all redundant app-* folders without prompting
#     -Force:              Automatically close a running app without prompting before deleting its previous app-* folders
#     -List:               Show all app-* folders found without processing
#     -NoConsoleOutput:    Suppress console output (requires -DeleteAll and -SaveResults)
#     -Preview:            Show what would be deleted without making any changes
#     -SaveResults <PATH>: Save results to a text file (overwrites if file exists, with a hostname header identifying the machine the script was run from)
#     -Table:              Show all app-* folders in table format (Name, FullName, LastWriteTime)
#     -Help / -?:          Display this help message

[CmdletBinding(PositionalBinding=$false)]
param (
	[switch]$DeleteAll,
	[switch]$Force,
	[switch]$List,
	[switch]$NoConsoleOutput,
	[switch]$Preview,
	[string]$SaveResults,
	[switch]$Table,
	[switch]$Help
)

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName [-DeleteAll] [-Force] [-List] [-NoConsoleOutput] [-Preview] [-SaveResults <PATH>] [-Table] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -DeleteAll           Automatically delete all redundant app-* folders without prompting" -ForegroundColor Cyan
	Write-Host "  -Force               Automatically close a running app without prompting before deleting its previous app-* folders" -ForegroundColor Cyan
	Write-Host "  -List                Show all app-* folders found without processing" -ForegroundColor Cyan
	Write-Host "  -NoConsoleOutput     Suppress console output (requires -DeleteAll and -SaveResults)" -ForegroundColor Cyan
	Write-Host "  -Preview             Show what would be deleted without making any changes" -ForegroundColor Cyan
	Write-Host "  -SaveResults <PATH>  Save results to a text file (overwrites if file exists, with a hostname header identifying the machine the script was run from)" -ForegroundColor Cyan
	Write-Host "  -Table               Show all app-* folders in table format (Name, FullName, LastWriteTime)" -ForegroundColor Cyan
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

# -NoConsoleOutput requires -DeleteAll and -SaveResults, since without -DeleteAll this script
# can still block on an interactive prompt with no visible context if output is suppressed
if ($NoConsoleOutput -and (-not $DeleteAll -or -not $SaveResults)) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput requires -DeleteAll and -SaveResults."
	exit 1
}

# Seed the hostname as the first saved line, so a fleet of per-machine files can be identified at a glance
$FileOutputLines = @("$env:COMPUTERNAME`:")
$deletedCount = 0
$skippedAppCount = 0
$failedCount = 0
$totalBytesFreed = 0

if (-not $NoConsoleOutput) { Write-Host "`nScanning $env:LOCALAPPDATA for app-* folders..." -ForegroundColor Cyan }

# Find all app-* versioned folders recursively under AppData\Local
$appFolders = Get-ChildItem -Path $env:LOCALAPPDATA -Directory -Filter "app-*" -Recurse -ErrorAction SilentlyContinue |
	Where-Object { $_.Name -match '^app-(\d+(?:\.\d+)*)$' -and [version]::TryParse($matches[1], [ref]$null) }

if (-not $appFolders -or $appFolders.Count -eq 0) {
	if (-not $NoConsoleOutput) { Write-Host "`n$ScriptName`: [$env:COMPUTERNAME] No app-* folders found." -ForegroundColor Green }
	if ($SaveResults) {
		try {
			[System.IO.File]::WriteAllText($SaveResults, "$env:COMPUTERNAME`:`n$ScriptName`: [$env:COMPUTERNAME] No app-* folders found.")
		}
		catch {
			Write-Host ""
			Write-Warning "Could not save results to '$SaveResults': $($_.Exception.Message)"
		}
	}
	exit 0
}

# -List: show all app-* folders as a simple list and exit
if ($List) {
	$lines = $appFolders | Select-Object -ExpandProperty FullName
	if (-not $NoConsoleOutput) {
		Write-Host ""
		$lines
		Write-Host "`n$($appFolders.Count) app-* folder(s) found." -ForegroundColor Cyan
	}
	if ($SaveResults) {
		try {
			$outputString = ((@("$env:COMPUTERNAME`:") + $lines + "" + "$($appFolders.Count) app-* folder(s) found.") -join "`n")
			[System.IO.File]::WriteAllText($SaveResults, $outputString)
		}
		catch {
			Write-Host ""
			Write-Warning "Could not save results to '$SaveResults': $($_.Exception.Message)"
		}
	}
	exit 0
}

# -Table: show all app-* folders in table format and exit
if ($Table) {
	if (-not $NoConsoleOutput) {
		Write-Host ""
		$appFolders | Select-Object Name, FullName, LastWriteTime | Format-Table -AutoSize
		Write-Host "$($appFolders.Count) app-* folder(s) found." -ForegroundColor Cyan
	}
	if ($SaveResults) {
		try {
			$tableLines = $appFolders | Select-Object Name, FullName, LastWriteTime | Format-Table -AutoSize | Out-String
			$outputString = "$env:COMPUTERNAME`:`n$tableLines`n$($appFolders.Count) app-* folder(s) found."
			[System.IO.File]::WriteAllText($SaveResults, $outputString)
		}
		catch {
			Write-Host ""
			Write-Warning "Could not save results to '$SaveResults': $($_.Exception.Message)"
		}
	}
	exit 0
}

# Group by immediate parent directory
$grouped = $appFolders | Group-Object { $_.Parent.FullName }

foreach ($group in $grouped) {
	# Skip groups with only one app-* folder — nothing to delete
	if ($group.Count -le 1) {
		continue
	}

	# Sort by version descending and keep the highest
	$sorted = $group.Group | ForEach-Object {
		$_ | Add-Member -NotePropertyName ParsedVersion -NotePropertyValue ([version]($_.Name -replace '^app-', '')) -PassThru
	} | Sort-Object ParsedVersion -Descending

	$keep = $sorted | Select-Object -First 1
	$toDelete = $sorted | Select-Object -Skip 1

	$keepSize = (Get-ChildItem -Path $keep.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
	if (-not $keepSize) { $keepSize = 0 }
	$keepSizeMB = [math]::Round($keepSize / 1MB, 2)

	if (-not $NoConsoleOutput) {
		Write-Host "`n$($group.Name)" -ForegroundColor Cyan
		Write-Host "  Keeping: $($keep.Name) ($keepSizeMB MB)" -ForegroundColor Green
	}
	if ($SaveResults) {
		$FileOutputLines += $group.Name
		$FileOutputLines += "  Keeping: $($keep.Name) ($keepSizeMB MB)"
	}

	# Check whether the app is still running (i.e. any process started from inside its folder), since a running app can keep files open in a previous app-* folder and block its deletion
	$appName = Split-Path $group.Name -Leaf
	$appPathPrefix = "$($group.Name)\"
	$isInAppFolder = { $_.Path -and $_.Path.StartsWith($appPathPrefix, [System.StringComparison]::OrdinalIgnoreCase) }
	$runningProcesses = @(Get-Process -ErrorAction SilentlyContinue | Where-Object -FilterScript $isInAppFolder)

	if ($runningProcesses.Count -gt 0) {
		if ($Preview) {
			# -Preview simulates answering Y (or using -Force), so it only reports that the app would be closed and still lists everything that would be deleted
			$runningLine = if ($Force) { "  Running: $appName (would be closed first)" }
			else { "  Running: $appName (would prompt to close it first)" }
			if (-not $NoConsoleOutput) { Write-Host $runningLine -ForegroundColor Yellow }
			if ($SaveResults) {
				$FileOutputLines += $runningLine
			}
		}
		else {
			$skipReason = $null
			if (-not $Force) {
				if ($NoConsoleOutput) {
					# There is no way to ask with console output suppressed, so a running app is skipped instead of closed
					$skipReason = "still running, use -Force to close it automatically"
				}
				else {
					$response = Read-Host "`n  '$appName' is still running. Close it now? (Y/N)"
					if ($response -notmatch '^[Yy]$') { $skipReason = "not closed" }
				}
			}

			if (-not $skipReason) {
				Get-Process -ErrorAction SilentlyContinue | Where-Object -FilterScript $isInAppFolder | Stop-Process -Force -ErrorAction SilentlyContinue
				# Give Windows a moment to release the file handles of the closed processes
				Start-Sleep -Seconds 2
				if (@(Get-Process -ErrorAction SilentlyContinue | Where-Object -FilterScript $isInAppFolder).Count -gt 0) {
					$skipReason = "could not be closed"
					$failedCount++
				}
				else {
					if (-not $NoConsoleOutput) { Write-Host "  Closed: $appName" -ForegroundColor Yellow }
					if ($SaveResults) {
						$FileOutputLines += "  Closed: $appName"
					}
				}
			}

			# Skip this app's folders and move on to the next app
			if ($skipReason) {
				if (-not $NoConsoleOutput) { Write-Host "  Skipped: $appName ($skipReason)" -ForegroundColor Yellow }
				if ($SaveResults) {
					$FileOutputLines += "  Skipped: $appName ($skipReason)"
				}
				$skippedAppCount++
				continue
			}
		}
	}

	foreach ($folder in $toDelete) {
		# Calculate folder size before deletion
		$folderSize = (Get-ChildItem -Path $folder.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
		if (-not $folderSize) { $folderSize = 0 }

		if ($Preview) {
			$folderSizeMB = [math]::Round($folderSize / 1MB, 2)
			if (-not $NoConsoleOutput) { Write-Host "  Would delete: $($folder.Name) ($folderSizeMB MB)" -ForegroundColor Yellow }
			if ($SaveResults) {
				$FileOutputLines += "  Would delete: $($folder.Name) ($folderSizeMB MB)"
			}
			$totalBytesFreed += $folderSize
			$deletedCount++
		}
		else {
			# Prompt unless -DeleteAll is specified
			if (-not $DeleteAll) {
				$response = Read-Host "`n  Delete '$($folder.Name)'? (Y/N)"
				if ($response -notmatch '^[Yy]$') {
					if (-not $NoConsoleOutput) { Write-Host "  Skipped: $($folder.Name)" -ForegroundColor Yellow }
					if ($SaveResults) {
						$FileOutputLines += "  Skipped: $($folder.Name)"
					}
					continue
				}
			}

			try {
				Remove-Item -Path $folder.FullName -Recurse -Force -ErrorAction Stop
				# Count the freed bytes only after the delete succeeds, so a folder that could not be deleted is not counted as freed
				$totalBytesFreed += $folderSize
				$folderSizeMB = [math]::Round($folderSize / 1MB, 2)
				if (-not $NoConsoleOutput) { Write-Host "  Deleted: $($folder.Name) ($folderSizeMB MB)" -ForegroundColor Yellow }
				if ($SaveResults) {
					$FileOutputLines += "  Deleted: $($folder.Name) ($folderSizeMB MB)"
				}
				$deletedCount++
			}
			catch {
				$failedCount++
				if (-not $NoConsoleOutput) {
					Write-Host ""
					Write-Warning "Could not delete $($folder.FullName): $($_.Exception.Message)"
				}
				if ($SaveResults) {
					$FileOutputLines += "Could not delete $($folder.FullName): $($_.Exception.Message)"
				}
			}
		}
	}
}

# Format total bytes freed
$totalFreedMB = [math]::Round($totalBytesFreed / 1MB, 2)
$totalFreedGB = [math]::Round($totalBytesFreed / 1GB, 2)
$freedDisplay = if ($totalBytesFreed -ge 1GB) { "$totalFreedGB GB" }
else { "$totalFreedMB MB" }

# Summary
if ($Preview) {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Preview complete. $deletedCount folder(s) would be deleted, freeing approximately $freedDisplay."
	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Cyan }
}
else {
	$skippedAppsNote = if ($skippedAppCount -gt 0) { ", $skippedAppCount app(s) skipped" } else { '' }
	$failedNote = if ($failedCount -gt 0) { ", $failedCount failure(s)" } else { '' }
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] $deletedCount folder(s) deleted, $freedDisplay freed$skippedAppsNote$failedNote."
	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Green }
}

# Save results to text file if requested
if ($SaveResults) {
	$FileOutputLines += ""
	$FileOutputLines += $summaryLine

	while ($FileOutputLines[-1] -eq '') {
		$FileOutputLines = @($FileOutputLines | Select-Object -First ($FileOutputLines.Count - 1))
	}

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

# Exit with an error code if any folder could not be deleted or any app could not be closed
if ($failedCount -gt 0) {
	exit 1
}

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.

# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script deletes the contents of the following folders:
# C:\ProgramData\Samsung\Backup
# C:\ProgramData\Samsung\Samsung Magician\Site Link

# Optional flags:
#     -DeleteAll:          Automatically delete without prompting
#     -NoConsoleOutput:    Suppress console output (requires -SaveResults and -DeleteAll)
#     -Preview:            Show what would be deleted without making any changes
#     -SaveResults <PATH>: Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)
#     -Help / -?:          Display this help message

#Requires -RunAsAdministrator

[CmdletBinding(PositionalBinding=$false)]
param (
	[switch]$DeleteAll,
	[switch]$NoConsoleOutput,
	[switch]$Preview,
	[string]$SaveResults,
	[switch]$Help
)

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName [-DeleteAll] [-NoConsoleOutput] [-Preview] [-SaveResults <PATH>] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -DeleteAll           Automatically delete without prompting" -ForegroundColor Cyan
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
$directories = @(
	'C:\ProgramData\Samsung\Backup',
	'C:\ProgramData\Samsung\Samsung Magician\Site Link'
)

$totalBytesFreed = 0
$directoriesProcessed = 0
$previewItemCount = 0
$previewBytes = 0
$previewDirs = 0
$skippedByUser = 0

foreach ($dir in $directories) {
	if (-not $NoConsoleOutput) { Write-Host "`nChecking '$dir'..." -ForegroundColor Cyan }

	if (Test-Path -LiteralPath $dir) {
		# Check if the directory has any items
		$items = @(Get-ChildItem -LiteralPath $dir -Force)

		# Guard clause that activates and exits if the directory is empty
		if ($items.Count -eq 0) {
			$emptyLine = "$ScriptName`: [$env:COMPUTERNAME] The directory '$dir' exists but is empty."
			if (-not $NoConsoleOutput) {
				Write-Host ""
				Write-Warning $emptyLine
			}
			$resultLines += $emptyLine
			continue
		}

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
		$dirSize = ($items | Measure-Object -Property Size -Sum).Sum
		if (-not $dirSize) { $dirSize = 0 }

		if ($Preview) {
			$previewItemCount += $items.Count
			$previewBytes += $dirSize
			$previewDirs++
			if (-not $NoConsoleOutput) {
				Write-Host "`nWould delete $($items.Count) item(s) from '$dir':" -ForegroundColor Yellow
				# Output what will be deleted
				$items | ForEach-Object { Write-Host " - $($_.FullName)" }
			}
			continue
		}

		$proceedWithDelete = $true
		if (-not $DeleteAll) {
			if (-not $NoConsoleOutput) {
				Write-Host "`nFound the following items:" -ForegroundColor Cyan
				$items | ForEach-Object { Write-Host " - $($_.FullName)" }
			}
			$response = Read-Host "`nDelete them now? (Y/N)"
			if ($response -notmatch '^[Yy]$') {
				$proceedWithDelete = $false
				$skippedByUser++
				$skipLine = "$ScriptName`: [$env:COMPUTERNAME] Deletion skipped by user for '$dir'."
				if (-not $NoConsoleOutput) { Write-Host "`n$skipLine" -ForegroundColor Yellow }
				$resultLines += $skipLine
			}
		}

		if ($proceedWithDelete) {
			# Output what will be deleted
			if ($DeleteAll -and -not $NoConsoleOutput) {
				Write-Host "`nDeleting the following items:" -ForegroundColor Cyan
				$items | ForEach-Object { Write-Host " - $($_.FullName)" }
			}

			# Delete all files and folders within the directory
			# Each item gets its own try/catch, so one item that cannot be deleted (i.e. a locked file) is counted as a failure and the script moves on to the next item
			$dirFailedCount = 0
			foreach ($item in $items) {
				try {
					Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
					$totalBytesFreed += $item.Size
				}
				catch {
					$failedCount++
					$dirFailedCount++
					$errorLine = "Could not delete $($item.FullName): $($_.Exception.Message)"
					if (-not $NoConsoleOutput) {
						Write-Host ""
						Write-Warning $errorLine
					}
					$resultLines += $errorLine
				}
			}
			$directoriesProcessed++
			if ($dirFailedCount -eq 0 -and -not $NoConsoleOutput) { Write-Host "`nSuccessfully deleted the contents of '$dir'." -ForegroundColor Green }
		}
	}
	else {
		$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] The directory '$dir' does not exist."
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Warning $summaryLine
		}
		$resultLines += $summaryLine
	}
}

# Summary
if ($Preview) {
	$previewMB = [math]::Round($previewBytes / 1MB, 2)
	$previewGB = [math]::Round($previewBytes / 1GB, 2)
	$previewDisplay = if ($previewBytes -ge 1GB) { "$previewGB GB" }
	else { "$previewMB MB" }
	$summaryLine = if ($previewItemCount -gt 0) { "$ScriptName`: [$env:COMPUTERNAME] Preview complete. Would delete $previewItemCount item(s) from $previewDirs director(ies) ($previewDisplay). No changes were made." }
	else { "$ScriptName`: [$env:COMPUTERNAME] Preview complete. No cleanup would be necessary. No changes were made." }
	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
}
elseif ($directoriesProcessed -gt 0) {
	$totalFreedMB = [math]::Round($totalBytesFreed / 1MB, 2)
	$totalFreedGB = [math]::Round($totalBytesFreed / 1GB, 2)
	$freedDisplay = if ($totalBytesFreed -ge 1GB) { "$totalFreedGB GB" }
	else { "$totalFreedMB MB" }
	$dirWord = if ($directoriesProcessed -eq 1) { "directory" }
	else { "directories" }
	$failedNote = if ($failedCount -gt 0) { ", $failedCount failure(s)" } else { '' }
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Cleanup complete. $freedDisplay freed across $directoriesProcessed $dirWord$failedNote."
	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Green }
}
elseif ($skippedByUser -gt 0) {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] No items were deleted (skipped by user)."
	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
}
else {
	$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] No cleanup was necessary."
	if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Yellow }
}
$resultLines += $summaryLine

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
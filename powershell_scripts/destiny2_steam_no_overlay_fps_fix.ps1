# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script deletes the following Steam .dll files to improve FPS in Destiny 2, and Steam will re-download them the next time it opens:
# "C:\Program Files (x86)\Steam\GameOverlayRenderer64.dll"
# "C:\Program Files (x86)\Steam\GameOverlayRenderer.dll"

# NOTE: What this script does, in plain language: Steam's in-game overlay (the menu you open with Shift+Tab while playing) is powered by the two .dll files listed above. The goal is to improve FPS in Destiny 2 by having the game start without the overlay, so this script deletes those two files and then launches Destiny 2 through Steam. Nothing inside Destiny 2 itself (game files, saves, settings) is touched. While the two files are missing, the overlay does not work in any game, and Steam re-downloads them the next time it opens, so the change is not permanent

# NOTE2: What happens when you run it, step by step:
#     1. It finds your Steam folder (the Registry is checked first, then the default location above)
#     2. It makes sure Destiny 2 (and its launcher) is not already running
#     3. It starts Steam if Steam is not running
#     4. It checks whether the two .dll files exist and whether Steam is holding them open ("locked")
#     5. If any file is locked, it closes and restarts Steam once so the file can be deleted, so avoid running it while Steam is downloading or updating a game
#     6. If -Backup was given, it copies the files to that folder first
#     7. It deletes the files
#     8. It launches Destiny 2 through Steam

# NOTE3: How to run it: right-click the Start button, choose Terminal (Admin) or Windows PowerShell (Admin), go to the folder containing this script, and run .\destiny2_steam_no_overlay_fps_fix.ps1 (the Steam folder is protected, so administrator rights are required). Run it once with -Preview first if you want to see what it would do without changing anything

# NOTE4: To run this every time you play without opening PowerShell yourself, make a shortcut:
#     1. Move the script to a folder you will keep (i.e. C:\Users\USERNAME\Documents\Scripts)
#     2. Right-click an empty spot on the Desktop, choose New > Shortcut, and paste the following into the location box, replacing USERNAME and the script path with your own:
#            C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -command "& 'C:\Users\USERNAME\Documents\Scripts\destiny2_steam_no_overlay_fps_fix.ps1'"
#     3. Name the shortcut, then right-click it, choose Properties, click Advanced..., tick Run as administrator, and click OK twice (Windows will ask for permission each time because of this)
#     4. Double-click the shortcut to start Destiny 2 from now on instead of launching it from Steam
#     Flags go inside the closing quote after the script path (i.e. ...fps_fix.ps1' -Backup 'C:\Steam Backup'"), and adding -NoExit right after powershell.exe keeps the window open so you can read the messages

# NOTE5: Steam is started through Explorer instead of directly, so it runs with your normal user rights instead of the administrator rights of this window; running Steam as administrator is generally not recommended

# Optional flags:
#     -Backup <PATH>: Copy the .dll files to the specified folder before deleting them
#     -Preview:       Report the current Steam and .dll status without making any changes
#     -Help / -?:     Display this help message

#Requires -RunAsAdministrator

[CmdletBinding(PositionalBinding=$false)]
param (
	[string]$Backup,
	[switch]$Preview,
	[switch]$Help
)

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName [-Backup <PATH>] [-Preview] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -Backup <PATH>  Copy the .dll files to the specified folder before deleting them" -ForegroundColor Cyan
	Write-Host "  -Preview        Report the current Steam and .dll status without making any changes" -ForegroundColor Cyan
	Write-Host "  -Help           Display this help message" -ForegroundColor Cyan
	Write-Host ""
	exit 0
}

# Pause before exiting with an error, so the messages stay readable when the script is started from a shortcut whose window would otherwise close immediately
function Exit-WithError {
	Write-Host ""
	try { Read-Host "Press Enter to close..." | Out-Null }
	catch { }
	exit 1
}

# Find the Steam folder from the Registry first, since Steam is not always installed in the default location
$steamFolder = $null
$steamFolderCandidates = @(
	(Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -Name 'InstallPath' -ErrorAction SilentlyContinue).InstallPath,
	(Get-ItemProperty -LiteralPath 'HKCU:\Software\Valve\Steam' -Name 'SteamPath' -ErrorAction SilentlyContinue).SteamPath,
	'C:\Program Files (x86)\Steam'
)
foreach ($candidate in $steamFolderCandidates) {
	if ($candidate -and (Test-Path -LiteralPath (Join-Path $candidate 'steam.exe'))) {
		$steamFolder = (Resolve-Path -LiteralPath $candidate).Path
		break
	}
}

if (-not $steamFolder) {
	Write-Host ""
	Write-Error "$ScriptName`: Steam was not found. Install Steam, or run it once so it is registered, and try again."
	Exit-WithError
}

$steamExe = Join-Path $steamFolder 'steam.exe'
$filePaths = @(
	(Join-Path $steamFolder 'GameOverlayRenderer64.dll'),
	(Join-Path $steamFolder 'GameOverlayRenderer.dll')
)
$destinyAppId = "1085660"
$failedCount = 0

# Start Steam through Explorer, since Start-Process from this elevated session would start it as administrator, then wait for it to finish starting (up to 60 seconds)
function Start-Steam {
	Start-Process -FilePath "explorer.exe" -ArgumentList "`"$steamExe`"" -ErrorAction Stop

	Write-Host "Waiting for Steam to initialize..." -ForegroundColor Cyan
	$secondsWaited = 0
	while (-not (Get-Process -Name "steamwebhelper" -ErrorAction SilentlyContinue)) {
		if ($secondsWaited -ge 60) { return $false }
		Start-Sleep -Seconds 1
		$secondsWaited++
	}

	# Give Steam a brief buffer to finish startup verification before deleting the .dlls
	Start-Sleep -Seconds 5
	return $true
}

# Make sure Destiny 2 (and its launcher) is not already running, since they hold the overlay .dll files open and the files cannot be deleted until they are closed
Write-Host "`nChecking Destiny 2 status..." -ForegroundColor Cyan
$destinyProcess = Get-Process -Name "destiny2", "destiny2launcher" -ErrorAction SilentlyContinue

if ($destinyProcess) {
	if ($Preview) {
		Write-Host "Destiny 2 (or its launcher) is currently running. Close it before running the script for real." -ForegroundColor Yellow
	}
	else {
		Write-Host ""
		Write-Error "$ScriptName`: Destiny 2 (or its launcher) is currently running. Close it and run the script again."
		Exit-WithError
	}
}
else {
	Write-Host "Destiny 2 is not running." -ForegroundColor Green
}

# Check that the backup folder is usable now, before Steam is touched, so a bad -Backup path cannot leave Steam restarted with nothing deleted
if ($Backup -and -not $Preview) {
	if ((Test-Path -LiteralPath $Backup) -and -not (Test-Path -LiteralPath $Backup -PathType Container)) {
		Write-Host ""
		Write-Error "$ScriptName`: The -Backup path exists but is not a folder: '$Backup'"
		Exit-WithError
	}

	if (-not (Test-Path -LiteralPath $Backup)) {
		try {
			New-Item -ItemType Directory -Path $Backup -Force -ErrorAction Stop | Out-Null
			Write-Host "`nCreated backup directory '$Backup'." -ForegroundColor Cyan
		}
		catch {
			Write-Host ""
			Write-Error "$ScriptName`: Failed to create backup directory '$Backup': $($_.Exception.Message)"
			Exit-WithError
		}
	}
}

# Check if Steam is running and start it if not
Write-Host "`nChecking Steam status..." -ForegroundColor Cyan
$steamProcess = Get-Process -Name "steam" -ErrorAction SilentlyContinue

if (-not $steamProcess) {
	if ($Preview) {
		Write-Host "Steam is not running. It would be started automatically." -ForegroundColor Yellow
	}
	else {
		Write-Host "Steam is not running. Starting Steam now..." -ForegroundColor Yellow
		try {
			$steamReady = Start-Steam
		}
		catch {
			$steamReady = $false
			Write-Host "Could not start Steam: $($_.Exception.Message)" -ForegroundColor Red
		}

		if (-not $steamReady) {
			Write-Host ""
			Write-Error "$ScriptName`: Steam did not finish starting. Nothing was deleted."
			Exit-WithError
		}
	}
}
else {
	Write-Host "Steam is already running (PID: $($steamProcess[0].Id))." -ForegroundColor Green
}

# Check for the .dll files and detect locks
$lockedFiles = @()
Write-Host ""

foreach ($filePath in $filePaths) {
	$fileName = Split-Path -Path $filePath -Leaf
	Write-Host "Checking for '$fileName'..." -ForegroundColor Cyan

	if (Test-Path -LiteralPath $filePath) {
		$isLocked = $false
		try {
			$stream = [System.IO.File]::Open($filePath, 'Open', 'ReadWrite', 'None')
			$stream.Close()
			$stream.Dispose()
		}
		catch {
			$isLocked = $true
			$lockedFiles += $fileName
		}

		if ($Preview) {
			$backupNote = if ($Backup) { " (would back up to '$Backup' first)" } else { "" }
			if ($isLocked) {
				Write-Host "'$fileName' exists at '$filePath' and is currently locked (Steam would be restarted before deleting)$backupNote." -ForegroundColor Yellow
			}
			else {
				Write-Host "'$fileName' exists at '$filePath' and is not locked (ready for immediate deletion)$backupNote." -ForegroundColor Green
			}
		}
		else {
			$lockNote = if ($isLocked) { "locked" } else { "not locked" }
			Write-Host "'$fileName' found at '$filePath' ($lockNote)." -ForegroundColor Green
		}
	}
	else {
		Write-Host "'$fileName' was not found at '$filePath'." -ForegroundColor Yellow
	}
}

# Restart Steam once if any target .dll is locked, then back up and delete existing files
if (-not $Preview) {
	if ($lockedFiles.Count -gt 0) {
		$lockedList = $lockedFiles -join ", "
		Write-Host "`nLocked file(s) detected ($lockedList). Restarting Steam to release locks..." -ForegroundColor Yellow

		Write-Host "`nClosing Steam..." -ForegroundColor Yellow
		Get-Process -Name "steam", "gameoverlayui", "steamwebhelper" -ErrorAction SilentlyContinue | Stop-Process -Force
		Start-Sleep -Seconds 3

		Write-Host "Starting Steam..." -ForegroundColor Cyan
		try {
			$steamReady = Start-Steam
		}
		catch {
			$steamReady = $false
			Write-Host "Could not start Steam: $($_.Exception.Message)" -ForegroundColor Red
		}

		if (-not $steamReady) {
			Write-Host ""
			Write-Error "$ScriptName`: Steam did not finish starting after the restart. Nothing was deleted."
			Exit-WithError
		}
	}

	$deletedCount = 0
	$deleteMessages = @()

	foreach ($filePath in $filePaths) {
		$fileName = Split-Path -Path $filePath -Leaf

		if (Test-Path -LiteralPath $filePath) {
			if ($Backup) {
				try {
					Copy-Item -LiteralPath $filePath -Destination $Backup -Force -ErrorAction Stop
					$deleteMessages += [PSCustomObject]@{ Text = "Backed up '$fileName' to '$Backup'."; Color = 'Cyan' }
				}
				catch {
					$failedCount++
					$deleteMessages += [PSCustomObject]@{ Text = "Failed to back up '$fileName': $($_.Exception.Message) - skipping deletion."; Color = 'Red' }
					continue
				}
			}

			try {
				Remove-Item -LiteralPath $filePath -Force -ErrorAction Stop
				$deletedCount++
				$deleteMessages += [PSCustomObject]@{ Text = "Successfully deleted '$fileName' from Steam directory."; Color = 'Green' }
			}
			catch {
				$failedCount++
				$deleteMessages += [PSCustomObject]@{ Text = "Failed to delete '$fileName': $($_.Exception.Message)"; Color = 'Red' }
			}
		}
		elseif ($lockedFiles -contains $fileName) {
			$deleteMessages += [PSCustomObject]@{ Text = "'$fileName' was already cleared during Steam restart."; Color = 'Yellow' }
		}
	}

	# Print the results below one blank line, but only if there is anything to show, so nothing extra is printed when no .dll files were found
	if ($deleteMessages.Count -gt 0) {
		Write-Host ""
		foreach ($message in $deleteMessages) {
			Write-Host $message.Text -ForegroundColor $message.Color
		}
	}
}

# Launch Destiny 2
if ($Preview) {
	Write-Host "`nWould launch Destiny 2 (AppID: $destinyAppId) via Steam." -ForegroundColor Cyan
	Write-Host "`n$ScriptName`: [$env:COMPUTERNAME] Preview complete. No changes were made." -ForegroundColor Green
}
else {
	Write-Host "`nLaunching Destiny 2..." -ForegroundColor Cyan
	try {
		Start-Process "steam://rungameid/$destinyAppId" -ErrorAction Stop
		Write-Host "Destiny 2 launch triggered." -ForegroundColor Green
	}
	catch {
		$failedCount++
		Write-Host "Could not launch Destiny 2: $($_.Exception.Message)" -ForegroundColor Red
	}

	if ($failedCount -gt 0) {
		Write-Host "`n$ScriptName`: [$env:COMPUTERNAME] Finished with $failedCount failure(s). See the messages above." -ForegroundColor Yellow
	}
	else {
		Write-Host "`n$ScriptName`: [$env:COMPUTERNAME] Done. $deletedCount file(s) deleted." -ForegroundColor Green
	}
}

# Exit with an error code if anything failed (after a pause, see Exit-WithError above)
if ($failedCount -gt 0) {
	Exit-WithError
}

exit 0

# End.
# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script uploads a Synology config backup file from a NAS to a remote server via SFTP using WinSCP, then deletes all old Synology config backup files from the remote server and the NAS
# Use Invoke-PS2EXE -InputFile "PATH\TO\MyScript.ps1" -OutputFile "PATH\TO\MyScript.exe" to turn this script into a .exe to hide the password
# If flags are required, create a shortcut to the .exe and pass them after -end when running the .exe: .\MyScript.exe -end -YourParam1 Value1 -YourFlag2 (be aware the Windows shortcut Target field has a 259 character limit)

# NOTE: SFTP credentials are hardcoded in the script. Update HostName, UserName, Password, and SshHostKeyFingerprint before use.

# NOTE2: When using -Interactive, HostName and UserName are prompted at runtime and Password is prompted securely. SshHostKeyFingerprint must still be hardcoded in the script.

# NOTE3: The WinSCP session log is saved alongside the Synology backup file as WinSCP.log (use -NoLog to suppress it)

# NOTE4: WinSCP's .NET assembly is incompatible with PowerShell 7.x due to missing .NET Framework APIs. This script automatically re-launches itself under PowerShell 5.1 when run from PowerShell 7.x. If WinSCP releases a .NET 6+ compatible assembly in a future version, the re-launch block below can be removed. Use -TestCompatibility to check if the current WinSCP version works natively under PowerShell 7.x.

# Optional flags:
#     -Backup <PATH>:      Path to the local or network folder containing the Synology backup file (required)
#     -Interactive:        Prompt for SFTP credentials at runtime instead of using hardcoded values
#     -NoConsoleOutput:    Suppress all console output (requires -SaveResults)
#     -NoLog:              Suppress the WinSCP session log file
#     -Preview:            Show what would happen without actually uploading or deleting anything
#     -SaveResults <PATH>: Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)
#     -TestCompatibility:  Test whether WinSCP works natively under the current PowerShell version
#     -Help / -?:          Display this help message

[CmdletBinding(PositionalBinding=$false)]
param (
	[string]$Backup,
	[switch]$Interactive,
	[switch]$NoConsoleOutput,
	[switch]$NoLog,
	[switch]$Preview,
	[string]$SaveResults,
	[switch]$TestCompatibility,
	[switch]$Help
)

# Re-launch under PowerShell 5.1 if running under PowerShell 7.x (WinSCP .NET assembly incompatibility)
if ($PSVersionTable.PSVersion.Major -ge 7 -and -not $TestCompatibility) {
	$argList = @('-NonInteractive', '-NoProfile', '-File', $PSCommandPath)
	foreach ($key in $MyInvocation.BoundParameters.Keys) {
		$val = $MyInvocation.BoundParameters[$key]
		if ($val -is [switch]) { $argList += "-$key" }
		else { $argList += "-$key", $val }
	}
	powershell.exe @argList
	exit $LASTEXITCODE
}

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName -Backup <PATH> [-Interactive] [-NoConsoleOutput] [-NoLog] [-Preview] [-SaveResults <PATH>] [-TestCompatibility] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -Backup <PATH>       Path to the local or network folder containing the Synology backup file (required)" -ForegroundColor Cyan
	Write-Host "  -Interactive         Prompt for SFTP credentials at runtime instead of using hardcoded values" -ForegroundColor Cyan
	Write-Host "  -NoConsoleOutput     Suppress all console output (requires -SaveResults)" -ForegroundColor Cyan
	Write-Host "  -NoLog               Suppress the WinSCP session log file" -ForegroundColor Cyan
	Write-Host "  -Preview             Show what would happen without actually uploading or deleting anything" -ForegroundColor Cyan
	Write-Host "  -SaveResults <PATH>  Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)" -ForegroundColor Cyan
	Write-Host "  -TestCompatibility   Test whether WinSCP works natively under the current PowerShell version" -ForegroundColor Cyan
	Write-Host "  -Help                Display this help message" -ForegroundColor Cyan
	Write-Host ""
	exit 0
}

# Handle -TestCompatibility
if ($TestCompatibility) {
	$winScpDll = "C:\Program Files (x86)\WinSCP\WinSCPnet.dll"
	Write-Host "`nTesting WinSCP compatibility under PowerShell $($PSVersionTable.PSVersion)..." -ForegroundColor Cyan
	if (-not (Test-Path $winScpDll)) {
		Write-Warning "WinSCP is not installed or WinSCPnet.dll was not found at: $winScpDll"
		exit 1
	}
	try {
		Add-Type -Path $winScpDll
		$testOptions = New-Object WinSCP.SessionOptions
		$null = $testOptions
		Write-Host "WinSCP is compatible with PowerShell $($PSVersionTable.PSVersion). The PS 5.1 re-launch block in this script can be removed." -ForegroundColor Green
		exit 0
	}
	catch {
		Write-Host "WinSCP is NOT compatible with PowerShell $($PSVersionTable.PSVersion): $($_.Exception.Message)" -ForegroundColor Yellow
		Write-Host "The PS 5.1 re-launch block should remain in place." -ForegroundColor Yellow
		exit 1
	}
}

# Require -Backup
if (-not $Backup) {
	Write-Host ""
	Write-Error "$ScriptName`: -Backup <PATH> is required. Please specify the path to the local folder containing the Synology backup file."
	exit 1
}

# Warn on unsupported flag combinations
if ($Interactive -and $Preview) {
	Write-Host ""
	Write-Warning "-Interactive and -Preview cannot be used together. -Preview is a credential-free dry run; use one or the other."
	exit 1
}

if ($Interactive -and $NoConsoleOutput) {
	Write-Host ""
	Write-Warning "-Interactive cannot be used with -NoConsoleOutput as credential prompts require console interaction."
	exit 1
}

# -NoConsoleOutput requires -SaveResults, since without it there's nowhere to record results
if ($NoConsoleOutput -and -not $SaveResults) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput requires -SaveResults."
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

# Validate -Backup path
if (-not (Test-Path $Backup)) {
	Write-Host ""
	Write-Error "$ScriptName`: The directory for -Backup does not exist: '$Backup'"
	exit 1
}

# Write the hostname as a header line the first time this file is created, so a fleet of per-machine files can be identified at a glance
if ($SaveResults -and -not (Test-Path $SaveResults)) {
	try {
		[System.IO.File]::AppendAllText($SaveResults, "$env:COMPUTERNAME`:`n")
	}
	catch {
		Write-Host ""
		Write-Warning "Could not write hostname header to '$SaveResults': $($_.Exception.Message)"
	}
}

# Set local backup source folder
$localFolder = $Backup
$logPath = Join-Path -Path $localFolder -ChildPath "WinSCP.log"

# SFTP settings (update before use)
$remoteFolder = "/mnt/path/to/remote/Synology Config Backup"
$sftpHost = "HOSTNAME"
$sftpUser = "USERNAME"
$sftpPassword = "PASSWORD"
$sftpFingerprint = "ssh-ed25519 256 YOUR_FINGERPRINT_HERE"

# Prompt for credentials if -Interactive is specified
if ($Interactive) {
	Write-Host ""
	$sftpHost = Read-Host "Enter SFTP hostname"
	$sftpUser = Read-Host "Enter SFTP username"
	$sftpSecurePassword = Read-Host "Enter SFTP password" -AsSecureString
	$sftpPassword = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto(
		[System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($sftpSecurePassword)
	)
}

$OutputLines = @()

# Find the newest Synology_* file in the local folder
$localFile = Get-ChildItem -Path $localFolder -Filter "Synology_*" | Sort-Object LastWriteTime -Descending | Select-Object -First 1

if (-not $localFile) {
	if (-not $NoConsoleOutput) { Write-Error "$ScriptName`: No file found matching Synology_* in '$localFolder'" }
	$OutputLines += "Error: No file found matching Synology_* in '$localFolder'"
	if ($SaveResults) {
		while ($OutputLines.Count -gt 0 -and $OutputLines[-1] -eq '') {
			$OutputLines = @($OutputLines | Select-Object -First ($OutputLines.Count - 1))
		}
		$outputString = ($OutputLines -join "`n") + "`n"
		try {
			[System.IO.File]::AppendAllText($SaveResults, $outputString)
		}
		catch {
			Write-Host ""
			Write-Warning "Could not save results to '$SaveResults': $($_.Exception.Message)"
		}
	}
	exit 1
}

$remotePath = "$remoteFolder/$($localFile.Name)"

# Find old local files that would be deleted (all Synology_* except the newest)
$oldLocalFiles = Get-ChildItem -Path $localFolder -Filter "Synology_*" |
	Where-Object { $_.FullName -ne $localFile.FullName }

if ($Preview) {
	if (-not $NoConsoleOutput) { Write-Host "`nPreview mode — no changes will be made." -ForegroundColor Cyan }
	$OutputLines += "Preview mode — no changes will be made."
	if (-not $NoConsoleOutput) { Write-Host "`nWould upload: $($localFile.FullName)" -ForegroundColor Cyan }
	$OutputLines += "Would upload: $($localFile.FullName)"
	if (-not $NoConsoleOutput) { Write-Host "Would upload to: $remotePath" -ForegroundColor Cyan }
	$OutputLines += "Would upload to: $remotePath"
	if (-not $NoConsoleOutput) { Write-Host "`nWould delete all old Synology_* files from remote: $remoteFolder" -ForegroundColor Cyan }
	$OutputLines += "Would delete all old Synology_* files from remote: $remoteFolder"
	if ($oldLocalFiles) {
		if (-not $NoConsoleOutput) { Write-Host "`nWould delete old local file(s):" -ForegroundColor Cyan }
		$OutputLines += "Would delete old local file(s):"
		foreach ($f in $oldLocalFiles) {
			if (-not $NoConsoleOutput) { Write-Host "  $($f.FullName)" -ForegroundColor Cyan }
			$OutputLines += "  $($f.FullName)"
		}
	}
	else {
		if (-not $NoConsoleOutput) { Write-Host "`nNo old local Synology_* files found to delete." -ForegroundColor Cyan }
		$OutputLines += "No old local Synology_* files found to delete."
	}
	if (-not $NoConsoleOutput) { Write-Host "`n$ScriptName`: [$env:COMPUTERNAME] Preview completed successfully." -ForegroundColor Cyan }
	$OutputLines += "$ScriptName`: [$env:COMPUTERNAME] Preview completed successfully."
}
else {
	# Check WinSCP is installed
	$winScpDll = "C:\Program Files (x86)\WinSCP\WinSCPnet.dll"
	if (-not (Test-Path $winScpDll)) {
		if (-not $NoConsoleOutput) { Write-Warning "WinSCP is not installed or WinSCPnet.dll was not found at: $winScpDll" }
		$OutputLines += "Warning: WinSCP is not installed or WinSCPnet.dll was not found at: $winScpDll"
		if (-not $NoConsoleOutput) { Write-Host "Please install WinSCP from https://winscp.net and re-run." -ForegroundColor Yellow }
		$OutputLines += "Please install WinSCP from https://winscp.net and re-run."
		if ($SaveResults) {
			$outputString = ($OutputLines -join "`n") + "`n"
			try {
				[System.IO.File]::AppendAllText($SaveResults, $outputString)
			}
			catch {
				Write-Host ""
				Write-Warning "Could not save results to '$SaveResults': $($_.Exception.Message)"
			}
		}
		exit 1
	}

	Add-Type -Path $winScpDll

	if ($NoLog) {
		if (-not $NoConsoleOutput) { Write-Host "`nWinSCP session logging is disabled." -ForegroundColor Yellow }
		$OutputLines += "WinSCP session logging is disabled."
	}

	$sessionOptions = New-Object WinSCP.SessionOptions -Property @{
		Protocol = [WinSCP.Protocol]::Sftp
		HostName = $sftpHost
		UserName = $sftpUser
		Password = $sftpPassword
		SshHostKeyFingerprint = $sftpFingerprint
	}

	$rawSettings = @{
		"Cipher" = "aes,blowfish,3des,chacha20,WARN,arcfour,des"
		"KEX" = "ecdh,dh-gex-sha1,dh-group14-sha1,dh-group1-sha1,rsa,WARN"
	}
	foreach ($key in $rawSettings.Keys) {
		$sessionOptions.AddRawSettings($key, $rawSettings[$key])
	}

	$session = New-Object WinSCP.Session
	$uploadSuccess = $false
	try {
		if (-not $NoLog) { $session.SessionLogPath = $logPath }
		$session.Open($sessionOptions)

		# Delete all old Synology_* files from remote
		try {
			if (-not $NoConsoleOutput) { Write-Host "`nDeleting old Synology_* files from remote: $remoteFolder" -ForegroundColor Yellow }
			$OutputLines += "Deleting old Synology_* files from remote: $remoteFolder"
			$session.RemoveFiles("$remoteFolder/Synology_*").Check()
			if (-not $NoConsoleOutput) { Write-Host "Old remote Synology_* files deleted successfully." -ForegroundColor Green }
			$OutputLines += "Old remote Synology_* files deleted successfully."
		}
		catch {
			if (-not $NoConsoleOutput) {
				Write-Host ""
				Write-Warning "Could not delete old remote Synology_* files: $($_.Exception.Message)"
			}
			$OutputLines += "Warning: Could not delete old remote Synology_* files: $($_.Exception.Message)"
		}

		# Upload the new Synology backup config
		if (-not $NoConsoleOutput) { Write-Host "`nUploading: $($localFile.FullName)" -ForegroundColor Cyan }
		$OutputLines += "Uploading: $($localFile.FullName)"
		$transferResult = $session.PutFiles($localFile.FullName, $remotePath, $false)
		$transferResult.Check()
		if (-not $NoConsoleOutput) { Write-Host "Upload succeeded: $($transferResult.Transfers[0].FileName)" -ForegroundColor Green }
		$OutputLines += "Upload succeeded: $($transferResult.Transfers[0].FileName)"
		$uploadSuccess = $true
	}
	catch {
		if (-not $NoConsoleOutput) { Write-Warning "SFTP operation failed: $($_.Exception.Message)" }
		$OutputLines += "Warning: SFTP operation failed: $($_.Exception.Message)"
	}
	finally {
		$session.Dispose()
	}

	# Delete old local Synology_* files
	# Skipped when the upload failed, since the old remote files were already deleted and the older local backups would then be the only copies left
	if (-not $uploadSuccess) {
		if (-not $NoConsoleOutput) { Write-Host "`nSkipping deletion of old local Synology_* files because the upload failed." -ForegroundColor Yellow }
		$OutputLines += "Skipping deletion of old local Synology_* files because the upload failed."
	}
	elseif ($oldLocalFiles) {
		try {
			if (-not $NoConsoleOutput) { Write-Host "`nDeleting old local Synology_* files..." -ForegroundColor Yellow }
			$OutputLines += "Deleting old local Synology_* files..."
			foreach ($file in $oldLocalFiles) {
				Remove-Item $file.FullName -Force -ErrorAction Stop
				if (-not $NoConsoleOutput) { Write-Host "Deleted: $($file.Name)" -ForegroundColor Green }
				$OutputLines += "Deleted: $($file.Name)"
			}
			if (-not $NoConsoleOutput) { Write-Host "Old local Synology_* files deleted successfully." -ForegroundColor Green }
			$OutputLines += "Old local Synology_* files deleted successfully."
		}
		catch {
			if (-not $NoConsoleOutput) { Write-Warning "Could not delete one or more local files: $($_.Exception.Message)" }
			$OutputLines += "Warning: Could not delete one or more local files: $($_.Exception.Message)"
		}
	}
	else {
		if (-not $NoConsoleOutput) { Write-Host "`nNo old local Synology_* files found to delete." -ForegroundColor Yellow }
		$OutputLines += "No old local Synology_* files found to delete."
	}

	if ($uploadSuccess) {
		$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Synology config backup uploaded and cleanup completed successfully."
		if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Green }
		$OutputLines += $summaryLine
	}
	else {
		$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Synology config backup upload failed."
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Error $summaryLine
		}
		$OutputLines += $summaryLine
	}
}

# Save results
if ($SaveResults) {
	try {
		while ($OutputLines.Count -gt 0 -and $OutputLines[-1] -eq '') {
			$OutputLines = @($OutputLines | Select-Object -First ($OutputLines.Count - 1))
		}
		$outputString = ($OutputLines -join "`n") + "`n"
		[System.IO.File]::AppendAllText($SaveResults, $outputString)
		if (-not $NoConsoleOutput) { Write-Host "`n$ScriptName`: Results saved to: $SaveResults" -ForegroundColor Green }
	}
	catch {
		# This warning covers a failure to write to -SaveResults itself, so there's no file left to redirect it into - it always prints to console, even with -NoConsoleOutput, since otherwise it would vanish with no record anywhere
		Write-Host ""
		Write-Warning "Could not save results to '$SaveResults': $($_.Exception.Message)"
	}
}

if (-not $Preview -and -not $uploadSuccess) {
	exit 1
}

exit 0

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.
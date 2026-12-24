# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script enables or disables Windows' automatic BitLocker device encryption (the PreventDeviceEncryption Registry value), and can decrypt drives that were already encrypted
# Enable: Allows Windows to encrypt drives automatically (the default behavior)
# Disable: Prevents Windows from encrypting drives automatically (sets PreventDeviceEncryption to 1)

# NOTE: -Enable and -Disable only change whether Windows is allowed to start encrypting drives on its own; they never encrypt or decrypt anything, so a drive that is already encrypted (or partly encrypted) stays that way until -Decrypt is used

# NOTE2: -Decrypt runs manage-bde -off on each chosen drive and then shows progress until the drive is fully decrypted (pressing Ctrl+C only stops the progress display, the decryption itself keeps running in the background); with -NoConsoleOutput it starts the decryption and returns without waiting for it to finish

# NOTE3: -Drive accepts one or more drive letters (i.e. C or C:,D:) and only applies to -Decrypt and -Preview; with -Decrypt and no -Drive, a menu of the drives that are not fully decrypted is shown

# NOTE4: Drive status comes from Get-BitLockerVolume (which does not depend on the Windows display language), so -Decrypt and the drive list in -Preview need the BitLocker PowerShell module; -Enable and -Disable work without it

# NOTE5: With -Hostname or -HostFile, targets are managed over DCOM CIM sessions (WMI), so the remote machine needs neither the BitLocker PowerShell module nor manage-bde, but it must allow remote DCOM/WMI access for an administrator account; -Decrypt on remote targets requires -Drive and starts the decryption without waiting for it to finish (use -Preview to check the progress later), and the local computer cannot be listed as a remote target

# Optional flags:
#     -Decrypt:            Decrypt the drives given with -Drive (or chosen from a menu) with manage-bde -off, then show progress until they are fully decrypted
#     -Disable:            Prevent Windows from encrypting drives automatically (sets PreventDeviceEncryption to 1) without prompting
#     -Drive <LETTER>:     One or more drive letters, comma-separated (i.e. C or C:,D:), for -Decrypt or -Preview; omit with -Decrypt for a menu of the drives that are not fully decrypted
#     -Enable:             Allow Windows to encrypt drives automatically (the default behavior) without prompting
#     -HostFile <PATH>:    Path to a text file listing one remote hostname per line (mutually exclusive with -Hostname)
#     -Hostname <NAME>:    A single remote hostname to target (mutually exclusive with -HostFile)
#     -Interactive:        Prompt for alternate credentials to use against remote targets (input is masked); omit to use the current user's context
#     -NoConsoleOutput:    Suppress console output (requires -SaveResults and -Enable, -Disable, or -Decrypt; -Decrypt also requires -Drive and does not wait for the decryption to finish)
#     -Preview:            Report the automatic device encryption setting and the status of each drive without changing anything
#     -SaveResults <PATH>: Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)
#     -Help / -?:          Display this help message

#Requires -RunAsAdministrator

[CmdletBinding(PositionalBinding=$false)]
param (
	[switch]$Decrypt,
	[switch]$Disable,
	[string[]]$Drive,
	[switch]$Enable,
	[string]$HostFile,
	[string]$Hostname,
	[switch]$Interactive,
	[switch]$NoConsoleOutput,
	[switch]$Preview,
	[string]$SaveResults,
	[switch]$Help
)

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName [-Decrypt] [-Disable] [-Drive <LETTER>] [-Enable] [-HostFile <PATH>] [-Hostname <NAME>] [-Interactive] [-NoConsoleOutput] [-Preview] [-SaveResults <PATH>] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -Decrypt             Decrypt the drives given with -Drive (or chosen from a menu) with manage-bde -off, then show progress until they are fully decrypted" -ForegroundColor Cyan
	Write-Host "  -Disable             Prevent Windows from encrypting drives automatically (sets PreventDeviceEncryption to 1) without prompting" -ForegroundColor Cyan
	Write-Host "  -Drive <LETTER>      One or more drive letters, comma-separated (i.e. C or C:,D:), for -Decrypt or -Preview; omit with -Decrypt for a menu of the drives that are not fully decrypted" -ForegroundColor Cyan
	Write-Host "  -Enable              Allow Windows to encrypt drives automatically (the default behavior) without prompting" -ForegroundColor Cyan
	Write-Host "  -HostFile <PATH>     Path to a text file listing one remote hostname per line (mutually exclusive with -Hostname)" -ForegroundColor Cyan
	Write-Host "  -Hostname <NAME>     A single remote hostname to target (mutually exclusive with -HostFile)" -ForegroundColor Cyan
	Write-Host "  -Interactive         Prompt for alternate credentials to use against remote targets (input is masked); omit to use the current user's context" -ForegroundColor Cyan
	Write-Host "  -NoConsoleOutput     Suppress console output (requires -SaveResults and -Enable, -Disable, or -Decrypt; -Decrypt also requires -Drive and does not wait for the decryption to finish)" -ForegroundColor Cyan
	Write-Host "  -Preview             Report the automatic device encryption setting and the status of each drive without changing anything" -ForegroundColor Cyan
	Write-Host "  -SaveResults <PATH>  Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)" -ForegroundColor Cyan
	Write-Host "  -Help                Display this help message" -ForegroundColor Cyan
	Write-Host ""
	exit 0
}

$regPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\BitLocker'
$regName = 'PreventDeviceEncryption'

# -Enable and -Disable are mutually exclusive
if ($Enable -and $Disable) {
	Write-Host ""
	Write-Error "$ScriptName`: -Enable and -Disable are mutually exclusive."
	exit 1
}

# -Decrypt cannot be combined with -Enable, since allowing automatic encryption contradicts decrypting drives
if ($Decrypt -and $Enable) {
	Write-Host ""
	Write-Error "$ScriptName`: -Decrypt cannot be combined with -Enable."
	exit 1
}

# -Drive only applies to -Decrypt and -Preview
if ($Drive -and -not ($Decrypt -or $Preview)) {
	Write-Host ""
	Write-Error "$ScriptName`: -Drive requires -Decrypt or -Preview."
	exit 1
}

# -Hostname and -HostFile are mutually exclusive, since they're two different ways of specifying the same thing
if ($Hostname -and $HostFile) {
	Write-Host ""
	Write-Error "$ScriptName`: -Hostname and -HostFile are mutually exclusive."
	exit 1
}

# -HostFile requires the file to already exist, since it's read from rather than written to
if ($HostFile -and -not (Test-Path -LiteralPath $HostFile)) {
	Write-Host ""
	Write-Error "$ScriptName`: -HostFile not found: '$HostFile'"
	exit 1
}

# -Interactive only applies to remote targets
if ($Interactive -and -not ($Hostname -or $HostFile)) {
	Write-Host ""
	Write-Error "$ScriptName`: -Interactive requires -Hostname or -HostFile."
	exit 1
}

$remoteMode = [bool]($Hostname -or $HostFile)

# Turn -Drive into a clean list of drive letters like "C:", since it accepts C, C:, c:\ and comma-separated lists
$driveList = @()
if ($Drive) {
	foreach ($entry in $Drive) {
		foreach ($part in ($entry -split '[,\s]+')) {
			$part = $part.Trim()
			if (-not $part) { continue }
			if ($part -notmatch '^[A-Za-z]:?\\?$') {
				Write-Host ""
				Write-Error "$ScriptName`: -Drive value '$part' is not a drive letter (i.e. C or C:)."
				exit 1
			}
			$driveList += ($part.Substring(0, 1).ToUpper() + ':')
		}
	}
	$driveList = @($driveList | Select-Object -Unique)
}

# -NoConsoleOutput requires -Enable, -Disable, or -Decrypt, since without one the script falls into interactive mode, which needs the console
if ($NoConsoleOutput -and -not ($Enable -or $Disable -or $Decrypt)) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput requires -Enable, -Disable, or -Decrypt."
	exit 1
}

# -NoConsoleOutput with -Decrypt also requires -Drive, since the drive menu needs the console
if ($NoConsoleOutput -and $Decrypt -and $driveList.Count -eq 0) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput with -Decrypt requires -Drive."
	exit 1
}

# -NoConsoleOutput also requires -SaveResults, since without it there's nowhere to record results
if ($NoConsoleOutput -and -not $SaveResults) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput requires -SaveResults."
	exit 1
}

# -NoConsoleOutput cannot be combined with -Preview, since -Preview only exists to report on the console
if ($NoConsoleOutput -and $Preview) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput cannot be combined with -Preview."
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

# Drive status needs the BitLocker PowerShell module, which is not present on every edition of Windows
$bitLockerCmdAvailable = [bool](Get-Command Get-BitLockerVolume -ErrorAction SilentlyContinue)

# -Preview reports the current setting and drive status and bypasses the interactive menu entirely
if ($Preview -and -not $remoteMode) {
	try {
		$currentValue = if (Test-Path -LiteralPath $regPath) { (Get-ItemProperty -LiteralPath $regPath -Name $regName -ErrorAction SilentlyContinue).$regName } else { $null }

		if ($currentValue -eq 1) {
			Write-Host "Automatic device encryption is currently DISABLED (PreventDeviceEncryption is set to 1)."
		}
		else {
			Write-Host "Automatic device encryption is currently ENABLED (PreventDeviceEncryption is 0 or not set)."
		}
	}
	catch {
		Write-Host ""
		Write-Error "$ScriptName`: Failed to check automatic device encryption status: $($_.Exception.Message)"
		exit 1
	}

	if (-not $bitLockerCmdAvailable) {
		Write-Host ""
		Write-Warning "Get-BitLockerVolume is not available on this edition of Windows, so drive status cannot be shown."
		exit 0
	}

	try {
		$volumes = @(Get-BitLockerVolume -ErrorAction Stop)
		if ($driveList.Count -gt 0) { $volumes = @($volumes | Where-Object { $driveList -contains $_.MountPoint }) }
	}
	catch {
		Write-Host ""
		Write-Error "$ScriptName`: Failed to check drive status: $($_.Exception.Message)"
		exit 1
	}

	Write-Host "`nDrive status:"
	foreach ($volume in $volumes) {
		Write-Host "  $($volume.MountPoint)  $($volume.VolumeStatus) ($($volume.EncryptionPercentage)% encrypted)  Protection: $($volume.ProtectionStatus)"
	}

	if ($Decrypt) {
		$wouldDecrypt = @($volumes | Where-Object { $_.VolumeStatus -ne 'FullyDecrypted' } | ForEach-Object { $_.MountPoint })
		if ($wouldDecrypt.Count -gt 0) {
			Write-Host "`nWith -Decrypt, these drives would be decrypted: $($wouldDecrypt -join ', ')"
		}
		else {
			Write-Host "`nWith -Decrypt, nothing would be decrypted (every drive shown is already fully decrypted)."
		}
	}

	exit 0
}

# If none of -Enable, -Disable, or -Decrypt is passed, fall through to interactive menu
if (-not $Enable -and -not $Disable -and -not $Decrypt -and -not $Preview) {
	Write-Host "`n1. Enable automatic device encryption"
	Write-Host "2. Disable automatic device encryption"
	Write-Host "3. Decrypt drive(s)"
	Write-Host "`nPress 1, 2 or 3 to continue..." -ForegroundColor Cyan

	while ($true) {
		$key = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown").Character
		if ($key -eq '1' -or $key -eq '2' -or $key -eq '3') { break }
		Write-Host ""
		Write-Warning "Invalid input. Please press 1, 2 or 3..."
	}

	$Enable = $key -eq '1'
	$Disable = $key -eq '2'
	$Decrypt = $key -eq '3'
}

# Remote targets are handled over DCOM CIM sessions (WMI), so neither the BitLocker PowerShell module nor manage-bde is needed on the remote machine
if ($remoteMode) {
	# -Decrypt needs -Drive on remote targets, since a drive menu cannot be shown for several machines
	if ($Decrypt -and $driveList.Count -eq 0) {
		Write-Host ""
		Write-Error "$ScriptName`: -Decrypt on remote targets requires -Drive."
		exit 1
	}

	# Build the list of targets: an explicit single host, or a file of hosts
	if ($Hostname) {
		$targets = @($Hostname)
	}
	else {
		$targets = @(Get-Content -LiteralPath $HostFile | Where-Object { $_.Trim() -ne '' } | ForEach-Object { $_.Trim() })
	}

	# Prompt for alternate credentials if requested; Get-Credential always masks the password input
	$credParam = @{}
	if ($Interactive) {
		$remoteCredential = Get-Credential -Message "Enter credentials for remote BitLocker device encryption management"
		if (-not $remoteCredential) {
			Write-Host ""
			Write-Error "$ScriptName`: No credentials were entered."
			exit 1
		}
		$credParam = @{ Credential = $remoteCredential }
	}

	# Registry location of the PreventDeviceEncryption value, and the WMI namespace and status names used for drive status
	$hiveLocalMachine = [uint32]2147483650
	$regArgs = @{ hDefKey = $hiveLocalMachine; sSubKeyName = 'SYSTEM\CurrentControlSet\Control\BitLocker'; sValueName = $regName }
	$bitLockerNamespace = 'root/CIMV2/Security/MicrosoftVolumeEncryption'
	$conversionNames = @('FullyDecrypted', 'FullyEncrypted', 'EncryptionInProgress', 'DecryptionInProgress', 'EncryptionPaused', 'DecryptionPaused')
	$protectionNames = @('Off', 'On', 'Unknown')

	foreach ($target in $targets) {
		$dcomSession = $null
		$isLocal = ($target -eq $env:COMPUTERNAME) -or ($target -eq 'localhost') -or ($target -eq '.')

		# The local computer is handled by running the script without -Hostname or -HostFile
		if ($isLocal) {
			$line = "$ScriptName`: [$target] Skipped - this is the local computer, so run the script without -Hostname or -HostFile for it."
			Write-Host ""
			Write-Warning "Skipping '$target' - this is the local computer, so run the script without -Hostname or -HostFile for it."
			$resultLines += $line
			continue
		}

		try {
			$dcomSession = New-CimSession -ComputerName $target -SessionOption (New-CimSessionOption -Protocol Dcom) @credParam -ErrorAction Stop

			$getResult = Invoke-CimMethod -CimSession $dcomSession -ClassName 'StdRegProv' -Namespace 'root/default' -MethodName 'GetDWORDValue' -Arguments $regArgs -ErrorAction Stop
			# ReturnValue 0 means the value exists; anything else means it is not set, which is the default (enabled)
			$currentValue = if ($getResult.ReturnValue -eq 0) { [int]$getResult.uValue } else { $null }

			if ($Preview) {
				$state = if ($currentValue -eq 1) { 'DISABLED (PreventDeviceEncryption is set to 1)' } else { 'ENABLED (PreventDeviceEncryption is 0 or not set)' }
				$line = "$ScriptName`: [$target] Automatic device encryption is currently $state"
				Write-Host "`n$line" -ForegroundColor Cyan
				$resultLines += $line

				try {
					$remoteVolumes = @(Get-CimInstance -CimSession $dcomSession -Namespace $bitLockerNamespace -ClassName Win32_EncryptableVolume -ErrorAction Stop)
					if ($driveList.Count -gt 0) { $remoteVolumes = @($remoteVolumes | Where-Object { $driveList -contains $_.DriveLetter }) }

					$wouldDecrypt = @()
					foreach ($remoteVolume in $remoteVolumes) {
						$conversion = Invoke-CimMethod -InputObject $remoteVolume -MethodName 'GetConversionStatus' -ErrorAction Stop
						$protection = Invoke-CimMethod -InputObject $remoteVolume -MethodName 'GetProtectionStatus' -ErrorAction Stop
						$statusName = $conversionNames[[int]$conversion.ConversionStatus]
						$line = "$ScriptName`: [$target] $($remoteVolume.DriveLetter)  $statusName ($($conversion.EncryptionPercentage)% encrypted)  Protection: $($protectionNames[[int]$protection.ProtectionStatus])"
						Write-Host $line
						$resultLines += $line
						if ($statusName -ne 'FullyDecrypted') { $wouldDecrypt += $remoteVolume.DriveLetter }
					}

					if ($Decrypt) {
						$line = if ($wouldDecrypt.Count -gt 0) { "$ScriptName`: [$target] With -Decrypt, these drives would be decrypted: $($wouldDecrypt -join ', ')" } else { "$ScriptName`: [$target] With -Decrypt, nothing would be decrypted." }
						Write-Host $line
						$resultLines += $line
					}
				}
				catch {
					$line = "$ScriptName`: [$target] Could not read drive status: $($_.Exception.Message)"
					Write-Host ""
					Write-Warning $line
					$resultLines += $line
				}
			}
			else {
				if ($Enable -or $Disable) {
					$enabling = $Enable -eq $true
					$word = if ($enabling) { 'enabled' } else { 'disabled' }
					$already = if ($enabling) { $currentValue -eq 0 -or $null -eq $currentValue } else { $currentValue -eq 1 }

					if ($already) {
						$line = "$ScriptName`: [$target] Automatic device encryption is already $word."
						if (-not $NoConsoleOutput) {
							Write-Host ""
							Write-Warning "[$target] Automatic device encryption is already $word."
						}
					}
					else {
						# CreateKey succeeds whether or not the key already exists, so the value can always be written afterwards
						Invoke-CimMethod -CimSession $dcomSession -ClassName 'StdRegProv' -Namespace 'root/default' -MethodName 'CreateKey' -Arguments @{ hDefKey = $hiveLocalMachine; sSubKeyName = $regArgs.sSubKeyName } -ErrorAction Stop | Out-Null
						$newValue = if ($enabling) { [uint32]0 } else { [uint32]1 }
						$setResult = Invoke-CimMethod -CimSession $dcomSession -ClassName 'StdRegProv' -Namespace 'root/default' -MethodName 'SetDWORDValue' -Arguments @{ hDefKey = $hiveLocalMachine; sSubKeyName = $regArgs.sSubKeyName; sValueName = $regName; uValue = $newValue } -ErrorAction Stop
						if ($setResult.ReturnValue -ne 0) { throw "SetDWORDValue returned code $($setResult.ReturnValue)" }
						$line = "$ScriptName`: [$target] Automatic device encryption $word successfully."
						if (-not $NoConsoleOutput) { Write-Host "`n$line" -ForegroundColor Green }
					}
					$resultLines += $line
				}

				if ($Decrypt) {
					$remoteVolumes = @(Get-CimInstance -CimSession $dcomSession -Namespace $bitLockerNamespace -ClassName Win32_EncryptableVolume -ErrorAction Stop)

					foreach ($letter in $driveList) {
						$remoteVolume = $remoteVolumes | Where-Object { $_.DriveLetter -eq $letter } | Select-Object -First 1
						if (-not $remoteVolume) {
							$failedCount++
							$line = "$ScriptName`: [$target] Drive $letter was not found or is not a BitLocker-capable volume."
							if (-not $NoConsoleOutput) {
								Write-Host ""
								Write-Warning $line
							}
							$resultLines += $line
							continue
						}

						$conversion = Invoke-CimMethod -InputObject $remoteVolume -MethodName 'GetConversionStatus' -ErrorAction Stop
						$statusName = $conversionNames[[int]$conversion.ConversionStatus]

						if ($statusName -eq 'FullyDecrypted') {
							$line = "$ScriptName`: [$target] Drive $letter is already fully decrypted."
						}
						elseif ($statusName -eq 'DecryptionInProgress') {
							$line = "$ScriptName`: [$target] Drive $letter is already being decrypted ($($conversion.EncryptionPercentage)% still encrypted)."
						}
						else {
							$decryptResult = Invoke-CimMethod -InputObject $remoteVolume -MethodName 'Decrypt' -ErrorAction Stop
							if ($decryptResult.ReturnValue -ne 0) {
								$failedCount++
								$line = "$ScriptName`: [$target] Decrypt failed for drive $letter (return code $($decryptResult.ReturnValue))."
							}
							else {
								$line = "$ScriptName`: [$target] Decryption of drive $letter started (use -Preview to check the progress)."
							}
						}
						if (-not $NoConsoleOutput) { Write-Host $line -ForegroundColor Green }
						$resultLines += $line
					}
				}
			}
		}
		catch {
			$failedCount++
			$line = "$ScriptName`: [$target] Could not manage BitLocker device encryption: $($_.Exception.Message)"
			if (-not $NoConsoleOutput) {
				Write-Host ""
				Write-Warning $line
			}
			$resultLines += $line
		}

		if ($dcomSession) { Remove-CimSession -CimSession $dcomSession }
	}
}

# Change the Registry value first, so that a drive decrypted below does not get encrypted again
if (-not $remoteMode -and ($Enable -or $Disable)) {
	$enabling = $Enable -eq $true

	if (-not $NoConsoleOutput) { Write-Host "`nChecking automatic device encryption status..." -ForegroundColor Cyan }

	try {
		if (-not (Test-Path -LiteralPath $regPath)) {
			New-Item -Path $regPath -Force | Out-Null
		}

		$currentValue = (Get-ItemProperty -LiteralPath $regPath -Name $regName -ErrorAction SilentlyContinue).$regName

		if ($enabling) {
			if ($currentValue -eq 0 -or $null -eq $currentValue) {
				$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Automatic device encryption is already enabled."
				if (-not $NoConsoleOutput) {
					Write-Host ""
					Write-Warning "Automatic device encryption is already enabled."
				}
			}
			else {
				Set-ItemProperty -LiteralPath $regPath -Name $regName -Type DWord -Value 0 -Force -ErrorAction Stop
				$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Automatic device encryption enabled successfully."
				if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Green }
			}
		}
		else {
			if ($currentValue -eq 1) {
				$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Automatic device encryption is already disabled."
				if (-not $NoConsoleOutput) {
					Write-Host ""
					Write-Warning "Automatic device encryption is already disabled."
				}
			}
			else {
				Set-ItemProperty -LiteralPath $regPath -Name $regName -Type DWord -Value 1 -Force -ErrorAction Stop
				$summaryLine = "$ScriptName`: [$env:COMPUTERNAME] Automatic device encryption disabled successfully."
				if (-not $NoConsoleOutput) { Write-Host "`n$summaryLine" -ForegroundColor Green }
			}
		}
		$resultLines += $summaryLine
	}
	catch {
		$failedCount++
		$action = if ($enabling) { 'enable' } else { 'disable' }
		$errorLine = "$ScriptName`: [$env:COMPUTERNAME] Failed to $action automatic device encryption: $($_.Exception.Message)"
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Error $errorLine
		}
		$resultLines += $errorLine
	}
}

if (-not $remoteMode -and $Decrypt) {
	if (-not $bitLockerCmdAvailable) {
		$failedCount++
		$errorLine = "$ScriptName`: [$env:COMPUTERNAME] Get-BitLockerVolume is not available on this edition of Windows, so drives cannot be decrypted by this script."
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Error $errorLine
		}
		$resultLines += $errorLine
	}
	else {
		try {
			$volumes = @(Get-BitLockerVolume -ErrorAction Stop)
		}
		catch {
			$failedCount++
			$volumes = @()
			$errorLine = "$ScriptName`: [$env:COMPUTERNAME] Failed to check drive status: $($_.Exception.Message)"
			if (-not $NoConsoleOutput) {
				Write-Host ""
				Write-Error $errorLine
			}
			$resultLines += $errorLine
		}

		# Decide which drives to decrypt: the ones given with -Drive, or one chosen from a menu
		$decryptTargets = @()
		if ($driveList.Count -gt 0) {
			foreach ($letter in $driveList) {
				$volume = $volumes | Where-Object { $_.MountPoint -eq $letter } | Select-Object -First 1
				if (-not $volume) {
					$failedCount++
					$line = "$ScriptName`: [$env:COMPUTERNAME] Drive $letter was not found or is not a BitLocker-capable volume."
					if (-not $NoConsoleOutput) {
						Write-Host ""
						Write-Warning $line
					}
					$resultLines += $line
				}
				elseif ($volume.VolumeStatus -eq 'FullyDecrypted') {
					$line = "$ScriptName`: [$env:COMPUTERNAME] Drive $letter is already fully decrypted."
					if (-not $NoConsoleOutput) {
						Write-Host ""
						Write-Warning "Drive $letter is already fully decrypted."
					}
					$resultLines += $line
				}
				else {
					$decryptTargets += $volume
				}
			}
		}
		elseif ($volumes.Count -gt 0) {
			$candidates = @($volumes | Where-Object { $_.VolumeStatus -ne 'FullyDecrypted' })

			if ($candidates.Count -eq 0) {
				$line = "$ScriptName`: [$env:COMPUTERNAME] No drives that need decrypting were found."
				Write-Host ""
				Write-Warning "No drives that need decrypting were found."
				$resultLines += $line
			}
			else {
				Write-Host "`nDrives that are not fully decrypted:"
				for ($i = 0; $i -lt $candidates.Count; $i++) {
					Write-Host "$($i + 1). $($candidates[$i].MountPoint)  $($candidates[$i].VolumeStatus) ($($candidates[$i].EncryptionPercentage)% encrypted)"
				}
				Write-Host "A. All of the above"
				Write-Host "`nPress a number or A to continue..." -ForegroundColor Cyan

				while ($true) {
					$key = $Host.UI.RawUI.ReadKey("NoEcho,IncludeKeyDown").Character
					if ($key -match '^[Aa]$') {
						$decryptTargets = $candidates
						break
					}
					if ($key -match '^[1-9]$' -and [int]"$key" -le $candidates.Count) {
						$decryptTargets = @($candidates[[int]"$key" - 1])
						break
					}
					Write-Host ""
					Write-Warning "Invalid input. Please press a number from the list or A..."
				}
			}
		}

		foreach ($volume in $decryptTargets) {
			$mountPoint = $volume.MountPoint

			if ($volume.VolumeStatus -eq 'DecryptionInProgress') {
				$line = "$ScriptName`: [$env:COMPUTERNAME] Drive $mountPoint is already being decrypted."
				if (-not $NoConsoleOutput) { Write-Host "`nDrive $mountPoint is already being decrypted, showing progress..." -ForegroundColor Cyan }
				$resultLines += $line
			}
			else {
				if (-not $NoConsoleOutput) { Write-Host "`nStarting decryption of drive $mountPoint..." -ForegroundColor Cyan }

				$bdeOutput = (& manage-bde.exe -off $mountPoint 2>&1 | Out-String).Trim()
				if ($LASTEXITCODE -ne 0) {
					$failedCount++
					$errorLine = "$ScriptName`: [$env:COMPUTERNAME] manage-bde -off failed for drive $mountPoint (exit code $LASTEXITCODE): $bdeOutput"
					if (-not $NoConsoleOutput) {
						Write-Host ""
						Write-Error $errorLine
					}
					$resultLines += $errorLine
					continue
				}

				$line = "$ScriptName`: [$env:COMPUTERNAME] Decryption of drive $mountPoint started."
				if (-not $NoConsoleOutput) { Write-Host $line -ForegroundColor Green }
				$resultLines += $line
			}

			# With -NoConsoleOutput the decryption keeps running in the background without being watched
			if ($NoConsoleOutput) { continue }

			# manage-bde shows no progress bar for a decrypt, so poll the drive until it is fully decrypted
			try {
				$stalledPolls = 0
				while ($true) {
					$current = Get-BitLockerVolume -MountPoint $mountPoint -ErrorAction Stop

					if ($current.VolumeStatus -eq 'FullyDecrypted') {
						Write-Host "`r$mountPoint is fully decrypted.                                        " -ForegroundColor Green
						$resultLines += "$ScriptName`: [$env:COMPUTERNAME] Drive $mountPoint is fully decrypted."
						break
					}

					# Give up watching if the drive stops decrypting (i.e. it was paused), instead of waiting forever
					if ($current.VolumeStatus -eq 'DecryptionInProgress') { $stalledPolls = 0 }
					else { $stalledPolls++ }
					if ($stalledPolls -ge 5) {
						$failedCount++
						$errorLine = "$ScriptName`: [$env:COMPUTERNAME] Decryption of drive $mountPoint is not progressing (status: $($current.VolumeStatus))."
						Write-Host ""
						Write-Warning $errorLine
						$resultLines += $errorLine
						break
					}

					Write-Host -NoNewline "`r$mountPoint is decrypting, $($current.EncryptionPercentage)% still encrypted...   "
					Start-Sleep -Seconds 3
				}
			}
			catch {
				$failedCount++
				$errorLine = "$ScriptName`: [$env:COMPUTERNAME] Failed to check decryption progress for drive $mountPoint`: $($_.Exception.Message)"
				Write-Host ""
				Write-Error $errorLine
				$resultLines += $errorLine
			}
		}
	}
}

# Save results
if ($SaveResults -and $resultLines.Count -gt 0) {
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

# Exit with an error code if anything failed
if ($failedCount -gt 0) {
	exit 1
}

exit 0

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.
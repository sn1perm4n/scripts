# GitHub repository (Reed Waller): https://github.com/sn1perm4n/scripts/tree/main/powershell_scripts
# This script restarts or shuts down the local machine or one or more remote machines. If no hostname is specified, the local machine is targeted.

# NOTE: Remote operations require PowerShell remoting or WMI access to be enabled on the target machine. Run Enable-PSRemoting on the target or ensure WMI is accessible. Both hostnames and IP addresses are accepted.

# NOTE2: -Abort cancels a pending restart or shutdown previously triggered on the target(s). It is not used alongside -Restart or -Shutdown.

# NOTE3: -Parallel processes all hosts simultaneously. Without it, hosts are processed sequentially. -Parallel is only relevant when targeting multiple hosts.

# NOTE4: Every remote host is tested for connectivity (via ICMP ping) before any operation is attempted or previewed; unreachable hosts are recorded as failures and skipped. This check is skipped for the local machine. Caution: some environments block ICMP by firewall even when the host is otherwise reachable via WinRM/WMI, which could cause a reachable host to be incorrectly skipped here.

# NOTE5: A -Delay greater than 0 (and -Abort) uses shutdown.exe, since Restart-Computer's -Delay is only a polling interval for -Wait and Stop-Computer has no delay parameter. Delayed and aborted remote operations therefore require PowerShell remoting on the target, and shutdown.exe force-closes applications when the delay expires even without -Force.

# Optional flags:
#     -Abort:                           Cancel a pending restart or shutdown on the target(s)
#     -Delay <N>:                       Seconds before the operation executes (default: 0)
#     -Force:                           Force close running applications without prompting
#     -HostFile <PATH>:                 Path to a text file containing one hostname per line
#     -Hostname <NAME> / -IP <ADDRESS>: Target hostname, IP address, or comma-separated list
#     -Interactive:                     Prompt for credentials for remote operations (optional — use if your current session lacks sufficient rights on the target). Password input is hidden via a secure Windows credential dialog.
#     -NoConsoleOutput:                 Suppress console output (requires -SaveResults; cannot be used with -Interactive)
#     -Parallel:                        Process all hosts simultaneously instead of sequentially
#     -Preview:                         Show what would happen for each target without performing the operation (skips credential prompt)
#     -Restart:                         Restart the target(s)
#     -SaveResults <PATH>:              Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)
#     -Shutdown:                        Shut down the target(s)
#     -Help / -?:                       Display this help message

[CmdletBinding(PositionalBinding=$false)]
param (
	[switch]$Abort,
	[int]$Delay = 0,
	[switch]$Force,
	[string]$HostFile,
	[Alias("IP")]
	[string]$Hostname,
	[switch]$Interactive,
	[switch]$NoConsoleOutput,
	[switch]$Parallel,
	[switch]$Preview,
	[switch]$Restart,
	[string]$SaveResults,
	[switch]$Shutdown,
	[switch]$Help
)

# Get the script name for usage/help output
$ScriptName = Split-Path $PSCommandPath -Leaf

# Handle -Help immediately
if ($Help) {
	Write-Host "`nUsage:`n    .\$ScriptName [-Abort] [-Delay <N>] [-Force] [-HostFile <PATH>] [-Hostname <NAME>] [-Interactive] [-NoConsoleOutput] [-Parallel] [-Preview] [-Restart] [-SaveResults <PATH>] [-Shutdown] [-Help]" -ForegroundColor Cyan
	Write-Host "`nOptional flags:" -ForegroundColor Cyan
	Write-Host "  -Abort               Cancel a pending restart or shutdown on the target(s)" -ForegroundColor Cyan
	Write-Host "  -Delay <N>           Seconds before the operation executes (default: 0)" -ForegroundColor Cyan
	Write-Host "  -Force               Force close running applications without prompting" -ForegroundColor Cyan
	Write-Host "  -HostFile <PATH>     Path to a text file containing one hostname per line" -ForegroundColor Cyan
	Write-Host "  -Hostname / -IP      Target hostname, IP address, or comma-separated list" -ForegroundColor Cyan
	Write-Host "  -Interactive         Prompt for credentials for remote operations (optional — use if your current session lacks sufficient rights on the target). Password input is hidden via a secure Windows credential dialog." -ForegroundColor Cyan
	Write-Host "  -NoConsoleOutput     Suppress console output (requires -SaveResults; cannot be used with -Interactive)" -ForegroundColor Cyan
	Write-Host "  -Parallel            Process all hosts simultaneously instead of sequentially" -ForegroundColor Cyan
	Write-Host "  -Preview             Show what would happen for each target without performing the operation (skips credential prompt)" -ForegroundColor Cyan
	Write-Host "  -Restart             Restart the target(s)" -ForegroundColor Cyan
	Write-Host "  -SaveResults <PATH>  Save results to a text file (appends if file exists, with a hostname header identifying the machine the script was run from)" -ForegroundColor Cyan
	Write-Host "  -Shutdown            Shut down the target(s)" -ForegroundColor Cyan
	Write-Host "  -Help                Display this help message" -ForegroundColor Cyan
	Write-Host ""
	exit 0
}

# Validate flag combinations
if ($Restart -and $Shutdown) {
	Write-Host ""
	Write-Warning "-Restart and -Shutdown cannot be used together."
	exit 1
}

if ($Abort -and ($Restart -or $Shutdown)) {
	Write-Host ""
	Write-Warning "-Abort cannot be used with -Restart or -Shutdown. -Abort cancels a previously triggered operation."
	exit 1
}

if (-not $Restart -and -not $Shutdown -and -not $Abort) {
	Write-Host ""
	Write-Warning "No operation specified. Use -Restart, -Shutdown, or -Abort."
	exit 1
}

if ($Hostname -and $HostFile) {
	Write-Host ""
	Write-Warning "-Hostname and -HostFile cannot be used together."
	exit 1
}

# -NoConsoleOutput requires -SaveResults, since without it there's nowhere to record results.
# It also cannot be combined with -Interactive, since that triggers a credential prompt that
# would have no visible context if console output were suppressed.
if ($NoConsoleOutput -and -not $SaveResults) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput requires -SaveResults."
	exit 1
}

if ($NoConsoleOutput -and $Interactive) {
	Write-Host ""
	Write-Error "$ScriptName`: -NoConsoleOutput cannot be used with -Interactive."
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

# Validate -HostFile if specified
if ($HostFile) {
	if (-not (Test-Path $HostFile)) {
		Write-Host ""
		Write-Error "$ScriptName`: The host file does not exist: '$HostFile'"
		exit 1
	}
}

# Validate -Delay
if ($Delay -lt 0) {
	Write-Host ""
	Write-Warning "-Delay cannot be negative."
	exit 1
}

# Build host list
$hosts = @()
if ($Hostname) {
	$hosts = $Hostname -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}
elseif ($HostFile) {
	$hosts = Get-Content $HostFile | ForEach-Object { $_.Trim() } | Where-Object { $_ }
}

# Default to local machine if no hosts specified
$isLocal = $hosts.Count -eq 0
if ($isLocal) {
	$hosts = @($env:COMPUTERNAME)
}

if ($Parallel -and $hosts.Count -eq 1) {
	Write-Host ""
	Write-Warning "-Parallel has no effect when targeting a single host."
}

# Test connectivity to each remote host before proceeding; unreachable hosts are recorded as failures and excluded from the operation
$connectivityResults = @()
if (-not $isLocal) {
	if (-not $NoConsoleOutput) { Write-Host "Checking connectivity to $($hosts.Count) host(s)..." -ForegroundColor Cyan }
	$reachableHosts = @()
	foreach ($h in $hosts) {
		$isReachable = Test-Connection -ComputerName $h -Count 1 -Quiet -ErrorAction SilentlyContinue
		if ($isReachable) {
			$reachableHosts += $h
		}
		else {
			$connectivityResults += [PSCustomObject]@{
				Host = $h
				Success = $false
				Message = "Host unreachable (connectivity check failed)."
			}
		}
	}
	$hosts = $reachableHosts
}

# Prompt for credentials if -Interactive is specified, targeting remote machines, and at least one host is reachable
$cred = $null
if ($Interactive -and -not $isLocal -and -not $Preview -and $hosts.Count -gt 0) {
	$cred = Get-Credential -Message "Enter credentials for remote operation"
	if (-not $cred) {
		Write-Host ""
		Write-Warning "No credentials provided. Exiting."
		exit 1
	}
}

$OutputLines = @()
$successCount = 0
$failCount = 0

$operation = if ($Restart) { "Restart" }
elseif ($Shutdown) { "Shutdown" }
else { "Abort" }

if (-not $NoConsoleOutput) { Write-Host "" }

$processHost = {
	param($targetHost, $op, $forceOp, $delayOp, [System.Management.Automation.PSCredential]$credOp, $isLocalOp)

	$result = [PSCustomObject]@{
		Host = $targetHost
		Success = $false
		Message = ""
	}

	try {
		$params = @{
			ComputerName = $targetHost
			Force = $forceOp
			ErrorAction = "Stop"
		}

		if ($credOp -and -not $isLocalOp) {
			$params.Credential = $credOp
		}

		# shutdown.exe handles -Abort and any delayed operation, since Restart-Computer's -Delay is only a polling interval for -Wait and Stop-Computer has no delay parameter
		if ($op -eq "Abort" -or $delayOp -gt 0) {
			$shutdownArgs = @("/a")
			if ($op -eq "Restart") {
				$shutdownArgs = @("/r", "/t", "$delayOp")
			}
			elseif ($op -eq "Shutdown") {
				$shutdownArgs = @("/s", "/t", "$delayOp")
			}

			if ($forceOp -and $op -ne "Abort") {
				$shutdownArgs += "/f"
			}

			if ($isLocalOp) {
				$shutdownOutput = (& shutdown.exe @shutdownArgs 2>&1 | ForEach-Object { "$_" }) -join " "
				$shutdownExitCode = $LASTEXITCODE
			}
			else {
				$invokeParams = @{
					ComputerName = $targetHost
					ErrorAction = "Stop"
				}

				if ($credOp) {
					$invokeParams.Credential = $credOp
				}

				$remoteResult = Invoke-Command @invokeParams -ArgumentList (, $shutdownArgs) -ScriptBlock {
					param($remoteArgs)
					$remoteOutput = (& shutdown.exe @remoteArgs 2>&1 | ForEach-Object { "$_" }) -join " "
					[PSCustomObject]@{
						ExitCode = $LASTEXITCODE
						Output = $remoteOutput
					}
				}
				$shutdownExitCode = $remoteResult.ExitCode
				$shutdownOutput = $remoteResult.Output
			}

			# Exit code 1116 means no shutdown was in progress, so there was nothing for -Abort to cancel
			if ($op -eq "Abort" -and $shutdownExitCode -eq 1116) {
				$result.Success = $true
				$result.Message = "No pending restart or shutdown was found, so nothing was cancelled."
			}
			elseif ($shutdownExitCode -ne 0) {
				throw "shutdown.exe exited with code $shutdownExitCode`: $shutdownOutput"
			}
			elseif ($op -eq "Abort") {
				$result.Success = $true
				$result.Message = "Pending operation aborted successfully."
			}
			else {
				$result.Success = $true
				$result.Message = "$op scheduled in $delayOp second(s). Use -Abort to cancel it."
			}
		}
		else {
			switch ($op) {
				"Restart" {
					Restart-Computer @params
					$result.Success = $true
					$result.Message = "Restart initiated successfully."
				}
				"Shutdown" {
					Stop-Computer @params
					$result.Success = $true
					$result.Message = "Shutdown initiated successfully."
				}
			}
		}
	}
	catch {
		$result.Success = $false
		$result.Message = $_.Exception.Message
	}

	return $result
}

if ($Preview) {
	$results = @($connectivityResults)
	foreach ($h in $hosts) {
		$message = switch ($operation) {
			"Restart" { "Would restart (Delay=$Delay, Force=$Force)." }
			"Shutdown" { "Would shut down (Delay=$Delay, Force=$Force)." }
			"Abort" { "Would cancel a pending restart/shutdown." }
		}
		if (-not $NoConsoleOutput) { Write-Host "Processing: $h" -ForegroundColor Cyan }
		$results += [PSCustomObject]@{
			Host = $h
			Success = $true
			Message = $message
		}
	}
}
elseif ($Parallel -and $hosts.Count -gt 1) {
	if (-not $NoConsoleOutput) { Write-Host "Processing $($hosts.Count) host(s) in parallel..." -ForegroundColor Cyan }
	$jobs = @()
	foreach ($h in $hosts) {
		$jobs += Start-Job -ScriptBlock $processHost -ArgumentList $h, $operation, $Force, $Delay, $cred, $isLocal
	}
	$results = @($connectivityResults) + @($jobs | Wait-Job | Receive-Job)
	$jobs | Remove-Job
}
else {
	$results = @($connectivityResults)
	foreach ($h in $hosts) {
		if (-not $NoConsoleOutput) { Write-Host "Processing: $h" -ForegroundColor Cyan }
		$results += & $processHost $h $operation $Force $Delay $cred $isLocal
	}
}

foreach ($result in $results) {
	if ($result.Success) {
		if (-not $NoConsoleOutput) { Write-Host "$($result.Host): $($result.Message)" -ForegroundColor Green }
		$OutputLines += "$($result.Host): $($result.Message)"
		$successCount++
	}
	else {
		if (-not $NoConsoleOutput) {
			Write-Host ""
			Write-Warning "$($result.Host): $($result.Message)"
		}
		$OutputLines += "Warning: $($result.Host): $($result.Message)"
		$failCount++
	}
}

$summaryLine = if ($Preview) {
	"$ScriptName`: Preview complete for $operation — $successCount host(s) would be processed, $failCount unreachable."
}
else {
	"$ScriptName`: $operation completed — $successCount succeeded, $failCount failed."
}
if (-not $NoConsoleOutput) {
	if ($failCount -eq 0) {
		Write-Host "`n$summaryLine" -ForegroundColor Green
	}
	else {
		Write-Host ""
		Write-Warning $summaryLine
	}
}
$OutputLines += $summaryLine

# Save results
if ($SaveResults) {
	try {
		while ($OutputLines.Count -gt 0 -and $OutputLines[-1] -eq '') {
			$OutputLines = @($OutputLines | Select-Object -First ($OutputLines.Count - 1))
		}
		$outputString = ($OutputLines -join "`n")
		[System.IO.File]::AppendAllText($SaveResults, "$outputString`n")
		if (-not $NoConsoleOutput) { Write-Host "`n$ScriptName`: Results saved to: $SaveResults" -ForegroundColor Green }
	}
	catch {
		# This warning covers a failure to write to -SaveResults itself, so there's no file left to redirect it into - it always prints to console, even with -NoConsoleOutput, since otherwise it would vanish with no record anywhere
		Write-Host ""
		Write-Warning "Could not save results to '$SaveResults': $($_.Exception.Message)"
	}
}

exit 0

# Read-Host # Uncomment when testing, prevents the script window from closing so you can review the output

# End.
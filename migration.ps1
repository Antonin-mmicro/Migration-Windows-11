$TargetVersion   = "24H2"
$BaseDir         = "$env:ProgramData\_Windows_Upgrade"
$LogDir          = "$BaseDir\logs"
$LogFile         = "$LogDir\upgrade_$(Get-Date -Format 'yyyyMMdd_HHmmss').log"
$TimeoutHours    = 4
$PollIntervalSec = 120

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $entry = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [$Level] $Message"
    Write-Host $entry
    Add-Content -Path $LogFile -Value $entry -ErrorAction SilentlyContinue
}

function Test-Win11RebootReady {

    $result = @{
        Ready     = $false
        Details   = @()
    }

    $wuReboot  = Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired"
    $cbsReboot = Test-Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending"

    if ($wuReboot)  { $result.Details += "WU_RebootRequired" }
    if ($cbsReboot) { $result.Details += "CBS_RebootPending" }

    if (-not $wuReboot -and -not $cbsReboot) {
        return $result
    }

    $btFolder = "$env:SystemDrive\`$WINDOWS.~BT"
    if (-not (Test-Path $btFolder)) {
        return $result
    }
    $result.Details += "BT_Folder_Present"

    $setupHost = Get-Process -Name "SetupHost" -ErrorAction SilentlyContinue
    if ($setupHost) {
        $result.Details += "SetupHost_Still_Running"
        return $result
    }
    $result.Details += "SetupHost_Finished"

    $setupComplete = $false

    $setupActLog = "$btFolder\Sources\Panther\setupact.log"
    if (Test-Path $setupActLog) {
        try {
            $lastLines = Get-Content $setupActLog -Tail 50 -ErrorAction Stop
            if ($lastLines -match "MOUPG.*SetupManager.*Finalize|phase.*finalize|reboot is required|Setup phase: Safe OS") {
                $setupComplete = $true
                $result.Details += "Setup_Finalize_Detected"
            }
        }
        catch { }
    }

    $safeOsPath = "$btFolder\Sources\SafeOS"
    $bootWim    = "$btFolder\Sources\boot.wim"
    if ((Test-Path $safeOsPath) -or (Test-Path $bootWim)) {
        $setupComplete = $true
        $result.Details += "SafeOS_Staged"
    }

    try {
        $pendingBuild = (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -Name "UBR" -ErrorAction SilentlyContinue)
        $setupState   = Get-ItemProperty "HKLM:\SYSTEM\Setup\MoSetup" -ErrorAction SilentlyContinue
        if ($setupState) {
            $result.Details += "MoSetup_Present"
            $setupComplete = $true
        }
    }
    catch { }

    if ($setupComplete) {
        $result.Ready = $true
    }

    return $result
}

function Get-FeatureUpdateStatus {
    try {
        $session  = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $search   = $searcher.Search("IsInstalled=0 AND Type='Software'")

        foreach ($update in $search.Updates) {
            if ($update.Title -match "Windows 11" -or $update.Title -match "Feature update") {
                return @{
                    Found        = $true
                    Title        = $update.Title
                    IsDownloaded = $update.IsDownloaded
                }
            }
        }
        return @{ Found = $false; PossiblyInstalled = $true }
    }
    catch {
        return @{ Found = $false; Error = $_.ToString() }
    }
}

function Get-UpgradeProgressInfo {

    $info = @()
    $btFolder = "$env:SystemDrive\`$WINDOWS.~BT"

    if (Test-Path $btFolder) {
        try {
            $btSizeGB = [math]::Round((Get-ChildItem $btFolder -Recurse -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum / 1GB, 2)
            $info += "BT_Folder=${btSizeGB}Go"
        }
        catch {
            $info += "BT_Folder=present"
        }
    }

    $processes = @("SetupHost","TiWorker","TrustedInstaller","WudfHost","windowsUpdateBox")
    $active = $processes | Where-Object { Get-Process -Name $_ -ErrorAction SilentlyContinue }
    if ($active) {
        $info += "Process=$($active -join ',')"
    }

    $wuStatus = Get-FeatureUpdateStatus
    if ($wuStatus.Found) {
        if ($wuStatus.IsDownloaded) { $info += "WU=Downloaded" }
        else                        { $info += "WU=Downloading" }
    }
    elseif ($wuStatus.PossiblyInstalled) {
        $info += "WU=Installed(pending_reboot?)"
    }

    return ($info -join " | ")
}

foreach ($dir in @($BaseDir, $LogDir)) {
    if (-not (Test-Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
}

Write-Log "========== DEBUT UPGRADE WINDOWS 11 ($TargetVersion) =========="
Write-Log "Execution en tant que : $([System.Security.Principal.WindowsIdentity]::GetCurrent().Name)"

$osInfo = Get-CimInstance Win32_OperatingSystem
Write-Log "OS actuel : $($osInfo.Caption) - Build $($osInfo.BuildNumber)"
Write-Log "Timeout : ${TimeoutHours}h | Poll : toutes les ${PollIntervalSec}s"

$currentBuild = [int](Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion").CurrentBuildNumber
if ($currentBuild -ge 22631) {
    Write-Log "Deja sous Windows 11 23H2+ (Build $currentBuild). Rien a faire." "SUCCESS"
    exit 0
}

$freeGB = [math]::Round((Get-PSDrive ($env:SystemDrive[0])).Free / 1GB, 2)
Write-Log "Espace disque libre : ${freeGB} Go"
if ($freeGB -lt 10) {
    Write-Log "Espace disque insuffisant (minimum 10 Go requis)." "ERROR"
    exit 1
}

Write-Log "Configuration du ciblage Windows Update..."
$regPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
if (-not (Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }

Set-ItemProperty -Path $regPath -Name "TargetReleaseVersion"     -Value 1              -Type DWord  -Force
Set-ItemProperty -Path $regPath -Name "TargetReleaseVersionInfo" -Value $TargetVersion  -Type String -Force
Set-ItemProperty -Path $regPath -Name "ProductVersion"           -Value "Windows 11"    -Type String -Force
Set-ItemProperty -Path $regPath -Name "DisableWUfBSafeguards"    -Value 1              -Type DWord  -Force
Write-Log "Ciblage configure : Windows 11 $TargetVersion"

Write-Log "Deblocage de Windows Update..."
Start-Service -Name wuauserv -ErrorAction SilentlyContinue

$uxPath = "HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings"
if (Test-Path $uxPath) {
    @("PauseUpdatesExpiryTime","PauseFeatureUpdatesStartTime","PauseFeatureUpdatesEndTime",
      "PauseQualityUpdatesStartTime","PauseQualityUpdatesEndTime") | ForEach-Object {
        Remove-ItemProperty -Path $uxPath -Name $_ -ErrorAction SilentlyContinue
    }
}
Write-Log "Windows Update debloque."

Write-Log "Scan initial..."
Start-Process -FilePath "USOClient.exe" -ArgumentList "StartInteractiveScan" -NoNewWindow -Wait -ErrorAction SilentlyContinue
Start-Sleep -Seconds 15

$status = Get-FeatureUpdateStatus
if ($status.Found) {
    Write-Log "Feature update detectee : $($status.Title)"
    try {
        $session  = New-Object -ComObject Microsoft.Update.Session
        $searcher = $session.CreateUpdateSearcher()
        $result   = $searcher.Search("IsInstalled=0 AND Type='Software'")
        foreach ($update in $result.Updates) {
            if ($update.Title -match "Windows 11" -or $update.Title -match "Feature update") {
                if (-not $update.EulaAccepted) {
                    $update.AcceptEula()
                    Write-Log "EULA acceptee pour : $($update.Title)"
                }
            }
        }
    }
    catch {
        Write-Log "Erreur acceptation EULA : $_ (non bloquant)" "WARN"
    }
}
else {
    Write-Log "Feature update pas encore visible — USO la detectera." "WARN"
}

Write-Log "Declenchement du telechargement via USOClient..."
Start-Process -FilePath "USOClient.exe" -ArgumentList "StartDownload" -NoNewWindow -Wait -ErrorAction SilentlyContinue
Start-Sleep -Seconds 5
Start-Process -FilePath "USOClient.exe" -ArgumentList "StartInstall" -NoNewWindow -Wait -ErrorAction SilentlyContinue
Write-Log "Ordres de telechargement et d'installation envoyes a USO."

Write-Log "=== DEBUT DE LA SURVEILLANCE (timeout ${TimeoutHours}h) ==="
$startTime  = Get-Date
$deadline   = $startTime.AddHours($TimeoutHours)
$iteration  = 0
$lastStatus = ""

while ((Get-Date) -lt $deadline) {
    $iteration++

    $rebootCheck = Test-Win11RebootReady
    if ($rebootCheck.Ready) {
        $elapsed = [math]::Round(((Get-Date) - $startTime).TotalMinutes, 1)
        Write-Log "UPGRADE WINDOWS 11 PRETE — REBOOT REQUIS !" "SUCCESS"
        Write-Log "Criteres valides : $($rebootCheck.Details -join ', ')" "SUCCESS"
        Write-Log "Duree totale : ${elapsed} minutes" "SUCCESS"
        Write-Log "========== FIN DU SCRIPT — REBOOT REQUIS ==========" "SUCCESS"
        exit 0
    }

    $progressInfo = Get-UpgradeProgressInfo
    if ($progressInfo -ne $lastStatus -or ($iteration % 15) -eq 0) {
        $elapsed = [math]::Round(((Get-Date) - $startTime).TotalMinutes, 1)
        $detailStr = if ($rebootCheck.Details.Count -gt 0) { " | Checks: $($rebootCheck.Details -join ', ')" } else { "" }
        Write-Log "[Iteration $iteration | ${elapsed}min] $progressInfo$detailStr"
        $lastStatus = $progressInfo
    }

    if (($iteration % 10) -eq 0) {
        Start-Process -FilePath "USOClient.exe" -ArgumentList "StartInstall" -NoNewWindow -Wait -ErrorAction SilentlyContinue
        Write-Log "USOClient StartInstall relance (rappel periodique)."
    }

    Start-Sleep -Seconds $PollIntervalSec
}

$finalCheck = Test-Win11RebootReady
Write-Log "TIMEOUT ATTEINT (${TimeoutHours}h)." "ERROR"
Write-Log "Etat final : $($finalCheck.Details -join ', ')" "ERROR"
Write-Log "Verifications a faire :" "ERROR"
Write-Log "  - Eligibilite Win11 : TPM 2.0, Secure Boot, CPU compatible" "ERROR"
Write-Log "  - Safeguard hold Microsoft sur cette config" "ERROR"
Write-Log "  - Logs : C:\Windows\Logs\WindowsUpdate et C:\`$WINDOWS.~BT\Sources\Panther" "ERROR"
Write-Log "========== FIN DU SCRIPT — TIMEOUT ==========" "ERROR"
exit 1
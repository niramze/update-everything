<#
  Update-Everything.ps1
  Ablauf:
    Phase 1 (lokal, ohne Internet): Neustart-Check, Speicherplatz, Wiederherstellungspunkt
    Phase 2 (Internet): zuerst Verbindungstest - ohne Verbindung wird abgebrochen.
      winget-Apps, Microsoft Store, Windows Update (inkl. Treiber, Firmware,
      optionale Updates, Microsoft-Produkte), Defender, Office, npm, pip,
      VS Code Extensions, .NET Tools, PowerShell-Module, WSL und - falls
      installiert - Chocolatey, Scoop, pipx, rustup.
    Vor jedem Internet-Schritt wird die Verbindung erneut kurz geprueft.
  Aufruf: /update   (oder: update)
  Optionen: -NoReboot     nie automatisch neu starten
            -DryRun       Testlauf: prueft alles, installiert nichts
            -OfflineTest  simuliert fehlendes Internet (zum Testen der Fehlermeldung)
#>
param([switch]$NoReboot, [switch]$DryRun, [switch]$OfflineTest)

$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# --- Als Administrator neu starten, falls noetig ---
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin -and -not $DryRun) {
    Write-Host "Starte mit Administratorrechten neu (UAC bestaetigen)..." -ForegroundColor Yellow
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    if ($NoReboot)    { $argList += '-NoReboot' }
    if ($OfflineTest) { $argList += '-OfflineTest' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    return
}

$logDir = Join-Path $PSScriptRoot 'logs'
New-Item -ItemType Directory -Force $logDir | Out-Null
$log = Join-Path $logDir ("update_{0:yyyy-MM-dd_HH-mm}.log" -f (Get-Date))
if (-not $DryRun) { Start-Transcript -Path $log | Out-Null }

$summary = [System.Collections.Generic.List[object]]::new()
$script:rebootNeeded = $false
function Has($cmd) { [bool](Get-Command $cmd -ErrorAction SilentlyContinue) }

# ---------------------------------------------------------------------------
# Internet-Verbindung pruefen. Gibt $null zurueck wenn OK, sonst den Grund.
# ---------------------------------------------------------------------------
function Get-InternetProblem {
    if ($OfflineTest) { return 'Simulierter Ausfall (-OfflineTest).' }

    $up = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up'
    if (-not $up) { return 'Kein Netzwerkadapter verbunden (WLAN aus, Kabel ab oder Flugmodus an).' }

    $dnsOk = $false
    foreach ($h in 'www.msftconnecttest.com', 'www.google.com') {
        try { [void][Net.Dns]::GetHostAddresses($h); $dnsOk = $true; break } catch {}
    }
    if (-not $dnsOk) { return 'Netzwerk verbunden, aber DNS funktioniert nicht (Router ohne Internet?).' }

    foreach ($u in 'https://www.google.com/generate_204', 'http://www.msftconnecttest.com/connecttest.txt', 'https://www.cloudflare.com/cdn-cgi/trace') {
        try {
            $r = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 6
            if ($r.StatusCode -in 200, 204) { return $null }
        } catch {}
    }
    return 'Server nicht erreichbar (Firewall, Proxy oder WLAN-Anmeldeseite z. B. im Hotel/Zug).'
}

function Stop-NoInternet($reason, $where) {
    Write-Host ""
    Write-Host "################################################################" -ForegroundColor Red
    Write-Host "  ABBRUCH: Keine Internetverbindung $where" -ForegroundColor Red
    Write-Host "  Grund: $reason" -ForegroundColor Red
    Write-Host "  Die lokalen Schritte wurden ausgefuehrt, alle Online-Updates nicht." -ForegroundColor Red
    Write-Host "  Verbindung pruefen und /update erneut starten." -ForegroundColor Red
    Write-Host "################################################################" -ForegroundColor Red
    $summary.Add([pscustomobject]@{Schritt='Internetverbindung'; Status='FEHLT - Abbruch'; Dauer=''})
    Show-Summary
    exit 1
}

function Show-Summary {
    Write-Host "`n==================== ZUSAMMENFASSUNG ====================" -ForegroundColor Green
    $summary | Format-Table -AutoSize
    if (-not $DryRun) { Write-Host "Log: $log"; Stop-Transcript | Out-Null }
    if ($script:rebootNeeded) {
        Write-Host "Ein Neustart ist noetig, um die Updates abzuschliessen." -ForegroundColor Yellow
        if (-not $NoReboot -and -not $DryRun -and (Read-Host "Jetzt neu starten? (j/n)") -eq 'j') { Restart-Computer -Force }
    }
    if (-not $DryRun) { Read-Host "`nEnter zum Schliessen" | Out-Null }
}

function Step($name, [scriptblock]$action, [switch]$Online) {
    Write-Host "`n==== $name ====" -ForegroundColor Cyan
    if ($Online) {
        $problem = Get-InternetProblem
        if ($problem) { Stop-NoInternet $problem "(verloren vor: $name)" }
    }
    if ($DryRun) { Write-Host "(Testlauf - uebersprungen)"; $summary.Add([pscustomobject]@{Schritt=$name; Status='Testlauf'; Dauer=''}); return }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try { & $action; $status = 'OK' }
    catch { Write-Host "Fehler: $_" -ForegroundColor Red; $status = 'FEHLER' }
    $summary.Add([pscustomobject]@{Schritt=$name; Status=$status; Dauer=('{0:mm\:ss}' -f $sw.Elapsed)})
}

# ===========================================================================
# PHASE 1 - LOKAL (kein Internet noetig)
# ===========================================================================
Write-Host "`n######## PHASE 1: Lokale Schritte ########" -ForegroundColor Magenta

Step 'Ausstehender Neustart' {
    $pending = (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
               (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')
    if ($pending) { Write-Host "Achtung: Windows wartet bereits auf einen Neustart. Manche Updates klappen erst danach." -ForegroundColor Yellow }
    else { Write-Host "Kein Neustart ausstehend." }
}

Step 'Speicherplatz' {
    $c = Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':'))
    $freeGB = [math]::Round($c.Free / 1GB, 1)
    Write-Host "Frei auf ${env:SystemDrive}: $freeGB GB"
    if ($freeGB -lt 10) { Write-Host "Warnung: Unter 10 GB frei - grosse Windows-Updates koennten scheitern." -ForegroundColor Yellow }
}

Step 'Wiederherstellungspunkt' {
    try {
        Checkpoint-Computer -Description "Vor /update $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
        Write-Host "Wiederherstellungspunkt erstellt (falls ein Treiber Probleme macht, kannst du zurueck)."
    } catch {
        Write-Host "Kein Wiederherstellungspunkt erstellt: Computerschutz ist aus oder heute wurde schon einer erstellt." -ForegroundColor Yellow
    }
}

# ===========================================================================
# PHASE 2 - INTERNET
# ===========================================================================
Write-Host "`n######## PHASE 2: Online-Updates ########" -ForegroundColor Magenta
Write-Host "Pruefe Internetverbindung..."
$problem = Get-InternetProblem
if ($problem) { Stop-NoInternet $problem '' }
Write-Host "Internetverbindung OK." -ForegroundColor Green
$summary.Add([pscustomobject]@{Schritt='Internetverbindung'; Status='OK'; Dauer=''})

if (Has winget) {
    Step 'winget: Apps' -Online {
        winget source update --disable-interactivity
        winget upgrade --all --include-unknown --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
    }
}

Step 'Microsoft Store Apps' -Online {
    Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName 'MDM_EnterpriseModernAppManagement_AppManagement01' |
        Invoke-CimMethod -MethodName UpdateScanMethod | Out-Null
    Write-Host "Store-Update-Scan angestossen (laeuft im Hintergrund weiter)."
    if (Has winget) { winget upgrade --all --source msstore --silent --accept-package-agreements --accept-source-agreements --disable-interactivity }
}

Step 'Windows Update + Treiber + Firmware' -Online {
    $muId = '7971f918-a847-4430-9279-4a52d1efe18d'   # "Microsoft Update" (Office, .NET, usw.)
    $sm = New-Object -ComObject Microsoft.Update.ServiceManager
    $sm.ClientApplicationID = 'Update-Everything'
    try { $sm.AddService2($muId, 7, '') | Out-Null } catch {}

    $session  = New-Object -ComObject Microsoft.Update.Session
    $session.ClientApplicationID = 'Update-Everything'
    $searcher = $session.CreateUpdateSearcher()
    $searcher.ServerSelection = 3; $searcher.ServiceID = $muId
    Write-Host "Suche Updates (kann ein paar Minuten dauern)..."
    $result = $searcher.Search("IsInstalled=0 and IsHidden=0")

    if ($result.Updates.Count -eq 0) { Write-Host "Keine Windows-Updates gefunden."; return }
    $toInstall = New-Object -ComObject Microsoft.Update.UpdateColl
    foreach ($u in $result.Updates) {
        if (-not $u.EulaAccepted) { $u.AcceptEula() }
        Write-Host " + $($u.Title)"
        [void]$toInstall.Add($u)
    }
    Write-Host "Lade $($toInstall.Count) Update(s) herunter..."
    $dl = $session.CreateUpdateDownloader(); $dl.Updates = $toInstall; [void]$dl.Download()
    Write-Host "Installiere..."
    $inst = $session.CreateUpdateInstaller(); $inst.Updates = $toInstall
    $r = $inst.Install()
    for ($i = 0; $i -lt $toInstall.Count; $i++) {
        $code = $r.GetUpdateResult($i).ResultCode   # 2=OK 3=OK mit Fehlern 4=Fehler
        $txt  = @{2='OK';3='Teilweise';4='Fehler';5='Abgebrochen'}[$code]
        Write-Host (" [{0}] {1}" -f $txt, $toInstall.Item($i).Title)
    }
    if ($r.RebootRequired) { $script:rebootNeeded = $true }
}

Step 'Defender Virensignaturen' -Online { Update-MpSignature -UpdateSource MicrosoftUpdateServer }

$c2r = "$env:ProgramFiles\Common Files\microsoft shared\ClickToRun\OfficeC2RClient.exe"
if (Test-Path $c2r) {
    Step 'Microsoft Office' -Online { & $c2r /update user displaylevel=false forceappshutdown=false; Write-Host "Office-Update gestartet (laeuft im Hintergrund)." }
}

if (Has npm)    { Step 'npm global Pakete' -Online { npm install -g npm@latest; npm update -g } }
if (Has python) {
    Step 'pip Pakete' -Online {
        python -m pip install --upgrade pip
        $outdated = python -m pip list --outdated --format=json | ConvertFrom-Json
        foreach ($p in $outdated) { python -m pip install --upgrade $p.name }
    }
}
if (Has pipx)   { Step 'pipx' -Online { pipx upgrade-all } }
if (Has code)   { Step 'VS Code Extensions' -Online { code --update-extensions } }
if (Has dotnet) { Step '.NET globale Tools' -Online { dotnet tool update --global --all } }
if (Has rustup) { Step 'Rust' -Online { rustup update } }
if (Has choco)  { Step 'Chocolatey' -Online { choco upgrade all -y } }
if (Has scoop)  { Step 'Scoop' -Online { scoop update; scoop update * } }
if (Has wsl)    { Step 'WSL Kernel' -Online { wsl --update } }

Step 'PowerShell-Module' -Online {
    if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue)) {
        Install-PackageProvider -Name NuGet -Force -Scope AllUsers | Out-Null
    }
    Get-InstalledModule -ErrorAction SilentlyContinue | ForEach-Object {
        Write-Host " - $($_.Name)"; Update-Module -Name $_.Name -Force -ErrorAction Continue
    }
}
Step 'PowerShell-Hilfe' -Online { Update-Help -Force -ErrorAction SilentlyContinue }

Show-Summary

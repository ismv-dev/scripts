<#
.SYNOPSIS
    Herramientas Windows 11
.DESCRIPTION
    Script con herramientas comunes de Windows.
#>

# Si no es administrador, se relanza con elevacion automaticamente
if (-not ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -ArgumentList "-NoExit -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
    exit
}

# Si se abrio con doble clic (no hay ventana de consola previa), mantener ventana abierta
if ($host.Name -eq "ConsoleHost" -and $MyInvocation.ScriptName -ne "") {
    $parentProcess = (Get-CimInstance Win32_Process -Filter "ProcessId=$PID").ParentProcessId
    $parentName = (Get-Process -Id $parentProcess -ErrorAction SilentlyContinue).Name
    if ($parentName -eq "explorer") {
        # Relanzar con -NoExit para que la ventana no se cierre
        Start-Process powershell.exe -ArgumentList "-NoExit -ExecutionPolicy Bypass -File `"$PSCommandPath`"" -Verb RunAs
        exit
    }
}

$host.UI.RawUI.WindowTitle = "Reparador Windows 11 - Edicion 2026"

$PSDefaultParameterValues['*:Encoding'] = 'utf8'
# ─────────────────────────────────────────────
# Helpers
# ─────────────────────────────────────────────

function Write-Header {
    param([string]$Title)
    $line = "=" * 54
    Write-Host ""
    Write-Host $line -ForegroundColor Cyan
    Write-Host ("  " + $Title.ToUpper()) -ForegroundColor Cyan
    Write-Host $line -ForegroundColor Cyan
}

function Pause-Continue {
    Write-Host ""
    Write-Host "Presione ENTER para continuar..." -ForegroundColor DarkGray
    $null = Read-Host
}

# ─────────────────────────────────────────────
# SISTEMA
# ─────────────────────────────────────────────

function Invoke-SFC {
    Write-Header "SFC - Comprobacion de archivos del sistema"
    sfc /scannow
}

function Invoke-DISM {
    Write-Header "DISM - Reparacion de imagen del sistema"
    DISM /Online /Cleanup-Image /RestoreHealth
}

function Invoke-Chkdsk {
    Write-Header "CHKDSK - Verificacion de disco"
    Write-Host "NOTA: Si el disco esta en uso, chkdsk se programara para el proximo reinicio." -ForegroundColor Yellow
    chkdsk C: /f
}

function Invoke-Battery {
    Write-Header "Informe de bateria"
    $reportPath = Join-Path $PSScriptRoot "battery-report.html"
    powercfg /energy /output $reportPath
    if (Test-Path $reportPath) {
        Write-Host "Informe guardado en: $reportPath" -ForegroundColor Green
        Start-Process $reportPath
    }
    else {
        Write-Host "No se pudo generar el informe de bateria." -ForegroundColor Red
    }
}

function Invoke-SystemInfo {
    Write-Header "Informe de diagnostico del sistema"
    Write-Host "Generando informe, esto puede tardar unos minutos..." -ForegroundColor Yellow

    $reportPath = Join-Path $PSScriptRoot "informe_sistema.txt"

    $sb = [System.Text.StringBuilder]::new()

    $null = $sb.AppendLine("=" * 54)
    $null = $sb.AppendLine("         INFORME DE DIAGNOSTICO DEL SISTEMA")
    $null = $sb.AppendLine("=" * 54)
    $null = $sb.AppendLine("Fecha: $(Get-Date)")
    $null = $sb.AppendLine("")

    $null = $sb.AppendLine("[SISTEMA OPERATIVO]")
    Get-ComputerInfo | Format-List * | Out-String | ForEach-Object { $null = $sb.AppendLine($_) }

    $null = $sb.AppendLine("[PROCESADOR Y PLACA BASE]")
    Get-CimInstance Win32_BaseBoard  | Format-List * | Out-String | ForEach-Object { $null = $sb.AppendLine($_) }
    Get-CimInstance Win32_Processor  | Format-List * | Out-String | ForEach-Object { $null = $sb.AppendLine($_) }

    $null = $sb.AppendLine("[MEMORIA RAM]")
    Get-CimInstance Win32_PhysicalMemory | Format-List * | Out-String | ForEach-Object { $null = $sb.AppendLine($_) }

    $null = $sb.AppendLine("[ALMACENAMIENTO Y DISCOS]")
    Get-Volume | Format-Table -AutoSize | Out-String | ForEach-Object { $null = $sb.AppendLine($_) }

    $null = $sb.AppendLine("[DRIVERS FIRMADOS]")
    Get-CimInstance Win32_PnPSignedDriver | Format-List * | Out-String | ForEach-Object { $null = $sb.AppendLine($_) }

    $sb.ToString() | Out-File -FilePath $reportPath -Encoding UTF8

    if (Test-Path $reportPath) {
        Write-Host "Informe guardado en: $reportPath" -ForegroundColor Green
        Start-Process notepad.exe $reportPath
    }
    else {
        Write-Host "[ERROR] No se pudo escribir el archivo. Verifica permisos o antivirus." -ForegroundColor Red
    }
}

function Invoke-FullSystem {
    Write-Header "Mantenimiento completo del sistema"
    Invoke-SFC
    Invoke-DISM
    Invoke-Chkdsk
    Write-Host ""
    Write-Host "Mantenimiento de sistema terminado." -ForegroundColor Green
}

# ─────────────────────────────────────────────
# RED
# ─────────────────────────────────────────────

function Test-NetworkConnection {
    Write-Header "Prueba de conectividad"
    ping 8.8.8.8
}

function Test-DNS {
    Write-Header "Comprobacion de DNS"
    Write-Host "--- Cache DNS local ---" -ForegroundColor Cyan
    ipconfig /displaydns
    Pause-Continue
    Clear-Host
    Write-Host "--- NSLookup google.com ---" -ForegroundColor Cyan
    nslookup google.com
}

function Get-IPInfo {
    Write-Header "Informacion de red"
    Write-Host "--- IPCONFIG ---" -ForegroundColor Cyan
    ipconfig /all
    Pause-Continue
    Clear-Host
    Write-Host "--- NETSTAT ---" -ForegroundColor Cyan
    netstat -an
    Pause-Continue
    Clear-Host
    Write-Host "--- NETSH WLAN ---" -ForegroundColor Cyan
    netsh wlan show interfaces
}

function Invoke-IPRenew {
    Write-Header "Renovar concesion IP"
    ipconfig /release
    ipconfig /renew
    Write-Host "IP renovada." -ForegroundColor Green
}

function Invoke-CleanConnection {
    Write-Header "Limpieza de cache DNS y Windows Update"
    ipconfig /flushdns
    Write-Host "Cache DNS limpiado." -ForegroundColor Green
    Stop-Service -Name BITS -Force -ErrorAction SilentlyContinue
    Start-Service -Name BITS -ErrorAction SilentlyContinue
    Write-Host "Servicio BITS reiniciado." -ForegroundColor Green
}

function Invoke-FullNetwork {
    Write-Header "Mantenimiento completo de red"
    Invoke-IPRenew
    Invoke-CleanConnection
    Write-Host ""
    Write-Host "Mantenimiento de red terminado." -ForegroundColor Green
}

function Invoke-LocalAI {
    Write-Header "Inteligencia Artificial Local"

    # Posibles ubicaciones del ejecutable
    $possiblePaths = @(
        "$env:LOCALAPPDATA\Programs\Ollama\ollama.exe",
        "C:\Program Files\Ollama\ollama.exe",
        "C:\Program Files (x86)\Ollama\ollama.exe"
    )

    $ollamaCmd = Get-Command ollama -ErrorAction SilentlyContinue
    if ($ollamaCmd) {
        $exePath = $ollamaCmd.Source
    }
    else {
        $exePath = $possiblePaths | Where-Object { Test-Path $_ } | Select-Object -First 1
    }

    if (-not $exePath) {
        # Descargar instalador
        $url = "https://ollama.com/download/OllamaSetup.exe"
        $dest = Join-Path $env:USERPROFILE "Downloads\OllamaSetup.exe"
        Write-Host "Ollama no encontrado. Descargando instalador..." -ForegroundColor Yellow

        try {
            Start-BitsTransfer -Source $url -Destination $dest -ErrorAction Stop
        }
        catch {
            Write-Host "Start-BitsTransfer fallo, intentando Invoke-WebRequest..." -ForegroundColor Yellow
            try {
                Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -ErrorAction Stop
            }
            catch {
                Write-Host "Error: no se pudo descargar el instalador de Ollama." -ForegroundColor Red
                return
            }
        }

        Write-Host "✓ Ollama descargado en: $dest" -ForegroundColor Green
        Write-Host "Instalando Ollama..." -ForegroundColor Yellow
        $silentArgs = '/S'
        try {
            Start-Process -FilePath $dest -ArgumentList $silentArgs -Wait -ErrorAction Stop
        }
        catch {
            Write-Host "Instalacion interactiva requerida. Ejecutando instalador (ventana visible)..." -ForegroundColor Yellow
            Start-Process -FilePath $dest -Wait
        }

        # Buscar ejecutable tras la instalacion
        $exePath = $possiblePaths | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $exePath) {
            $ollamaCmd = Get-Command ollama -ErrorAction SilentlyContinue
            if ($ollamaCmd) { $exePath = $ollamaCmd.Source }
        }

        if (-not $exePath) {
            Write-Host "No se encontro `ollama.exe` tras la instalacion. Comprueba la instalacion manualmente." -ForegroundColor Red
            return
        }
        Write-Host "✓ Ollama instalado en: $exePath" -ForegroundColor Green
    }
    else {
        Write-Host "Ollama detectado en: $exePath" -ForegroundColor Green
    }

    # Verificar version
    & $exePath --version

    # Funcion auxiliar: esperar a que el puerto 11434 responda
    function Wait-ForPort {
        param(
            [string]$Loopback = '127.0.0.1',
            [int]$Port = 11434,
            [int]$TimeoutSec = 30
        )
        $deadline = (Get-Date).AddSeconds($TimeoutSec)
        while ((Get-Date) -lt $deadline) {
            $test = Test-NetConnection -ComputerName $Loopback -Port $Port -WarningAction SilentlyContinue
            if ($test.TcpTestSucceeded) { return $true }
            Start-Sleep -Seconds 1
        }
        return $false
    }

    # Comprobar si el servidor ya esta escuchando
    $listening = (Get-NetTCPConnection -LocalPort 11434 -State Listen -ErrorAction SilentlyContinue)
    if (-not $listening) {
        Write-Host "Arrancando el servidor de Ollama (serve)..." -ForegroundColor Yellow
        Start-Process -FilePath $exePath -ArgumentList 'serve' -WindowStyle Hidden -ErrorAction SilentlyContinue
        if (-not $?) {
            Write-Host "Error al arrancar con Start-Process, intentando invocar directamente..." -ForegroundColor Yellow
            Start-Process -FilePath $exePath -ArgumentList 'serve' -ErrorAction SilentlyContinue
        }

        Write-Host "Esperando a que 127.0.0.1:11434 responda..." -ForegroundColor Cyan
        if (-not (Wait-ForPort -TimeoutSec 30)) {
            Write-Host "El servidor no respondio en 30s. Consulta logs en $env:LOCALAPPDATA\Ollama" -ForegroundColor Red
        }
        else {
            Write-Host "✓ Servidor Ollama escuchando en 127.0.0.1:11434" -ForegroundColor Green
        }
    }
    else {
        Write-Host "Servidor Ollama ya en ejecucion (puerto 11434 escuchando)." -ForegroundColor Green
    }

    if (-not (Get-NetFirewallRule -DisplayName 'Ollama' -ErrorAction SilentlyContinue)) {
        New-NetFirewallRule -DisplayName 'Ollama' -Direction Inbound -Profile Any -LocalPort 11434 -Protocol TCP -Action Allow -ErrorAction SilentlyContinue
        if ($?) {
            Write-Host "✓ Regla de firewall creada para el puerto 11434" -ForegroundColor Green
        }
        else {
            Write-Host "No se pudo crear la regla de firewall (permiso denegado). Ejecuta el script como Administrador para crearla." -ForegroundColor Yellow
        }
    }
    else {
        Write-Host "Regla de firewall existente: 'Ollama'" -ForegroundColor Cyan
    }

    Write-Host "Estado de Ollama:" -ForegroundColor Cyan
    & $exePath ps
    Write-Host "Modelos disponibles:" -ForegroundColor Cyan
    $listOut = & $exePath list 2>&1 | Out-String
    Write-Host $listOut

    # Obtener memoria fisica libre (bytes)
    $freeKB = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory
    $freeBytes = [int64]$freeKB * 1024

    function Parse_SizeToBytes {
        param([string]$sizeStr)
        if (-not $sizeStr) { return $null }
        $s = $sizeStr.Trim()
        if ($s -eq '-' -or $s -eq '') { return $null }
        if ($s -match '([0-9]+\.?[0-9]*)\s*GB') {
            return [int64]([double]$matches[1] * 1GB)
        }
        elseif ($s -match '([0-9]+)\s*MB') {
            return [int64]([int]$matches[1] * 1MB)
        }
        elseif ($s -match '([0-9]+)\s*KB') {
            return [int64]([int]$matches[1] * 1KB)
        }
        else {
            return $null
        }
    }

    # Parsear la salida de 'ollama list' para modelos locales con tamanio
    $models = @()
    $lines = $listOut -split "`n"
    foreach ($line in $lines) {
        $cols = $line -split '\s{2,}' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' }
        if ($cols.Count -ge 3 -and $cols[0] -ne 'NAME') {
            $name = $cols[0]
            $sizeStr = $cols[2]
            $sizeBytes = Parse_SizeToBytes -sizeStr $sizeStr
            $models += [PSCustomObject]@{ Name = $name; SizeStr = $sizeStr; SizeBytes = $sizeBytes }
        }
    }

    # Filtrar modelos con tamanio conocido y que quepan en memoria (reservando 40%)
    $reserveFactor = 0.6
    $suitable = $models | Where-Object { $_.SizeBytes -and ($_.SizeBytes -lt ($freeBytes * $reserveFactor)) } | Sort-Object SizeBytes

    if ($suitable.Count -gt 0) {
        $chosen = $suitable[0]
        Write-Host "Modelo local adecuado encontrado: $($chosen.Name) (tamanio: $($chosen.SizeStr)). Ejecutando..." -ForegroundColor Yellow
        $out = & $exePath run $chosen.Name 2>&1 | Out-String
        if ($out -match 'unable to allocate' -or $out -match 'unable to allocate CPU buffer' -or $out -match 'error loading model') {
            Write-Host "Error al cargar el modelo: parece faltar memoria o recursos en este equipo." -ForegroundColor Red
            Write-Host "Salida del error:" -ForegroundColor Cyan
            Write-Host $out
            Write-Host "Sugerencia: instale o descargue un modelo mas pequenio o ejecute en una maquina con mas RAM." -ForegroundColor Yellow
        }
    }
    else {
        Write-Host "No se encontro ningun modelo local que quepa en la memoria disponible ($([math]::Round($freeBytes/1GB,2)) GB libre)." -ForegroundColor Yellow
        $pull = Read-Host "¿Desea descargar (pull) un modelo mas pequenio desde la nube ahora? (Y/n)"
        if ($pull -and $pull.ToLower().StartsWith('n')) {
            Write-Host "No se descargo ningun modelo. Finalizando operacion." -ForegroundColor Cyan
        }
        else {
            $defaultModel = Read-Host "Nombre del modelo a descargar (por defecto: qwen2.5:1.5b)"
            if ([string]::IsNullOrWhiteSpace($defaultModel)) { $defaultModel = 'qwen2.5:1.5b' }
            Write-Host "Descargando modelo $defaultModel..." -ForegroundColor Cyan
            $pullOut = & $exePath pull $defaultModel 2>&1 | Out-String
            Write-Host $pullOut
            if ($LASTEXITCODE -eq 0 -or $pullOut -match 'success' -or $pullOut -match 'written' -or $pullOut -match 'pulling') {
                Write-Host "Intentando ejecutar $defaultModel..." -ForegroundColor Cyan
                $cmd = "& '$exePath' run $defaultModel"
                Start-Process -FilePath "powershell.exe" -ArgumentList "-NoExit", "-Command", $cmd
                Write-Host "Se abrio una nueva ventana con 'ollama run $defaultModel'." -ForegroundColor Cyan
                $runOut = & $exePath run $defaultModel 2>&1 | Out-String
                if ($runOut -match 'unable to allocate' -or $runOut -match 'error loading model') {
                    Write-Host "Error al cargar el modelo tras la descarga: falta memoria." -ForegroundColor Red
                    Write-Host $runOut
                }
            }
            else {
                Write-Host "No se pudo descargar el modelo. Revisa la salida anterior." -ForegroundColor Red
            }
        }
    }
}

# ─────────────────────────────────────────────
# DATABASE CONNECTORS
# ─────────────────────────────────────────────

function Invoke-ConnectPostgresDB {
    Write-Header "Conectar a PostgreSQL"
    
    $psqlCmd = Get-Command psql -ErrorAction SilentlyContinue
    if (-not $psqlCmd) {
        Write-Host "psql no encontrado. Instalando PostgreSQL via winget..." -ForegroundColor Yellow
        try {
            & winget install PostgreSQL.PostgreSQL -e
        }
        catch {
            Write-Host "Error instalando PostgreSQL: $_" -ForegroundColor Red
            return
        }

        Start-Sleep -Seconds 2
        $psqlCmd = Get-Command psql -ErrorAction SilentlyContinue
        if (-not $psqlCmd) { Write-Host "No se encontro psql tras la instalacion." -ForegroundColor Red; return }
    }

    $HostIP = Read-Host "Host (por defecto: localhost)"
    if ([string]::IsNullOrWhiteSpace($HostIP)) { $HostIP = 'localhost' }
    $port = Read-Host "Puerto (por defecto: 5432)"
    if ([string]::IsNullOrWhiteSpace($port)) { $port = '5432' }
    $user = Read-Host "Usuario (por defecto: postgres)"
    if ([string]::IsNullOrWhiteSpace($user)) { $user = 'postgres' }
    $db = Read-Host "Base de datos (por defecto: postgres)"
    if ([string]::IsNullOrWhiteSpace($db)) { $db = 'postgres' }

    $secure = Read-Host "Contraseña (se ocultará)" -AsSecureString
    $plainPwd = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))

    # Comprobar existencia de la base de datos
    $env:PGPASSWORD = $plainPwd
    try {
        $check = & "$($psqlCmd.Source)" -h $HostIP -p $port -U $user -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname='$db';" 2>&1
    }
    catch {
        Write-Host "Error al comprobar existencia de la base de datos: $_" -ForegroundColor Red
        Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
        return
    }
    $exists = $check -join "`n"
    if (-not $exists.Trim()) { $exists = '' }

    if ($exists.Trim() -ne '1') {
        Write-Host "La base de datos '$db' no existe. Creando..." -ForegroundColor Yellow
        try {
            & "$($psqlCmd.Source)" -h $HostIP -p $port -U $user -d postgres -c "CREATE DATABASE \"$db\";" 2>&1 | Out-Null
            Write-Host "Base de datos '$db' creada." -ForegroundColor Green
        }
        catch {
            Write-Host "Error creando la base de datos: $_" -ForegroundColor Red
            Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
            return
        }
    }

    # Abrir cliente psql en nueva ventana pasando la contraseña por variable de entorno
    $escapedPlain = $plainPwd -replace "'", "''"
    $childCmd = "Set-Item -Path Env:PGPASSWORD -Value '$escapedPlain'; psql -h $HostIP -p $port -U $user -d $db"
    Start-Process -FilePath "powershell.exe" -ArgumentList "-NoExit", "-Command", $childCmd
    Remove-Item Env:PGPASSWORD -ErrorAction SilentlyContinue
    Write-Host "Cliente psql abierto en nueva ventana" -ForegroundColor Cyan
}

function Invoke-ConnectMySqlDB {
    Write-Header "Conectar a MySQL"

    $mysqlCmd = Get-Command mysql -ErrorAction SilentlyContinue
    if (-not $mysqlCmd) {
        Write-Host "Cliente mysql no encontrado. Instalando MySQL via winget..." -ForegroundColor Yellow
        try {
            & winget install Oracle.MySQL -e
        }
        catch {
            Write-Host "Error instalando MySQL: $_" -ForegroundColor Red
            return
        }

        Start-Sleep -Seconds 2
        $mysqlCmd = Get-Command mysql -ErrorAction SilentlyContinue
        if (-not $mysqlCmd) {
            # Buscar en rutas comunes "Program Files" donde el instalador puede haber colocado mysql.exe
            $possiblePaths = @(
                "$env:ProgramFiles\MySQL\*\bin\mysql.exe",
                "$env:ProgramFiles(x86)\MySQL\*\bin\mysql.exe",
                "$env:ProgramFiles\MySQL Server*\bin\mysql.exe",
                "C:\\Program Files\\MySQL\\*\\bin\\mysql.exe"
            )
            $found = $null
            foreach ($p in $possiblePaths) {
                $match = Get-ChildItem -Path $p -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($match) { $found = $match.FullName; break }
            }
            if (-not $found) {
                Write-Host "No se encontro mysql tras la instalacion." -ForegroundColor Red
                return
            }
            else {
                $mysqlCmd = [PSCustomObject]@{ Source = $found }
            }
        }
    }

    $HostIP = Read-Host "Host (por defecto: localhost)"
    if ([string]::IsNullOrWhiteSpace($HostIP)) { $HostIP = 'localhost' }
    $port = Read-Host "Puerto (por defecto: 3306)"
    if ([string]::IsNullOrWhiteSpace($port)) { $port = '3306' }
    $user = Read-Host "Usuario (por defecto: root)"
    if ([string]::IsNullOrWhiteSpace($user)) { $user = 'root' }
    $db = Read-Host "Base de datos (dejar vacio para no seleccionar)"

    $secure = Read-Host "Contrasenia (se ocultara)" -AsSecureString
    $plainPwd = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))

    if ([string]::IsNullOrWhiteSpace($db)) { $dbArg = "" } else { $dbArg = " $db" }

    # Comprobar existencia de la base de datos si se ingreso nombre
    if (-not [string]::IsNullOrWhiteSpace($db)) {
        $checkCmd = "SELECT SCHEMA_NAME FROM INFORMATION_SCHEMA.SCHEMATA WHERE SCHEMA_NAME = '$db' LIMIT 1;"
        try {
            $existsOut = & $($mysqlCmd.Source) -h $HostIP -P $port -u $user "-p$plainPwd" -N -e $checkCmd 2>&1
        }
        catch {
            Write-Host "Error comprobando existencia de la base de datos: $_" -ForegroundColor Red
            return
        }

        if (-not $existsOut.Trim()) {
            Write-Host "La base de datos '$db' no existe. Creando..." -ForegroundColor Yellow
            $createStmt = "CREATE DATABASE " + [char]96 + $db + [char]96 + ";"
            try {
                & $($mysqlCmd.Source) -h $HostIP -P $port -u $user "-p$plainPwd" -e $createStmt | Out-Null
                Write-Host "Base de datos '$db' creada." -ForegroundColor Green
            }
            catch {
                Write-Host "Error creando la base de datos: $_" -ForegroundColor Red
                return
            }
        }
    }

    # Abrir cliente mysql en nueva ventana pasando la contraseña mediante la variable de entorno MYSQL_PWD
    $escapedPlain = $plainPwd -replace "'", "''"
    $exePath = $mysqlCmd.Source
    $childCmd = "Set-Item -Path Env:MYSQL_PWD -Value '$escapedPlain'; & '$exePath' -h $HostIP -P $port -u $user$dbArg"
    Write-Host "Abriendo cliente mysql en nueva ventana..." -ForegroundColor Cyan
    Start-Process -FilePath "powershell.exe" -ArgumentList "-NoExit", "-Command", $childCmd
    Remove-Item Env:MYSQL_PWD -ErrorAction SilentlyContinue
}
function Invoke-ConnectPostgres {
    return
}

function Invoke-ConnectMySQL {
    return
}

function Invoke-ConnectExternalDB {
    Write-Header "Menu - Conectar a Base de Datos (externa)"

    Write-Host "Seleccione el tipo de base de datos:" -ForegroundColor Cyan
    Write-Host "  1. PostgreSQL"
    Write-Host "  2. MySQL"
    Write-Host "  3. Probar conexion a host/puerto"
    Write-Host "  0. Volver"
    $opt = Read-Host "Opcion (0-3)"

    switch ($opt) {
        "1" { Clear-Host; Invoke-ConnectPostgres }
        "2" { Clear-Host; Invoke-ConnectMySQL }
        "3" {
            $HostIP = Read-Host "Host (por defecto: localhost)"
            if ([string]::IsNullOrWhiteSpace($HostIP)) { $HostIP = 'localhost' }
            $port = Read-Host "Puerto (ingrese el puerto a probar)"
            if ([string]::IsNullOrWhiteSpace($port)) { Write-Host "Puerto invalido." -ForegroundColor Red; return }
            Write-Host "Comprobando conexion a ${HostIP}: ${port}..." -ForegroundColor Yellow
            $test = Test-NetConnection -ComputerName $HostIP -Port $port -WarningAction SilentlyContinue
            if ($test.TcpTestSucceeded) { Write-Host "Conexion OK." -ForegroundColor Green } else { Write-Host "No se pudo conectar." -ForegroundColor Red }
            Pause-Continue
        }
        default { Write-Host "Volviendo al menu anterior." -ForegroundColor Cyan }
    }
}


# ─────────────────────────────────────────────
# MENUS
# ─────────────────────────────────────────────

function Show-SystemMenu {
    do {
        Clear-Host
        Write-Header "Menu - Sistema"
        Write-Host "  1. Comprobar archivos del sistema (SFC)"
        Write-Host "  2. Reparar imagen del sistema (DISM)"
        Write-Host "  3. Verificar errores en disco (Chkdsk)"
        Write-Host "  4. Comprobar bateria"
        Write-Host "  5. Generar informe (Hardware, OS, Drivers)"
        Write-Host "  6. Ejecutar mantenimiento de sistema"
        Write-Host "  7. Volver al menu principal"
        Write-Host "  0. Salir"
        Write-Host ""
        $opt = Read-Host "Seleccione una opcion (0-7)"

        switch ($opt) {
            "1" { Clear-Host; Invoke-SFC; Pause-Continue }
            "2" { Clear-Host; Invoke-DISM; Pause-Continue }
            "3" { Clear-Host; Invoke-Chkdsk; Pause-Continue }
            "4" { Clear-Host; Invoke-Battery; Pause-Continue }
            "5" { Clear-Host; Invoke-SystemInfo; Pause-Continue }
            "6" { Clear-Host; Invoke-FullSystem; Pause-Continue }
            "7" { return }
            "0" { exit }
            default { Write-Host "Opcion invalida." -ForegroundColor Red; Start-Sleep -Seconds 1 }
        }
    } while ($true)
}

function Show-NetworkMenu {
    do {
        Clear-Host
        Write-Header "Menu - Red"
        Write-Host "  1. Comprobar conectividad"
        Write-Host "  2. Comprobar DNS"
        Write-Host "  3. Informacion IP"
        Write-Host "  4. Renovar concesion IP"
        Write-Host "  5. Limpiar cache de Windows Update y DNS"
        Write-Host "  6. Ejecutar mantenimiento de red"
        Write-Host "  7. Volver al menu principal"
        Write-Host "  0. Salir"
        Write-Host ""
        $opt = Read-Host "Seleccione una opcion (0-7)"

        switch ($opt) {
            "1" { Clear-Host; Test-NetworkConnection; Pause-Continue }
            "2" { Clear-Host; Test-DNS; Pause-Continue }
            "3" { Clear-Host; Get-IPInfo; Pause-Continue }
            "4" { Clear-Host; Invoke-IPRenew; Pause-Continue }
            "5" { Clear-Host; Invoke-CleanConnection; Pause-Continue }
            "6" { Clear-Host; Invoke-FullNetwork; Pause-Continue }
            "7" { return }
            "0" { exit }
            default { Write-Host "Opcion invalida." -ForegroundColor Red; Start-Sleep -Seconds 1 }
        }
    } while ($true)
}
function Show-DatabaseMenu {
    
    do {
        Clear-Host
        Write-Header "Menu - Base de datos"
        Write-Host "  1. PostgreSQL"
        Write-Host "  2. MySQL"
        Write-Host "  3. Volver al menu anterior"
        Write-Host "  4. Volver al menu principal"
        Write-Host "  0. Salir"
        Write-Host ""
        $opt = Read-Host "Seleccione una opcion (0-4)"

        switch ($opt) {
            "1" { Clear-Host; Invoke-ConnectPostgresDB; Pause-Continue }
            "2" { Clear-Host; Invoke-ConnectMySqlDB; Pause-Continue }
            "3" { return }
            "4" { Show-MainMenu }
            "0" { exit }
            default { Write-Host "Opcion invalida." -ForegroundColor Red; Start-Sleep -Seconds 1 }
        }
    } while ($true)
    return
}

function Show-ExtrasMenu {
    do {
        Clear-Host
        Write-Header "Menu - Extras"
        Write-Host "  1. Base de datos"
        Write-Host "  2. Inteligencia artificial local"
        Write-Host "  3. Volver al menu principal"
        Write-Host "  0. Salir"
        Write-Host ""
        $opt = Read-Host "Seleccione una opcion (0-3)"

        switch ($opt) {
            "1" { Show-DatabaseMenu }
            "2" { Clear-Host; Invoke-LocalAI; Pause-Continue }
            "3" { return }
            "0" { exit }
            default { Write-Host "Opcion invalida." -ForegroundColor Red; Start-Sleep -Seconds 1 }
        }
    } while ($true)
}

function Show-MainMenu {
    do {
        Clear-Host
        Write-Header "Script de Reparacion de Windows"
        Write-Host "  1. Sistema"
        Write-Host "  2. Redes"
        Write-Host "  3. Ejecutar mantenimiento completo"
        Write-Host "  4. Extras"
        Write-Host "  0. Salir"
        Write-Host ""
        $opt = Read-Host "Seleccione una opcion (0-4)"

        switch ($opt) {
            "1" { Show-SystemMenu }
            "2" { Show-NetworkMenu }
            "3" {
                Clear-Host
                Invoke-FullSystem
                Invoke-FullNetwork
                Write-Host ""
                Write-Host "Mantenimiento completo terminado." -ForegroundColor Green
                Pause-Continue
            }
            "4" { Show-ExtrasMenu }
            "0" { exit }
            default { Write-Host "Opcion invalida." -ForegroundColor Red; Start-Sleep -Seconds 1 }
        }
    } while ($true)
}

# ─────────────────────────────────────────────
# INICIO
# ─────────────────────────────────────────────

Show-MainMenu
@echo off
setlocal enabledelayedexpansion
title Reparador Windows 11 - Edicion 2026
color 0b

net session >nul 2>&1
if %errorLevel% neq 0 (
    echo ERROR: Debes ejecutar este script como Administrador.
    pause
    exit
)

set "PATH=%~dp0"
set "powershell=C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"

:menu
cls
echo ======================================================
echo             SCRIPT DE REPARACION DE WINDOWS
echo ======================================================
echo 1. Sistema
echo 2. Redes
echo 3. Ejecutar mantenimiento completo
echo 0. Salir
echo ======================================================
set /p opt="Seleccione una opcion (1-4): "
if "%opt%"=="0" exit
if "%opt%"=="1" goto system
if "%opt%"=="2" goto network
if "%opt%"=="3" cls & call :full & pause & goto menu

goto menu

:full
call :full-system
call :full-network
echo Mantenimiento completo terminado








:system
cls
echo ====================== Sistema ======================
echo 1. Comprobar archivos del sistema (SFC)
echo 2. Reparar imagen del sistema (DISM)
echo 3. Verificar errores en Disco (Chkdsk)
echo 4. Comprobar bateria
echo 5. Generar Informe (Hardware, OS, Drivers)
echo 6. Ejecutar mantenimiento de sistema
echo 7. Volver
echo 0. Salir
echo ======================================================
set /p opt="Seleccione una opcion (0-7): "

if "%opt%"=="0" exit
if "%opt%"=="1" cls & call :sfc & pause & goto system
if "%opt%"=="2" cls & call :dism & pause & goto system
if "%opt%"=="3" cls & call :chkdsk & pause & goto system
if "%opt%"=="4" cls & call :batery & pause & goto system
if "%opt%"=="5" cls & call :info & pause & goto system
if "%opt%"=="6" cls & call :full-system & pause & goto system
if "%opt%"=="7" goto menu
goto system

:batery
echo ======================= Bateria =======================
powercfg /energy
exit /b

:info
echo Generando informe. Esto puede tardar unos minutos...

set "reportfile=%PATH%\informe_sistema.txt"
type nul > "%reportfile%"

(
echo =====================================================
echo                INFORME DE DIAGNOSTICO
echo =====================================================
echo Fecha: %date% %time%
echo.
echo [DATOS DEL SISTEMA OPERATIVO]
"%powershell%" -command "Get-ComputerInfo | format-list *"
echo.
echo [HARDWARE: PROCESADOR Y PLACA BASE]
"%powershell%" -command "Get-CimInstance Win32_BaseBoard | format-list *"
"%powershell%" -command "Get-CimInstance Win32_Processor | format-list *"
echo.
echo [HARDWARE: MEMORIA RAM]
"%powershell%" -command "Get-CimInstance Win32_PhysicalMemory | format-list *"
echo.
echo [ALMACENAMIENTO Y DISCOS]
"%powershell%" -command "Get-Volume | Format-Table -AutoSize"
echo.
echo [LISTADO DE DRIVERS FIRMADOS]
echo ----------------------------------------------------------------------
"%powershell%" -command "Get-CimInstance Win32_PnPSignedDriver | format-list *"
) > "%reportfile%" 2>&1

if exist "%reportfile%" (
    echo.
    echo Informe en: "%reportfile%"
    start notepad "%reportfile%"
) else (
    echo.
    echo [ERROR] No se pudo escribir el archivo. Verifica que no tengas un antivirus bloqueando la creacion de archivos en el Escritorio.
)
exit /b

:sfc
sfc /scannow
exit /b

:dism
dism /online /cleanup-image /restorehealth
exit /b

:chkdsk
echo Chkdsk se ejecutara en el proximo reinicio si el disco esta en uso.
chkdsk C: /f
exit /b

:full-system
goto sfc
goto dism
goto chkdsk
echo Mantenimiento de sistema terminado
exit /b








:network
cls
echo ======================== Red ========================
echo 1. Comprobar conectividad
echo 2. Comprobar DNS
echo 3. Informacion ip
echo 4. Renovar concesion ip
echo 5. Limpiar cache de Windows Update y DNS
echo 6. Ejecutar mantenimiento de red
echo 7. Volver
echo 0. Salir
echo ======================================================
set /p opt="Seleccione una opcion (0-7): "

if "%opt%"=="0" exit
if "%opt%"=="1" cls & call :test-connection & pause & goto network
if "%opt%"=="2" cls & call :test-dns & pause & goto network
if "%opt%"=="3" cls & call :ip-info & pause & goto network
if "%opt%"=="4" cls & call :ip-renew & pause & goto network
if "%opt%"=="5" cls & call :clean-connection & pause & goto network
if "%opt%"=="6" cls & call :full-network & pause & goto network
if "%opt%"=="7" goto menu
goto network

:test-connection
ping 8.8.8.8
exit /b

:test-dns
ipconfig /displaydns & pause & cls
nslookup google.com
exit /b

:ip-info
echo ======================= IPCONFIG =======================
ipconfig /all & pause & cls
echo ======================= NETSTAT =======================
netstat -an & pause & cls
echo ======================== NETSH ========================
netsh wlan show interfaces
exit /b

:ip-renew
ipconfig /release
ipconfig /renew
exit /b

:clean-connection
ipconfig /flushdns
net stop bits
net start bits
exit /b

:full-network
call :ip-renew
call :clean-connection
echo Mantenimiento de red terminado
exit /b
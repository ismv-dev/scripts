# Windows Tools — Herramientas de mantenimiento para Windows 11

## Propósito

Windows Tools es un conjunto de scripts de mantenimiento y diagnóstico para Windows 11. Incluye dos versiones funcionalmente equivalentes: un script **PowerShell** (`.ps1`) con interfaz de menú interactivo y colores, y un script **Batch** (`.bat`) con menú clásico de consola. Ambos requieren ejecución como **Administrador**.

---

## Contenido

| Archivo | Descripción |
|---------|-------------|
| `windows-tools.ps1` | Versión PowerShell con menú interactivo, colores y funciones avanzadas |
| `windows-tools.bat` | Versión Batch (CMD) con menú clásico, compatible con cualquier Windows |

---

## Requisitos

- **Windows 10/11** (probado en Windows 11 22H2/23H2/24H2)
- **Permisos de Administrador** (obligatorio — los scripts se auto-elevan si es necesario)
- **PowerShell 5.1+** (incluido en Windows) para la versión `.ps1`
- **CMD** (incluido en Windows) para la versión `.bat`

---

## Uso rápido

### Opción A: PowerShell (recomendado)

```powershell
# Opción 1: Click derecho → "Ejecutar con PowerShell" (se auto-eleva a Admin)
# Opción 2: Desde terminal Admin:
Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process -Force
.\windows-tools.ps1
```

> **Nota:** Si haces doble clic en el `.ps1`, se auto-reabre en una ventana que **no se cierra** al terminar (modo `-NoExit`).

### Opción B: Batch (CMD)

```cmd
:: Click derecho → "Ejecutar como administrador"
:: O desde CMD Admin:
windows-tools.bat
```

---

## Menú principal

Ambas versiones presentan el mismo menú principal:

```
======================================================
             SCRIPT DE REPARACIÓN DE WINDOWS
======================================================
1. Sistema
2. Redes
3. Ejecutar mantenimiento completo
0. Salir
======================================================
```

---

## Opciones del menú "Sistema"

| Opción | PowerShell (función) | Batch (etiqueta) | Descripción |
|--------|---------------------|------------------|-------------|
| 1 | `Invoke-SFC` | `:sfc` | `sfc /scannow` — Repara archivos de sistema corruptos |
| 2 | `Invoke-DISM` | `:dism` | `DISM /Online /Cleanup-Image /RestoreHealth` — Repara la imagen del sistema |
| 3 | `Invoke-Chkdsk` | `:chkdsk` | `chkdsk C: /f` — Verifica y repara errores de disco (puede requerir reinicio) |
| 4 | `Invoke-Battery` | `:batery` | `powercfg /energy` — Genera informe de eficiencia energética (`battery-report.html`) |
| 5 | `Invoke-SystemInfo` | `:info` | Genera `informe_sistema.txt` con info completa de HW/SO/Drivers |
| 6 | `Invoke-FullSystem` | `:full-system` | Ejecuta SFC → DISM → Chkdsk en secuencia |
| 7 | — | — | Volver al menú principal |

---

## Opciones del menú "Redes"

| Opción | PowerShell (función) | Batch (etiqueta) | Descripción |
|--------|---------------------|------------------|-------------|
| 1 | `Invoke-FlushDNS` | `:flushdns` | `ipconfig /flushdns` — Limpia caché DNS |
| 2 | `Invoke-ResetTCP` | `:resettcp` | `netsh int ip reset` + `netsh winsock reset` — Resetea pila TCP/IP y Winsock |
| 3 | `Invoke-ResetFirewall` | `:resetfw` | `netsh advfirewall reset` — Restablece firewall a valores por defecto |
| 4 | `Invoke-RenewIP` | `:renewip` | `ipconfig /release` + `/renew` — Renueva DHCP |
| 5 | `Invoke-FullNetwork` | `:full-network` | Ejecuta todas las anteriores en secuencia |
| 6 | — | — | Volver al menú principal |

---

## Mantenimiento completo (Opción 3 del menú principal)

Ejecuta **todo el mantenimiento de sistema** seguido de **todo el mantenimiento de red** en secuencia:

```
SFC → DISM → Chkdsk → FlushDNS → Reset TCP/IP → Reset Winsock → Reset Firewall → Renew IP
```

> **Nota:** `chkdsk C: /f` puede requerir reinicio si la unidad está en uso. El script lo programa automáticamente para el próximo arranque.

---

## Archivos generados

| Archivo | Generado por | Descripción |
|---------|--------------|-------------|
| `battery-report.html` | Opción 4 (Sistema) | Informe de eficiencia energética (abre automáticamente en navegador) |
| `informe_sistema.txt` | Opción 5 (Sistema) | Informe completo: SO, CPU, Placa base, RAM, Discos, Drivers firmados, Red, Servicios, Eventos críticos |

Ambos archivos se guardan en la **misma carpeta** donde se ejecuta el script.

---

## Ejecución silenciosa / automatizada (solo PowerShell)

Puedes invocar funciones individuales directamente desde PowerShell sin menú interactivo:

```powershell
# Cargar las funciones en la sesión actual
. .\windows-tools.ps1

# Ejecutar funciones individuales
Invoke-SFC
Invoke-DISM
Invoke-Chkdsk
Invoke-Battery
Invoke-SystemInfo
Invoke-FullSystem

# Red
Invoke-FlushDNS
Invoke-ResetTCP
Invoke-ResetFirewall
Invoke-RenewIP
Invoke-FullNetwork
```

> **Nota:** Debes ejecutar PowerShell **como Administrador** antes de cargar el script.

---

## Solución de problemas

| Problema | Solución |
|----------|----------|
| "Debes ejecutar este script como Administrador" | Click derecho → "Ejecutar como administrador" |
| PowerShell bloquea la ejecución (`Restricted`) | Ejecuta: `Set-ExecutionPolicy -ExecutionPolicy Bypass -Scope Process -Force` |
| El script se cierra al terminar (doble clic en .ps1) | Es comportamiento normal. Usa click derecho → "Ejecutar con PowerShell" o ejecuta desde terminal Admin |
| `chkdsk` dice "volumen en uso" | Es normal: se programa para el próximo reinicio. Reinicia el PC. |
| PowerShell no encuentra `Get-ComputerInfo` | Requiere Windows 10 1809+ / Windows 11. En versiones antiguas usa `systeminfo` (versión Batch). |

---

## Estructura del código (PowerShell)

```text
windows-tools.ps1
├── Auto-elevación a Admin (si no lo es)
├── Auto-NoExit al hacer doble clic
├── Helpers: Write-Header, Pause-Continue
├── Sistema:
│   ├── Invoke-SFC
│   ├── Invoke-DISM
│   ├── Invoke-Chkdsk
│   ├── Invoke-Battery
│   ├── Invoke-SystemInfo
│   └── Invoke-FullSystem
├── Red:
│   ├── Invoke-FlushDNS
│   ├── Invoke-ResetTCP
│   ├── Invoke-ResetFirewall
│   ├── Invoke-RenewIP
│   └── Invoke-FullNetwork
└── Menú interactivo principal (do/until)
```

---

## Licencia

MIT License — Uso libre, modificación y distribución permitida.

---

## Autor

**ismv-dev** — [github.com/ismv-dev/scripts](https://github.com/ismv-dev/scripts)
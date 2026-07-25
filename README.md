# Scripts — Colección de utilidades multiplataforma

Repositorio centralizado de scripts de automatización, mantenimiento y productividad para **Windows**, **macOS** y **Linux**.

---

## Estructura del repositorio

```
scripts/
├── cc-router/          # Selector interactivo de modelos OpenRouter para Claude Code (macOS/Linux)
│   ├── cc-router.sh    # Script principal (bash)
│   ├── setup.sh        # Instalación automática
│   └── README.md       # Documentación completa
│
├── windows-tools/      # Herramientas de mantenimiento Windows 11 (PowerShell + Batch)
│   ├── windows-tools.ps1   # Versión PowerShell (menú interactivo, colores)
│   ├── windows-tools.bat   # Versión Batch/CMD (menú clásico)
│   └── README.md       # Documentación completa
│
└── README.md           # Este archivo
```

---

## Proyectos incluidos

### 🤖 [cc-router](./cc-router/) — Selector de modelos OpenRouter para Claude Code
**Plataforma:** macOS / Linux (bash)

Selector interactivo que permite:
- Gestionar lista de modelos OpenRouter guardados
- Ordenar por precio, velocidad, puntuación (con API key de Artificial Analysis)
- Establecer modelos por defecto por categoría (agentic, coding, speed)
- Lanzar `claude` con el modelo seleccionado automáticamente

```bash
# Instalación rápida (auto-instala Claude Code, configura shell, verifica)
git clone --depth=1 https://github.com/ismv-dev/scripts.git && chmod +x ./scripts/setup.sh && ./scripts/setup.sh
```

[📖 Ver documentación completa](./cc-router/README.md)

---

### 🪟 [windows-tools](./windows-tools/) — Mantenimiento y diagnóstico Windows 11
**Plataforma:** Windows 10/11 (PowerShell 5.1+ / CMD)

Dos versiones funcionalmente equivalentes:
- **`windows-tools.ps1`** — PowerShell con menú interactivo, colores, auto-elevación a Admin, auto-NoExit al doble clic
- **`windows-tools.bat`** — Batch/CMD clásico, compatible con cualquier Windows

**Funciones incluidas:**
| Categoría | Herramientas |
|-----------|--------------|
| **Sistema** | SFC, DISM, Chkdsk, Informe batería, Informe sistema completo (HW/SO/Drivers), Mantenimiento completo |
| **Red** | Flush DNS, Reset TCP/IP, Reset Winsock, Reset Firewall, Renovar DHCP, Mantenimiento completo de red |

[📖 Ver documentación completa](./windows-tools/README.md)

---

## Instalación global (opcional)

Clona el repositorio donde prefieras y añade los scripts a tu PATH:

```bash
# Linux/macOS
git clone --depth=1 https://github.com/ismv-dev/scripts.git ~/scripts
echo 'export PATH="$HOME/scripts/cc-router:$PATH"' >> ~/.zshrc  # o ~/.bashrc
source ~/.zshrc

# Windows (PowerShell Admin)
git clone --depth=1 https://github.com/ismv-dev/scripts.git $env:USERPROFILE\scripts
# Añade $env:USERPROFILE\scripts\windows-tools a tu PATH del sistema
```

---

## Requisitos por proyecto

| Proyecto | Requisitos |
|----------|------------|
| **cc-router** | `bash`, `claude` (Claude Code CLI), `curl`, `jq` (opcional, para Artificial Analysis) |
| **windows-tools** | Windows 10/11, **Administrador**, PowerShell 5.1+ o CMD |

---

## Contribuir

1. Fork del repo
2. Crea una rama: `git checkout -b feature/nueva-herramienta`
3. Añade tu script en su carpeta correspondiente (o crea una nueva)
4. Incluye `README.md` en la carpeta del proyecto
5. PR con descripción clara

---

## Licencia

**MIT License** — Uso libre, modificación y distribución permitida.

---

## Autor

**ismv-dev** — [github.com/ismv-dev](https://github.com/ismv-dev)
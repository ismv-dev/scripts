# CC-Router — Enrutador de Modelos OpenRouter para Claude Code

**CC-Router** es una herramienta integral de línea de comandos diseñada para gestionar modelos de [OpenRouter](https://openrouter.ai), perfiles de contexto aislados, métricas de rendimiento de [Artificial Analysis](https://artificialanalysis.ai) y lanzar [Claude Code](https://docs.anthropic.com/en/docs/claude-code) enrutado dinámicamente con cualquier modelo compatible.

---

## 🚀 Instalación Rápida

Ejecuta el instalador automatizado en tu terminal (macOS / Linux):

```bash
git clone --depth=1 https://github.com/ismv-dev/scripts.git && chmod +x ./scripts/setup.sh && ./scripts/setup.sh
```

El script `setup.sh` se encarga de:
1. **Validar dependencias** (`curl`, `jq`) y verificar/instalar Claude Code mediante el instalador oficial (`curl -fsSL https://claude.ai/install.sh | bash`).
2. **Configurar la integración de shell** añadiendo la carga automática a `.zshrc`, `.zprofile`, `.bashrc`, `.bash_profile`, `.profile` o `config.fish`.
3. **Instalar autocompletado nativo** para Zsh, Bash y Fish.
4. **Inicializar la estructura de configuración** en `~/.config/cc-router/`.
5. **Ejecutar una prueba de verificación** (`smoke test`).

---

## 📦 Instalación Manual

1. Clona el repositorio o descarga `cc-router.sh`:
   ```bash
   git clone --depth=1 https://github.com/ismv-dev/scripts.git
   ```
2. Añade la siguiente línea a tu archivo de configuración (`~/.zshrc` o `~/.bashrc`):
   ```bash
   source /ruta/hacia/cc-router/cc-router.sh
   ```
3. Recarga tu terminal:
   ```bash
   exec $SHELL
   ```

---

## ⚙️ Estructura de Archivos y Configuración

Toda la configuración se almacena de forma estructurada en `~/.config/cc-router/`:

```text
~/.config/cc-router/
├── config.yaml          # Claves de API (OpenRouter, Artificial Analysis) y ajustes globales
├── states.json          # Estado unificado (perfil activo, timestamp de verificación, modelos vistos)
├── profiles/            # Perfiles independientes de modelos y valores predeterminados
│   ├── default.json     # Perfil por defecto (modelos guardados, favoritos, tags, notas y defaults)
│   └── <perfil>.json    # Perfiles adicionales creados por el usuario (work, research, etc.)
├── history.json         # Historial de ejecuciones y lanzamientos con timestamps
└── analysis.json        # Caché local de métricas de Artificial Analysis (TTL configurable)
```

---

## 📖 Referencia Completa de Comandos

### 1. Lanzamiento y Selección de Modelos

| Comando | Descripción |
|---|---|
| `cc-router` | Abre el **selector interactivo** con búsqueda difusa (fuzzy search) y modelos favoritos. |
| `cc-router <proveedor/modelo>` | Lanza Claude Code directamente con el modelo especificado. |
| `cc-router <ID>` | Lanza directamente utilizando el **ID numérico estable** del modelo. |
| `cc-router last` | Relanza inmediatamente el último modelo utilizado. |
| `cc-router --dry-run` | **Simula** la selección y muestra las variables de entorno sin ejecutar `claude`. |

```bash
cc-router                            # Selector interactivo
cc-router anthropic/claude-opus-5    # Lanzamiento directo
cc-router 2                          # Lanzamiento por ID numérico
cc-router last                       # Relanzar el último modelo usado
cc-router 1 --dry-run                # Simular resolución de variables
```

---

### 2. Gestión de Modelos

#### `cc-router list` / `cc-router ls`
Muestra los modelos guardados en el perfil activo con sus IDs estables, notas, precios y métricas.

```bash
cc-router list                       # Vista estándar con métricas clave
cc-router list -c, --compact         # Vista compacta en una línea
cc-router list -v, --verbose         # Vista detallada con todos los benchmarks
cc-router list -r, --raw             # Salida en bruto (solo slugs de modelos)
cc-router list --order-by-speed      # Ordenar por tokens/segundo
cc-router list --order-by-price      # Ordenar por precio más económico (Price/1M)
cc-router list --order-by-coding     # Ordenar por índice de programación (Coding Index)
cc-router list --order-by-agentic    # Ordenar por capacidad agéntica (Intelligence Index)
cc-router list --order-by-tokens-per-sec
cc-router list --order-by-intelligence
```

#### `cc-router add`
Añade un nuevo modelo al perfil activo. Valida automáticamente la existencia del slug en el catálogo de OpenRouter.

```bash
cc-router add openai/gpt-5.6-sol
cc-router add anthropic/claude-sonnet-5 --note "Modelo principal de desarrollo" --fav
cc-router add mistralai/mistral-large-2411 --tag backend --tag fast
cc-router add custom/model --no-validate    # Omitir validación de API
cc-router add openai/gpt-5.6-terra --dry-run # Simular sin guardar
```

#### `cc-router rm` / `cc-router remove` / `cc-router del`
Elimina uno o varios modelos por nombre o por ID numérico.

```bash
cc-router rm 3                       # Eliminar por ID
cc-router rm openai/gpt-5.6-sol      # Eliminar por nombre
cc-router rm 2 4 5                   # Eliminar múltiples modelos simultáneamente
cc-router rm 3 --dry-run             # Simular eliminación
```

#### `cc-router fav`
Gestiona modelos favoritos (marcados con `*` en el selector interactivo).

```bash
cc-router fav                        # Listar modelos favoritos
cc-router fav 2                      # Marcar modelo ID 2 como favorito
cc-router fav remove 2               # Desmarcar de favoritos
cc-router fav toggle 2               # Alternar estado de favorito
```

#### `cc-router tag` / `cc-router tags`
Organiza modelos mediante etiquetas personalizadas.

```bash
cc-router tag                        # Listar todos los tags asignados
cc-router tag 1 coding python        # Asignar tags 'coding' y 'python' al modelo ID 1
cc-router tag remove 1 python        # Remover tag 'python' del modelo ID 1
```

#### `cc-router note`
Añade o consulta notas descriptivas asociadas a cada modelo.

```bash
cc-router note                       # Listar todas las notas guardadas
cc-router note 1 "Ideal para refactorización en TypeScript"
cc-router note remove 1              # Eliminar la nota del modelo ID 1
```

#### `cc-router models`
Consulta en tiempo real los lanzamientos de modelos más recientes registrados en Artificial Analysis agrupados por proveedor.

```bash
cc-router models                     # Top 3 modelos recientes de los proveedores principales
cc-router models -c 5                # Top 5 modelos por proveedor
cc-router models --all               # Mostrar todos los proveedores del catálogo
cc-router models -a 2                # Añadir directamente el modelo en la posición 2
```

---

### 3. Modelos Predeterminados y Enrutamiento por Categoría

Permite fijar modelos por defecto para la sesión global, categorías específicas de Claude Code o directorios particulares:

```bash
cc-router default                    # Ver todos los defaults actuales
cc-router default openai/gpt-5.6-sol # Establecer modelo global predeterminado
cc-router default --opus anthropic/claude-opus-5       # Alias categoría Opus
cc-router default --sonnet anthropic/claude-sonnet-5   # Alias categoría Sonnet
cc-router default --haiku anthropic/claude-haiku-5     # Alias categoría Haiku
cc-router default --subagent openai/gpt-5.6-terra      # Modelo para subagentes
cc-router default --fast openrouter/auto               # Modelo para tareas rápidas
cc-router default --dir anthropic/claude-sonnet-5      # Default local para el directorio actual (.cc-router)
```

---

### 4. Gestión de Perfiles de Contexto (`profile`)

Permite mantener colecciones independientes de modelos, favoritos, tags, notas y defaults (por ejemplo: `work`, `coding`, `writing`, `testing`).

```bash
cc-router profile                    # Listar perfiles disponibles (* = activo)
cc-router profile load work          # Cambiar al perfil 'work'
cc-router profile save work "Entorno de desarrollo" # Guardar configuración actual como perfil
cc-router profile show work          # Inspeccionar modelos y defaults del perfil 'work'
cc-router profile copy work testing  # Duplicar perfil
cc-router profile rename test eval   # Renombrar perfil
cc-router profile rm testing         # Eliminar perfil
cc-router profile current            # Mostrar nombre del perfil activo
```

---

### 5. Métricas, Comparación y Benchmarks

#### `cc-router compare`
Compara métricas lado a lado entre dos modelos (precios de entrada/salida, velocidad tokens/s, TTFT, índices de inteligencia, coding, MMLU Pro, GPQA, LiveCodeBench, etc.).

```bash
cc-router compare anthropic/claude-opus-5 openai/gpt-5.6-sol
cc-router compare 1 3
```

#### `cc-router cost`
Calcula el costo estimado de una cantidad de tokens para todos los modelos guardados (asumiendo ratio 3:1 entrada/salida).

```bash
cc-router cost                       # Estimación base para 1,000,000 tokens
cc-router cost --tokens 50000        # Estimación para 50,000 tokens
cc-router cost -t 250000             # Estimación para 250,000 tokens
```

#### `cc-router bench`
Ejecuta un benchmark real con Claude Code midiendo latencia de respuesta y velocidad de generación (tokens/segundo).

```bash
cc-router bench -m anthropic/claude-opus-5
cc-router bench -m 1 -p "Escribe una función de quicksort en Rust" -n 5
```

#### `cc-router history`
Consulta el historial de ejecuciones y modelos utilizados.

```bash
cc-router history                    # Últimas 20 ejecuciones
cc-router history -n 50              # Últimas 50 ejecuciones
cc-router history --all              # Historial completo
```

#### `cc-router check-models`
Fuerza una comprobación inmediata de nuevos modelos lanzados en Artificial Analysis.

```bash
cc-router check-models
```

---

### 6. Configuración, Exportación y Mantenimiento

#### `cc-router api-key`
Configura o consulta la API key de OpenRouter.

```bash
cc-router api-key sk-or-v1-xxxxxxxxxxxx
cc-router api-key                    # Muestra la clave actual enmascarada
```

#### `cc-router analysis-key`
Configura o consulta la API key de Artificial Analysis.

```bash
cc-router analysis-key aa_xxxxxxxxxxxx
cc-router analysis-key               # Muestra la clave actual
```

#### `cc-router max-output`
Define el límite de tokens de salida (`ANTHROPIC_MAX_OUTPUT_TOKENS`).

```bash
cc-router max-output 32000
cc-router max-output                 # Muestra el límite configurado
```

#### `cc-router cache-ttl`
Configura el tiempo de vida en segundos de la caché de métricas de Artificial Analysis.

```bash
cc-router cache-ttl 1800             # Caché de 30 minutos (default: 600s / 10m)
```

#### `cc-router save`
Persiste las variables de entorno de Claude Code directamente en tu archivo de configuración de shell (`.zshrc`, `.bashrc` o `config.fish`).

```bash
cc-router save                       # Guarda variables en la configuración de la shell
cc-router save --show                # Muestra qué variables se exportarían
cc-router save --force               # Sobrescribe bloque previo sin preguntar
cc-router save --dry-run             # Simula la escritura
```

#### `cc-router export` & `cc-router import`
Exporta o importa la configuración completa y los modelos a/desde un archivo JSON.

```bash
cc-router export -o backup.json      # Exportar configuración
cc-router import -i backup.json      # Importar configuración
```

#### `cc-router purge`
Restablece `cc-router` a su estado de fábrica original. Elimina perfiles personalizados, limpia claves de API, resetea historiales y desvincula las variables del archivo de shell (requiere confirmación interactiva `y/N` o flag `--force`).

```bash
cc-router purge                      # Pide confirmación explícita
cc-router purge --force              # Reseteo forzado sin confirmación
cc-router purge --dry-run            # Simula las acciones que se ejecutarían
```

#### `cc-router update`
Descarga y actualiza automáticamente `cc-router` a la última versión disponible desde el repositorio Git.

```bash
cc-router update
```

---

## ⌨️ Autocompletado (Tab)

`cc-router` incluye soporte completo de autocompletado con la tecla `<Tab>`:

- **Zsh (macOS / Linux)**: Autocompletado nativo enriquecido mediante `compdef` con descripciones de comandos, modelos guardados, perfiles y flags.
- **Bash**: Autocompletado mediante `complete -F`.
- **Fish**: Script nativo instalado en `~/.config/fish/completions/cc-router.fish`.

---

## 📄 Licencia

MIT License. Desarrollado para optimizar el flujo de trabajo con Claude Code y OpenRouter.
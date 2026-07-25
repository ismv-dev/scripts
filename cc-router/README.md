# CC-Router — Enrutador interactivo de modelos OpenRouter para Claude Code

## Propósito

CC-Router simplifica el cambio de modelos en Claude Code cuando usas OpenRouter. En lugar de tener que recordar rutas de modelos o editar configuraciones manualmente, este script te permite seleccionar modelos de una lista guardada, agregar nuevos, ordenarlos por precio/velocidad/puntuación, y lanzar Claude Code con el modelo elegido automáticamente.

---

## Instalación simple

Ejecuta este comando en tu terminal (MacOS/Linux):

```bash
git clone --depth=1 https://github.com/ismv-dev/scripts.git && chmod +x ./scripts/setup.sh && ./scripts/setup.sh
```

El script `setup.sh` realiza automáticamente:
1. **Verifica/instala Claude Code** — Detecta si está instalado; si no, ofrece instalarlo vía npm o Homebrew
2. **Configura la integración con la shell** — Añade `source cc-router.sh` a `.zshrc`, `.bashrc`, `.bash_profile`, `.profile`, `.zprofile` y `config.fish` según lo que tengas instalado
3. **Ejecuta prueba de humo** — Verifica que `cc-router help` funciona correctamente

## Instalación manual

### Requisitos

- **Claude Code** instalado (`claude` disponible en PATH)
- **curl** (para descargar datos de Artificial Analysis)
- **jq** (para procesar JSON de Artificial Analysis; opcional si no usas `analysis-key`)

### 1. Clonar el repositorio

```bash
git clone --depth=1 https://github.com/ismv-dev/scripts.git
```

### 2. Opcional: mover solo la carpeta cc-router

```bash
cp -r scripts/cc-router/cc-router.sh ~
```

### 3. Agregar a la shell

Añade esta línea a tu `~/.zshrc` o `~/.bashrc`:

```bash
source ~/cc-router.sh
```

Luego reinicia tu terminal o ejecuta `source ~/.zshrc`.

---

## Comandos

### `cc-router`

Lanza el selector interactivo de modelos. Muestra la lista numerada y te permite elegir uno. Luego inicia Claude Code con el modelo seleccionado enrutado a través de OpenRouter.

```
cc-router
```

También puedes pasar un modelo directamente sin interactividad:

```
cc-router openai/gpt-5.6-sol
```

Si configuraste un modelo por defecto con `cc-router default`, se usará ese modelo automáticamente al ejecutar `cc-router` sin argumentos.

---

### `cc-router models`

Lista los modelos más recientes por proveedor usando datos de Artificial Analysis. Requiere tener configurada la API key con `cc-router analysis-key`.

```
cc-router models                # top 3 modelos por proveedor (default)
cc-router models -c 5           # top 5 modelos por proveedor
cc-router models --all          # muestra todos los proveedores (no solo los principales)
```

**Banderas:**

| Bandera | Descripción |
|---|---|
| `-c <n>` | Número de modelos a mostrar por proveedor (default: 3) |
| `--all` | Incluye todos los proveedores, no solo los principales (anthropic, openai, google, deepseek, kimi, alibaba) |

**Ejemplo de salida:**

```
Anthropic:
    - claude-opus-5
    - claude-sonnet-5
    - claude-haiku-5

OpenAI:
    - gpt-5.6-sol
    - gpt-5.6-terra
    - gpt-5.6-luna

Google:
    - gemini-2.5-pro
    - gemini-2.5-flash
    - gemini-2.0-flash
```

---

### `cc-router api-key`

Guarda tu API key de OpenRouter en el archivo de configuración (`~/.config/cc-router.conf`).

```
cc-router api-key sk-or-v1-tu-api-key
```

Sin argumentos, muestra la key actual (oculta parcialmente):

```
cc-router api-key
```

---

### `cc-router analysis-key`

Guarda tu API key de **Artificial Analysis** para acceder a funcionalidades avanzadas: ordenar por precio/velocidad/puntuación, ver datos detallados de cada modelo, y validar el máximo de tokens de salida.

```
cc-router analysis-key aa_tu-api-key
```

Sin argumentos, muestra la key actual:

```
cc-router analysis-key
```

---

### `cc-router list`

Muestra la lista de modelos guardados con su **ID numérico**, nombre, proveedor y datos de análisis (si se configuró la API key de Artificial Analysis).

```
cc-router list
```

Ejemplo de salida:

```
ID  MODEL               PROVIDER     PRICE/M  TOK/S    INTEL    CODING
1   claude-fable-5      anthropic    20       58.306   59.9     76.5
2   gpt-5.6-sol         openai       11.25    65.767   55.9     77.2
```

**Banderas:**

| Bandera | Descripción |
|---|---|
| `--raw` | Muestra la lista en bruto (solo los slugs, sin formato) |
| `--verbose` | Muestra cada modelo en formato YAML con todas las evaluaciones disponibles |
| `--order-by-intelligence` | Ordena por índice de inteligencia (necesita `analysis-key`) |
| `--order-by-agentic` | Ordena por índice de capacidad agéntica |
| `--order-by-coding` | Ordena por índice de capacidad de código |
| `--order-by-speed` | Ordena por velocidad (tokens/segundo) |
| `--order-by-price` | Ordena por precio (más barato primero; necesita `analysis-key`) |
| `--order-by-tokens-per-sec` | Ordena por tokens por segundo (más rápido primero; necesita `analysis-key`) |


---

### `cc-router add`

Agrega un modelo a la lista guardada (`~/.config/openrouter-models.txt`).

```
cc-router add proveedor/modelo
```

Ejemplo:

```
cc-router add anthropic/claude-sonnet-5
```

---

### `cc-router rm`

Elimina un modelo de la lista. Puedes usar el nombre completo o el **ID numérico** de la lista.

```
cc-router rm anthropic/claude-sonnet-5
cc-router rm 3   # elimina el modelo con ID 3
```

---

### `cc-router default`

Configura modelos por defecto para diferentes categorías. Sin argumentos, muestra los valores actuales.

```
cc-router default                        # muestra defaults actuales
cc-router default openai/gpt-5.6-sol     # establece default global
cc-router default --opus anthropic/claude-opus-5
cc-router default --sonnet anthropic/claude-sonnet-5
cc-router default --haiku anthropic/claude-haiku-5
cc-router default --subagent openai/gpt-5.6-terra
cc-router default --fast openai/gpt-5.6-flash
```

Los defaults se guardan en `~/.config/cc-router.conf`.

---

### `cc-router max-output`

Define el número máximo de tokens de salida para Claude Code. Si tienes configurada la API key de Artificial Analysis, validará automáticamente que el valor no exceda el límite del modelo por defecto.

```
cc-router max-output            # muestra el valor actual
cc-router max-output 32000      # establece 32000 tokens
```

---

### `cc-router help`

Muestra la ayuda completa con todas las opciones y ejemplos.

---

## Mantenimiento de la lista de modelos

La lista de modelos se guarda en `~/.config/openrouter-models.txt`. Puedes editarla manualmente con cualquier editor de texto. Cada línea es un modelo en formato `proveedor/modelo`.

```txt
anthropic/claude-opus-5
openai/gpt-5.6-sol
openrouter/auto
```

El **ID numérico** de cada modelo corresponde a su número de línea en este archivo.

---

## Funcionalidades avanzadas

### Datos de Artificial Analysis

Al configurar tu API key de Artificial Analysis con `cc-router analysis-key`, el script descarga automáticamente datos comparativos de modelos (precio, velocidad, puntuaciones en benchmarks) y los cachea por 10 minutos. Estos datos se usan para:

- Mostrar columnas adicionales en `cc-router list`
- Ordenar modelos por precio, velocidad o inteligencia
- Validar el límite de tokens en `cc-router max-output`
- Mostrar todas las evaluaciones disponibles en `cc-router list --verbose`

---

## Estructura de archivos

```
cc-router/
├── cc-router.sh     # Script principal (source para shell)
├── setup.sh         # Instalador automatizado
└── README.md        # Este archivo
```

Archivos de configuración generados en `~/.config/`:

| Archivo | Propósito |
|---|---|
| `~/.config/cc-router.conf` | API keys y preferencias (max-output, defaults) |
| `~/.config/openrouter-models.txt` | Lista de modelos guardados |
| `~/.config/cc-router-analysis.json` | Caché de datos de Artificial Analysis |
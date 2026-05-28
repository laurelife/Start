# Guía de Configuración: MS Project → Make.com → monday.com

## Arquitectura General

```
Microsoft Project (.mpp)
        │
        │  PowerShell COM Automation
        │  (webhook-publisher.ps1  ó  event-watcher.ps1)
        ▼
   Make.com Webhook
   hooks.eu1.make.com/XXXXXX
        │
        │  Router por tipo de evento
        │  Validación + Upsert lógic
        ▼
   monday.com GraphQL API
   Tablero: "MS Project Sync"
```

---

## Paso 1 — Configurar Make.com

### 1.1 Crear el escenario

1. Abre **Make.com → Create a new scenario**.
2. En el primer módulo, selecciona **Webhooks → Custom Webhook**.
3. Haz clic en **Add** para crear el webhook → copia la URL generada.
   - Ejemplo: `https://hook.eu1.make.com/abc123xyz`
4. Importa el escenario desde `make-scenarios/scenario-main.json`:
   - Blueprint → Import Blueprint → pega el contenido del archivo.

### 1.2 Variables de entorno en Make.com

Ve a **Organization → Variables** y crea:

| Variable | Valor |
|---|---|
| `MAKE_WEBHOOK_SECRET` | Token aleatorio (mínimo 32 chars): `openssl rand -hex 32` |
| `MONDAY_API_KEY` | Token de monday.com (ver Paso 2) |
| `MONDAY_BOARD_ID` | ID del tablero (ver Paso 3) |
| `MONDAY_ERROR_BOARD_ID` | ID del tablero de errores (opcional) |

---

## Paso 2 — Obtener API Key de monday.com

1. monday.com → avatar → **Developers**.
2. **My Access Tokens → Show** → copia el token.
3. El token tiene formato `eyJhbGci...` — úsalo como `Bearer <token>`.

---

## Paso 3 — Crear Tablero en monday.com

```bash
# Instalar Node.js si no está disponible
node --version

# Configurar variables
export MONDAY_API_KEY="Bearer eyJhbGci..."
export MONDAY_WORKSPACE_ID="123456"   # Opcional

# Ejecutar script de configuración
node monday-config/create-board.js
```

El script imprime el `MONDAY_BOARD_ID` — guárdalo en Make.com.

---

## Paso 4 — Configurar el Conector de MS Project

### Opción A: Sincronización Manual (una sola vez)

```powershell
# Sincronizar todo el proyecto hacia monday.com
.\ms-project-connector\webhook-publisher.ps1 `
    -ProjectFile "C:\Proyectos\EdificioNorte.mpp" `
    -WebhookUrl  "https://hook.eu1.make.com/abc123xyz"
```

### Opción B: Watcher Automático (tiempo real)

```powershell
# Monitorea cambios cada 60 segundos y envía solo los deltas
$env:MAKE_WEBHOOK_SECRET = "tu-secret-aqui"

.\ms-project-connector\event-watcher.ps1 `
    -ProjectFile  "C:\Proyectos\EdificioNorte.mpp" `
    -WebhookUrl   "https://hook.eu1.make.com/abc123xyz" `
    -PollSeconds  60
```

Para ejecutar en background como tarea programada:

```powershell
# Crear tarea en el Programador de Tareas de Windows
$action  = New-ScheduledTaskAction -Execute "powershell.exe" `
           -Argument "-File C:\scripts\event-watcher.ps1 -ProjectFile ... -WebhookUrl ..."
$trigger = New-ScheduledTaskTrigger -AtLogOn
Register-ScheduledTask -TaskName "MSProject-MakeCom" -Action $action -Trigger $trigger
```

### Opción C: Project Online / Project Server

Si usas **Project Online** (SharePoint), configura un **Power Automate** flow:

1. Trigger: **Project Online → When a task is created/modified**.
2. Action: **HTTP → POST** a la misma URL del webhook de Make.com.
3. Body: construir el JSON con los campos del esquema `make-scenarios/scenario-main.json`.

---

## Paso 5 — Probar la Integración

```powershell
$env:MAKE_WEBHOOK_SECRET = "tu-secret-aqui"

# Probar todos los tipos de evento
.\scripts\test-webhook.ps1 -WebhookUrl "https://hook.eu1.make.com/abc123xyz"

# Probar evento específico
.\scripts\test-webhook.ps1 `
    -WebhookUrl "https://hook.eu1.make.com/abc123xyz" `
    -EventType  "progress_changed"
```

Verifica en **Make.com → Scenario → History** que las ejecuciones son exitosas.

---

## Estructura del Payload (Referencia)

```json
{
  "event_type": "task_created | task_updated | progress_changed | dates_changed | resource_assigned | task_deleted",
  "event_timestamp": "2025-03-01T10:00:00Z",
  "connector_version": "1.0.0",

  "project": {
    "id": "guid-del-proyecto",
    "name": "Nombre del Proyecto",
    "manager": "Nombre del Gerente",
    "start_date": "2025-01-01T08:00:00Z",
    "finish_date": "2025-12-31T17:00:00Z"
  },

  "task_uid": "identificador-unico-tarea",
  "task_id": "15",
  "task_name": "Nombre de la Tarea",
  "task_wbs": "1.2.1",
  "task_outline_lvl": 3,

  "start_date": "2025-03-01T08:00:00Z",
  "finish_date": "2025-03-20T17:00:00Z",
  "baseline_start": "2025-03-01T08:00:00Z",
  "baseline_finish": "2025-03-15T17:00:00Z",

  "percent_complete": 35,
  "status": "in_progress",

  "cost": 45000.00,
  "actual_cost": 15750.00,
  "remaining_cost": 29250.00,

  "priority": "high",
  "critical": true,
  "milestone": false,

  "assignees": [
    { "name": "Carlos Mendoza", "units": 100, "actual_work": "28h", "remaining": "52h" }
  ],

  "previous": {
    "percent_complete": 0,
    "start": "2025-03-01T08:00:00Z",
    "finish": "2025-03-20T17:00:00Z",
    "resources": "Carlos Mendoza"
  }
}
```

---

## Lógica de Upsert en Make.com

El escenario implementa **upsert** (crear si no existe, actualizar si existe):

```
Webhook recibe evento
        │
        ▼
Router por event_type
        │
        ├─ task_created / task_sync
        │       │
        │       ▼
        │   Buscar item por ms_project_uid en monday.com
        │       │
        │       ├─ No encontrado → create_item (GraphQL mutation)
        │       └─ Encontrado    → change_multiple_column_values
        │
        ├─ progress_changed
        │       └─ Buscar + update solo: numbers_progress, status, last_sync
        │
        ├─ dates_changed
        │       └─ Buscar + update solo: date_start, date_end, timeline, last_sync
        │
        ├─ resource_assigned
        │       └─ Buscar + update solo: text_assignees, last_sync
        │
        └─ task_deleted
                └─ Buscar + archive_item (no elimina, archiva)
```

---

## Troubleshooting

| Problema | Causa | Solución |
|---|---|---|
| Webhook no responde | URL incorrecta | Verificar URL en Make.com → Webhooks |
| Error 401 en monday.com | Token expirado | Regenerar token en monday.com Developers |
| Item duplicado | `ms_project_uid` no encontrado | Verificar que la columna existe en el tablero |
| COM Error en PowerShell | MS Project no instalado | Instalar MS Project o usar Project Online |
| Timeout en evento grande | Muchas tareas simultáneas | Aumentar `PollSeconds` o usar `rate limiting` |
| `task_deleted` no archiva | Item ya archivado | Error esperado, ignorar |

---

## Seguridad

- El `MAKE_WEBHOOK_SECRET` se envía como header `X-Webhook-Secret`.
- Genera el token con: `openssl rand -hex 32` o `[System.Web.Security.Membership]::GeneratePassword(32,8)` en PowerShell.
- Make.com valida el header antes de procesar el payload.
- **Nunca** incluyas el token en el código fuente — usar variables de entorno.

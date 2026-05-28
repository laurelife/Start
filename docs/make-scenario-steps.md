# Make.com — Pasos de Configuración del Escenario (Visual)

## Vista General del Escenario

```
┌─────────────────────────────────────────────────────────────────────────┐
│  ESCENARIO: MS Project → monday.com  |  Sync Completo                  │
├─────────────────────────────────────────────────────────────────────────┤
│                                                                          │
│  [1] Webhook          →  [2] Router       →  Rutas por evento           │
│  Custom Webhook           (5 rutas)                                      │
│                                                                          │
│  Ruta A: task_created / task_sync                                        │
│    [3] HTTP POST (buscar) → [4] Router ¿existe? → [5] Crear ó [6] Update│
│                                                                          │
│  Ruta B: progress_changed                                                │
│    [7] HTTP POST (buscar) → [8] HTTP POST (actualizar progreso)          │
│                                                                          │
│  Ruta C: dates_changed                                                   │
│    [9] HTTP POST (buscar) → [10] HTTP POST (actualizar fechas)           │
│                                                                          │
│  Ruta D: resource_assigned                                               │
│    [11] HTTP POST (buscar) → [12] HTTP POST (actualizar asignados)       │
│                                                                          │
│  Ruta E: task_deleted                                                    │
│    [13] HTTP POST (buscar) → [14] HTTP POST (archivar)                   │
│                                                                          │
│  [15] Error Handler (fallback) → Registrar en tablero de errores         │
└─────────────────────────────────────────────────────────────────────────┘
```

---

## Módulo 1: Custom Webhook

**Tipo:** Webhooks → Custom Webhook

**Configuración:**
- Nombre del hook: `ms-project-events`
- Método: `POST`
- **Data structure** → Define → pegar estructura del archivo `scenario-main.json`

**Filtro de seguridad** (agregar filter en el módulo):
```
{{1.http.headers.x-webhook-secret}} = {{env.MAKE_WEBHOOK_SECRET}}
```

---

## Módulo 2: Router

**Tipo:** Flow Control → Router

Configurar **5 rutas** con los siguientes filtros:

| Ruta | Filtro | Descripción |
|---|---|---|
| A | `{{1.event_type}} = "task_created" OR {{1.event_type}} = "task_sync"` | Crear/sync tarea |
| B | `{{1.event_type}} = "progress_changed"` | Actualizar progreso |
| C | `{{1.event_type}} = "dates_changed"` | Cambio de fechas |
| D | `{{1.event_type}} = "resource_assigned"` | Asignación de recurso |
| E | `{{1.event_type}} = "task_deleted"` | Tarea eliminada |

---

## Módulo 3: Buscar Item (Ruta A)

**Tipo:** HTTP → Make an API Key Auth request

**URL:** `https://api.monday.com/v2`

**Método:** POST

**Headers:**
```
Content-Type: application/json
API-Version: 2024-01
```

**Auth:** API Key → `Authorization` → `{{env.MONDAY_API_KEY}}`

**Body (JSON):**
```json
{
  "query": "query ($board: ID!, $term: String!) { items_page_by_column_values(limit: 1, board_id: $board, columns: [{column_id: \"ms_project_uid\", column_values: [$term]}]) { items { id name } } }",
  "variables": {
    "board": "{{env.MONDAY_BOARD_ID}}",
    "term": "{{1.task_uid}}"
  }
}
```

**Parse response:** ✓ Yes

---

## Módulo 4: Router ¿Existe el Item?

**Tipo:** Flow Control → Router

| Ruta | Filtro |
|---|---|
| No existe (Crear) | `{{length(3.data.items_page_by_column_values.items)}} = 0` |
| Sí existe (Actualizar) | `{{length(3.data.items_page_by_column_values.items)}} > 0` |

---

## Módulo 5: Crear Item en monday.com

**Tipo:** HTTP → Make an API Key Auth request

**Body (JSON):**
```json
{
  "query": "mutation ($board: ID!, $name: String!, $cols: JSON!) { create_item(board_id: $board, item_name: $name, column_values: $cols) { id } }",
  "variables": {
    "board": "{{env.MONDAY_BOARD_ID}}",
    "name": "{{1.task_name}}",
    "cols": {
      "ms_project_uid": "{{1.task_uid}}",
      "ms_project_id": "{{1.task_id}}",
      "ms_wbs": "{{1.task_wbs}}",
      "project_name": "{{1.project.name}}",
      "status": {"label": "{{upper(1.status)}}"},
      "date_start": {"date": "{{formatDate(1.start_date; \"YYYY-MM-DD\")}}"},
      "date_end": {"date": "{{formatDate(1.finish_date; \"YYYY-MM-DD\")}}"},
      "timeline": {
        "from": "{{formatDate(1.start_date; \"YYYY-MM-DD\")}}",
        "to": "{{formatDate(1.finish_date; \"YYYY-MM-DD\")}}"
      },
      "numbers_progress": "{{1.percent_complete}}",
      "numbers_cost": "{{1.cost}}",
      "checkbox_critical": {"checked": "{{if(1.critical; \"true\"; \"false\")}}"},
      "checkbox_milestone": {"checked": "{{if(1.milestone; \"true\"; \"false\")}}"},
      "priority": {"label": "{{upper(1.priority)}}"},
      "long_text_notes": {"text": "{{1.task_notes}}"},
      "text_assignees": "{{join(map(1.assignees; \"name\"); \", \")}}",
      "last_sync": {
        "date": "{{formatDate(now; \"YYYY-MM-DD\")}}",
        "time": "{{formatDate(now; \"HH:mm:ss\")}}"
      }
    }
  }
}
```

> **Nota:** En Make.com las funciones usan `;` como separador (no `,`).

---

## Módulo 6: Actualizar Item Existente

**Body (JSON):** *(igual al módulo 5 pero mutation `change_multiple_column_values`)*
```json
{
  "query": "mutation ($board: ID!, $item: ID!, $cols: JSON!) { change_multiple_column_values(board_id: $board, item_id: $item, column_values: $cols) { id } }",
  "variables": {
    "board": "{{env.MONDAY_BOARD_ID}}",
    "item": "{{3.data.items_page_by_column_values.items[].id}}",
    "cols": { "...mismo que módulo 5..." }
  }
}
```

---

## Módulos 7–14: Rutas B, C, D, E

Siguen el mismo patrón:
1. **Buscar item** por `ms_project_uid` (consulta GraphQL).
2. **Aplicar cambio** con `change_multiple_column_values` (solo los campos relevantes).

Ver `make-scenarios/scenario-main.json` para los bodies completos de cada módulo.

---

## Módulo 15: Error Handler

**Tipo:** Flow Control → Error Handler

Configurar en el escenario → **Settings → Error handler → Resume**.

Conectar a un módulo HTTP que registre el error en el tablero `MONDAY_ERROR_BOARD_ID`.

---

## Configuración Final del Escenario

| Setting | Valor |
|---|---|
| Scheduling | Instant (activado por webhook) |
| Max errors | 3 |
| Sequential processing | Off (paralelo OK) |
| Data retention | 30 días |

Activar el escenario con el botón **ON** (esquina inferior izquierda).

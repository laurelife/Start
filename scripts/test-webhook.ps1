# ============================================================
#  Test de integración: Enviar payload de prueba a Make.com
#  Simula todos los tipos de eventos sin necesitar MS Project
# ============================================================

param(
    [Parameter(Mandatory = $true)]
    [string]$WebhookUrl,

    [string]$SecretToken = $env:MAKE_WEBHOOK_SECRET,

    [ValidateSet("task_created", "task_updated", "progress_changed",
                 "dates_changed", "resource_assigned", "task_deleted", "all")]
    [string]$EventType = "all"
)

$headers = @{
    "Content-Type"       = "application/json"
    "X-Webhook-Secret"   = $SecretToken
}

$projectMeta = @{
    id          = "proj-001-guid"
    name        = "Proyecto Demo - Construcción Edificio Norte"
    manager     = "Ana García"
    start_date  = "2025-01-01T08:00:00Z"
    finish_date = "2025-12-31T17:00:00Z"
}

$baseTask = @{
    connector_version = "1.0.0"
    project           = $projectMeta
    task_uid          = "task-uid-001"
    task_id           = "15"
    task_name         = "Diseño de Cimientos"
    task_notes        = "Requiere aprobación del ingeniero estructural antes de iniciar."
    task_wbs          = "1.2.1"
    task_outline_lvl  = 3
    start_date        = "2025-03-01T08:00:00Z"
    finish_date       = "2025-03-20T17:00:00Z"
    baseline_start    = "2025-03-01T08:00:00Z"
    baseline_finish   = "2025-03-15T17:00:00Z"
    percent_complete  = 0
    status            = "not_started"
    cost              = 45000.00
    actual_cost       = 0.00
    remaining_cost    = 45000.00
    priority          = "high"
    critical          = $true
    milestone         = $false
    assignees         = @(
        @{ name = "Carlos Mendoza"; units = 100; actual_work = "0h"; remaining = "80h" }
        @{ name = "Laura Rivas";    units = 50;  actual_work = "0h"; remaining = "40h" }
    )
}

function Send-TestEvent {
    param([hashtable]$Payload, [string]$Label)

    $payload.event_timestamp = (Get-Date -Format "yyyy-MM-ddTHH:mm:ssZ")
    $body = $payload | ConvertTo-Json -Depth 10 -Compress

    Write-Host "`nEnviando [$Label]..." -ForegroundColor Cyan

    try {
        $headers["X-MS-Project-Event"] = $payload.event_type
        $response = Invoke-RestMethod -Uri $WebhookUrl -Method POST -Headers $headers -Body $body -TimeoutSec 30
        Write-Host "  ✓ Enviado correctamente" -ForegroundColor Green
        Write-Host "  Respuesta: $($response | ConvertTo-Json -Compress)" -ForegroundColor DarkGray
    }
    catch {
        Write-Host "  ✗ Error: $_" -ForegroundColor Red
    }
    Start-Sleep -Milliseconds 500
}

# ── Payloads por tipo de evento ──────────────────────────────

$events = @{

    "task_created" = $baseTask + @{
        event_type       = "task_created"
        percent_complete = 0
        status           = "not_started"
    }

    "progress_changed" = $baseTask + @{
        event_type       = "progress_changed"
        percent_complete = 35
        status           = "in_progress"
        actual_cost      = 15750.00
        remaining_cost   = 29250.00
        previous         = @{
            percent_complete = 0
            start            = "2025-03-01T08:00:00Z"
            finish           = "2025-03-20T17:00:00Z"
            resources        = "Carlos Mendoza"
        }
    }

    "dates_changed" = $baseTask + @{
        event_type  = "dates_changed"
        start_date  = "2025-03-05T08:00:00Z"
        finish_date = "2025-03-28T17:00:00Z"
        previous    = @{
            percent_complete = 35
            start            = "2025-03-01T08:00:00Z"
            finish           = "2025-03-20T17:00:00Z"
            resources        = "Carlos Mendoza, Laura Rivas"
        }
    }

    "resource_assigned" = $baseTask + @{
        event_type = "resource_assigned"
        assignees  = @(
            @{ name = "Carlos Mendoza"; units = 100; actual_work = "28h"; remaining = "52h" }
            @{ name = "Laura Rivas";    units = 50;  actual_work = "14h"; remaining = "26h" }
            @{ name = "Pedro Torres";   units = 75;  actual_work = "0h";  remaining = "30h" }
        )
        previous   = @{
            resources = "Carlos Mendoza, Laura Rivas"
        }
    }

    "task_deleted" = @{
        event_type        = "task_deleted"
        connector_version = "1.0.0"
        project           = $projectMeta
        task_uid          = "task-uid-001"
        task              = @{
            name             = "Diseño de Cimientos"
            percent_complete = 35
        }
    }
}

# ── Ejecución ──────────────────────────────────────────────

if ($EventType -eq "all") {
    foreach ($key in @("task_created", "progress_changed", "dates_changed", "resource_assigned", "task_deleted")) {
        Send-TestEvent -Payload $events[$key] -Label $key
    }
}
else {
    Send-TestEvent -Payload $events[$EventType] -Label $EventType
}

Write-Host "`n✓ Tests completados. Revisa el historial de ejecuciones en Make.com." -ForegroundColor Green

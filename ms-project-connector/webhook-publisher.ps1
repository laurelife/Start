# ============================================================
#  MS Project → Make.com  |  Webhook Publisher
#  Ejecutar desde Project Server / Project Online (CSOM)
#  o localmente con MPP via COM Automation
# ============================================================
#
#  REQUISITOS:
#    - PowerShell 5.1+
#    - Make.com Webhook URL (ver docs/setup-guide.md)
#    - Permiso de red hacia hooks.make.com
#
#  USO:
#    .\webhook-publisher.ps1 -ProjectFile "MiProyecto.mpp" -WebhookUrl "https://hook.eu1.make.com/XXXXXX"
# ============================================================

param(
    [Parameter(Mandatory = $true)]
    [string]$ProjectFile,

    [Parameter(Mandatory = $true)]
    [string]$WebhookUrl,

    [string]$SecretToken = $env:MAKE_WEBHOOK_SECRET,

    [ValidateSet("all", "tasks", "resources", "progress")]
    [string]$SyncMode = "all"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ── Helpers ──────────────────────────────────────────────────

function Send-WebhookPayload {
    param(
        [hashtable]$Payload,
        [string]$Url,
        [string]$Token
    )

    $body = $Payload | ConvertTo-Json -Depth 10 -Compress
    $headers = @{
        "Content-Type"       = "application/json"
        "X-MS-Project-Event" = $Payload.event_type
        "X-Webhook-Secret"   = $Token
        "User-Agent"         = "MSProject-MakeCom-Connector/1.0"
    }

    try {
        $response = Invoke-RestMethod `
            -Uri $Url `
            -Method POST `
            -Headers $headers `
            -Body $body `
            -TimeoutSec 30

        Write-Host "[OK] Evento enviado: $($Payload.event_type) | ID: $($Payload.task_uid)" -ForegroundColor Green
        return $response
    }
    catch {
        Write-Warning "[ERROR] Fallo al enviar webhook: $_"
        # Reintentar una vez tras 5 segundos
        Start-Sleep -Seconds 5
        $response = Invoke-RestMethod -Uri $Url -Method POST -Headers $headers -Body $body -TimeoutSec 30
        return $response
    }
}

function Get-TaskStatus {
    param([int]$PercentComplete)

    switch ($PercentComplete) {
        { $_ -eq 0 }              { return "not_started" }
        { $_ -gt 0 -and $_ -lt 100 } { return "in_progress" }
        { $_ -eq 100 }            { return "done" }
        default                   { return "not_started" }
    }
}

function Get-TaskPriority {
    param([string]$Priority)
    # MS Project Priority: 0-1000 (500 = Normal)
    $p = [int]$Priority
    if ($p -ge 700) { return "critical" }
    if ($p -ge 500) { return "high" }
    if ($p -ge 300) { return "medium" }
    return "low"
}

# ── Cargar proyecto vía COM (Microsoft.Office.Interop.MSProject) ──

Write-Host "Cargando proyecto: $ProjectFile" -ForegroundColor Cyan

$mspApp = New-Object -ComObject "MSProject.Application"
$mspApp.Visible = $false

try {
    $mspApp.FileOpen($ProjectFile)
    $project = $mspApp.ActiveProject

    $projectMeta = @{
        id          = $project.Guid
        name        = $project.Name
        manager     = $project.ProjectSummaryTask.ResourceNames
        start_date  = $project.ProjectStart.ToString("yyyy-MM-ddTHH:mm:ssZ")
        finish_date = $project.ProjectFinish.ToString("yyyy-MM-ddTHH:mm:ssZ")
        status      = if ($project.StatusDate) { $project.StatusDate.ToString("yyyy-MM-ddTHH:mm:ssZ") } else { $null }
    }

    Write-Host "Proyecto: $($project.Name) | Tareas: $($project.Tasks.Count)" -ForegroundColor Yellow

    # ── Iterar tareas ──────────────────────────────────────────

    foreach ($task in $project.Tasks) {

        if ($null -eq $task -or $task.Summary) { continue }   # Saltar tareas resumen

        # Construir lista de recursos asignados
        $assignees = @()
        foreach ($assign in $task.Assignments) {
            $assignees += @{
                name         = $assign.ResourceName
                units        = [math]::Round($assign.Units * 100)   # porcentaje
                actual_work  = $assign.ActualWork
                remaining    = $assign.RemainingWork
            }
        }

        # Payload estándar para Make.com
        $payload = @{
            # Identificadores
            event_type        = "task_sync"
            event_timestamp   = (Get-Date -Format "yyyy-MM-ddTHH:mm:ssZ")
            connector_version = "1.0.0"

            # Proyecto
            project           = $projectMeta

            # Tarea
            task_uid          = $task.UniqueID.ToString()
            task_id           = $task.ID.ToString()
            task_name         = $task.Name
            task_notes        = $task.Notes -replace "`r`n", " "
            task_outline_lvl  = $task.OutlineLevel
            task_wbs          = $task.WBS

            # Fechas
            start_date        = if ($task.Start)  { $task.Start.ToString("yyyy-MM-ddTHH:mm:ssZ") }  else { $null }
            finish_date       = if ($task.Finish) { $task.Finish.ToString("yyyy-MM-ddTHH:mm:ssZ") } else { $null }
            baseline_start    = if ($task.BaselineStart) { $task.BaselineStart.ToString("yyyy-MM-ddTHH:mm:ssZ") } else { $null }
            baseline_finish   = if ($task.BaselineFinish) { $task.BaselineFinish.ToString("yyyy-MM-ddTHH:mm:ssZ") } else { $null }

            # Progreso
            percent_complete  = $task.PercentComplete
            status            = Get-TaskStatus -PercentComplete $task.PercentComplete
            actual_duration   = $task.ActualDuration
            remaining_duration = $task.RemainingDuration

            # Costos
            cost              = [math]::Round($task.Cost, 2)
            actual_cost       = [math]::Round($task.ActualCost, 2)
            remaining_cost    = [math]::Round($task.Cost - $task.ActualCost, 2)

            # Prioridad y ruta crítica
            priority          = Get-TaskPriority -Priority $task.Priority
            critical          = $task.Critical
            milestone         = $task.Milestone

            # Recursos asignados
            assignees         = $assignees
        }

        # Filtro por modo de sincronización
        $shouldSend = switch ($SyncMode) {
            "tasks"     { $true }
            "resources" { $assignees.Count -gt 0 }
            "progress"  { $task.PercentComplete -gt 0 }
            default     { $true }
        }

        if ($shouldSend) {
            Send-WebhookPayload -Payload $payload -Url $WebhookUrl -Token $SecretToken
            Start-Sleep -Milliseconds 200   # Rate limiting amigable
        }
    }

    Write-Host "`n✓ Sincronización completada." -ForegroundColor Green

}
finally {
    $mspApp.FileClose($false)
    $mspApp.Quit()
    [System.Runtime.InteropServices.Marshal]::ReleaseComObject($mspApp) | Out-Null
}

# ============================================================
#  MS Project → Make.com  |  Watcher de Eventos en Tiempo Real
#  Monitorea cambios en el archivo .mpp y dispara webhooks
#  solo cuando hay diferencias (delta sync)
# ============================================================

param(
    [Parameter(Mandatory = $true)]
    [string]$ProjectFile,

    [Parameter(Mandatory = $true)]
    [string]$WebhookUrl,

    [string]$SecretToken   = $env:MAKE_WEBHOOK_SECRET,
    [int]   $PollSeconds   = 60,
    [string]$StateFile     = "$PSScriptRoot\project-state.json"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ── Estado previo para detección de cambios ───────────────────

function Load-PreviousState {
    if (Test-Path $StateFile) {
        return Get-Content $StateFile -Raw | ConvertFrom-Json -AsHashtable
    }
    return @{}
}

function Save-State {
    param([hashtable]$State)
    $State | ConvertTo-Json -Depth 10 | Set-Content $StateFile
}

function Get-TaskFingerprint {
    param($Task)
    # Hash de campos relevantes para detectar cambios
    $raw = "$($Task.Name)|$($Task.PercentComplete)|$($Task.Start)|$($Task.Finish)|$($Task.ResourceNames)|$($Task.Cost)"
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($raw)
    $hash  = [System.Security.Cryptography.SHA256]::Create().ComputeHash($bytes)
    return [BitConverter]::ToString($hash) -replace "-"
}

# ── Loop principal ─────────────────────────────────────────────

Write-Host "Iniciando watcher para: $ProjectFile" -ForegroundColor Cyan
Write-Host "Intervalo de polling: ${PollSeconds}s | Destino: $WebhookUrl`n"

while ($true) {
    try {
        $previousState = Load-PreviousState
        $currentState  = @{}
        $changes       = @()

        $mspApp = New-Object -ComObject "MSProject.Application"
        $mspApp.Visible = $false
        $mspApp.FileOpen($ProjectFile)
        $project = $mspApp.ActiveProject

        foreach ($task in $project.Tasks) {
            if ($null -eq $task -or $task.Summary) { continue }

            $uid         = $task.UniqueID.ToString()
            $fingerprint = Get-TaskFingerprint -Task $task

            $currentState[$uid] = @{
                fingerprint      = $fingerprint
                name             = $task.Name
                percent_complete = $task.PercentComplete
                start            = if ($task.Start) { $task.Start.ToString("yyyy-MM-ddTHH:mm:ssZ") } else { $null }
                finish           = if ($task.Finish) { $task.Finish.ToString("yyyy-MM-ddTHH:mm:ssZ") } else { $null }
                resources        = $task.ResourceNames
                cost             = [math]::Round($task.Cost, 2)
                critical         = $task.Critical
                milestone        = $task.Milestone
            }

            # Detectar tipo de cambio
            if (-not $previousState.ContainsKey($uid)) {
                $changes += @{ type = "task_created"; uid = $uid; task = $currentState[$uid] }
            }
            elseif ($previousState[$uid].fingerprint -ne $fingerprint) {
                $prev = $previousState[$uid]
                $curr = $currentState[$uid]

                $eventType = "task_updated"

                if ($prev.percent_complete -ne $curr.percent_complete) {
                    $eventType = "progress_changed"
                }
                elseif ($prev.start -ne $curr.start -or $prev.finish -ne $curr.finish) {
                    $eventType = "dates_changed"
                }
                elseif ($prev.resources -ne $curr.resources) {
                    $eventType = "resource_assigned"
                }

                $changes += @{
                    type     = $eventType
                    uid      = $uid
                    task     = $curr
                    previous = @{
                        percent_complete = $prev.percent_complete
                        start            = $prev.start
                        finish           = $prev.finish
                        resources        = $prev.resources
                    }
                }
            }
        }

        # Detectar tareas eliminadas
        foreach ($uid in $previousState.Keys) {
            if (-not $currentState.ContainsKey($uid)) {
                $changes += @{ type = "task_deleted"; uid = $uid; task = $previousState[$uid] }
            }
        }

        $mspApp.FileClose($false)
        $mspApp.Quit()

        # Enviar solo los cambios detectados
        if ($changes.Count -gt 0) {
            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Cambios detectados: $($changes.Count)" -ForegroundColor Yellow

            foreach ($change in $changes) {
                $payload = @{
                    event_type        = $change.type
                    event_timestamp   = (Get-Date -Format "yyyy-MM-ddTHH:mm:ssZ")
                    connector_version = "1.0.0"
                    project_id        = $project.Guid
                    project_name      = $project.Name
                    task_uid          = $change.uid
                    task              = $change.task
                    previous          = $change.previous
                }

                $body    = $payload | ConvertTo-Json -Depth 10 -Compress
                $headers = @{
                    "Content-Type"       = "application/json"
                    "X-MS-Project-Event" = $change.type
                    "X-Webhook-Secret"   = $SecretToken
                }

                Invoke-RestMethod -Uri $WebhookUrl -Method POST -Headers $headers -Body $body -TimeoutSec 30 | Out-Null
                Write-Host "  → [$($change.type)] Task UID: $($change.uid)" -ForegroundColor Green
                Start-Sleep -Milliseconds 300
            }
        }
        else {
            Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Sin cambios." -ForegroundColor DarkGray
        }

        Save-State -State $currentState

    }
    catch {
        Write-Warning "Error en ciclo de polling: $_"
    }

    Start-Sleep -Seconds $PollSeconds
}

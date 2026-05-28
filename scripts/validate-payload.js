/**
 * Middleware de validación para Make.com Custom Webhook
 * Verifica firma HMAC y estructura del payload
 *
 * Copiar este código en el módulo "Code" de Make.com si se usa
 * el módulo "Webhooks > Custom Webhook" con validación customizada.
 */

const crypto = require("crypto");

/**
 * Verifica la firma HMAC-SHA256 del payload
 */
function verifySignature(body, secret, signatureHeader) {
    if (!secret || !signatureHeader) return true; // Sin secreto = skip
    const expected = "sha256=" + crypto
        .createHmac("sha256", secret)
        .update(body)
        .digest("hex");
    return crypto.timingSafeEqual(
        Buffer.from(expected),
        Buffer.from(signatureHeader)
    );
}

/**
 * Valida la estructura del payload de MS Project
 * @returns {object} { valid: boolean, errors: string[] }
 */
function validatePayload(payload) {
    const errors = [];
    const required = [
        "event_type", "event_timestamp", "connector_version",
        "task_uid", "task_name", "project"
    ];

    for (const field of required) {
        if (payload[field] === undefined || payload[field] === null) {
            errors.push(`Campo requerido faltante: ${field}`);
        }
    }

    const validEvents = [
        "task_created", "task_updated", "progress_changed",
        "dates_changed", "resource_assigned", "task_deleted", "task_sync"
    ];

    if (payload.event_type && !validEvents.includes(payload.event_type)) {
        errors.push(`event_type inválido: ${payload.event_type}. Valores: ${validEvents.join(", ")}`);
    }

    if (payload.percent_complete !== undefined) {
        const pc = Number(payload.percent_complete);
        if (isNaN(pc) || pc < 0 || pc > 100) {
            errors.push(`percent_complete debe ser 0-100. Recibido: ${payload.percent_complete}`);
        }
    }

    if (payload.start_date && payload.finish_date) {
        const start  = new Date(payload.start_date);
        const finish = new Date(payload.finish_date);
        if (finish < start) {
            errors.push(`finish_date (${payload.finish_date}) no puede ser anterior a start_date (${payload.start_date})`);
        }
    }

    return { valid: errors.length === 0, errors };
}

/**
 * Normaliza el payload para monday.com
 * Aplica defaults y transformaciones
 */
function normalizePayload(raw) {
    return {
        ...raw,
        percent_complete: raw.percent_complete ?? 0,
        status:           raw.status ?? deriveStatus(raw.percent_complete ?? 0),
        priority:         raw.priority ?? "medium",
        critical:         raw.critical ?? false,
        milestone:        raw.milestone ?? false,
        cost:             raw.cost ?? 0,
        actual_cost:      raw.actual_cost ?? 0,
        remaining_cost:   raw.remaining_cost ?? (raw.cost ?? 0),
        assignees:        raw.assignees ?? [],
        task_notes:       raw.task_notes ?? "",
        task_wbs:         raw.task_wbs ?? "",
        task_outline_lvl: raw.task_outline_lvl ?? 1
    };
}

function deriveStatus(pct) {
    if (pct === 0)   return "not_started";
    if (pct < 100)   return "in_progress";
    return "done";
}

// ── Punto de entrada para Make.com "Code" module ────────────

module.exports = function handler(input) {
    const { body, headers, secret } = input;

    // 1. Verificar firma si existe
    const sigHeader = headers["x-webhook-signature"] || headers["X-Webhook-Signature"];
    if (!verifySignature(JSON.stringify(body), secret, sigHeader)) {
        return { valid: false, error: "Firma HMAC inválida" };
    }

    // 2. Validar estructura
    const validation = validatePayload(body);
    if (!validation.valid) {
        return { valid: false, errors: validation.errors };
    }

    // 3. Normalizar y devolver
    return {
        valid: true,
        payload: normalizePayload(body)
    };
};

// ── Tests rápidos (ejecutar con: node validate-payload.js) ──

if (require.main === module) {
    const testCases = [
        {
            name: "Payload válido",
            input: {
                event_type: "task_created",
                event_timestamp: "2025-03-01T10:00:00Z",
                connector_version: "1.0.0",
                task_uid: "uid-001",
                task_name: "Diseño de Cimientos",
                project: { id: "proj-001", name: "Edificio Norte" },
                percent_complete: 0,
                start_date: "2025-03-01T08:00:00Z",
                finish_date: "2025-03-20T17:00:00Z"
            },
            expected: true
        },
        {
            name: "Payload inválido (event_type desconocido)",
            input: {
                event_type: "unknown_event",
                event_timestamp: "2025-03-01T10:00:00Z",
                connector_version: "1.0.0",
                task_uid: "uid-001",
                task_name: "Test",
                project: {}
            },
            expected: false
        },
        {
            name: "Payload inválido (fechas invertidas)",
            input: {
                event_type: "task_created",
                event_timestamp: "2025-03-01T10:00:00Z",
                connector_version: "1.0.0",
                task_uid: "uid-002",
                task_name: "Tarea con fechas mal",
                project: { id: "p", name: "Test" },
                start_date: "2025-04-01T00:00:00Z",
                finish_date: "2025-03-01T00:00:00Z"
            },
            expected: false
        }
    ];

    let passed = 0;
    for (const tc of testCases) {
        const result = validatePayload(tc.input);
        const ok = result.valid === tc.expected;
        console.log(`${ok ? "✓" : "✗"} ${tc.name}`);
        if (!ok) console.log("  Errores:", result.errors);
        if (ok) passed++;
    }
    console.log(`\n${passed}/${testCases.length} tests pasaron.`);
}

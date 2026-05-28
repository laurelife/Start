/**
 * Script de configuración inicial del tablero monday.com
 * Ejecutar una sola vez para crear la estructura de columnas
 *
 * Uso: MONDAY_API_KEY=xxx node create-board.js
 */

const MONDAY_API = "https://api.monday.com/v2";
const API_KEY    = process.env.MONDAY_API_KEY;
const WORKSPACE  = process.env.MONDAY_WORKSPACE_ID;

if (!API_KEY) {
    console.error("Falta MONDAY_API_KEY en variables de entorno.");
    process.exit(1);
}

async function mondayRequest(query, variables = {}) {
    const res = await fetch(MONDAY_API, {
        method: "POST",
        headers: {
            "Authorization": API_KEY,
            "Content-Type":  "application/json",
            "API-Version":   "2024-01"
        },
        body: JSON.stringify({ query, variables })
    });

    const json = await res.json();

    if (json.errors) {
        throw new Error(JSON.stringify(json.errors, null, 2));
    }

    return json.data;
}

async function createBoard() {
    console.log("Creando tablero MS Project Sync...");

    const data = await mondayRequest(`
        mutation ($name: String!, $workspace: ID, $kind: BoardKind!) {
            create_board(
                board_name: $name,
                workspace_id: $workspace,
                board_kind: $kind
            ) {
                id
                name
            }
        }
    `, {
        name:      "MS Project Sync",
        workspace: WORKSPACE,
        kind:      "public"
    });

    const boardId = data.create_board.id;
    console.log(`Tablero creado. ID: ${boardId}`);

    return boardId;
}

async function addColumns(boardId) {
    const columns = [
        { title: "MS Project UID",     type: "text" },
        { title: "MS Project ID",      type: "text" },
        { title: "WBS",                type: "text" },
        { title: "Proyecto",           type: "text" },
        { title: "% Avance",           type: "numbers" },
        { title: "Fecha Inicio",       type: "date" },
        { title: "Fecha Fin",          type: "date" },
        { title: "Timeline",           type: "timeline" },
        { title: "Costo ($)",          type: "numbers" },
        { title: "Asignados (MS Project)", type: "text" },
        { title: "Ruta Crítica",       type: "checkbox" },
        { title: "Hito",               type: "checkbox" },
        { title: "Notas",              type: "long_text" },
        { title: "Última Sincronización", type: "date" }
    ];

    const columnIds = {};

    for (const col of columns) {
        const data = await mondayRequest(`
            mutation ($board: ID!, $title: String!, $type: ColumnType!) {
                create_column(
                    board_id: $board,
                    title: $title,
                    column_type: $type
                ) {
                    id
                    title
                }
            }
        `, { board: boardId, title: col.title, type: col.type });

        const id = data.create_column.id;
        columnIds[col.title] = id;
        console.log(`  Columna creada: "${col.title}" → ID: ${id}`);
    }

    return columnIds;
}

async function addStatusColumn(boardId) {
    // Estado con etiquetas personalizadas
    const data = await mondayRequest(`
        mutation ($board: ID!) {
            create_column(
                board_id: $board,
                title: "Estado",
                column_type: status,
                defaults: "{\\"labels\\":{\\"0\\":\\"NOT_STARTED\\",\\"1\\":\\"IN_PROGRESS\\",\\"2\\":\\"DONE\\",\\"3\\":\\"ERROR\\"}}"
            ) {
                id
                title
            }
        }
    `, { board: boardId });

    console.log(`  Columna Estado creada → ID: ${data.create_column.id}`);
    return data.create_column.id;
}

async function addGroups(boardId) {
    const groups = [
        { name: "Tareas Activas",    color: "#037f4c" },
        { name: "Tareas Pendientes", color: "#fdab3d" },
        { name: "Completadas",       color: "#00c875" },
        { name: "Ruta Crítica",      color: "#e2445c" }
    ];

    for (const g of groups) {
        const data = await mondayRequest(`
            mutation ($board: ID!, $name: String!) {
                create_group(board_id: $board, group_name: $name) {
                    id
                }
            }
        `, { board: boardId, name: g.name });

        console.log(`  Grupo "${g.name}" creado → ID: ${data.create_group.id}`);
    }
}

async function main() {
    try {
        const boardId = await createBoard();
        const columnIds = await addColumns(boardId);
        await addStatusColumn(boardId);
        await addGroups(boardId);

        console.log("\n✓ Tablero configurado exitosamente.");
        console.log(`\nAgrega esta variable de entorno en Make.com:`);
        console.log(`  MONDAY_BOARD_ID = ${boardId}`);

        console.log("\nIDs de columnas para referencia:");
        for (const [title, id] of Object.entries(columnIds)) {
            console.log(`  "${title}": "${id}"`);
        }
    }
    catch (err) {
        console.error("Error:", err.message);
        process.exit(1);
    }
}

main();

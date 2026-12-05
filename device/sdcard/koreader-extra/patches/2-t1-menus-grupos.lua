-- PRS-T1 (2026-12-05): grupos nuevos para los menús reordenados por función.
-- El orden lo ponen koreader/settings/filemanager_menu_order.lua y reader_menu_order.lua (mecanismo oficial,
-- ui/menusorter.lua); este parche solo crea las entradas vacías que hacen de submenú con nombre.
-- Generado junto con investigacion/linux-koreader/menus/generar_orden.py (diccionario GRUPOS).
-- Deshacer: borrar este fichero y los dos *_menu_order.lua, y reiniciar KOReader.
local MenuSorter = require("ui/menusorter")

local GRUPOS = {
    t1_otras_herramientas = "Otras herramientas",
    t1_energia = "Energía y batería",
    t1_avanzado = "Avanzado",
}

local orig = MenuSorter.mergeAndSort
MenuSorter.mergeAndSort = function(self, config_prefix, item_table, order)
    -- Tabla nueva en cada construcción: el ordenador mete los hijos dentro de la propia entrada del grupo.
    for id, texto in pairs(GRUPOS) do
        item_table[id] = { text = texto }
    end
    return orig(self, config_prefix, item_table, order)
end

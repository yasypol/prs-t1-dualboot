--[[--
Plugin "Inicio" para KOReader en el Sony PRS-T1: pantalla de inicio al estilo Sony Reader.

Se muestra al arrancar KOReader y al cerrar un libro (ajustable), sobre el explorador de archivos.
Entrada "Inicio" en la pestaña principal del menú y acción "Mostrar pantalla de inicio" para gestos.
Tecla HOME del lector, en cualquier momento: vuelve a la pantalla de inicio (cierra lo que haya encima; dentro
de un libro, lo cierra como el HOME de KOReader y, al volver al explorador, muestra Inicio). Ver onKeyPress.
Código: inicio_widget.lua (pantalla), estanterias_widget.lua, inicio_libros.lua (datos), inicio_ui.lua.

@module koplugin.inicio
--]]--

local Dispatcher = require("dispatcher")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local Libros = require("inicio_libros")   -- módulo compartido: guarda el aviso "mostrar Inicio al volver"

local InicioPlugin = WidgetContainer:extend{
    name = "inicio",
    is_doc_only = false,
}

function InicioPlugin:onDispatcherRegisterActions()
    Dispatcher:registerAction("inicio_mostrar", {
        category = "none", event = "MostrarInicio", title = "Mostrar pantalla de inicio", filemanager = true,
    })
end

-- Una sola vez (2026-11-30, a petición del usuario): desactivar Project: Title y activar el "Explorador de
-- cubiertas" oficial, que es el que da portadas y metadatos a estas vistas. Pide reiniciar KOReader.
local function cambiarProjectTitle()
    if G_reader_settings:isTrue("inicio_sin_projecttitle") then return false end
    G_reader_settings:makeTrue("inicio_sin_projecttitle")
    local pd = G_reader_settings:readSetting("plugins_disabled") or {}
    if pd.projecttitle and not pd.coverbrowser then return false end
    pd.projecttitle = true
    pd.coverbrowser = nil
    G_reader_settings:saveSetting("plugins_disabled", pd)
    G_reader_settings:flush()
    logger.info("Inicio: Project: Title desactivado, explorador de cubiertas activado")
    return true
end

function InicioPlugin:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
    -- Recibir las teclas que no use la ventana de arriba (menús, diálogos, nuestras vistas, el navegador…):
    -- UIManager:sendEvent se las pasa a los active_widgets del explorador/lector (frontend/ui/uimanager.lua).
    if self.ui.active_widgets then table.insert(self.ui.active_widgets, self) end
    if not self.ui.document and cambiarProjectTitle() then
        UIManager:nextTick(function()
            local ConfirmBox = require("ui/widget/confirmbox")
            UIManager:show(ConfirmBox:new{
                text = "He desactivado Project: Title y activado el explorador de cubiertas oficial.\n\nHay que reiniciar KOReader para aplicarlo.",
                ok_text = "Reiniciar ahora",
                ok_callback = function() UIManager:restartKOReader() end,
            })
        end)
        return
    end
    -- Solo en el explorador (no dentro de un libro). Siempre si se salió de un libro con la tecla HOME.
    local pedido = Libros.volver_a_inicio
    Libros.volver_a_inicio = nil
    -- Atrás al salir de un libro (parche 2-t1-atras-libro.lua): rehacer las vistas desde las que se abrió
    local origen = Libros.volver_a_origen and Libros.origen
    Libros.volver_a_origen = nil
    if not self.ui.document and (pedido or G_reader_settings:nilOrTrue("inicio_auto")) then
        UIManager:nextTick(function()
            self:mostrar()
            local Inicio = package.loaded["inicio_widget"]
            if origen and Inicio and Inicio.instancia then Inicio.instancia:restaurarOrigen(origen) end
        end)
    end
end

function InicioPlugin:mostrar()
    if self.ui.document then return end
    local ok, Inicio = pcall(require, "inicio_widget")
    if not ok then
        logger.err("Inicio: no se carga inicio_widget:", Inicio)
        return
    end
    if Inicio.instancia then return end
    local okw, w = pcall(Inicio.new, Inicio, { ui = self.ui })
    if okw then
        UIManager:show(w, "flashui")
    else
        logger.err("Inicio: error al construir la pantalla:", w)
    end
end

--- Tecla HOME: ir a la pantalla de inicio desde donde sea.
function InicioPlugin:onKeyPress(key)
    if not (key and key.match and key:match({ "Home" })) then return end
    self:irAInicio()
    return true
end

function InicioPlugin:irAInicio()
    -- cerrar todo lo que esté encima del explorador/lector (salvo avisos "toast" y la propia pantalla de inicio)
    local Inicio = package.loaded["inicio_widget"]
    local pila = UIManager._window_stack or {}
    local esta, encima = false, {}
    for i = #pila, 1, -1 do
        local w = pila[i].widget
        if w == self.ui then esta = true break end
        if not w.toast and not (Inicio and w == Inicio.instancia) then table.insert(encima, w) end
    end
    if not esta then
        logger.warn("Inicio: HOME, pero la ventana del plugin no está en la pila; no hago nada")
        return
    end
    for _, w in ipairs(encima) do UIManager:close(w) end
    if self.ui.document then
        -- dentro de un libro: cerrarlo como hace KOReader (ReaderUI:onHome) y mostrar Inicio al volver
        Libros.volver_a_inicio = true
        self.ui:onHome()
        return
    end
    if Inicio and Inicio.instancia then
        Inicio.instancia:construir()
        UIManager:setDirty(Inicio.instancia, "flashui")
    else
        self:mostrar()
    end
end

function InicioPlugin:onMostrarInicio()
    self:mostrar()
    return true
end

function InicioPlugin:addToMainMenu(menu_items)
    menu_items.inicio = {
        text = "Inicio",
        sorting_hint = "main",
        sub_item_table = {
            {
                text = "Mostrar pantalla de inicio",
                callback = function() self:mostrar() end,
            },
            {
                text = "Mostrarla al arrancar y al cerrar un libro",
                checked_func = function() return G_reader_settings:nilOrTrue("inicio_auto") end,
                callback = function() G_reader_settings:flipNilOrTrue("inicio_auto") end,
            },
        },
    }
end

return InicioPlugin

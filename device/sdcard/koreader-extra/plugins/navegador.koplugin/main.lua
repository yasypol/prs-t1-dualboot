--[[--
Navegador web para KOReader en el Sony PRS-T1 (plugin "navegador"), versión 2 (2026-12-01).

Una app a pantalla completa (nav_app.lua) con barra de dirección, atrás/adelante, recargar y menú; las páginas
se pintan con MuPDF (HtmlBoxWidget), paginadas, con imágenes. Piezas:
  nav_red.lua       descargas HTTP/HTTPS con certificado verificado
  nav_limpiar.lua   limpieza de la página (texto, enlaces, lista de imágenes)
  nav_buscar.lua    búsqueda con DuckDuckGo (versión HTML)
  nav_imagenes.lua  descarga y reducción de imágenes (en segundo plano)
  nav_vista.lua     documento HTML final para MuPDF y página de inicio
  nav_datos.lua     favoritos, historial, páginas guardadas y ajustes (settings/navegador.lua)
EPUB/PDF/… enlazados → <carpeta de libros>/Descargas. Sin JavaScript.
La versión 1 abría cada página como un libro en el lector; Datos.migrar() borra sus restos una vez.

@module koplugin.navegador
--]]--

local Dispatcher = require("dispatcher")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local Datos = require("nav_datos")

local Navegador = WidgetContainer:extend{
    name = "navegador",
    is_doc_only = false,
}

function Navegador:onDispatcherRegisterActions()
    Dispatcher:registerAction("navegador_abrir", { category = "none", event = "AbrirNavegador",
        title = "Navegador web", general = true })
end

function Navegador:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
    local ok, err = pcall(Datos.migrar)
    if not ok then logger.warn("Navegador: migración", err) end
end

--- Abre el navegador (lo llaman el botón de Inicio, el menú y el gesto).
function Navegador:abrir()
    local App = require("nav_app")
    if App.instancia then return end
    UIManager:show(App:new{ plugin = self }, "flashui")
end

-- nombre antiguo (lo usa el plugin "inicio")
function Navegador:abrirEntrada()
    self:abrir()
end

function Navegador:onAbrirNavegador()
    self:abrir()
    return true
end

function Navegador:abrirLibro(file)
    UIManager:nextTick(function()
        if self.ui.document then
            self.ui:switchDocument(file)
        else
            require("apps/reader/readerui"):showReader(file)
        end
    end)
end

function Navegador:addToMainMenu(menu_items)
    menu_items.navegador = {
        text = "Navegador web",
        sorting_hint = self.ui.document and "tools" or "main",
        callback = function() self:abrir() end,
    }
end

return Navegador

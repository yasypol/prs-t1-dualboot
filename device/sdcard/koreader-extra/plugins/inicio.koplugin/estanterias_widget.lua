--[[--
Estanterías por estado (plugin "inicio", PRS-T1): En lectura · Por leer · Terminados · En espera.
Recorre las carpetas de libros (Libros.todosLosLibros), agrupa por estado (BookList.getBookStatus) y muestra
una cuadrícula de 3×3 portadas por página. Tocar una portada abre el libro; mantener pulsado: Abrir /
Información del libro.
Tecla MENU: Buscar… / Quitar búsqueda / Ordenar por…, como en la Biblioteca (inicio_buscar.lua): la búsqueda vale para las cuatro estanterías (el
número de cada pestaña es el de resultados); el orden se guarda en inicio_est_orden(_inverso). Atrás quita
la búsqueda.
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Buscar = require("inicio_buscar")
local Libros = require("inicio_libros")
local UI = require("inicio_ui")
local Screen = Device.screen

local PAD = 12
local COLS, FILAS = 3, 3
local ESTADOS = {
    { id = "reading",   nombre = "En lectura" },
    { id = "new",       nombre = "Por leer" },
    { id = "complete",  nombre = "Terminados" },
    { id = "abandoned", nombre = "En espera" },
}

local Estanterias = InputContainer:extend{
    ui = nil,
    inicio = nil,          -- pantalla de inicio (para abrir libros cerrándola también)
    estado = "reading",
    pagina = 1,
    covers_fullscreen = true,
    campos_historial = { "estado", "busqueda" },   -- historial de vistas (inicio_ui.lua): Atrás = vista anterior
}

function Estanterias:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.key_events = {}
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
        self.key_events.PaginaSig = { { Device.input.group.PgFwd } }
        self.key_events.PaginaAnt = { { Device.input.group.PgBack } }
        self.key_events.MenuVista = { { "Menu" } }   -- tecla MENU: buscar / ordenar
    end
    self.ges_events = {
        DeslizarEst = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
    }
    self.dithered = true
    self.orden = G_reader_settings:readSetting("inicio_est_orden") or "titulo"
    self.inverso = G_reader_settings:isTrue("inicio_est_orden_inverso")
    self.busqueda = nil
    self.historial = {}
    self.todos = {}
    for _, f in ipairs(Libros.todosLosLibros()) do
        table.insert(self.todos, Libros.metadatos(self.ui, f))
    end
    if self.restaurar then   -- al volver de un libro (Inicio:restaurarOrigen)
        UI.restaurarVista(self, self.restaurar)
        self.restaurar = nil
        self:agrupar()
        self.pagina = math.max(1, math.min(self.pagina, self:paginas()))
        self:construir()
        return
    end
    self:agrupar()
    -- empezar por la primera estantería con libros
    if #self.grupos[self.estado] == 0 then
        for _, e in ipairs(ESTADOS) do
            if #self.grupos[e.id] > 0 then self.estado = e.id break end
        end
    end
    self:construir()
end

--- Reparte los libros (que cumplen la búsqueda) por estado y los ordena.
function Estanterias:agrupar()
    self.grupos = { reading = {}, new = {}, complete = {}, abandoned = {} }
    for _, m in ipairs(self.todos) do
        if Buscar.coincide(m, self.busqueda) then
            table.insert(self.grupos[m.status] or self.grupos.reading, m)
        end
    end
    for _, g in pairs(self.grupos) do Buscar.ordenar(g, self.orden, self.inverso) end
end

function Estanterias:actualizar()
    self:agrupar()
    self.pagina = 1
    self:construir()
    UIManager:setDirty(self, "ui")
end

function Estanterias:buscar()
    Buscar.dialogoBuscar{
        titulo = "Buscar en las estanterías",
        texto = self.busqueda and self.busqueda.texto,
        al_buscar = function(b)
            UI.historialGuardar(self, "busqueda")
            self.busqueda = b
            self:agrupar()
            -- si en la estantería actual no hay nada, ir a la primera que tenga resultados
            if #self.grupos[self.estado] == 0 then
                for _, e in ipairs(ESTADOS) do
                    if #self.grupos[e.id] > 0 then self.estado = e.id break end
                end
            end
            self.pagina = 1
            self:construir()
            UIManager:setDirty(self, "ui")
        end,
        al_quitar = function() self:quitarBusqueda() end,
    }
end

--- Vuelve a la vista anterior del historial (estantería, búsqueda y página). false si no hay.
function Estanterias:volver()
    if not UI.historialVolver(self) then return false end
    self:agrupar()
    self.pagina = math.max(1, math.min(self.pagina, self:paginas()))
    self:construir()
    UIManager:setDirty(self, "ui")
    return true
end

function Estanterias:quitarBusqueda()
    if UI.historialUltimo(self) == "busqueda" and self:volver() then return end
    self.busqueda = nil
    self:actualizar()
end

function Estanterias:elegirOrden()
    Buscar.dialogoOrden{ opciones = { "titulo", "autor", "serie", "fichero", "recientes" },
        actual = self.orden, inverso = self.inverso, al_elegir = function(id, inverso)
            self.orden, self.inverso = id, inverso
            G_reader_settings:saveSetting("inicio_est_orden", id)
            G_reader_settings:saveSetting("inicio_est_orden_inverso", inverso)
            self:actualizar()
        end }
end

function Estanterias:onMenuVista()
    return Buscar.menu{
        titulo = "Estanterías",
        busqueda = self.busqueda,
        al_buscar = function() self:buscar() end,
        al_quitar = function() self:quitarBusqueda() end,
        texto_orden = Buscar.textoOrden(self.orden, self.inverso),
        al_ordenar = function() self:elegirOrden() end,
    }
end

function Estanterias:opciones(m)
    local dialogo
    dialogo = ButtonDialog:new{
        title = m.title, title_align = "center",
        buttons = {
            {{ text = "Abrir", callback = function() UIManager:close(dialogo); self:abrir(m.file) end }},
            {{ text = "Información del libro", callback = function()
                UIManager:close(dialogo)
                pcall(self.ui.bookinfo.show, self.ui.bookinfo, m.file)
            end }},
        },
    }
    UIManager:show(dialogo)
end

function Estanterias:onClose()
    if self:volver() then return true end
    if self.busqueda then
        self.busqueda = nil
        self:actualizar()
        return true
    end
    UIManager:close(self, "flashpartial")
    return true
end

function Estanterias:onShowingReader()
    UIManager:close(self)
end

function Estanterias:porPagina() return COLS * FILAS end

function Estanterias:paginas()
    return math.max(1, math.ceil(#self.grupos[self.estado] / (COLS * FILAS)))
end

function Estanterias:irA(pagina)
    pagina = math.max(1, math.min(self:paginas(), pagina))
    if pagina ~= self.pagina then
        self.pagina = pagina
        self:construir()
        UIManager:setDirty(self, "ui")
    end
    return true
end

function Estanterias:onPaginaSig() return self:irA(self.pagina + 1) end
function Estanterias:onPaginaAnt() return self:irA(self.pagina - 1) end

function Estanterias:onDeslizarEst(_, ges)
    if ges.direction == "west" then return self:onPaginaSig() end
    if ges.direction == "east" then return self:onPaginaAnt() end
    if ges.direction == "south" then return self:onClose() end
end

function Estanterias:cambiarEstado(id)
    if id == self.estado then return end
    UI.historialGuardar(self, "pestana")
    self.estado = id
    self.pagina = 1
    self:construir()
    UIManager:setDirty(self, "ui")
end

--- Cómo rehacer esta vista al volver de un libro (Inicio:restaurarOrigen).
function Estanterias:descriptor()
    return { tipo = "estanterias", estado = UI.estadoVista(self) }
end

function Estanterias:abrir(file)
    local vistas = { self:descriptor() }
    UIManager:close(self)
    if self.inicio then
        self.inicio:abrir(file, vistas)
    else
        require("apps/reader/readerui"):showReader(file)
    end
end

function Estanterias:construir()
    local W, H = self.dimen.w, self.dimen.h
    local linea = function() return LineWidget:new{ dimen = Geom:new{ w = W, h = 1 } } end

    local cabecera = HorizontalGroup:new{
        HorizontalSpan:new{ width = PAD },
        LeftContainer:new{ dimen = Geom:new{ w = W - 2 * PAD - 120, h = 44 },
            TextWidget:new{ text = self.busqueda and ("Estanterías · " .. Buscar.descripcion(self.busqueda)) or "Estanterías",
                face = Font:getFace("cfont", 22), bold = true, max_width = W - 2 * PAD - 130 } },
        ButtonTable:new{ width = 120, show_parent = self,
            buttons = {{ { text = (UI.hayHistorial(self) or self.busqueda) and "Volver" or "Cerrar",
                callback = function() self:onClose() end } }} },
    }

    local fila = {}
    for _, e in ipairs(ESTADOS) do
        local id = e.id
        table.insert(fila, {
            text = e.nombre .. " (" .. #self.grupos[id] .. ")" .. (id == self.estado and " ✓" or ""),
            font_bold = id == self.estado,
            font_size = 15,
            callback = function() self:cambiarEstado(id) end,
        })
    end
    local pestanas = HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
        ButtonTable:new{ width = W - 2 * PAD, show_parent = self, buttons = { fila } } }

    local pie_alto = 56
    local disponible = H - 44 - 1 - 8 - pestanas:getSize().h - 8 - 1 - pie_alto
    local celda_w = math.floor((W - (COLS + 1) * PAD) / COLS)
    local celda_h = math.floor(disponible / FILAS)
    local titulo_h = 40
    local portada_h = celda_h - titulo_h - 10

    local lista = self.grupos[self.estado]
    local rejilla = VerticalGroup:new{ align = "left" }
    if #lista == 0 then
        table.insert(rejilla, CenterContainer:new{ dimen = Geom:new{ w = W, h = disponible },
            TextBoxWidget:new{ text = self.busqueda and ("No se ha encontrado nada para " .. Buscar.descripcion(self.busqueda) .. ".")
                or "No hay libros en esta estantería.", face = Font:getFace("cfont", 18),
                width = W - 4 * PAD, alignment = "center" } })
    else
        local inicio_idx = (self.pagina - 1) * COLS * FILAS
        for r = 0, FILAS - 1 do
            local hg = HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = PAD } }
            for c = 1, COLS do
                local idx = inicio_idx + r * COLS + c
                local m = lista[idx]
                if m then
                    table.insert(hg, VerticalGroup:new{
                        align = "center",
                        UI.miniatura(self.ui, m.file, celda_w, portada_h, {
                            titulo = m.title,
                            on_tap = function() self:abrir(m.file) end,
                            on_hold = function() self:opciones(m) end,
                        }),
                        VerticalSpan:new{ width = 2 },
                        TextBoxWidget:new{ text = m.title, face = Font:getFace("cfont", 13),
                            width = celda_w, height = titulo_h, height_overflow_show_ellipsis = true,
                            alignment = "center" },
                    })
                else
                    table.insert(hg, HorizontalSpan:new{ width = celda_w })
                end
                table.insert(hg, HorizontalSpan:new{ width = PAD })
            end
            table.insert(rejilla, hg)
            table.insert(rejilla, VerticalSpan:new{ width = 8 })
            if inicio_idx + (r + 1) * COLS >= #lista then break end
        end
    end
    local hueco = math.max(0, disponible - rejilla:getSize().h)

    local pie = HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
        ButtonTable:new{ width = W - 2 * PAD, show_parent = self, buttons = {{
            { text = "« Anterior", enabled = self.pagina > 1, callback = function() self:onPaginaAnt() end },
            { text = "Página " .. self.pagina .. " de " .. self:paginas(), enabled = false, callback = function() end },
            { text = "Siguiente »", enabled = self.pagina < self:paginas(), callback = function() self:onPaginaSig() end },
        }} } }

    self[1] = FrameContainer:new{
        width = W, height = H, background = Blitbuffer.COLOR_WHITE,
        bordersize = 0, padding = 0, margin = 0,
        VerticalGroup:new{
            align = "left",
            cabecera,
            linea(),
            VerticalSpan:new{ width = 8 },
            pestanas,
            VerticalSpan:new{ width = 8 },
            rejilla,
            VerticalSpan:new{ width = hueco },
            linea(),
            pie,
        },
    }
end

return Estanterias

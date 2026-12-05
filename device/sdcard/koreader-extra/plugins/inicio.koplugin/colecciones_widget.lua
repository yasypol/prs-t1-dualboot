--[[--
Colecciones (plugin "inicio", PRS-T1): cuadrícula 3×2 con la portada del primer libro de cada colección
de KOReader, su nombre y cuántos libros tiene. Tocar = ver sus libros en la vista de Biblioteca.
"Nueva" crea una colección; "Gestionar" abre el gestor de KOReader (renombrar, borrar, conectar carpetas…)
y, al cerrarlo, esta vista se actualiza.
Tecla MENU: Buscar… / Quitar búsqueda / Ordenar por… / Nueva colección / Gestionar… (inicio_buscar.lua).
Buscar: por nombre de colección, o por título/autor/serie/fichero de sus libros (salen las
colecciones con algún libro que coincide, y al abrir una se ven solo esos libros). Ordenar: orden propio de
KOReader, nombre o nº de libros (inicio_cols_orden(_inverso)). Atrás quita la búsqueda.
Colecciones por género y "★ 5 estrellas" (2026-12-05, inicio_generos.lua): se rehacen solas al abrir esta vista si
llegaron datos nuevos de Calibre, o a mano con MENU → Actualizar por género.
En pantalla se llama "Géneros" (2026-12-05, petición del usuario); por dentro son colecciones de KOReader.
Datos: ReadCollection (frontend/readcollection.lua): coll[nombre][file] = {file, order}, coll_settings[nombre].order.
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local ReadCollection = require("readcollection")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local logger = require("logger")
local Buscar = require("inicio_buscar")
local Generos = require("inicio_generos")
local Libros = require("inicio_libros")
local UI = require("inicio_ui")
local Screen = Device.screen

local PAD = 12
local COLS, FILAS = 3, 2

local Colecciones = InputContainer:extend{
    ui = nil,
    inicio = nil,
    pagina = 1,
    covers_fullscreen = true,
    campos_historial = { "busqueda" },   -- historial de vistas (inicio_ui.lua): Atrás = vista anterior
}

function Colecciones:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.key_events = {}
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
        self.key_events.PaginaSig = { { Device.input.group.PgFwd } }
        self.key_events.PaginaAnt = { { Device.input.group.PgBack } }
        self.key_events.MenuVista = { { "Menu" } }   -- tecla MENU: buscar / ordenar
    end
    self.ges_events = {
        DeslizarCol = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
    }
    self.dithered = true
    self.orden = G_reader_settings:readSetting("inicio_cols_orden") or "manual"
    self.inverso = G_reader_settings:isTrue("inicio_cols_orden_inverso")
    self.busqueda = nil
    self.historial = {}
    self.meta = {}
    if Generos.pendiente() then   -- llegaron libros o metadatos de Calibre
        local ok, r = pcall(Generos.actualizar)
        if not ok then logger.err("Colecciones: géneros:", r) end
    end
    self:cargar()
    if self.restaurar then   -- al volver de un libro (Inicio:restaurarOrigen)
        UI.restaurarVista(self, self.restaurar)
        self.restaurar = nil
        self:filtrar()
        self.pagina = math.max(1, math.min(self.pagina, self:paginas()))
    end
    self:construir()
end

function Colecciones:titulo(nombre)
    if self.ui and self.ui.collections and self.ui.collections.getCollectionTitle then
        local ok, t = pcall(self.ui.collections.getCollectionTitle, self.ui.collections, nombre)
        if ok and t then return t end
    end
    return nombre
end

function Colecciones:cargar()
    pcall(ReadCollection._read, ReadCollection)
    self.todas = {}
    for nombre, libros in pairs(ReadCollection.coll or {}) do
        local ordenados = ReadCollection:getOrderedCollection(nombre)
        local settings = (ReadCollection.coll_settings or {})[nombre] or {}
        local files = {}
        for _, item in ipairs(ordenados) do table.insert(files, item.file) end
        table.insert(self.todas, {
            nombre = nombre,
            titulo = self:titulo(nombre),
            n = #ordenados,
            files = files,
            primero = files[1],
            orden = settings.order or 999,
            carpetas = settings.folders ~= nil,
        })
    end
    self:filtrar()
end

function Colecciones:metadatos(file)
    local m = self.meta[file]
    if not m then
        m = Libros.metadatos(self.ui, file)
        self.meta[file] = m
    end
    return m
end

--- Aplica la búsqueda y el orden a self.todas → self.lista
function Colecciones:filtrar()
    self.lista = {}
    local b = self.busqueda
    for _, c in ipairs(self.todas) do
        c.coinciden, c.primero_busqueda = nil, nil
        if not b then
            table.insert(self.lista, c)
        elseif b.campo == "nombre" then
            if Buscar.coincideTexto(c.titulo, b) then table.insert(self.lista, c) end
        else
            local n = 0
            for _, f in ipairs(c.files) do
                if Buscar.coincide(self:metadatos(f), b) then
                    n = n + 1
                    c.primero_busqueda = c.primero_busqueda or f
                end
            end
            if n > 0 then c.coinciden = n; table.insert(self.lista, c) end
        end
    end
    local orden, inv = self.orden, self.inverso
    local natcmp = require("sort").natsort_cmp()
    table.sort(self.lista, function(a, b2)
        if orden == "libros" and a.n ~= b2.n then
            if inv then return a.n < b2.n end
            return a.n > b2.n
        elseif orden == "manual" and a.orden ~= b2.orden then
            if inv then return a.orden > b2.orden end
            return a.orden < b2.orden
        end
        local x, y = Buscar.normalizar(a.titulo), Buscar.normalizar(b2.titulo)
        if x ~= y then
            if inv and orden == "nombre" then return natcmp(y, x) end
            return natcmp(x, y)
        end
        return a.nombre < b2.nombre
    end)
end

function Colecciones:actualizar()
    self:filtrar()
    self.pagina = 1
    self:construir()
    UIManager:setDirty(self, "ui")
end

function Colecciones:buscar()
    Buscar.dialogoBuscar{
        titulo = "Buscar géneros",
        descripcion = "Nombre: por el nombre del género. Los demás: por sus libros.",
        texto = self.busqueda and self.busqueda.texto,
        campos = { "nombre", "todo", "titulo", "autor", "serie", "fichero" },
        al_buscar = function(b) UI.historialGuardar(self, "busqueda"); self.busqueda = b; self:actualizar() end,
        al_quitar = function() self:quitarBusqueda() end,
    }
end

--- Vuelve a la vista anterior del historial, en su página. false si no hay.
function Colecciones:volver()
    if not UI.historialVolver(self) then return false end
    self:filtrar()
    self.pagina = math.max(1, math.min(self.pagina, self:paginas()))
    self:construir()
    UIManager:setDirty(self, "ui")
    return true
end

function Colecciones:quitarBusqueda()
    if UI.historialUltimo(self) == "busqueda" and self:volver() then return end
    self.busqueda = nil
    self:actualizar()
end

function Colecciones:onMenuVista()
    return Buscar.menu{
        titulo = "Géneros",
        busqueda = self.busqueda,
        al_buscar = function() self:buscar() end,
        al_quitar = function() self:quitarBusqueda() end,
        texto_orden = Buscar.textoOrden(self.orden, self.inverso),
        al_ordenar = function() self:elegirOrden() end,
        extra = {{ { text = "Nuevo género", callback = function() self:nueva() end },
                   { text = "Gestionar…", callback = function() self:gestionar() end } },
                 { { text = "Actualizar géneros de Calibre", callback = function() self:actualizarGeneros() end } }},
    }
end

function Colecciones:actualizarGeneros()
    local ok, r, err = pcall(Generos.actualizar)
    local texto
    if not ok then
        logger.err("Colecciones: géneros:", r)
        texto = "No se pudieron actualizar los géneros."
    elseif not r then
        texto = err
    else
        texto = string.format("Géneros de Calibre actualizados: %d.", r.creadas)
        if #r.saltadas > 0 then
            texto = texto .. "\nNo se han tocado (ya tenías uno con ese nombre): "
                .. table.concat(r.saltadas, ", ")
        end
    end
    UIManager:show(InfoMessage:new{ text = texto, timeout = 4 })
    self:refrescar()
end

function Colecciones:elegirOrden()
    Buscar.dialogoOrden{ opciones = { "manual", "nombre", "libros" }, actual = self.orden, inverso = self.inverso,
        al_elegir = function(id, inverso)
            self.orden, self.inverso = id, inverso
            G_reader_settings:saveSetting("inicio_cols_orden", id)
            G_reader_settings:saveSetting("inicio_cols_orden_inverso", inverso)
            self:actualizar()
        end }
end

function Colecciones:refrescar()
    self.meta = {}
    self:cargar()
    self.pagina = math.min(self.pagina, self:paginas())
    self:construir()
    UIManager:setDirty(self, "ui")
end

function Colecciones:porPagina() return COLS * FILAS end

function Colecciones:paginas()
    return math.max(1, math.ceil(#self.lista / (COLS * FILAS)))
end

function Colecciones:irA(p)
    p = math.max(1, math.min(self:paginas(), p))
    if p ~= self.pagina then self.pagina = p; self:construir(); UIManager:setDirty(self, "ui") end
    return true
end

function Colecciones:onPaginaSig() return self:irA(self.pagina + 1) end
function Colecciones:onPaginaAnt() return self:irA(self.pagina - 1) end

function Colecciones:onDeslizarCol(_, ges)
    if ges.direction == "west" then return self:onPaginaSig() end
    if ges.direction == "east" then return self:onPaginaAnt() end
    if ges.direction == "south" then return self:onClose() end
end

function Colecciones:onClose()
    if self:volver() then return true end
    if self.busqueda then
        self.busqueda = nil
        self:actualizar()
        return true
    end
    UIManager:close(self, "flashpartial")
    if self.inicio then self.inicio:refrescar() end
    return true
end

function Colecciones:onShowingReader()
    UIManager:close(self)
end

--- Cómo rehacer esta vista al volver de un libro (Inicio:restaurarOrigen).
function Colecciones:descriptor()
    return { tipo = "colecciones", estado = UI.estadoVista(self) }
end

function Colecciones:abrir(c)
    local ok, Bib = pcall(require, "biblioteca_widget")
    if not ok then logger.err("Inicio: colecciones:", Bib) return end
    local okw, w = pcall(Bib.new, Bib, {
        ui = self.ui, inicio = self.inicio, coleccion = c.nombre, titulo_coleccion = c.titulo,
        -- buscando por libros: abrir la colección con la misma búsqueda
        busqueda = (self.busqueda and self.busqueda.campo ~= "nombre")
            and { texto = self.busqueda.texto, campo = self.busqueda.campo } or nil,
        al_cerrar = function() self:refrescar() end,
        padre = self,
    })
    if okw then
        UIManager:show(w, "flashui")
    else
        logger.err("Inicio: colección:", w)
        UIManager:show(InfoMessage:new{ text = "No se pudo abrir el género." })
    end
end

function Colecciones:nueva()
    local dialogo
    dialogo = InputDialog:new{
        title = "Nuevo género",
        input_hint = "Nombre",
        buttons = {{
            { text = "Cancelar", id = "close", callback = function() UIManager:close(dialogo) end },
            { text = "Crear", is_enter_default = true, callback = function()
                local nombre = dialogo:getInputText():gsub("^%s+", ""):gsub("%s+$", "")
                if nombre == "" then return end
                if ReadCollection.coll and ReadCollection.coll[nombre] then
                    UIManager:show(InfoMessage:new{ text = "Ya existe un género con ese nombre." })
                    return
                end
                UIManager:close(dialogo)
                ReadCollection:addCollection(nombre)
                ReadCollection:write({ [nombre] = true })
                self:refrescar()
            end },
        }},
    }
    UIManager:show(dialogo)
    dialogo:onShowKeyboard()
end

function Colecciones:gestionar()
    local coll = self.ui and self.ui.collections
    if not coll then return end
    coll:onShowCollList()
    -- al cerrar el gestor de KOReader, actualizar esta vista
    local lista = coll.coll_list
    if lista and lista.close_callback then
        local original = lista.close_callback
        lista.close_callback = function(...)
            original(...)
            self:refrescar()
        end
    end
end

function Colecciones:construir()
    local W, H = self.dimen.w, self.dimen.h
    local linea = function() return LineWidget:new{ dimen = Geom:new{ w = W, h = 1 } } end

    local cabecera = HorizontalGroup:new{
        HorizontalSpan:new{ width = PAD },
        LeftContainer:new{ dimen = Geom:new{ w = W - 2 * PAD - 120, h = 44 },
            TextWidget:new{ text = self.busqueda and (Buscar.descripcion(self.busqueda) .. ": " .. #self.lista)
                    or ("Géneros (" .. #self.lista .. ")"),
                face = Font:getFace("cfont", 21), bold = true, max_width = W - 2 * PAD - 130 } },
        ButtonTable:new{ width = 120, show_parent = self,
            buttons = {{ { text = (UI.hayHistorial(self) or self.busqueda) and "Volver" or "Cerrar", font_size = 16,
                callback = function() self:onClose() end } }} },
    }
    local herramientas = HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
        ButtonTable:new{ width = W - 2 * PAD, show_parent = self, buttons = {{
            { text = "Nuevo género", font_size = 15, callback = function() self:nueva() end },
            { text = "Gestionar…", font_size = 15, callback = function() self:gestionar() end },
        }} } }
    local pie = HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
        ButtonTable:new{ width = W - 2 * PAD, show_parent = self, buttons = {{
            { text = "« Anterior", enabled = self.pagina > 1, callback = function() self:onPaginaAnt() end },
            { text = "Página " .. self.pagina .. " de " .. self:paginas(), enabled = false, callback = function() end },
            { text = "Siguiente »", enabled = self.pagina < self:paginas(), callback = function() self:onPaginaSig() end },
        }} } }

    local disponible = H - cabecera:getSize().h - 1 - 6 - herramientas:getSize().h - 6 - 1 - pie:getSize().h
    local celda_w = math.floor((W - (COLS + 1) * PAD) / COLS)
    local celda_h = math.floor(disponible / FILAS)
    local portada_h = celda_h - 62
    local rejilla = VerticalGroup:new{ align = "left" }
    local base = (self.pagina - 1) * COLS * FILAS
    for r = 0, FILAS - 1 do
        local hg = HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = PAD } }
        for c = 1, COLS do
            local col = self.lista[base + r * COLS + c]
            if col then
                local portada
                local opts = { titulo = col.titulo, font_size = 18, on_tap = function() self:abrir(col) end }
                local primero = col.primero_busqueda or col.primero
                if primero then
                    portada = UI.miniatura(self.ui, primero, celda_w, portada_h, opts)
                else
                    portada = UI.miniaturaImagen(nil, celda_w, portada_h, opts)
                end
                table.insert(hg, VerticalGroup:new{ align = "center",
                    portada,
                    VerticalSpan:new{ width = 2 },
                    TextBoxWidget:new{ text = col.titulo, face = Font:getFace("cfont", 15), bold = true,
                        width = celda_w, height = 36, height_overflow_show_ellipsis = true, alignment = "center" },
                    TextWidget:new{ text = (col.coinciden and (col.coinciden .. " de ") or "")
                            .. col.n .. (col.n == 1 and " libro" or " libros") .. (col.carpetas and " · carpeta" or ""),
                        face = Font:getFace("cfont", 12), max_width = celda_w },
                })
            else
                table.insert(hg, HorizontalSpan:new{ width = celda_w })
            end
            table.insert(hg, HorizontalSpan:new{ width = PAD })
        end
        table.insert(rejilla, hg)
        table.insert(rejilla, VerticalSpan:new{ width = 6 })
        if base + (r + 1) * COLS >= #self.lista then break end
    end
    if #self.lista == 0 then
        rejilla = CenterContainer:new{ dimen = Geom:new{ w = W, h = disponible },
            TextBoxWidget:new{ text = self.busqueda and ("Ningún género para " .. Buscar.descripcion(self.busqueda) .. ".")
                or "No hay géneros.", face = Font:getFace("cfont", 18), width = W - 4 * PAD, alignment = "center" } }
    end
    local hueco = math.max(0, disponible - rejilla:getSize().h)

    self[1] = FrameContainer:new{
        width = W, height = H, background = Blitbuffer.COLOR_WHITE,
        bordersize = 0, padding = 0, margin = 0,
        VerticalGroup:new{
            align = "left",
            cabecera, linea(),
            VerticalSpan:new{ width = 6 }, herramientas, VerticalSpan:new{ width = 6 },
            rejilla,
            VerticalSpan:new{ width = hueco },
            linea(), pie,
        },
    }
end

return Colecciones

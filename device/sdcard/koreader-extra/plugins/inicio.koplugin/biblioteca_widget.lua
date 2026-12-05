--[[--
Biblioteca (plugin "inicio", PRS-T1): todos los libros del lector.

  - Vista lista (miniatura, título, autor · serie, progreso) u otra en cuadrícula 3×3 de portadas.
  - Tecla MENU: Buscar… / Quitar búsqueda / Ordenar por… (inicio_buscar.lua).
  - Buscar: por título, autor, serie, nombre de fichero o en todo; sin distinguir
    mayúsculas ni acentos; varias palabras = todas. Atrás quita la búsqueda.
  - Ordenar: título, autor, serie, fichero, añadidos (y orden propio en una colección); tocar el criterio
    actual invierte el sentido.
  - Agrupar: por autor o por serie (lista de nombres con nº de libros → libros de ese autor/serie); en esa
    lista se busca por nombre y se ordena por nombre o por nº de libros.
  - Atrás (tecla, botón "Volver" o deslizar hacia abajo) vuelve a la vista anterior en la misma página: de los libros
    de un autor/serie a la lista de autores/series donde se estaba, de una búsqueda a lo de antes, etc.
    (historial en inicio_ui.lua, 2026-12-04).
  - Tocar = abrir; mantener pulsado = Abrir / Información del libro.
  - "Carpetas": cerrar y usar el explorador de archivos de KOReader.
  - Con `coleccion = "<nombre>"`: solo los libros de esa colección de KOReader (ReadCollection).
Carpetas recorridas: home_dir de KOReader y, si existen, /mnt/onboard/Books y /mnt/onboard/Calibre.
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
local ProgressWidget = require("ui/widget/progresswidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local lfs = require("libs/libkoreader-lfs")
local Buscar = require("inicio_buscar")
local Libros = require("inicio_libros")
local UI = require("inicio_ui")
local Screen = Device.screen

local PAD = 12
local FILAS_LISTA = 8
local COLS, FILAS = 3, 3
local NOMBRE_ESTADO = { new = "Nuevo", complete = "Terminado", abandoned = "En espera" }

local Biblioteca = InputContainer:extend{
    ui = nil,
    inicio = nil,
    coleccion = nil,       -- nombre interno de una colección (opcional)
    titulo_coleccion = nil,
    al_cerrar = nil,       -- función a llamar al cerrar (p. ej. refrescar la vista de colecciones)
    busqueda = nil,        -- búsqueda inicial { texto, campo } (opcional; p. ej. desde Colecciones)
    padre = nil,           -- vista que la abrió (Colecciones), para volver a ella desde un libro
    restaurar = nil,       -- estado guardado (UI.estadoVista) al volver de un libro
    covers_fullscreen = true,
    campos_historial = { "modo", "filtro", "busqueda" },
}

function Biblioteca:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.key_events = {}
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
        self.key_events.PaginaSig = { { Device.input.group.PgFwd } }
        self.key_events.PaginaAnt = { { Device.input.group.PgBack } }
        self.key_events.MenuVista = { { "Menu" } }   -- tecla MENU: buscar / ordenar
    end
    self.ges_events = {
        DeslizarBib = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
    }
    self.dithered = true
    -- orden de los libros: uno para la biblioteca y otro para las colecciones
    self.clave_orden = self.coleccion and "inicio_col_orden" or "inicio_bib_orden"
    self.orden = G_reader_settings:readSetting(self.clave_orden) or (self.coleccion and "coleccion" or "titulo")
    self.inverso = G_reader_settings:isTrue(self.clave_orden .. "_inverso")
    self.orden_grupos = G_reader_settings:readSetting("inicio_bib_orden_grupos") or "nombre"
    self.inverso_grupos = G_reader_settings:isTrue("inicio_bib_orden_grupos_inverso")
    self.vista = G_reader_settings:readSetting("inicio_bib_vista") or "lista"
    self.modo = "libros"        -- "libros" | "autores" | "series"
    self.filtro = nil           -- { tipo = "autor"|"serie", valor = "…" }
    self.pagina = 1
    self.historial = {}
    self:cargar()
    if self.restaurar then
        UI.restaurarVista(self, self.restaurar)
        self.restaurar = nil
        self.pagina = math.max(1, math.min(self.pagina, self:paginas()))
        self.lista_actual = nil
    end
    self:construir()
    self:extraerPortadas()
end

function Biblioteca:extraerPortadas()
    local files = {}
    for _, l in ipairs(self.libros) do table.insert(files, l.file) end
    Libros.extraerFaltantes(files, function()
        if self.cerrada then return end
        self:recargar()
    end)
end

function Biblioteca:onCloseWidget()
    self.cerrada = true
end

--- Lee todos los libros y sus metadatos (una vez al abrir la vista).
function Biblioteca:cargar()
    if self.coleccion then
        local ReadCollection = require("readcollection")
        pcall(ReadCollection._read, ReadCollection)
        self.libros = {}
        if ReadCollection.coll and ReadCollection.coll[self.coleccion] then
            for i, item in ipairs(ReadCollection:getOrderedCollection(self.coleccion)) do
                local m = Libros.metadatos(self.ui, item.file)
                m.orden_col = i
                table.insert(self.libros, m)
            end
        end
        return
    end
    local files = Libros.todosLosLibros()
    self.libros = {}
    for _, f in ipairs(files) do
        table.insert(self.libros, Libros.metadatos(self.ui, f))
    end
end

function Biblioteca:ordenar(lista)
    -- dentro de una serie, por su número (salvo que se haya pedido otro orden que no sea el título)
    if self.filtro and self.filtro.tipo == "serie" and self.orden == "titulo" and not self.inverso then
        return Buscar.ordenar(lista, "serie", false)
    end
    return Buscar.ordenar(lista, self.orden, self.inverso)
end

--- Elementos que se muestran ahora: libros (filtrados/ordenados) o nombres de autores/series.
function Biblioteca:elementos()
    if self.modo == "autores" or self.modo == "series" then
        local cuenta = {}
        for _, l in ipairs(self.libros) do
            local valores = (self.modo == "autores") and l.autores or { l.series }
            for _, v in ipairs(valores) do
                if v and v ~= "" then cuenta[v] = (cuenta[v] or 0) + 1 end
            end
        end
        local out = {}
        for nombre, n in pairs(cuenta) do
            if Buscar.coincideTexto(nombre, self.busqueda) then
                table.insert(out, { grupo = nombre, n = n, clave = Buscar.normalizar(nombre) })
            end
        end
        local por_libros, inv = (self.orden_grupos == "libros"), self.inverso_grupos
        local natcmp = require("sort").natsort_cmp()
        table.sort(out, function(a, b)
            if por_libros and a.n ~= b.n then
                if inv then return a.n < b.n end
                return a.n > b.n                 -- más libros primero
            end
            if a.clave ~= b.clave then
                if inv and not por_libros then return natcmp(b.clave, a.clave) end
                return natcmp(a.clave, b.clave)
            end
            return a.grupo < b.grupo
        end)
        return out
    end
    local out = {}
    for _, l in ipairs(self.libros) do
        local ok = Buscar.coincide(l, self.busqueda)
        if ok and self.filtro then
            ok = false
            if self.filtro.tipo == "autor" then
                for _, a in ipairs(l.autores) do if a == self.filtro.valor then ok = true end end
            else
                ok = (l.series == self.filtro.valor)
            end
        end
        if ok then table.insert(out, l) end
    end
    return self:ordenar(out)
end

function Biblioteca:porPagina()
    if self.modo ~= "libros" then return FILAS_LISTA + 2 end
    return (self.vista == "lista") and FILAS_LISTA or COLS * FILAS
end

function Biblioteca:paginas()
    return math.max(1, math.ceil(#(self.lista_actual or self:elementos()) / self:porPagina()))
end

function Biblioteca:refrescar()
    self.lista_actual = nil
    self:construir()
    UIManager:setDirty(self, "ui")
end

function Biblioteca:irA(p)
    p = math.max(1, math.min(self:paginas(), p))
    if p ~= self.pagina then self.pagina = p; self:refrescar() end
    return true
end

function Biblioteca:onPaginaSig() return self:irA(self.pagina + 1) end
function Biblioteca:onPaginaAnt() return self:irA(self.pagina - 1) end

function Biblioteca:onDeslizarBib(_, ges)
    if ges.direction == "west" then return self:onPaginaSig() end
    if ges.direction == "east" then return self:onPaginaAnt() end
    if ges.direction == "south" then return self:onClose() end
end

--- Vuelve a la vista anterior del historial, en su página. false si no hay.
function Biblioteca:volver()
    if not UI.historialVolver(self) then return false end
    self.lista_actual = nil
    self.pagina = math.max(1, math.min(self.pagina, self:paginas()))
    self:refrescar()
    return true
end

--- Quitar la búsqueda: si se llegó a ella buscando, volver a lo de antes (en su página).
function Biblioteca:quitarBusqueda()
    if UI.historialUltimo(self) == "busqueda" and self:volver() then return end
    self.busqueda = nil
    self.pagina = 1
    self:refrescar()
end

function Biblioteca:onClose()
    if self:volver() then return true end
    -- búsqueda inicial (p. ej. abierta desde Colecciones): Atrás primero la quita
    if self.busqueda then
        self.busqueda = nil
        self.pagina = 1
        self:refrescar()
        return true
    end
    UIManager:close(self, "flashpartial")
    if self.al_cerrar then self.al_cerrar()
    elseif self.inicio then self.inicio:refrescar() end
    return true
end

function Biblioteca:onShowingReader()
    UIManager:close(self)
end

--- Cómo rehacer esta vista al volver de un libro (Inicio:restaurarOrigen).
function Biblioteca:descriptor()
    return { tipo = "biblioteca", params = { coleccion = self.coleccion, titulo_coleccion = self.titulo_coleccion },
        estado = UI.estadoVista(self) }
end

function Biblioteca:abrir(file)
    local vistas = {}
    if self.padre and self.padre.descriptor then table.insert(vistas, self.padre:descriptor()) end
    table.insert(vistas, self:descriptor())
    UIManager:close(self)
    if self.inicio then self.inicio:abrir(file, vistas)
    else require("apps/reader/readerui"):showReader(file) end
end

function Biblioteca:opciones(libro)
    local dialogo
    local botones_coleccion
    if self.ui and self.ui.collections and self.ui.collections.genAddToCollectionButton then
        local ok, b = pcall(self.ui.collections.genAddToCollectionButton, self.ui.collections, libro.file,
            function() UIManager:close(dialogo) end,
            function() if self.coleccion then self:recargar() end end)
        if ok and b then botones_coleccion = { b } end
    end
    dialogo = ButtonDialog:new{
        title = libro.title,
        title_align = "center",
        buttons = {
            {{ text = "Abrir", callback = function() UIManager:close(dialogo); self:abrir(libro.file) end }},
            {{ text = "Información del libro", callback = function()
                UIManager:close(dialogo)
                pcall(self.ui.bookinfo.show, self.ui.bookinfo, libro.file)
            end }},
            botones_coleccion,
        },
    }
    UIManager:show(dialogo)
end

function Biblioteca:recargar()
    self:cargar()
    self.lista_actual = nil
    self.pagina = math.min(self.pagina, self:paginas())
    self:refrescar()
end

function Biblioteca:enGrupos()
    return self.modo == "autores" or self.modo == "series"
end

function Biblioteca:elegirOrden()
    if self:enGrupos() then
        Buscar.dialogoOrden{ opciones = { "nombre", "libros" }, actual = self.orden_grupos,
            inverso = self.inverso_grupos, al_elegir = function(id, inverso)
                self.orden_grupos, self.inverso_grupos = id, inverso
                G_reader_settings:saveSetting("inicio_bib_orden_grupos", id)
                G_reader_settings:saveSetting("inicio_bib_orden_grupos_inverso", inverso)
                self.pagina = 1
                self:refrescar()
            end }
        return
    end
    local opciones = { "titulo", "autor", "serie", "fichero", "recientes" }
    if self.coleccion then table.insert(opciones, 1, "coleccion") end
    Buscar.dialogoOrden{ opciones = opciones, actual = self.orden, inverso = self.inverso,
        al_elegir = function(id, inverso)
            self.orden, self.inverso = id, inverso
            G_reader_settings:saveSetting(self.clave_orden, id)
            G_reader_settings:saveSetting(self.clave_orden .. "_inverso", inverso)
            self.pagina = 1
            self:refrescar()
        end }
end

function Biblioteca:buscar()
    local grupos = self:enGrupos()
    local donde = self.filtro and self.filtro.valor or (self.titulo_coleccion or "la biblioteca")
    Buscar.dialogoBuscar{
        titulo = grupos and ((self.modo == "autores") and "Buscar autor" or "Buscar serie") or ("Buscar en " .. donde),
        texto = self.busqueda and self.busqueda.texto,
        campos = grupos and { "nombre" } or nil,
        al_buscar = function(b)
            UI.historialGuardar(self, "busqueda")
            self.busqueda = b
            self.pagina = 1
            self:refrescar()
        end,
        al_quitar = function() self:quitarBusqueda() end,
    }
end

function Biblioteca:onMenuVista()
    return Buscar.menu{
        titulo = self:enGrupos() and ((self.modo == "autores") and "Autores" or "Series") or (self.titulo_coleccion or "Biblioteca"),
        busqueda = self.busqueda,
        al_buscar = function() self:buscar() end,
        al_quitar = function() self:quitarBusqueda() end,
        texto_orden = self:enGrupos() and Buscar.textoOrden(self.orden_grupos, self.inverso_grupos)
            or Buscar.textoOrden(self.orden, self.inverso),
        al_ordenar = function() self:elegirOrden() end,
    }
end

function Biblioteca:cambiarModo(modo)
    UI.historialGuardar(self, "pestana")
    self.modo = (self.modo == modo) and "libros" or modo
    self.busqueda = nil
    self.filtro = nil
    self.pagina = 1
    self:refrescar()
end

function Biblioteca:carpetas()
    UIManager:close(self, "flashui")
    if self.inicio then UIManager:close(self.inicio, "flashui") end
    if self.ui and self.ui.file_chooser and self.ui.onHome then pcall(self.ui.onHome, self.ui) end
end

------------------------------------------------------------------------------------------------

function Biblioteca:filaLibro(l, W, h)
    local mini_w, mini_h = math.floor((h - 8) * 0.72), h - 8
    local texto_w = W - 2 * PAD - mini_w - PAD
    local estado
    if l.status == "reading" or (l.percent and l.status ~= "complete" and l.status ~= "abandoned") then
        estado = ProgressWidget:new{ width = math.floor(texto_w * 0.45), height = 10, percentage = l.percent or 0 }
    end
    local linea2 = l.autor_texto or ""
    if l.series then
        linea2 = linea2 .. (linea2 ~= "" and " · " or "") .. l.series .. (l.series_index and (" #" .. l.series_index) or "")
    end
    local abajo = HorizontalGroup:new{ align = "center" }
    if estado then
        table.insert(abajo, estado)
        table.insert(abajo, HorizontalSpan:new{ width = 8 })
        table.insert(abajo, TextWidget:new{ text = math.floor((l.percent or 0) * 100 + 0.5) .. " %",
            face = Font:getFace("cfont", 13) })
    else
        table.insert(abajo, TextWidget:new{ text = (l.status == "complete") and "✓ Terminado" or (NOMBRE_ESTADO[l.status] or ""),
            face = Font:getFace("cfont", 13) })
    end
    return UI.Pulsable:new{
        on_tap = function() self:abrir(l.file) end,
        on_hold = function() self:opciones(l) end,
        HorizontalGroup:new{
            align = "center",
            HorizontalSpan:new{ width = PAD },
            UI.miniatura(self.ui, l.file, mini_w, mini_h, { titulo = l.title, font_size = 9 }),
            HorizontalSpan:new{ width = PAD },
            VerticalGroup:new{
                align = "left",
                TextBoxWidget:new{ text = l.title, face = Font:getFace("cfont", 17), bold = true,
                    width = texto_w, height = 26, height_overflow_show_ellipsis = true },
                TextWidget:new{ text = linea2, face = Font:getFace("cfont", 14), max_width = texto_w },
                VerticalSpan:new{ width = 4 },
                abajo,
            },
        },
    }
end

function Biblioteca:filaGrupo(g, W, h)
    return UI.Pulsable:new{
        on_tap = function()
            UI.historialGuardar(self, "grupo")
            self.filtro = { tipo = (self.modo == "autores") and "autor" or "serie", valor = g.grupo }
            self.busqueda = nil
            self.modo = "libros"
            self.pagina = 1
            self:refrescar()
        end,
        LeftContainer:new{ dimen = Geom:new{ w = W, h = h },
            HorizontalGroup:new{
                HorizontalSpan:new{ width = PAD },
                TextWidget:new{ text = g.grupo, face = Font:getFace("cfont", 19), max_width = W - 2 * PAD - 90 },
                HorizontalSpan:new{ width = 10 },
                TextWidget:new{ text = "(" .. g.n .. ")", face = Font:getFace("cfont", 16) },
            } },
    }
end

function Biblioteca:construir()
    local W, H = self.dimen.w, self.dimen.h
    local linea = function() return LineWidget:new{ dimen = Geom:new{ w = W, h = 1 } } end
    local lista = self:elementos()
    self.lista_actual = lista

    local titulo = (self.titulo_coleccion or "Biblioteca") .. " (" .. #self.libros .. ")"
    if self.filtro then titulo = self.filtro.valor .. " (" .. #lista .. ")"
    elseif self.modo == "autores" then titulo = "Autores (" .. #lista .. ")"
    elseif self.modo == "series" then titulo = "Series (" .. #lista .. ")" end
    if self.busqueda then
        titulo = Buscar.descripcion(self.busqueda) .. ": " .. #lista
            .. (self.filtro and (" · " .. self.filtro.valor) or "")
    end
    local cabecera = HorizontalGroup:new{
        HorizontalSpan:new{ width = PAD },
        LeftContainer:new{ dimen = Geom:new{ w = W - 2 * PAD - 240, h = 44 },
            TextWidget:new{ text = titulo, face = Font:getFace("cfont", 21), bold = true, max_width = W - 2 * PAD - 250 } },
        ButtonTable:new{ width = 240, show_parent = self, buttons = {{
            { text = "Carpetas", font_size = 16, callback = function() self:carpetas() end },
            { text = (UI.hayHistorial(self) or self.busqueda) and "Volver" or "Cerrar", font_size = 16,
              callback = function() self:onClose() end },
        }} },
    }
    local herramientas = HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
        ButtonTable:new{ width = W - 2 * PAD, show_parent = self, buttons = {{
            { text = "Autores" .. (self.modo == "autores" and " ✓" or ""), font_size = 15,
              callback = function() self:cambiarModo("autores") end },
            { text = "Series" .. (self.modo == "series" and " ✓" or ""), font_size = 15,
              callback = function() self:cambiarModo("series") end },
            { text = (self.vista == "lista") and "Portadas" or "Lista", font_size = 15, callback = function()
                -- seguir mostrando los mismos libros: misma posición del primero visible
                local primero = (self.pagina - 1) * self:porPagina()
                self.vista = (self.vista == "lista") and "portadas" or "lista"
                G_reader_settings:saveSetting("inicio_bib_vista", self.vista)
                self.pagina = math.floor(primero / self:porPagina()) + 1
                self:refrescar()
            end },
        }} } }
    local pie = HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
        ButtonTable:new{ width = W - 2 * PAD, show_parent = self, buttons = {{
            { text = "« Anterior", enabled = self.pagina > 1, callback = function() self:onPaginaAnt() end },
            { text = "Página " .. self.pagina .. " de " .. self:paginas(), enabled = false, callback = function() end },
            { text = "Siguiente »", enabled = self.pagina < self:paginas(), callback = function() self:onPaginaSig() end },
        }} } }

    local disponible = H - cabecera:getSize().h - 1 - 6 - herramientas:getSize().h - 6 - 1 - pie:getSize().h
    local cuerpo = VerticalGroup:new{ align = "left" }
    local base = (self.pagina - 1) * self:porPagina()
    if #lista == 0 then
        table.insert(cuerpo, CenterContainer:new{ dimen = Geom:new{ w = W, h = disponible },
            TextBoxWidget:new{ text = self.busqueda and ("No se ha encontrado nada para " .. Buscar.descripcion(self.busqueda) .. ".")
                or ((self.modo == "libros") and "No hay libros." or "No hay datos (faltan metadatos)."),
                face = Font:getFace("cfont", 18), width = W - 4 * PAD, alignment = "center" } })
    elseif self.modo ~= "libros" then
        local h = math.floor(disponible / self:porPagina())
        for i = base + 1, math.min(#lista, base + self:porPagina()) do
            table.insert(cuerpo, self:filaGrupo(lista[i], W, h))
        end
    elseif self.vista == "lista" then
        local h = math.floor(disponible / FILAS_LISTA)
        for i = base + 1, math.min(#lista, base + FILAS_LISTA) do
            table.insert(cuerpo, self:filaLibro(lista[i], W, h))
        end
    else
        local celda_w = math.floor((W - (COLS + 1) * PAD) / COLS)
        local celda_h = math.floor(disponible / FILAS)
        local portada_h = celda_h - 44
        for r = 0, FILAS - 1 do
            local hg = HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = PAD } }
            for c = 1, COLS do
                local l = lista[base + r * COLS + c]
                if l then
                    table.insert(hg, VerticalGroup:new{ align = "center",
                        UI.miniatura(self.ui, l.file, celda_w, portada_h, { titulo = l.title,
                            on_tap = function() self:abrir(l.file) end,
                            on_hold = function() self:opciones(l) end }),
                        TextBoxWidget:new{ text = l.title, face = Font:getFace("cfont", 13), width = celda_w,
                            height = 38, height_overflow_show_ellipsis = true, alignment = "center" },
                    })
                else
                    table.insert(hg, HorizontalSpan:new{ width = celda_w })
                end
                table.insert(hg, HorizontalSpan:new{ width = PAD })
            end
            table.insert(cuerpo, hg)
            table.insert(cuerpo, VerticalSpan:new{ width = 4 })
            if base + (r + 1) * COLS >= #lista then break end
        end
    end
    local hueco = math.max(0, disponible - cuerpo:getSize().h)

    self[1] = FrameContainer:new{
        width = W, height = H, background = Blitbuffer.COLOR_WHITE,
        bordersize = 0, padding = 0, margin = 0,
        VerticalGroup:new{
            align = "left",
            cabecera, linea(),
            VerticalSpan:new{ width = 6 }, herramientas, VerticalSpan:new{ width = 6 },
            cuerpo,
            VerticalSpan:new{ width = hueco },
            linea(), pie,
        },
    }
end

return Biblioteca

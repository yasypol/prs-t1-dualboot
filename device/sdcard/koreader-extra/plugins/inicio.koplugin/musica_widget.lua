--[[--
Vista de Música y audiolibros con carátulas (plugin "inicio", PRS-T1). Usa el reproductor del plugin
"musica" (musica_player.lua).

  Pestaña Música: «Toda la música» + una casilla por subcarpeta (álbum) de Audio/Musica
  Pestaña Audiolibros: una casilla por subcarpeta de Audio/Audiolibros, con por dónde vas
  Cuadrícula 3×2, paginación (deslizar / teclas), barra del reproductor abajo si suena algo.
  Lista de pistas (2026-12-05): tocar un audiolibro abre sus capítulos («Continuar» arriba, el actual marcado);
  en Música, igual: tocar abre la lista de canciones («Reproducir todo» arriba; 2026-12-05, antes tocar
  reproducía) y mantener pulsado reproduce el álbum directamente. Títulos de la etiqueta ID3
  (TIT2) si la hay; si no, el nombre del archivo.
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
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local lfs = require("libs/libkoreader-lfs")
local sort = require("sort")
local Audio = require("inicio_audio")
local UI = require("inicio_ui")
local Screen = Device.screen

local PAD = 12
local COLS, FILAS = 3, 2

local VistaMusica = InputContainer:extend{
    ui = nil,
    inicio = nil,
    pestana = "musica",    -- "musica" | "libro"
    pagina = 1,
    covers_fullscreen = true,
    campos_historial = { "pestana" },   -- historial de vistas (inicio_ui.lua): Atrás = vista anterior
}

local function subcarpetas(dir)
    local out = {}
    local ok, iter, obj = pcall(lfs.dir, dir)
    if not ok then return out end
    for e in iter, obj do
        if e:sub(1, 1) ~= "." and lfs.attributes(dir .. "/" .. e, "mode") == "directory" then
            table.insert(out, e)
        end
    end
    table.sort(out, sort.natsort_cmp())
    return out
end

function VistaMusica:init()
    self.P = require("musica_player")
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.key_events = {}
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
        self.key_events.PaginaSig = { { Device.input.group.PgFwd } }
        self.key_events.PaginaAnt = { { Device.input.group.PgBack } }
    end
    self.ges_events = {
        DeslizarMus = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
    }
    self.dithered = true
    self.historial = {}
    self:cargarElementos()
    if self.P.mode == "libro" and self.P.state ~= "stopped" then self.pestana = "libro" end
    self:construir()
end

--- Lista de casillas de cada pestaña: { nombre, ruta, modo, primer_mp3, n, subtitulo }
function VistaMusica:cargarElementos()
    local P = self.P
    self.elementos = { musica = {}, libro = {} }
    if lfs.attributes(P.DIR_MUSICA, "mode") == "directory" then
        local todas = P.listMp3(P.DIR_MUSICA, true)
        if #todas > 0 then
            table.insert(self.elementos.musica, { nombre = "Toda la música", ruta = P.DIR_MUSICA, modo = "musica",
                primer_mp3 = todas[1], subtitulo = #todas .. (#todas == 1 and " pista" or " pistas") })
        end
        for _, d in ipairs(subcarpetas(P.DIR_MUSICA)) do
            local ruta = P.DIR_MUSICA .. "/" .. d
            local pistas = P.listMp3(ruta, true)
            if #pistas > 0 then
                table.insert(self.elementos.musica, { nombre = d, ruta = ruta, modo = "musica",
                    primer_mp3 = pistas[1], subtitulo = #pistas .. (#pistas == 1 and " pista" or " pistas") })
            end
        end
    end
    for _, d in ipairs(subcarpetas(P.DIR_LIBROS)) do
        local ruta = P.DIR_LIBROS .. "/" .. d
        local pistas = P.listMp3(ruta, true)
        if #pistas > 0 then
            table.insert(self.elementos.libro, { nombre = d, ruta = ruta, modo = "libro",
                primer_mp3 = pistas[1], pistas = pistas })
        end
    end
end

function VistaMusica:subtituloLibro(el)
    local r = self.P:bookProgress(el.ruta)
    if not r then return "Sin empezar · " .. #el.pistas .. " cap." end
    if r.terminado then return "Terminado" end
    local n = 0
    for i, f in ipairs(el.pistas) do if f == r.archivo then n = i break end end
    return string.format("Cap. %d/%d · %s", n, #el.pistas, self.P.fmtTime(r.pos))
end

function VistaMusica:onClose()
    if UI.historialVolver(self) then
        self.pagina = math.max(1, math.min(self.pagina, self:paginas()))
        self:refrescar()
        return true
    end
    UIManager:close(self, "flashpartial")
    if self.inicio then self.inicio:refrescar() end
    return true
end

function VistaMusica:onShowingReader()
    UIManager:close(self)
end

function VistaMusica:refrescar()
    self:construir()
    UIManager:setDirty(self, "ui")
end

function VistaMusica:porPagina() return COLS * FILAS end

function VistaMusica:paginas()
    return math.max(1, math.ceil(#self.elementos[self.pestana] / (COLS * FILAS)))
end

function VistaMusica:irA(pagina)
    pagina = math.max(1, math.min(self:paginas(), pagina))
    if pagina ~= self.pagina then
        self.pagina = pagina
        self:refrescar()
    end
    return true
end

function VistaMusica:onPaginaSig() return self:irA(self.pagina + 1) end
function VistaMusica:onPaginaAnt() return self:irA(self.pagina - 1) end

function VistaMusica:onDeslizarMus(_, ges)
    if ges.direction == "west" then return self:onPaginaSig() end
    if ges.direction == "east" then return self:onPaginaAnt() end
    if ges.direction == "south" then return self:onClose() end
end

function VistaMusica:reproducir(el)
    local ok, err = self.P:playFolder(el.ruta, el.modo)
    if not ok then
        UIManager:show(InfoMessage:new{ text = err or "No se pudo reproducir." })
    end
    self:refrescar()
end

local MAX_TITULOS_ID3 = 150   -- más pistas que esto: nombre de archivo (leer cada etiqueta en la SD tarda)

--- Lista de pistas de `el` (audiolibro o carpeta de música): tocar una = reproducir desde ella.
function VistaMusica:pistas(el)
    local P = self.P
    local pistas = el.pistas or P.listMp3(el.ruta, true)
    if #pistas == 0 then return end
    local r = (el.modo == "libro") and P:bookProgress(el.ruta) or nil
    local sonando = P.state ~= "stopped" and P.folder == el.ruta
    local actual
    if sonando then
        actual = P.files[P.idx]
    elseif r and not r.terminado then
        actual = r.archivo
    end
    local menu
    local items = {}
    if el.modo == "libro" then
        local n = 0
        for i, f in ipairs(pistas) do if f == actual then n = i break end end
        local texto
        if sonando then
            texto = (P.state == "playing") and "Pausa" or "Continuar"
        elseif r and r.terminado then
            texto = "Escuchar otra vez desde el principio"
        elseif n > 0 then
            texto = string.format("Continuar: capítulo %d · %s", n, P.fmtTime(r.pos or 0))
        else
            texto = "Empezar"
        end
        table.insert(items, { text = "▸ " .. texto, bold = true, callback = function()
            if sonando then
                P:togglePause()
            else
                if r and r.terminado then P:resetBook(el.ruta) end
                self:reproducir(el)
            end
            self:refrescar()
        end })
    else
        local texto = sonando and ((P.state == "playing") and "Pausa" or "Continuar")
            or ("Reproducir todo" .. (P:getShuffle() and " (aleatorio)" or ""))
        table.insert(items, { text = "▸ " .. texto, bold = true, callback = function()
            if sonando then P:togglePause() else self:reproducir(el) end
            self:refrescar()
        end })
    end
    local con_titulo = #pistas <= MAX_TITULOS_ID3
    for i, f in ipairs(pistas) do
        local nombre = (con_titulo and Audio.titulo(f)) or f:match("([^/]+)%.[^./]+$") or f
        local es_actual = f == actual
        table.insert(items, {
            text = nombre:match("^%d") and nombre or string.format("%d. %s", i, nombre),   -- sin repetir "01 - …"
            bold = es_actual,
            mandatory = es_actual and (sonando and "sonando" or "aquí te quedaste") or nil,
            callback = function()
                local ok, err = P:playFolder(el.ruta, el.modo, i)
                if not ok then UIManager:show(InfoMessage:new{ text = err or "No se pudo reproducir." }) end
                self:refrescar()
            end,
        })
    end
    -- abrir en la página del capítulo actual (Menu usa item_table.current)
    for i, it in ipairs(items) do
        if it.mandatory then items.current = i break end
    end
    local Menu = require("ui/widget/menu")
    menu = Menu:new{
        title = el.nombre,
        item_table = items,
        is_borderless = true,
        is_popout = false,
        covers_fullscreen = true,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        close_callback = function() UIManager:close(menu) end,
    }
    UIManager:show(menu)
end

function VistaMusica:construir()
    local W, H = self.dimen.w, self.dimen.h
    local linea = function() return LineWidget:new{ dimen = Geom:new{ w = W, h = 1 } } end

    local cabecera = HorizontalGroup:new{
        HorizontalSpan:new{ width = PAD },
        LeftContainer:new{ dimen = Geom:new{ w = W - 2 * PAD - 120, h = 44 },
            TextWidget:new{ text = "Música y audiolibros", face = Font:getFace("cfont", 22), bold = true } },
        ButtonTable:new{ width = 120, show_parent = self,
            buttons = {{ { text = UI.hayHistorial(self) and "Volver" or "Cerrar", callback = function() self:onClose() end } }} },
    }

    local function pestana(id, nombre)
        return {
            text = nombre .. " (" .. #self.elementos[id] .. ")" .. (id == self.pestana and " ✓" or ""),
            font_bold = id == self.pestana,
            callback = function()
                if id == self.pestana then return end
                UI.historialGuardar(self, "pestana")
                self.pestana = id
                self.pagina = 1
                self:refrescar()
            end,
        }
    end
    local pestanas = HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
        ButtonTable:new{ width = W - 2 * PAD, show_parent = self,
            buttons = {{ pestana("musica", "Música"), pestana("libro", "Audiolibros") }} } }

    local barra = UI.barraReproductor(self.P, W, PAD, self, function() self:refrescar() end)
    local pie = HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
        ButtonTable:new{ width = W - 2 * PAD, show_parent = self, buttons = {{
            { text = "« Anterior", enabled = self.pagina > 1, callback = function() self:onPaginaAnt() end },
            { text = "Página " .. self.pagina .. " de " .. self:paginas(), enabled = false, callback = function() end },
            { text = "Siguiente »", enabled = self.pagina < self:paginas(), callback = function() self:onPaginaSig() end },
        }} } }

    local alto_fijo = cabecera:getSize().h + 1 + 8 + pestanas:getSize().h + 8 + 1 + pie:getSize().h
        + (barra and (barra:getSize().h + 1 + 6) or 0)
    local disponible = H - alto_fijo
    local celda_w = math.floor((W - (COLS + 1) * PAD) / COLS)
    local celda_h = math.floor(disponible / FILAS)
    local texto_h = 58
    local caratula_h = math.min(celda_w, celda_h - texto_h - 10)

    local lista = self.elementos[self.pestana]
    local rejilla = VerticalGroup:new{ align = "left" }
    if #lista == 0 then
        local carpeta = (self.pestana == "musica") and "Audio/Musica" or "Audio/Audiolibros (una carpeta por libro)"
        table.insert(rejilla, CenterContainer:new{ dimen = Geom:new{ w = W, h = disponible },
            TextBoxWidget:new{ text = "No hay nada aquí todavía.\nCopia los MP3 en " .. carpeta .. ".",
                face = Font:getFace("cfont", 18), width = W - 4 * PAD, alignment = "center" } })
    else
        local base = (self.pagina - 1) * COLS * FILAS
        for r = 0, FILAS - 1 do
            local hg = HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = PAD } }
            for c = 1, COLS do
                local el = lista[base + r * COLS + c]
                if el then
                    local sonando = self.P.state ~= "stopped" and self.P.folder == el.ruta
                    local sub = (el.modo == "libro") and self:subtituloLibro(el) or el.subtitulo
                    if sonando then sub = ((self.P.state == "playing") and "Suena · " or "En pausa · ") .. sub end
                    table.insert(hg, VerticalGroup:new{
                        align = "center",
                        UI.miniaturaImagen(Audio.caratula(el.ruta, el.primer_mp3), celda_w, caratula_h, {
                            titulo = el.nombre, font_size = 16,
                            on_tap = function()
                                self:pistas(el)
                            end,
                            on_hold = function()
                                if el.modo == "libro" then self:pistas(el) else self:reproducir(el) end
                            end,
                        }),
                        VerticalSpan:new{ width = 2 },
                        TextBoxWidget:new{ text = el.nombre, face = Font:getFace("cfont", 14), bold = sonando,
                            width = celda_w, height = 38, height_overflow_show_ellipsis = true, alignment = "center" },
                        TextWidget:new{ text = sub, face = Font:getFace("cfont", 12), max_width = celda_w },
                    })
                else
                    table.insert(hg, HorizontalSpan:new{ width = celda_w })
                end
                table.insert(hg, HorizontalSpan:new{ width = PAD })
            end
            table.insert(rejilla, hg)
            table.insert(rejilla, VerticalSpan:new{ width = 8 })
            if base + (r + 1) * COLS >= #lista then break end
        end
    end
    local hueco = math.max(0, disponible - rejilla:getSize().h)

    local vg = VerticalGroup:new{
        align = "left",
        cabecera,
        linea(),
        VerticalSpan:new{ width = 8 },
        pestanas,
        VerticalSpan:new{ width = 8 },
        rejilla,
        VerticalSpan:new{ width = hueco },
    }
    if barra then
        table.insert(vg, linea())
        table.insert(vg, VerticalSpan:new{ width = 6 })
        table.insert(vg, barra)
    end
    table.insert(vg, linea())
    table.insert(vg, pie)
    self[1] = FrameContainer:new{
        width = W, height = H, background = Blitbuffer.COLOR_WHITE,
        bordersize = 0, padding = 0, margin = 0, vg,
    }
end

return VistaMusica

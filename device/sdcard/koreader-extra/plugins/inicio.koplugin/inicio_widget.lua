--[[--
Pantalla de inicio al estilo Sony Reader (plugin "inicio", PRS-T1).

  cabecera: hora · batería · Wi-Fi
  libro actual: portada grande, título, autor, progreso, «Continuar»
  audiolibro: el último escuchado, con carátula, capítulo, minuto y «Continuar escuchando» (2026-12-05; antes
    aquí iban los 4 últimos leídos, que siguen en Inicio:recientes por si se quieren recuperar)
  mini-reproductor (si suena algo en el plugin "musica")
  botonera: Biblioteca · Géneros (colecciones) · Estanterías · Música y audiolibros · Navegador
  tecla MENU del lector: menú de Ajustes (Wi-Fi, ajustes de KOReader, reiniciar, apagar)

Se muestra encima del FileManager; se cierra con Atrás, con «Biblioteca» o al abrir un libro
(evento ShowingReader, que KOReader emite antes de abrir cualquier libro).
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local ButtonTable = require("ui/widget/buttontable")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local ProgressWidget = require("ui/widget/progresswidget")
local RightContainer = require("ui/widget/container/rightcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local logger = require("logger")
local Libros = require("inicio_libros")
local UI = require("inicio_ui")
local Screen = Device.screen

local PAD = 12

local Inicio = InputContainer:extend{
    ui = nil,              -- FileManager
    covers_fullscreen = true,
    instancia = nil,       -- (de la clase) pantalla de inicio abierta, si la hay
}

local function player()
    local ok, P = pcall(require, "musica_player")
    if ok and type(P) == "table" and P.state then return P end
    return nil
end

function Inicio:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.key_events = {}
    if Device:hasKeys() then
        self.key_events.Close = { { Device.input.group.Back } }
        self.key_events.MenuInicio = { { "Menu" } }   -- tecla MENU: menú de Ajustes
    end
    self.dithered = true
    self:construir()
    Inicio.instancia = self
    -- portadas que falten del libro actual y los recientes
    UIManager:nextTick(function()
        Libros.extraerFaltantes(Libros.recientes(5), function()
            if Inicio.instancia == self then self:refrescar() end
        end)
    end)
end

function Inicio:onCloseWidget()
    if Inicio.instancia == self then Inicio.instancia = nil end
end

-- Atrás no hace nada: la pantalla de inicio es la base (por debajo solo está el explorador de KOReader,
-- al que se llega con Biblioteca -> Carpetas)
function Inicio:onClose()
    return true
end

-- KOReader avisa antes de abrir un libro (desde aquí, colecciones, historial…): cerrar la pantalla de inicio
function Inicio:onShowingReader()
    UIManager:close(self)
end

function Inicio:onResume()
    self:refrescar()
end

function Inicio:refrescar()
    self:construir()
    UIManager:setDirty(self, "ui")
end

--- Abrir un libro. `origen` = vistas desde las que se abre (para volver con Atrás); sin él, desde Inicio.
function Inicio:abrir(file, origen)
    Libros.origen = { file = file, vistas = origen or {} }
    UIManager:close(self)
    require("apps/reader/readerui"):showReader(file)
end

local MODULO_VISTA = { biblioteca = "biblioteca_widget", colecciones = "colecciones_widget",
    estanterias = "estanterias_widget" }

--- Rehace encima de Inicio las vistas desde las que se abrió el libro, con su estado (Atrás al salir de un libro).
function Inicio:restaurarOrigen(origen)
    local padre
    for i, v in ipairs(origen.vistas or {}) do
        local ok, Clase = pcall(require, MODULO_VISTA[v.tipo] or "?")
        if not ok then logger.err("Inicio: volver a", v.tipo, Clase) return end
        local params = { ui = self.ui, inicio = self, restaurar = v.estado }
        for k, x in pairs(v.params or {}) do params[k] = x end
        if padre then
            local p = padre
            params.padre = p
            params.al_cerrar = function() p:refrescar() end
        end
        local okw, w = pcall(Clase.new, Clase, params)
        if not okw then logger.err("Inicio: volver a", v.tipo, w) return end
        UIManager:show(w, (i == #origen.vistas) and "flashui" or nil)
        padre = w
    end
end

------------------------------------------------------------------------------------------------

function Inicio:cabecera(W)
    local izq = os.date("%H:%M")
    local partes = {}
    local ok, cap = pcall(function() return Device:getPowerDevice():getCapacity() end)
    if ok and cap then table.insert(partes, "Batería " .. cap .. " %") end
    local okn, wifi = pcall(function() return require("ui/network/manager"):isWifiOn() end)
    if okn and wifi then table.insert(partes, "Wi-Fi") end
    local P = player()
    if P and P.state == "playing" then table.insert(partes, "Música") end
    local face = Font:getFace("smallinfofont", 17)
    local h = 34
    return HorizontalGroup:new{
        HorizontalSpan:new{ width = PAD },
        LeftContainer:new{ dimen = Geom:new{ w = math.floor((W - 2 * PAD) / 3), h = h },
            TextWidget:new{ text = izq, face = face, bold = true } },
        RightContainer:new{ dimen = Geom:new{ w = W - 2 * PAD - math.floor((W - 2 * PAD) / 3), h = h },
            TextWidget:new{ text = table.concat(partes, "   "), face = face } },
    }
end

function Inicio:libroActual(W)
    local file = Libros.actual()
    local cw, ch = 200, 290
    local colw = W - cw - 3 * PAD
    if not file then
        return VerticalGroup:new{
            align = "center",
            VerticalSpan:new{ width = 60 },
            TextBoxWidget:new{ text = "Aún no has abierto ningún libro.", face = Font:getFace("cfont", 20),
                width = W - 2 * PAD, alignment = "center" },
            VerticalSpan:new{ width = 20 },
            Button:new{ text = "Ir a la biblioteca", width = math.floor(W / 2),
                callback = function() self:biblioteca() end },
            VerticalSpan:new{ width = 60 },
        }
    end
    local info = Libros.info(self.ui, file)
    local pct = info.percent and math.floor(info.percent * 100 + 0.5)
    local columna = VerticalGroup:new{
        align = "left",
        TextBoxWidget:new{ text = info.title, face = Font:getFace("cfont", 22), bold = true,
            width = colw, height = 96, height_overflow_show_ellipsis = true },
        VerticalSpan:new{ width = 6 },
        TextBoxWidget:new{ text = info.authors or "", face = Font:getFace("cfont", 17),
            width = colw, height = 48, height_overflow_show_ellipsis = true },
        VerticalSpan:new{ width = 14 },
        ProgressWidget:new{ width = colw, height = 14, percentage = info.percent or 0 },
        VerticalSpan:new{ width = 6 },
        TextWidget:new{
            text = (pct and (pct .. " % leído") or "Sin empezar") .. (info.pages and ("  ·  " .. info.pages .. " págs.") or ""),
            face = Font:getFace("cfont", 15), max_width = colw },
        VerticalSpan:new{ width = 18 },
        Button:new{ text = (pct and pct > 0) and "Continuar" or "Empezar", width = colw,
            callback = function() self:abrir(file) end },
    }
    local portada = UI.miniatura(self.ui, file, cw, ch, {
        titulo = info.title, font_size = 18, permitir_abrir = true,
        on_tap = function() self:abrir(file) end,
    })
    return HorizontalGroup:new{
        align = "top",
        HorizontalSpan:new{ width = PAD },
        portada,
        HorizontalSpan:new{ width = PAD },
        columna,
    }
end

function Inicio:recientes(W)
    local actual = Libros.actual()
    local lista = {}
    for _, f in ipairs(Libros.recientes(5)) do
        if f ~= actual and #lista < 4 then table.insert(lista, f) end
    end
    local vg = VerticalGroup:new{ align = "left" }
    table.insert(vg, LeftContainer:new{ dimen = Geom:new{ w = W, h = 30 },
        HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
            TextWidget:new{ text = "Últimos leídos", face = Font:getFace("cfont", 18), bold = true } } })
    if #lista == 0 then
        table.insert(vg, LeftContainer:new{ dimen = Geom:new{ w = W, h = 40 },
            HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
                TextWidget:new{ text = "Todavía no hay más libros en el historial.", face = Font:getFace("cfont", 15) } } })
        return vg
    end
    local cw = math.floor((W - 5 * PAD) / 4)
    local ch = math.floor(cw * 1.4)
    local hg = HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = PAD } }
    for _, f in ipairs(lista) do
        local file = f
        table.insert(hg, UI.miniatura(self.ui, file, cw, ch, { on_tap = function() self:abrir(file) end }))
        table.insert(hg, HorizontalSpan:new{ width = PAD })
    end
    table.insert(vg, hg)
    return vg
end

--- Último audiolibro escuchado (plugin "musica"): carátula, capítulo, minuto, barra y botón.
function Inicio:audiolibro(W)
    local P = player()
    local vg = VerticalGroup:new{ align = "left" }
    local function fila(texto, bold)
        return LeftContainer:new{ dimen = Geom:new{ w = W, h = 30 },
            HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
                TextWidget:new{ text = texto, face = Font:getFace("cfont", bold and 18 or 15), bold = bold,
                    max_width = W - 2 * PAD } } }
    end
    table.insert(vg, fila("Audiolibro", true))
    local carpeta, r
    if P and P.lastBook then carpeta, r = P:lastBook() end
    if not carpeta then
        table.insert(vg, fila("Aún no has escuchado ningún audiolibro."))
        table.insert(vg, HorizontalGroup:new{ HorizontalSpan:new{ width = PAD },
            Button:new{ text = "Ir a Música y audiolibros", width = math.floor(W / 2),
                callback = function() self:musica() end } })
        return vg
    end
    local nombre = carpeta:match("([^/]+)$") or carpeta
    local pistas = P.listMp3(carpeta, true)
    local n = 0
    for i, f in ipairs(pistas) do if r and f == r.archivo then n = i break end end
    local este = P.folder == carpeta and P.mode == "libro" and P.state ~= "stopped"
    local pos = este and P:position() or (r and r.pos) or 0
    if este then
        for i, f in ipairs(pistas) do if f == P.files[P.idx] then n = i break end end
    end
    local detalle, fraccion
    if r and r.terminado and not este then
        detalle, fraccion = "Terminado", 1
    elseif n > 0 then
        detalle = string.format("Capítulo %d de %d · %s", n, #pistas, P.fmtTime(pos))
        fraccion = (n - 1) / math.max(1, #pistas)
    else
        detalle, fraccion = "Sin empezar · " .. #pistas .. " capítulos", 0
    end
    if este then detalle = (P.state == "playing" and "Suena · " or "En pausa · ") .. detalle end
    local texto_boton, accion
    if este then
        texto_boton = P.state == "playing" and "Pausa" or "Continuar"
        accion = function() P:togglePause() end
    else
        texto_boton = (r and r.terminado) and "Escuchar otra vez" or "Continuar escuchando"
        accion = function()
            if r and r.terminado then P:resetBook(carpeta) end
            local ok, err = P:playFolder(carpeta, "libro")
            if not ok then UIManager:show(InfoMessage:new{ text = err or "No se pudo reproducir." }) end
        end
    end
    local pulsar = function() accion(); self:refrescar() end
    local lado = 140
    local colw = W - lado - 3 * PAD
    local Audio = require("inicio_audio")
    -- tocar la carátula = lista de capítulos (la de la vista de Música; 2026-12-05). El botón sigue siendo Continuar.
    local ver_pistas = function()
        local okv, Vista = pcall(require, "musica_widget")
        if not okv then
            logger.err("Inicio: vista de música:", Vista)
            return pulsar()
        end
        local inicio = self
        Vista.pistas({
            P = P,
            reproducir = function(_, el)
                local ok, err = P:playFolder(el.ruta, el.modo)
                if not ok then UIManager:show(InfoMessage:new{ text = err or "No se pudo reproducir." }) end
            end,
            refrescar = function() inicio:refrescar() end,
        }, { nombre = nombre, ruta = carpeta, modo = "libro", pistas = pistas })
    end
    local caratula = UI.miniaturaImagen(Audio.caratula(carpeta, pistas[1]), lado, lado, {
        titulo = nombre, font_size = 16, on_tap = ver_pistas })
    local columna = VerticalGroup:new{
        align = "left",
        TextBoxWidget:new{ text = nombre, face = Font:getFace("cfont", 19), bold = true,
            width = colw, height = 52, height_overflow_show_ellipsis = true },
        VerticalSpan:new{ width = 4 },
        TextWidget:new{ text = detalle, face = Font:getFace("cfont", 15), max_width = colw },
        VerticalSpan:new{ width = 8 },
        ProgressWidget:new{ width = colw, height = 12, percentage = fraccion },
        VerticalSpan:new{ width = 12 },
        Button:new{ text = texto_boton, width = colw, callback = pulsar },
    }
    table.insert(vg, HorizontalGroup:new{
        align = "top",
        HorizontalSpan:new{ width = PAD },
        caratula,
        HorizontalSpan:new{ width = PAD },
        columna,
    })
    return vg
end

function Inicio:reproductor(W)
    return UI.barraReproductor(player(), W, PAD, self, function() self:refrescar() end)
end

function Inicio:botonera(W)
    return HorizontalGroup:new{
        HorizontalSpan:new{ width = PAD },
        ButtonTable:new{
            width = W - 2 * PAD,
            show_parent = self,
            buttons = {
                {
                    { text = "Biblioteca", font_size = 18, callback = function() self:biblioteca() end },
                    { text = "Géneros", font_size = 18, callback = function() self:colecciones() end },
                    { text = "Estanterías", font_size = 18, callback = function() self:estanterias() end },
                },
                {
                    { text = "Música y audiolibros", font_size = 18, callback = function() self:musica() end },
                    { text = "Navegador", font_size = 18, callback = function() self:navegador() end },
                },
            },
        },
    }
end

function Inicio:construir()
    local W, H = self.dimen.w, self.dimen.h
    local linea = function() return LineWidget:new{ dimen = Geom:new{ w = W, h = 1 } } end
    local arriba = VerticalGroup:new{
        align = "left",
        self:cabecera(W),
        linea(),
        VerticalSpan:new{ width = PAD },
        self:libroActual(W),
        VerticalSpan:new{ width = PAD },
        linea(),
        VerticalSpan:new{ width = 6 },
        self:audiolibro(W),
    }
    local abajo = VerticalGroup:new{ align = "left" }
    local rep = self:reproductor(W)
    if rep then
        table.insert(abajo, linea())
        table.insert(abajo, VerticalSpan:new{ width = 4 })
        table.insert(abajo, rep)
        table.insert(abajo, VerticalSpan:new{ width = 6 })
    end
    table.insert(abajo, linea())
    table.insert(abajo, VerticalSpan:new{ width = 8 })
    table.insert(abajo, self:botonera(W))
    table.insert(abajo, VerticalSpan:new{ width = PAD })
    local hueco = math.max(0, H - arriba:getSize().h - abajo:getSize().h)
    self[1] = FrameContainer:new{
        width = W,
        height = H,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = 0,
        padding = 0,
        margin = 0,
        VerticalGroup:new{ align = "left", arriba, VerticalSpan:new{ width = hueco }, abajo },
    }
end

------------------------------------------------------------------------------------------------
-- Botones

function Inicio:biblioteca()
    local ok, Bib = pcall(require, "biblioteca_widget")
    if not ok then
        logger.err("Inicio: biblioteca:", Bib)
        UIManager:show(InfoMessage:new{ text = "No se pudo abrir la biblioteca." })
        return
    end
    local okw, w = pcall(Bib.new, Bib, { ui = self.ui, inicio = self })
    if not okw then
        logger.err("Inicio: biblioteca:", w)
        UIManager:show(InfoMessage:new{ text = "Error al abrir la biblioteca." })
        return
    end
    UIManager:show(w, "flashui")
end

function Inicio:colecciones()
    local ok, Col = pcall(require, "colecciones_widget")
    if not ok then
        logger.err("Inicio: colecciones:", Col)
        UIManager:show(InfoMessage:new{ text = "No se pudieron abrir los géneros." })
        return
    end
    local okw, w = pcall(Col.new, Col, { ui = self.ui, inicio = self })
    if not okw then
        logger.err("Inicio: colecciones:", w)
        UIManager:show(InfoMessage:new{ text = "Error al abrir los géneros." })
        return
    end
    UIManager:show(w, "flashui")
end

function Inicio:estanterias()
    local ok, Est = pcall(require, "estanterias_widget")
    if not ok then
        logger.err("Inicio: estanterías:", Est)
        UIManager:show(InfoMessage:new{ text = "No se pudieron abrir las estanterías." })
        return
    end
    -- sin tipo de refresco, UIManager pinta pero no refresca la tinta (2026-11-30: parecía colgado)
    UIManager:show(Est:new{ ui = self.ui, inicio = self }, "flashui")
end

function Inicio:navegador()
    if self.ui and self.ui.navegador and self.ui.navegador.abrirEntrada then
        self.ui.navegador:abrirEntrada()
    else
        UIManager:show(InfoMessage:new{ text = "El plugin «Navegador web» no está activo." })
    end
end

local function confirmar(texto, boton, accion)
    local ConfirmBox = require("ui/widget/confirmbox")
    UIManager:show(ConfirmBox:new{ text = texto, ok_text = boton, ok_callback = accion })
end

function Inicio:onMenuInicio()
    self:ajustes()
    return true
end

function Inicio:ajustes()
    local NetworkMgr = require("ui/network/manager")
    local okw, wifi = pcall(NetworkMgr.isWifiOn, NetworkMgr)
    wifi = okw and wifi
    local dialogo
    local function cerrarY(fn) return function() UIManager:close(dialogo); fn() end end
    dialogo = ButtonDialog:new{
        title = "Ajustes",
        title_align = "center",
        buttons = {
            {{ text = wifi and "Desactivar Wi-Fi" or "Activar Wi-Fi", callback = cerrarY(function()
                NetworkMgr:toggleWifiOn(function() self:refrescar() end)
            end) }},
            {{ text = "Todos los ajustes de KOReader", callback = cerrarY(function()
                if self.ui and self.ui.menu then self.ui.menu:onShowMenu() end
            end) }},
            {{ text = "Reiniciar KOReader", callback = cerrarY(function() UIManager:restartKOReader() end) }},
            {{ text = "Reiniciar el lector", callback = cerrarY(function()
                confirmar("¿Reiniciar el lector?", "Reiniciar", function() UIManager:reboot_action() end)
            end) }},
            {{ text = "Apagar", callback = cerrarY(function()
                confirmar("¿Apagar el lector?", "Apagar", function() UIManager:poweroff_action() end)
            end) }},
        },
    }
    UIManager:show(dialogo)
end

function Inicio:musica()
    if not player() then
        UIManager:show(InfoMessage:new{ text = "El plugin «Música y audiolibros» no está activo." })
        return
    end
    local ok, Vista = pcall(require, "musica_widget")
    if not ok then
        logger.err("Inicio: vista de música:", Vista)
        UIManager:show(InfoMessage:new{ text = "No se pudo abrir la vista de música." })
        return
    end
    UIManager:show(Vista:new{ ui = self.ui, inicio = self }, "flashui")
end

return Inicio

--[[--
Piezas de interfaz comunes del plugin "inicio": zona pulsable, miniaturas y barra del reproductor.
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ImageWidget = require("ui/widget/imagewidget")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local RenderImage = require("ui/renderimage")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local logger = require("logger")
local Libros = require("inicio_libros")

local UI = {}

--- Contenedor que llama a on_tap / on_hold al tocar dentro.
local Pulsable = InputContainer:extend{
    on_tap = nil,
    on_hold = nil,
}

function Pulsable:init()
    self.ges_events = {
        TapPulsable = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
        HoldPulsable = { GestureRange:new{ ges = "hold", range = function() return self.dimen end } },
    }
end

function Pulsable:onTapPulsable()
    if self.on_tap then self.on_tap() return true end
end

function Pulsable:onHoldPulsable()
    if self.on_hold then self.on_hold() return true end
end

UI.Pulsable = Pulsable

--- Imagen (blitbuffer) escalada para caber en w×h, o nil.
local function ajustar(bb, w, h)
    if not bb then return nil end
    local bw, bh = bb:getWidth(), bb:getHeight()
    if bw < 1 or bh < 1 then return nil end
    local s = math.min(w / bw, h / bh)
    local nw, nh = math.max(1, math.floor(bw * s)), math.max(1, math.floor(bh * s))
    local ok, scaled = pcall(RenderImage.scaleBlitBuffer, RenderImage, bb, nw, nh, true)
    if not ok then return nil end
    return scaled, nw, nh
end

--- Recuadro w×h con una imagen (bb ya ajustado) o, si no hay, con un texto centrado.
local function recuadro(bb, bw, bh, texto, w, h, opts)
    local borde = bb and 1 or 2
    local contenido
    if bb then
        contenido = ImageWidget:new{ image = bb, width = bw, height = bh }
    else
        contenido = TextBoxWidget:new{
            text = texto or "",
            face = Font:getFace("cfont", opts.font_size or 14),
            width = w - 12,
            height = h - 12,
            height_overflow_show_ellipsis = true,
            alignment = "center",
        }
    end
    return Pulsable:new{
        on_tap = opts.on_tap,
        on_hold = opts.on_hold,
        FrameContainer:new{
            bordersize = borde, padding = 0, margin = 0, background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{ dimen = Geom:new{ w = w - 2 * borde, h = h - 2 * borde }, contenido },
        },
    }
end

--- Miniatura desde un fichero de imagen (carátula de música); si falla, recuadro con texto.
function UI.miniaturaImagen(path, w, h, opts)
    opts = opts or {}
    local bb, bw, bh
    if path then
        local ok, img = pcall(RenderImage.renderImageFile, RenderImage, path, false)
        if ok and img then
            bb, bw, bh = ajustar(img, w - 2, h - 2)
        else
            logger.warn("Inicio: no se pudo cargar la imagen", path)
        end
    end
    return recuadro(bb, bw, bh, opts.titulo, w, h, opts)
end

--- Barra del reproductor del plugin "musica" (texto de estado + 6 botones), o nil si no suena nada.
-- on_change: se llama tras cada botón (para redibujar la pantalla que la contiene).
function UI.barraReproductor(P, W, pad, show_parent, on_change)
    if not P or P.state == "stopped" then return nil end
    local function accion(fn)
        return function() fn(); if on_change then on_change() end end
    end
    local function boton(texto, fn)
        return { text = texto, font_size = 16, callback = accion(fn) }
    end
    return VerticalGroup:new{
        align = "left",
        Pulsable:new{
            on_tap = on_change,   -- tocar el texto = actualizar el tiempo
            LeftContainer:new{ dimen = Geom:new{ w = W, h = 30 },
                HorizontalGroup:new{ HorizontalSpan:new{ width = pad },
                    TextWidget:new{ text = P:statusText(), face = Font:getFace("cfont", 15),
                        max_width = W - 2 * pad } } },
        },
        (function()   -- barra de progreso con salto al tocar (plugin "musica", 2026-12-05)
            local ok, Barra = pcall(require, "musica_barra")
            if not ok then return VerticalSpan:new{ width = 0 } end
            return HorizontalGroup:new{ HorizontalSpan:new{ width = pad },
                Barra:new{ P = P, width = W - 2 * pad, on_change = on_change } }
        end)(),
        VerticalSpan:new{ width = 4 },
        HorizontalGroup:new{ HorizontalSpan:new{ width = pad },
            ButtonTable:new{
                width = W - 2 * pad, zero_sep = true, show_parent = show_parent,
                buttons = {{
                    boton("Ant.", function() P:prev() end),
                    boton((P.state == "playing") and "Pausa" or "Seguir", function() P:togglePause() end),
                    boton("Parar", function() P:stop() end),
                    boton("Sig.", function() P:next() end),
                    boton("Vol −", function() P:changeVolume(-P.VOL_PASO) end),
                    boton("Vol +", function() P:changeVolume(P.VOL_PASO) end),
                }},
            } },
    }
end

--- Miniatura de un libro de tamaño fijo w×h: portada si la hay; si no, recuadro con el título.
function UI.miniatura(ui, file, w, h, opts)
    opts = opts or {}
    local bb, bw, bh = Libros.portada(ui, file, w - 2, h - 2, opts.permitir_abrir)
    local titulo = opts.titulo or (file:match("([^/]+)%.[^./]+$") or file)
    return recuadro(bb, bw, bh, titulo, w, h, opts)
end

------------------------------------------------------------------------------------------------
-- Historial de vistas (2026-12-04): Atrás vuelve exactamente a la vista anterior, en la misma página.
-- El widget define `campos_historial` (lo que dice "dónde está": modo, filtro, búsqueda, pestaña…) y `porPagina()`.
-- Se guarda el primer elemento visible (no el nº de página), para caer en el mismo sitio aunque cambie cuántos caben.
-- `por` = motivo: "grupo" (entrar en un autor/serie), "busqueda", "pestana". Dos búsquedas o dos cambios de pestaña
-- seguidos no apilan otra entrada: Atrás vuelve a donde se estaba antes de empezar a buscar o a cambiar de pestaña.

function UI.historialGuardar(w, por)
    w.historial = w.historial or {}
    local top = w.historial[#w.historial]
    if top and top.por == por and (por == "pestana" or por == "busqueda") then return end
    local s = { por = por, primero = ((w.pagina or 1) - 1) * w:porPagina() + 1 }
    for _, c in ipairs(w.campos_historial) do s[c] = w[c] end
    table.insert(w.historial, s)
end

--- Restaura la vista anterior (campos y página). Devuelve false si no hay historial.
function UI.historialVolver(w)
    local s = w.historial and table.remove(w.historial)
    if not s then return false end
    for _, c in ipairs(w.campos_historial) do w[c] = s[c] end
    w.pagina = math.floor((s.primero - 1) / w:porPagina()) + 1
    return true
end

function UI.hayHistorial(w)
    return w.historial ~= nil and #w.historial > 0
end

--- Motivo de la última entrada del historial (o nil).
function UI.historialUltimo(w)
    return w.historial and w.historial[#w.historial] and w.historial[#w.historial].por
end

--- Estado completo de una vista (campos, primer elemento visible e historial), para rehacerla al volver de un libro.
function UI.estadoVista(w)
    local s = { primero = ((w.pagina or 1) - 1) * w:porPagina() + 1, historial = {} }
    for _, c in ipairs(w.campos_historial) do s[c] = w[c] end
    for i, h in ipairs(w.historial or {}) do s.historial[i] = h end
    return s
end

--- Aplica un estado guardado con UI.estadoVista (antes de construir; quien llama ajusta la página al total).
function UI.restaurarVista(w, s)
    for _, c in ipairs(w.campos_historial) do w[c] = s[c] end
    w.historial = {}
    for i, h in ipairs(s.historial or {}) do w.historial[i] = h end
    w.pagina = math.floor(((s.primero or 1) - 1) / w:porPagina()) + 1
end

return UI

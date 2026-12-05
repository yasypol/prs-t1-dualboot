--[[--
Navegador web a pantalla completa (plugin "navegador", PRS-T1), versión 2 (2026-12-01).

  ┌───────────────────────────────────────────┐
  │ ‹  ›  [ es.wikipedia.org/wiki/…     ]  ⟳ ☰ ✕ │  barra: atrás, adelante, dirección, recargar, menú, cerrar
  ├───────────────────────────────────────────┤
  │  página web con scroll (MuPDF, nav_lienzo)  │  tocar enlace = abrirlo; mantener = opciones
  │  con imágenes                              ▌│  arrastrar/deslizar = scroll; tocar o teclas = 1 pantalla
  ├───────────────────────────────────────────┤
  │ ▲              37 % · imágenes 4/9       ▼ │
  └───────────────────────────────────────────┘

Carga: en un subproceso (Trapper) con "Cargando… (toca para cancelar)": descarga, limpia y guarda el cuerpo
en /mnt/onboard/.navegador/pN/pagina.html. Se muestra el texto enseguida; las imágenes se descargan después
en otro subproceso (nav_imagenes.lua) y la página se vuelve a montar cuando están.
Sustituye a la versión 1, que abría cada página como un libro en el lector de KOReader.
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local LineWidget = require("ui/widget/linewidget")
local NetworkMgr = require("ui/network/manager")
local TextWidget = require("ui/widget/textwidget")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local time = require("ui/time")
local util = require("util")
local Buscar = require("nav_buscar")
local Datos = require("nav_datos")
local Imagenes = require("nav_imagenes")
local Lienzo = require("nav_lienzo")
local Limpiar = require("nav_limpiar")
local Red = require("nav_red")
local Vista = require("nav_vista")
local Screen = Device.screen

local BARRA_H = 58      -- barra superior
local PIE_H = 44        -- barra inferior
local MARGEN = 12       -- márgenes laterales del contenido
local MARGEN_V = 6
local BOTON_W = 50
local ICONO = 30
local MAX_PILA = 50
local MAX_HTML = 4 * 1024 * 1024

local EXT_LIBRO = { epub = true, pdf = true, mobi = true, fb2 = true, azw3 = true, djvu = true, cbz = true }
local TIPO_LIBRO = {
    ["application/epub+zip"] = "epub", ["application/pdf"] = "pdf", ["application/x-mobipocket-ebook"] = "mobi",
    ["application/x-fictionbook+xml"] = "fb2", ["image/vnd.djvu"] = "djvu", ["application/vnd.comicbook+zip"] = "cbz",
}

-- Estado de la sesión: sobrevive a cerrar y abrir el navegador (no a reiniciar KOReader)
-- entrada = { url, titulo, consulta, dir, pos } o { inicio = true, pos }
-- pos = { k, y (posición en el lienzo), f (fracción), letra } (si cambió la letra, se usa f)
local Estado = { atras = {}, adelante = {}, actual = nil, hijo = nil }

local App = InputContainer:extend{
    plugin = nil,              -- el plugin (para abrir libros descargados)
    covers_fullscreen = true,
    instancia = nil,           -- (de la clase) el navegador abierto, si lo hay
}

local function aviso(texto, timeout)
    UIManager:show(InfoMessage:new{ text = texto, timeout = timeout })
end

local function leerArchivo(ruta)
    local f = io.open(ruta, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

local function pareceUrl(texto)
    if texto:match("^%a+://") then return texto end
    if not texto:find("%s") and texto:find("%.%a%a") then return "https://" .. texto end
    return nil
end

local function apilar(pila, e)
    table.insert(pila, e)
    while #pila > MAX_PILA do table.remove(pila, 1) end
end

------------------------------------------------------------------------------------------------
-- Descarga de una página (se ejecuta en el SUBPROCESO: no toca la interfaz ni los ajustes)

local function cargarEnHijo(url, consulta, dir, con_img, home)
    util.makePath(dir)
    for f in lfs.dir(dir) do
        if f ~= "." and f ~= ".." then os.remove(dir .. "/" .. f) end
    end
    local res, err = Red.descargar(url)
    if not res then return { error = err } end
    local tipo = res.tipo:match("^[^;]+") or ""
    local ext = TIPO_LIBRO[tipo] or res.url:lower():gsub("[?#].*$", ""):match("%.(%w+)$")
    if EXT_LIBRO[ext] and not tipo:find("html") then
        local carpeta = home .. "/Descargas"
        util.makePath(carpeta)
        local nombre = util.urlDecode(res.url:gsub("[?#].*$", ""):match("([^/]+)$") or "descarga")
        nombre = nombre:gsub("[^%w%._%- ]", "_")
        if not nombre:lower():match("%." .. ext .. "$") then nombre = nombre .. "." .. ext end
        local f = io.open(carpeta .. "/" .. nombre, "wb")
        if not f then return { error = "No se pudo guardar el archivo." } end
        f:write(res.body)
        f:close()
        return { libro = carpeta .. "/" .. nombre, nombre = nombre }
    end
    local cuerpo, titulo, imagenes
    local ok, e = pcall(function()
        if consulta then
            cuerpo, titulo, imagenes = Buscar.pagina(consulta, Buscar.resultados(res.body)), "Buscar: " .. consulta, {}
        elseif tipo:match("^image/") then
            local archivo, w, h = Imagenes.guardar(dir, 1, res.body)
            if archivo then
                local f = io.open(dir .. "/imagenes.txt", "wb")
                f:write("1\t" .. archivo .. "\t" .. w .. "\t" .. h .. "\n")
                f:close()
                io.open(dir .. "/imagenes.fin", "wb"):close()
                cuerpo = '<img src="i1" alt=""/>'
            end
            titulo, imagenes = res.url:match("([^/?#]+)[^/]*$") or res.url, {}
        elseif #res.body > MAX_HTML then
            cuerpo = nil
        elseif tipo:find("text/plain") then
            cuerpo, titulo, imagenes = Limpiar.textoPlano(res.body), res.url, {}
        elseif tipo == "" or tipo:find("html") or tipo:find("xml") then
            cuerpo, titulo, imagenes = Limpiar.pagina(res.body, res.url, res.tipo, con_img)
        end
    end)
    if not ok then
        return { error = "No se pudo procesar la página.\n" .. tostring(e):sub(1, 200) }
    end
    if not cuerpo then
        if #res.body > MAX_HTML then return { error = "La página es demasiado grande para el lector." } end
        return { error = "Este navegador no puede mostrar ese tipo de contenido (" .. tipo .. ")." }
    end
    local f = io.open(dir .. "/pagina.html", "wb")
    if not f then return { error = "No se pudo guardar la página en la tarjeta." } end
    f:write(cuerpo)
    f:close()
    return { url = res.url, titulo = titulo, imagenes = imagenes }
end

------------------------------------------------------------------------------------------------
-- Widget

function App:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.cw = W - 2 * MARGEN
    self.ch = H - BARRA_H - PIE_H - 2 - 2 * MARGEN_V
    self.lienzo = Lienzo:new{ w = self.cw, h = self.ch }
    self.lienzo.dimen.x, self.lienzo.dimen.y = MARGEN, BARRA_H + 1 + MARGEN_V
    self.giros = 0
    if Device:hasKeys() then
        self.key_events = {
            PaginaSig = { { Device.input.group.PgFwd } },
            PaginaAnt = { { Device.input.group.PgBack } },
            Atras = { { "Back" } },
            MenuNavegador = { { "Menu" } },
            -- HOME: lo atiende el plugin "inicio" (cierra el navegador y va a la pantalla de inicio)
        }
    end
    if Device:isTouchDevice() then
        local zona = function() return self.lienzo.dimen end
        self.ges_events = {
            TocarPagina = { GestureRange:new{ ges = "tap", range = zona } },
            DeslizarPagina = { GestureRange:new{ ges = "swipe", range = zona } },
            MantenerPagina = { GestureRange:new{ ges = "hold", range = zona } },
            Arrastrar = { GestureRange:new{ ges = "pan", range = zona } },
            -- el dedo puede soltarse fuera del contenido (sobre las barras)
            SoltarArrastre = { GestureRange:new{ ges = "pan_release", range = function() return self.dimen end } },
        }
    end
    App.instancia = self
    local e = Estado.actual
    if not (e and (e.inicio or Datos.pagina(e.dir, e.url))) then e = { inicio = true } end
    self:mostrar(e, e.pos, true)
end

--- Posición actual (para volver a ella)
function App:posicion()
    return { k = self.lienzo.k, y = self.lienzo.y, f = self.lienzo:fraccion(), letra = Datos.letra() }
end

function App:onCloseWidget()
    if App.instancia == self then App.instancia = nil end
    -- la posición ya está guardada (se apunta en cada repintado): el lienzo puede estar liberado aquí
    self:pararImagenes()
    self.lienzo:liberar()
end

function App:cerrar()
    UIManager:close(self, "flashui")
end

-- Textos de las barras
function App:textoDireccion()
    local e = Estado.actual
    if not e or e.inicio then return "Buscar o escribir una dirección" end
    if e.consulta then return "Buscar: " .. e.consulta end
    return (e.url:gsub("^https?://", ""):gsub("^www%.", ""))
end

function App:textoPie()
    local l = self.lienzo
    local pct = math.floor(l:fraccion() * 100 + 0.5)
    if l.n > 0 and l.k >= l.n - 1 and l:alFinal() then pct = 100 end
    local t = pct .. " %"
    if self.estado_img then t = t .. "  ·  " .. self.estado_img end
    return t
end

function App:construir()
    local W, H = self.dimen.w, self.dimen.h
    local e = Estado.actual or {}
    local function boton(icono, activo, cb)
        return CenterContainer:new{
            dimen = Geom:new{ w = BOTON_W, h = BARRA_H },
            Button:new{ icon = icono, icon_width = ICONO, icon_height = ICONO, bordersize = 0,
                enabled = activo, callback = cb, show_parent = self },
        }
    end
    local campo_w = W - 5 * BOTON_W - 8
    local barra = HorizontalGroup:new{
        align = "center",
        boton("chevron.left", #Estado.atras > 0, function() self:atras() end),
        boton("chevron.right", #Estado.adelante > 0, function() self:adelante() end),
        CenterContainer:new{
            dimen = Geom:new{ w = campo_w + 8, h = BARRA_H },
            Button:new{ text = self:textoDireccion(), align = "left", width = campo_w, radius = 8,
                text_font_face = "smallinfofont", text_font_size = 17, text_font_bold = false,
                callback = function() self:abrirEntrada() end, show_parent = self },
        },
        -- recargar: símbolo ↻ de FreeSerif (el icono cre.render.reload parecía un documento; 2026-12-01)
        CenterContainer:new{
            dimen = Geom:new{ w = BOTON_W, h = BARRA_H },
            Button:new{ text = "↻", text_font_face = "freefont/FreeSerif.ttf", text_font_size = 30,
                text_font_bold = false, bordersize = 0, padding = 0, width = BOTON_W - 6,
                enabled = not e.inicio, callback = function() self:recargar() end, show_parent = self },
        },
        boton("appbar.menu", true, function() self:menu() end),
        boton("close", true, function() self:cerrar() end),
    }
    self.texto_pie = TextWidget:new{ text = self:textoPie(), face = Font:getFace("smallinfofont", 16),
        max_width = W - 2 * BOTON_W - 10 }
    local pie = HorizontalGroup:new{
        align = "center",
        CenterContainer:new{ dimen = Geom:new{ w = BOTON_W, h = PIE_H },
            Button:new{ icon = "move.up", icon_width = ICONO - 4, icon_height = ICONO - 4, bordersize = 0,
                callback = function() self:onPaginaAnt() end, show_parent = self } },
        CenterContainer:new{ dimen = Geom:new{ w = W - 2 * BOTON_W, h = PIE_H }, self.texto_pie },
        CenterContainer:new{ dimen = Geom:new{ w = BOTON_W, h = PIE_H },
            Button:new{ icon = "move.down", icon_width = ICONO - 4, icon_height = ICONO - 4, bordersize = 0,
                callback = function() self:onPaginaSig() end, show_parent = self } },
    }
    self.zona_pie = Geom:new{ x = 0, y = H - PIE_H, w = W, h = PIE_H }
    self[1] = FrameContainer:new{
        background = Blitbuffer.COLOR_WHITE, bordersize = 0, padding = 0, margin = 0,
        width = W, height = H,
        VerticalGroup:new{
            align = "left",
            barra,
            LineWidget:new{ dimen = Geom:new{ w = W, h = 1 }, background = Blitbuffer.COLOR_DARK_GRAY },
            FrameContainer:new{
                bordersize = 0, margin = 0, padding = 0,
                padding_left = MARGEN, padding_right = MARGEN, padding_top = MARGEN_V, padding_bottom = MARGEN_V,
                self.lienzo,
            },
            LineWidget:new{ dimen = Geom:new{ w = W, h = 1 }, background = Blitbuffer.COLOR_DARK_GRAY },
            pie,
        },
    }
end

------------------------------------------------------------------------------------------------
-- Mostrar

--- Monta y pinta la entrada `e` en la posición `pos`. sin_refresco: al crear el widget (aún no está en pantalla).
function App:mostrar(e, pos, sin_refresco)
    Estado.actual = e
    local html
    local fuentes = Datos.prepararFuentes()
    self.imgs, self.dir_imgs, self.img_en_enlace = {}, nil, {}
    if e.inicio then
        html = Vista.documento(Vista.inicio(Datos.favoritos(), Datos.historial()), "Navegador", nil,
            self.cw, self.ch, nil, fuentes)
    else
        local dir = e.dir
        local cuerpo = leerArchivo(dir .. "/pagina.html") or "<p>No se encuentra la página guardada.</p>"
        local imgs, fin = nil, true
        if Datos.conImagenes() then imgs, fin = Imagenes.leer(dir) end
        html, self.img_en_enlace = Vista.documento(cuerpo, e.titulo, imgs, self.cw, self.ch,
            (dir:match("([^/]+)$") or "") .. "/", fuentes)
        self.imgs, self.dir_imgs = imgs or {}, dir
        self.n_imgs = 0
        for _ in pairs(imgs or {}) do self.n_imgs = self.n_imgs + 1 end
        if not fin and not self.remontando then self:empezarImagenes(e) end
    end
    local ok, err = self.lienzo:cargar(html, Datos.letra(), Datos.DIR)
    if not ok then
        logger.warn("Navegador: MuPDF no pudo montar la página", err)
        self.lienzo:cargar("<html><body><p>MuPDF no pudo mostrar esta página.</p></body></html>", Datos.letra(), nil)
    end
    if pos and pos.letra == Datos.letra() and pos.k then
        self.lienzo:irA(pos.k, pos.y)
    elseif pos and pos.f then
        self.lienzo:irAFraccion(pos.f)
    else
        self.lienzo:irA(1, 0)
    end
    self:construir()
    e.pos = self:posicion()
    if not sin_refresco then
        self.giros = 0
        UIManager:setDirty(self, "flashui")
    end
    self:prepararSiguiente()
end

--- Desplaza dy píxeles y repinta el contenido. modo: tipo de refresco (por defecto "ui", y "full" de vez en cuando)
function App:desplazar(dy, modo)
    if not self.lienzo:desplazar(dy) then return false end
    self:repintarContenido(modo)
    return true
end

function App:irA(k, y)
    self.lienzo:irA(k, y)
    self:repintarContenido()
end

function App:repintarContenido(modo)
    if Estado.actual then Estado.actual.pos = self:posicion() end
    self.texto_pie:setText(self:textoPie())
    if not modo then
        self.giros = self.giros + 1
        modo = (self.giros % 8 == 0) and "full" or "ui"
    end
    UIManager:setDirty(self, function()
        return modo, Geom:new{ x = 0, y = BARRA_H, w = self.dimen.w, h = self.dimen.h - BARRA_H }
    end)
    self:prepararSiguiente()
end

-- Con la pantalla quieta, pinta por adelantado el trozo siguiente (y el anterior) para que el scroll no se pare
function App:prepararSiguiente()
    if self._preparar then UIManager:unschedule(self._preparar) end
    self._preparar = function()
        self._preparar = nil
        if App.instancia ~= self or self.arrastre then return end
        local l = self.lienzo
        for _, k in ipairs({ l.k + 1, l.k + 2, l.k - 1 }) do
            if k >= 1 and k <= l.n and not l:estaPintado(k) then
                l:trozo(k)
                UIManager:scheduleIn(0.2, function() self:prepararSiguiente() end)
                return
            end
        end
    end
    UIManager:scheduleIn(0.8, self._preparar)
end

function App:actualizarPie()
    if not self.texto_pie then return end
    self.texto_pie:setText(self:textoPie())
    UIManager:setDirty(self, function() return "ui", self.zona_pie end)
end

------------------------------------------------------------------------------------------------
-- Navegación

--- Descarga y muestra `url`. al_exito(entrada_nueva): ajusta las pilas (por defecto, ir hacia delante).
function App:ir(url, consulta, al_exito)
    if not url then return end
    if not consulta then   -- enlaces a una búsqueda (historial, página de inicio)
        local q = url:match("^https://html%.duckduckgo%.com/html/%?.*[?&]q=([^&]+)")
        if q then consulta = util.urlDecode((q:gsub("+", " "))) end
    end
    NetworkMgr:runWhenOnline(function()
        Trapper:wrap(function() self:_ir(url, consulta, al_exito) end)
    end)
end

function App:_ir(url, consulta, al_exito)
    local dir = Datos.nuevaCarpeta()
    local con_img = Datos.conImagenes()
    local home = G_reader_settings:readSetting("home_dir") or "/mnt/onboard"
    self:pararImagenes()
    local completado, r = Trapper:dismissableRunInSubprocess(function()
        return cargarEnHijo(url, consulta, dir, con_img, home)
    end, "Cargando…\n" .. (consulta or url) .. "\n\n(toca para cancelar)")
    if not completado then return end
    if type(r) ~= "table" then
        aviso("No se pudo cargar la página.")
        return
    end
    if r.error then
        aviso(r.error)
        return
    end
    if r.libro then return self:libroDescargado(r.libro, r.nombre) end
    Datos.registrarPagina(dir, { url = r.url, titulo = r.titulo, consulta = consulta, imagenes = r.imagenes })
    Datos.anadirHistorial(r.url, r.titulo)
    local nueva = { url = r.url, titulo = r.titulo, consulta = consulta, dir = dir }
    if App.instancia ~= self then return end   -- se cerró el navegador mientras cargaba
    if al_exito then
        al_exito(nueva)
    else
        if Estado.actual then
            Estado.actual.pos = self:posicion()
            apilar(Estado.atras, Estado.actual)
        end
        Estado.adelante = {}
    end
    self:mostrar(nueva, nueva.pos)
end

--- Vuelve a la entrada `e` (de una pila): desde la tarjeta si sigue guardada; si no, la descarga de nuevo.
function App:volverA(e, quitar_de, poner_en)
    local function mover()
        table.remove(quitar_de)
        if Estado.actual then
            Estado.actual.pos = self:posicion()
            apilar(poner_en, Estado.actual)
        end
    end
    if e.inicio or Datos.pagina(e.dir, e.url) then
        mover()
        self:mostrar(e, e.pos)
    else
        self:ir(e.url, e.consulta, function(nueva)
            mover()
            nueva.pos = e.pos
        end)
    end
end

function App:atras()
    local e = Estado.atras[#Estado.atras]
    if not e then return false end
    self:volverA(e, Estado.atras, Estado.adelante)
    return true
end

function App:adelante()
    local e = Estado.adelante[#Estado.adelante]
    if not e then return false end
    self:volverA(e, Estado.adelante, Estado.atras)
    return true
end

function App:recargar()
    local e = Estado.actual
    if not e or e.inicio then return end
    local pos = self:posicion()
    self:ir(e.url, e.consulta, function(nueva) nueva.pos = pos end)
end

function App:inicio()
    if Estado.actual and Estado.actual.inicio then return end
    if Estado.actual then
        Estado.actual.pos = self:posicion()
        apilar(Estado.atras, Estado.actual)
    end
    Estado.adelante = {}
    self:mostrar({ inicio = true })
end

function App:buscarOIr(texto)
    texto = (texto or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if texto == "" then return end
    local url = pareceUrl(texto)
    if url then self:ir(url) else self:ir(Buscar.url(texto), texto) end
end

--- Número de imagen si el enlace es el envoltorio interno de una imagen (nav_vista.PREFIJO_IMG), o nil.
local function imagenDeEnlace(link)
    local n = link and link.uri and link.uri:sub(1, #Vista.PREFIJO_IMG) == Vista.PREFIJO_IMG
        and link.uri:sub(#Vista.PREFIJO_IMG + 1):match("^(%d+)")
    return n and tonumber(n)
end

--- Dirección base del buscador de la web si el enlace es "Buscar en esta web…" (nav_limpiar), o nil.
local function buscadorDeEnlace(link)
    local p = Limpiar.PREFIJO_BUSCADOR
    if link and link.uri and link.uri:sub(1, #p) == p then
        return require("socket.url").unescape(link.uri:sub(#p + 1))
    end
end

function App:enlace(link)
    local n = imagenDeEnlace(link)
    if n then return self:verImagen(n) end
    local base = buscadorDeEnlace(link)
    if base then return self:buscarEnWeb(base) end
    if link.uri then
        if link.uri:match("^https?://") then
            self:ir(link.uri)
        else
            aviso("Este enlace no es una página web:\n" .. link.uri, 4)
        end
    elseif link.page then
        self:irA(link.page + 1, link.pos and link.pos.y or 0)   -- MuPDF cuenta los trozos desde 0
    end
end

------------------------------------------------------------------------------------------------
-- Imágenes en segundo plano

function App:empezarImagenes(e)
    self:pararImagenes()
    local info = Datos.pagina(e.dir, e.url)
    if not info or not info.imagenes or #info.imagenes == 0 then return end
    local dir, lista, referer = e.dir, info.imagenes, e.url
    Imagenes.preparar(dir)
    local pids = {}
    local partes = math.min(Imagenes.PARALELO, #lista)
    for parte = 1, partes do
        local pid = ffiutil.runInSubProcess(function() Imagenes.descargar(dir, lista, referer, parte, partes) end)
        if pid then table.insert(pids, pid) end
    end
    if #pids == 0 then return end
    local total = #lista
    local function todosHechos()
        local hecho = true
        for _, pid in ipairs(pids) do
            if not ffiutil.isSubProcessDone(pid) then hecho = false end   -- (recoge cada uno que acabe)
        end
        return hecho
    end
    local hijo = { pids = pids, dir = dir }
    Estado.hijo = hijo
    self.estado_img = "imágenes…"
    hijo.vigilar = function()
        if Estado.hijo ~= hijo then return end
        local visible = App.instancia == self and Estado.actual and Estado.actual.dir == dir
        if todosHechos() then
            Estado.hijo = nil
            self.estado_img = nil
            Imagenes.terminar(dir)
            if visible then
                local imgs = Imagenes.leer(dir)
                local n = 0
                for _ in pairs(imgs) do n = n + 1 end
                if n ~= self.n_imgs then
                    self:mostrar(Estado.actual, self:posicion())
                else
                    self:actualizarPie()
                end
            end
            return
        end
        -- Montaje intermedio (2026-12-05): con muchas imágenes, en cuanto están las primeras (las de arriba; se piden
        -- por orden) se vuelve a montar la página para verlas, sin esperar a las demás. Una sola vez, y no a medio arrastre.
        if visible and not hijo.intermedio and total > 2 * Imagenes.PARALELO and not self.arrastre then
            local imgs = Imagenes.leer(dir)
            local listas = 0
            for i = 1, Imagenes.PARALELO do if imgs[i] then listas = listas + 1 end end
            if listas == Imagenes.PARALELO then
                hijo.intermedio = true
                self.remontando = true
                self:mostrar(Estado.actual, self:posicion())
                self.remontando = nil
            end
        end
        if visible then
            local hechas = Imagenes.progreso(dir)
            self.estado_img = hechas and string.format("imágenes %d/%d", math.min(hechas, total), total) or "imágenes…"
            self:actualizarPie()
        end
        UIManager:scheduleIn(1.5, hijo.vigilar)
    end
    UIManager:scheduleIn(1, hijo.vigilar)
end

function App:pararImagenes()
    local hijo = Estado.hijo
    if not hijo then return end
    Estado.hijo = nil
    self.estado_img = nil
    UIManager:unschedule(hijo.vigilar)
    for _, pid in ipairs(hijo.pids) do
        ffiutil.terminateSubProcess(pid)
        local function recoger()   -- que no quede un proceso zombi
            if not ffiutil.isSubProcessDone(pid) then UIManager:scheduleIn(2, recoger) end
        end
        UIManager:scheduleIn(1, recoger)
    end
end

------------------------------------------------------------------------------------------------
-- Gestos y teclas

-- Teclas ‹ › y toques: una pantalla (menos dos líneas, para no perder el hilo)
function App:onPaginaSig()
    self:desplazar(self.ch - 60)
    return true
end

function App:onPaginaAnt()
    self:desplazar(-(self.ch - 60))
    return true
end

-- Tocar: si es un enlace, abrirlo; si no, tercio superior = subir, resto = bajar
function App:onTocarPagina(_, ges)
    local link = self.lienzo:enlaceEn(ges.pos.x, ges.pos.y)
    -- tocar una imagen pasa página como siempre (las fotos grandes ocupan casi toda la pantalla); se abre manteniendo
    if imagenDeEnlace(link) then link = nil end
    if link then
        self:enlace(link)
    elseif ges.pos.y < self.lienzo.dimen.y + self.ch / 3 then
        self:onPaginaAnt()
    else
        self:onPaginaSig()
    end
    return true
end

-- Deslizar rápido: el contenido sigue al dedo (con algo de impulso)
function App:onDeslizarPagina(_, ges)
    local d = (ges.distance or 0) * 1.5
    if ges.direction == "north" then
        self:desplazar(d)
    elseif ges.direction == "south" then
        self:desplazar(-d)
    end
    return true
end

-- Arrastrar despacio: se repinta mientras se arrastra y al soltar.
-- Con refresco "fast" (DU) la tinta apenas dejaba adivinar el texto (usuario, 2026-12-01) ⇒ "ui" (parcial, en
-- grises, sin parpadeo), cada ≥ 120 px y como mucho cada 0,5 s (lo que tarda la tinta en asentarse).
function App:onArrastrar(_, ges)
    if not ges.relative then return true end
    if not self.arrastre then
        self.arrastre = { k = self.lienzo.k, y = self.lienzo.y, ultimo = 0, t = 0,
            inicio_y = ges.start_pos and ges.start_pos.y }
    end
    local a = self.arrastre
    local dy = -ges.relative.y
    local ahora = time.now()
    if math.abs(dy - a.ultimo) >= 120 and (a.t == 0 or time.to_s(ahora - a.t) >= 0.5) then
        self.lienzo.k, self.lienzo.y = a.k, a.y
        self.lienzo:desplazar(dy)
        a.ultimo, a.t = dy, ahora
        self:repintarContenido("ui")
    end
    return true
end

function App:onSoltarArrastre(_, ges)
    local a = self.arrastre
    if not a then return end
    self.arrastre = nil
    -- posición final exacta (el último repintado pudo quedarse atrás)
    if a.inicio_y and ges and ges.pos then
        self.lienzo.k, self.lienzo.y = a.k, a.y
        self.lienzo:desplazar(a.inicio_y - ges.pos.y)
    end
    self:repintarContenido()
    return true
end

-- Mantener pulsado (2026-12-05): sobre una imagen → a pantalla completa; sobre un enlace → opciones (con
-- "Ver imagen" si el enlace lleva imágenes); sobre una palabra → diccionario de KOReader.
function App:onMantenerPagina(_, ges)
    local link = self.lienzo:enlaceEn(ges.pos.x, ges.pos.y)
    local n = imagenDeEnlace(link)
    if n then
        self:verImagen(n)
        return true
    end
    if buscadorDeEnlace(link) then
        self:enlace(link)
        return true
    end
    if link and link.uri and link.uri:match("^https?://") then
        self:opcionesEnlace(link.uri)
        return true
    end
    local palabra, caja = self.lienzo:palabraEn(ges.pos.x, ges.pos.y)
    if palabra then self:buscarPalabra(palabra, caja) end
    return true
end

function App:opcionesEnlace(url)
    local dialogo
    local botones = {
        { { text = "Abrir", callback = function() UIManager:close(dialogo); self:ir(url) end } },
        { { text = "Añadir a favoritos", callback = function()
            UIManager:close(dialogo)
            aviso(Datos.anadirFavorito(url, url) and "Añadido a favoritos." or "Ya está en favoritos.", 2)
        end } },
    }
    for _, n in ipairs((self.img_en_enlace or {})[url] or {}) do
        if self.imgs[n] then
            table.insert(botones, 1, { { text = "Ver imagen", callback = function()
                UIManager:close(dialogo)
                self:verImagen(n)
            end } })
            break
        end
    end
    dialogo = ButtonDialog:new{ title = url, title_align = "center", buttons = botones }
    UIManager:show(dialogo)
end

--- Imagen n de la página actual a pantalla completa (visor de KOReader: zoom con pellizco o doble toque, girar…)
function App:verImagen(n)
    local im = self.imgs and self.imgs[n]
    if not (im and self.dir_imgs) then
        aviso("Esta imagen aún no se ha descargado.", 2)
        return
    end
    local total = 0
    for _ in pairs(self.imgs) do total = total + 1 end
    -- Se decodifica aquí y se pasa el blitbuffer: los archivos no tienen extensión y ImageWidget, con `file`,
    -- exige una (DocumentRegistry:isImageFile) y si no, lanza un error que cierra KOReader (pasó el 2026-12-05).
    -- RenderImage reconoce el formato por el contenido.
    local RenderImage = require("ui/renderimage")
    local ok, bb = pcall(RenderImage.renderImageFile, RenderImage, self.dir_imgs .. "/" .. im.archivo)
    if not (ok and bb) then
        logger.warn("Navegador: no se pudo abrir la imagen", im.archivo, bb)
        aviso("No se pudo abrir esta imagen.", 2)
        return
    end
    local ImageViewer = require("ui/widget/imageviewer")
    UIManager:show(ImageViewer:new{
        image = bb,
        image_disposable = true,
        fullscreen = true,
        with_title_bar = true,
        title_text = string.format("Imagen %d de %d", n, total),
    })
end

--- Busca la palabra en los diccionarios de KOReader (los mismos que en los libros).
function App:buscarPalabra(palabra, caja)
    local ui = self.plugin and self.plugin.ui
    if not (ui and ui.dictionary) then
        aviso("El diccionario no está disponible aquí.", 2)
        return
    end
    ui.dictionary:onLookupWord(palabra, false, caja and { Geom:new(caja) } or nil)
end

function App:onAtras()
    if not self:atras() then self:cerrar() end
    return true
end

function App:onMenuNavegador()
    self:menu()
    return true
end

function App:onCerrarNavegador()
    self:cerrar()
    return true
end

------------------------------------------------------------------------------------------------
-- Diálogos

--- Pide el texto y busca con el buscador de la web (base = dirección que acaba en "campo=").
function App:buscarEnWeb(base)
    local sitio = base:match("^%a+://([^/]+)") or ""
    local dialogo
    dialogo = InputDialog:new{
        title = "Buscar en " .. sitio,
        input_hint = "palabras para buscar",
        buttons = { {
            { text = "Cancelar", id = "close", callback = function() UIManager:close(dialogo) end },
            { text = "Buscar", is_enter_default = true, callback = function()
                local t = (dialogo:getInputText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
                UIManager:close(dialogo)
                if t ~= "" then self:ir(base .. require("socket.url").escape(t)) end
            end },
        } },
    }
    UIManager:show(dialogo)
    dialogo:onShowKeyboard()
end

-- Buscar en Wikipedia desde la barra: con el nombre exacto de un artículo, Wikipedia redirige a él; si no, da la
-- lista de resultados (sin JavaScript).
local WIKIPEDIA = "https://es.wikipedia.org/w/index.php?search="

function App:abrirEntrada()
    local e = Estado.actual
    local texto = (e and not e.inicio) and (e.consulta or e.url) or ""
    local dialogo
    dialogo = InputDialog:new{
        title = "Buscar o ir a una dirección",
        input = texto,
        input_hint = "palabras para buscar, o una dirección",
        buttons = {
            {
                { text = "Borrar", callback = function() dialogo:setInputText("") end },
                { text = "Favoritos", callback = function() UIManager:close(dialogo); self:mostrarFavoritos() end },
                { text = "Historial", callback = function() UIManager:close(dialogo); self:mostrarHistorial() end },
            },
            {
                { text = "Buscar en Wikipedia", callback = function()
                    local t = (dialogo:getInputText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
                    UIManager:close(dialogo)
                    if t ~= "" then self:ir(WIKIPEDIA .. require("socket.url").escape(t)) end
                end },
            },
            {
                { text = "Cancelar", id = "close", callback = function() UIManager:close(dialogo) end },
                { text = "Ir", is_enter_default = true, callback = function()
                    local t = dialogo:getInputText()
                    UIManager:close(dialogo)
                    self:buscarOIr(t)
                end },
            },
        },
    }
    UIManager:show(dialogo)
    dialogo:onShowKeyboard()
end

function App:lista(titulo, elementos, al_mantener, extra)
    local dialogo
    local botones = {}
    for i, el in ipairs(elementos) do
        table.insert(botones, { {
            text = el.titulo or el.url,
            align = "left",
            callback = function() UIManager:close(dialogo); self:ir(el.url) end,
            hold_callback = al_mantener and function() UIManager:close(dialogo); al_mantener(i, el) end or nil,
        } })
    end
    if #botones == 0 then
        aviso("No hay nada todavía.", 2)
        return
    end
    if extra then
        table.insert(botones, { { text = extra.text, callback = function() UIManager:close(dialogo); extra.callback() end } })
    end
    dialogo = ButtonDialog:new{ title = titulo, title_align = "center", buttons = botones, rows_per_page = 8 }
    UIManager:show(dialogo)
end

function App:mostrarFavoritos()
    self:lista("Favoritos (mantén pulsado para quitar)", Datos.favoritos(), function(i, el)
        UIManager:show(ConfirmBox:new{
            text = "¿Quitar de favoritos?\n" .. (el.titulo or el.url),
            ok_text = "Quitar",
            ok_callback = function()
                Datos.quitarFavorito(i)
                if Estado.actual and Estado.actual.inicio then self:mostrar(Estado.actual, self:posicion()) end
            end,
        })
    end)
end

function App:mostrarHistorial()
    self:lista("Historial", Datos.historial(), nil, { text = "Borrar el historial", callback = function()
        UIManager:show(ConfirmBox:new{
            text = "¿Borrar todo el historial del navegador?",
            ok_text = "Borrar",
            ok_callback = function()
                Datos.borrarHistorial()
                if Estado.actual and Estado.actual.inicio then self:mostrar(Estado.actual) end
            end,
        })
    end })
end

function App:cambiarLetra(delta)
    local pos = self:posicion()            -- con la letra antigua ⇒ mostrar() usará la fracción
    local letra = math.max(12, math.min(36, Datos.letra() + delta))
    Datos.guardar("letra", letra)
    self:mostrar(Estado.actual, pos, true)   -- otra letra ⇒ vuelve a la misma fracción
    UIManager:setDirty(self, "flashui")
    aviso("Tamaño de letra: " .. letra, 1)
end

function App:menu()
    local e = Estado.actual or {}
    local web = not e.inicio
    local fav = web and Datos.esFavorito(e.url)
    local dialogo
    local function y(f) return function() UIManager:close(dialogo); f() end end
    dialogo = ButtonDialog:new{
        title = web and (e.titulo or e.url) or "Navegador",
        title_align = "center",
        buttons = {
            {
                { text = "Índice de secciones", enabled = web, callback = y(function() self:indice() end) },
                { text = "Ir al principio", callback = y(function() self:irA(1, 0) end) },
                { text = "Ir al final", callback = y(function() self:irA(self.lienzo.n, 1e9) end) },
            },
            { { text = "Página de inicio", callback = y(function() self:inicio() end) } },
            {
                { text = "Favoritos", callback = y(function() self:mostrarFavoritos() end) },
                { text = "Historial", callback = y(function() self:mostrarHistorial() end) },
            },
            { { text = fav and "Ya está en favoritos" or "Añadir esta página a favoritos", enabled = web and not fav,
                callback = y(function()
                    Datos.anadirFavorito(e.url, e.titulo)
                    aviso("Añadida a favoritos.", 2)
                end) } },
            {
                { text = "Letra más pequeña", callback = y(function() self:cambiarLetra(-2) end) },
                { text = "Letra más grande", callback = y(function() self:cambiarLetra(2) end) },
            },
            { { text = Datos.conImagenes() and "Imágenes: sí  (tocar para quitarlas)" or "Imágenes: no  (tocar para verlas)",
                callback = y(function()
                    local si = not Datos.conImagenes()
                    Datos.guardar("imagenes", si)
                    if si then
                        aviso("Se verán en las próximas páginas.\nPara verlas en esta, toca ⟳ (recargar).", 4)
                    else
                        self:pararImagenes()
                        self:mostrar(Estado.actual, self:posicion())
                    end
                end) } },
            { { text = "Cerrar el navegador", callback = y(function() self:cerrar() end) } },
        },
    }
    UIManager:show(dialogo)
end

--- Índice de la página (MuPDF lo saca de los títulos h1–h6; nav_lienzo da trozo e y de cada uno).
function App:indice()
    local toc = self.lienzo:indice()
    if #toc == 0 then
        aviso("Esta página no tiene secciones.", 2)
        return
    end
    local n = math.max(1, self.lienzo.n)
    local dialogo
    local botones = {}
    for _, t in ipairs(toc) do
        if t.nivel > 1 or #toc == 1 then
            local titulo = t.titulo:gsub("%[%d+%]", ""):gsub("^%s+", ""):gsub("%s+$", "")
            local pct = math.floor((t.k - 1) / n * 100 + 0.5)
            table.insert(botones, { {
                text = string.rep("    ", math.max(0, t.nivel - 2)) .. titulo .. "   · " .. pct .. " %",
                align = "left",
                -- la y de MuPDF cae dentro del título: subir un par de líneas para verlo entero
                callback = function() UIManager:close(dialogo); self:irA(t.k, t.y - 2 * Datos.letra()) end,
            } })
        end
    end
    dialogo = ButtonDialog:new{ title = "Índice (estás en el " .. math.floor(self.lienzo:fraccion() * 100 + 0.5) .. " %)",
        title_align = "center", buttons = botones, rows_per_page = 10 }
    UIManager:show(dialogo)
end

function App:libroDescargado(ruta, nombre)
    UIManager:show(ConfirmBox:new{
        text = "Guardado en la biblioteca:\nDescargas/" .. nombre .. "\n\n¿Abrirlo ahora?",
        ok_text = "Abrir",
        cancel_text = "Ahora no",
        ok_callback = function()
            self:cerrar()
            if self.plugin then self.plugin:abrirLibro(ruta) end
        end,
    })
end

return App

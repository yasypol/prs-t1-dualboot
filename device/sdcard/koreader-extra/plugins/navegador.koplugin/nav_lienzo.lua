--[[--
Lienzo con scroll del navegador (plugin "navegador", PRS-T1), 2026-12-01.

Por qué así (medido en el T1 con Wikipedia "Túnez", 100.000 px de alto):
  - una sola página MuPDF muy alta: pintar CUALQUIER ventana cuesta ~2 s (MuPDF recorre todo el contenido) ⇒ inviable;
  - en cambio, MuPDF maqueta en "trozos" (páginas) de ALTO_TROZO px y pintar un trozo cuesta 0,05–0,4 s.
Así que la web se maqueta en trozos; cada trozo se pinta una vez, se guarda (BB8, ~0,8 MB) y se le recorta el
blanco sobrante del final (MuPDF deja hueco al pasar una línea o una imagen al trozo siguiente). La ventana visible
se compone copiando de los trozos ⇒ desplazarse es instantáneo; solo tarda la primera vez que se llega a un trozo
(y el siguiente se pinta por adelantado cuando la pantalla está quieta).
Posición = (k, y): trozo k (desde 1) y desplazamiento y dentro de su parte útil.
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local DrawContext = require("ffi/drawcontext")
local Geom = require("ui/geometry")
local Mupdf = require("ffi/mupdf")
local Widget = require("ui/widget/widget")
local ffi = require("ffi")
local logger = require("logger")

local W = ffi.loadlib("wrap-mupdf")

local Lienzo = Widget:extend{
    w = nil, h = nil,          -- tamaño de la ventana visible
    alto_trozo = nil,          -- por defecto, 2 ventanas
    margen_trozo = 12,         -- espacio que se deja tras el contenido útil de cada trozo
    max_cache = 6,
}

function Lienzo:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.w, h = self.h }
    self.alto_trozo = self.alto_trozo or 2 * self.h
    self.cache = {}
    self.k, self.y = 1, 0
    self.n = 0
end

function Lienzo:getSize()
    return Geom:new{ w = self.w, h = self.h }
end

function Lienzo:liberar()
    for k, t in pairs(self.cache) do
        if t.bb then t.bb:free() end
        self.cache[k] = nil
    end
    if self.doc then
        self.doc:close()
        self.doc = nil
    end
    self.n = 0
end

function Lienzo:free()
    self:liberar()
end

--- Maqueta `html` (resource_dir = carpeta base de recursos). Devuelve true o nil, error.
function Lienzo:cargar(html, letra, resource_dir)
    self:liberar()
    local ok, doc = pcall(Mupdf.openDocumentFromText, html, "html", resource_dir)
    if not ok then return nil, doc end
    local ok2, err = pcall(doc.layoutDocument, doc, self.w, self.alto_trozo, letra)
    if not ok2 then
        doc:close()
        return nil, err
    end
    self.doc = doc
    self.n = math.max(1, doc:getPages())
    self.k, self.y = 1, 0
    return true
end

-- Última fila con tinta (BB8: blanco = 0xFF) desde abajo.
local function ultimaFila(bb, alto)
    local p = ffi.cast("uint8_t*", bb.data)
    local stride = bb.stride
    local ancho = bb:getWidth()
    for y = alto - 1, 0, -1 do
        local fila = p + y * stride
        for x = 0, ancho - 1, 2 do
            if fila[x] < 0xF0 then return y end
        end
    end
    return -1
end

--- Trozo k (pintándolo si hace falta): { bb, h = alto útil, enlaces }
function Lienzo:trozo(k)
    if k < 1 or k > self.n or not self.doc then return nil end
    local t = self.cache[k]
    if t then
        t.uso = os.clock()
        return t
    end
    local ok, err = pcall(function()
        local page = self.doc:openPage(k)
        local bb = page:draw_new(DrawContext.new(), self.w, self.alto_trozo, 0, 0)
        local enlaces = page:getPageLinks()
        page:close()
        local h
        if k == self.n then
            h = ultimaFila(bb, self.alto_trozo) + 1 + 2 * self.margen_trozo
        else
            h = ultimaFila(bb, self.alto_trozo) + 1 + self.margen_trozo
        end
        h = math.max(1, math.min(self.alto_trozo, h))
        t = { bb = bb, h = h, enlaces = enlaces, uso = os.clock() }
    end)
    if not ok then
        logger.warn("Navegador: no se pudo pintar el trozo", k, err)
        local bb = Blitbuffer.new(self.w, 40, Blitbuffer.TYPE_BB8)
        bb:fill(Blitbuffer.COLOR_WHITE)
        t = { bb = bb, h = 40, enlaces = {}, uso = os.clock() }
    end
    self.cache[k] = t
    self:podar()
    return t
end

-- Libera los trozos lejanos a la posición actual si hay demasiados
function Lienzo:podar()
    local cuenta = 0
    for _ in pairs(self.cache) do cuenta = cuenta + 1 end
    if cuenta <= self.max_cache then return end
    local lista = {}
    for k in pairs(self.cache) do table.insert(lista, k) end
    table.sort(lista, function(a, b) return math.abs(a - self.k) > math.abs(b - self.k) end)
    for i = 1, cuenta - self.max_cache do
        local k = lista[i]
        if math.abs(k - self.k) > 2 then
            self.cache[k].bb:free()
            self.cache[k] = nil
        end
    end
end

function Lienzo:estaPintado(k)
    return self.cache[k] ~= nil
end

------------------------------------------------------------------------------------------------
-- Posición

--- Ajusta (k, y) para que y quede dentro del trozo k y la ventana no pase del final ni del principio.
function Lienzo:normalizar()
    if self.n == 0 then return end
    while self.y < 0 and self.k > 1 do
        self.k = self.k - 1
        self.y = self.y + self:trozo(self.k).h
    end
    if self.y < 0 then self.y = 0 end
    while self.k < self.n and self.y >= self:trozo(self.k).h do
        self.y = self.y - self:trozo(self.k).h
        self.k = self.k + 1
    end
    -- no pasar del final: tiene que haber contenido para llenar la ventana (salvo si todo es más corto)
    local disponible = self:trozo(self.k).h - self.y
    local j = self.k
    while disponible < self.h and j < self.n do
        j = j + 1
        disponible = disponible + self:trozo(j).h
    end
    if disponible < self.h and j == self.n then
        self.y = self.y - (self.h - disponible)
        while self.y < 0 and self.k > 1 do
            self.k = self.k - 1
            self.y = self.y + self:trozo(self.k).h
        end
        if self.y < 0 then self.y = 0 end
    end
end

--- Desplaza dy píxeles (positivo = hacia abajo en la página). Devuelve true si se ha movido.
function Lienzo:desplazar(dy)
    local k0, y0 = self.k, self.y
    self.y = self.y + math.floor(dy + 0.5)
    self:normalizar()
    return self.k ~= k0 or self.y ~= y0
end

function Lienzo:irA(k, y)
    self.k = math.max(1, math.min(self.n, k or 1))
    self.y = math.max(0, math.floor(y or 0))
    self:normalizar()
end

function Lienzo:alPrincipio() return self.k == 1 and self.y == 0 end

function Lienzo:alFinal()
    if self.k < self.n - 1 then return false end
    local k0, y0 = self.k, self.y
    self:desplazar(1)
    local fin = self.k == k0 and self.y == y0
    self.k, self.y = k0, y0
    return fin
end

--- Fracción aproximada leída (0–1), por trozos.
function Lienzo:fraccion()
    if self.n <= 1 then
        local t = self:trozo(1)
        local total = math.max(1, (t and t.h or 1) - self.h)
        return math.min(1, self.y / total)
    end
    local t = self.cache[self.k]
    local h = t and t.h or self.alto_trozo
    return math.min(1, ((self.k - 1) + self.y / h) / self.n)
end

function Lienzo:irAFraccion(f)
    f = math.max(0, math.min(1, f or 0)) * self.n
    local k = math.min(self.n, math.floor(f) + 1)
    local t = self:trozo(k)
    self:irA(k, (f - (k - 1)) * (t and t.h or 0))
end

------------------------------------------------------------------------------------------------
-- Pintar, enlaces

-- Recorre los trozos que se ven: fn(trozo, k, y_en_trozo, y_en_ventana, alto_visible)
function Lienzo:recorrer(fn)
    local k, y0, yy = self.k, self.y, 0
    while yy < self.h and k <= self.n do
        local t = self:trozo(k)
        if not t then break end
        local visible = math.min(t.h - y0, self.h - yy)
        if visible > 0 then
            if fn(t, k, y0, yy, visible) then return end
            yy = yy + visible
        end
        k = k + 1
        y0 = 0
    end
    return yy
end

function Lienzo:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    bb:paintRect(x, y, self.w, self.h, Blitbuffer.COLOR_WHITE)
    if self.n == 0 then return end
    self:recorrer(function(t, _, y0, yy, visible)
        bb:blitFrom(t.bb, x, y + yy, 0, y0, self.w, visible)
    end)
    -- barra de posición (derecha)
    if self.n > 1 or (self.cache[1] and self.cache[1].h > self.h) then
        local alto = math.max(24, math.floor(self.h / math.max(1, self.n * 2)))
        local pos = math.floor((self.h - alto) * self:fraccion())
        bb:paintRect(x + self.w + 4, y, 2, self.h, Blitbuffer.COLOR_LIGHT_GRAY)
        bb:paintRect(x + self.w + 2, y + pos, 6, alto, Blitbuffer.COLOR_DARK_GRAY)
    end
end

--- Enlace en la posición de pantalla (ax, ay) o nil.
function Lienzo:enlaceEn(ax, ay)
    local px, py = ax - self.dimen.x, ay - self.dimen.y
    if px < 0 or px >= self.w or py < 0 or py >= self.h then return nil end
    local encontrado
    self:recorrer(function(t, _, y0, yy, visible)
        if py >= yy and py < yy + visible then
            local ly = y0 + (py - yy)
            for _, l in ipairs(t.enlaces) do
                if px >= l.x0 and px < l.x1 and ly >= l.y0 and ly < l.y1 then
                    encontrado = l
                    break
                end
            end
            return true
        end
    end)
    return encontrado
end

--- Palabra en la posición de pantalla (ax, ay): palabra, caja en pantalla {x, y, w, h}; o nil.
-- MuPDF da las palabras de cada trozo con su caja (page:getPageText(), lo mismo que usa el diccionario de
-- KOReader en HtmlBoxWidget). Es lento, así que se pide la primera vez y se guarda con el trozo.
function Lienzo:palabraEn(ax, ay)
    local px, py = ax - self.dimen.x, ay - self.dimen.y
    if px < 0 or px >= self.w or py < 0 or py >= self.h or not self.doc then return nil end
    local palabra, caja
    self:recorrer(function(t, k, y0, yy, visible)
        if py >= yy and py < yy + visible then
            if not t.texto then
                local ok, lineas = pcall(function()
                    local page = self.doc:openPage(k)
                    local l = page:getPageText()
                    page:close()
                    return l
                end)
                t.texto = ok and lineas or {}
            end
            local ly = y0 + (py - yy)
            local holgura = 4   -- el dedo no es preciso: se acepta un poco fuera de la caja
            for _, linea in ipairs(t.texto) do
                if ly >= linea.y0 - holgura and ly <= linea.y1 + holgura then
                    for _, w in ipairs(linea) do
                        if px >= w.x0 - holgura and px <= w.x1 + holgura and ly >= w.y0 - holgura and ly <= w.y1 + holgura then
                            palabra = w.word
                            caja = { x = self.dimen.x + w.x0, y = self.dimen.y + yy + (w.y0 - y0),
                                     w = w.x1 - w.x0, h = w.y1 - w.y0 }
                            return true
                        end
                    end
                end
            end
            return true
        end
    end)
    return palabra, caja
end

--- Índice: { {titulo, nivel, k, y}, … } (con la y de cada sección: getToc() de KOReader solo da la página)
function Lienzo:indice()
    local out = {}
    if not self.doc then return out end
    local ctx, doc = self.doc.ctx, self.doc.doc
    local ok = pcall(function()
        local ol = W.mupdf_load_outline(ctx, doc)
        if ol == nil then return end
        local function recorrer(o, nivel)
            while o ~= nil do
                table.insert(out, { titulo = ffi.string(o.title), nivel = nivel, k = o.page.page + 1, y = o.y })
                if o.down ~= nil then recorrer(o.down, nivel + 1) end
                o = o.next
            end
        end
        recorrer(ol, 1)
        W.fz_drop_outline(ctx, ol)
    end)
    if not ok then return {} end
    return out
end

return Lienzo

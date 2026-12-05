--[[--
Limpieza de páginas web para leerlas en KOReader (plugin "navegador", PRS-T1).

Convierte el HTML de una web en un HTML sencillo que crengine pinta bien en tinta electrónica:
  1. UTF-8 (convierte latin-1 / windows-1252)
  2. quita comentarios, <head>, scripts, estilos, formularios, multimedia, iframes, svg…
  3. elige el contenido: el <article> más largo, si no <main>, si no <body>; quita nav/aside/footer
     (y header fuera del artículo)
  4. lista blanca de etiquetas sin atributos (salvo href en <a> e id para anclas internas);
     enlaces a dirección completa
  5. imágenes (2026-12-01): si se piden, cada <img> útil se cambia por <img src="iN" alt="…"/> y su dirección
     va a la lista `imagenes` (las descarga nav_imagenes.lua en segundo plano); si no, [texto alternativo]
Devuelve solo el cuerpo (fragmento HTML); nav_vista.lua le pone la cabecera y el estilo para MuPDF.
Es una limpieza por patrones (no un DOM completo): rápida en el T1, suficiente para leer.
--]]--

local socket_url = require("socket.url")

local Limpiar = {}

------------------------------------------------------------------------------------------------
-- Codificación

local CP1252 = {
    [0x80] = 0x20AC, [0x82] = 0x201A, [0x83] = 0x0192, [0x84] = 0x201E, [0x85] = 0x2026, [0x86] = 0x2020,
    [0x87] = 0x2021, [0x88] = 0x02C6, [0x89] = 0x2030, [0x8A] = 0x0160, [0x8B] = 0x2039, [0x8C] = 0x0152,
    [0x8E] = 0x017D, [0x91] = 0x2018, [0x92] = 0x2019, [0x93] = 0x201C, [0x94] = 0x201D, [0x95] = 0x2022,
    [0x96] = 0x2013, [0x97] = 0x2014, [0x98] = 0x02DC, [0x99] = 0x2122, [0x9A] = 0x0161, [0x9B] = 0x203A,
    [0x9C] = 0x0153, [0x9E] = 0x017E, [0x9F] = 0x0178,
}

local function utf8char(cp)
    if cp < 0x80 then return string.char(cp) end
    if cp < 0x800 then return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40) end
    return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
end

local function aUtf8(s, charset)
    charset = (charset or ""):lower()
    if charset:find("8859") or charset:find("1252") or charset == "latin1" or charset == "ascii" then
        return (s:gsub("[\128-\255]", function(c)
            local b = c:byte()
            return utf8char(CP1252[b] or b)
        end))
    end
    return s
end

local function detectarCharset(html, tipo)
    local cs = (tipo or ""):match("charset=([%w%-_]+)")
    if not cs then
        local cabeza = html:sub(1, 4096):lower()
        cs = cabeza:match("<meta[^>]-charset%s*=%s*[\"']?([%w%-_]+)")
    end
    return cs
end

------------------------------------------------------------------------------------------------
-- Utilidades

local function escapar(s)
    return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end
Limpiar.escapar = escapar

local ENTIDADES = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", nbsp = " " }

--- Quita etiquetas y decodifica entidades sencillas (para títulos y fragmentos).
function Limpiar.texto(s)
    s = tostring(s or ""):gsub("<[^>]*>", "")
    s = s:gsub("&#[xX](%x+);", function(h) return utf8char(tonumber(h, 16)) end)
    s = s:gsub("&#(%d+);", function(d) return utf8char(tonumber(d)) end)
    s = s:gsub("&(%a+);", function(n) return ENTIDADES[n] or ("&" .. n .. ";") end)
    s = s:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return s
end

-- El nombre ha de ir tras un espacio: si no, "width" encuentra antes "data-file-width" (Wikipedia, 2026-12-01).
local function atributo(attrs, nombre)
    attrs = " " .. attrs
    return attrs:match("%s" .. nombre .. "%s*=%s*\"([^\"]*)\"")
        or attrs:match("%s" .. nombre .. "%s*=%s*'([^']*)'")
        or attrs:match("%s" .. nombre .. "%s*=%s*([^%s>\"']+)")
end

local function quitar(s, tag)
    s = s:gsub("<" .. tag .. "[%s>].-</" .. tag .. "%s*>", " ")
    s = s:gsub("<" .. tag .. "%s*/>", " ")
    return s
end

--- Quita cada <div …> que case con `patron` con todo su contenido, contando los <div> anidados.
local function quitarDivs(s, patron)
    for _ = 1, 20 do
        local i, j = s:find(patron)
        if not i then break end
        local fin = s:find(">", j, true) or j
        local nivel, pos = 1, fin + 1
        while nivel > 0 do
            local a = s:find("<div[%s>]", pos)
            local c = s:find("</div%s*>", pos)
            if not c then pos = #s + 1 break end
            if a and a < c then
                nivel, pos = nivel + 1, a + 4
            else
                nivel = nivel - 1
                pos = s:find(">", c, true) + 1
            end
        end
        s = s:sub(1, i - 1) .. s:sub(pos)
    end
    return s
end

--- Quita de una pasada las etiquetas del conjunto `tags` con todo su contenido (2026-12-05).
-- Antes era un gsub por etiqueta (18 pasadas sobre ~250 KB, y "<embed…" sin cierre hacía que ".-" recorriera hasta
-- el final): 1,1 s de los 2 s de limpieza en el T1. "<tag …/>" y las etiquetas sin cierre solo se quitan ellas.
local function quitarVarias(s, tags)
    local out, pos = {}, 1
    while true do
        local i, j, tag = s:find("<(%a[%w]*)", pos)
        if not i then break end
        if tags[tag] and s:sub(j + 1, j + 1):match("[%s>/]") then
            out[#out + 1] = s:sub(pos, i - 1)
            local fin_abre = s:find(">", j, true) or #s
            local fin = fin_abre
            if s:sub(fin_abre - 1, fin_abre - 1) ~= "/" then
                local c = s:find("</" .. tag, fin_abre, true)
                if c then fin = s:find(">", c, true) or #s end
            end
            out[#out + 1] = " "
            pos = fin + 1
        else
            out[#out + 1] = s:sub(pos, j)
            pos = j + 1
        end
    end
    out[#out + 1] = s:sub(pos)
    return table.concat(out)
end

-- Primer bloque <tag …>…</tag> más largo (sin anidamiento del mismo tipo).
local function bloqueMasLargo(s, tag)
    local mejor
    for b in s:gmatch("<" .. tag .. "[%s>].-</" .. tag .. "%s*>") do
        if not mejor or #b > #mejor then mejor = b end
    end
    return mejor
end

--- Recorre las etiquetas de `s` respetando comillas en los atributos (Wikipedia mete JSON con ">"
-- dentro de data-mw='…'): fn(barra, tag, attrs) devuelve el texto que sustituye a la etiqueta.
local function procesarEtiquetas(s, fn)
    local out, pos, n = {}, 1, #s
    while true do
        local i = s:find("<", pos, true)
        if not i then
            out[#out + 1] = s:sub(pos)
            break
        end
        out[#out + 1] = s:sub(pos, i - 1)
        if not s:sub(i + 1, i + 1):match("[%a/]") then
            out[#out + 1] = "&lt;"              -- "<" suelto en el texto
            pos = i + 1
        else
            local j, q = i + 1, nil
            while j <= n do
                local c = s:byte(j)
                if q then
                    if c == q then q = nil end
                elseif c == 34 or c == 39 then  -- " o '
                    q = c
                elseif c == 62 then             -- >
                    break
                end
                j = j + 1
            end
            local barra, tag, attrs = s:sub(i + 1, j - 1):match("^(/?)(%a[%w]*)(.*)$")
            out[#out + 1] = tag and (fn(barra, tag:lower(), attrs) or "") or ""
            pos = j + 1
        end
    end
    return table.concat(out)
end

------------------------------------------------------------------------------------------------

local PERMITIDAS = {
    p = true, br = true, hr = true, h1 = true, h2 = true, h3 = true, h4 = true, h5 = true, h6 = true,
    ul = true, ol = true, li = true, dl = true, dt = true, dd = true, blockquote = true, pre = true,
    code = true, em = true, i = true, strong = true, b = true, u = true, s = true, small = true,
    sub = true, sup = true, a = true, cite = true, q = true, abbr = true, mark = true,
    del = true, ins = true, figcaption = true,
}
local COMO_DIV = { div = true, section = true, article = true, main = true, figure = true, header = true,
    center = true, details = true, summary = true }
local VACIAS = { br = true, hr = true }
-- Tablas aplanadas: una fila = un bloque; th en negrita, celdas separadas por " · ".
-- Motivo (2026-11-30, captura de pantalla): las tablas grandes de Wikipedia (portada, fichas) dejaban
-- páginas casi en blanco en crengine y en 600 px se leen mal.
local TABLA = {
    table = { "<div class=\"tabla\">", "</div>" }, thead = { "", "" }, tbody = { "", "" }, tfoot = { "", "" },
    tr = { "<div class=\"fila\">", "</div>" }, th = { "<b>", "</b> " }, td = { "", " · " },
    caption = { "<p><b>", "</b></p>" },
}

local QUITAR = { "script", "style", "noscript", "template", "svg", "math", "iframe", "object", "embed",
    "video", "audio", "canvas", "form", "button", "select", "textarea", "map", "dialog" }
local QUITAR_SET = {}
for _, t in ipairs(QUITAR) do QUITAR_SET[t] = true end

Limpiar.MAX_IMAGENES = 40

local function numero(v)
    return tonumber((v or ""):match("^%s*(%d+)"))
end

------------------------------------------------------------------------------------------------
-- Buscador de la web (2026-12-05)
-- Los formularios se quitan (no hay JavaScript ni campos en MuPDF), pero el buscador de la web es imprescindible
-- (Wikipedia: Especial:Buscar quedaba vacía y el buscador de la versión móvil va en la cabecera, que también se
-- quita). Se busca el mejor formulario GET con un campo de texto y se convierte en un enlace
-- "Buscar en esta web…" que lleva dentro la dirección a la que solo le falta el texto: nav_app pide el texto y va.

Limpiar.PREFIJO_BUSCADOR = "https://navform.invalid/"

local NOMBRES_BUSQUEDA = { q = true, s = true, search = true, query = true, w = true, k = true, keys = true,
    keyword = true, keywords = true, term = true, buscar = true, busqueda = true, texto = true }

--- Dirección base del buscador de la página ("…?ocultos&campo=") o nil.
local function buscadorDe(html, url)
    local mejor, mejor_puntos
    for attrs, dentro in html:gmatch("<form([^>]*)>(.-)</form%s*>") do
        local metodo = (atributo(attrs, "method") or "get"):lower()
        if metodo == "get" then
            local campo, puntos, ocultos, n_texto = nil, 0, {}, 0
            for iattrs in dentro:gmatch("<input([^>]*)>") do
                local tipo = (atributo(iattrs, "type") or "text"):lower()
                local nombre = atributo(iattrs, "name")
                if nombre then
                    nombre = Limpiar.texto(nombre)
                    if tipo == "hidden" then
                        table.insert(ocultos, socket_url.escape(nombre) .. "=" ..
                            socket_url.escape(Limpiar.texto(atributo(iattrs, "value") or "")))
                    elseif tipo == "search" or tipo == "text" then
                        n_texto = n_texto + 1
                        if not campo then
                            campo = nombre
                            puntos = (tipo == "search" and 2 or 0) + (NOMBRES_BUSQUEDA[nombre:lower()] and 1 or 0)
                        end
                    end
                end
            end
            -- un solo campo de texto (los formularios de usuario/contraseña, registro… tienen más)
            if campo and n_texto == 1 and (not mejor or puntos > mejor_puntos) then
                local accion = Limpiar.texto(atributo(attrs, "action") or "")
                accion = accion ~= "" and socket_url.absolute(url, accion) or url
                accion = accion:gsub("#.*$", "")
                if accion:match("^https?://") then
                    table.insert(ocultos, socket_url.escape(campo) .. "=")
                    mejor = accion .. (accion:find("?", 1, true) and "&" or "?") .. table.concat(ocultos, "&")
                    mejor_puntos = puntos
                end
            end
        end
    end
    return mejor
end

--- Limpia el HTML de `url`. Devuelve cuerpo (fragmento HTML), titulo, imagenes ({ {url, alt}, … }).
function Limpiar.pagina(html, url, tipo, con_imagenes)
    local imagenes, vistas = {}, {}
    html = aUtf8(html, detectarCharset(html, tipo))
    -- nombres de etiqueta en minúsculas (los patrones siguientes los esperan así)
    html = html:gsub("<(/?)(%a[%w]*)", function(barra, nombre) return "<" .. barra .. nombre:lower() end)
    html = html:gsub("<!%-%-.-%-%->", "")
    html = html:gsub("<!%[CDATA%[.-%]%]>", "")
    local titulo = Limpiar.texto(html:match("<title[^>]*>(.-)</title>") or "")
    html = html:gsub("<head[%s>].-</head%s*>", "")
    local buscador = buscadorDe(html, url)   -- antes de quitar formularios y cabecera
    html = quitarVarias(html, QUITAR_SET)
    -- (<input>, <source>, <link>, <meta> los quita procesarEtiquetas, que respeta las comillas: Wikipedia mete en
    -- <meta data-mw="…"> HTML con ">" sin escapar y un "<meta[^>]*>" dejaba el resto como texto; 2026-12-01)

    -- contenido principal
    local cuerpo = bloqueMasLargo(html, "article")
    local con_articulo = cuerpo ~= nil and #Limpiar.texto(cuerpo) > 800
    if not con_articulo then
        cuerpo = bloqueMasLargo(html, "main")
        if not cuerpo or #Limpiar.texto(cuerpo) < 800 then
            cuerpo = html:match("<body[^>]*>(.*)</body") or html
        end
    end
    cuerpo = quitarVarias(cuerpo, { nav = true, aside = true, footer = true })
    -- índice propio de la página (Wikipedia: <div id="toc" class="toc">): el navegador tiene su índice (menú ☰)
    cuerpo = quitarDivs(cuerpo, '<div[^>]-%sid="toc"')
    cuerpo = quitarDivs(cuerpo, '<div[^>]-%sclass="toc[%s"]')
    if not con_articulo then cuerpo = quitar(cuerpo, "header") end

    -- etiquetas: lista blanca, enlaces absolutos, imágenes como texto
    cuerpo = procesarEtiquetas(cuerpo, function(barra, tag, attrs)
        if tag == "img" then
            local alt = Limpiar.texto(atributo(attrs, "alt") or "")
            if #alt >= 200 then alt = "" end
            local w, h = numero(atributo(attrs, "width")), numero(atributo(attrs, "height"))
            if (w and w < 24) or (h and h < 24) then return "" end   -- iconos, banderitas, píxeles espía
            if con_imagenes then
                -- carga diferida: la imagen buena suele ir en data-src (src = gif de relleno)
                local src = atributo(attrs, "data-src") or atributo(attrs, "data-lazy-src")
                    or atributo(attrs, "data-original") or atributo(attrs, "src")
                src = src and Limpiar.texto(src)
                if src and src ~= "" and not src:lower():match("^data:") then
                    local abs = socket_url.absolute(url, src)
                    if abs:match("^https?://") and #imagenes < Limpiar.MAX_IMAGENES then
                        if not vistas[abs] then
                            table.insert(imagenes, { url = abs, alt = alt })
                            vistas[abs] = #imagenes
                        end
                        return '<img src="i' .. vistas[abs] .. '" alt="' .. escapar(alt) .. '"/>'
                    end
                end
            end
            if alt ~= "" then return " <i>[" .. escapar(alt) .. "]</i> " end
            return ""
        end
        local id = (barra == "" and atributo(attrs, "id")) or nil
        local id_attr = id and (' id="' .. escapar(id) .. '"') or ""
        if TABLA[tag] then
            return TABLA[tag][barra == "" and 1 or 2]
        end
        if COMO_DIV[tag] then
            return barra == "" and ("<div" .. id_attr .. ">") or "</div>"
        end
        if not PERMITIDAS[tag] then
            return id and ('<span' .. id_attr .. '></span>') or ""
        end
        if barra == "/" then
            return VACIAS[tag] and "" or ("</" .. tag .. ">")
        end
        if tag == "a" then
            local href = atributo(attrs, "href")
            if href then
                href = Limpiar.texto(href)   -- &amp; → &
                if href:match("^#") then
                    return '<a href="' .. escapar(href) .. '"' .. id_attr .. ">"
                elseif not href:lower():match("^javascript:") then
                    local abs = socket_url.absolute(url, href)
                    return '<a href="' .. escapar(abs) .. '"' .. id_attr .. ">"
                end
            end
            return "<a" .. id_attr .. ">"
        end
        if VACIAS[tag] then return "<" .. tag .. "/>" end
        return "<" .. tag .. id_attr .. ">"
    end)
    -- espacios en blanco sobrantes
    cuerpo = cuerpo:gsub("[ \t\r]+\n", "\n"):gsub("\n\n\n+", "\n\n")
    cuerpo = cuerpo:gsub("<div>%s*</div>", ""):gsub("<p>%s*</p>", "")

    local aviso = ""
    if buscador then
        aviso = '<p><a href="' .. Limpiar.PREFIJO_BUSCADOR .. socket_url.escape(buscador) ..
            '"><b>Buscar en esta web…</b></a></p>'
    elseif #Limpiar.texto(cuerpo) < 300 then
        aviso = "<p><i>Esta página tiene muy poco texto legible. Puede que necesite JavaScript, que este navegador no ejecuta.</i></p>"
    end
    local host = url:match("^%a+://([^/]+)") or url
    return aviso .. cuerpo, (titulo ~= "" and titulo or host), imagenes
end

--- Cuerpo HTML con un texto plano (para respuestas text/plain).
function Limpiar.textoPlano(texto)
    return "<pre>" .. escapar(texto) .. "</pre>"
end

return Limpiar

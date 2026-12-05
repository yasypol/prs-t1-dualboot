--[[--
Vista del navegador (plugin "navegador", PRS-T1): monta el documento HTML que pinta MuPDF (HtmlBoxWidget).

  - CSS propio: márgenes a 0 (MuPDF pone márgenes de página por defecto), enlaces en negro y subrayados.
  - Fuente: Noto Serif con @font-face desde <DIR>/fuentes/ (copiada de KOReader por nav_datos.lua). Probado el
    2026-12-01: en esta compilación de MuPDF, `font-family` con un nombre ('Noto Serif', serif…) deja el texto
    EN BLANCO; @font-face con archivo sí funciona. Sin las fuentes, no se pone font-family (sale Nimbus/Times).
  - Base de recursos = <DIR> (/mnt/onboard/.navegador): imágenes como "pN/iK", fuentes como "fuentes/…".
  - Imágenes: <img src="iN"> se cambia por la imagen descargada con su tamaño en pt (en MuPDF, 1 pt = 1 px de
    pantalla aquí; si no, pinta las imágenes al 75 %), reducida si no cabe; las anchas, centradas en su línea.
    Las anchas van en bloque (ver abajo). Las que no están (aún) → [texto alternativo].
  - <br/> → "&nbsp;<div></div>" (MuPDF hace salto + línea vacía con <br/>; mismo arreglo que HtmlBoxWidget).
--]]--

local Limpiar = require("nav_limpiar")

local Vista = {}

local FUENTES = [[
@font-face { font-family: 'Lectura'; src: url('fuentes/NotoSerif-Regular.ttf'); }
@font-face { font-family: 'Lectura'; font-weight: bold; src: url('fuentes/NotoSerif-Bold.ttf'); }
@font-face { font-family: 'Lectura'; font-style: italic; src: url('fuentes/NotoSerif-Italic.ttf'); }
@font-face { font-family: 'Lectura'; font-weight: bold; font-style: italic; src: url('fuentes/NotoSerif-BoldItalic.ttf'); }
body { font-family: 'Lectura'; }
]]

local CSS = [[
@page { margin: 0; }
body { margin: 0; line-height: 1.3; }
h1 { font-size: 1.35em; margin: .2em 0 .4em 0; }
h2 { font-size: 1.2em; margin: .8em 0 .3em 0; }
h3, h4, h5, h6 { font-size: 1.05em; margin: .7em 0 .2em 0; }
p { margin: .35em 0; }
a, a[href] { color: black; text-decoration: underline; }
a.img { text-decoration: none; }
blockquote, dd { margin: .3em 1em; }
ol, ul { margin: .3em 0; padding: 0 0 0 1.4em; }
li { margin: .1em 0; }
pre { white-space: pre-wrap; font-size: .85em; }
.tabla { margin: .4em 0; font-size: .9em; }
.fila { margin: .15em 0; }
figcaption { font-size: .85em; text-align: center; }
.res { margin: 0 0 1em 0; }
.dom { font-size: .75em; }
.nota { font-size: .85em; }
]]

--- Documento completo para MuPDF.
-- cuerpo: fragmento HTML (de nav_limpiar / nav_buscar); imgs: { [n] = {archivo, w, h} } o nil;
-- cw, ch: tamaño del área de contenido en px; carpeta: prefijo de las imágenes ("p3/"); con_fuentes: @font-face.
-- Prefijo de los enlaces internos que llevan a una imagen (2026-12-05): mantener pulsada la imagen la abre a
-- pantalla completa. Es una dirección http inventada (.invalid no existe) para que MuPDF la trate como un enlace
-- normal y nav_app la intercepte antes de ir a la red.
Vista.PREFIJO_IMG = "https://navimg.invalid/"

--- Marca qué imágenes están dentro de un enlace de la página (no se pueden anidar enlaces).
-- Devuelve el cuerpo con las imágenes sueltas marcadas (" suelta") y { [href] = {n, …} } de las que van en enlaces.
local function situarImagenes(cuerpo)
    local partes, en_enlace, href, pos = {}, {}, nil, 1
    while true do
        local i, j = cuerpo:find("<[^>]*>", pos)
        if not i then break end
        local tag = cuerpo:sub(i, j)
        table.insert(partes, cuerpo:sub(pos, i - 1))
        if tag:match("^<a[%s>]") then
            href = (tag:match('href="([^"]*)"') or ""):gsub("&amp;", "&")
        elseif tag:match("^</a%s*>") then
            href = nil
        else
            local n = tag:match('^<img src="i(%d+)"')
            if n then
                if href then
                    en_enlace[href] = en_enlace[href] or {}
                    table.insert(en_enlace[href], tonumber(n))
                else
                    tag = tag:gsub("/>$", " suelta/>")
                end
            end
        end
        table.insert(partes, tag)
        pos = j + 1
    end
    table.insert(partes, cuerpo:sub(pos))
    return table.concat(partes), en_enlace
end

--- Devuelve el HTML y { [href] = {n, …} } (imágenes que van dentro de un enlace de la página).
function Vista.documento(cuerpo, titulo, imgs, cw, ch, carpeta, con_fuentes)
    imgs = imgs or {}
    local en_enlace
    cuerpo, en_enlace = situarImagenes(cuerpo)
    cuerpo = cuerpo:gsub('<img src="i(%d+)" alt="([^"]*)"( ?s?u?e?l?t?a?)/>', function(n, alt, suelta)
        local im = imgs[tonumber(n)]
        if not im then
            return alt ~= "" and (" <i>[" .. alt .. "]</i> ") or ""
        end
        local f = math.min(1, cw / im.w, (ch * 0.9) / im.h)
        local w, h = math.max(1, math.floor(im.w * f)), math.max(1, math.floor(im.h * f))
        local src = (carpeta or "") .. im.archivo
        local html
        if w >= 120 then
            -- en bloque: si no cabe en lo que queda de página, pasa entera a la siguiente. En línea, MuPDF la
            -- encoge hasta que quepa en el hueco (250×326 → 120×158; medido el 2026-12-01). Centrada a mano:
            -- MuPDF no centra un bloque con margin:auto.
            html = string.format('<img src="%s" style="display:block;width:%dpt;height:%dpt;margin:.5em 0 .5em %dpt"/>',
                src, w, h, math.floor((cw - w) / 2))
        else
            html = string.format('<img src="%s" style="width:%dpt;height:%dpt"/>', src, w, h)
        end
        if suelta ~= "" then
            html = '<a class="img" href="' .. Vista.PREFIJO_IMG .. n .. '">' .. html .. "</a>"
        end
        return html
    end)
    local html = '<html><head><meta charset="utf-8"/><title>' .. Limpiar.escapar(titulo or "") ..
        "</title><style>" .. (con_fuentes and FUENTES or "") .. CSS .. "</style></head><body>" .. cuerpo .. "</body></html>"
    html = html:gsub("%<br ?/?%>", "&nbsp;<div></div>")
    return html, en_enlace
end

--- Cuerpo de la página de inicio del navegador (favoritos + últimas visitadas).
function Vista.inicio(favoritos, historial)
    local e = Limpiar.escapar
    local p = {
        "<h1>Navegador</h1>",
        '<p class="nota">Toca la barra de arriba para <b>buscar</b> o escribir una <b>dirección</b>. ',
        "Pasa página con las teclas, deslizando o tocando el borde de la pantalla. ",
        "Mantén pulsado un enlace para ver más opciones, una imagen para verla en grande o una palabra para buscarla en el diccionario.</p>",
        "<h2>Favoritos</h2>",
    }
    if #favoritos == 0 then
        table.insert(p, '<p class="nota">Aún no hay favoritos (menú ☰ → Añadir a favoritos).</p>')
    else
        table.insert(p, "<ul>")
        for _, f in ipairs(favoritos) do
            table.insert(p, '<li><a href="' .. e(f.url) .. '">' .. e(f.titulo or f.url) .. "</a></li>")
        end
        table.insert(p, "</ul>")
    end
    if #historial > 0 then
        table.insert(p, "<h2>Visitadas hace poco</h2><ul>")
        for i = 1, math.min(10, #historial) do
            local h = historial[i]
            local dominio = h.url:match("^%a+://([^/]+)") or ""
            table.insert(p, '<li><a href="' .. e(h.url) .. '">' .. e(h.titulo or h.url) .. "</a>"
                .. ' <span class="dom">' .. e(dominio) .. "</span></li>")
        end
        table.insert(p, "</ul>")
    end
    return table.concat(p)
end

return Vista

--[[--
Búsqueda web del navegador (plugin "navegador", PRS-T1): DuckDuckGo en su versión HTML (sin JavaScript),
región España. Los resultados vienen en <a class="result__a" href="//duckduckgo.com/l/?uddg=URL&rut=…">;
la dirección real va codificada en "uddg". Los anuncios apuntan a duckduckgo.com/y.js y se quitan.
--]]--

local Limpiar = require("nav_limpiar")
local util = require("util")

local Buscar = {}

function Buscar.url(consulta)
    return "https://html.duckduckgo.com/html/?kl=es-es&q=" .. util.urlEncode(consulta)
end

local function urlReal(href)
    href = Limpiar.texto(href)                 -- &amp; → &
    local uddg = href:match("[?&]uddg=([^&]+)")
    if uddg then return util.urlDecode(uddg) end
    if href:match("^//") then return "https:" .. href end
    return href
end

--- Lista de resultados: { {titulo, url, resumen}, … }
function Buscar.resultados(html)
    local resumenes = {}
    for href, txt in html:gmatch('<a class="result__snippet" href="([^"]*)"[^>]*>(.-)</a>') do
        resumenes[urlReal(href)] = Limpiar.texto(txt)
    end
    local out, vistos = {}, {}
    for href, txt in html:gmatch('<a rel="nofollow" class="result__a" href="([^"]*)"[^>]*>(.-)</a>') do
        local url = urlReal(href)
        if url:match("^https?://") and not url:match("^https?://duckduckgo%.com/y%.js")
                and not vistos[url] then
            vistos[url] = true
            table.insert(out, { titulo = Limpiar.texto(txt), url = url, resumen = resumenes[url] })
        end
    end
    return out
end

--- Cuerpo HTML con los resultados de la búsqueda (nav_vista.lua le pone cabecera y estilo).
function Buscar.pagina(consulta, resultados)
    local e = Limpiar.escapar
    local partes = { "<h2>", e(consulta), "</h2>" }
    if #resultados == 0 then
        table.insert(partes, "<p>No hay resultados (o DuckDuckGo no ha respondido como se esperaba).</p>")
    end
    for _, r in ipairs(resultados) do
        local dominio = r.url:match("^%a+://([^/]+)") or ""
        table.insert(partes, '<div class="res"><a href="' .. e(r.url) .. '"><b>' .. e(r.titulo) .. "</b></a>"
            .. '<div class="dom">' .. e(dominio) .. "</div>"
            .. (r.resumen and r.resumen ~= "" and ("<div>" .. e(r.resumen) .. "</div>") or "") .. "</div>")
    end
    return table.concat(partes)
end

return Buscar

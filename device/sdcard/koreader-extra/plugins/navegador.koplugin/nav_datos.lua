--[[--
Datos del navegador (plugin "navegador", PRS-T1): ajustes, favoritos, historial y páginas guardadas.

Todo en settings/navegador.lua. Cada página descargada vive en su carpeta /mnt/onboard/.navegador/pN/
(pagina.html = cuerpo limpio; iN = imágenes; imagenes.txt = las ya descargadas). Las carpetas rotan (máx. 30).
--]]--

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local Datos = {
    DIR = "/mnt/onboard/.navegador",
    MAX_PAGINAS = 30,
    MAX_HISTORIAL = 50,
    LETRA_DEFECTO = 22,
    FUENTES = { "NotoSerif-Regular.ttf", "NotoSerif-Bold.ttf", "NotoSerif-Italic.ttf", "NotoSerif-BoldItalic.ttf" },
}

local FAVORITOS_INICIALES = {
    { titulo = "Wikipedia en español", url = "https://es.m.wikipedia.org/" },
    { titulo = "Diccionario de la RAE", url = "https://dle.rae.es/" },
    { titulo = "Proyecto Gutenberg (libros gratis)", url = "https://www.gutenberg.org/ebooks/search/?query=&languages=es" },
    { titulo = "Noticias (texto) — 68k.news", url = "http://68k.news/" },
}

local settings

function Datos.s()
    if not settings then
        settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/navegador.lua")
        if settings:hasNot("favoritos") then
            settings:saveSetting("favoritos", util.tableDeepCopy(FAVORITOS_INICIALES))
        end
    end
    return settings
end

function Datos.leer(clave, defecto)
    local v = Datos.s():readSetting(clave)
    if v == nil then return defecto end
    return v
end

function Datos.guardar(clave, valor)
    Datos.s():saveSetting(clave, valor)
    Datos.s():flush()
end

-- Ajustes de lectura
function Datos.letra() return Datos.leer("letra", Datos.LETRA_DEFECTO) end
function Datos.conImagenes() return Datos.leer("imagenes", true) end

--- Copia (una vez) Noto Serif de KOReader a <DIR>/fuentes/ para el @font-face de nav_vista.lua.
-- Devuelve true si están todas.
function Datos.prepararFuentes()
    if Datos._fuentes ~= nil then return Datos._fuentes end
    local dir = Datos.DIR .. "/fuentes"
    util.makePath(dir)
    local ok = true
    for _, nombre in ipairs(Datos.FUENTES) do
        local destino = dir .. "/" .. nombre
        if lfs.attributes(destino, "mode") ~= "file" then
            local origen = io.open("fonts/noto/" .. nombre, "rb")   -- relativo a la carpeta de KOReader
            local datos = origen and origen:read("*a")
            if origen then origen:close() end
            local f = datos and io.open(destino .. ".tmp", "wb")
            if f then
                f:write(datos)
                f:close()
                os.rename(destino .. ".tmp", destino)
            end
        end
        if lfs.attributes(destino, "mode") ~= "file" then ok = false end
    end
    Datos._fuentes = ok
    return ok
end

------------------------------------------------------------------------------------------------
-- Favoritos e historial

function Datos.favoritos() return Datos.leer("favoritos", {}) end
function Datos.historial() return Datos.leer("historial", {}) end

function Datos.esFavorito(url)
    for i, f in ipairs(Datos.favoritos()) do
        if f.url == url then return i end
    end
end

function Datos.anadirFavorito(url, titulo)
    if not url or Datos.esFavorito(url) then return false end
    local favs = Datos.favoritos()
    table.insert(favs, { titulo = titulo or url, url = url })
    Datos.guardar("favoritos", favs)
    return true
end

function Datos.quitarFavorito(i)
    local favs = Datos.favoritos()
    table.remove(favs, i)
    Datos.guardar("favoritos", favs)
end

function Datos.anadirHistorial(url, titulo)
    local hist = Datos.historial()
    for i = #hist, 1, -1 do
        if hist[i].url == url then table.remove(hist, i) end
    end
    table.insert(hist, 1, { url = url, titulo = titulo, hora = os.time() })
    while #hist > Datos.MAX_HISTORIAL do table.remove(hist) end
    Datos.guardar("historial", hist)
end

function Datos.borrarHistorial()
    Datos.guardar("historial", {})
end

------------------------------------------------------------------------------------------------
-- Páginas guardadas

--- Carpeta para la próxima página (rota entre p1…p30). La vacía el subproceso que descarga.
function Datos.nuevaCarpeta()
    local n = (Datos.leer("indice", 0)) % Datos.MAX_PAGINAS + 1
    Datos.s():saveSetting("indice", n)
    local paginas = Datos.leer("paginas", {})
    local dir = Datos.DIR .. "/p" .. n
    paginas[dir] = nil                  -- deja de valer hasta que se registre la nueva
    Datos.guardar("paginas", paginas)
    return dir
end

--- info = { url, titulo, consulta, imagenes = { {url, alt}, … } }
function Datos.registrarPagina(dir, info)
    local paginas = Datos.leer("paginas", {})
    paginas[dir] = info
    Datos.guardar("paginas", paginas)
end

--- Información de la página guardada en `dir` si sigue siendo la de `url` y su archivo existe.
function Datos.pagina(dir, url)
    if not dir then return nil end
    local info = Datos.leer("paginas", {})[dir]
    if info and (not url or info.url == url) and lfs.attributes(dir .. "/pagina.html", "mode") == "file" then
        return info
    end
end

--- Una vez: quita las páginas de la versión anterior (pagina-N.html abiertas en el lector, con sus .sdr)
-- y sus entradas del historial de lectura de KOReader.
function Datos.migrar()
    if Datos.leer("version_datos", 1) >= 2 then return end
    local ffiutil = require("ffi/util")
    if lfs.attributes(Datos.DIR, "mode") == "directory" then
        for f in lfs.dir(Datos.DIR) do
            local ruta = Datos.DIR .. "/" .. f
            if f:match("^pagina%-%d+%.html$") then
                os.remove(ruta)
            elseif f:match("^pagina%-%d+%.sdr$") then
                ffiutil.purgeDir(ruta)
            end
        end
    end
    pcall(function()
        local ReadHistory = require("readhistory")
        local quitar = {}
        for _, item in ipairs(ReadHistory.hist or {}) do
            if item.file and item.file:find("/%.navegador/") then table.insert(quitar, item.file) end
        end
        for _, file in ipairs(quitar) do ReadHistory:removeItemByPath(file) end
    end)
    local s = Datos.s()
    s:delSetting("paginas")
    s:delSetting("indice")
    Datos.guardar("version_datos", 2)
end

return Datos

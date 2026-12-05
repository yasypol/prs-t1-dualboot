--[[--
Imágenes del navegador (plugin "navegador", PRS-T1).

Se descargan DESPUÉS de mostrar el texto, en un subproceso (Imagenes.descargar), una a una:
  - se decodifican con MuPDF (JPEG, PNG, GIF y WebP, probado en el T1 el 2026-12-01) para saber su tamaño;
  - las de más de MAX_LADO px por un lado se reducen y se guardan en gris como PNG (una foto de 2592×3888
    sin reducir no salía en la página y tarda ~2,2 s en decodificarse a 160 MHz);
  - las demás se guardan tal cual.
En la carpeta de la página: iN (o iN.png), imagenes.txt ("N<TAB>archivo<TAB>ancho<TAB>alto" por imagen lista),
intentos (un "." por imagen ya intentada) e imagenes.fin cuando han terminado todas.
2026-12-05: se bajan con PARALELO subprocesos a la vez (imágenes alternas). Medido en el T1 (Wikipedia "Cartago",
13 miniaturas): ~0,45 s por imagen casi todo en abrir la conexión TLS ⇒ 7,3 s en serie; decodificar 0,6 s en total.
--]]--

local lfs = require("libs/libkoreader-lfs")

local Imagenes = {
    PARALELO = 4,   -- Cartago (13 miniaturas): 1 → 6,8 s; 3 → 4,8 s; 5 → 3,0 s (T1, 2026-12-05)
    MAX_LADO = 1000,
    MAX_BYTES = 6 * 1024 * 1024,
    ACCEPT = "image/webp,image/png,image/jpeg,image/gif,image/*;q=0.8,*/*;q=0.5",
}

local function escribir(ruta, datos, modo)
    local f = io.open(ruta, modo or "wb")
    if not f then return false end
    f:write(datos)
    f:close()
    return true
end

--- Imágenes ya descargadas de `dir`: { [n] = {archivo, w, h} }, terminado (bool)
function Imagenes.leer(dir)
    local lista = {}
    local f = io.open(dir .. "/imagenes.txt", "rb")
    if f then
        for linea in f:lines() do
            local n, archivo, w, h = linea:match("^(%d+)\t([^\t]+)\t(%d+)\t(%d+)")
            if n then lista[tonumber(n)] = { archivo = archivo, w = tonumber(w), h = tonumber(h) } end
        end
        f:close()
    end
    return lista, lfs.attributes(dir .. "/imagenes.fin", "mode") == "file"
end

--- Progreso de la descarga: imágenes ya intentadas (o nil)
function Imagenes.progreso(dir)
    return lfs.attributes(dir .. "/intentos", "size")
end

local function formatoDirecto(datos)
    return datos:sub(1, 2) == "\255\216"              -- JPEG
        or datos:sub(1, 8) == "\137PNG\r\n\26\n"       -- PNG
        or datos:sub(1, 4) == "GIF8"                   -- GIF
        or (datos:sub(1, 4) == "RIFF" and datos:sub(9, 12) == "WEBP")
end

--- Guarda la imagen n (datos ya descargados). Devuelve archivo, w, h o nil.
function Imagenes.guardar(dir, n, datos)
    local Mupdf = require("ffi/mupdf")
    local ok, bb = pcall(Mupdf.renderImage, datos, #datos)
    if not ok or not bb then return nil end
    local w, h = bb:getWidth(), bb:getHeight()
    if w < 24 or h < 24 then bb:free() return nil end
    local archivo = "i" .. n
    if w <= Imagenes.MAX_LADO and h <= Imagenes.MAX_LADO and formatoDirecto(datos) then
        bb:free()
        if not escribir(dir .. "/" .. archivo, datos) then return nil end
        return archivo, w, h
    end
    -- reducir (lado mayor 800 px, bastante para 600×800) y pasar a gris
    local Blitbuffer = require("ffi/blitbuffer")
    local f = math.min(1, 800 / math.max(w, h))
    local nw, nh = math.max(1, math.floor(w * f)), math.max(1, math.floor(h * f))
    local ok2, red = pcall(Mupdf.scaleBlitBuffer, bb, nw, nh)
    if not ok2 or not red then bb:free() return nil end
    local gris = Blitbuffer.new(nw, nh, Blitbuffer.TYPE_BB8)
    gris:fill(Blitbuffer.COLOR_WHITE)
    local t = red:getType()
    if t == Blitbuffer.TYPE_BB8A or t == Blitbuffer.TYPE_BBRGB32 then
        gris:alphablitFrom(red, 0, 0, 0, 0, nw, nh)   -- transparencia sobre blanco
    else
        gris:blitFrom(red, 0, 0, 0, 0, nw, nh)
    end
    archivo = archivo .. ".png"
    local ok3 = pcall(gris.writePNG, gris, dir .. "/" .. archivo)
    if red ~= bb then red:free() end
    bb:free()
    gris:free()
    if not ok3 then return nil end
    return archivo, nw, nh
end

-- Turno para decodificar: las descargas van en paralelo, pero decodificar una foto grande ocupa ~30 MB y varias a la
-- vez podrían dejar sin memoria al T1 (256 MB; el OOM ya mató KOReader una vez, 2026-12-05). mkdir es atómico.
-- Si un proceso muere con el turno cogido (al salir de la página se matan), los demás esperan como mucho 8 s.
local function conTurno(dir, fn)
    local cerrojo = dir .. "/turno"
    local ffiutil = require("ffi/util")
    for _ = 1, 160 do
        if lfs.mkdir(cerrojo) then break end
        ffiutil.usleep(50000)
    end
    local r = { pcall(fn) }
    lfs.rmdir(cerrojo)
    if r[1] then return unpack(r, 2) end
end

--- Antes de lanzar los subprocesos: el contador de intentos empieza en las que ya están.
function Imagenes.preparar(dir)
    lfs.rmdir(dir .. "/turno")
    local n = 0
    for _ in pairs(Imagenes.leer(dir)) do n = n + 1 end
    escribir(dir .. "/intentos", string.rep(".", n))
end

--- Cuando han acabado todos los subprocesos.
function Imagenes.terminar(dir)
    escribir(dir .. "/imagenes.fin", "")
end

--- (En un subproceso) descarga las imágenes `lista` ({ {url, alt}, … }) en `dir`: la parte `parte` de `partes`
-- (imágenes parte, parte+partes, …). Salta las que ya estén. Varios a la vez escriben en imagenes.txt e intentos
-- añadiendo líneas cortas (O_APPEND: no se mezclan).
function Imagenes.descargar(dir, lista, referer, parte, partes)
    parte, partes = parte or 1, partes or 1
    local Red = require("nav_red")
    local hechas = Imagenes.leer(dir)
    for n, im in ipairs(lista) do
        if (n - 1) % partes == parte - 1 and not hechas[n] then
            local res = Red.descargar(im.url, { accept = Imagenes.ACCEPT, max = Imagenes.MAX_BYTES,
                timeout = 10, timeout_total = 30, referer = referer })
            if res and res.body and #res.body > 0 and not res.tipo:find("html") then
                local archivo, w, h = conTurno(dir, function() return Imagenes.guardar(dir, n, res.body) end)
                if archivo then
                    escribir(dir .. "/imagenes.txt", n .. "\t" .. archivo .. "\t" .. w .. "\t" .. h .. "\n", "ab")
                end
            end
            escribir(dir .. "/intentos", ".", "ab")
            collectgarbage()
        end
    end
end

return Imagenes

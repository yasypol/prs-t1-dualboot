--[[--
Carátulas para la vista de Música y audiolibros (plugin "inicio", PRS-T1).

Orden de búsqueda para una carpeta:
  1. imagen en la carpeta: cover/folder/front/album (.jpg/.jpeg/.png), sin distinguir mayúsculas
  2. carátula incrustada (marco ID3v2.3/2.4 "APIC") del primer MP3; se guarda en
     <datos de KOReader>/cache/musica-portadas/<md5 de la ruta>.<jpg|png> para no volver a leerla
Sin carátula: nil (la vista pinta un recuadro con el nombre).
--]]--

local DataStorage = require("datastorage")
local bit = require("bit")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local Audio = {}

local CACHE = DataStorage:getDataDir() .. "/cache/musica-portadas"
local MAX_TAG = 4 * 1024 * 1024
local NOMBRES = { cover = true, folder = true, front = true, album = true, albumart = true }

local sin_caratula = {}   -- en memoria: carpetas ya miradas sin carátula

local function u32(s, i)
    return s:byte(i) * 16777216 + s:byte(i + 1) * 65536 + s:byte(i + 2) * 256 + s:byte(i + 3)
end

local function syncsafe(s, i)
    return bit.band(s:byte(i), 0x7f) * 2097152 + bit.band(s:byte(i + 1), 0x7f) * 16384
        + bit.band(s:byte(i + 2), 0x7f) * 128 + bit.band(s:byte(i + 3), 0x7f)
end

--- Imagen del marco APIC de un MP3: devuelve datos, extensión (o nil).
function Audio.apic(mp3)
    local f = io.open(mp3, "rb")
    if not f then return nil end
    local h = f:read(10)
    if not h or #h < 10 or h:sub(1, 3) ~= "ID3" then f:close() return nil end
    local ver, flags = h:byte(4), h:byte(6)
    if ver ~= 3 and ver ~= 4 then f:close() return nil end      -- ID3v2.2 ("PIC") no se trata
    if bit.band(flags, 0x80) ~= 0 then f:close() return nil end  -- "unsynchronisation": raro, no se trata
    local size = math.min(syncsafe(h, 7), MAX_TAG)
    local tag = f:read(size)
    f:close()
    if not tag then return nil end
    local pos = 1
    if bit.band(flags, 0x40) ~= 0 then                          -- cabecera extendida
        pos = pos + ((ver == 4) and syncsafe(tag, 1) or (u32(tag, 1) + 4))
    end
    while pos + 10 <= #tag do
        local id = tag:sub(pos, pos + 3)
        if id:byte(1) == 0 then break end
        local fsize = (ver == 4) and syncsafe(tag, pos + 4) or u32(tag, pos + 4)
        if fsize <= 0 or pos + 9 + fsize > #tag then break end
        if id == "APIC" then
            local d = tag:sub(pos + 10, pos + 9 + fsize)
            local enc = d:byte(1)
            local mime_fin = d:find("\0", 2, true)
            if not mime_fin then return nil end
            local mime = d:sub(2, mime_fin - 1):lower()
            local p = mime_fin + 2                                -- salta el tipo de imagen (1 byte)
            if enc == 1 or enc == 2 then                          -- descripción UTF-16: termina en \0\0
                local q = p
                while q < #d and d:sub(q, q + 1) ~= "\0\0" do q = q + 2 end
                p = q + 2
            else
                local q = d:find("\0", p, true)
                p = (q or p) + 1
            end
            local datos = d:sub(p)
            if #datos < 100 then return nil end
            local ext = (mime:find("png") or datos:sub(2, 4) == "PNG") and "png" or "jpg"
            return datos, ext
        end
        pos = pos + 10 + fsize
    end
    return nil
end

local function imagenEnCarpeta(dir)
    local ok, iter, obj = pcall(lfs.dir, dir)
    if not ok then return nil end
    local otra
    for e in iter, obj do
        local base, ext = e:lower():match("^(.-)%.(%a+)$")
        if base and (ext == "jpg" or ext == "jpeg" or ext == "png") then
            if NOMBRES[base] then return dir .. "/" .. e end
            otra = otra or (dir .. "/" .. e)
        end
    end
    return otra
end

--- Carátula (ruta de imagen) para una carpeta de música o audiolibro, o nil.
-- primer_mp3: ruta del primer MP3 de la carpeta (para la carátula incrustada).
function Audio.caratula(dir, primer_mp3)
    local img = imagenEnCarpeta(dir)
    if img then return img end
    if not primer_mp3 or sin_caratula[dir] then return nil end
    local okh, sha2 = pcall(require, "ffi/sha2")
    local clave = (okh and sha2.md5) and sha2.md5(dir) or dir:gsub("[^%w]", "_")
    for _, ext in ipairs({ "jpg", "png" }) do
        local p = CACHE .. "/" .. clave .. "." .. ext
        if lfs.attributes(p, "mode") == "file" then return p end
    end
    local ok, datos, ext = pcall(Audio.apic, primer_mp3)
    if not ok then
        logger.warn("Inicio: error leyendo ID3 de", primer_mp3, datos)
        datos = nil
    end
    if not datos then
        sin_caratula[dir] = true
        return nil
    end
    util.makePath(CACHE)
    local p = CACHE .. "/" .. clave .. "." .. ext
    local f = io.open(p, "wb")
    if not f then return nil end
    f:write(datos)
    f:close()
    return p
end

--- Título de un MP3 (marco ID3v2.3/2.4 "TIT2"), o nil. Lee solo las cabeceras de los marcos y salta el resto
-- (la carátula puede ocupar cientos de KB). 2026-12-05, para la lista de capítulos/pistas.
local function aUtf8Latin1(s)
    return (s:gsub("[\128-\255]", function(c)
        local b = c:byte()
        return string.char(0xC0 + math.floor(b / 64), 0x80 + b % 64)
    end))
end

local function utf16(s, be)
    local out = {}
    for i = 1, #s - 1, 2 do
        local a, b = s:byte(i), s:byte(i + 1)
        local cp = be and (a * 256 + b) or (b * 256 + a)
        if cp == 0 then break end
        if cp < 0x80 then out[#out + 1] = string.char(cp)
        elseif cp < 0x800 then out[#out + 1] = string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
        else out[#out + 1] = string.char(0xE0 + math.floor(cp / 4096), 0x80 + math.floor(cp / 64) % 64, 0x80 + cp % 64) end
    end
    return table.concat(out)
end

function Audio.titulo(mp3)
    local f = io.open(mp3, "rb")
    if not f then return nil end
    local h = f:read(10)
    if not h or #h < 10 or h:sub(1, 3) ~= "ID3" then f:close() return nil end
    local ver, flags = h:byte(4), h:byte(6)
    if (ver ~= 3 and ver ~= 4) or bit.band(flags, 0x80) ~= 0 then f:close() return nil end
    local fin = 10 + syncsafe(h, 7)
    if bit.band(flags, 0x40) ~= 0 then
        local e = f:read(4)
        if not e or #e < 4 then f:close() return nil end
        f:seek("set", 10 + ((ver == 4) and syncsafe(e, 1) or (u32(e, 1) + 4)))
    end
    local titulo
    for _ = 1, 64 do
        local pos = f:seek()
        if pos + 10 > fin then break end
        local fh = f:read(10)
        if not fh or #fh < 10 or fh:byte(1) == 0 then break end
        local id = fh:sub(1, 4)
        local fsize = (ver == 4) and syncsafe(fh, 5) or u32(fh, 5)
        if fsize <= 0 or pos + 10 + fsize > fin then break end
        if id == "TIT2" then
            local d = f:read(math.min(fsize, 1024)) or ""
            local enc, txt = d:byte(1), d:sub(2)
            if enc == 0 then titulo = aUtf8Latin1((txt:gsub("%z.*$", "")))
            elseif enc == 1 then
                if txt:sub(1, 2) == "\254\255" then titulo = utf16(txt:sub(3), true)
                else titulo = utf16(txt:sub(1, 2) == "\255\254" and txt:sub(3) or txt, false) end
            elseif enc == 2 then titulo = utf16(txt, true)
            else titulo = (txt:gsub("%z.*$", "")) end
            break
        end
        f:seek("cur", fsize)
    end
    f:close()
    if titulo then titulo = titulo:gsub("^%s+", ""):gsub("%s+$", "") end
    return (titulo and titulo ~= "") and titulo or nil
end

return Audio

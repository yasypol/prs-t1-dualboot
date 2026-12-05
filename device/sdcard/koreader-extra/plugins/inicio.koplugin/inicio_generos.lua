--[[--
Colecciones por género (plugin "inicio", PRS-T1, 2026-12-05).

Crea y mantiene colecciones de KOReader a partir de las etiquetas de Calibre de los libros enviados por Calibre
(<inbox_dir>/.metadata.calibre), más una de los libros con 5 estrellas (campo "rating" = 10; se guarda gracias al
parche de plugins/calibre.koplugin/metadata.lua del 2026-12-05).

- Solo toca las colecciones que ha creado él (lista en G_reader_settings "inicio_cols_genero"). Si ya existe una
  colección del usuario con el mismo nombre, no la toca.
- Cada actualización rehace su contenido (ordenado por título) y quita las que se quedan vacías.
- Se actualiza sola al abrir Colecciones si .metadata.calibre ha cambiado (llegan libros o metadatos de Calibre),
  y a mano desde la tecla MENU de Colecciones.
Las etiquetas de Calibre se unificaron el 2026-12-05 (investigacion/calibre-etiquetas/mapa.py); aquí se aceptan
también las variantes antiguas por si llega algún libro nuevo con etiquetas sin unificar.
--]]--

local ReadCollection = require("readcollection")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local sort = require("sort")
local Buscar = require("inicio_buscar")

local G = {}

G.ESTRELLAS = "★ 5 estrellas"

-- colección -> etiquetas de Calibre (canónicas) que entran en ella
G.COLECCIONES = {
    { "Intriga y novela negra", { "Intriga", "Policíaca", "Espionaje" } },
    { "Histórica",              { "Histórica" } },
    { "Fantasía",               { "Fantasía" } },
    { "Ciencia ficción",        { "Ciencia ficción" } },
    { "Romántica",              { "Romántica" } },
    { "Relatos y cuentos",      { "Relatos" } },
    { "Aventuras",              { "Aventuras" } },
    { "Juvenil e infantil",     { "Juvenil e infantil" } },
    { "Terror",                 { "Terror" } },
    { "Ensayo y divulgación",   { "Divulgación", "Ensayo", "Historia", "Arte", "Autoayuda" } },
    { "Clásicos",               { "Clásicos" } },
}

-- variantes antiguas -> etiqueta canónica (solo las de géneros que usan las colecciones; de mapa.py)
local VARIANTES = {
    ["Intriga"] = { "Intrega", "Intriga-Thriller", "Thriller", "Misterio y suspense" },
    ["Policíaca"] = { "Policial", "Policiaco", "Policíaco", "Policíaco.", "Policiaca", "novela negra" },
    ["Histórica"] = { "Histórico", "novela histórica", "Historical", "Hitórico", "Ficción histórica",
                      "Histórico - Investigación", "prose_history" },
    ["Ciencia ficción"] = { "Ciencia-Ficción" },
    ["Fantasía"] = { "Fantástico", "Fantastico", "Fantástica", "Fantasy", "Fantasía Épica", "Fantasía Epica" },
    ["Romántica"] = { "Romántico", "Romance", "Sentimental", "Women" },
    ["Relatos"] = { "Relato", "Cuento", "Cuentos", "Cuento gentileza de El Trauko" },
    ["Juvenil e infantil"] = { "Juvenil", "infantil", "Infantil y juvenil" },
    ["Divulgación"] = { "divulgación científica", "Ciencias exactas", "Ciencias naturales", "Ciencias sociales",
                        "Tecnología", "Biotecnologia", "No Ficción", "Didáctico" },
    ["Ensayo"] = { "Filosofía", "Política", "Democracia", "Estado", "Monarquía", "Maquiavelismo", "Maquiavélico",
                   "Estrategia", "Psicología" },
    ["Historia"] = { "Crónica", "Memorias", "Conquista", "Conquista Española", "Nueva España", "Nuevo Mundo",
                     "América" },
    ["Clásicos"] = { "Clásico", "Classics", "antique" },
    ["Arte"] = { "Artistas" },
}

-- etiqueta normalizada (minúsculas, sin acentos) -> lista de colecciones
local por_etiqueta
local function indice()
    if por_etiqueta then return por_etiqueta end
    por_etiqueta = {}
    local function poner(tag, coleccion)
        local k = Buscar.normalizar(tag)
        por_etiqueta[k] = por_etiqueta[k] or {}
        por_etiqueta[k][coleccion] = true
    end
    for _, def in ipairs(G.COLECCIONES) do
        for _, canon in ipairs(def[2]) do
            poner(canon, def[1])
            for _, v in ipairs(VARIANTES[canon] or {}) do poner(v, def[1]) end
        end
    end
    return por_etiqueta
end

local function rutaMetadatos()
    local inbox = G_reader_settings:readSetting("inbox_dir")
    if not inbox then return end
    return inbox, inbox .. "/.metadata.calibre"
end

--- ¿Ha cambiado .metadata.calibre desde la última actualización?
function G.pendiente()
    local _, path = rutaMetadatos()
    local mtime = path and lfs.attributes(path, "modification")
    return mtime ~= nil and mtime ~= G_reader_settings:readSetting("inicio_cols_genero_mtime")
end

--- Rehace las colecciones por género. Devuelve un resumen {creadas, total_libros, saltadas = {nombres}} o nil, error.
function G.actualizar()
    local inbox, path = rutaMetadatos()
    if not path then return nil, "No hay carpeta de Calibre configurada." end
    local mtime = lfs.attributes(path, "modification")
    local f = mtime and io.open(path, "rb")
    if not f then return nil, "No hay datos de Calibre en el lector." end
    local texto = f:read("*a")
    f:close()
    local ok, libros = pcall(require("rapidjson").decode, texto)
    if not ok or type(libros) ~= "table" then
        logger.warn("Inicio/géneros: no se pudo leer", path, libros)
        return nil, "No se pudieron leer los datos de Calibre."
    end

    -- 1. qué libros van en cada colección
    local idx = indice()
    local contenido = {}   -- nombre -> lista de {file, attr, titulo}
    for _, b in ipairs(libros) do
        if type(b) == "table" and type(b.lpath) == "string" then
            local destino = {}
            if type(b.tags) == "table" then
                for _, t in ipairs(b.tags) do
                    for c in pairs(idx[Buscar.normalizar(t)] or {}) do destino[c] = true end
                end
            end
            if tonumber(b.rating) == 10 then destino[G.ESTRELLAS] = true end
            if next(destino) then
                local file = ffiUtil.realpath(inbox .. "/" .. b.lpath)
                local attr = file and lfs.attributes(file)
                if attr and attr.mode == "file" then
                    local titulo = type(b.title) == "string" and b.title or file:gsub(".*/", "")
                    for c in pairs(destino) do
                        contenido[c] = contenido[c] or {}
                        table.insert(contenido[c], { file = file, attr = attr, titulo = titulo })
                    end
                end
            end
        end
    end

    -- 2. aplicarlas (solo las nuestras)
    pcall(ReadCollection._read, ReadCollection)
    local nuestras = {}
    for _, n in ipairs(G_reader_settings:readSetting("inicio_cols_genero") or {}) do nuestras[n] = true end
    local nombres = {}
    for _, def in ipairs(G.COLECCIONES) do table.insert(nombres, def[1]) end
    table.insert(nombres, G.ESTRELLAS)

    local cambiadas, lista, saltadas, total = {}, {}, {}, 0
    local cmp = sort.natsort_cmp()
    for _, nombre in ipairs(nombres) do
        local items = contenido[nombre]
        local existe = ReadCollection.coll[nombre] ~= nil
        if existe and not nuestras[nombre] then
            table.insert(saltadas, nombre)          -- colección del usuario con el mismo nombre
        elseif items and #items > 0 then
            if not existe then ReadCollection:addCollection(nombre) end
            table.sort(items, function(a, b) return cmp(a.titulo, b.titulo) end)
            local coll = {}
            for i, it in ipairs(items) do
                coll[it.file] = { file = it.file, text = it.file:gsub(".*/", ""), order = i, attr = it.attr }
            end
            ReadCollection.coll[nombre] = coll
            cambiadas[nombre] = true
            table.insert(lista, nombre)
            total = total + #items
        elseif existe then
            ReadCollection:removeCollection(nombre)   -- nuestra y ya vacía
        end
    end
    ReadCollection:write(cambiadas)
    G_reader_settings:saveSetting("inicio_cols_genero", lista)
    G_reader_settings:saveSetting("inicio_cols_genero_mtime", mtime)
    logger.info("Inicio/géneros:", #lista, "colecciones,", total, "entradas; saltadas:", #saltadas)
    return { creadas = #lista, total = total, saltadas = saltadas }
end

return G

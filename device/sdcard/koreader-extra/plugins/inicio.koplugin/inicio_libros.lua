--[[--
Datos de libros para el plugin "inicio": historial, metadatos, progreso, estado y portadas.

Reutiliza KOReader v2026.07.1:
  - ReadHistory.hist (más reciente primero), BookList.getBookInfo / getBookStatus (frontend/ui/widget/booklist.lua)
  - ui.bookinfo:getDocProps(file, nil, true) (título y autores sin abrir el libro)
  - BookInfoManager:getBookInfo(file, true) del plugin de portadas activo (Project: Title o Cover browser):
    portada ya extraída en su caché SQLite. Si no hay, ui.bookinfo:getCoverImage() (abre el libro: solo para
    el libro actual).
--]]--

local BookList = require("ui/widget/booklist")
local DocumentRegistry = require("document/documentregistry")
local ReadHistory = require("readhistory")
local RenderImage = require("ui/renderimage")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local sort = require("sort")

local Libros = {}

-- Volver de un libro con Atrás (2026-12-04, parche koreader-extra/patches/2-t1-atras-libro.lua):
-- Libros.origen = { file = <libro abierto>, vistas = { {tipo, params, estado}, … } } lo rellenan las vistas al abrir un
-- libro (de abajo arriba: p. ej. colecciones → biblioteca de una colección; vacío = desde Inicio).
-- Libros.volver_a_origen = true lo pone el parche; main.lua rehace entonces esas vistas encima de Inicio.
Libros.origen = nil
Libros.volver_a_origen = nil

local function bookInfoManager()
    local ok, m = pcall(require, "bookinfomanager")
    if ok and type(m) == "table" and m.getBookInfo then return m end
    return nil
end

-- Las páginas del navegador (/mnt/onboard/.navegador/) no son libros: fuera de "actual" y "recientes"
local function existe(file)
    return file and not file:find("/%.navegador/") and lfs.attributes(file, "mode") == "file"
end

--- Últimos libros del historial que siguen existiendo (el más reciente primero).
function Libros.recientes(n)
    local out = {}
    for _, item in ipairs(ReadHistory.hist or {}) do
        if existe(item.file) then
            table.insert(out, item.file)
            if #out >= n then break end
        end
    end
    return out
end

--- Libro actual: el último abierto (lastfile) o, si no existe, el primero del historial.
function Libros.actual()
    local last = G_reader_settings:readSetting("lastfile")
    if existe(last) then return last end
    return Libros.recientes(1)[1]
end

--- Título, autores, progreso (0..1), páginas y estado de un libro.
function Libros.info(ui, file)
    local info = { file = file }
    local ok, props = pcall(ui.bookinfo.getDocProps, ui.bookinfo, file, nil, true)
    if ok and props then
        info.title = props.display_title or props.title
        if props.authors then info.authors = tostring(props.authors):gsub("\n", ", ") end
        info.series = props.series
    end
    local dc = Libros.datosCalibre(file)
    if dc then
        info.title = dc.title or info.title
        if dc.autores then info.authors = table.concat(dc.autores, ", ") end
        info.series = dc.series or info.series
    end
    if not info.title or info.title == "" then
        info.title = file:match("([^/]+)%.[^./]+$") or file
    end
    local bi = BookList.getBookInfo(file)
    info.percent = bi.percent_finished
    info.pages = bi.pages
    info.status = BookList.getBookStatus(file)
    return info
end

local function partirAutores(texto)
    local out = {}
    for a in tostring(texto or ""):gmatch("[^\n]+") do
        a = a:gsub("^%s+", ""):gsub("%s+$", "")
        if a ~= "" then table.insert(out, a) end
    end
    return out
end

-- Datos de Calibre (2026-12-03): los libros enviados por Calibre tienen sus metadatos (los de la biblioteca de
-- Calibre, al día si Calibre está en "gestión automática de metadatos") en <inbox_dir>/.metadata.calibre (JSON,
-- lista de libros con lpath relativo a inbox_dir; lo escribe plugins/calibre.koplugin/metadata.lua). Se lee
-- una vez y se vuelve a leer solo si cambia la fecha del fichero.
local cal = { path = nil, mtime = nil, por_fichero = {} }

local function cadena(v)
    return (type(v) == "string" and v ~= "") and v or nil
end

function Libros.datosCalibre(file)
    local inbox = G_reader_settings:readSetting("inbox_dir")
    if not inbox or file:sub(1, #inbox + 1) ~= inbox .. "/" then return nil end
    local path = inbox .. "/.metadata.calibre"
    local mtime = lfs.attributes(path, "modification")
    if not mtime then return nil end
    if cal.path ~= path or cal.mtime ~= mtime then
        cal.path, cal.mtime, cal.por_fichero = path, mtime, {}
        local f = io.open(path, "rb")
        local texto = f and f:read("*a")
        if f then f:close() end
        local ok, libros = pcall(require("rapidjson").decode, texto or "")
        if ok and type(libros) == "table" then
            for _, b in ipairs(libros) do
                if type(b) == "table" and cadena(b.lpath) then
                    cal.por_fichero[inbox .. "/" .. b.lpath] = b
                end
            end
        else
            logger.warn("Inicio: no se pudo leer", path, libros)
        end
    end
    local b = cal.por_fichero[file]
    if not b then return nil end
    local autores = {}
    if type(b.authors) == "table" then
        for _, a in ipairs(b.authors) do if cadena(a) then table.insert(autores, a) end end
    end
    return {
        title = cadena(b.title),
        autores = (#autores > 0) and autores or nil,
        series = cadena(b.series),
        series_index = cadena(b.series) and tonumber(b.series_index) or nil,
    }
end

--- Metadatos para la biblioteca: título, autores (lista), serie, nº en la serie, fecha, progreso y estado.
-- Primero los datos de Calibre (si el libro vino de Calibre); si no, la caché del plugin de portadas (rápida,
-- sin abrir el libro); si no, los metadatos guardados.
-- Caché de la parte fija (título, autores, serie) sacada del plugin de portadas, por fichero y fecha.
-- Solo se guardan los libros que ya están en su caché (los que no, se vuelven a mirar tras extraerlos).
local cache_fija = {}

function Libros.metadatos(ui, file)
    local m = { file = file }
    local mtime = lfs.attributes(file, "modification")
    local c = cache_fija[file]
    if c and c.mtime == mtime then
        m.title, m.series, m.series_index, m.autores = c.title, c.series, c.series_index, c.autores
    else
        local bim = bookInfoManager()
        if bim then
            local ok, bi = pcall(bim.getBookInfo, bim, file, false)
            if ok and bi then
                m.title, m.series, m.series_index = bi.title, bi.series, bi.series_index
                m.autores = partirAutores(bi.authors)
                cache_fija[file] = { mtime = mtime, title = m.title, series = m.series,
                    series_index = m.series_index, autores = m.autores }
            end
        end
    end
    local dc = Libros.datosCalibre(file)
    if dc then
        m.title = dc.title or m.title
        m.autores = dc.autores or m.autores
        if dc.series then m.series, m.series_index = dc.series, dc.series_index end
    end
    if not m.title or m.title == "" then
        local ok, props = pcall(ui.bookinfo.getDocProps, ui.bookinfo, file, nil, true)
        if ok and props then
            m.title = props.display_title or props.title
            m.autores = (m.autores and #m.autores > 0) and m.autores or partirAutores(props.authors)
            m.series = m.series or props.series
            m.series_index = m.series_index or props.series_index
        end
    end
    if not m.title or m.title == "" then m.title = file:match("([^/]+)%.[^./]+$") or file end
    m.autores = m.autores or {}
    m.autor_texto = table.concat(m.autores, ", ")
    m.autor_orden = m.autores[1] or "~"   -- sin autor: al final
    if m.series == "" then m.series = nil end
    m.series_index = tonumber(m.series_index)
    m.mtime = mtime
    local bi = BookList.getBookInfo(file)
    m.percent = bi.percent_finished
    m.status = BookList.getBookStatus(file)
    return m
end

--- Portada escalada para caber en w×h. Devuelve bb, ancho, alto (o nil).
-- permitir_abrir: si no está en la caché de portadas, abrir el documento (lento; solo libro actual).
function Libros.portada(ui, file, w, h, permitir_abrir)
    local bb
    local m = bookInfoManager()
    if m then
        local ok, bi = pcall(m.getBookInfo, m, file, true)
        if ok and bi and bi.cover_bb then bb = bi.cover_bb end
    end
    if not bb and permitir_abrir then
        local ok, c = pcall(ui.bookinfo.getCoverImage, ui.bookinfo, nil, file)
        if ok and c then bb = c end
    end
    if not bb then return nil end
    local bw, bh = bb:getWidth(), bb:getHeight()
    if bw < 1 or bh < 1 then return nil end
    local s = math.min(w / bw, h / bh)
    local nw, nh = math.max(1, math.floor(bw * s)), math.max(1, math.floor(bh * s))
    local ok, scaled = pcall(RenderImage.scaleBlitBuffer, RenderImage, bb, nw, nh, true)
    if not ok then
        logger.warn("Inicio: no se pudo escalar la portada de", file, scaled)
        return nil
    end
    return scaled, nw, nh
end

--- Pide al plugin de portadas que extraiga en segundo plano los libros que aún no tiene en su caché.
-- Al terminar llama a al_terminar() (si se lanzó algo). Devuelve el nº de libros pendientes.
-- Tamaño de portada: el mayor que usamos (libro actual de la pantalla de inicio, 200×290).
local extrayendo = false
function Libros.extraerFaltantes(files, al_terminar)
    local bim = bookInfoManager()
    if not bim or not bim.extractInBackground or extrayendo then return 0 end
    local pendientes = {}
    for _, f in ipairs(files) do
        local ok, bi = pcall(bim.getBookInfo, bim, f, false)
        if ok and not bi then
            table.insert(pendientes, { filepath = f, cover_specs = { max_cover_w = 200, max_cover_h = 290 } })
        end
    end
    if #pendientes == 0 then return 0 end
    local ok, lanzado = pcall(bim.extractInBackground, bim, pendientes)
    if not ok or lanzado == false then
        logger.warn("Inicio: no se pudo lanzar la extracción de portadas", lanzado)
        return 0
    end
    extrayendo = true
    logger.info("Inicio: extrayendo portadas de", #pendientes, "libros")
    local UIManager = require("ui/uimanager")
    local function comprobar()
        local okc, sigue = pcall(bim.isExtractingInBackground, bim)
        if okc and sigue then
            UIManager:scheduleIn(3, comprobar)
        else
            extrayendo = false
            if al_terminar then al_terminar() end
        end
    end
    UIManager:scheduleIn(3, comprobar)
    return #pendientes
end

--- Todos los libros bajo una carpeta (recursivo), ordenados por nombre.
function Libros.todos(dir, out, profundidad)
    out = out or {}
    profundidad = profundidad or 0
    if profundidad > 6 then return out end
    local ok, iter, obj = pcall(lfs.dir, dir)
    if not ok then return out end
    local files, subdirs = {}, {}
    for e in iter, obj do
        if e ~= "." and e ~= ".." and e:sub(1, 1) ~= "." then
            local p = dir .. "/" .. e
            local mode = lfs.attributes(p, "mode")
            if mode == "file" and DocumentRegistry:hasProvider(p) then
                table.insert(files, p)
            elseif mode == "directory" and not e:match("%.sdr$") then
                table.insert(subdirs, p)
            end
        end
    end
    local cmp = sort.natsort_cmp()
    table.sort(files, cmp)
    table.sort(subdirs, cmp)
    for _, f in ipairs(files) do table.insert(out, f) end
    for _, d in ipairs(subdirs) do Libros.todos(d, out, profundidad + 1) end
    return out
end

--- Todos los libros del lector: carpeta de inicio de KOReader (home_dir) y, si existen fuera de ella,
-- /mnt/onboard/Books y /mnt/onboard/Calibre. Sin repetidos.
function Libros.todosLosLibros()
    local Device = require("device")
    local raices = {}
    local home = G_reader_settings:readSetting("home_dir") or Device.home_dir or "/mnt/onboard"
    table.insert(raices, home)
    for _, extra in ipairs({ "/mnt/onboard/Books", "/mnt/onboard/Calibre" }) do
        if lfs.attributes(extra, "mode") == "directory" and extra:sub(1, #home) ~= home then
            table.insert(raices, extra)
        end
    end
    local vistos, files = {}, {}
    for _, r in ipairs(raices) do
        for _, f in ipairs(Libros.todos(r)) do
            if not vistos[f] then vistos[f] = true; table.insert(files, f) end
        end
    end
    return files
end

--- Agrupa los libros por estado: reading, new, complete, abandoned.
function Libros.porEstado(files)
    local g = { reading = {}, new = {}, complete = {}, abandoned = {} }
    for _, f in ipairs(files) do
        local st = BookList.getBookStatus(f)
        table.insert(g[st] or g.reading, f)
    end
    return g
end

return Libros

--[[--
Búsqueda y ordenación comunes a Biblioteca, Estanterías y Colecciones (plugin "inicio", PRS-T1).

  - normalizar(s): minúsculas Unicode (Utf8Proc de KOReader) y sin acentos (á→a, ñ→n, ç→c…), para que
    "garcia" encuentre "García".
  - coincide(m, busqueda): todas las palabras buscadas aparecen en el campo elegido (título, autor, serie,
    nombre de fichero o "todo" = cualquiera de ellos).
  - ordenar(lista, orden, inverso): título, autor, serie (y nº en la serie), fichero, añadidos (fecha del
    fichero) o "coleccion" (orden manual de la colección de KOReader). Los libros sin autor/serie, al final.
  - dialogoBuscar / dialogoOrden: los diálogos de las tres vistas.
`m` es la tabla de Libros.metadatos (title, autores, autor_orden, series, series_index, file, mtime…).
--]]--

local ButtonDialog = require("ui/widget/buttondialog")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local sort = require("sort")
local util = require("util")

local okU, Utf8Proc = pcall(require, "ffi/utf8proc")
if not okU then Utf8Proc = nil end

local B = {}

B.NOMBRE_CAMPO = {
    todo = "Todo", titulo = "Título", autor = "Autor", serie = "Serie", fichero = "Fichero", nombre = "Nombre",
}
B.NOMBRE_ORDEN = {
    titulo = "Título", autor = "Autor", serie = "Serie", fichero = "Fichero", recientes = "Añadidos",
    coleccion = "Orden propio", nombre = "Nombre", libros = "Nº de libros", manual = "Orden propio",
}

-- Letras con tilde/diacrítico (ya en minúsculas, forma NFC) → letra base
local SIN_ACENTO = {
    ["á"] = "a", ["à"] = "a", ["â"] = "a", ["ä"] = "a", ["ã"] = "a", ["å"] = "a",
    ["é"] = "e", ["è"] = "e", ["ê"] = "e", ["ë"] = "e",
    ["í"] = "i", ["ì"] = "i", ["î"] = "i", ["ï"] = "i",
    ["ó"] = "o", ["ò"] = "o", ["ô"] = "o", ["ö"] = "o", ["õ"] = "o", ["ø"] = "o",
    ["ú"] = "u", ["ù"] = "u", ["û"] = "u", ["ü"] = "u",
    ["ñ"] = "n", ["ç"] = "c", ["ý"] = "y", ["ÿ"] = "y", ["œ"] = "oe", ["æ"] = "ae", ["ß"] = "ss",
}

local cache_norm = setmetatable({}, { __mode = "k" })
local cache_str = {}
local n_cache = 0

function B.normalizar(s)
    if s == nil then return "" end
    s = tostring(s)
    local c = cache_str[s]
    if c then return c end
    local r = util.fixUtf8(s, "?")
    if Utf8Proc then
        local ok, low = pcall(Utf8Proc.lowercase, r, false)
        r = ok and low or r:lower()
    else
        r = r:lower()
    end
    r = r:gsub("[\192-\223][\128-\191]", SIN_ACENTO)
    r = r:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    n_cache = n_cache + 1
    if n_cache > 20000 then cache_str = {}; n_cache = 0 end
    cache_str[s] = r
    return r
end

--- Nombre del fichero sin carpeta.
function B.fichero(file)
    return (file or ""):match("([^/]+)$") or file or ""
end

-- Textos normalizados de un libro (se calculan una vez por tabla m)
local function textos(m)
    local t = cache_norm[m]
    if t then return t end
    t = {
        titulo = B.normalizar(m.title),
        autor = B.normalizar(table.concat(m.autores or {}, " · ")),
        serie = B.normalizar(m.series),
        fichero = B.normalizar(B.fichero(m.file)),
    }
    cache_norm[m] = t
    return t
end

--- Palabras de una búsqueda (normalizadas).
function B.palabras(texto)
    local out = {}
    for p in B.normalizar(texto):gmatch("%S+") do table.insert(out, p) end
    return out
end

local function contieneTodas(cadena, palabras)
    for _, p in ipairs(palabras) do
        if not cadena:find(p, 1, true) then return false end
    end
    return true
end

--- ¿El libro m cumple la búsqueda { texto, campo, palabras }? (sin búsqueda: sí)
function B.coincide(m, busqueda)
    if not busqueda then return true end
    local palabras = busqueda.palabras or B.palabras(busqueda.texto)
    busqueda.palabras = palabras
    if #palabras == 0 then return true end
    local t = textos(m)
    if busqueda.campo == "todo" or busqueda.campo == nil then
        return contieneTodas(t.titulo .. " | " .. t.autor .. " | " .. t.serie .. " | " .. t.fichero, palabras)
    end
    return contieneTodas(t[busqueda.campo] or "", palabras)
end

--- ¿El texto (nombre de colección, de autor o de serie) cumple la búsqueda?
function B.coincideTexto(s, busqueda)
    if not busqueda then return true end
    local palabras = busqueda.palabras or B.palabras(busqueda.texto)
    busqueda.palabras = palabras
    return contieneTodas(B.normalizar(s), palabras)
end

--- Texto corto para cabeceras: «garcía» en Autor
function B.descripcion(busqueda)
    if not busqueda then return "" end
    local campo = busqueda.campo or "todo"
    return "«" .. busqueda.texto .. "»" .. (campo ~= "todo" and (" en " .. B.NOMBRE_CAMPO[campo]) or "")
end

--- Ordena una lista de metadatos. inverso invierte solo el criterio principal; los que no tienen
-- autor/serie quedan siempre al final; a igualdad, por título.
function B.ordenar(lista, orden, inverso)
    local natcmp = sort.natsort_cmp()
    local function cmpTitulo(a, b)
        local x, y = textos(a).titulo, textos(b).titulo
        if x ~= y then return natcmp(x, y) end
        return (a.file or "") < (b.file or "")
    end
    -- devuelve -1/0/1 por el criterio principal
    local function principal(a, b)
        if orden == "recientes" then
            local x, y = a.mtime or 0, b.mtime or 0
            if x == y then return 0 end
            return (x > y) and -1 or 1          -- más reciente primero
        elseif orden == "coleccion" then
            local x, y = a.orden_col or math.huge, b.orden_col or math.huge
            if x == y then return 0 end
            return (x < y) and -1 or 1
        elseif orden == "titulo" then
            return 0
        end
        local x, y
        if orden == "autor" then
            x, y = (a.autores and a.autores[1]) and B.normalizar(a.autores[1]) or "",
                   (b.autores and b.autores[1]) and B.normalizar(b.autores[1]) or ""
        elseif orden == "serie" then
            x, y = textos(a).serie, textos(b).serie
        elseif orden == "fichero" then
            x, y = textos(a).fichero, textos(b).fichero
        else
            return 0
        end
        if x == y then
            if orden == "serie" and x ~= "" then
                local i, j = a.series_index or math.huge, b.series_index or math.huge
                if i ~= j then return (i < j) and -1 or 1 end
            end
            return 0
        end
        if x == "" then return 2 end            -- vacío, siempre al final
        if y == "" then return -2 end
        return natcmp(x, y) and -1 or 1
    end
    table.sort(lista, function(a, b)
        local r = principal(a, b)
        if r == 2 then return false end
        if r == -2 then return true end
        if r ~= 0 then
            if inverso then return r > 0 end
            return r < 0
        end
        if inverso and orden == "titulo" then return cmpTitulo(b, a) end
        return cmpTitulo(a, b)
    end)
    return lista
end

--- Texto del botón de orden: "Título ▲"
function B.textoOrden(orden, inverso)
    return (B.NOMBRE_ORDEN[orden] or orden) .. (inverso and " ▼" or " ▲")
end

--[[--
Diálogo de búsqueda. opts:
  titulo, texto (actual), campos (lista de ids, p. ej. {"todo","titulo","autor","serie","fichero"}),
  al_buscar(busqueda), al_quitar() (opcional: si hay búsqueda activa, botón "Quitar búsqueda").
Se escribe el texto y se toca el campo en el que buscar; Intro = el primer campo.
--]]--
function B.dialogoBuscar(opts)
    local dialogo
    local campos = opts.campos or { "todo", "titulo", "autor", "serie", "fichero" }
    local filas, fila = {}, {}
    local function buscar(campo)
        local texto = dialogo:getInputText():gsub("^%s+", ""):gsub("%s+$", "")
        UIManager:close(dialogo)
        if texto == "" then
            if opts.al_quitar then opts.al_quitar() end
            return
        end
        opts.al_buscar({ texto = texto, campo = campo })
    end
    for i, campo in ipairs(campos) do
        table.insert(fila, {
            text = B.NOMBRE_CAMPO[campo],
            is_enter_default = (i == 1) or nil,
            callback = function() buscar(campo) end,
        })
        if #fila == 3 then table.insert(filas, fila); fila = {} end
    end
    if #fila > 0 then table.insert(filas, fila) end
    local ultima = {{ text = "Cancelar", id = "close", callback = function() UIManager:close(dialogo) end }}
    if opts.al_quitar and opts.texto and opts.texto ~= "" then
        table.insert(ultima, { text = "Quitar búsqueda", callback = function()
            UIManager:close(dialogo)
            opts.al_quitar()
        end })
    end
    table.insert(filas, ultima)
    dialogo = InputDialog:new{
        title = opts.titulo or "Buscar",
        input = opts.texto or "",
        input_hint = "Escribe y toca dónde buscar",
        description = opts.descripcion,
        buttons = filas,
    }
    UIManager:show(dialogo)
    dialogo:onShowKeyboard()
end

--[[--
Diálogo de orden. opts: opciones (lista de ids), actual, inverso, al_elegir(id, inverso).
Tocar el criterio actual invierte el sentido; tocar otro lo elige en sentido normal.
--]]--
function B.dialogoOrden(opts)
    local dialogo
    local botones = {}
    for _, id in ipairs(opts.opciones) do
        local actual = (id == opts.actual)
        table.insert(botones, {{
            text = B.NOMBRE_ORDEN[id] .. (actual and (opts.inverso and "  ▼" or "  ▲") or ""),
            font_bold = actual,
            callback = function()
                UIManager:close(dialogo)
                if actual then opts.al_elegir(id, not opts.inverso)
                else opts.al_elegir(id, false) end
            end,
        }})
    end
    table.insert(botones, {{
        text = opts.inverso and "Sentido: inverso ▼ (tocar: normal)" or "Sentido: normal ▲ (tocar: inverso)",
        callback = function()
            UIManager:close(dialogo)
            opts.al_elegir(opts.actual, not opts.inverso)
        end,
    }})
    dialogo = ButtonDialog:new{ title = "Ordenar por", title_align = "center", buttons = botones }
    UIManager:show(dialogo)
end

--[[--
Menú de la tecla MENU del lector (las tres vistas). opts:
  titulo, busqueda (activa o nil), al_buscar(), al_quitar(), texto_orden ("Título ▲"), al_ordenar(),
  extra (filas de botones adicionales, opcional).
--]]--
function B.menu(opts)
    local dialogo
    local function cerrarY(f) return function() UIManager:close(dialogo); f() end end
    local botones = {
        {{ text = opts.busqueda and "Buscar… (cambiar)" or "Buscar…", callback = cerrarY(opts.al_buscar) }},
    }
    if opts.busqueda then
        table.insert(botones, {{ text = "Quitar búsqueda " .. B.descripcion(opts.busqueda),
            callback = cerrarY(opts.al_quitar) }})
    end
    table.insert(botones, {{ text = "Ordenar por: " .. opts.texto_orden, callback = cerrarY(opts.al_ordenar) }})
    for _, fila in ipairs(opts.extra or {}) do
        local f = {}
        for _, b in ipairs(fila) do
            table.insert(f, { text = b.text, callback = cerrarY(b.callback) })
        end
        table.insert(botones, f)
    end
    dialogo = ButtonDialog:new{ title = opts.titulo or "Opciones", title_align = "center", buttons = botones }
    UIManager:show(dialogo)
    return true
end

return B

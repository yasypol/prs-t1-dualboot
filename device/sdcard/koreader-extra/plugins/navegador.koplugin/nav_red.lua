--[[--
Red del navegador (plugin "navegador", PRS-T1): descargas HTTP/HTTPS con verificación de certificado.

KOReader trae LuaSec con OpenSSL moderno, pero su common/ssl/https.lua tiene verify = "none". Aquí se pide
verify = "peer" con la lista de certificados de KOReader (data/ca-bundle.crt). Probado en el T1 (2026-11-30):
certificados caducados o autofirmados → "certificate verify failed".
Redirecciones a mano (también http→https), límite de tamaño y User-Agent de móvil (páginas más ligeras).
--]]--

local http = require("socket.http")
local https = require("ssl.https")
local ltn12 = require("ltn12")
local logger = require("logger")
local socket_url = require("socket.url")
local socketutil = require("socketutil")

local Red = {
    USER_AGENT = "Mozilla/5.0 (Linux; Android 10; e-reader) AppleWebKit/537.36 (KHTML, like Gecko) Mobile Safari/537.36",
    MAX_BYTES = 16 * 1024 * 1024,   -- páginas, imágenes y libros (EPUB/PDF); se descarga en un subproceso
    MAX_REDIRECCIONES = 6,
    CAFILE = "data/ca-bundle.crt",   -- relativo a la carpeta de KOReader (directorio de trabajo)
}

-- sink que corta al pasar del límite
local function sinkLimitado(t, max)
    local total = 0
    return function(chunk, err)
        if chunk then
            total = total + #chunk
            if total > max then return nil, "demasiado grande" end
            table.insert(t, chunk)
        end
        return 1
    end
end

local function pedirUna(url, op)
    local cuerpo = {}
    local req = {
        url = url,
        method = "GET",
        sink = sinkLimitado(cuerpo, op.max or Red.MAX_BYTES),
        redirect = false,
        headers = {
            ["user-agent"] = Red.USER_AGENT,
            ["accept"] = op.accept or "text/html,application/xhtml+xml,*/*;q=0.8",
            ["accept-language"] = "es-ES,es;q=0.9,en;q=0.5",
        },
    }
    if op.referer then req.headers["referer"] = op.referer end
    local mod = http
    if url:match("^https://") then
        mod = https
        req.verify = "peer"
        req.cafile = Red.CAFILE
        req.protocol = "any"
        req.options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1", "no_tlsv1_1" }
    end
    socketutil:set_timeout(op.timeout or 15, op.timeout_total or 60)
    local ok, r, code, headers, status = pcall(mod.request, req)
    socketutil:reset_timeout()
    if not ok then return nil, tostring(r) end
    if not r then return nil, tostring(code) end   -- p. ej. "certificate verify failed", "timeout"
    return { code = code, headers = headers or {}, status = status, body = table.concat(cuerpo) }
end

--- Descarga una URL siguiendo redirecciones.
-- op (opcional): { max = bytes, accept = cabecera Accept, referer, timeout = s por bloque, timeout_total = s }
-- Devuelve { url = url_final, body, tipo = content-type, code } o nil, mensaje de error (en español).
function Red.descargar(url, op)
    op = op or {}
    local actual = url
    for _ = 0, Red.MAX_REDIRECCIONES do
        local res, err = pedirUna(actual, op)
        if not res then
            logger.warn("Navegador: error en", actual, err)
            if tostring(err):find("certificate") then
                return nil, "El certificado de seguridad de la web no es válido. No se ha abierto (por seguridad)."
            elseif tostring(err):find("timeout") then
                return nil, "La web no responde (tiempo agotado)."
            elseif tostring(err):find("demasiado") then
                return nil, "El archivo es demasiado grande para el lector."
            end
            return nil, "No se pudo conectar: " .. tostring(err)
        end
        local code = tonumber(res.code) or 0
        if code >= 300 and code < 400 and res.headers.location then
            actual = socket_url.absolute(actual, res.headers.location)
        elseif code >= 400 then
            return nil, "La web respondió con un error (" .. code .. ")."
        else
            return { url = actual, body = res.body, tipo = (res.headers["content-type"] or ""):lower(), code = code }
        end
    end
    return nil, "Demasiadas redirecciones."
end

return Red

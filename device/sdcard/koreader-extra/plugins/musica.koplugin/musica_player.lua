--[[--
Reproductor para el plugin "musica" (Sony PRS-T1, KOReader en chroot).

Usa mpg123 en modo remoto (-R) con una tubería (--fifo) para las órdenes y un fichero para sus
respuestas (--remote-err: por stderr). El audio sale en crudo (-s, siempre 44100 Hz estéreo) por otra
tubería hacia aplay: con "-o alsa", mpg123 1.20 pide 0,5 s de búfer y el driver del T1 (24576 bytes
en IRAM) falla con "error -5"; aplay elige 6144/1536 y funciona (prueba 2026-11-30).
Es un módulo único (require lo guarda en package.loaded): sigue vivo aunque KOReader
cree de nuevo los plugins al abrir o cerrar un libro.

Cortes de sonido: el driver de tinta apaga la alimentación de la pantalla 80 ms después de cada
refresco (PWRDOWN_DELAY) y, al volver a encenderla, el audio se corta ~860 ms. Mientras suena, se fija
el retardo a -1 (no apagar) y se restaura al pausar o detener (pruebas 2026-11-30).

Requisitos (ver investigacion/linux-koreader/hallazgos.md, 2026-11-30):
  - mpg123, amixer y libasound en la imagen prstux.
  - mediaserver de Android parado (stop media): si no, /dev/snd/pcmC0D0p está ocupado.
--]]--

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")
local PluginShare = require("pluginshare")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local sort = require("sort")

local BASE = "/mnt/onboard/Audio"
local FIFO = "/tmp/musica.fifo"
local AUD = "/tmp/musica.pcm"
local OUT = "/tmp/musica.out"
local PIDF = "/tmp/musica.pid"
local SALIDA_HZ = 44100      -- frecuencia de salida de mpg123 (-r 44100): unidad de @SAMPLE
local VOL_MAX = 228          -- "Master Playback Volume" del CS42L52: 0..228
local VOL_PASO = 12
local VOL_INICIAL = 150      -- se oye bien con auriculares (prueba 2026-11-30)
-- ioctl del EPDC (estándar de Freescale; GET está en el kernel del T1). Solo se usan estos dos.
local PWRDOWN_GET = 0x80044631
local PWRDOWN_SET = 0x40044630
local PWRDOWN_NUNCA = -1

local Player = {
    DIR_MUSICA = BASE .. "/Musica",
    DIR_LIBROS = BASE .. "/Audiolibros",
    files = {},
    idx = 0,
    mode = nil,              -- "musica" | "libro"
    folder = nil,
    state = "stopped",       -- "stopped" | "playing" | "paused"
    title = nil,
    rate = nil,
    cur = 0,
    total = 0,
}

local function shellQuote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function fmtTime(s)
    s = math.floor(s or 0)
    local h, m, sec = math.floor(s / 3600), math.floor(s % 3600 / 60), s % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, sec) end
    return string.format("%d:%02d", m, sec)
end
Player.fmtTime = fmtTime

local function listMp3(dir, recursive, out)
    out = out or {}
    local ok, iter, obj = pcall(lfs.dir, dir)
    if not ok then return out end
    local files, subdirs = {}, {}
    for e in iter, obj do
        if e ~= "." and e ~= ".." and e:sub(1, 1) ~= "." then
            local p = dir .. "/" .. e
            local m = lfs.attributes(p, "mode")
            if m == "file" and e:lower():match("%.mp3$") then
                table.insert(files, p)
            elseif m == "directory" and recursive then
                table.insert(subdirs, p)
            end
        end
    end
    local cmp = sort.natsort_cmp()
    table.sort(files, cmp)
    table.sort(subdirs, cmp)
    for _, f in ipairs(files) do table.insert(out, f) end
    for _, d in ipairs(subdirs) do listMp3(d, true, out) end
    return out
end
Player.listMp3 = listMp3

local function shuffle(t)
    for i = #t, 2, -1 do
        local j = math.random(i)
        t[i], t[j] = t[j], t[i]
    end
end

-- Ajustes (shuffle, volumen, posición de cada audiolibro) en settings/musica.lua
function Player:settings()
    if not self._settings then
        self._settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/musica.lua")
        math.randomseed(os.time())
    end
    return self._settings
end

function Player:getShuffle() return self:settings():isTrue("aleatorio") end
function Player:setShuffle(v) self:settings():saveSetting("aleatorio", v and true or false); self._settings:flush() end

------------------------------------------------------------------------------------------------
-- mpg123
------------------------------------------------------------------------------------------------

function Player:alive()
    return self.pid ~= nil and lfs.attributes("/proc/" .. self.pid, "mode") == "directory"
end

function Player:closeBackend()
    if self.fifo then pcall(self.fifo.close, self.fifo); self.fifo = nil end
    if self.out then pcall(self.out.close, self.out); self.out = nil end
    if self:alive() then os.execute("kill " .. self.pid) end
    os.execute("killall aplay 2>/dev/null")   -- suelta el dispositivo de sonido
    self.pid = nil
end

function Player:startBackend()
    if self.fifo and self:alive() then return true end
    self:closeBackend()
    os.execute("killall mpg123 aplay 2>/dev/null; rm -f " .. FIFO .. " " .. OUT .. " " .. PIDF .. " " .. AUD)
    self:applyVolume()
    os.execute("sh -c 'mkfifo " .. AUD
        .. "; aplay -q -D hw:0,0 -t raw -f S16_LE -r 44100 -c 2 " .. AUD .. " >/dev/null 2>&1 &"
        .. " mpg123 -R --remote-err --fifo " .. FIFO .. " -s -r 44100 --stereo > " .. AUD .. " 2> " .. OUT
        .. " & echo $! > " .. PIDF .. "'")
    for _ = 1, 30 do   -- hasta 3 s a que mpg123 cree la tubería
        if lfs.attributes(FIFO, "mode") == "named pipe" then break end
        ffiUtil.usleep(100000)
    end
    local f = io.open(PIDF, "r")
    self.pid = f and tonumber(f:read("*l"))
    if f then f:close() end
    if lfs.attributes(FIFO, "mode") ~= "named pipe" or not self:alive() then
        logger.warn("Musica: mpg123 no ha arrancado")
        self.pid = nil
        return false
    end
    self.fifo = io.open(FIFO, "w")
    self.out = io.open(OUT, "r")
    self.out_pos = 0
    if not (self.fifo and self.out) then
        logger.warn("Musica: no se pueden abrir", FIFO, OUT)
        self:closeBackend()
        return false
    end
    self:send("SILENCE")
    logger.info("Musica: mpg123 arrancado, pid", self.pid)
    return true
end

function Player:send(cmd)
    -- Con mpg123 muerto, escribir en la tubería daría SIGPIPE: se comprueba antes
    if not (self.fifo and self:alive()) then return false end
    logger.dbg("Musica: >", cmd)
    self.fifo:write(cmd, "\n")
    self.fifo:flush()
    return true
end

function Player:onLine(line)
    local cmd, rest = line:match("^@(%S+)%s?(.*)$")
    if not cmd then return end
    if cmd == "P" then
        local s = tonumber(rest)
        if s == 0 then
            if self.state ~= "stopped" then self:trackEnded() end
        elseif s == 1 and self.state ~= "stopped" then
            self.state = "paused"
        elseif s == 2 and self.state ~= "stopped" then
            self.state = "playing"
        end
        self:setAutoSuspend()
    elseif cmd == "S" then
        local f = {}
        for w in rest:gmatch("%S+") do f[#f + 1] = w end
        self.rate = tonumber(f[3])
    elseif cmd == "SAMPLE" then
        local a, b = rest:match("^(%d+)%s+(%d+)")
        self.cur, self.total = tonumber(a) or 0, tonumber(b) or 0
    elseif cmd == "I" then
        local t = rest:match("^ID3v2%.title:(.*)$") or rest:match("^ID3%.title:(.*)$")
        if t and t:match("%S") then self.title = t end
    elseif cmd == "E" then
        -- p. ej. fichero que no se abre: mpg123 manda después "@P 0" y se pasa al siguiente
        logger.warn("Musica: mpg123:", rest)
    end
end

function Player:poll()
    self.poll_scheduled = false
    if not self.out then return end
    if self.state == "playing" then self:send("SAMPLE") end
    self.out:seek("set", self.out_pos)
    local data = self.out:read("*a") or ""
    local last_nl = data:match(".*()\n")
    if last_nl then
        self.out_pos = self.out_pos + last_nl
        for line in data:sub(1, last_nl):gmatch("[^\n]+") do
            self:onLine(line)
        end
    end
    if self.state ~= "stopped" and not self:alive() then
        logger.warn("Musica: mpg123 ha terminado")
        self.state = "stopped"
        self:closeBackend()
        self:setAutoSuspend()
    end
    if self.state == "playing" and self.mode == "libro"
            and os.time() - (self.last_save or 0) >= 30 then
        self:savePosition()
    end
    if self.state ~= "stopped" then self:schedulePoll() end
end

function Player:schedulePoll()
    if self.poll_scheduled then return end
    self.poll_scheduled = true
    if not self.poll_func then
        self.poll_func = function() self:poll() end
    end
    UIManager:scheduleIn(2, self.poll_func)
end

-- Pantalla siempre alimentada (true) o con el retardo de apagado original (false). Solo PRS-T1.
function Player:setPanelAlwaysOn(on)
    if (self.panel_on or false) == on then return end
    local Device = require("device")
    if Device.model ~= "Sony PRS-T1" or not (Device.screen and Device.screen.fd) then return end
    local ok, err = pcall(function()
        local ffi = require("ffi")
        require("ffi/posix_h")
        local v = ffi.new("int32_t[1]")
        if on then
            if ffi.C.ioctl(Device.screen.fd, PWRDOWN_GET, v) == 0 and v[0] ~= PWRDOWN_NUNCA then
                self.pwrdown_orig = v[0]
            end
            v[0] = PWRDOWN_NUNCA
        else
            v[0] = self.pwrdown_orig or 80
        end
        if ffi.C.ioctl(Device.screen.fd, PWRDOWN_SET, v) ~= 0 then
            error("SET_PWRDOWN_DELAY " .. v[0] .. " falló, errno " .. ffi.errno())
        end
        logger.dbg("Musica: PWRDOWN_DELAY =", v[0])
    end)
    if ok then
        self.panel_on = on
    else
        logger.warn("Musica:", err)
    end
end

-- Al cargar el plugin: si un KOReader anterior se cerró con música sonando, el driver sigue con -1
function Player:restorePanelIfStuck()
    if self.panel_checked then return end
    self.panel_checked = true
    local Device = require("device")
    if Device.model ~= "Sony PRS-T1" or not (Device.screen and Device.screen.fd) then return end
    pcall(function()
        local ffi = require("ffi")
        require("ffi/posix_h")
        local v = ffi.new("int32_t[1]")
        if ffi.C.ioctl(Device.screen.fd, PWRDOWN_GET, v) == 0 and v[0] == PWRDOWN_NUNCA then
            v[0] = 80
            ffi.C.ioctl(Device.screen.fd, PWRDOWN_SET, v)
            logger.info("Musica: PWRDOWN_DELAY restaurado a 80")
        end
    end)
end

-- Mientras suena: que KOReader no se suspenda por inactividad (cortaría el sonido) y que la pantalla
-- no se apague entre refrescos (cada encendido corta el audio ~860 ms).
function Player:setAutoSuspend()
    local playing = (self.state == "playing")
    PluginShare.pause_auto_suspend = playing
    self:setPanelAlwaysOn(playing)
end

------------------------------------------------------------------------------------------------
-- Reproducción
------------------------------------------------------------------------------------------------

function Player:position()
    -- @SAMPLE cuenta muestras de SALIDA (siempre 44100 Hz por -r 44100), no del archivo: con el `rate` del archivo
    -- (@S, p. ej. 22050) los tiempos salían al doble y los saltos se pasaban del final (corregido 2026-12-05).
    -- `rate` solo indica que ya hay información de la pista.
    if self.rate and self.rate > 0 then return self.cur / SALIDA_HZ end
    return 0
end

function Player:duration()
    if self.rate and self.rate > 0 then return self.total / SALIDA_HZ end
    return 0
end

function Player:savePosition(terminado)
    if self.mode ~= "libro" or not self.folder or not self.files[self.idx] then return end
    local s = self:settings()
    local libros = s:readSetting("libros") or {}
    if terminado then
        libros[self.folder] = { terminado = true, hora = os.time() }
    else
        libros[self.folder] = { archivo = self.files[self.idx], pos = math.floor(self:position()), hora = os.time() }
    end
    s:saveSetting("libros", libros)
    s:saveSetting("ultimo_libro", self.folder)   -- para la pantalla de inicio (2026-12-05)
    s:flush()
    self.last_save = os.time()
end

function Player:bookProgress(folder)
    return (self:settings():readSetting("libros") or {})[folder]
end

--- Último audiolibro escuchado (carpeta) y su progreso guardado, o nil. Para la pantalla de inicio.
-- Antes del 2026-12-05 no se apuntaba: si falta, el más reciente por hora, o cualquiera sin terminar.
function Player:lastBook()
    local s = self:settings()
    local libros = s:readSetting("libros") or {}
    local carpeta = s:readSetting("ultimo_libro")
    if not (carpeta and libros[carpeta]) then
        carpeta = nil
        local mejor = -1
        for c, r in pairs(libros) do
            local h = r.hora or (r.terminado and -2 or 0)
            if h > mejor then carpeta, mejor = c, h end
        end
    end
    if carpeta and lfs.attributes(carpeta, "mode") == "directory" then
        return carpeta, libros[carpeta]
    end
end

function Player:resetBook(folder)
    local s = self:settings()
    local libros = s:readSetting("libros") or {}
    libros[folder] = nil
    s:saveSetting("libros", libros)
    s:flush()
end

function Player:playIndex(i, pos)
    if not self.files[i] then return false end
    if not self:startBackend() then return false end
    self.idx = i
    self.title, self.rate = nil, nil
    self.cur, self.total = 0, 0
    self.state = "playing"
    self:send("LOAD " .. self.files[i])
    if pos and pos > 3 then
        self:send(string.format("JUMP %ds", math.floor(pos - 3)))
        self.cur = 0
    end
    self:setAutoSuspend()
    self:schedulePoll()
    if self.mode == "libro" then
        -- guardar ya el capítulo (la posición exacta llega con el siguiente SAMPLE)
        local s = self:settings()
        local libros = s:readSetting("libros") or {}
        libros[self.folder] = { archivo = self.files[i], pos = math.floor(pos or 0), hora = os.time() }
        s:saveSetting("libros", libros)
        s:saveSetting("ultimo_libro", self.folder)
        s:flush()
        self.last_save = os.time()
    end
    return true
end

--- Reproduce una carpeta. mode: "musica" (aleatorio opcional) o "libro" (sigue donde se quedó).
-- desde (opcional, 2026-12-05): empezar en esa pista desde el principio, en orden (lista de capítulos/pistas).
function Player:playFolder(folder, mode, desde)
    local files = listMp3(folder, true)
    if #files == 0 then return false, "No hay ficheros MP3 en esa carpeta." end
    if self.state ~= "stopped" and self.mode == "libro" then self:savePosition() end
    -- LOAD sobre una pista que suena no emite "@P 0" (prueba 2026-11-30): no hace falta STOP
    self.folder, self.mode = folder, mode
    local start, pos = 1, 0
    if desde and files[desde] then
        start = desde
    elseif mode == "musica" and self:getShuffle() then
        shuffle(files)
    elseif mode == "libro" then
        local r = self:bookProgress(folder)
        if r and not r.terminado then
            for i, f in ipairs(files) do
                if f == r.archivo then start, pos = i, r.pos or 0 break end
            end
        end
    end
    self.files = files
    if not self:playIndex(start, pos) then
        self.state = "stopped"
        return false, "No se ha podido arrancar mpg123 (¿mediaserver de Android en marcha?)."
    end
    return true
end

function Player:trackEnded()
    if self.idx < #self.files then
        self:playIndex(self.idx + 1, 0)
    else
        if self.mode == "libro" then self:savePosition(true) end
        self.state = "stopped"
        self:closeBackend()
        self:setAutoSuspend()
    end
end

function Player:togglePause()
    if self.state == "stopped" then return end
    self:send("PAUSE")
    self.state = (self.state == "playing") and "paused" or "playing"
    if self.state == "paused" then self:savePosition() else self:schedulePoll() end
    self:setAutoSuspend()
end

function Player:pause()
    if self.state == "playing" then self:togglePause() end
end

function Player:stop()
    if self.state == "stopped" then return end
    self:savePosition()
    self.state = "stopped"
    self:closeBackend()   -- cierra mpg123 y aplay: libera el sonido para otros programas
    self:setAutoSuspend()
end

function Player:next()
    if self.state == "stopped" then return end
    if self.idx < #self.files then
        self:playIndex(self.idx + 1, 0)
    end
end

function Player:prev()
    if self.state == "stopped" then return end
    if self:position() > 5 or self.idx <= 1 then
        self:send("JUMP 0")
        self.cur = 0
    else
        self:playIndex(self.idx - 1, 0)
    end
end

--- Salta a `sec` segundos de la pista actual (barra de progreso, 2026-12-05). mpg123: "JUMP <s>s" es absoluto.
function Player:seekTo(sec)
    if self.state == "stopped" then return end
    local dur = self:duration()
    sec = math.max(0, math.floor(dur > 0 and math.min(sec, dur - 1) or sec))
    self:send(string.format("JUMP %ds", sec))
    if self.rate and self.rate > 0 then self.cur = sec * SALIDA_HZ end   -- para pintarlo ya (SAMPLE llega luego)
    if self.mode == "libro" then self:savePosition() end
end

function Player:seek(sec)
    if self.state == "stopped" then return end
    self:send(string.format("JUMP %+ds", sec))
end

------------------------------------------------------------------------------------------------
-- Volumen (control "Master" del códec; se recuerda entre arranques)
------------------------------------------------------------------------------------------------

function Player:getVolume()
    return self:settings():readSetting("volumen") or VOL_INICIAL
end

function Player:applyVolume()
    local v = self:getVolume()
    os.execute(string.format("amixer -q -c 0 cset name=%s %d,%d",
        shellQuote("Master Playback Volume"), v, v))
end

function Player:changeVolume(delta)
    local v = math.max(0, math.min(VOL_MAX, self:getVolume() + delta))
    self:settings():saveSetting("volumen", v)
    self._settings:flush()
    self:applyVolume()
    return v
end

function Player:volumePercent()
    return math.floor(self:getVolume() * 100 / VOL_MAX + 0.5)
end

------------------------------------------------------------------------------------------------

function Player:trackName()
    local f = self.files[self.idx]
    if not f then return "" end
    return self.title or f:match("([^/]+)%.[^./]+$") or f
end

function Player:statusText()
    if self.state == "stopped" or not self.files[self.idx] then
        return "Sin reproducir"
    end
    local estado = (self.state == "playing") and "Suena" or "En pausa"
    local t = fmtTime(self:position())
    if self:duration() > 0 then t = t .. " / " .. fmtTime(self:duration()) end
    return string.format("%s: %s (%d/%d) %s", estado, self:trackName(), self.idx, #self.files, t)
end

Player.VOL_PASO = VOL_PASO
return Player

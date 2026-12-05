--[[--
Plugin "Música y audiolibros" para KOReader en el Sony PRS-T1.

Carpetas en la tarjeta (FAT): Audio/Musica y Audio/Audiolibros (una subcarpeta por libro).
El reproductor está en musica_player.lua.

@module koplugin.musica
--]]--

local ButtonDialog = require("ui/widget/buttondialog")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local PathChooser = require("ui/widget/pathchooser")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local sort = require("sort")
local Player = require("musica_player")
local Barra = require("musica_barra")

local Musica = WidgetContainer:extend{
    name = "musica",
    is_doc_only = false,
}

local function aviso(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout or 3 })
end

local function subcarpetas(dir)
    local out = {}
    local ok, iter, obj = pcall(lfs.dir, dir)
    if not ok then return out end
    for e in iter, obj do
        if e ~= "." and e ~= ".." and e:sub(1, 1) ~= "."
                and lfs.attributes(dir .. "/" .. e, "mode") == "directory" then
            table.insert(out, e)
        end
    end
    table.sort(out, sort.natsort_cmp())
    return out
end

-- Acciones para asignar a gestos o teclas (Ajustes → Gestos), también dentro de un libro
local ACCIONES = {
    { "musica_panel",     "MusicaPanel",     "Música: panel de controles" },
    { "musica_pausa",     "MusicaPausa",     "Música: pausa / continuar" },
    { "musica_siguiente", "MusicaSiguiente", "Música: siguiente" },
    { "musica_anterior",  "MusicaAnterior",  "Música: anterior / al principio" },
    { "musica_detener",   "MusicaDetener",   "Música: detener" },
    { "musica_vol_mas",   "MusicaVolMas",    "Música: subir volumen" },
    { "musica_vol_menos", "MusicaVolMenos",  "Música: bajar volumen" },
}

function Musica:onDispatcherRegisterActions()
    for _, a in ipairs(ACCIONES) do
        Dispatcher:registerAction(a[1], { category = "none", event = a[2], title = a[3], general = true })
    end
end

function Musica:init()
    Player:restorePanelIfStuck()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

-- Pausa con aviso breve (el gesto no abre nada y, si no, no se sabría si ha funcionado)
function Musica:onMusicaPausa()
    if Player.state == "stopped" then
        aviso("No suena nada.", 1)
    else
        Player:togglePause()
        aviso(Player.state == "playing" and "Música: continúa" or "Música: en pausa", 1)
    end
    return true
end

--- Panel de controles (2026-12-05, gesto: mantener la esquina inferior derecha). Tras cada botón se vuelve a
-- abrir con el estado nuevo (pista, tiempo, volumen); "Cerrar" o tocar fuera lo quita.
function Musica:onMusicaPanel()
    local dialogo
    local function boton(text, fn)
        return { text = text, callback = function()
            UIManager:close(dialogo)
            fn()
            -- mpg123 tarda un momento en cambiar de pista: se vuelve a abrir un poco después
            UIManager:scheduleIn(0.4, function() self:onMusicaPanel() end)
        end }
    end
    local cerrar = { text = "Cerrar", callback = function() UIManager:close(dialogo) end }
    local botones
    if Player.state == "stopped" then
        botones = {
            { boton("Toda la música", function() self:reproducir(Player.DIR_MUSICA, "musica") end) },
            { cerrar },
        }
    else
        botones = {
            { boton("« Anterior", function() Player:prev() end),
              boton(Player.state == "playing" and "Pausa" or "Continuar", function() Player:togglePause() end),
              boton("Siguiente »", function() Player:next() end) },
            { boton("− 30 s", function() Player:seek(-30) end),
              boton("+ 30 s", function() Player:seek(30) end) },
            { boton("Volumen −", function() Player:changeVolume(-Player.VOL_PASO) end),
              boton("Volumen +", function() Player:changeVolume(Player.VOL_PASO) end) },
            { boton("Detener", function() Player:stop() end), cerrar },
        }
    end
    local titulo = Player:statusText() .. "\nVolumen " .. Player:volumePercent() .. " %"
    if Player.state == "stopped" then
        titulo = titulo .. "\n(audiolibros: menú de herramientas → Música y audiolibros)"
    end
    dialogo = ButtonDialog:new{ title = titulo, title_align = "center", buttons = botones }
    if Player.state ~= "stopped" then
        -- barra de progreso: tocar = saltar a ese punto de la pista (2026-12-05)
        dialogo:addWidget(Barra:new{ P = Player, width = dialogo:getAddedWidgetAvailableWidth(),
            on_change = function()
                UIManager:close(dialogo)
                UIManager:scheduleIn(0.4, function() self:onMusicaPanel() end)
            end })
    end
    UIManager:show(dialogo)
    return true
end
function Musica:onMusicaSiguiente() Player:next() return true end
function Musica:onMusicaAnterior() Player:prev() return true end
function Musica:onMusicaDetener() Player:stop() return true end
function Musica:onMusicaVolMas()
    aviso("Volumen " .. math.floor(Player:changeVolume(Player.VOL_PASO) * 100 / 228 + 0.5) .. " %", 1)
    return true
end
function Musica:onMusicaVolMenos()
    aviso("Volumen " .. math.floor(Player:changeVolume(-Player.VOL_PASO) * 100 / 228 + 0.5) .. " %", 1)
    return true
end

-- POWER (suspensión): pausar y guardar la posición del audiolibro
function Musica:onSuspend()
    Player:pause()
end

function Musica:reproducir(folder, mode)
    local ok, err = Player:playFolder(folder, mode)
    if ok then
        aviso("Reproduciendo: " .. Player:trackName(), 2)
    else
        aviso(err)
    end
end

function Musica:addToMainMenu(menu_items)
    menu_items.musica = {
        text = "Música y audiolibros",
        sorting_hint = "tools",
        sub_item_table_func = function() return self:menuPrincipal() end,
    }
end

function Musica:menuPrincipal()
    local function sonando() return Player.state ~= "stopped" end
    local function control(text, fn, separator)
        return {
            text = text,
            keep_menu_open = true,
            enabled_func = sonando,
            separator = separator,
            callback = function(touchmenu_instance)
                fn()
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        }
    end
    local function volumen(delta)
        return {
            text_func = function()
                return (delta > 0 and "Volumen +" or "Volumen −") .. "  (" .. Player:volumePercent() .. " %)"
            end,
            keep_menu_open = true,
            separator = delta < 0,
            callback = function(touchmenu_instance)
                Player:changeVolume(delta)
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        }
    end
    return {
        {
            text_func = function() return Player:statusText() end,
            keep_menu_open = true,
            separator = true,
            callback = function(touchmenu_instance)   -- tocar = refrescar el estado
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        },
        control("Pausa / Continuar", function() Player:togglePause() end),
        control("Siguiente", function() Player:next() end),
        control("Anterior / Al principio", function() Player:prev() end),
        control("Retroceder 30 s", function() Player:seek(-30) end),
        control("Avanzar 30 s", function() Player:seek(30) end),
        control("Detener", function() Player:stop() end, true),
        volumen(Player.VOL_PASO),
        volumen(-Player.VOL_PASO),
        {
            text = "Música",
            sub_item_table_func = function() return self:menuMusica() end,
        },
        {
            text = "Audiolibros",
            sub_item_table_func = function() return self:menuLibros() end,
        },
    }
end

function Musica:menuMusica()
    local dir = Player.DIR_MUSICA
    if lfs.attributes(dir, "mode") ~= "directory" then
        return {{ text = "No existe la carpeta Audio/Musica en la tarjeta", enabled = false }}
    end
    local items = {
        {
            text = "Toda la música",
            callback = function() self:reproducir(dir, "musica") end,
        },
        {
            text = "Aleatorio",
            keep_menu_open = true,
            checked_func = function() return Player:getShuffle() end,
            callback = function() Player:setShuffle(not Player:getShuffle()) end,
            separator = true,
        },
    }
    for _, d in ipairs(subcarpetas(dir)) do
        table.insert(items, {
            text = d,
            callback = function() self:reproducir(dir .. "/" .. d, "musica") end,
        })
    end
    table.insert(items, {
        text = "Elegir otra carpeta…",
        separator = true,
        callback = function()
            UIManager:show(PathChooser:new{
                select_directory = true,
                select_file = false,
                show_files = true,
                path = dir,
                onConfirm = function(path)
                    local mode = (path:sub(1, #Player.DIR_LIBROS) == Player.DIR_LIBROS) and "libro" or "musica"
                    self:reproducir(path, mode)
                end,
            })
        end,
    })
    return items
end

function Musica:menuLibros()
    local dir = Player.DIR_LIBROS
    if lfs.attributes(dir, "mode") ~= "directory" then
        return {{ text = "No existe la carpeta Audio/Audiolibros en la tarjeta", enabled = false }}
    end
    local items = {}
    for _, d in ipairs(subcarpetas(dir)) do
        local path = dir .. "/" .. d
        table.insert(items, {
            text_func = function()
                local r = Player:bookProgress(path)
                if not r then return d end
                if r.terminado then return d .. "  (terminado)" end
                local files = Player.listMp3(path, true)
                local n = 0
                for i, f in ipairs(files) do if f == r.archivo then n = i break end end
                return string.format("%s  (%d/%d, %s)", d, n, #files, Player.fmtTime(r.pos))
            end,
            callback = function() self:reproducir(path, "libro") end,
            hold_callback = function(touchmenu_instance)
                Player:resetBook(path)
                aviso("«" .. d .. "» empezará desde el principio.")
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
    end
    if #items == 0 then
        return {{ text = "No hay audiolibros: crea una carpeta por libro en Audio/Audiolibros", enabled = false }}
    end
    table.insert(items, {
        text = "(Mantén pulsado un libro para empezarlo desde el principio)",
        enabled = false,
    })
    return items
end

return Musica

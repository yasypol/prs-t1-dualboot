--[[--
Barra de progreso de la pista que suena, con salto al tocar (plugin "musica", PRS-T1, 2026-12-05).

  ▓▓▓▓▓▓▓▓░░░░░░░░░░░░░░░░
  1:05                23:40

Tocar en cualquier punto de la barra (o de los tiempos) salta a esa posición de la pista actual
(Player:seekTo → mpg123 "JUMP <s>s"). La barra no avanza sola (tinta electrónica: no se repinta cada
segundo); se actualiza al redibujar la pantalla que la contiene (on_change).
La usan el panel de controles (main.lua) y la barra del reproductor del plugin "inicio" (inicio_ui.lua).
--]]--

local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local ProgressWidget = require("ui/widget/progresswidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local Barra = InputContainer:extend{
    P = nil,           -- musica_player
    width = nil,
    on_change = nil,   -- tras saltar (para redibujar)
    font_size = 14,
}

function Barra:init()
    local P = self.P
    local dur = P:duration()
    local pos = math.min(P:position(), dur > 0 and dur or math.huge)
    local face = Font:getFace("cfont", self.font_size)
    local izq = TextWidget:new{ text = P.fmtTime(pos), face = face }
    local der = TextWidget:new{ text = dur > 0 and P.fmtTime(dur) or "--:--", face = face }
    local hueco = math.max(0, self.width - izq:getSize().w - der:getSize().w)
    self[1] = VerticalGroup:new{
        align = "left",
        VerticalSpan:new{ width = 6 },
        ProgressWidget:new{ width = self.width, height = 18, percentage = dur > 0 and pos / dur or 0 },
        VerticalSpan:new{ width = 2 },
        HorizontalGroup:new{ izq, HorizontalSpan:new{ width = hueco }, der },
    }
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self[1]:getSize().h }
    self.ges_events = {
        TocarBarra = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
    }
end

function Barra:onTocarBarra(_, ges)
    local P = self.P
    local dur = P:duration()
    if P.state == "stopped" or dur <= 0 then return true end
    local f = (ges.pos.x - self.dimen.x) / self.width
    f = math.max(0, math.min(1, f))
    P:seekTo(f * dur)
    if self.on_change then self.on_change() end
    return true
end

return Barra

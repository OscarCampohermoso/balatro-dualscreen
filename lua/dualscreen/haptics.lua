-- balatro-dualscreen -- capability-gated handheld haptics via Android Vibrator.
--
-- Built-in handheld controllers on Android rarely expose SDL joystick rumble,
-- so vanilla's G.VIBRATION (controller rumble) and G.MOBILE_VIBRATION_QUEUE
-- produce no physical feedback. Routing card taps, hand plays/discards and
-- scoring juice pulses through Android's Vibrator service gives crisp tactile
-- feedback on devices that carry a vibration motor, and is a complete no-op on
-- devices that do not.

local haptics = {}

local bridge = require("dualscreen.bridge")
local settings = require("dualscreen.settings")

local MIN_GAP = 0.045
local last_at = 0
local last_vib = 0
local wrapped_actions = false

local function can_fire()
    if not bridge.has_vibrator() or not settings.haptics() then
        return false
    end
    local now = (love and love.timer and love.timer.getTime()) or 0
    if now - last_at < MIN_GAP then
        return false
    end
    last_at = now
    return true
end

function haptics.tap()
    if can_fire() then
        bridge.vibrate(11, 58)
    end
end

function haptics.action()
    if can_fire() then
        bridge.vibrate(20, 130)
    end
end

function haptics.update()
    if not G then return end

    if not wrapped_actions and G.FUNCS
       and G.FUNCS.play_cards_from_highlighted
       and G.FUNCS.discard_cards_from_highlighted then
        wrapped_actions = true
        local orig_play = G.FUNCS.play_cards_from_highlighted
        G.FUNCS.play_cards_from_highlighted = function(...)
            haptics.action()
            return orig_play(...)
        end
        local orig_discard = G.FUNCS.discard_cards_from_highlighted
        G.FUNCS.discard_cards_from_highlighted = function(...)
            haptics.action()
            return orig_discard(...)
        end
    end

    if not bridge.has_vibrator() or not settings.haptics() then
        G.MOBILE_VIBRATION_QUEUE = 0
        last_vib = G.VIBRATION or 0
        return
    end

    local mq = G.MOBILE_VIBRATION_QUEUE or 0
    if mq > 0 then
        G.MOBILE_VIBRATION_QUEUE = 0
        if can_fire() then
            if mq >= 2 then
                bridge.vibrate(18, 120)
            else
                bridge.vibrate(11, 60)
            end
        end
    end

    local v = G.VIBRATION or 0
    if v > last_vib + 0.15 and can_fire() then
        local strength = math.min(v - last_vib, 2.0)
        local ms = math.floor(10 + strength * 8)
        local amp = math.floor(65 + strength * 65)
        bridge.vibrate(ms, math.min(amp, 200))
    end
    last_vib = v
end

return haptics

-- balatro-dualscreen-thor -- controller navigation for the hand on screen 2.
--
-- WHY THIS EXISTS. Vanilla navigates the hand by focusing card nodes out of
-- G.DRAW_HASH. The hand is deliberately kept OUT of that hash, because
-- leaving it in made invisible cards touchable at their old screen-1
-- positions. So screen-1 focus navigation has nothing to land on and card
-- selection by controller stops working. Putting the cards back is not an
-- option -- that is the phantom-touch bug.
--
-- So this keeps its own cursor over the hand and feeds the SAME semantic
-- events the touch path uses. One handler for "select card 3", whichever
-- device asked.
--
-- THE DIVISION OF LABOUR, which is the part to get right:
--
--   left / right        ours    -- move the hand cursor
--   A                   ours    -- stage / unstage the focused card
--   X                   ours    -- play hand
--   Y                   ours    -- discard
--   up / down           VANILLA -- so the player can still reach screen-1 UI
--   B and everything    VANILLA -- back/cancel keeps its normal meaning
--
-- An earlier version gated on `G.CONTROLLER.focused.target == nil`, reasoning
-- that we should only act when the game's focus was idle. On hardware that is
-- never true -- something on screen 1 always holds focus -- so nothing was
-- ever consumed. Left/right did nothing and B fell through to vanilla's
-- deselect. Hence the explicit split above: we own the horizontal axis and the
-- action buttons, vanilla keeps the vertical axis and cancel.
--
-- INPUT ARRIVES BY MORE THAN ONE ROUTE. On this device the D-pad is delivered
-- as KEYBOARD arrow keys rather than gamepad buttons, and the analog stick as
-- axis events. All three routes are handled, because which one a given pad
-- uses is not knowable in advance.

local gamepad = {}

gamepad.cursor = 1

-- Does the hand cursor own horizontal navigation right now?
--
-- Since panel-drawn nodes became pressable, VANILLA focus
-- navigation genuinely works on jokers, consumables, pack cards -- and on the
-- hand cards themselves, which are in G.MOVEABLES and pass is_node_focusable
-- (`node.area == G.hand`, controller.lua:1090). Two navigation systems were
-- now live at once, and the result was two selections on screen: the
-- stick moved vanilla's focus onto a joker or a second hand card while this
-- module's cursor stayed lit on its own card.
--
-- So ownership is now explicit, one owner at a time:
--
--   engaged       this module owns left/right and A; vanilla's focus target
--                 is kept clear.
--   disengaged    vanilla owns everything; our cursor shows nothing.
--
-- HANDOVERS, all in sync_focus and the input hooks:
--   * vanilla focus MOVES to a non-hand node  -> disengage (the player
--     navigated up/away with the stick).
--   * vanilla focus LANDS on a hand card      -> adopt it: our cursor takes
--     its rank and vanilla's focus is cleared (the player came back down).
--   * the d-pad presses left/right            -> force re-engage. The d-pad
--     is the hand's home input and must never feel dead.
--
-- Change-detected, not presence-detected: something on screen 1 can hold a
-- stale focus target for long stretches (the cursor parked over a focusable),
-- and disengaging on mere existence made the hand cursor unusable.
gamepad.engaged = true

-- OFF for release. This gates the axis dump below, which logs ~2.5 lines a
-- second -- discovery instrumentation from working out this pad's stick
-- mapping, and the loudest thing in logcat by a distance.
--
-- Kept rather than deleted, because the next person with a different
-- controller will need exactly it. Set true, rebuild, and every axis, hat and
-- button is dumped as you move them.
gamepad.DEBUG = false

local function log(msg)
    if gamepad.DEBUG and DS and DS.log then DS.log("gamepad: " .. tostring(msg)) end
end

local function in_hand_context()
    return DS and DS.active
       and G and G.STAGE == G.STAGES.RUN
       and G.hand and G.hand.cards and #G.hand.cards > 0
       and not G.OVERLAY_MENU
       and not (G.SETTINGS and G.SETTINGS.paused)
end

function gamepad.clamp()
    local n = (G and G.hand and G.hand.cards) and #G.hand.cards or 0
    if n == 0 then
        gamepad.cursor = 1
        return
    end
    if gamepad.cursor < 1 then gamepad.cursor = n end
    if gamepad.cursor > n then gamepad.cursor = 1 end
end

--- The card the controller cursor is over, or nil.
function gamepad.focused_card()
    if not in_hand_context() then return nil end
    gamepad.clamp()
    return G.hand.cards[gamepad.cursor], gamepad.cursor
end

--- Move the cursor and drive the GAME'S OWN focus/hover, rather than drawing
--- an indicator of our own.
---
--- Card:hover (card.lua:4306) does all of it: juice_up for the flash, the
--- paper1 sound, focused_ui via G.UIDEF.card_focus_ui when states.focus.is is
--- set, and the tooltip via G.UIDEF.card_h_popup + Node.hover. Replicating any
--- of that by hand would drift from the game; asking the game to do it cannot.
local function set_focus(card, on)
    if not card then return end
    if card.states and card.states.focus then
        card.states.focus.is = on and true or false
    end
    if on then
        if card.hover then pcall(card.hover, card) end
    else
        if card.stop_hover then pcall(card.stop_hover, card) end
    end
end

local function move(delta)
    local prev = gamepad.focused_card()
    gamepad.cursor = gamepad.cursor + delta
    gamepad.clamp()
    local now = gamepad.focused_card()
    if prev ~= now then
        set_focus(prev, false)
        set_focus(now, true)
    end
    log("cursor -> " .. gamepad.cursor)
end

-- Vanilla's focus target as of the last tick, for change detection.
local last_vt = nil

--- Take ownership: our cursor becomes the one selection on screen.
--- Clearing vanilla's focus target is what prevents the double indicator.
function gamepad.engage()
    gamepad.engaged = true
    last_vt = nil
    local c = G and G.CONTROLLER
    local vt = c and c.focused and c.focused.target
    if vt and vt.states and vt.states.focus then
        vt.states.focus.is = false
    end
    if c and c.focused then c.focused.target = nil end
end

--- Per-tick reconciler: negotiate ownership with vanilla's focus, then keep
--- exactly one visual selection alive.
function gamepad.sync_focus()
    local c = G and G.CONTROLLER
    local vt = c and c.focused and c.focused.target or nil

    if vt ~= last_vt then
        last_vt = vt
        if vt and in_hand_context() then
            if vt.area == G.hand then
                -- Vanilla navigated onto a hand card: adopt it. Our cursor
                -- takes over at that card and vanilla's focus is cleared, so
                -- the selection stays singular through the handover.
                for i, cd in ipairs(G.hand.cards) do
                    if cd == vt then gamepad.cursor = i break end
                end
                if vt.states and vt.states.focus then
                    vt.states.focus.is = false
                end
                c.focused.target = nil
                last_vt = nil
                gamepad.engaged = true
            else
                -- Vanilla's focus moved somewhere real -- the player
                -- navigated away from the hand. Stand down.
                gamepad.engaged = false
            end
        end
    end

    local using_pad = c and c.HID and c.HID.controller
    local card = (using_pad and gamepad.engaged) and gamepad.focused_card() or nil
    if card == gamepad._focused then
        return
    end
    set_focus(gamepad._focused, false)
    gamepad._focused = card
    set_focus(card, true)
end

--------------------------------------------------------------------------
-- HOLD A TO CARRY A CARD, left/right to move it.
--
-- Vanilla has no controller reordering at all -- it is a mouse/touch gesture
-- only -- but drag-to-reorder matters mechanically, because hand order decides
-- scoring. With the hand on screen 2 and the pad as the primary input, leaving
-- it out would make the pad strictly worse than the touchscreen.
--
-- HOW THE ORDER IS STORED. CardArea:align_cards assigns each card's T.x FROM
-- ITS ARRAY INDEX and then sorts by T.x (cardarea.lua:455 then :448), so the
-- array order is the hand order and swapping T.x alone achieves nothing -- the
-- next align overwrites it. That is why the TOUCH drag works differently: a
-- dragged card is skipped by that loop (`if not card.states.drag.is`), keeps
-- the x the finger gave it, and the sort picks up the new position. For a
-- discrete swap the array is the thing to change.
--
-- A is press-and-release rather than press-to-act, so one button can do both
-- jobs: release without having moved is a stage/unstage, release after moving
-- is the end of a carry.
--------------------------------------------------------------------------

local a_held = false
local a_moved = false

--- Swap the focused card with its neighbour and keep the cursor on it.
local function carry(delta)
    local cards = G and G.hand and G.hand.cards
    if not cards then return false end
    local i = gamepad.cursor
    local j = i + delta
    if j < 1 or j > #cards then return false end

    cards[i], cards[j] = cards[j], cards[i]
    gamepad.cursor = j
    if G.hand.align_cards then pcall(G.hand.align_cards, G.hand) end
    log(("carried card %d -> %d"):format(i, j))
    return true
end

local function act(name, arg)
    local events = require("dualscreen.events")
    log(name .. " at cursor " .. gamepad.cursor)
    events.dispatch({ name = name, arg = arg })
end

--- Shared handler. `code` is already normalised to one of
--- left / right / a / x / y. Returns true if consumed.
local function handle(code)
    if not in_hand_context() then
        return false
    end
    -- Disengaged: vanilla owns navigation and the press. Only X and Y stay
    -- ours -- play/discard are global actions, not selections.
    if not gamepad.engaged and (code == "left" or code == "right" or code == "a") then
        return false
    end
    gamepad.clamp()

    if code == "left" then
        if a_held then a_moved = carry(-1) or a_moved else move(-1) end
        return true
    elseif code == "right" then
        if a_held then a_moved = carry(1) or a_moved else move(1) end
        return true
    elseif code == "a" then
        -- Press only ARMS the carry. The stage/unstage happens on release, and
        -- only if the card was not moved -- see gamepad.released.
        a_held, a_moved = true, false
        return true
    elseif code == "x" then
        act("PLAY_HAND"); return true
    elseif code == "y" then
        act("DISCARD_HAND"); return true
    end
    return false
end

local ARROW_TO_DPAD = {
    up    = "dpup",
    down  = "dpdown",
    left  = "dpleft",
    right = "dpright",
}

local function ensure_controller_hid(c, btn)
    if not c then return end
    if c.set_HID_flags then
        pcall(c.set_HID_flags, c, "button", btn)
    end
    if c.HID then
        c.HID.controller = true
        c.HID.dpad = true
    end
    if c.GAMEPAD and not c.GAMEPAD.object and love.joystick then
        for _, j in ipairs(love.joystick.getJoysticks() or {}) do
            if j:isGamepad() then
                c.GAMEPAD.object = j
                break
            end
        end
    end
end

--- Should horizontal D-pad presses re-engage the hand right now?
--- Only when already engaged or when vanilla holds no focus target at all --
--- if the player navigated UP onto consumables, jokers, or pack cards, left
--- and right must step across THAT row rather than yanking back to the hand.
local function should_claim_horizontal()
    if not in_hand_context() then return false end
    if gamepad.engaged then return true end
    local c = G and G.CONTROLLER
    return not (c and c.focused and c.focused.target)
end

--- love.gamepadpressed route.
function gamepad.pressed(button)
    log("gamepadpressed " .. tostring(button))
    if button == "a" or button == "b" then
        local ok, took = pcall(gamepad.pack_shortcut, button)
        if ok and took then return true end
        if button == "b" then
            ok, took = pcall(gamepad.go_down)
            if ok and took then gamepad._swallow_b = true; return true end
        end
    end
    local code =
        (button == "dpleft"  and "left")  or
        (button == "dpright" and "right") or
        (button == "a" and "a") or
        (button == "x" and "x") or
        (button == "y" and "y") or nil
    if not code then return false end
    if (code == "left" or code == "right") and should_claim_horizontal() then
        gamepad.engage()
    end
    return handle(code)
end

--- Route for synthetic dpleft/dpright presses -- the analog stick, which
--- vanilla converts to button presses in handle_axis_buttons. Called from the
--- Controller:button_press_update wrap in init.lua. Deliberately does NOT
--- force-engage: the stick is also how the player navigates the rest of the
--- UI, so when disengaged it stays vanilla's.
function gamepad.route(code)
    return handle(code)
end

--- Does the hand cursor currently own horizontal presses?
function gamepad.owns_horizontal()
    return gamepad.engaged and in_hand_context()
end

--- Release route. A that never moved a card is an ordinary stage/unstage.
function gamepad.released(button)
    if button == "a" and gamepad._swallow_a then gamepad._swallow_a = false; return true end
    if button == "b" and gamepad._swallow_b then gamepad._swallow_b = false; return true end
    if button ~= "a" then return false end
    local was_held, moved = a_held, a_moved
    a_held, a_moved = false, false
    if not was_held then return false end
    if not in_hand_context() or not gamepad.engaged then return false end
    if moved then
        log("carry ended")
        return true
    end
    -- 0-based over the wire, so touch and pad share one handler.
    act("TOGGLE_CARD", tostring(gamepad.cursor - 1))
    return true
end

--- love.keypressed route. Handheld D-pads often arrive as arrow keys, which
--- vanilla's key_press_update ignores (and worse: love.keypressed flips HID
--- to 'key', clearing controller focus). Route all four arrows as real D-pad
--- buttons unless a text input field has focus.
function gamepad.keypressed(key)
    local btn = ARROW_TO_DPAD[key]
    if not btn then return false end
    local c = G and G.CONTROLLER
    if c and c.text_input_hook then return false end

    log("keypressed " .. tostring(key) .. " -> " .. btn)
    ensure_controller_hid(c, btn)

    local code =
        (key == "left"  and "left")  or
        (key == "right" and "right") or nil
    if code and should_claim_horizontal() then
        gamepad.engage()
        return handle(code)
    end

    if c and c.button_press then
        local pressed = c.pressed_buttons and c.pressed_buttons[btn]
        local held = c.held_buttons and c.held_buttons[btn]
        if not pressed and not held then
            pcall(c.button_press, c, btn)
        end
    end
    return true
end

--- love.keyreleased twin for arrow-key D-pads so hold-repeat terminates cleanly.
function gamepad.keyreleased(key)
    local btn = ARROW_TO_DPAD[key]
    if not btn then return false end
    local c = G and G.CONTROLLER
    if c and c.text_input_hook then return false end
    if c and c.button_release then
        pcall(c.button_release, c, btn)
    end
    return true
end

--- Unconditional axis dump. Runs before ANY gating, because an earlier
--- version sat behind in_hand_context() and logged nothing whenever the player
--- was not already in a dealt hand -- which is exactly when you are trying to
--- discover the mapping.
function gamepad.dump_axes()
    if not gamepad.DEBUG then return end

    -- HEARTBEAT. Logs once a second no matter what, so "no output" can be told
    -- apart from "this function is never called" -- which is the ambiguity that
    -- has cost several rounds here.
    local t = love.timer.getTime()
    if not gamepad._hb or t - gamepad._hb > 1.0 then
        gamepad._hb = t
        local src = "none"
        local pad0 = G and G.CONTROLLER and G.CONTROLLER.GAMEPAD and G.CONTROLLER.GAMEPAD.object
        if pad0 then src = "CONTROLLER.GAMEPAD.object" end
        if not pad0 then
            for _, j in ipairs(love.joystick and love.joystick.getJoysticks() or {}) do
                if j:isGamepad() then pad0 = j; src = "getJoysticks fallback" break end
            end
        end
        local lx = "n/a"
        if pad0 and pad0.getGamepadAxis then
            local okx, v = pcall(pad0.getGamepadAxis, pad0, "leftx")
            if okx then lx = string.format("%.2f", v) end
        end
        log(("HB pad=%s src=%s leftx=%s hand=%s active=%s")
            :format(tostring(pad0 ~= nil), src, lx,
                    tostring(in_hand_context()), tostring(DS and DS.active)))
    end

    local pad = G and G.CONTROLLER and G.CONTROLLER.GAMEPAD and G.CONTROLLER.GAMEPAD.object
    if not pad then
        for _, j in ipairs(love.joystick and love.joystick.getJoysticks() or {}) do
            if j:isGamepad() then pad = j break end
        end
    end
    if not pad then return end

        local moved, parts = false, {}
        local n = pad.getAxisCount and pad:getAxisCount() or 0
        for i = 1, n do
            local okr, v = pcall(pad.getAxis, pad, i)
            if okr and type(v) == "number" then
                if math.abs(v) > 0.5 then moved = true end
                parts[#parts + 1] = ("raw%d=%.2f"):format(i, v)
            end
        end
        for _, nm in ipairs({ "leftx", "lefty", "rightx", "righty",
                              "triggerleft", "triggerright" }) do
            local okn, v = pcall(pad.getGamepadAxis, pad, nm)
            if okn and type(v) == "number" then
                if math.abs(v) > 0.5 then moved = true end
                parts[#parts + 1] = ("%s=%.2f"):format(nm, v)
            end
        end
        local hats = {}
        local hn = pad.getHatCount and pad:getHatCount() or 0
        for i = 1, hn do
            local okh, h = pcall(pad.getHat, pad, i)
            if okh then
                hats[#hats + 1] = ("hat%d=%s"):format(i, tostring(h))
                if h and h ~= "c" then moved = true end
            end
        end
        if moved and (not gamepad._last_dump or
                      love.timer.getTime() - gamepad._last_dump > 0.4) then
            gamepad._last_dump = love.timer.getTime()
            log("AXES " .. table.concat(parts, " ") ..
                (#hats > 0 and ("  " .. table.concat(hats, " ")) or ""))
        end
end

--------------------------------------------------------------------------
-- DETERMINISTIC SPATIAL NAVIGATION BETWEEN HAND, PACKS, CONSUMABLES & JOKERS.
--
-- Vanilla's Controller:update_focus(dir) has two blind spots here:
--   1. While this module owns the hand, vanilla's focused.target is nil and
--      G.CURSOR sits wherever it was last parked, so UP measured from a stale
--      point.
--   2. Nodes without focus_args.nav (every Card in G.consumeables and G.jokers)
--      are only eligible for 'U'/'D' inside a 45-degree cone (|dx| <= |dy|,
--      controller.lua:1406). Because G.consumeables is parked at the far right
--      (either top-right of screen 2, or underneath a widened joker row on
--      screen 1), |dx| exceeds |dy| from most of the hand AND from centered
--      jokers -- leaving consumables in a geometric dead zone.
--
-- Explicit tier routing makes every press deterministic in both settings modes
-- (consumables on screen 2 or on screen 1, wide jokers on or off) as well as
-- inside Arcana/Spectral booster packs.
--------------------------------------------------------------------------

local function tile_scale()
    return (G.TILESCALE or 1) * (G.TILESIZE or 20)
end

--- Park G.CURSOR on `node`'s focus point, in absolute tiles.
local function park_cursor_on(c, node)
    if not node or not node.put_focused_cursor then return end
    local ok, px, py = pcall(node.put_focused_cursor, node)
    if not ok or not px then return end
    local s = tile_scale()
    c:update_cursor({ x = px / s, y = py / s })
end

--- Hand vanilla focus to `node`, mirroring Controller:update_focus's end state.
local function focus_node(c, node)
    local prev = c.focused.target
    if prev and prev.states and prev.states.focus then
        prev.states.focus.is = false
    end
    c.focused.prev_target = prev
    c.focused.target = node
    last_vt = node
    node.states.focus.can = true
    node.states.focus.is = true
    if c.HID then
        c.HID.controller = true
        c.HID.dpad = true
    end
    c:update_cursor()
    if prev ~= node and G then
        G.VIBRATION = (G.VIBRATION or 0) + 0.7
    end
end

local function consumables_on_panel()
    local ok, sections = pcall(require, "dualscreen.sections")
    return ok and sections.consumables_on_panel and sections.consumables_on_panel()
end

local function pack_uses_hand()
    local ok, sections = pcall(require, "dualscreen.sections")
    return ok and sections.pack_uses_hand and sections.pack_uses_hand()
end

local function larger_jokers_on()
    local ok, settings = pcall(require, "dualscreen.settings")
    return ok and settings.larger_jokers and settings.larger_jokers()
end

local function focusable(c, node)
    if not node or node.REMOVED or not node.states then return false end
    local ok, res = pcall(c.is_node_focusable, c, node)
    return ok and res
end

local function focusable_cards(c, area)
    local out = {}
    local cards = area and area.cards
    if not cards then return out end
    for _, cd in ipairs(cards) do
        if focusable(c, cd) then out[#out + 1] = cd end
    end
    return out
end

-- Remembered so going hand -> consumables -> hand -> consumables returns to
-- the same consumable instead of always the first.
gamepad._last_cons = nil

local function pick_consumable(c)
    local list = focusable_cards(c, G.consumeables)
    if #list == 0 then return nil end
    local last = gamepad._last_cons
    if last then
        for _, cd in ipairs(list) do
            if cd == last then return cd end
        end
    end
    return list[1]
end

local function nearest_in_area(c, area, from)
    local list = focusable_cards(c, area)
    if #list == 0 then return nil end
    local fx = from and from.T and (from.T.x + from.T.w / 2) or 0
    local best, bd = nil, math.huge
    for _, cd in ipairs(list) do
        if cd.T then
            local d = math.abs(cd.T.x + cd.T.w / 2 - fx)
            if d < bd then best, bd = cd, d end
        end
    end
    return best or list[1]
end

local function step_in_area(c, area, cur, delta)
    local list = focusable_cards(c, area)
    for i, cd in ipairs(list) do
        if cd == cur then
            return list[i + delta], i, #list
        end
    end
    return nil, 0, #list
end

local function disengage_to(c, node)
    if gamepad._focused then
        set_focus(gamepad._focused, false)
        gamepad._focused = nil
    end
    local hc = gamepad.focused_card()
    if hc then set_focus(hc, false) end
    gamepad.engaged = false
    focus_node(c, node)
    if G.consumeables and node.area == G.consumeables then
        gamepad._last_cons = node
    end
end

local function return_to_hand(c)
    gamepad.engage()
    local card = gamepad.focused_card()
    if card then park_cursor_on(c, card) end
    gamepad.sync_focus()
end

--- Arcana / Spectral packs. The hand is raised above the pack row, so a Tarot
--- like Death or The Hanged Man is two rows away from the cards it needs.
---   (A) on an already-armed Tarot that cannot be used yet -> jump to the hand
---   (B) from the hand                                      -> back to that Tarot
--- Returns true when the press was ours (vanilla must not see it).
function gamepad.pack_shortcut(button)
    local c = G and G.CONTROLLER
    if not c or not in_hand_context() or not pack_uses_hand() or not G.pack_cards then
        return false
    end
    local ft = c.focused and c.focused.target
    if button == "a" then
        -- A focused pack card already shows its USE button; "armed" means focused.
        if gamepad.engaged or not ft or ft.area ~= G.pack_cards then
            return false
        end
        local cons = ft.ability and ft.ability.consumeable
        if not (cons and cons.max_highlighted) then return false end
        local ok, usable = pcall(ft.can_use_consumeable, ft, true)
        if ok and usable then return false end  -- ready: vanilla A uses it
        gamepad._pack_card = ft
        return_to_hand(c)
        gamepad._swallow_a = true
        return true
    elseif button == "b" then
        if not gamepad.engaged then return false end
        local tgt = gamepad._pack_card
        if not (tgt and not tgt.REMOVED and tgt.area == G.pack_cards and focusable(c, tgt)) then
            tgt = nearest_in_area(c, G.pack_cards, gamepad.focused_card())
        end
        if not tgt then return false end
        disengage_to(c, tgt)
        gamepad._swallow_b = true
        return true
    end
    return false
end

--- Shop: your jokers/consumables sit on screen 1, the shop rows on screen 2, and
--- vanilla's Down from an owned card drops focus altogether -- the next press
--- then lands back on an owned Tarot, where LB is SELL, while you think the
--- cursor is in the shop. Route Down into the shop and Up back out.
local function shop_navigate(c, dir)
    if not (DS and DS.active and G and G.STATE == G.STATES.SHOP and not G.OVERLAY_MENU) then
        return false
    end
    local ft = c.focused and c.focused.target
    local area = ft and ft.area
    if not area then return false end
    if dir == "D" and (area == G.jokers or area == G.consumeables) then
        for _, a in ipairs({ G.shop_jokers, G.shop_vouchers, G.shop_booster }) do
            local n = nearest_in_area(c, a, ft)
            if n then focus_node(c, n); return true end
        end
    elseif dir == "U" and area == G.shop_jokers then
        local n = nearest_in_area(c, G.jokers, ft) or pick_consumable(c)
        if n then focus_node(c, n); return true end
    end
    return false
end

--- Called from the Controller:navigate_focus wrap. Returns true if handled.
function gamepad.navigate(c, dir)
    if dir and c and c.focused and shop_navigate(c, dir) then return true end
    if not dir or not c or not c.focused or not in_hand_context() then
        return false
    end
    local ft = c.focused.target

    -- 1. Starting from the hand cursor.
    if gamepad.engaged and (ft == nil or ft.area == G.hand) then
        if dir ~= "U" then
            if dir == "D" then
                local card = gamepad.focused_card()
                -- Arcana / Spectral: the hand is raised ABOVE the pack row
                -- (cardarea.lua:450), so Down from the hand reaches the pack.
                if pack_uses_hand() then
                    local p = nearest_in_area(c, G.pack_cards, card)
                    if p then disengage_to(c, p); return true end
                end
                if card then park_cursor_on(c, card) end
            end
            return false
        end

        local card = gamepad.focused_card()

        local cons = pick_consumable(c)
        local joker = nearest_in_area(c, G.jokers, card)
        if cons then
            local hand_n = #(G.hand and G.hand.cards or {})
            local right_half = hand_n > 0 and gamepad.cursor > math.ceil(hand_n / 2)
            if consumables_on_panel() or larger_jokers_on()
               or not joker or right_half then
                disengage_to(c, cons)
                return true
            end
        end
        if joker then
            disengage_to(c, joker)
            return true
        end
        if card then park_cursor_on(c, card) end
        return false
    end

    -- 2. Starting from an Arcana / Spectral booster pack row.
    if ft and G.pack_cards and ft.area == G.pack_cards and pack_uses_hand() then
        if dir == "L" or dir == "R" then
            local nxt = step_in_area(c, G.pack_cards, ft, dir == "L" and -1 or 1)
            if nxt then disengage_to(c, nxt) end
            return true
        elseif dir == "U" then
            return_to_hand(c)
            return true
        end
        -- Down: vanilla reaches the Skip button below the pack row.
    end

    -- 3. Starting from G.consumeables (whether drawn on screen 2 or screen 1).
    if ft and G.consumeables and ft.area == G.consumeables then
        gamepad._last_cons = ft
        if dir == "L" or dir == "R" then
            local nxt, idx = step_in_area(c, G.consumeables, ft, dir == "L" and -1 or 1)
            if nxt then
                disengage_to(c, nxt)
                return true
            end
            if dir == "L" and idx == 1 then
                local jlist = focusable_cards(c, G.jokers)
                if #jlist > 0 then
                    disengage_to(c, jlist[#jlist])
                    return true
                end
            end
            return true
        elseif dir == "U" then
            local j = nearest_in_area(c, G.jokers, ft)
            if j then disengage_to(c, j) end
            return true
        elseif dir == "D" then
            return_to_hand(c)
            return true
        end
    end

    -- 4. Starting from G.jokers.
    if ft and G.jokers and ft.area == G.jokers then
        if dir == "L" or dir == "R" then
            local nxt, idx, total = step_in_area(c, G.jokers, ft, dir == "L" and -1 or 1)
            if nxt then
                disengage_to(c, nxt)
                return true
            end
            if dir == "R" and idx == total then
                local clist = focusable_cards(c, G.consumeables)
                if #clist > 0 then
                    disengage_to(c, clist[1])
                    return true
                end
                return true
            end
            -- Left edge of jokers: let vanilla reach Run Info / Options.
            return false
        elseif dir == "D" then
            local cons = pick_consumable(c)
            if cons and (consumables_on_panel() or larger_jokers_on()) then
                disengage_to(c, cons)
                return true
            end
            return_to_hand(c)
            return true
        end
    end

    -- 5. Starting from Sort Hand / Play / Discard cluster below the hand.
    if ft and G.buttons and ft.UIBox == G.buttons and dir == "U" then
        return_to_hand(c)
        return true
    end

    return false
end

--- The analog stick needs no polling here any more.
---
--- poll_axis is retired. Vanilla already converts stick deflection
--- into dpleft/dpright button presses every frame (update_axis ->
--- handle_axis_buttons, controller.lua:561-573), and those now arrive at this
--- module through the Controller:button_press_update wrap in init.lua. Polling
--- the axis here AS WELL meant one stick flick was handled twice -- once by
--- us, once by vanilla's conversion -- which is precisely the "second
--- selection appears when moving left/right on the stick" report.

--------------------------------------------------------------------------
-- BOTTOM-SCREEN BUTTONS: (A) PIP, AUTO-FOCUS, AND "CURSOR IS UP THERE".
--
-- Vanilla gives Play/Discard an (X)/(Y) pip but select_blind and cash_out have
-- no focus_args, so nothing says A presses them and, with the hand gone from
-- screen 1, it is hard to tell whether the cursor is up top or down here.
-- UIElement:update runs config.func every frame, so adding focus_args + func
-- to the live config is enough for vanilla's own set_button_pip to build it.
--------------------------------------------------------------------------

local PIP_BUTTONS = { select_blind = "select", cash_out = "cash" }
local SKIP_KEYS = { h_popup = true, d_popup = true, button_pip = true, parent = true,
                    UIBox = true, area = true, role = true }
local pip_tick = 0
local pack_focused = nil

local function find_buttons(node, depth, found)
    if type(node) ~= "table" or node.REMOVED or depth > 14 then return end
    local cfg = node.config
    local kind = cfg and PIP_BUTTONS[cfg.button]
    if kind then
        found[kind] = found[kind] or node
        -- cash_out already carries focus_args = {snap_to = true}: keep that,
        -- add the pip fields beside it.
        local fa = cfg.focus_args
        if not cfg.func and not (fa and fa.button) then
            fa = fa or {}
            fa.button, fa.orientation, fa.offset = "a", "cri", { x = -0.15, y = 0 }
            -- Pip only. Left unregistered, UIElement:set_values would also bind
            -- A to this node in the controller's button registry, and that
            -- binding outlives the button's usefulness: after a Skip the stale
            -- entry on the skipped blind swallowed every A press.
            fa.registered = true
            fa._ds_pip = true
            cfg.focus_args = fa
            cfg.func = "set_button_pip"
        end
    elseif cfg and cfg.focus_args and cfg.focus_args._ds_pip then
        -- The button went inactive (skipped / upcoming blind): drop our pip.
        local ch = node.children
        if ch and ch.button_pip then ch.button_pip:remove(); ch.button_pip = nil end
        cfg.focus_args, cfg.func = nil, nil
    end
    local ch = node.children
    if type(ch) == "table" then
        for k, sub in pairs(ch) do
            if not SKIP_KEYS[k] then find_buttons(sub, depth + 1, found) end
        end
    end
end

--- Per-tick (cheap: only walks UI in the two states that have the buttons).
function gamepad.decorate()
    if not (DS and DS.active and G and G.STAGE == G.STAGES.RUN and G.STATE and G.STATES) then
        return
    end
    local st = G.STATE

    -- Scoring: screen 2 stacks chips x mult directly above the hand, so the
    -- card popup left by the hand cursor lands on top of the result. Drop it
    -- for the scoring/dealing states; the next hover brings it back.
    if (st == G.STATES.HAND_PLAYED or st == G.STATES.DRAW_TO_HAND)
       and G.hand and G.hand.cards then
        for _, card in ipairs(G.hand.cards) do
            if card.children.h_popup then
                card.children.h_popup:remove()
                card.children.h_popup = nil
                card.config.h_popup, card.config.h_popup_config = nil, nil
            end
        end
    end

    -- Arcana / Spectral: land on the first Tarot as soon as the row has settled.
    -- Vanilla's own recall fires on a timer and is dropped if the cards are
    -- still moving, which left the hand cursor armed -- so the first A selected
    -- a hand card instead of working the pack.
    if (st == G.STATES.TAROT_PACK or st == G.STATES.SPECTRAL_PACK) and G.pack_cards then
        local c = G.CONTROLLER
        if pack_focused ~= G.pack_cards and c and c.HID and c.HID.controller
           and in_hand_context() and not c.focused.target then
            local card = G.pack_cards.cards and G.pack_cards.cards[1]
            local t, vt = card and card.T, card and card.VT
            if card and t and vt and focusable(c, card)
               and math.abs(t.x - vt.x) < 0.05 and math.abs(t.y - vt.y) < 0.05 then
                pack_focused = G.pack_cards
                disengage_to(c, card)
            end
        end
        return
    end

    if st ~= G.STATES.BLIND_SELECT and st ~= G.STATES.ROUND_EVAL then return end
    pip_tick = pip_tick + 1
    if pip_tick % 6 ~= 1 then return end
    local found = {}
    for _, box in pairs(G.I and G.I.UIBOX or {}) do
        if type(box) == "table" and not box.REMOVED then find_buttons(box.UIRoot, 0, found) end
    end
    local want = (st == G.STATES.BLIND_SELECT) and found.select or found.cash
    local c = G.CONTROLLER
    if want and c and c.HID and c.HID.controller and not G.OVERLAY_MENU then
        -- Vanilla drops a snap onto a node that is still sliding in (the
        -- cursor lands where the node WAS, update_focus then sees no
        -- collision), so wait until it has settled, and stop the moment the
        -- player has focused anything themselves.
        local t, vt = want.T, want.VT
        local settled = t and vt and math.abs(t.x - vt.x) < 0.02 and math.abs(t.y - vt.y) < 0.02
        if settled and not c.focused.target and focusable(c, want) then
            if c.snap_to then pcall(c.snap_to, c, { node = want }) end
        end
    end
end

--------------------------------------------------------------------------
-- LB / RB BELONG TO THE FOCUSED CARD.
--
-- Vanilla binds a shoulder button to whichever button node registered LAST
-- (Controller:add_to_registry inserts at [1]), not to the card under the
-- cursor. LB is SELL on a joker/consumable and BUY AND USE on a shop
-- consumable, so with one card highlighted in your slots and another in the
-- shop, whichever got highlighted second answers -- and highlighting the shop
-- Tarot first, then an owned one, made LB sell the owned card.
--------------------------------------------------------------------------

--- Called before vanilla handles a shoulder press. Returns true when the
--- press must be swallowed.
---  * The registry entry that belongs to the focused card moves to the front,
---    so LB on a shop Tarot is BUY AND USE for THAT Tarot.
---  * LB never SELLS a card the cursor is not on: a stray highlight left on an
---    owned card (e.g. from a tap on screen 1) must not be sold by a press
---    meant for the shop. RB is left alone -- it must still USE a Tarot that
---    was highlighted before the cursor moved down to pick its targets.
function gamepad.shoulder(button)
    local c = G and G.CONTROLLER
    local reg = c and c.button_registry and c.button_registry[button]
    if not reg then return false end
    local card = c.focused and c.focused.target
    if card and card.ability then
        for i = 2, #reg do
            local n = reg[i].node
            if n and not n.REMOVED and n.config and n.config.ref_table == card then
                table.insert(reg, 1, table.remove(reg, i))
                break
            end
        end
    end
    local n = reg[1] and reg[1].node
    return button == "leftshoulder" and n and n.config
        and n.config.button == "sell_card" and n.config.ref_table ~= card
end

--- (B) from anywhere on the top screen: bring the cursor back down.
function gamepad.go_down()
    -- Inside an overlay B is vanilla's Back: let it close the menu.
    if G.OVERLAY_MENU then return false end
    local ok, sections = pcall(require, "dualscreen.sections")
    if not ok or not sections.focus_on_top(true) then return false end
    local c = G.CONTROLLER
    if in_hand_context() then
        return_to_hand(c)
        return true
    end
    local st = G.STATE
    local found = {}
    for _, box in pairs(G.I and G.I.UIBOX or {}) do
        if type(box) == "table" and not box.REMOVED then find_buttons(box.UIRoot, 0, found) end
    end
    local node = (st == G.STATES.BLIND_SELECT and found.select)
        or (st == G.STATES.ROUND_EVAL and found.cash)
        or (G.shop_jokers and G.shop_jokers.cards and G.shop_jokers.cards[1])
    if node and c.snap_to then
        pcall(c.snap_to, c, { node = node })
        return true
    end
    return false
end

return gamepad

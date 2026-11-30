-- Clean-room compatibility shim for love.platform on love-android.
--
-- Mac App Store / Apple Arcade builds of Balatro expect a host-provided
-- `love.platform` module for cloud saves and platform callbacks. Providing a
-- local love.filesystem-backed implementation lets users supply their legally
-- owned macOS App Store Balatro.app directly alongside Steam/GOG copies.

require "love.filesystem"

local M = {}
local load_cb = nil
local save_cb = nil
local pending_loads = {}
local pending_saves = {}

local function ensure_parent_dir(path)
    local dir = path:match("^(.+)/[^/]+$")
    if dir and dir ~= "" and not love.filesystem.getInfo(dir) then
        love.filesystem.createDirectory(dir)
    end
end

function M.earlyInit() end
function M.isArcade() return false end
function M.isPremium() return true end
function M.isOffline() return false end
function M.hideSplashScreen() end
function M.anyButtonPressed() return false end
function M.isFirstTimePlaying() return false end
function M.getNotchPosition() return "none" end
function M.setProfileButtonActive(_active) end
function M.authenticateLocalPlayer() end
function M.showLocalPlayerProfile() end
function M.requestReview() end
function M.requestTrackingPermission() end
function M.unlockAchievement(_id) end
function M.event(_name, ...) end

M.localGetInfo = love.filesystem.getInfo
M.localRead    = love.filesystem.read
M.localRemove  = love.filesystem.remove
M.localWrite   = love.filesystem.write

function M.setLoadGameCallback(cb)
    load_cb = cb
end

function M.loadGameFile(file)
    local info = love.filesystem.getInfo(file)
    if info ~= nil then
        local raw = love.filesystem.read(file)
        if raw ~= nil and raw ~= "" then
            pending_loads[#pending_loads + 1] = { file, 0, "", raw, nil, nil }
            return
        end
    end
    pending_loads[#pending_loads + 1] = { file, 6, "", nil, nil, nil }
end

function M.runLoadGameCallbacks()
    if not load_cb or #pending_loads == 0 then return end
    local batch = pending_loads
    pending_loads = {}
    for i = 1, #batch do
        local item = batch[i]
        load_cb(item[1], item[2], item[3], item[4], item[5], item[6])
    end
end

function M.setSaveGameCallback(cb)
    save_cb = cb
end

function M.saveGameFile(file, compressed_contents)
    ensure_parent_dir(file)
    local ok, err = love.filesystem.write(file, compressed_contents)
    pending_saves[#pending_saves + 1] = {
        file,
        ok and 0 or 2,
        err or "",
        nil,
        nil,
        nil,
    }
end

function M.resolveConflict(file, compressed_contents, _conflictId)
    ensure_parent_dir(file)
    love.filesystem.write(file, compressed_contents)
end

function M.runSaveGameCallbacks()
    if not save_cb or #pending_saves == 0 then return end
    local batch = pending_saves
    pending_saves = {}
    for i = 1, #batch do
        local item = batch[i]
        save_cb(item[1], item[2], item[3], item[4], item[5], item[6])
    end
end

if type(love) == "table" then
    love.platform = M
end

return M

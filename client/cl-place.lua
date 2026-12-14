local Config <const> = require "config.config"

--[[
    Placement mode for new cameras (exports.Place), e.g. called by an MDT tablet.
    A free camera starts at the player's view; the player moves and aims it, then confirms.
    This only returns the position: saving it is done on the server with exports.AddCamera,
    by a resource that checks the player's permission first.
]]

local Placement <const> = Config.Placement or { maxDistance = 35.0, moveSpeed = 3.0, lookSpeed = 8.0 }

local Keys <const> = {
    forward = 32,     -- W
    back = 33,        -- S
    left = 34,        -- A
    right = 35,       -- D
    up = 38,          -- E
    down = 44,        -- Q
    fast = 21,        -- SHIFT
    zoomIn = 241,     -- Scroll up
    zoomOut = 242,    -- Scroll down
    lookX = 1,        -- Mouse left/right
    lookY = 2,        -- Mouse up/down
    confirm = 191,    -- ENTER
    cancel = 194,     -- BACKSPACE
    exit = 200,       -- ESC
}

local placing = false

---@param value number
---@param min number
---@param max number
---@return number
local function clamp(value, min, max)
    return math.max(min, math.min(max, value))
end

---Lets the player position and aim a new camera in the world.
---Blocks until the player confirms or cancels, so call it from a thread or a NUI callback.
---@return { coords: vector3, rot: vector3, fov: number }|nil result Nil when cancelled
---@return string? error "busy" when placement or the camera viewer is already running
exports("Place", function()
    if placing or IsPauseMenuActive() then return nil, "busy" end
    if exports[cache.resource]:IsOpen() then return nil, "busy" end
    placing = true

    local defaults = Config.Defaults
    local coords = GetFinalRenderedCamCoord()
    local start = GetFinalRenderedCamRot(2)
    local pitch, yaw = clamp(start.x, defaults.pitchMin, defaults.pitchMax), start.z
    local fov, targetFov = defaults.fov, defaults.fov

    local cam = CreateCamWithParams("DEFAULT_SCRIPTED_CAMERA", coords.x, coords.y, coords.z, pitch, 0.0, yaw, fov, true, 2)
    RenderScriptCams(true, false, 0, true, true)
    FreezeEntityPosition(cache.ped, true)
    lib.showTextUI(locale("place.help"), { position = "bottom-center" })

    local result = nil
    while true do
        DisableAllControlActions(0)
        HideHudAndRadarThisFrame()

        local dt = GetFrameTime()

        -- Aim with the mouse; slower when zoomed in so fine aiming stays easy
        local sensitivity = Placement.lookSpeed * (fov / defaults.fov)
        yaw = yaw - GetDisabledControlNormal(0, Keys.lookX) * sensitivity
        pitch = clamp(pitch - GetDisabledControlNormal(0, Keys.lookY) * sensitivity, defaults.pitchMin, defaults.pitchMax)

        -- Move relative to where the camera looks (horizontal only, Q/E for height)
        local speed = Placement.moveSpeed * dt
        if IsDisabledControlPressed(0, Keys.fast) then speed = speed * Config.Controls.fastMultiplier end

        local heading = math.rad(yaw)
        local forward = vec3(-math.sin(heading), math.cos(heading), 0.0)
        local right = vec3(math.cos(heading), math.sin(heading), 0.0)
        local move = vec3(0.0, 0.0, 0.0)

        if IsDisabledControlPressed(0, Keys.forward) then move = move + forward end
        if IsDisabledControlPressed(0, Keys.back) then move = move - forward end
        if IsDisabledControlPressed(0, Keys.right) then move = move + right end
        if IsDisabledControlPressed(0, Keys.left) then move = move - right end
        if IsDisabledControlPressed(0, Keys.up) then move = move + vec3(0.0, 0.0, 1.0) end
        if IsDisabledControlPressed(0, Keys.down) then move = move - vec3(0.0, 0.0, 1.0) end

        if #move > 0.0 then
            local next = coords + (move / #move) * speed
            -- Stay within reach of the player
            local origin = GetEntityCoords(cache.ped)
            local offset = next - origin
            if #offset > Placement.maxDistance then next = origin + offset / #offset * Placement.maxDistance end
            coords = next
            SetFocusPosAndVel(coords.x, coords.y, coords.z, 0.0, 0.0, 0.0)
        end

        if IsDisabledControlJustPressed(0, Keys.zoomIn) then
            targetFov = math.max(defaults.minFov, targetFov / Config.Controls.zoomFactor)
        elseif IsDisabledControlJustPressed(0, Keys.zoomOut) then
            targetFov = math.min(defaults.maxFov, targetFov * Config.Controls.zoomFactor)
        end
        fov = fov + (targetFov - fov) * math.min(1.0, dt * Config.Controls.zoomSmooth)

        SetCamCoord(cam, coords.x, coords.y, coords.z)
        SetCamRot(cam, pitch, 0.0, yaw, 2)
        SetCamFov(cam, fov)

        -- Center dot, so the player sees where the camera points
        DrawRect(0.5, 0.5, 0.0025, 0.0045, 255, 255, 255, 200)

        if IsDisabledControlJustReleased(0, Keys.confirm) then
            result = { coords = coords, rot = vec3(pitch, 0.0, yaw), fov = math.floor(fov * 10 + 0.5) / 10 }
            break
        elseif IsDisabledControlJustReleased(0, Keys.cancel) or IsDisabledControlJustReleased(0, Keys.exit) then
            break
        end

        if IsEntityDead(cache.ped) then break end
        Wait(0)
    end

    lib.hideTextUI()
    RenderScriptCams(false, false, 0, true, true)
    DestroyCam(cam, false)
    ClearFocus()
    FreezeEntityPosition(cache.ped, false)
    placing = false

    Debug("info", "camera placement %s", result and ("confirmed at %s"):format(result.coords) or "cancelled")
    return result
end)

---Reports whether placement mode is running.
---@return boolean
exports("IsPlacing", function() return placing end)

AddEventHandler("onResourceStop", function(resource)
    if resource ~= cache.resource or not placing then return end
    lib.hideTextUI()
    RenderScriptCams(false, false, 0, true, true)
    ClearFocus()
    FreezeEntityPosition(cache.ped, false)
end)

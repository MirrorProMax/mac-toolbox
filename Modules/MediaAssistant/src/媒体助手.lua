-- 媒体助手 (Media Assistant) v1.0.0
-- 常驻后台工具：Hammerspoon 单菜单栏图标，整合两项能力
--
-- 功能一（HomePod 仅恢复）：
--   只有当「HomePod」曾是默认输出、之后掉线、又重新出现时，才自动切回。
--   手动切到耳机/其他设备时，只要HomePod仍在线，就完全不干预。
-- 功能二（亮度键控制外接显示器）：
--   拦截 F1/F2（BRIGHTNESS_DOWN/UP 及蓝牙键盘 keycode 144/145），
--   通过 DDC/CI 调节外接 HDMI 显示器，并显示 macOS 原生 OSD。
--   Apple Silicon 的 M4 内置 HDMI 口已实测 DDC 可用。
--
-- 前置工具（默认装在 ~/.local/bin，见 scripts/install-tools.sh）：
--   m1ddc   - DDC/CI 控制
--   showosd - 显示 macOS 原生亮度 OSD
--
-- 部署：由 ~/.hammerspoon/init.lua 加载器 dofile 本文件（见 scripts/deploy.sh）。
-- 权限：系统设置 > 隐私与安全性 > 辅助功能，勾选 Hammerspoon（亮度键拦截需要）。

require("hs.ipc")

-- ============ 配置区 ============
local VERSION          = "1.0.0"
local APP_NAME         = "媒体助手"
local TARGET           = "HomePod"
local M1DDC            = os.getenv("HOME") .. "/.local/bin/m1ddc"
local SHOWOSD          = os.getenv("HOME") .. "/.local/bin/showosd"
local BRIGHTNESS_STEP  = 5   -- 每次按键调整量
local BRIGHTNESS_FINE  = 1   -- Shift+Option 微调量

local log = hs.logger.new("MediaAssistant", "info")
local menu = hs.menubar.new()
local scheduleCheck
local adjustBrightness

-- ============ HomePod 仅恢复型 ============

local state = {
    wasTarget = hs.settings.get("hp_wasTarget") or false,
    gone      = hs.settings.get("hp_gone") or false,
    busy      = false,
}

local function saveState()
    hs.settings.set("hp_wasTarget", state.wasTarget)
    hs.settings.set("hp_gone", state.gone)
end

local function shortName(name)
    if not name or name == "" then return "未知" end
    if #name > 12 then return string.sub(name, 1, 11) .. "…" end
    return name
end

local function isTarget(name)
    return name ~= nil and string.find(name, TARGET, 1, true) ~= nil
end

local function findTarget()
    local devices = hs.audiodevice.allOutputDevices()
    for _, d in ipairs(devices) do
        if d:name() == TARGET then return d end
    end
    for _, d in ipairs(devices) do
        if isTarget(d:name()) then return d end
    end
    return nil
end

local function refreshMenu()
    if not menu then return end
    local dev = hs.audiodevice.defaultOutputDevice()
    local name = dev and dev:name() or "未知"
    local status
    if state.gone then
        status = "HomePod掉线"
    elseif state.wasTarget then
        status = "HomePod在线"
    else
        status = "未接管"
    end
    -- 菜单栏只保留一个固定图标（应用名），状态放进下拉菜单与 tooltip
    menu:setTitle(APP_NAME)
    menu:setTooltip(APP_NAME .. " | 音频输出: " .. name .. " | " .. status .. "\n点击查看更多")
    menu:setMenu({
        { title = APP_NAME .. " v" .. VERSION, disabled = true },
        { title = "当前输出: " .. name, disabled = true },
        { title = "HomePod状态: " .. status, disabled = true },
        { title = "-" },
        { title = "立即检查", fn = function() scheduleCheck("手动") end },
        { title = "立即切回HomePod", fn = function()
            local t = findTarget()
            if t then t:setDefaultOutputDevice()
            else hs.alert.show("HomePod当前不可用") end
        end },
        { title = "-" },
        { title = "亮度 +" .. BRIGHTNESS_STEP .. " (F2)", fn = function() adjustBrightness(BRIGHTNESS_STEP) end },
        { title = "亮度 -" .. BRIGHTNESS_STEP .. " (F1)", fn = function() adjustBrightness(-BRIGHTNESS_STEP) end },
        { title = "-" },
        { title = "显示 Hammerspoon 锤子图标（调试用）", fn = function() hs.menuIcon(true) end },
        { title = "打开控制台", fn = function() hs.openConsole() end },
        { title = "重新加载配置", fn = function() hs.reload() end },
        { title = "-" },
        { title = "退出", fn = function() hs.exit() end },
    })
end

local function check(reason)
    if state.busy then return end
    state.busy = true

    local current = hs.audiodevice.defaultOutputDevice()
    local currentName = current and current:name() or nil
    local target = findTarget()

    if isTarget(currentName) then
        if not state.wasTarget then
            log.i("检测到HomePod成为默认输出 (" .. reason .. ")")
        end
        state.wasTarget = true
        state.gone = false
    else
        if target == nil then
            if state.wasTarget and not state.gone then
                log.i("HomePod已断开 (" .. reason .. ")，当前: " .. tostring(currentName))
            end
            if state.wasTarget then state.gone = true end
        else
            if state.gone then
                log.i("HomePod重新出现，自动切回 (" .. reason .. "): " .. tostring(target:name()))
                target:setDefaultOutputDevice()
                state.gone = false
                state.wasTarget = true
            elseif state.wasTarget then
                log.i("检测到手动切换输出，放弃恢复意图 (" .. reason .. "): " .. tostring(currentName))
                state.wasTarget = false
            end
        end
    end

    saveState()
    refreshMenu()
    state.busy = false
end

local debounceTimer = nil
scheduleCheck = function(reason, delay)
    if debounceTimer then debounceTimer:stop() end
    debounceTimer = hs.timer.doAfter(delay or 0.4, function() check(reason) end)
end

hs.audiodevice.watcher.setCallback(function() scheduleCheck("设备变化") end)
hs.audiodevice.watcher.start()

local caff = hs.caffeinate.watcher.new(function(ev)
    if ev == hs.caffeinate.watcher.systemDidWake
        or ev == hs.caffeinate.watcher.screensDidWake
        or ev == hs.caffeinate.watcher.screensDidUnlock then
        scheduleCheck("唤醒/解锁", 2)
    end
end)
caff:start()

-- ============ 亮度键控制外接显示器 ============

local function toolOK(path)
    local f = io.open(path, "r")
    if f then f:close() return true end
    return false
end

if not toolOK(M1DDC) then
    log.w("未找到 m1ddc: " .. M1DDC .. "，亮度控制已禁用")
end

local function getLuminance()
    local out = hs.execute(M1DDC .. " get luminance")
    if not out then return nil end
    local v = tonumber((out:gsub("%s+", "")))
    return v
end

-- 调整亮度：先改 DDC，再读回实际值显示 OSD
adjustBrightness = function(delta)
    if not toolOK(M1DDC) then return end
    hs.execute(M1DDC .. " chg luminance " .. delta)
    local cur = getLuminance()
    if cur then
        if toolOK(SHOWOSD) then
            hs.execute(SHOWOSD .. " brightness " .. math.floor(cur) .. " 100")
        end
        log.i("亮度调整为 " .. math.floor(cur))
    end
end

-- 拦截 Apple 键盘亮度键（systemDefined 事件）
local sysEventTap = hs.eventtap.new({hs.eventtap.event.types.systemDefined}, function(ev)
    local event = ev:systemKey()
    if not event or event.down == false or event["repeat"] == true then return false end
    local flags = hs.eventtap.checkKeyboardModifiers()
    local step = (flags.shift and flags.alt) and BRIGHTNESS_FINE or BRIGHTNESS_STEP
    if event.key == "BRIGHTNESS_UP" then
        hs.timer.doAfter(0, function() adjustBrightness(step) end)
        return true
    elseif event.key == "BRIGHTNESS_DOWN" then
        hs.timer.doAfter(0, function() adjustBrightness(-step) end)
        return true
    end
    return false
end)

-- 拦截蓝牙键盘 F1/F2（keycode 145/144）
local keyEventTap = hs.eventtap.new({hs.eventtap.event.types.keyDown}, function(ev)
    local keycode = ev:getKeyCode()
    local flags = hs.eventtap.checkKeyboardModifiers()
    local step = (flags.shift and flags.alt) and BRIGHTNESS_FINE or BRIGHTNESS_STEP
    if keycode == 144 then
        hs.timer.doAfter(0, function() adjustBrightness(step) end)
        return true
    elseif keycode == 145 then
        hs.timer.doAfter(0, function() adjustBrightness(-step) end)
        return true
    end
    return false
end)

sysEventTap:start()
keyEventTap:start()

-- ============ 救急快捷键（隐藏菜单图标后仍可操作） ============
hs.hotkey.bind({"cmd", "alt", "shift"}, ",", function() hs.openPreferences() end)
hs.hotkey.bind({"cmd", "alt", "shift"}, "c", function() hs.openConsole() end)
hs.hotkey.bind({"cmd", "alt", "shift"}, "m", function() hs.menuIcon(true) end)
hs.hotkey.bind({"cmd", "alt", "shift"}, "r", function() hs.reload() end)

-- ============ 启动 ============
scheduleCheck("启动", 1)
refreshMenu()
log.i(APP_NAME .. " v" .. VERSION .. " 已启动：单图标 + HomePod 仅恢复 + 亮度键控制")
hs.alert.show(APP_NAME .. "已启动", 1.5)

-- 隐藏 Hammerspoon 默认锤子图标，只保留上面这一个自定义图标
-- 救急：Cmd+Alt+Shift+M 恢复，或无图标时杀进程重启会短暂显示
hs.timer.doAfter(2, function() hs.menuIcon(false) end)

-- ============ 自检状态输出（便于排查与交接） ============
hs.timer.doAfter(3, function()
    local lines = {}
    local ok, err = pcall(function()
        local dev = hs.audiodevice.defaultOutputDevice()
        table.insert(lines, "app=" .. APP_NAME .. " v" .. VERSION)
        table.insert(lines, "m1ddc=" .. tostring(toolOK(M1DDC)))
        table.insert(lines, "showosd=" .. tostring(toolOK(SHOWOSD)))
        table.insert(lines, "lum=" .. tostring(getLuminance()))
        table.insert(lines, "sysTap=" .. tostring(sysEventTap:isEnabled()))
        table.insert(lines, "keyTap=" .. tostring(keyEventTap:isEnabled()))
        table.insert(lines, "menu=" .. tostring(menu ~= nil))
        table.insert(lines, "menuTitle=" .. tostring(menu and APP_NAME))
        table.insert(lines, "output=" .. tostring(dev and dev:name()))
        table.insert(lines, "adjustBrightness=" .. tostring(type(adjustBrightness)))
    end)
    table.insert(lines, "selfCheckOk=" .. tostring(ok))
    table.insert(lines, "err=" .. tostring(err or ""))
    local f = io.open("/tmp/hs_status.txt", "w")
    if f then f:write(table.concat(lines, "\n") .. "\n"); f:close() end
end)

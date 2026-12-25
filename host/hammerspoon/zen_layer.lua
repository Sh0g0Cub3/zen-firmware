-- ZEN の現在レイヤーをメニューバーと画面右下 (HUD) に表示する
--
-- 使い方 (init.lua):
--   require("zen_layer").start()
--
-- zen-layer-hid (host/zen-layer-hid) がキーボードから Raw HID で受け取った
-- レイヤーを JSON 行で出力し、それを hs.task で読む。

local M = {}

-- install.sh が Hammerspoon の設定ディレクトリ (hs.configdir) に置く
M.helper = hs.configdir .. "/bin/zen-layer-hid"
M.product = "ZEN"

-- レイヤー番号 (キーマップ上の位置) -> 表示名。
-- 未定義ならファームウェアの display-name、それも無ければ "L<n>" を表示する。
M.labels = {
    [0] = "BASE",
    [1] = "MOUSE",
}

-- レイヤー番号 -> メニューバーの文字色 (hs.drawing.color の形式)。
-- 未定義のレイヤーは標準の色 (ライト / ダークモードに追従) で表示する。
-- ライト / ダークのどちらの背景でも読める、彩度の高めの色を選んでいる。
M.colors = {
    [1] = { hex = "#30D158" }, -- 緑
    [2] = { hex = "#0A84FF" }, -- 青
    [3] = { hex = "#FF9F0A" }, -- オレンジ
    [4] = { hex = "#FF453A" }, -- 赤
    [5] = { hex = "#BF5AF2" }, -- 紫
    [6] = { hex = "#64D2FF" }, -- 水色
}

-- メニューバー表示の固定幅 (pt)。最長の "Shortcut" が約 52pt。
M.menuWidth = 56

-- HUD を出さないレイヤー番号。0 (BASE) は常に出さない。
-- 例: トラックボールで頻繁に切り替わる自動マウスレイヤーを外す -> { [1] = true }
M.hudIgnore = {}

-- HUD の位置: "center" (画面中央) / "bottomRight" (右下)
M.hudPosition = "bottomRight"
-- HUD を出す画面: "primary" (メニューバーのあるメイン画面) / "focused" (操作中のウインドウがある画面)
M.hudScreen = "primary"

M.hudStyle = {
    width = 140,
    height = 44,
    margin = 24, -- bottomRight のときの画面端からの距離
    textSize = 22,
    fillColor = { white = 0.15, alpha = 0.85 },
    textColor = { white = 1.0, alpha = 0.95 },
}

local task, menu, hud, restartTimer
local stopped = true
local buffer = ""
local connected = 0

local function labelFor(index, name)
    if M.labels[index] then return M.labels[index] end
    if name and name ~= "" then return name end
    return "L" .. index
end

local function hideHud()
    if hud then hud:hide() end
end

local function showHud(text)
    local s = M.hudStyle
    local screen = M.hudScreen == "focused" and hs.screen.mainScreen() or hs.screen.primaryScreen()
    local frame = screen:frame()
    local rect = { w = s.width, h = s.height }
    if M.hudPosition == "bottomRight" then
        rect.x = frame.x + frame.w - s.width - s.margin
        rect.y = frame.y + frame.h - s.height - s.margin
    else
        rect.x = frame.x + (frame.w - s.width) / 2
        rect.y = frame.y + (frame.h - s.height) / 2
    end
    if not hud then
        hud = hs.canvas.new(rect)
        hud:level(hs.canvas.windowLevels.overlay)
        hud:behavior({ "canJoinAllSpaces", "stationary" })
        hud[1] = {
            type = "rectangle",
            action = "fill",
            fillColor = s.fillColor,
            roundedRectRadii = { xRadius = 10, yRadius = 10 },
        }
        hud[2] = {
            type = "text",
            text = "",
            textAlignment = "center",
            textSize = s.textSize,
            textColor = s.textColor,
            frame = { x = 0, y = (s.height - s.textSize * 1.25) / 2, w = "100%", h = s.textSize * 1.4 },
        }
    else
        hud:frame(rect)
    end
    hud[2].text = text
    hud:show()
end

-- 文字数で幅が変わると隣のアイコンが動くため、固定幅の画像に描画して表示する
local function setTitle(text, color)
    if not menu then return end
    local h, textHeight = 22, 16
    local styled = hs.styledtext.new(text, {
        font = hs.styledtext.defaultFonts.menuBar,
        color = color or { white = 0 },
        paragraphStyle = { alignment = "center" },
    })
    local canvas = hs.canvas.new({ x = 0, y = 0, w = M.menuWidth, h = h })
    canvas[1] = {
        type = "text",
        text = styled,
        frame = { x = 0, y = (h - textHeight) / 2, w = M.menuWidth, h = textHeight },
    }
    local image = canvas:imageFromCanvas()
    canvas:delete()
    -- 色なしは template 画像にして、ライト / ダークモードに追従させる
    menu:setIcon(image, color == nil)
end

local function onMessage(msg)
    if msg.event == "connected" then
        connected = connected + 1
    elseif msg.event == "disconnected" then
        connected = math.max(connected - 1, 0)
        if connected == 0 then
            setTitle("ZEN -")
            hideHud()
        end
    elseif msg.event == "layer" then
        local label = labelFor(msg.index, msg.name)
        setTitle(label, M.colors[msg.index])
        if msg.index == 0 or M.hudIgnore[msg.index] then
            hideHud()
        else
            showHud(label)
        end
    end
end

local function onOutput(_, stdout, stderr)
    if stderr and stderr ~= "" then print("zen_layer: " .. stderr) end
    buffer = buffer .. (stdout or "")
    while true do
        local line, rest = buffer:match("^(.-)\n(.*)$")
        if not line then break end
        buffer = rest
        local ok, msg = pcall(hs.json.decode, line)
        if ok and type(msg) == "table" then onMessage(msg) end
    end
    return true
end

local function launch()
    buffer = ""
    connected = 0
    setTitle("ZEN -")
    hideHud()
    task = hs.task.new(M.helper, function(code, _, stderr)
        task = nil
        if stopped then return end
        print(string.format("zen_layer: helper exited (%d) %s", code, stderr or ""))
        setTitle("ZEN !")
        hideHud()
        restartTimer = hs.timer.doAfter(5, launch)
    end, onOutput, { M.product })
    if not task or not task:start() then
        task = nil
        print("zen_layer: failed to start " .. M.helper)
        setTitle("ZEN !")
    end
end

function M.start()
    if not stopped then return M end
    stopped = false
    -- autosaveName lets macOS remember the item's position across reloads,
    -- so menu bar managers (Ice, Bartender) keep it in the visible section.
    menu = hs.menubar.new(true, "zen_layer")
    launch()
    return M
end

function M.stop()
    stopped = true
    if restartTimer then restartTimer:stop(); restartTimer = nil end
    if task then task:terminate(); task = nil end
    if hud then hud:delete(); hud = nil end
    if menu then menu:delete(); menu = nil end
end

return M

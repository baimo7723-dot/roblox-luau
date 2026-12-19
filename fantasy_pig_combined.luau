-- Combined Fantasy Pig script: prepare -> UI -> feature integration

-- Fantasy UI integration prepare
-- Run this before the original fantasy_ui(2).lua file.
local CoreGui=game:GetService("CoreGui")
getgenv().gethui=function() return CoreGui end
local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local LocalPlayer = Players.LocalPlayer

local oldState = getgenv().__FantasyPigTools
if oldState and type(oldState.Destroy) == "function" then
    pcall(oldState.Destroy)
end
if _G.__FantasyUI and type(_G.__FantasyUI.Destroy) == "function" then
    pcall(_G.__FantasyUI.Destroy)
end

local state = {
    Esp = false,
    SilentAim = false,
    IncludeBots = false,
    WallCheck = true,
    AimPoint = "头部",
    Fov = 180,
    MaxDistance = 500,
    destroyed = false,
    connections = {},
    drawings = {},
    restoreHook = nil,
}

local function connect(signal, callback)
    local connection = signal:Connect(callback)
    table.insert(state.connections, connection)
    return connection
end

local function pigsFolder()
    return workspace:FindFirstChild("Pigs")
end

local function isLocal(model)
    return model:GetAttribute("OwnerUserId") == LocalPlayer.UserId
end

local function validTarget(model)
    if not model or not model:IsA("Model") then return false end
    if model:GetAttribute("IsPig") ~= true then return false end
    if model:GetAttribute("Dead") == true or isLocal(model) then return false end
    if not state.IncludeBots and model:GetAttribute("IsBot") == true then return false end
    return model:FindFirstChild("Root") ~= nil
end

local function aimPosition(model)
    local root = model:FindFirstChild("Root")
    local head = model:FindFirstChild("Head", true)
    if state.AimPoint == "头部" and head then
        local ok, pos = pcall(function() return head.WorldPosition end)
        if ok and typeof(pos) == "Vector3" then return pos end
        if head:IsA("BasePart") then return head.Position end
    end
    if root and root:IsA("BasePart") then return root.Position + Vector3.new(0, 1.5, 0) end
    return nil
end

local function visible(origin, model, position)
    if not state.WallCheck then return true end
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    local own = pigsFolder() and pigsFolder():FindFirstChild("Pig_" .. LocalPlayer.Name)
    params.FilterDescendantsInstances = own and {own} or {}
    local hit = workspace:Raycast(origin, position - origin, params)
    return not hit or hit.Instance:IsDescendantOf(model)
end

local function chooseTarget(origin)
    local camera = workspace.CurrentCamera
    local pigs = pigsFolder()
    if not camera or not pigs then return nil end
    local center = Vector2.new(camera.ViewportSize.X * 0.5, camera.ViewportSize.Y * 0.5)
    local best, bestPos, bestScore = nil, nil, math.huge
    for _, model in ipairs(pigs:GetChildren()) do
        if validTarget(model) then
            local pos = aimPosition(model)
            if pos then
                local delta = pos - origin
                if delta.Magnitude <= state.MaxDistance then
                    local screen, onScreen = camera:WorldToViewportPoint(pos)
                    if onScreen and screen.Z > 0 then
                        local score = (Vector2.new(screen.X, screen.Y) - center).Magnitude
                        if score <= state.Fov and score < bestScore and visible(origin, model, pos) then
                            best, bestPos, bestScore = model, pos, score
                        end
                    end
                end
            end
        end
    end
    return best, bestPos
end

local function drawing(className)
    local ok, object = pcall(function() return Drawing.new(className) end)
    if ok then return object end
    return nil
end

local function removeDrawings(model)
    local bundle = state.drawings[model]
    if not bundle then return end
    for _, object in pairs(bundle) do
        if object and type(object.Remove) == "function" then pcall(object.Remove, object) end
    end
    state.drawings[model] = nil
end

local function newDrawings(model)
    local bundle = {
        box = drawing("Square"),
        name = drawing("Text"),
        health = drawing("Square"),
    }
    if bundle.box then
        bundle.box.Thickness = 1
        bundle.box.Filled = false
        bundle.box.Visible = false
    end
    if bundle.name then
        bundle.name.Size = 13
        bundle.name.Center = true
        bundle.name.Outline = true
        bundle.name.Visible = false
    end
    if bundle.health then
        bundle.health.Filled = true
        bundle.health.Visible = false
    end
    state.drawings[model] = bundle
    return bundle
end

local function hideBundle(bundle)
    if bundle.box then bundle.box.Visible = false end
    if bundle.name then bundle.name.Visible = false end
    if bundle.health then bundle.health.Visible = false end
end

local function updateBundle(model, bundle)
    local camera = workspace.CurrentCamera
    if not camera or not validTarget(model) then
        hideBundle(bundle)
        return
    end
    local ok, cf, size = pcall(function() return model:GetBoundingBox() end)
    if not ok then hideBundle(bundle); return end
    local half = size * 0.5
    local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
    local hasPoint = false
    for _, offset in ipairs({
        Vector3.new(-half.X, -half.Y, -half.Z), Vector3.new(-half.X, -half.Y, half.Z),
        Vector3.new(-half.X, half.Y, -half.Z), Vector3.new(-half.X, half.Y, half.Z),
        Vector3.new(half.X, -half.Y, -half.Z), Vector3.new(half.X, -half.Y, half.Z),
        Vector3.new(half.X, half.Y, -half.Z), Vector3.new(half.X, half.Y, half.Z),
    }) do
        local p = camera:WorldToViewportPoint(cf:PointToWorldSpace(offset))
        if p.Z > 0 then
            minX, minY = math.min(minX, p.X), math.min(minY, p.Y)
            maxX, maxY = math.max(maxX, p.X), math.max(maxY, p.Y)
            hasPoint = true
        end
    end
    if not hasPoint or maxX < 0 or maxY < 0 or minX > camera.ViewportSize.X or minY > camera.ViewportSize.Y then
        hideBundle(bundle)
        return
    end
    local color = model:GetAttribute("IsBot") == true
        and Color3.fromRGB(255, 210, 70)
        or Color3.fromRGB(255, 90, 110)
    local width, height = math.max(2, maxX - minX), math.max(2, maxY - minY)
    if bundle.box then
        bundle.box.Position = Vector2.new(minX, minY)
        bundle.box.Size = Vector2.new(width, height)
        bundle.box.Color = color
        bundle.box.Transparency = 1
        bundle.box.Visible = state.Esp
    end
    if bundle.name then
        local display = model:GetAttribute("DisplayName") or model.Name
        local health = model:GetAttribute("Health")
        bundle.name.Text = tostring(display) .. (health and (" [" .. math.floor(health) .. "]") or "")
        bundle.name.Position = Vector2.new((minX + maxX) * 0.5, minY - 16)
        bundle.name.Color = color
        bundle.name.Transparency = 1
        bundle.name.Visible = state.Esp
    end
    if bundle.health then
        local hp = math.clamp((tonumber(model:GetAttribute("Health")) or 100) / 100, 0, 1)
        bundle.health.Position = Vector2.new(minX - 5, maxY - height * hp)
        bundle.health.Size = Vector2.new(3, height * hp)
        bundle.health.Color = Color3.fromRGB(80, 230, 120)
        bundle.health.Transparency = 1
        bundle.health.Visible = state.Esp
    end
end

local function updateEsp()
    local pigs = pigsFolder()
    if not pigs then return end
    for model in pairs(state.drawings) do
        if not model.Parent or not validTarget(model) then removeDrawings(model) end
    end
    for _, model in ipairs(pigs:GetChildren()) do
        if validTarget(model) then
            updateBundle(model, state.drawings[model] or newDrawings(model))
        end
    end
end

local request = ReplicatedStorage:FindFirstChild("WPF")
    and ReplicatedStorage.WPF:FindFirstChild("Remotes")
    and ReplicatedStorage.WPF.Remotes:FindFirstChild("Request")
local originalNamecall
if request then
    originalNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
        local method = getnamecallmethod()
        if state.SilentAim and not checkcaller() and self == request and method == "FireServer" then
            local args = table.pack(...)
            if args[1] == "Fire" and type(args[2]) == "table" then
                local packet = args[2]
                if typeof(packet.origin) == "Vector3" and typeof(packet.dir) == "Vector3" then
                    local target, pos = chooseTarget(packet.origin)
                    if target and pos then
                        local rewritten = {}
                        for key, value in pairs(packet) do rewritten[key] = value end
                        rewritten.dir = (pos - packet.origin).Unit
                        args[2] = rewritten
                        return originalNamecall(self, table.unpack(args, 1, args.n))
                    end
                end
            end
        end
        return originalNamecall(self, ...)
    end))
    state.restoreHook = function()
        if originalNamecall then
            hookmetamethod(game, "__namecall", originalNamecall)
            originalNamecall = nil
        end
    end
end

connect(RunService.RenderStepped, updateEsp)

function state.Destroy()
    if state.destroyed then return end
    state.destroyed = true
    if state.restoreHook then pcall(state.restoreHook) end
    for _, connection in ipairs(state.connections) do
        pcall(function() connection:Disconnect() end)
    end
    state.connections = {}
    for model in pairs(state.drawings) do removeDrawings(model) end
    if _G.__FantasyUI and type(_G.__FantasyUI.Destroy) == "function" then
        pcall(_G.__FantasyUI.Destroy)
    end
    getgenv().__FantasyPigTools = nil
end

getgenv().__FantasyPigTools = state

_G.FantasyUI_Config = {
    Brand = "PigTools",
    Username = LocalPlayer.DisplayName,
    Version = "ESP + SilentAim",
    Theme = "dark",
    ToggleKey = Enum.KeyCode.RightShift,
    BlockGameInput = false,
    EffectOn = false,
}

_G.FantasyUI_Build = function(api)
    api.AddTab("战斗", "swords", Color3.fromRGB(255, 100, 120), Color3.fromRGB(255, 190, 70))
    api.AddSection("战斗", "瞄准")
    api.AddToggle("战斗", "静默自瞄", state.SilentAim, function(value) state.SilentAim = value end)
    api.AddSlider("战斗", "自瞄范围", 50, 500, state.Fov, function(value) state.Fov = value end)
    api.AddSlider("战斗", "最大距离", 100, 1000, state.MaxDistance, function(value) state.MaxDistance = value end)
    api.AddDropdown("战斗", "瞄准部位", {"头部", "身体"}, state.AimPoint, function(value) state.AimPoint = value end)
    api.AddToggle("战斗", "可见性检查", state.WallCheck, function(value) state.WallCheck = value end)
    api.AddTab("视觉", "home", Color3.fromRGB(100, 170, 255), Color3.fromRGB(120, 230, 190))
    api.AddSection("视觉", "玩家显示")
    api.AddToggle("视觉", "ESP透视", state.Esp, function(value) state.Esp = value end)
    api.AddToggle("视觉", "显示NPC", state.IncludeBots, function(value) state.IncludeBots = value end)
    api.AddLabel("视觉", "RightShift：显示/隐藏 Fantasy 菜单")
    api.AddTab("设置", "build", Color3.fromRGB(150, 130, 255), Color3.fromRGB(255, 140, 210))
    api.AddSection("设置", "脚本")
    api.AddButton("设置", "卸载脚本", function() state.Destroy() end)
end

return "Fantasy integration prepared"

-- UI library
local Players = game:GetService("Players")
local UIS     = game:GetService("UserInputService")
local Tween   = game:GetService("TweenService")
local LP      = Players.LocalPlayer
_G.BAL_VERSION = 2

local THEMES = {
	dark = {
		window = Color3.fromRGB(38, 38, 41), bezel = Color3.fromRGB(23, 23, 25), panel = Color3.fromRGB(31, 31, 34),
		card = Color3.fromRGB(45, 45, 49), cardHi = Color3.fromRGB(55, 55, 60), stroke = Color3.fromRGB(60, 60, 67),
		text = Color3.fromRGB(240, 240, 245), sub = Color3.fromRGB(150, 150, 161), sel = Color3.fromRGB(52, 52, 58),
		accent = Color3.fromRGB(120, 180, 255), icon = Color3.new(1, 1, 1),
	},
	light = {
		window = Color3.fromRGB(246, 246, 249), bezel = Color3.fromRGB(226, 226, 232), panel = Color3.fromRGB(238, 238, 242),
		card = Color3.fromRGB(255, 255, 255), cardHi = Color3.fromRGB(228, 231, 238), stroke = Color3.fromRGB(202, 202, 210),
		text = Color3.fromRGB(28, 28, 34), sub = Color3.fromRGB(108, 108, 120), sel = Color3.fromRGB(213, 217, 227),
		accent = Color3.fromRGB(58, 118, 240), icon = Color3.fromRGB(40, 40, 46),
	},
}

local Config = {
	Brand = "B.A.L", Username = LP.DisplayName, Version = "version 1.9.1",
	Theme = "dark", ToggleKey = Enum.KeyCode.RightControl, BlockGameInput = false,
	Sensitivity = 1.0, Opacity = 1.0, Locked = false, Icons = {}, Effect = "snow", EffectOn = false,
	Background = nil, BackgroundTransparency = 0, BackgroundBrightness = 1, PanelTransparency = nil,
	Glass = true, GlassStrength = 0.86,
}
do
	local c = _G.FantasyUI_Config or {}
	for k, v in pairs(c) do Config[k] = v end
	if type(Config.Theme) ~= "string" or not THEMES[Config.Theme] then Config.Theme = "dark" end
	if Config.PanelTransparency == nil then
		Config.PanelTransparency = (Config.Background ~= nil) and 0.5 or 0
	end
end
local Theme = THEMES[Config.Theme]
_G.FantasyUI_Saved = _G.FantasyUI_Saved or {}
local Saved = _G.FantasyUI_Saved
local GF, GM, GB = Enum.Font.Gotham, Enum.Font.GothamMedium, Enum.Font.GothamBold

local function new(class, props, parent)
	local o = Instance.new(class)
	if props then for k, v in pairs(props) do o[k] = v end end
	if parent then o.Parent = parent end
	return o
end
local function corner(o, r)
	new("UICorner", { CornerRadius = (typeof(r) == "UDim" and r) or UDim.new(0, r or 6), Parent = o })
end
local function stroke(o, color, thickness)
	new("UIStroke", { Color = color or Theme.stroke, Thickness = thickness or 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = o })
end
local function grad(o, c1, c2, rot)
	local g = new("UIGradient", { Parent = o }); g.Color = ColorSequence.new(c1, c2); g.Rotation = rot or 90; return g
end
local function pad(o, t, r, b, l)
	new("UIPadding", { PaddingTop = UDim.new(0, t or 0), PaddingRight = UDim.new(0, r or 0), PaddingBottom = UDim.new(0, b or 0), PaddingLeft = UDim.new(0, l or 0), Parent = o })
end
local function tw(o, time, props, style, dir)
	local ok, t = pcall(function()
		return Tween:Create(o, TweenInfo.new(time or 0.2, style or Enum.EasingStyle.Quint, dir or Enum.EasingDirection.Out), props)
	end)
	if ok and t then t:Play(); return t end
	return nil
end
local function guiParent()
	if gethui then local ok, h = pcall(gethui); if ok and h then return h end end
	local ok, cg = pcall(function() return game:GetService("CoreGui") end)
	if ok and cg then return cg end
	return LP:WaitForChild("PlayerGui")
end

local function assetUrl(src)
	if src == nil then return nil end
	if type(src) == "number" then return "rbxassetid://" .. tostring(src) end
	if type(src) ~= "string" then return nil end
	local s = src:gsub("^%s+", ""):gsub("%s+$", "")
	if s == "" then return nil end
	if s:match("^rbxassetid://") or s:match("^rbxthumb://") or s:match("^rbxasset://") then return s end
	if s:match("^%d+$") then return "rbxassetid://" .. s end
	if s:match("^https?://") then
		local ext = s:match("%.([%a%d]+)$") or "png"
		ext = string.lower(ext)
		if not (ext == "png" or ext == "jpg" or ext == "jpeg" or ext == "bmp" or ext == "tga") then ext = "png" end
		local filename = "balimg_" .. tostring(math.random(1, 1000000000)) .. "." .. ext
		if not (writefile and getcustomasset) then
			warn("[B.A.L] 执行器不支持 getcustomasset，无法加载网络图片：" .. s)
			return nil
		end
		local ok, res = pcall(function()
			writefile(filename, game:HttpGet(s))
			return getcustomasset(filename)
		end)
		if ok and res then return res end
		warn("[B.A.L] 网络图片加载失败：" .. s)
		return nil
	end
	return s
end

do
	local p = guiParent()
	local prev = p:FindFirstChild("FantasyUI")
	if prev then prev:Destroy() end
	if _G.__FantasyUI and _G.__FantasyUI.Destroy then pcall(_G.__FantasyUI.Destroy) end
end

local function magnifier(parent, size, color)
	local box = new("Frame", { Parent = parent, Size = UDim2.fromOffset(size, size), BackgroundTransparency = 1 })
	local r = new("Frame", { Parent = box, Size = UDim2.fromScale(0.62, 0.62), Position = UDim2.fromScale(0.42, 0.42), AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1 })
	corner(r, UDim.new(1, 0)); stroke(r, color, 2)
	new("Frame", { Parent = box, Size = UDim2.fromOffset(math.max(4, math.floor(size * 0.34)), 2), Position = UDim2.fromScale(0.74, 0.74), AnchorPoint = Vector2.new(0, 0.5), BackgroundColor3 = color, BorderSizePixel = 0, Rotation = 45 })
	return box
end
local function drawIcon(tile, kind, color)
	local S, T = 1.15, 1.8
	local function ln(x1, y1, x2, y2)
		local p1 = Vector2.new(x1 * S, y1 * S)
		local p2 = Vector2.new(x2 * S, y2 * S)
		local len = (p2 - p1).Magnitude
		if len < 0.1 then return end
		local mid = (p1 + p2) * 0.5
		local ang = math.deg(math.atan2(p2.Y - p1.Y, p2.X - p1.X))
		local f = new("Frame", { Parent = tile, Size = UDim2.fromOffset(len, T), Position = UDim2.fromOffset(mid.X, mid.Y), AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = color, BorderSizePixel = 0, Rotation = ang })
		corner(f, T / 2)
	end
	if kind == "home" then
		ln(3, 11, 12, 3.5); ln(12, 3.5, 21, 11)
		ln(4, 10.5, 4, 20); ln(20, 10.5, 20, 20); ln(4, 20, 20, 20)
		ln(10, 20, 10, 14.5); ln(10, 14.5, 14, 14.5); ln(14, 14.5, 14, 20)
	elseif kind == "swords" then
		ln(5, 19, 19, 5); ln(5, 5, 19, 19)
		ln(4, 15, 8, 19); ln(16, 4, 20, 8)
	elseif kind == "move" then
		ln(4, 12, 20, 12); ln(15, 7, 20, 12); ln(15, 17, 20, 12)
	elseif kind == "build" then
		ln(4, 21, 4, 9); ln(4, 9, 10.5, 9); ln(10.5, 9, 10.5, 21)
		ln(13, 21, 13, 4); ln(13, 4, 20, 4); ln(20, 4, 20, 21)
		ln(3, 21, 21, 21)
	elseif kind == "code" then
		ln(9, 8, 4, 12); ln(4, 12, 9, 16)
		ln(15, 8, 20, 12); ln(20, 12, 15, 16)
		ln(13, 7, 11, 17)
	end
end

local build
local UI
local function setTheme(name)
	Config.Theme = name
	Theme = THEMES[name] or THEMES.dark
	if UI then UI.destroy() end
	UI = build()
end

function build()
	local camera = workspace.CurrentCamera
	local conns = {}
	local function track(c) conns[#conns + 1] = c; return c end
	local function viewport() return (camera and camera.ViewportSize) or Vector2.new(1280, 720) end

	local DESIGN_W, DESIGN_H, MIN_SCALE = 680, 486, 0.4
	local scale = 1

	local Screen = new("ScreenGui", {
		Name = "FantasyUI", ResetOnSpawn = false, IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling, DisplayOrder = 999, Parent = guiParent(),
	})

	local Root = new("Frame", { Parent = Screen, Size = UDim2.fromOffset(DESIGN_W, DESIGN_H), Position = UDim2.fromOffset(0, 0), AnchorPoint = Vector2.new(0, 0), BackgroundTransparency = 1, ZIndex = 10 })
	local winScale = new("UIScale", { Parent = Root, Scale = 1 })
	local OpacityLayer = new("Frame", { Parent = Root, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 })

	local function maxScale() local vp = viewport(); return math.min(1, vp.X * 0.94 / DESIGN_W, vp.Y * 0.92 / DESIGN_H) end
	local function applyScale(s) scale = math.clamp(s, MIN_SCALE, math.max(MIN_SCALE, maxScale())); winScale.Scale = scale end
	local function centerRoot()
		local vp = viewport()
		Root.Position = UDim2.new(0, math.max(0, (vp.X - DESIGN_W * scale) / 2), 0, math.max(0, (vp.Y - DESIGN_H * scale) / 2))
	end
	local function applySavedWin()
		if Saved.win then
			local vp = viewport()
			local nx = math.clamp(Saved.win.fx * vp.X, 0, math.max(0, vp.X - DESIGN_W * scale))
			local ny = math.clamp(Saved.win.fy * vp.Y, 0, math.max(0, vp.Y - DESIGN_H * scale))
			Root.Position = UDim2.new(0, nx, 0, ny)
		else
			centerRoot()
		end
	end
	local function saveWin()
		local vp = viewport()
		Saved.win = Saved.win or {}
		Saved.win.fx = Root.Position.X.Offset / vp.X
		Saved.win.fy = Root.Position.Y.Offset / vp.Y
	end
	local function targetPos()
		local vp = viewport()
		if Saved.win and Saved.win.fx then
			return Vector2.new(
				math.clamp(Saved.win.fx * vp.X, 0, math.max(0, vp.X - DESIGN_W * scale)),
				math.clamp(Saved.win.fy * vp.Y, 0, math.max(0, vp.Y - DESIGN_H * scale))
			)
		end
		return Vector2.new(math.max(0, (vp.X - DESIGN_W * scale) / 2), math.max(0, (vp.Y - DESIGN_H * scale) / 2))
	end
	local function slideIn(dur)
		local t = targetPos()
		Root.AnchorPoint = Vector2.new(0, 0)
		Root.Position = UDim2.fromOffset(t.X, -DESIGN_H * scale - 60)
		tw(Root, dur or 0.38, { Position = UDim2.fromOffset(t.X, t.Y) }, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	end
	local function slideOut(dur, onDone)
		local t = targetPos()
		local tn = tw(Root, dur or 0.3, { Position = UDim2.fromOffset(t.X, -DESIGN_H * scale - 60) }, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
		tn.Completed:Connect(function() if onDone then onDone() end end)
	end
	applyScale(maxScale())
	applySavedWin()

	local _pp = viewport()
	local PW, PH = 108, 36
	local pillInit = Saved.pill and UDim2.fromOffset(Saved.pill.fx * _pp.X, Saved.pill.fy * _pp.Y) or UDim2.fromOffset((_pp.X - PW) / 2, 12)
	local Pill = new("Frame", { Parent = Screen, Size = UDim2.fromOffset(PW, PH), Position = pillInit, AnchorPoint = Vector2.new(0, 0), BackgroundColor3 = Theme.window, BorderSizePixel = 0, ZIndex = 30 })
	corner(Pill, UDim.new(0.5, 0)); stroke(Pill, Theme.stroke)
	grad(Pill, Theme.cardHi, Theme.bezel, 90)
	local pillBtn = new("TextButton", { Parent = Pill, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", AutoButtonColor = false })
	local pillText = new("TextLabel", { Parent = Pill, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Font = GB, Text = Config.Brand, TextSize = 16, TextColor3 = Color3.new(1, 1, 1) })
	grad(pillText, Color3.fromRGB(120, 200, 255), Color3.fromRGB(255, 120, 180), 0)

	local pillNotifying = false
	local pillToken = 0
	local pillCenterX = function() return Pill.Position.X.Offset + Pill.Size.X.Offset / 2 end
	local function pillNotify(msg, holdTime)
		if not Pill or not Pill.Parent then return end
		msg = msg or "开启成功"
		holdTime = holdTime or 3
		pillToken = pillToken + 1
		local myToken = pillToken
		if type(_G.FantasyUI_OnPillOpen) == "function" then pcall(_G.FantasyUI_OnPillOpen) end
		pillText.Text = msg
		if not pillNotifying then
			pillNotifying = true
			local cx = pillCenterX()
			local targetW = math.max(PW, 220)
			tw(Pill, 0.26, {
				Size = UDim2.fromOffset(targetW, PH),
				Position = UDim2.fromOffset(cx - targetW / 2, Pill.Position.Y.Offset),
			}, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		end
		task.delay(holdTime, function()
			if myToken ~= pillToken then return end
			local cx2 = pillCenterX()
			tw(Pill, 0.28, {
				Size = UDim2.fromOffset(PW, PH),
				Position = UDim2.fromOffset(cx2 - PW / 2, Pill.Position.Y.Offset),
			}, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
			task.delay(0.3, function()
				if myToken ~= pillToken then return end
				pillText.Text = Config.Brand
				pillNotifying = false
			end)
		end)
	end

	local Win = new("CanvasGroup", { Parent = OpacityLayer, Size = UDim2.fromOffset(DESIGN_W, 420), Position = UDim2.new(0, 0, 0, 66), BackgroundColor3 = Theme.window, BorderSizePixel = 0, GroupTransparency = 1 - Config.Opacity, ZIndex = 10 })
	corner(Win, 24); stroke(Win, Theme.stroke)
	local Inner = new("Frame", { Parent = Win, Position = UDim2.fromOffset(8, 44), Size = UDim2.new(1, -16, 1, -52), BackgroundColor3 = Theme.bezel, BorderSizePixel = 0, ZIndex = 1 })
	local Shield
	if Config.BlockGameInput then
		Shield = new("TextButton", { Parent = Win, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "", AutoButtonColor = false, ZIndex = 0 })
	end
	corner(Inner, 18); stroke(Inner, Theme.stroke)

	local bgUrl = assetUrl(Config.Background)
	local BgActive = bgUrl ~= nil
	local BgImage
	if BgActive then
		BgImage = new("ImageLabel", {
			Parent = Win, Name = "BAL_Background", Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1, Image = bgUrl, ScaleType = Enum.ScaleType.Crop,
			ImageTransparency = Config.BackgroundTransparency or 0,
			ImageColor3 = Color3.fromRGB(255, 255, 255):Lerp(Color3.new(0, 0, 0), 1 - (Config.BackgroundBrightness or 1)),
			ZIndex = 0,
		})
		corner(BgImage, 24)
		Win.BackgroundTransparency = 1
		Inner.BackgroundTransparency = 1
	end

	-- 柔光玻璃质感
	local function addGlass(parent, radius, z, topTint, glow)
		local g = new("Frame", { Parent = parent, Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, ZIndex = z })
		corner(g, radius)
		local gr = new("UIGradient", { Parent = g })
		gr.Rotation = 90
		gr.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(1, 1, 1))
		gr.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, topTint or 0.86),
			NumberSequenceKeypoint.new(0.45, math.min(1, (topTint or 0.86) + 0.1)),
			NumberSequenceKeypoint.new(1, 1),
		})
		if glow then
			local s = new("UIStroke", { Parent = g, Color = Color3.fromRGB(255, 255, 255), Transparency = 0.82, Thickness = 1.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border })
		end
		return g
	end
	if Config.Glass ~= false then
		local strength = Config.GlassStrength or 0.86
		addGlass(Win, 24, 0, strength, true)   -- 窗口整体一层光泽（在背景图之上、内容之下）
		addGlass(Inner, 18, 1, math.min(0.97, strength + 0.06), false)  -- 内层再压一层更淡的柔光
	end

	local wx, wy, ww, wh = 0, 66, DESIGN_W, 420
	if Saved.win and Saved.win.w and Saved.win.h then
		ww, wh = Saved.win.w, Saved.win.h
	end
	local MIN_W, MIN_H = 360, 260
	local function applyWinRect()
		Win.Position = UDim2.fromOffset(wx, wy)
		Win.Size = UDim2.fromOffset(ww, wh)
	end
	applyWinRect()
	local function saveWinSize()
		Saved.win = Saved.win or {}
		Saved.win.w = ww
		Saved.win.h = wh
	end
	local function makeResizer(hasLeft, hasTop, hasRight, hasBottom, px, py, ax, ay)
		local hb = new("TextButton", { Parent = Win, Size = UDim2.fromOffset(22, 22), Position = UDim2.new(px, 0, py, 0), AnchorPoint = Vector2.new(ax, ay), BackgroundTransparency = 1, Text = "", AutoButtonColor = false, ZIndex = 40 })
		local dot = new("Frame", { Parent = hb, Size = UDim2.fromOffset(10, 10), Position = UDim2.fromScale(0.5, 0.5), AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = Theme.accent, BackgroundTransparency = 0.35, BorderSizePixel = 0 })
		corner(dot, UDim.new(1, 0))
		local dragging, start, base = false, nil, nil
		track(hb.InputBegan:Connect(function(input)
			if Config.Locked then return end
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				start = Vector2.new(input.Position.X, input.Position.Y)
				base = { x = wx, y = wy, w = ww, h = wh }
			end
		end))
		track(UIS.InputChanged:Connect(function(input)
			if not dragging then return end
			if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
				local d = Vector2.new(input.Position.X, input.Position.Y) - start
				d = d / math.max(0.01, scale)
				local left, top = base.x, base.y
				local right, bottom = base.x + base.w, base.y + base.h
				if hasLeft then left = left + d.X end
				if hasRight then right = right + d.X end
				if hasTop then top = top + d.Y end
				if hasBottom then bottom = bottom + d.Y end
				if right - left < MIN_W then
					if hasLeft then left = right - MIN_W else right = left + MIN_W end
				end
				if bottom - top < MIN_H then
					if hasTop then top = bottom - MIN_H else bottom = top + MIN_H end
				end
				wx, wy, ww, wh = left, top, right - left, bottom - top
				applyWinRect()
			end
		end))
		track(UIS.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				if dragging then saveWinSize() end
				dragging = false
			end
		end))
	end
	makeResizer(true, true, false, false, 0, 0, 0, 0)
	makeResizer(false, true, true, false, 1, 0, 1, 0)
	makeResizer(true, false, false, true, 0, 1, 0, 1)
	makeResizer(false, false, true, true, 1, 1, 1, 1)

	local function pressable(btn, factor)
		local s = new("UIScale", { Parent = btn, Scale = 1 })
		local baseC = btn.BackgroundColor3
		local bp = btn.BackgroundTransparency
		track(btn.InputBegan:Connect(function(i)
			if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
				tw(s, 0.08, { Scale = factor or 0.94 })
				if bp < 0.9 then tw(btn, 0.08, { BackgroundColor3 = baseC:Lerp(Color3.new(0, 0, 0), 0.2) }) end
			end
		end))
		track(btn.InputEnded:Connect(function(i)
			if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
				tw(s, 0.12, { Scale = 1 })
				if bp < 0.9 then tw(btn, 0.12, { BackgroundColor3 = baseC }) end
			end
		end))
		return s
	end

	local justDragged = false
	local function makeDraggable(handle)
		local dragging, moved, startInput, startPos = false, false, nil, nil
		track(handle.InputBegan:Connect(function(input)
			if Config.Locked then return end
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging, moved = true, false
				justDragged = false
				startInput = Vector2.new(input.Position.X, input.Position.Y)
				startPos = Root.Position
			end
		end))
		track(UIS.InputChanged:Connect(function(input)
			if not dragging then return end
			if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
				local d = Vector2.new(input.Position.X, input.Position.Y) - startInput
				if not moved and d.Magnitude > 10 then moved = true end
				if moved then
					local vp = viewport()
					d = d * Config.Sensitivity
					local winW = ww * scale
					local winH = (wy + wh) * scale
					local minX = -(winW) + 80 - wx * scale
					local maxX = vp.X - 80 - wx * scale
					local minY = -winH + 80 - 0
					local maxY = vp.Y - 80
					Root.Position = UDim2.new(0, math.clamp(startPos.X.Offset + d.X, minX, maxX), 0, math.clamp(startPos.Y.Offset + d.Y, minY, maxY))
				end
			end
		end))
		track(UIS.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				if dragging then
					justDragged = moved
					if moved then saveWin() end
				end
				dragging, moved = false, false
			end
		end))
	end

	local function makeFloatDrag(handle, target, onTap, saveKey)
		saveKey = saveKey or "mini"
		local dragging, moved, startInput, startPos = false, false, nil, nil
		track(handle.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging, moved = true, false
				startInput = Vector2.new(input.Position.X, input.Position.Y)
				startPos = target.Position
			end
		end))
		track(UIS.InputChanged:Connect(function(input)
			if not dragging then return end
			if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
				local d = Vector2.new(input.Position.X, input.Position.Y) - startInput
				if not moved and d.Magnitude > 8 then moved = true end
				if moved then
					local vp = viewport()
					local nx = math.clamp(startPos.X.Offset + d.X, 0, math.max(0, vp.X - target.AbsoluteSize.X))
					local ny = math.clamp(startPos.Y.Offset + d.Y, 0, math.max(0, vp.Y - target.AbsoluteSize.Y))
					target.Position = UDim2.new(0, nx, 0, ny)
				end
			end
		end))
		track(UIS.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				if dragging then
					if moved then
						local vp = viewport()
						Saved[saveKey] = { fx = target.Position.X.Offset / vp.X, fy = target.Position.Y.Offset / vp.Y }
					elseif onTap then
						onTap()
					end
				end
				dragging, moved = false, false
			end
		end))
	end
	local TitleDrag = new("TextButton", { Parent = Win, Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, -110, 0, 42), BackgroundTransparency = 1, Text = "", AutoButtonColor = false, ZIndex = 7 })
	local titleLbl = new("TextLabel", { Parent = Win, Position = UDim2.fromOffset(18, 3), Size = UDim2.new(1, -140, 0, 22), BackgroundTransparency = 1, Font = GB, Text = Config.Brand, TextSize = 16, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 6 })
	local titleSub = new("TextLabel", { Parent = Win, Position = UDim2.fromOffset(19, 25), Size = UDim2.new(1, -140, 0, 12), BackgroundTransparency = 1, Font = GF, Text = Config.Version, TextSize = 10, TextColor3 = Theme.sub, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 6 })
	makeDraggable(TitleDrag)

	local function ctrlButton(glyph, xoff, cb)
		local b = new("TextButton", { Parent = Win, Size = UDim2.fromOffset(26, 26), Position = UDim2.new(1, xoff, 0, 9), BackgroundColor3 = Theme.card, Text = glyph, Font = GB, TextSize = 15, TextColor3 = Theme.sub, AutoButtonColor = false, BorderSizePixel = 0, ZIndex = 12 })
		corner(b, 13); stroke(b, Theme.stroke)
		pressable(b)
		track(b.MouseEnter:Connect(function() tw(b, 0.12, { BackgroundColor3 = Theme.cardHi }) end))
		track(b.MouseLeave:Connect(function() tw(b, 0.12, { BackgroundColor3 = Theme.card }) end))
		track(b.MouseButton1Click:Connect(cb))
		return b
	end

	local Sidebar = new("Frame", { Parent = Inner, Position = UDim2.fromOffset(8, 8), Size = UDim2.new(0, 200, 1, -16), BackgroundColor3 = Theme.panel, BackgroundTransparency = BgActive and 1 or 0, BorderSizePixel = 0, ZIndex = 2 })
	corner(Sidebar, 14)
	pad(Sidebar, 10, 10, 10, 10)

	local search = new("Frame", { Parent = Sidebar, Position = UDim2.fromOffset(0, 0), Size = UDim2.new(1, 0, 0, 38), BackgroundColor3 = Theme.card, BorderSizePixel = 0, ZIndex = 3 })
	corner(search, 12)
	local mg = magnifier(search, 16, Theme.sub); mg.Position = UDim2.fromOffset(12, 11)
	local searchBox = new("TextBox", { Parent = search, Position = UDim2.fromOffset(38, 0), Size = UDim2.new(1, -74, 1, 0), BackgroundTransparency = 1, Font = GM, Text = "", PlaceholderText = "Search", PlaceholderColor3 = Theme.sub, TextColor3 = Theme.text, TextSize = 14, TextXAlignment = Enum.TextXAlignment.Left, ClearTextOnFocus = false, ZIndex = 4 })
	local clearBtn = new("TextButton", { Parent = search, Size = UDim2.fromOffset(24, 24), Position = UDim2.new(1, -30, 0.5, -12), BackgroundTransparency = 1, Text = "×", Font = GB, TextSize = 16, TextColor3 = Theme.sub, AutoButtonColor = false, Visible = false, ZIndex = 4 })
	pressable(clearBtn, 0.85)

	local profile = new("Frame", { Parent = Sidebar, Position = UDim2.fromOffset(0, 46), Size = UDim2.new(1, 0, 0, 52), BackgroundTransparency = 1, ZIndex = 3 })
	local avFrame = new("Frame", { Parent = profile, Position = UDim2.fromOffset(0, 4), Size = UDim2.fromOffset(44, 44), BackgroundColor3 = Theme.card, ClipsDescendants = true, BorderSizePixel = 0 })
	corner(avFrame, UDim.new(1, 0)); stroke(avFrame, Theme.stroke)
	new("ImageLabel", { Parent = avFrame, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Image = "rbxthumb://type=AvatarHeadShot&id=" .. LP.UserId .. "&w=150&h=150" })
	new("TextLabel", { Parent = profile, BackgroundTransparency = 1, Position = UDim2.fromOffset(54, 8), Size = UDim2.new(1, -54, 0, 18), Font = GB, Text = Config.Username, TextSize = 16, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
	new("TextLabel", { Parent = profile, BackgroundTransparency = 1, Position = UDim2.fromOffset(54, 27), Size = UDim2.new(1, -54, 0, 16), Font = GF, Text = Config.Version, TextSize = 12, TextColor3 = Theme.sub, TextXAlignment = Enum.TextXAlignment.Left })

	local NavScroll = new("ScrollingFrame", { Parent = Sidebar, Position = UDim2.fromOffset(0, 106), Size = UDim2.new(1, 0, 1, -106), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3, ScrollBarImageColor3 = Theme.stroke, CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y, ZIndex = 3 })
	local navLayout = new("UIListLayout", { Parent = NavScroll, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder })

	local Content = new("Frame", { Parent = Inner, Position = UDim2.fromOffset(216, 8), Size = UDim2.new(1, -224, 1, -16), BackgroundTransparency = 1, ClipsDescendants = true, ZIndex = 2 })
	corner(Content, 14)

	local STYLE = {
		home   = { Color3.fromRGB(56, 140, 255), Color3.fromRGB(96, 190, 255) },
		swords = { Color3.fromRGB(255, 64, 110), Color3.fromRGB(255, 120, 90) },
		move   = { Color3.fromRGB(40, 200, 120), Color3.fromRGB(80, 225, 160) },
		build  = { Color3.fromRGB(150, 90, 255), Color3.fromRGB(195, 120, 255) },
		code   = { Color3.fromRGB(230, 70, 160), Color3.fromRGB(255, 110, 190) },
	}

	local navItems, pages, pageByName, orders = {}, {}, {}, {}
	local selected = 0
	local function order(page)
		orders[page] = (orders[page] or 0) + 1
		return orders[page]
	end
	local function makePage()
		local page = new("ScrollingFrame", { Parent = Content, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3, ScrollBarImageColor3 = Theme.stroke, CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y, Visible = false, ZIndex = 3 })
		new("UIListLayout", { Parent = page, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder })
		new("UIPadding", { Parent = page, PaddingTop = UDim.new(0, 6), PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 20), PaddingLeft = UDim.new(0, 2) })
		new("UIScale", { Parent = page, Scale = 1 })
		return page
	end
	local function selectTab(i)
		for idx, p in ipairs(pages) do p.Visible = (idx == i) end
		local p = pages[i]
		if p then
			local s = p:FindFirstChildOfClass("UIScale")
			if s then s.Scale = 0.98; tw(s, 0.15, { Scale = 1 }) end
		end
		for idx, it in ipairs(navItems) do
			tw(it.frame, 0.14, { BackgroundTransparency = (idx == i) and 0 or 1 })
		end
		selected = i
	end
	local function makeTileIcon(tile, name, iconKind)
		local iconCfg = (Config.Icons and Config.Icons[name]) or nil
		if iconCfg == "letter" or iconKind == "letter" then
			new("TextLabel", { Parent = tile, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Font = GB, Text = string.sub(name, 1, 1), TextSize = 15, TextColor3 = Color3.new(1, 1, 1) })
		elseif iconCfg ~= nil then
			local src = assetUrl(iconCfg)
			if src then
				new("ImageLabel", { Parent = tile, Size = UDim2.fromOffset(20, 20), Position = UDim2.new(0.5, 0, 0.5, 0), AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1, Image = src, ImageColor3 = Color3.new(1, 1, 1), ScaleType = Enum.ScaleType.Fit })
			else
				drawIcon(tile, iconKind, Color3.new(1, 1, 1))
			end
		else
			drawIcon(tile, iconKind, Color3.new(1, 1, 1))
		end
	end
	local function makeNavItem(name, iconKind, c1, c2)
		local idx = #navItems + 1
		local item = new("TextButton", { Parent = NavScroll, Size = UDim2.new(1, -4, 0, 42), BackgroundColor3 = Theme.sel, BackgroundTransparency = 1, Text = "", AutoButtonColor = false, LayoutOrder = idx, ZIndex = 4 })
		corner(item, 12)
		local tile = new("Frame", { Parent = item, Position = UDim2.fromOffset(8, 6), Size = UDim2.fromOffset(30, 30), BackgroundColor3 = c1 or Theme.accent, ClipsDescendants = true, BorderSizePixel = 0 })
		corner(tile, 9); grad(tile, c1 or Theme.accent, c2 or Theme.accent, 90)
		makeTileIcon(tile, name, iconKind)
		new("TextLabel", { Parent = item, BackgroundTransparency = 1, Position = UDim2.fromOffset(48, 0), Size = UDim2.new(1, -56, 1, 0), Font = GM, Text = name, TextSize = 15, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
		local tileScale = new("UIScale", { Parent = tile, Scale = 1 })
		track(item.MouseEnter:Connect(function() tw(tileScale, 0.15, { Scale = 1.12 }); if selected ~= idx then tw(item, 0.12, { BackgroundTransparency = 0.82 }) end end))
		track(item.MouseLeave:Connect(function() tw(tileScale, 0.15, { Scale = 1 }); if selected ~= idx then tw(item, 0.12, { BackgroundTransparency = 1 }) end end))
		track(item.MouseButton1Click:Connect(function() selectTab(idx) end))
		navItems[idx] = { frame = item, name = name }
		pages[idx] = makePage()
		pageByName[name] = pages[idx]
		return idx
	end

	local function addSection(name, text)
		local page = pageByName[name]; if not page then return end
		local f = new("Frame", { Parent = page, Size = UDim2.new(1, -4, 0, 18), BackgroundTransparency = 1, LayoutOrder = order(page) })
		new("TextLabel", { Parent = f, BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0), Font = GB, Text = text, TextSize = 12, TextColor3 = Theme.sub, TextXAlignment = Enum.TextXAlignment.Left })
		return f
	end
	local function addLabel(name, text)
		local page = pageByName[name]; if not page then return end
		local row = new("Frame", { Parent = page, Size = UDim2.new(1, -4, 0, 32), BackgroundColor3 = Theme.card, BorderSizePixel = 0, LayoutOrder = order(page) }); corner(row, 8)
		new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -20, 1, 0), Font = GM, Text = text, TextSize = 13, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
		return row
	end
	local function addButton(name, text, cb)
		local page = pageByName[name]; if not page then return end
		local row = new("TextButton", { Parent = page, Size = UDim2.new(1, -4, 0, 36), BackgroundColor3 = Theme.card, BorderSizePixel = 0, Text = "", AutoButtonColor = false, LayoutOrder = order(page) }); corner(row, 8)
		pressable(row)
		new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 0), Size = UDim2.new(1, -24, 1, 0), Font = GM, Text = text, TextSize = 13, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
		track(row.MouseButton1Click:Connect(function() if cb then task.spawn(cb) end end))
		return row
	end
	local function addToggle(name, text, default, cb)
		local page = pageByName[name]; if not page then return end
		local row = new("Frame", { Parent = page, Size = UDim2.new(1, -4, 0, 36), BackgroundColor3 = Theme.card, BorderSizePixel = 0, LayoutOrder = order(page) }); corner(row, 8)
		new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 0), Size = UDim2.new(1, -70, 1, 0), Font = GM, Text = text, TextSize = 13, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
		local sw = new("Frame", { Parent = row, Size = UDim2.fromOffset(38, 20), Position = UDim2.new(1, -48, 0.5, -10), BackgroundColor3 = (default and Theme.accent or Theme.bezel), BorderSizePixel = 0 }); corner(sw, 10)
		local knob = new("Frame", { Parent = sw, Size = UDim2.fromOffset(16, 16), Position = UDim2.new(0, 2, 0.5, -8), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }); corner(knob, UDim.new(1, 0))
		local state = default and true or false
		local function render(anim)
			local goal = state and UDim2.new(0, 20, 0.5, -8) or UDim2.new(0, 2, 0.5, -8)
			local info = TweenInfo.new(anim and 0.16 or 0, Enum.EasingStyle.Quad)
			Tween:Create(knob, info, { Position = goal }):Play(); Tween:Create(sw, info, { BackgroundColor3 = state and Theme.accent or Theme.bezel }):Play()
		end
		render(false)
		local hit = new("TextButton", { Parent = row, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" })
		track(hit.MouseButton1Click:Connect(function()
			state = not state; render(true)
			pillNotify(text .. (state and "：开启成功" or "：已关闭"), 2)
			if cb then cb(state) end
		end))
		return { Set = function(v) state = v; render(true) end, Get = function() return state end }
	end
	local function addSlider(name, text, minv, maxv, default, cb)
		local page = pageByName[name]; if not page then return end
		local row = new("Frame", { Parent = page, Size = UDim2.new(1, -4, 0, 50), BackgroundColor3 = Theme.card, BorderSizePixel = 0, LayoutOrder = order(page) }); corner(row, 8)
		new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 7), Size = UDim2.new(1, -90, 0, 16), Font = GM, Text = text, TextSize = 13, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
		local val = new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.new(1, -78, 0, 7), Size = UDim2.new(0, 66, 0, 16), Font = GM, Text = string.format("%.2f", default), TextSize = 13, TextColor3 = Theme.sub, TextXAlignment = Enum.TextXAlignment.Right })
		local tr = new("Frame", { Parent = row, Size = UDim2.new(1, -28, 0, 6), Position = UDim2.new(0, 14, 1, -18), BackgroundColor3 = Theme.bezel, BorderSizePixel = 0, ZIndex = 2 }); corner(tr, 3)
		local fill = new("Frame", { Parent = tr, Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = Theme.accent, BorderSizePixel = 0 }); corner(fill, 3)
		local knob = new("Frame", { Parent = tr, Size = UDim2.fromOffset(16, 16), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 0, 0.5, 0), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, ZIndex = 3 })
		corner(knob, UDim.new(1, 0)); stroke(knob, Theme.accent, 2)
		local hit = new("TextButton", { Parent = row, Size = UDim2.new(1, -8, 0, 34), Position = UDim2.new(0, 4, 1, -32), BackgroundTransparency = 1, Text = "", AutoButtonColor = false, ZIndex = 4 })
		local v0 = default
		local function setV(v, fire)
			v0 = math.clamp(v, minv, maxv)
			local a = (v0 - minv) / (maxv - minv)
			fill.Size = UDim2.new(a, 0, 1, 0)
			knob.Position = UDim2.new(a, 0, 0.5, 0)
			val.Text = string.format("%.2f", v0)
			if fire and cb then cb(v0) end
		end
		setV(default, false)
		local sliding = false
		local function fromX(px)
			local a = math.clamp((px - tr.AbsolutePosition.X) / math.max(1, tr.AbsoluteSize.X), 0, 1)
			setV(minv + a * (maxv - minv), true)
		end
		track(hit.InputBegan:Connect(function(i)
			if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then
				sliding = true; fromX(i.Position.X)
			end
		end))
		track(UIS.InputChanged:Connect(function(i)
			if sliding and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then fromX(i.Position.X) end
		end))
		track(UIS.InputEnded:Connect(function(i)
			if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then sliding = false end
		end))
		return { Set = function(v) setV(v, true) end, Get = function() return v0 end }
	end
	local function addDropdown(name, text, options, default, cb)
		local page = pageByName[name]; if not page then return end
		options = options or {}
		local row = new("Frame", { Parent = page, Size = UDim2.new(1, -4, 0, 36), BackgroundColor3 = Theme.card, BorderSizePixel = 0, ClipsDescendants = true, LayoutOrder = order(page) }); corner(row, 8)
		local head = new("TextButton", { Parent = row, Size = UDim2.new(1, 0, 0, 36), BackgroundTransparency = 1, Text = "", AutoButtonColor = false })
		new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 0), Size = UDim2.new(0.55, -12, 0, 36), Font = GM, Text = text, TextSize = 13, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
		local cur = default or options[1]
		local curLbl = new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.new(0.55, 0, 0, 0), Size = UDim2.new(0.45, -30, 0, 36), Font = GM, Text = tostring(cur), TextSize = 13, TextColor3 = Theme.sub, TextXAlignment = Enum.TextXAlignment.Right })
		new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.new(1, -26, 0, 0), Size = UDim2.new(0, 18, 0, 36), Font = GM, Text = "v", TextSize = 12, TextColor3 = Theme.sub })
		local holder = new("Frame", { Parent = row, Position = UDim2.fromOffset(6, 36), Size = UDim2.new(1, -12, 0, 0), BackgroundTransparency = 1 })
		new("UIListLayout", { Parent = holder, Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder })
		for _, opt in ipairs(options) do
			local ob = new("TextButton", { Parent = holder, Size = UDim2.new(1, 0, 0, 26), BackgroundColor3 = Theme.cardHi, Text = tostring(opt), Font = GM, TextSize = 12, TextColor3 = Theme.text, AutoButtonColor = false, BorderSizePixel = 0 }); corner(ob, 6)
			track(ob.MouseButton1Click:Connect(function()
				cur = opt; curLbl.Text = tostring(opt)
				Tween:Create(row, TweenInfo.new(0.18), { Size = UDim2.new(1, -4, 0, 36) }):Play()
				if cb then cb(opt) end
			end))
		end
		local expanded = false
		track(head.MouseButton1Click:Connect(function()
			expanded = not expanded
			local h = expanded and (42 + #options * 30) or 36
			Tween:Create(row, TweenInfo.new(0.18), { Size = UDim2.new(1, -4, 0, h) }):Play()
		end))
		return { Set = function(v) cur = v; curLbl.Text = tostring(v) end, Get = function() return cur end }
	end
	local function addTextBox(name, placeholder, default, cb)
		local page = pageByName[name]; if not page then return end
		local row = new("Frame", { Parent = page, Size = UDim2.new(1, -4, 0, 40), BackgroundColor3 = Theme.card, BorderSizePixel = 0, LayoutOrder = order(page) }); corner(row, 8)
		local box = new("TextBox", { Parent = row, Position = UDim2.fromOffset(8, 7), Size = UDim2.new(1, -16, 0, 26), BackgroundColor3 = Theme.bezel, BorderSizePixel = 0, Font = GM, Text = default or "", PlaceholderText = placeholder or "", PlaceholderColor3 = Theme.sub, TextColor3 = Theme.text, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left, ClearTextOnFocus = false }); corner(box, 6)
		new("UIPadding", { Parent = box, PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) })
		track(box.FocusLost:Connect(function(enter) if cb then cb(box.Text, enter) end end))
		return { Set = function(v) box.Text = v end, Get = function() return box.Text end }
	end
	local function addTab(name, iconKind, c1, c2)
		if pageByName[name] then return name end
		local st = STYLE[iconKind]
		makeNavItem(name, iconKind or "letter", c1 or (st and st[1]) or Theme.accent, c2 or (st and st[2]) or Theme.accent)
		selectTab(#pages)
		return name
	end

	local function applyFilter()
		local q = string.lower(searchBox.Text)
		for _, it in ipairs(navItems) do
			local show = (q == "") or (string.find(string.lower(it.name), q, 1, true) ~= nil)
			it.frame.Visible = show
		end
		clearBtn.Visible = (#searchBox.Text > 0)
	end
	track(searchBox:GetPropertyChangedSignal("Text"):Connect(applyFilter))
	track(clearBtn.MouseButton1Click:Connect(function() searchBox.Text = ""; applyFilter() end))

	local RunService = game:GetService("RunService")
	local EffectLayer = new("Frame", { Parent = Win, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ClipsDescendants = true, ZIndex = 55 })
	local particles = {}
	local rng = Random.new()
	local effectConn
	local function stopEffect()
		for _, p in ipairs(particles) do pcall(function() p.obj:Destroy() end) end
		particles = {}
		if effectConn then pcall(function() effectConn:Disconnect() end); effectConn = nil end
	end
	local function startEffect(kind)
		stopEffect()
		if not Config.EffectOn or kind == "none" or kind == nil then return end
		local W, H = DESIGN_W, DESIGN_H
		for i = 1, 46 do
			local obj
			if kind == "snow" then
				local s = rng:NextNumber(3, 6)
				obj = new("Frame", { Parent = EffectLayer, Size = UDim2.fromOffset(s, s), AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = rng:NextNumber(0.2, 0.55), BorderSizePixel = 0, ZIndex = 55 })
				corner(obj, UDim.new(1, 0))
			else
				obj = new("Frame", { Parent = EffectLayer, Size = UDim2.fromOffset(rng:NextNumber(6, 9), rng:NextNumber(4, 6)), AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = Color3.fromRGB(255, 168, 200), BackgroundTransparency = rng:NextNumber(0.1, 0.4), BorderSizePixel = 0, Rotation = rng:NextNumber(0, 360), ZIndex = 55 })
				corner(obj, UDim.new(1, 0))
			end
			particles[#particles + 1] = {
				obj = obj, kind = kind,
				x = rng:NextNumber(0, W), y = rng:NextNumber(-H, H),
				speed = kind == "snow" and rng:NextNumber(22, 58) or rng:NextNumber(34, 78),
				sway = rng:NextNumber(0, math.pi * 2), swaySpeed = rng:NextNumber(0.6, 1.8),
				swayAmp = kind == "snow" and rng:NextNumber(6, 16) or rng:NextNumber(20, 42),
				spin = rng:NextNumber(-70, 70),
			}
		end
		effectConn = RunService.RenderStepped:Connect(function(dt)
			for _, p in ipairs(particles) do
				p.y = p.y + p.speed * dt
				p.sway = p.sway + p.swaySpeed * dt
				if p.y > H + 12 then p.y = -12; p.x = rng:NextNumber(0, W) end
				p.obj.Position = UDim2.fromOffset(p.x + math.sin(p.sway) * p.swayAmp, p.y)
				if p.kind == "sakura" then p.obj.Rotation = (p.obj.Rotation + p.spin * dt) % 360 end
			end
		end)
		conns[#conns + 1] = effectConn
	end
	local function setEffect(kind)
		Config.EffectOn = (kind ~= "none")
		Config.Effect = kind
		if Config.EffectOn then startEffect(kind) else stopEffect() end
	end

	local Settings = new("Frame", { Parent = Win, Size = UDim2.fromOffset(300, 360), Position = UDim2.new(0.5, 0, 0.5, 0), AnchorPoint = Vector2.new(0.5, 0.5), BackgroundColor3 = Theme.window, BorderSizePixel = 0, Visible = false, ZIndex = 60 })
	corner(Settings, 14); stroke(Settings, Theme.stroke)
	new("TextLabel", { Parent = Settings, BackgroundTransparency = 1, Position = UDim2.fromOffset(16, 10), Size = UDim2.new(1, -80, 0, 22), Font = GB, Text = "设置", TextSize = 16, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
	local setClose = new("TextButton", { Parent = Settings, Size = UDim2.fromOffset(26, 26), Position = UDim2.new(1, -34, 0, 10), BackgroundColor3 = Theme.card, Text = "×", Font = GB, TextSize = 15, TextColor3 = Theme.sub, AutoButtonColor = false, BorderSizePixel = 0, ZIndex = 61 })
	corner(setClose, 13); pressable(setClose)
	track(setClose.MouseButton1Click:Connect(function() Settings.Visible = false end))
	local setList = new("ScrollingFrame", { Parent = Settings, Position = UDim2.fromOffset(10, 44), Size = UDim2.new(1, -20, 1, -54), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3, ScrollBarImageColor3 = Theme.stroke, CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y })
	new("UIListLayout", { Parent = setList, Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder })

	local function makeSwitchRow(label, initial, cb)
		local row = new("Frame", { Parent = setList, Size = UDim2.new(1, -6, 0, 34), BackgroundColor3 = Theme.card, BorderSizePixel = 0 })
		corner(row, 8)
		new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -70, 1, 0), Font = GM, Text = label, TextSize = 13, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
		local sw = new("Frame", { Parent = row, Size = UDim2.fromOffset(38, 20), Position = UDim2.new(1, -48, 0.5, -10), BackgroundColor3 = (initial and Theme.accent or Theme.bezel), BorderSizePixel = 0 })
		corner(sw, 10)
		local knob = new("Frame", { Parent = sw, Size = UDim2.fromOffset(16, 16), Position = UDim2.new(0, 2, 0.5, -8), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 })
		corner(knob, UDim.new(1, 0))
		local state = initial and true or false
		local function render(anim)
			local goal = state and UDim2.new(0, 20, 0.5, -8) or UDim2.new(0, 2, 0.5, -8)
			local info = TweenInfo.new(anim and 0.16 or 0, Enum.EasingStyle.Quad)
			Tween:Create(knob, info, { Position = goal }):Play()
			Tween:Create(sw, info, { BackgroundColor3 = state and Theme.accent or Theme.bezel }):Play()
		end
		render(false)
		local hit = new("TextButton", { Parent = row, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Text = "" })
		track(hit.MouseButton1Click:Connect(function()
			state = not state; render(true)
			pillNotify(label .. (state and "：开启成功" or "：已关闭"), 2)
			if cb then cb(state) end
		end))
		return function(v) state = v; render(true) end
	end
	local function makeSliderRow(label, minv, maxv, default, cb)
		local row = new("Frame", { Parent = setList, Size = UDim2.new(1, -6, 0, 50), BackgroundColor3 = Theme.card, BorderSizePixel = 0 })
		corner(row, 8)
		new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 7), Size = UDim2.new(1, -80, 0, 16), Font = GM, Text = label, TextSize = 13, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
		local val = new("TextLabel", { Parent = row, BackgroundTransparency = 1, Position = UDim2.new(1, -70, 0, 7), Size = UDim2.new(0, 60, 0, 16), Font = GM, Text = string.format("%.2f", default), TextSize = 13, TextColor3 = Theme.sub, TextXAlignment = Enum.TextXAlignment.Right })
		local tr = new("Frame", { Parent = row, Size = UDim2.new(1, -28, 0, 6), Position = UDim2.new(0, 14, 1, -18), BackgroundColor3 = Theme.bezel, BorderSizePixel = 0, ZIndex = 2 })
		corner(tr, 3)
		local fill = new("Frame", { Parent = tr, Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = Theme.accent, BorderSizePixel = 0 })
		corner(fill, 3)
		local knob = new("Frame", { Parent = tr, Size = UDim2.fromOffset(16, 16), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 0, 0.5, 0), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, ZIndex = 3 })
		corner(knob, UDim.new(1, 0)); stroke(knob, Theme.accent, 2)
		local hit = new("TextButton", { Parent = row, Size = UDim2.new(1, -8, 0, 34), Position = UDim2.new(0, 4, 1, -32), BackgroundTransparency = 1, Text = "", AutoButtonColor = false, ZIndex = 4 })
		local function setV(v, fire)
			v = math.clamp(v, minv, maxv)
			local a = (v - minv) / (maxv - minv)
			fill.Size = UDim2.new(a, 0, 1, 0)
			knob.Position = UDim2.new(a, 0, 0.5, 0)
			val.Text = string.format("%.2f", v)
			if fire and cb then cb(v) end
		end
		setV(default, false)
		local sliding = false
		local function fromX(px)
			local a = math.clamp((px - tr.AbsolutePosition.X) / math.max(1, tr.AbsoluteSize.X), 0, 1)
			setV(minv + a * (maxv - minv), true)
		end
		track(hit.InputBegan:Connect(function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then sliding = true; fromX(i.Position.X) end end))
		track(UIS.InputChanged:Connect(function(i) if sliding and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then fromX(i.Position.X) end end))
		track(UIS.InputEnded:Connect(function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch then sliding = false end end))
	end

	makeSwitchRow("锁定位置", Config.Locked, function(v) Config.Locked = v end)
	makeSliderRow("不透明度", 0.3, 1, Config.Opacity, function(v) Config.Opacity = v; Win.GroupTransparency = 1 - v end)
	makeSliderRow("拖拽灵敏度", 0.5, 1.6, Config.Sensitivity, function(v) Config.Sensitivity = v end)
	makeSwitchRow("深色主题", Config.Theme == "dark", function(v) setTheme(v and "dark" or "light") end)

	makeSwitchRow("飘落特效", Config.EffectOn, function(v)
		Config.EffectOn = v
		if v then startEffect(Config.Effect) else stopEffect() end
	end)
	local effectRow = new("TextButton", { Parent = setList, Size = UDim2.new(1, -6, 0, 34), BackgroundColor3 = Theme.card, Text = "", AutoButtonColor = false, BorderSizePixel = 0 })
	corner(effectRow, 8); pressable(effectRow)
	local effectLbl = new("TextLabel", { Parent = effectRow, BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -20, 1, 0), Font = GM, Text = "", TextSize = 13, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left })
	local function refreshEffectLbl() effectLbl.Text = "风格：" .. (Config.Effect == "sakura" and "樱花" or "雪花") .. "（点击切换）" end
	refreshEffectLbl()
	track(effectRow.MouseButton1Click:Connect(function()
		Config.Effect = (Config.Effect == "sakura") and "snow" or "sakura"
		if Config.EffectOn then startEffect(Config.Effect) end
		refreshEffectLbl()
	end))

	local resetRow = new("TextButton", { Parent = setList, Size = UDim2.new(1, -6, 0, 34), BackgroundColor3 = Theme.card, Text = "重置位置", Font = GM, TextSize = 13, TextColor3 = Theme.text, AutoButtonColor = false, BorderSizePixel = 0 })
	corner(resetRow, 8); pressable(resetRow)
	track(resetRow.MouseButton1Click:Connect(function() Saved.win = nil; centerRoot() end))

	local resetSizeRow = new("TextButton", { Parent = setList, Size = UDim2.new(1, -6, 0, 34), BackgroundColor3 = Theme.card, Text = "重置大小", Font = GM, TextSize = 13, TextColor3 = Theme.text, AutoButtonColor = false, BorderSizePixel = 0 })
	corner(resetSizeRow, 8); pressable(resetSizeRow)
	track(resetSizeRow.MouseButton1Click:Connect(function()
		ww, wh = DESIGN_W, 420
		if Saved.win then Saved.win.w = nil; Saved.win.h = nil end
		applyWinRect()
	end))
	new("TextLabel", { Parent = Settings, BackgroundTransparency = 1, Position = UDim2.new(0, 16, 1, -24), Size = UDim2.new(1, -32, 0, 16), Font = GF, Text = "快捷键 " .. Config.ToggleKey.Name .. " 显示/隐藏", TextSize = 11, TextColor3 = Theme.sub, TextXAlignment = Enum.TextXAlignment.Left })

	local _mvp = viewport()
	local function miniPos()
		if Saved.mini then
			local vp = viewport()
			return UDim2.new(0, math.clamp(Saved.mini.fx * vp.X, 0, math.max(0, vp.X - 54)), 0, math.clamp(Saved.mini.fy * vp.Y, 0, math.max(0, vp.Y - 54)))
		end
		return UDim2.new(0, math.max(0, (_mvp.X - 54) / 2), 0, 20)
	end
	local Mini = new("TextButton", { Parent = Screen, Size = UDim2.fromOffset(54, 54), Position = miniPos(), AnchorPoint = Vector2.new(0, 0), BackgroundColor3 = Theme.window, Text = "", AutoButtonColor = false, BorderSizePixel = 0, Visible = false, ZIndex = 50 })
	corner(Mini, UDim.new(1, 0)); stroke(Mini, Theme.stroke)
	grad(Mini, Theme.cardHi, Theme.bezel, 90)
	local miniText = new("TextLabel", { Parent = Mini, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Font = GB, Text = string.sub(Config.Brand, 1, 1), TextSize = 24, TextColor3 = Color3.new(1, 1, 1) })
	grad(miniText, Color3.fromRGB(120, 200, 255), Color3.fromRGB(255, 120, 180), 0)
	pressable(Mini)

	local function minimizeUI()
		if not Root.Visible then return end
		slideOut(0.3, function()
			pcall(function()
				Root.Visible = false
				Pill.Visible = false
				Mini.Visible = true
			end)
		end)
	end
	local function restoreUI()
		Mini.Visible = false
		Pill.Visible = true
		Root.Visible = true
		winScale.Scale = scale
		slideIn(0.42)
	end
	local function destroy()
		for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
		conns = {}
		if Screen then Screen:Destroy() end
	end
	local function closeUI()
		slideOut(0.3, function() pcall(destroy) end)
	end
	local function toggleAll()
		if Root.Visible then minimizeUI() else restoreUI() end
	end
	local function resetPos() Saved.win = nil; centerRoot() end

	ctrlButton("...", -102, function() Settings.Visible = not Settings.Visible end)
	ctrlButton("–", -70, minimizeUI)
	ctrlButton("×", -38, closeUI)
	pressable(pillBtn, 0.96)
	makeFloatDrag(pillBtn, Pill, function()
		if justDragged then justDragged = false; return end
		pillNotify("开启成功", 3)
	end, "pill")
	makeFloatDrag(Mini, Mini, restoreUI)

	track(UIS.InputBegan:Connect(function(input, gp)
		if gp then return end
		if input.KeyCode == Config.ToggleKey then toggleAll() end
	end))

	task.defer(function()
		Root.Visible = true
		winScale.Scale = scale
		slideIn(0.45)
	end)

	if Config.EffectOn and Config.Effect ~= "none" then startEffect(Config.Effect) end

	local api = {
		destroy = destroy, toggle = toggleAll, reset = resetPos, restore = restoreUI,
		AddTab = addTab,
		AddSection = addSection,
		AddLabel = addLabel,
		AddButton = addButton,
		AddToggle = addToggle,
		AddSlider = addSlider,
		AddDropdown = addDropdown,
		AddTextBox = addTextBox,
		SelectTab = function(name) for i, it in ipairs(navItems) do if it.name == name then selectTab(i); break end end end,
		SetTheme = setTheme,
	}
	if type(_G.FantasyUI_Build) == "function" then pcall(_G.FantasyUI_Build, api) end

	if BgActive and (Config.PanelTransparency or 0) > 0 then
		local t = Config.PanelTransparency
		local cols = { Theme.card, Theme.cardHi, Theme.bezel, Theme.panel, Theme.sel }
		for _, d in ipairs(Win:GetDescendants()) do
			if d:IsA("GuiObject") and d.BackgroundTransparency < 0.95 and d ~= Inner and d ~= Sidebar then
				local bg = d.BackgroundColor3
				for _, c in ipairs(cols) do
					if math.abs(bg.R - c.R) < 0.02 and math.abs(bg.G - c.G) < 0.02 and math.abs(bg.B - c.B) < 0.02 then
						d.BackgroundTransparency = math.max(d.BackgroundTransparency, t)
						break
					end
				end
			end
		end
	end

	return api
end

UI = build()
_G.__FantasyUI = {
	Destroy = function() if UI then UI.destroy() end end,
	Toggle = function() if UI then UI.toggle() end end,
	Reset = function() if UI then UI.reset() end end,
	SetTheme = function(name) setTheme(name) end,
}
-- Combined startup continues into the feature integration below.

-- Feature integration
-- Fantasy full UI feature integration
do
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")
local LocalPlayer = Players.LocalPlayer
local state = getgenv().__FantasyPigTools or {}

if state.__enhanceCleanup then pcall(state.__enhanceCleanup) end
local gameMt = getrawmetatable(game)
local current = gameMt and gameMt.__namecall
if current then pcall(function() restorefunction(current) end) end

for _, connection in ipairs(state.connections or {}) do
    pcall(function() connection:Disconnect() end)
end
if state.__rangeSyncCleanup then pcall(state.__rangeSyncCleanup) end
for _, bundle in pairs(state.drawings or {}) do
    if type(bundle) == "table" then
        for _, object in pairs(bundle) do
            if object and type(object.Remove) == "function" then pcall(object.Remove, object) end
        end
    end
end

state.connections = {}
state.drawings = {}
state.SilentAim = state.SilentAim ~= false
state.Esp = state.Esp ~= false
state.IncludeBots = true
state.FovEnabled = state.FovEnabled ~= false
state.Fov = tonumber(state.Fov) or 180
state.MaxDistance = tonumber(state.MaxDistance) or 500
state.fireSeen = 0
state.hitRewritten = 0
state.destroyed = false

local function valid(model)
    if not model or not model:IsA("Model") then return false end
    if model:GetAttribute("IsPig") ~= true or model:GetAttribute("Dead") == true then return false end
    if model:GetAttribute("OwnerUserId") == LocalPlayer.UserId then return false end
    return model:FindFirstChild("Root") ~= nil
end

local function position(model)
    local head = model:FindFirstChild("Head", true)
    local root = model:FindFirstChild("Root")
    if head then
        local ok, p = pcall(function() return head.WorldPosition end)
        if ok and typeof(p) == "Vector3" then return p end
        if head:IsA("BasePart") then return head.Position end
    end
    if root and root:IsA("BasePart") then return root.Position + Vector3.new(0, 1.5, 0) end
    return nil
end

local function pick(origin, direction)
    local camera = Workspace.CurrentCamera
    local folder = Workspace:FindFirstChild("Pigs")
    if not camera or not folder then return nil end
    local view = direction.Unit
    local angleLimit = math.clamp((tonumber(state.Fov) or 180) / 10, 5, 90)
    local best, bestPos, bestAngle = nil, nil, math.huge
    for _, model in ipairs(folder:GetChildren()) do
        if valid(model) then
            local p = position(model)
            if p and (p - origin).Magnitude <= state.MaxDistance then
                local angle = math.deg(math.acos(math.clamp(view:Dot((p - origin).Unit), -1, 1)))
                local screen, onScreen = camera:WorldToViewportPoint(p)
                if onScreen and screen.Z > 0 and (not state.FovEnabled or angle <= angleLimit) and angle < bestAngle then
                    best, bestPos, bestAngle = model, p, angle
                end
            end
        end
    end
    return best, bestPos
end

local request = ReplicatedStorage:FindFirstChild("WPF")
    and ReplicatedStorage.WPF:FindFirstChild("Remotes")
    and ReplicatedStorage.WPF.Remotes:FindFirstChild("Request")
local original
if request then
    original = nil
    original = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
        local method = getnamecallmethod()
        if state.SilentAim and not checkcaller() and self == request and method == "FireServer" then
            state.fireSeen += 1
            local args = table.pack(...)
            if args[1] == "Fire" and type(args[2]) == "table" then
                local packet = args[2]
                if typeof(packet.origin) == "Vector3" and typeof(packet.dir) == "Vector3" then
                    local picked, targetPos = pick(packet.origin, packet.dir)
                    if picked and targetPos then
                        local rewritten = {}
                        for key, value in pairs(packet) do rewritten[key] = value end
                        rewritten.dir = (targetPos - packet.origin).Unit
                        rewritten.hits = {{pig = picked, pos = targetPos, pellets = 1}}
                        rewritten.balloons = nil
                        rewritten.ground = nil
                        state.hitRewritten += 1
                        return original(self, args[1], rewritten)
                    end
                end
            end
        end
        return original(self, ...)
    end))
end

local function draw(className)
    local ok, object = pcall(function() return Drawing.new(className) end)
    return ok and object or nil
end

local function remove(model)
    local bundle = state.drawings[model]
    if not bundle then return end
    for _, object in pairs(bundle) do
        if object and type(object.Remove) == "function" then pcall(object.Remove, object) end
    end
    state.drawings[model] = nil
end

local function make(model)
    local b = {box = draw("Square"), name = draw("Text"), health = draw("Square")}
    if b.box then b.box.Thickness = 1; b.box.Filled = false; b.box.Visible = false end
    if b.name then b.name.Size = 13; b.name.Center = true; b.name.Outline = true; b.name.Visible = false end
    if b.health then b.health.Filled = true; b.health.Visible = false end
    state.drawings[model] = b
    return b
end

local function hide(b)
    if b.box then b.box.Visible = false end
    if b.name then b.name.Visible = false end
    if b.health then b.health.Visible = false end
end

local function update(model, b)
    local camera = Workspace.CurrentCamera
    if not camera or not valid(model) then hide(b); return end
    local ok, cf, size = pcall(function() return model:GetBoundingBox() end)
    if not ok then hide(b); return end
    local h = size * 0.5
    local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
    local any = false
    for _, o in ipairs({
        Vector3.new(-h.X,-h.Y,-h.Z), Vector3.new(-h.X,-h.Y,h.Z),
        Vector3.new(-h.X,h.Y,-h.Z), Vector3.new(-h.X,h.Y,h.Z),
        Vector3.new(h.X,-h.Y,-h.Z), Vector3.new(h.X,-h.Y,h.Z),
        Vector3.new(h.X,h.Y,-h.Z), Vector3.new(h.X,h.Y,h.Z),
    }) do
        local p = camera:WorldToViewportPoint(cf:PointToWorldSpace(o))
        if p.Z > 0 then
            minX, minY = math.min(minX,p.X), math.min(minY,p.Y)
            maxX, maxY = math.max(maxX,p.X), math.max(maxY,p.Y)
            any = true
        end
    end
    if not any then hide(b); return end
    local color = model:GetAttribute("IsBot") and Color3.fromRGB(255,210,70) or Color3.fromRGB(255,90,110)
    local width, height = math.max(2,maxX-minX), math.max(2,maxY-minY)
    if b.box then b.box.Position=Vector2.new(minX,minY); b.box.Size=Vector2.new(width,height); b.box.Color=color; b.box.Visible=state.Esp end
    if b.name then b.name.Text=tostring(model:GetAttribute("DisplayName") or model.Name); b.name.Position=Vector2.new((minX+maxX)/2,minY-16); b.name.Color=color; b.name.Visible=state.Esp end
    if b.health then
        local hp=math.clamp((tonumber(model:GetAttribute("Health")) or 100)/100,0,1)
        b.health.Position=Vector2.new(minX-5,maxY-height*hp); b.health.Size=Vector2.new(3,height*hp); b.health.Color=Color3.fromRGB(80,230,120); b.health.Visible=state.Esp
    end
end

table.insert(state.connections, RunService.RenderStepped:Connect(function()
    local folder = Workspace:FindFirstChild("Pigs")
    if not folder then return end
    for model in pairs(state.drawings) do if not model.Parent or not valid(model) then remove(model) end end
    for _, model in ipairs(folder:GetChildren()) do
        if valid(model) then update(model, state.drawings[model] or make(model)) end
    end
end))

local oldDestroy = state.Destroy
state.Destroy = function()
    for _, connection in ipairs(state.connections) do pcall(function() connection:Disconnect() end) end
    for model in pairs(state.drawings) do remove(model) end
    if original then pcall(function() restorefunction(original) end) end
    if oldDestroy then pcall(oldDestroy) end
    getgenv().__FantasyPigTools = nil
end
state.restoreHook = function()
    if original then pcall(function() restorefunction(original) end); original=nil end
end
getgenv().__FantasyPigTools = state
end

do
local gui=game:GetService("CoreGui"):FindFirstChild("FantasyUI")
local state=getgenv().__FantasyPigTools
local page
if gui then
 for _,label in ipairs(gui:GetDescendants()) do
  if label:IsA("TextLabel") and label.Text=="静默自瞄" then page=label:FindFirstAncestorOfClass("ScrollingFrame");break end
 end
end
if not page then return "battle page missing" end
if page:FindFirstChild("FovToggle") then return "already present" end
local row=Instance.new("Frame");row.Name="FovToggle";row.Size=UDim2.new(1,-4,0,36);row.LayoutOrder=7;row.BackgroundColor3=Color3.fromRGB(45,45,49);row.BorderSizePixel=0;row.Parent=page
local c=Instance.new("UICorner");c.CornerRadius=UDim.new(0,8);c.Parent=row
local label=Instance.new("TextLabel");label.BackgroundTransparency=1;label.Position=UDim2.fromOffset(12,0);label.Size=UDim2.new(1,-70,1,0);label.Font=Enum.Font.GothamMedium;label.Text="启用FOV限制";label.TextSize=13;label.TextColor3=Color3.fromRGB(240,240,245);label.TextXAlignment=Enum.TextXAlignment.Left;label.Parent=row
local sw=Instance.new("Frame");sw.Size=UDim2.fromOffset(38,20);sw.Position=UDim2.new(1,-48,0.5,-10);sw.BorderSizePixel=0;sw.Parent=row
local sc=Instance.new("UICorner");sc.CornerRadius=UDim.new(1,0);sc.Parent=sw
local knob=Instance.new("Frame");knob.Size=UDim2.fromOffset(16,16);knob.BorderSizePixel=0;knob.Parent=sw
local kc=Instance.new("UICorner");kc.CornerRadius=UDim.new(1,0);kc.Parent=knob
local hit=Instance.new("TextButton");hit.Size=UDim2.fromScale(1,1);hit.BackgroundTransparency=1;hit.Text="";hit.Parent=row
local function render() sw.BackgroundColor3=state.FovEnabled and Color3.fromRGB(120,180,255) or Color3.fromRGB(23,23,25);knob.Position=state.FovEnabled and UDim2.new(0,20,0.5,-8) or UDim2.new(0,2,0.5,-8) end
render()
hit.MouseButton1Click:Connect(function() state.FovEnabled=not state.FovEnabled;render() end)
end

do
local RunService = game:GetService("RunService")
local genv = getgenv()
local state = genv.__FantasyPigTools
if not state then return end
local old = genv.__FantasyPigFovState
if old then
    if old.connection then pcall(function() old.connection:Disconnect() end) end
    if old.circle then pcall(function() old.circle:Remove() end) end
    if old.label then pcall(function() old.label:Remove() end) end
end
local fovState = {}
genv.__FantasyPigFovState = fovState
local function makeDrawing(className)
    local ok, object = pcall(function() return Drawing.new(className) end)
    return ok and object or nil
end
fovState.circle = makeDrawing("Circle")
fovState.label = makeDrawing("Text")
if fovState.circle then
    local circle = fovState.circle
    circle.Filled = false
    circle.Thickness = 1.5
    circle.Color = Color3.fromRGB(120, 180, 255)
    circle.Transparency = 1
    circle.Visible = false
    if fovState.label then
        fovState.label.Size = 13
        fovState.label.Center = true
        fovState.label.Outline = true
        fovState.label.Color = Color3.fromRGB(180, 215, 255)
        fovState.label.Transparency = 1
        fovState.label.Visible = false
    end
    local function updateFov()
        local current = genv.__FantasyPigTools
        local camera = workspace.CurrentCamera
        if not current or not camera then
            circle.Visible = false
            if fovState.label then fovState.label.Visible = false end
            return
        end
        local viewport = camera.ViewportSize
        local center = Vector2.new(viewport.X * 0.5, viewport.Y * 0.5)
        local radius = math.clamp(tonumber(current.Fov) or 180, 10, math.max(10, math.min(viewport.X, viewport.Y) * 0.48))
        local enabled = current.FovEnabled == true and current.SilentAim == true
        circle.Position = center
        circle.Radius = radius
        circle.Color = enabled and Color3.fromRGB(120, 180, 255) or Color3.fromRGB(90, 90, 100)
        circle.Visible = enabled
        if fovState.label then
            fovState.label.Text = string.format("FOV %.0f", radius)
            fovState.label.Position = center + Vector2.new(0, radius + 8)
            fovState.label.Visible = enabled
        end
    end
    fovState.connection = RunService.RenderStepped:Connect(updateFov)
    updateFov()
end
end

do
local RunService=game:GetService("RunService")
local state=getgenv().__FantasyPigTools
if not state then return "state missing" end
state.Esp=true
state.IncludeBots=true
if state.__markerCleanup then pcall(state.__markerCleanup) end
local l1,l2
pcall(function() l1=Drawing.new("Line");l2=Drawing.new("Line") end)
if not l1 or not l2 then return "drawing unavailable" end
for _,l in ipairs({l1,l2}) do l.Thickness=2;l.Color=Color3.fromRGB(255,80,80);l.Visible=false end
local last=state.hitRewritten or 0
local untilTime=0
local conn=RunService.RenderStepped:Connect(function()
    local cam=workspace.CurrentCamera
    if not cam then return end
    if (state.hitRewritten or 0)>last then last=state.hitRewritten;untilTime=os.clock()+0.14 end
    local center=Vector2.new(cam.ViewportSize.X*0.5,cam.ViewportSize.Y*0.5)
    local r=8
    l1.From=center-Vector2.new(r,r);l1.To=center+Vector2.new(r,r)
    l2.From=center+Vector2.new(r,-r);l2.To=center+Vector2.new(-r,r)
    local visible=os.clock()<untilTime and state.SilentAim
    l1.Visible=visible;l2.Visible=visible
end)
state.__markerCleanup=function()
    if conn then pcall(function() conn:Disconnect() end);conn=nil end
    for _,l in ipairs({l1,l2}) do if l and type(l.Remove)=="function" then pcall(l.Remove,l) end end
end
table.insert(state.connections,conn)
end

return "Fantasy full UI features loaded"

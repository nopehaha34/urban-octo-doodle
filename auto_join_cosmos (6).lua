-- Auto Join | Cosmos UI (UI riêng, giao diện vũ trụ)
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local VirtualUser = game:GetService("VirtualUser")
local LocalPlayer = Players.LocalPlayer

local GUI_NAME = "AutoJoinCosmos"
local MACRO_FILE = "AutoJoin_Macro.json"       -- các macro đã rec
local SETTINGS_FILE = "AutoJoin_Settings.json" -- trạng thái nút On/Off + mục đã chọn

-- 2 = "bên trong của bên trong" của LiftDesign
-- Nếu danh sách ra sai tên thì đổi thành 1
local DEPTH = 2

-- chạy lại script thì dọn bản cũ
local genv = (getgenv and getgenv()) or _G
if genv.AutoJoinCosmosStop then
    pcall(genv.AutoJoinCosmosStop)
end

local alive = true
local afkConn
local recording, playing = false, false
local macroToken, t0 = 0, 0
local Moves, RawRemotes = {}, {}
local LiftDD, MacroDD, PlayT, LoopT

genv.AutoJoinCosmosStop = function()
    alive = false
    recording, playing = false, false
    if afkConn then
        afkConn:Disconnect()
        afkConn = nil
    end
    if genv.AutoJoinCosmosGui then
        pcall(function() genv.AutoJoinCosmosGui:Destroy() end)
    end
end

-- ===================== FILE / SETTINGS =====================
local function readJson(file)
    local ok, data = pcall(function()
        if isfile(file) then
            return HttpService:JSONDecode(readfile(file))
        end
    end)
    return (ok and type(data) == "table") and data or nil
end

local function writeJson(file, data)
    return pcall(function()
        writefile(file, HttpService:JSONEncode(data))
    end)
end

local Settings = readJson(SETTINGS_FILE) or {}
if type(Settings.toggles) ~= "table" then
    Settings.toggles = {}
end

local function saveSettings()
    writeJson(SETTINGS_FILE, Settings)
end

-- ===================== UI HELPERS =====================
-- Kiểu bảng điều khiển: tab bên trái, ô tìm kiếm, mục thu gọn được, kéo góc dưới phải để đổi cỡ
local C = {
    bg = Color3.fromRGB(24, 24, 28),
    side = Color3.fromRGB(29, 29, 34),
    row = Color3.fromRGB(35, 35, 41),
    line = Color3.fromRGB(56, 56, 64),
    accent = Color3.fromRGB(122, 162, 245),
    accentText = Color3.fromRGB(150, 180, 245),
    sel = Color3.fromRGB(62, 74, 112),
    text = Color3.fromRGB(240, 240, 245),
    sub = Color3.fromRGB(165, 165, 176),
    off = Color3.fromRGB(18, 18, 21),
    rainbow = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 70, 70)),
        ColorSequenceKeypoint.new(1 / 6, Color3.fromRGB(255, 160, 50)),
        ColorSequenceKeypoint.new(2 / 6, Color3.fromRGB(255, 225, 60)),
        ColorSequenceKeypoint.new(3 / 6, Color3.fromRGB(80, 210, 90)),
        ColorSequenceKeypoint.new(4 / 6, Color3.fromRGB(70, 170, 255)),
        ColorSequenceKeypoint.new(5 / 6, Color3.fromRGB(110, 90, 240)),
        ColorSequenceKeypoint.new(1, Color3.fromRGB(190, 90, 230)),
    }),
}

-- Màu theme + độ trong suốt (chỉnh được ở tab UI Setting)
local Theme = {
    accent = Color3.fromRGB(122, 162, 245),
    bg = Color3.fromRGB(24, 24, 28),
    trans = 0,
}
pcall(function()
    local u = Settings.ui
    if type(u) ~= "table" then return end
    if type(u.accent) == "table" and #u.accent == 3 then
        Theme.accent = Color3.fromRGB(u.accent[1], u.accent[2], u.accent[3])
    end
    if type(u.bg) == "table" and #u.bg == 3 then
        Theme.bg = Color3.fromRGB(u.bg[1], u.bg[2], u.bg[3])
    end
    if type(u.trans) == "number" then
        Theme.trans = math.clamp(u.trans, 0, 0.8)
    end
end)

local Repaint = {} -- các hàm vẽ lại nút khi đổi màu theme

local function toRGB(c)
    return math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5)
end

-- new: tạo đối tượng. Đối tượng nào dùng màu theme (C.bg, C.accent...) được ghi nhớ để đổi màu lúc chạy
-- (thêm NoTheme = true để đối tượng đó không bị đổi màu)
local new, applyTheme
do
    local THEME_KEYS = { "bg", "side", "row", "line", "accent", "accentText", "sel", "off" }
    local THEME_PROPS = { "BackgroundColor3", "TextColor3", "Color", "ScrollBarImageColor3", "PlaceholderColor3" }
    local TRANSP_KEYS = { bg = true, side = true, row = true } -- màu nền chịu ảnh hưởng độ trong suốt
    local Themed = {}
    local saveToken = 0

    local function deriveColors()
        local bg, ac = Theme.bg, Theme.accent
        local white, black = Color3.new(1, 1, 1), Color3.new(0, 0, 0)
        C.bg = bg
        C.side = bg:Lerp(white, 0.03)
        C.row = bg:Lerp(white, 0.06)
        C.line = bg:Lerp(white, 0.14)
        C.off = bg:Lerp(black, 0.25)
        C.accent = ac
        C.accentText = ac:Lerp(white, 0.2)
        C.sel = ac:Lerp(bg, 0.55)
    end
    deriveColors()

    local function themeKey(v)
        if typeof(v) ~= "Color3" then return nil end
        for _, k in ipairs(THEME_KEYS) do
            if C[k] == v then return k end
        end
    end

    function new(class, props)
        local noTheme = props.NoTheme
        props.NoTheme = nil
        local o = Instance.new(class)
        local parent = props.Parent
        props.Parent = nil
        for k, v in pairs(props) do
            o[k] = v
        end
        o.Parent = parent
        if not noTheme then
            for _, prop in ipairs(THEME_PROPS) do
                local key = themeKey(props[prop])
                if key then
                    local base = (prop == "BackgroundColor3") and (props.BackgroundTransparency or 0) or 0
                    table.insert(Themed, { inst = o, prop = prop, key = key, base = base })
                    if prop == "BackgroundColor3" and TRANSP_KEYS[key] then
                        o.BackgroundTransparency = 1 - (1 - base) * (1 - Theme.trans)
                    end
                end
            end
        end
        return o
    end

    function applyTheme()
        deriveColors()
        for i = #Themed, 1, -1 do
            local e = Themed[i]
            if e.inst.Parent == nil then
                table.remove(Themed, i)
            else
                e.inst[e.prop] = C[e.key]
                if e.prop == "BackgroundColor3" and TRANSP_KEYS[e.key] then
                    e.inst.BackgroundTransparency = 1 - (1 - e.base) * (1 - Theme.trans)
                end
            end
        end
        for _, f in ipairs(Repaint) do
            pcall(f)
        end
        Settings.ui = {
            accent = { toRGB(Theme.accent) },
            bg = { toRGB(Theme.bg) },
            trans = Theme.trans,
        }
        saveToken += 1
        local my = saveToken
        task.delay(0.6, function()
            if my == saveToken then saveSettings() end
        end)
    end
end

local function corner(o, r)
    new("UICorner", { CornerRadius = UDim.new(0, r), Parent = o })
end

local function stroke(o, color, th, tr)
    return new("UIStroke", {
        Color = color,
        Thickness = th or 1,
        Transparency = tr or 0,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        Parent = o,
    })
end

local function guiParent()
    local ok, h = pcall(function() return gethui and gethui() end)
    if ok and h then return h end
    local ok2, cg = pcall(function() return game:GetService("CoreGui") end)
    if ok2 and cg then return cg end
    return LocalPlayer:WaitForChild("PlayerGui")
end

local Gui = new("ScreenGui", {
    Name = GUI_NAME,
    ResetOnSpawn = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    DisplayOrder = 999,
    IgnoreGuiInset = true,
})
do
    local parent = guiParent()
    pcall(function()
        local old = parent:FindFirstChild(GUI_NAME)
        if old then old:Destroy() end
    end)
    if not pcall(function() Gui.Parent = parent end) then
        Gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
    end
    genv.AutoJoinCosmosGui = Gui
end

-- kéo thả (và bấm nhẹ nếu có onTap)
local function makeDraggable(handle, target, onTap)
    local dragging, moved = false, false
    local startPos, startInput
    handle.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging, moved = true, false
            startInput = input.Position
            startPos = target.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                    if onTap and not moved then
                        onTap()
                    end
                end
            end)
        end
    end)
    UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            local d = input.Position - startInput
            if d.Magnitude > 6 then moved = true end
            target.Position = UDim2.new(
                startPos.X.Scale, startPos.X.Offset + d.X,
                startPos.Y.Scale, startPos.Y.Offset + d.Y
            )
        end
    end)
end

-- cửa sổ chính
local cam = workspace.CurrentCamera
local vp = cam and cam.ViewportSize or Vector2.new(800, 400)
local scale = math.clamp(math.min(vp.X / 500, vp.Y / 300), 0.55, 1)
local WIN_W, WIN_H, SIDE_W = 460, 270, 118
local curSize = Vector2.new(WIN_W, WIN_H)

local function centerPos()
    return UDim2.fromOffset(
        math.max(0, (vp.X - WIN_W * scale) / 2),
        math.max(0, (vp.Y - WIN_H * scale) / 2)
    )
end

local Main = new("Frame", {
    Name = "Main",
    Position = centerPos(),
    Size = UDim2.fromOffset(WIN_W, WIN_H),
    BackgroundColor3 = C.bg,
    BorderSizePixel = 0,
    ClipsDescendants = true,
    Parent = Gui,
})
corner(Main, 8)
stroke(Main, C.line, 1, 0)
local uiScale = new("UIScale", { Scale = scale, Parent = Main })

-- thanh trên: tên, nút thu thanh bên, ô tìm kiếm, nút thu nhỏ
local DragArea, BackBtn, SearchBox, MinBtn
do
    local Header = new("Frame", {
        Size = UDim2.new(1, 0, 0, 34),
        BackgroundTransparency = 1,
        Parent = Main,
    })
    new("Frame", {
        Size = UDim2.new(1, 0, 0, 1),
        Position = UDim2.new(0, 0, 1, -1),
        BackgroundColor3 = C.line,
        BorderSizePixel = 0,
        Parent = Header,
    })
    DragArea = new("Frame", {
        Size = UDim2.fromOffset(150, 34),
        BackgroundTransparency = 1,
        Parent = Header,
    })
    new("TextLabel", {
        Size = UDim2.new(1, -8, 1, 0),
        Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1,
        Text = "🌌 Auto Join",
        TextColor3 = C.accentText,
        Font = Enum.Font.GothamBold,
        TextSize = 14,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = DragArea,
    })
    BackBtn = new("TextButton", {
        Size = UDim2.fromOffset(24, 24),
        Position = UDim2.fromOffset(154, 5),
        BackgroundTransparency = 1,
        Text = "<",
        TextColor3 = C.text,
        Font = Enum.Font.GothamBold,
        TextSize = 16,
        Parent = Header,
    })
    new("Frame", {
        Size = UDim2.fromOffset(1, 18),
        Position = UDim2.fromOffset(182, 8),
        BackgroundColor3 = C.line,
        BorderSizePixel = 0,
        Parent = Header,
    })
    new("TextLabel", {
        Size = UDim2.fromOffset(20, 34),
        Position = UDim2.fromOffset(188, 0),
        BackgroundTransparency = 1,
        Text = "🔍",
        TextColor3 = C.sub,
        TextSize = 13,
        Parent = Header,
    })
    SearchBox = new("TextBox", {
        Size = UDim2.new(1, -258, 0, 24),
        Position = UDim2.fromOffset(210, 5),
        BackgroundTransparency = 1,
        Text = "",
        PlaceholderText = "Search...",
        PlaceholderColor3 = C.sub,
        TextColor3 = C.text,
        Font = Enum.Font.Gotham,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        ClearTextOnFocus = false,
        Parent = Header,
    })
    MinBtn = new("TextButton", {
        Size = UDim2.fromOffset(26, 22),
        Position = UDim2.new(1, -34, 0, 6),
        BackgroundColor3 = C.row,
        Text = "—",
        TextColor3 = C.text,
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        Parent = Header,
    })
    corner(MinBtn, 5)
end

-- thanh bên trái: tên game + danh sách tab + UI Setting ở dưới
local Sidebar = new("Frame", {
    Position = UDim2.fromOffset(8, 42),
    Size = UDim2.new(0, SIDE_W, 1, -50),
    BackgroundColor3 = C.side,
    BorderSizePixel = 0,
    Parent = Main,
})
corner(Sidebar, 6)
new("TextLabel", {
    Size = UDim2.new(1, -12, 0, 26),
    Position = UDim2.fromOffset(8, 2),
    BackgroundTransparency = 1,
    Text = "TOILET TOWER DEFENSE",
    TextColor3 = C.text,
    Font = Enum.Font.GothamBold,
    TextSize = 10,
    TextWrapped = true,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = Sidebar,
})
local TabList = new("ScrollingFrame", {
    Position = UDim2.fromOffset(4, 30),
    Size = UDim2.new(1, -8, 1, -66),
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    ScrollBarThickness = 2,
    ScrollBarImageColor3 = C.line,
    CanvasSize = UDim2.new(),
    AutomaticCanvasSize = Enum.AutomaticSize.Y,
    Parent = Sidebar,
})
new("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder, Parent = TabList })
local SideBottom = new("Frame", {
    Position = UDim2.new(0, 4, 1, -32),
    Size = UDim2.new(1, -8, 0, 28),
    BackgroundTransparency = 1,
    Parent = Sidebar,
})

-- vùng nội dung bên phải
local Content = new("Frame", {
    Position = UDim2.fromOffset(SIDE_W + 16, 42),
    Size = UDim2.new(1, -(SIDE_W + 24), 1, -50),
    BackgroundTransparency = 1,
    Parent = Main,
})
local PageTitle = new("TextLabel", {
    Size = UDim2.new(1, 0, 0, 22),
    Position = UDim2.fromOffset(4, 0),
    BackgroundTransparency = 1,
    Text = "",
    TextColor3 = C.text,
    Font = Enum.Font.GothamBold,
    TextSize = 15,
    TextXAlignment = Enum.TextXAlignment.Left,
    Parent = Content,
})
local Holder = new("Frame", {
    Position = UDim2.fromOffset(0, 26),
    Size = UDim2.new(1, 0, 1, -26),
    BackgroundTransparency = 1,
    Parent = Content,
})

-- nút "<" thu / mở thanh bên
local sideOpen = true
BackBtn.MouseButton1Click:Connect(function()
    sideOpen = not sideOpen
    Sidebar.Visible = sideOpen
    local x = sideOpen and (SIDE_W + 16) or 8
    Content.Position = UDim2.fromOffset(x, 42)
    Content.Size = UDim2.new(1, -(x + 8), 1, -50)
    BackBtn.Text = sideOpen and "<" or ">"
end)

-- tam giác kéo đổi cỡ cửa sổ ở góc dưới phải
do
    new("Frame", {
        Size = UDim2.fromOffset(24, 24),
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.new(1, 0, 1, 0),
        Rotation = 45,
        BackgroundColor3 = C.text,
        BorderSizePixel = 0,
        ZIndex = 5,
        Parent = Main,
    })
    local Grip = new("TextButton", {
        Size = UDim2.fromOffset(28, 28),
        AnchorPoint = Vector2.new(1, 1),
        Position = UDim2.new(1, 0, 1, 0),
        BackgroundTransparency = 1,
        Text = "",
        ZIndex = 6,
        Parent = Main,
    })
    local resizing, startIn, startSize = false, nil, nil
    Grip.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            resizing = true
            startIn = input.Position
            startSize = curSize
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    resizing = false
                end
            end)
        end
    end)
    UserInputService.InputChanged:Connect(function(input)
        if resizing and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            local d = (input.Position - startIn) / uiScale.Scale
            curSize = Vector2.new(
                math.clamp(startSize.X + d.X, 340, 900),
                math.clamp(startSize.Y + d.Y, 210, 600)
            )
            Main.Size = UDim2.fromOffset(curSize.X, curSize.Y)
        end
    end)
end

-- nút tròn khi thu nhỏ
local Orb = new("TextButton", {
    Size = UDim2.fromOffset(40, 40),
    Position = UDim2.new(0, 14, 0.5, -20),
    BackgroundColor3 = C.side,
    Text = "🌌",
    TextSize = 20,
    AutoButtonColor = false,
    Visible = false,
    Parent = Gui,
})
corner(Orb, 20)
stroke(Orb, C.accent, 2, 0.1)

makeDraggable(DragArea, Main)
makeDraggable(Orb, Orb, function()
    Orb.Visible = false
    Main.Visible = true
end)
MinBtn.MouseButton1Click:Connect(function()
    Main.Visible = false
    Orb.Visible = true
end)

-- thông báo nhỏ
local Toast = new("TextLabel", {
    Size = UDim2.fromOffset(320, 28),
    AnchorPoint = Vector2.new(0.5, 0),
    Position = UDim2.new(0.5, 0, 0, 50),
    BackgroundColor3 = C.side,
    BackgroundTransparency = 0.05,
    TextColor3 = C.text,
    Font = Enum.Font.GothamMedium,
    TextSize = 13,
    Text = "",
    Visible = false,
    ZIndex = 50,
    Parent = Gui,
})
corner(Toast, 6)
stroke(Toast, C.accent, 1, 0.4)

local toastId = 0
local function notify(msg)
    toastId += 1
    local my = toastId
    Toast.Text = msg
    Toast.Visible = true
    task.delay(2.5, function()
        if my == toastId then
            Toast.Visible = false
        end
    end)
end

-- tab + trang + tìm kiếm
local Pages, TabBtns = {}, {}
local Rows = {} -- các dòng để tìm kiếm: { frame, parent, title, keys }
local currentTab
local SearchPage
local orderN = 0

local function nextOrder()
    orderN += 1
    return orderN
end

local function registerRow(frame, title, keys)
    table.insert(Rows, {
        frame = frame,
        parent = frame.Parent,
        title = tostring(title):lower(),
        keys = tostring(keys or ""):lower(),
    })
end

local function paintTabs()
    for n, b in pairs(TabBtns) do
        local on = (n == currentTab)
        b.BackgroundTransparency = on and 0 or 1
        b.TextColor3 = on and C.text or C.sub
    end
end
table.insert(Repaint, paintTabs)

local function selectTab(name)
    currentTab = name
    PageTitle.Text = name
    if SearchPage then SearchPage.Visible = false end
    for n, p in pairs(Pages) do
        p.Visible = (n == name)
    end
    paintTabs()
end

local function makePage()
    local page = new("ScrollingFrame", {
        Size = UDim2.fromScale(1, 1),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = C.line,
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        Visible = false,
        Parent = Holder,
    })
    new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = page })
    new("UIPadding", { PaddingRight = UDim.new(0, 6), PaddingBottom = UDim.new(0, 8), Parent = page })
    return page
end

SearchPage = makePage()

local function makeTab(name, order, bottom, icon)
    local btn = new("TextButton", {
        Size = UDim2.new(1, 0, 0, 28),
        BackgroundColor3 = C.sel,
        BackgroundTransparency = 1,
        Text = (icon and (icon .. "  ") or "") .. name,
        TextColor3 = C.sub,
        Font = Enum.Font.GothamMedium,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        AutoButtonColor = false,
        LayoutOrder = order,
        Parent = bottom and SideBottom or TabList,
    })
    corner(btn, 5)
    new("UIPadding", { PaddingLeft = UDim.new(0, 8), Parent = btn })
    local page = makePage()
    Pages[name], TabBtns[name] = page, btn
    btn.MouseButton1Click:Connect(function()
        if SearchBox.Text ~= "" then
            SearchBox.Text = ""
        end
        selectTab(name)
    end)
    return page
end

-- tìm kiếm: gom các dòng khớp (tên hoặc key) sang trang Search, xoá chữ thì trả về chỗ cũ
local function applySearch(query)
    query = (query:gsub("^%s+", ""):gsub("%s+$", "")):lower()
    for _, r in ipairs(Rows) do
        if r.frame.Parent ~= r.parent then
            r.frame.Parent = r.parent
        end
    end
    if query == "" then
        selectTab(currentTab or "Auto")
        return
    end
    for _, p in pairs(Pages) do
        p.Visible = false
    end
    SearchPage.Visible = true
    PageTitle.Text = "Search"
    for _, r in ipairs(Rows) do
        if r.title:find(query, 1, true) or r.keys:find(query, 1, true) then
            r.frame.Parent = SearchPage
        end
    end
end
SearchBox:GetPropertyChangedSignal("Text"):Connect(function()
    applySearch(SearchBox.Text)
end)

local function findCI(list, name)
    local low = tostring(name):lower()
    for _, v in ipairs(list) do
        if v:lower() == low then return v end
    end
end

-- mục thu gọn được: "– Tên ———"
local function makeSection(page, title)
    local wrap = new("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = nextOrder(),
        Parent = page,
    })
    new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = wrap })
    local head = new("TextButton", {
        Size = UDim2.new(1, 0, 0, 22),
        BackgroundTransparency = 1,
        Text = "",
        AutoButtonColor = false,
        LayoutOrder = 0,
        Parent = wrap,
    })
    local line = new("Frame", {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, 0, 0.5, 0),
        Size = UDim2.new(0, 0, 0, 2),
        BackgroundColor3 = C.accent,
        BorderSizePixel = 0,
        Parent = head,
    })
    new("UIGradient", {
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 0.3),
            NumberSequenceKeypoint.new(1, 1),
        }),
        Parent = line,
    })
    local label = new("TextLabel", {
        AutomaticSize = Enum.AutomaticSize.X,
        Size = UDim2.new(0, 0, 1, 0),
        BackgroundTransparency = 1,
        Text = "–  " .. title,
        TextColor3 = C.accentText,
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        Parent = head,
    })
    new("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 8), Parent = label })
    local function layoutLine()
        local w = (head.AbsoluteSize.X - label.AbsoluteSize.X) / uiScale.Scale - 4
        line.Size = UDim2.new(0, math.max(w, 0), 0, 2)
    end
    head:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutLine)
    label:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutLine)
    task.defer(layoutLine)
    local body = new("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = 1,
        Parent = wrap,
    })
    new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = body })
    local open = true
    head.MouseButton1Click:Connect(function()
        open = not open
        body.Visible = open
        label.Text = (open and "–  " or ">  ") .. title
    end)
    return body
end

-- nút On/Off (tự lưu trạng thái)
local Toggles = {}
local function makeToggle(page, text, key, default, cb)
    local state = Settings.toggles[key]
    if state == nil then state = default end
    state = state and true or false

    local row = new("TextButton", {
        Size = UDim2.new(1, 0, 0, 34),
        BackgroundColor3 = C.row,
        Text = "",
        AutoButtonColor = false,
        LayoutOrder = nextOrder(),
        Parent = page,
    })
    corner(row, 6)
    new("TextLabel", {
        Size = UDim2.new(1, -64, 1, 0),
        Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = C.text,
        Font = Enum.Font.GothamMedium,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = row,
    })
    local pill = new("Frame", {
        Size = UDim2.fromOffset(40, 20),
        Position = UDim2.new(1, -50, 0.5, -10),
        BackgroundColor3 = state and C.accent or C.off,
        BorderSizePixel = 0,
        Parent = row,
    })
    corner(pill, 10)
    stroke(pill, C.line, 1, 0)
    local knob = new("Frame", {
        Size = UDim2.fromOffset(14, 14),
        Position = state and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0,
        Parent = pill,
    })
    corner(knob, 7)
    table.insert(Repaint, function()
        pill.BackgroundColor3 = state and C.accent or C.off
    end)

    local obj = { cb = cb }
    function obj.Get()
        return state
    end
    function obj.Set(v, silent)
        state = v and true or false
        Settings.toggles[key] = state
        saveSettings()
        TweenService:Create(pill, TweenInfo.new(0.15), { BackgroundColor3 = state and C.accent or C.off }):Play()
        TweenService:Create(knob, TweenInfo.new(0.15), {
            Position = state and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3),
        }):Play()
        if not silent and cb then
            task.spawn(cb, state)
        end
    end
    row.MouseButton1Click:Connect(function()
        obj.Set(not state)
    end)
    Toggles[key] = obj
    registerRow(row, text, key)
    return obj
end

-- nút On/Off có ô nhập (ví dụ số giây), tự lưu trạng thái và nội dung ô nhập
local function makeToggleBox(page, text, key, cb, placeholder)
    local state = Settings.toggles[key] == true
    if type(Settings.inputs) ~= "table" then
        Settings.inputs = {}
    end

    local card = new("Frame", {
        Size = UDim2.new(1, 0, 0, 72),
        BackgroundColor3 = C.row,
        BorderSizePixel = 0,
        LayoutOrder = nextOrder(),
        Parent = page,
    })
    corner(card, 6)
    new("TextLabel", {
        Size = UDim2.new(1, -64, 0, 34),
        Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = C.text,
        Font = Enum.Font.GothamMedium,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = card,
    })
    local pill = new("Frame", {
        Size = UDim2.fromOffset(40, 20),
        Position = UDim2.new(1, -50, 0, 7),
        BackgroundColor3 = state and C.accent or C.off,
        BorderSizePixel = 0,
        Parent = card,
    })
    corner(pill, 10)
    stroke(pill, C.line, 1, 0)
    local knob = new("Frame", {
        Size = UDim2.fromOffset(14, 14),
        Position = state and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0,
        Parent = pill,
    })
    corner(knob, 7)
    local hit = new("TextButton", {
        Size = UDim2.new(1, 0, 0, 34),
        BackgroundTransparency = 1,
        Text = "",
        Parent = card,
    })
    local box = new("TextBox", {
        Size = UDim2.new(1, -16, 0, 28),
        Position = UDim2.fromOffset(8, 38),
        BackgroundColor3 = C.off,
        Text = tostring(Settings.inputs[key] or ""),
        PlaceholderText = placeholder or "",
        PlaceholderColor3 = C.sub,
        TextColor3 = C.text,
        Font = Enum.Font.Gotham,
        TextSize = 13,
        ClearTextOnFocus = false,
        Parent = card,
    })
    corner(box, 6)
    stroke(box, C.sub, 1, 0.3)
    box.FocusLost:Connect(function()
        Settings.inputs[key] = box.Text
        saveSettings()
    end)
    table.insert(Repaint, function()
        pill.BackgroundColor3 = state and C.accent or C.off
    end)

    local obj = { cb = cb }
    function obj.Get()
        return state
    end
    function obj.GetText()
        return box.Text
    end
    function obj.Set(v, silent)
        state = v and true or false
        Settings.toggles[key] = state
        Settings.inputs[key] = box.Text
        saveSettings()
        TweenService:Create(pill, TweenInfo.new(0.15), { BackgroundColor3 = state and C.accent or C.off }):Play()
        TweenService:Create(knob, TweenInfo.new(0.15), {
            Position = state and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3),
        }):Play()
        if not silent and cb then
            task.spawn(cb, state)
        end
    end
    hit.MouseButton1Click:Connect(function()
        obj.Set(not state)
    end)
    Toggles[key] = obj
    registerRow(card, text, key)
    return obj
end

-- nút bấm (xanh nhạt)
local function makeButton(page, text, cb)
    local b = new("TextButton", {
        Size = UDim2.new(1, 0, 0, 32),
        BackgroundColor3 = C.accent,
        Text = text,
        TextColor3 = Color3.new(1, 1, 1),
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        LayoutOrder = nextOrder(),
        Parent = page,
    })
    corner(b, 6)
    b.MouseButton1Click:Connect(function()
        task.spawn(cb)
    end)
    registerRow(b, text)
    return b
end

-- nhiều nút trên 1 hàng
local function makeButtons(page, defs)
    local row = new("Frame", {
        Size = UDim2.new(1, 0, 0, 32),
        BackgroundTransparency = 1,
        LayoutOrder = nextOrder(),
        Parent = page,
    })
    new("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal,
        Padding = UDim.new(0, 6),
        SortOrder = Enum.SortOrder.LayoutOrder,
        Parent = row,
    })
    local n, names = #defs, {}
    for i, d in ipairs(defs) do
        local b = new("TextButton", {
            Size = UDim2.new(1 / n, -6 * (n - 1) / n, 1, 0),
            BackgroundColor3 = C.accent,
            Text = d[1],
            TextColor3 = Color3.new(1, 1, 1),
            Font = Enum.Font.GothamBold,
            TextSize = 13,
            LayoutOrder = i,
            Parent = row,
        })
        corner(b, 6)
        b.MouseButton1Click:Connect(function()
            task.spawn(d[2])
        end)
        table.insert(names, d[1])
    end
    registerRow(row, table.concat(names, " "))
end

-- thanh kéo:  [-] ━━●━━ [+]
local function makeSlider(page, title, min, max, step, init, onChange)
    local value = math.clamp(init, min, max)
    local card = new("Frame", {
        Size = UDim2.new(1, 0, 0, 54),
        BackgroundColor3 = C.row,
        BorderSizePixel = 0,
        LayoutOrder = nextOrder(),
        Parent = page,
    })
    corner(card, 6)
    new("TextLabel", {
        Size = UDim2.new(1, -80, 0, 18),
        Position = UDim2.fromOffset(10, 4),
        BackgroundTransparency = 1,
        Text = title,
        TextColor3 = C.text,
        Font = Enum.Font.GothamMedium,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = card,
    })
    local valLbl = new("TextLabel", {
        Size = UDim2.fromOffset(60, 18),
        Position = UDim2.new(1, -68, 0, 4),
        BackgroundTransparency = 1,
        Text = "",
        TextColor3 = C.sub,
        Font = Enum.Font.GothamMedium,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Right,
        Parent = card,
    })
    local minus = new("TextButton", {
        Size = UDim2.fromOffset(24, 22),
        Position = UDim2.fromOffset(8, 26),
        BackgroundColor3 = C.off,
        Text = "–",
        TextColor3 = C.text,
        Font = Enum.Font.GothamBold,
        TextSize = 14,
        Parent = card,
    })
    corner(minus, 5)
    local plus = new("TextButton", {
        Size = UDim2.fromOffset(24, 22),
        Position = UDim2.new(1, -32, 0, 26),
        BackgroundColor3 = C.off,
        Text = "+",
        TextColor3 = C.text,
        Font = Enum.Font.GothamBold,
        TextSize = 14,
        Parent = card,
    })
    corner(plus, 5)
    local track = new("Frame", {
        Position = UDim2.new(0, 40, 0, 33),
        Size = UDim2.new(1, -80, 0, 8),
        BackgroundColor3 = C.off,
        BorderSizePixel = 0,
        Parent = card,
    })
    corner(track, 4)
    local fill = new("Frame", {
        Size = UDim2.fromScale(0, 1),
        BackgroundColor3 = C.accent,
        BorderSizePixel = 0,
        Parent = track,
    })
    corner(fill, 4)
    local knob = new("Frame", {
        Size = UDim2.fromOffset(14, 14),
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0, 0.5),
        BackgroundColor3 = Color3.new(1, 1, 1),
        BorderSizePixel = 0,
        ZIndex = 2,
        Parent = track,
    })
    corner(knob, 7)
    local hit = new("TextButton", {
        Size = UDim2.new(1, 0, 0, 26),
        Position = UDim2.new(0, 0, 0.5, -13),
        BackgroundTransparency = 1,
        Text = "",
        Parent = track,
    })

    local obj = {}
    local function snap(v)
        v = math.floor((v - min) / step + 0.5) * step + min
        return math.clamp(v, min, max)
    end
    local function render()
        local f = (value - min) / (max - min)
        fill.Size = UDim2.fromScale(f, 1)
        knob.Position = UDim2.fromScale(f, 0.5)
        if step < 1 then
            valLbl.Text = string.format("%.2f", value)
        else
            valLbl.Text = string.format("%d", math.floor(value + 0.5))
        end
    end
    function obj.Get()
        return value
    end
    function obj.Set(v, silent)
        value = snap(v)
        render()
        if not silent and onChange then
            task.spawn(onChange, value)
        end
    end
    render()

    local dragging = false
    local function fromInput(input)
        local w = track.AbsoluteSize.X
        if w <= 0 then return end
        obj.Set(min + (max - min) * math.clamp((input.Position.X - track.AbsolutePosition.X) / w, 0, 1))
    end
    hit.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            fromInput(input)
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end)
        end
    end)
    UserInputService.InputChanged:Connect(function(input)
        if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch) then
            fromInput(input)
        end
    end)
    minus.MouseButton1Click:Connect(function()
        obj.Set(value - step)
    end)
    plus.MouseButton1Click:Connect(function()
        obj.Set(value + step)
    end)
    registerRow(card, title)
    return obj
end

-- hàng ô màu chọn nhanh
local function makeSwatches(page, title, colors, cb)
    local card = new("Frame", {
        Size = UDim2.new(1, 0, 0, 58),
        BackgroundColor3 = C.row,
        BorderSizePixel = 0,
        LayoutOrder = nextOrder(),
        Parent = page,
    })
    corner(card, 6)
    new("TextLabel", {
        Size = UDim2.new(1, -16, 0, 18),
        Position = UDim2.fromOffset(10, 4),
        BackgroundTransparency = 1,
        Text = title,
        TextColor3 = C.text,
        Font = Enum.Font.GothamMedium,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        Parent = card,
    })
    local row = new("Frame", {
        Size = UDim2.new(1, -16, 0, 24),
        Position = UDim2.fromOffset(10, 28),
        BackgroundTransparency = 1,
        Parent = card,
    })
    new("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal,
        Padding = UDim.new(0, 8),
        SortOrder = Enum.SortOrder.LayoutOrder,
        Parent = row,
    })
    for i, c in ipairs(colors) do
        local b = new("TextButton", {
            Size = UDim2.fromOffset(24, 24),
            BackgroundColor3 = c,
            Text = "",
            LayoutOrder = i,
            NoTheme = true,
            Parent = row,
        })
        corner(b, 12)
        b.MouseButton1Click:Connect(function()
            cb(c)
        end)
    end
    registerRow(card, title)
end

-- dropdown (có thể thêm nút sửa tên / xoá cho từng mục)
local function makeDropdown(page, title, onChange, actions, opts)
    opts = opts or {}
    local multi, colors = opts.multi, opts.colors or {}
    local obj = { Value = nil, Values = {}, Selected = {} }
    local optBtns = {}
    local card = new("Frame", {
        Size = UDim2.new(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundColor3 = C.row,
        BorderSizePixel = 0,
        LayoutOrder = nextOrder(),
        Parent = page,
    })
    corner(card, 6)
    new("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder, Parent = card })
    new("UIPadding", {
        PaddingTop = UDim.new(0, 8),
        PaddingBottom = UDim.new(0, 8),
        PaddingLeft = UDim.new(0, 8),
        PaddingRight = UDim.new(0, 8),
        Parent = card,
    })
    new("TextLabel", {
        Size = UDim2.new(1, 0, 0, 16),
        BackgroundTransparency = 1,
        Text = title,
        TextColor3 = C.text,
        Font = Enum.Font.GothamBold,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        LayoutOrder = 1,
        Parent = card,
    })
    local box = new("TextButton", {
        Size = UDim2.new(1, 0, 0, 30),
        BackgroundColor3 = C.off,
        Text = "",
        AutoButtonColor = false,
        LayoutOrder = 2,
        Parent = card,
    })
    corner(box, 6)
    stroke(box, C.sub, 1, 0.3)
    local valueLabel = new("TextLabel", {
        Size = UDim2.new(1, -34, 1, 0),
        Position = UDim2.fromOffset(10, 0),
        BackgroundTransparency = 1,
        Text = "",
        TextColor3 = C.sub,
        Font = Enum.Font.Gotham,
        TextSize = 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Parent = box,
    })
    new("TextLabel", {
        Size = UDim2.fromOffset(24, 30),
        Position = UDim2.new(1, -26, 0, 0),
        BackgroundTransparency = 1,
        Text = "▼",
        TextColor3 = C.text,
        Font = Enum.Font.GothamBold,
        TextSize = 10,
        Parent = box,
    })
    local list = new("ScrollingFrame", {
        Size = UDim2.new(1, 0, 0, 112),
        BackgroundColor3 = C.off,
        BorderSizePixel = 0,
        ScrollBarThickness = 3,
        ScrollBarImageColor3 = C.line,
        CanvasSize = UDim2.new(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        Visible = false,
        LayoutOrder = 3,
        Parent = card,
    })
    corner(list, 6)
    new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder, Parent = list })
    new("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), Parent = list })

    local function refresh()
        local text = obj.Value
        if multi then
            local names = {}
            for _, n in ipairs(obj.Values) do
                if obj.Selected[n] then table.insert(names, n) end
            end
            text = #names > 0 and table.concat(names, ", ") or nil
        end
        valueLabel.Text = text or "Select..."
        valueLabel.TextColor3 = text and C.text or C.sub
        for n, b in pairs(optBtns) do
            b.BackgroundColor3 = (multi and obj.Selected[n]) and C.sel or C.row
        end
    end
    table.insert(Repaint, refresh)

    function obj.SetValue(v, silent)
        obj.Value = v
        refresh()
        if not silent and onChange then
            task.spawn(onChange, v)
        end
    end

    function obj.IsSelected(name)
        return obj.Selected[name] == true
    end

    -- chọn sẵn các mục (không gọi onChange)
    function obj.SetSelected(list)
        obj.Selected = {}
        for _, n in ipairs(list) do
            obj.Selected[n] = true
        end
        refresh()
    end

    function obj.SetValues(vals)
        obj.Values = vals
        optBtns = {}
        for _, c in ipairs(list:GetChildren()) do
            if c:IsA("GuiObject") then c:Destroy() end
        end
        for i, name in ipairs(vals) do
            local row = new("Frame", {
                Size = UDim2.new(1, -10, 0, 26),
                BackgroundTransparency = 1,
                LayoutOrder = i,
                Parent = list,
            })
            local nameBtn = new("TextButton", {
                Size = actions and UDim2.new(1, -56, 1, 0) or UDim2.fromScale(1, 1),
                BackgroundColor3 = C.row,
                Text = name,
                TextColor3 = C.text,
                Font = Enum.Font.Gotham,
                TextSize = 13,
                Parent = row,
            })
            corner(nameBtn, 5)
            optBtns[name] = nameBtn
            local col = colors[name]
            if col == "rainbow" then
                nameBtn.Text = ""
                local lbl = new("TextLabel", {
                    Size = UDim2.fromScale(1, 1),
                    BackgroundTransparency = 1,
                    Text = name,
                    TextColor3 = Color3.new(1, 1, 1),
                    Font = Enum.Font.Gotham,
                    TextSize = 13,
                    Parent = nameBtn,
                })
                new("UIGradient", { Color = C.rainbow, Parent = lbl })
            elseif col then
                nameBtn.TextColor3 = col
            end
            nameBtn.MouseButton1Click:Connect(function()
                if multi then
                    obj.Selected[name] = not obj.Selected[name] or nil
                    refresh()
                    if onChange then
                        task.spawn(onChange, obj.Selected)
                    end
                else
                    obj.SetValue(name)
                    list.Visible = false
                end
            end)

            if actions then
                -- sửa tên
                local edit = new("TextButton", {
                    Size = UDim2.fromOffset(24, 26),
                    Position = UDim2.new(1, -52, 0, 0),
                    BackgroundColor3 = C.sel,
                    Text = "✏️",
                    TextColor3 = C.text,
                    Font = Enum.Font.GothamBold,
                    TextSize = 13,
                    Parent = row,
                })
                corner(edit, 5)
                edit.MouseButton1Click:Connect(function()
                    local tb = new("TextBox", {
                        Size = nameBtn.Size,
                        BackgroundColor3 = C.bg,
                        Text = name,
                        PlaceholderText = "Tên mới",
                        TextColor3 = C.text,
                        ClearTextOnFocus = false,
                        Font = Enum.Font.Gotham,
                        TextSize = 13,
                        ZIndex = 3,
                        Parent = row,
                    })
                    corner(tb, 5)
                    stroke(tb, C.accent, 1, 0.2)
                    tb:CaptureFocus()
                    tb.FocusLost:Connect(function(enter)
                        local text = (tb.Text:gsub("^%s+", ""):gsub("%s+$", ""))
                        tb:Destroy()
                        if enter and text ~= "" and text ~= name then
                            actions.rename(name, text)
                        end
                    end)
                end)

                -- xoá (bấm 2 lần cho chắc)
                local del = new("TextButton", {
                    Size = UDim2.fromOffset(24, 26),
                    Position = UDim2.new(1, -26, 0, 0),
                    BackgroundColor3 = C.sel,
                    Text = "🗑️",
                    TextColor3 = C.text,
                    Font = Enum.Font.GothamBold,
                    TextSize = 13,
                    Parent = row,
                })
                corner(del, 5)
                local armed = false
                del.MouseButton1Click:Connect(function()
                    if armed then
                        actions.delete(name)
                    else
                        armed = true
                        del.BackgroundColor3 = Color3.fromRGB(200, 60, 80)
                        notify("Bấm 🗑️ lần nữa để xoá " .. name)
                        task.delay(3, function()
                            if armed and del.Parent then
                                armed = false
                                del.BackgroundColor3 = C.sel
                            end
                        end)
                    end
                end)
            end
        end
        if obj.Value ~= nil then
            obj.Value = findCI(vals, obj.Value)
        end
        refresh()
    end

    box.MouseButton1Click:Connect(function()
        list.Visible = not list.Visible
    end)
    refresh()
    registerRow(card, title)
    return obj
end

-- ===================== FEATURES =====================
local function getHRP()
    local c = LocalPlayer.Character
    return c and c:FindFirstChild("HumanoidRootPart")
end

-- vòng lặp bật/tắt theo nút
local function makeLooper(interval, fn)
    local on, token = false, 0
    return function(state)
        on = state
        token += 1
        local my = token
        if state then
            task.spawn(function()
                while alive and on and my == token do
                    pcall(fn)
                    task.wait(interval)
                end
            end)
        end
    end
end

-- ---------- Auto join ----------
local Entries, Values = {}, {}
local rebuild, setJoin
do

local function getFolder()
    local nw = workspace:WaitForChild("NewWorlds", 10)
    local lobby = nw and nw:WaitForChild("Lobby", 10)
    return lobby and lobby:WaitForChild("LiftDesign", 10)
end

local function collect(root, depth)
    local level = { root }
    for _ = 1, depth do
        local nxt = {}
        for _, o in ipairs(level) do
            for _, c in ipairs(o:GetChildren()) do
                table.insert(nxt, c)
            end
        end
        level = nxt
    end
    return level
end

local function getCF(inst)
    if inst:IsA("BasePart") then
        return inst.CFrame
    end
    if inst:IsA("Model") then
        return inst:GetPivot()
    end
    local p = inst:FindFirstChildWhichIsA("BasePart", true)
    return p and p.CFrame
end

function rebuild()
    Entries, Values = {}, {}
    local root = getFolder()
    if not root then
        notify("Không tìm thấy workspace.NewWorlds.Lobby.LiftDesign")
        return
    end

    local items = collect(root, DEPTH)
    if #items == 0 and DEPTH > 1 then
        items = collect(root, DEPTH - 1)
    end

    for _, inst in ipairs(items) do
        local key = inst.Name:lower() -- a1 và A1 coi như trùng
        local e = Entries[key]
        if not e then
            e = { Name = inst.Name, Items = {} }
            Entries[key] = e
        elseif inst.Name ~= key and e.Name == key then
            e.Name = inst.Name -- ưu tiên hiện bản viết hoa (A1)
        end
        table.insert(e.Items, inst)
    end

    for _, e in pairs(Entries) do
        table.insert(Values, e.Name)
    end
    table.sort(Values)
end

local function teleportOnce()
    local name = LiftDD and LiftDD.Value
    if not name then return end

    local e = Entries[tostring(name):lower()]
    local hrp = getHRP()
    if not (e and hrp) then return end

    for _, inst in ipairs(e.Items) do
        if inst.Parent then
            local cf = getCF(inst)
            if cf then
                hrp.CFrame = cf + Vector3.new(0, 3, 0)
                return
            end
        end
    end

    -- object cũ đã biến mất -> quét lại
    rebuild()
    LiftDD.SetValues(Values)
    task.wait(1)
end

setJoin = makeLooper(0.1, teleportOnce)
end

-- ---------- Auto skip / Auto replay ----------
local function fireData(args)
    game:GetService("ReplicatedStorage")
        :WaitForChild("NetworkingContainer", 5)
        :WaitForChild("DataRemote", 5)
        :FireServer(table.unpack(args))
end

local setSkip, setReplay, setNightmare
do
local skipArgs = {
    [1] = {
        [1] = {
            [1] = "\226\129\130l"
        }
    }
}

local replayArgs = {
    [1] = {
        [1] = {
            [1] = "\226\129\130}"
        }
    }
}

-- ở place 13775256536 thì Auto skip và Auto replay không hoạt động
setSkip = makeLooper(0.5, function()
    if game.PlaceId == 13775256536 then return end
    fireData(skipArgs)
end)
setReplay = makeLooper(2, function()
    if game.PlaceId == 13775256536 then return end
    fireData(replayArgs)
end)

-- ---------- Auto nightmare (bắn mỗi 0.5s) ----------
local nightmareArgs = {
    [1] = {
        [1] = {
            [1] = "\226\129\130~",
            [2] = "Nightmare"
        }
    }
}

setNightmare = makeLooper(0.5, function() fireData(nightmareArgs) end)
end

-- ---------- Nút Upgrade trong UnitManager ----------
-- PlayerGui.UnitManager.UnitManager.List.<tên troop>.Card.UpgradeButton
local clickUnitUpgrade
do
    -- nhấn nút: gọi thẳng hàm nối vào nút, không có thì click chuột ảo ở giữa nút
    local function pressButton(btn)
        for _, name in ipairs({ "Activated", "MouseButton1Click" }) do
            local ok, conns = pcall(getconnections, btn[name])
            if ok and type(conns) == "table" and #conns > 0 then
                for _, c in ipairs(conns) do
                    pcall(function() c:Fire() end)
                end
                return true
            end
        end
        return pcall(function()
            local vim = game:GetService("VirtualInputManager")
            local gui = btn:FindFirstAncestorOfClass("ScreenGui")
            local inset = (gui and not gui.IgnoreGuiInset) and game:GetService("GuiService"):GetGuiInset() or Vector2.zero
            local c = btn.AbsolutePosition + btn.AbsoluteSize / 2 + inset
            vim:SendMouseButtonEvent(c.X, c.Y, 0, true, game, 0)
            task.wait(0.05)
            vim:SendMouseButtonEvent(c.X, c.Y, 0, false, game, 0)
        end)
    end

    -- names: { [tên troop] = true }; firstOnly: chỉ nhấn hàng đầu tiên của mỗi tên
    -- trả về số nút đã nhấn
    function clickUnitUpgrade(names, firstOnly)
        local node = LocalPlayer:FindFirstChild("PlayerGui")
        for _, n in ipairs({ "UnitManager", "UnitManager", "List" }) do
            node = node and node:FindFirstChild(n)
        end
        if not node then return 0 end
        local done, count = {}, 0
        for _, row in ipairs(node:GetChildren()) do
            if names[row.Name] and not (firstOnly and done[row.Name]) then
                local card = row:FindFirstChild("Card")
                local btn = card and card:FindFirstChild("UpgradeButton")
                if btn then
                    done[row.Name] = true
                    if pressButton(btn) then
                        count += 1
                    end
                    task.wait(0.05)
                end
            end
        end
        return count
    end
end

-- ---------- Auto Upgrade: nhấn ngay nút Upgrade của mọi troop đang có trong workspace.Troops ----------
local UPGRADE_COOLDOWN = 12 -- giây giữa 2 lần upgrade (Auto Upgrade v4)

local function autoUpgradeNow()
    local troops = workspace:FindFirstChild("Troops")
    local names = {}
    if troops then
        for _, t in ipairs(troops:GetChildren()) do
            names[t.Name] = true
        end
    end
    if next(names) == nil then
        notify("Auto Upgrade: chưa có troop nào")
        return
    end
    local n = clickUnitUpgrade(names, false)
    notify(n > 0 and ("Auto Upgrade: đã nhấn " .. n .. " nút Upgrade") or "Auto Upgrade: không thấy nút Upgrade")
end

-- ---------- Học code upgrade từ remote bạn tự upgrade (dùng cho Auto Upgrade v4) ----------
local learnOn = false -- hook đang lấy code upgrade (khi v4 bật)
local macroFinished = false -- macro đã chạy xong (Loop tắt)
local LearnPending
local TroopDD, troopNames
local setUpgradeV4
do
local v4On = false
local v4Token = 0
local LearnedCode

local function showCode(c)
    return (c:gsub("[^%w]", function(ch) return "\\" .. ch:byte() end))
end

local function learnTick()
    local p = LearnPending
    if not p then return end
    LearnPending = nil
    local troops = workspace:FindFirstChild("Troops")
    if troops and p.inst:IsDescendantOf(troops) and p.code ~= LearnedCode then
        LearnedCode = p.code
        notify("Đã lấy code upgrade: " .. showCode(p.code))
    end
end

-- ---------- Auto Upgrade v4: chọn troop để upgrade ----------
-- troop đang có trong workspace.Troops hiện trong dropdown, troop nào được chọn thì upgrade
-- (code lấy từ remote bạn tự upgrade, giống v2)
function troopNames()
    local seen, list = {}, {}
    local troops = workspace:FindFirstChild("Troops")
    if troops then
        for _, t in ipairs(troops:GetChildren()) do
            if not seen[t.Name] then
                seen[t.Name] = true
                table.insert(list, t.Name)
            end
        end
    end
    table.sort(list)
    return list
end

local function upgradeChosen(code)
    local troops = workspace:FindFirstChild("Troops")
    if not (troops and TroopDD) then return end
    for _, t in ipairs(troops:GetChildren()) do
        if TroopDD.IsSelected(t.Name) then
            fireData({ { { code, t } } })
            task.wait(0.05)
        end
    end
end

function setUpgradeV4(on)
    v4On = on
    learnOn = on
    v4Token += 1
    local my = v4Token
    if on then
        if LearnedCode then
            notify("Auto Upgrade v4: dùng code đã lấy " .. showCode(LearnedCode))
        else
            notify("Auto Upgrade v4: hãy tự upgrade 1 troop để lấy code")
        end
        task.spawn(function()
            local nextFire = 0
            while alive and v4On and my == v4Token do
                pcall(learnTick)
                if LearnedCode and os.clock() >= nextFire then
                    nextFire = os.clock() + UPGRADE_COOLDOWN
                    pcall(upgradeChosen, LearnedCode)
                end
                task.wait(0.2)
            end
        end)
    end
end

end

-- ---------- Anti AFK ----------
local function setAntiAfk(on)
    if on then
        if not afkConn then
            afkConn = LocalPlayer.Idled:Connect(function()
                VirtualUser:CaptureController()
                VirtualUser:ClickButton2(Vector2.new())
            end)
        end
    elseif afkConn then
        afkConn:Disconnect()
        afkConn = nil
    end
end

-- ---------- Macro ----------
local Store = { macros = {} } -- { macros = { { name, moves, remotes, duration } } }
do
    local data = readJson(MACRO_FILE)
    if data then
        if type(data.macros) == "table" then
            Store = data
        elseif data.moves then -- file cũ chỉ có 1 macro
            data.name = "Macro 1"
            Store = { macros = { data } }
        end
    end
end

local function r4(x)
    return math.floor(x * 10000 + 0.5) / 10000
end

local function hex(s)
    return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

local function unhex(h)
    return (h:gsub("%x%x", function(x) return string.char(tonumber(x, 16)) end))
end

local function pathOf(inst)
    local p, o = {}, inst
    while o and o ~= game do
        table.insert(p, 1, o.Name)
        o = o.Parent
    end
    return o == game and p or nil
end

local function resolve(p)
    local o = game
    for _, n in ipairs(p) do
        o = o and o:FindFirstChild(n)
    end
    return o
end

-- mã hoá arg của remote thành dạng lưu được vào JSON
local function enc(v)
    local t = typeof(v)
    if t == "string" then
        if utf8.len(v) then return v end
        return { __t = "hex", v = hex(v) }
    elseif t == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            return { __t = "num", v = tostring(v) }
        end
        return v
    elseif t == "boolean" then
        return v
    elseif t == "Vector3" then
        return { __t = "v3", v = { v.X, v.Y, v.Z } }
    elseif t == "Vector2" then
        return { __t = "v2", v = { v.X, v.Y } }
    elseif t == "CFrame" then
        return { __t = "cf", v = { v:GetComponents() } }
    elseif t == "Color3" then
        return { __t = "c3", v = { v.R, v.G, v.B } }
    elseif t == "EnumItem" then
        return { __t = "enum", e = tostring(v.EnumType), v = v.Name }
    elseif t == "Instance" then
        local p = pathOf(v)
        return p and { __t = "inst", v = p } or nil
    elseif t == "buffer" then
        return { __t = "buf", v = hex(buffer.tostring(v)) }
    elseif t == "table" then
        local out = {}
        for k, x in pairs(v) do
            local ek, ev = enc(k), enc(x)
            if ek ~= nil and ev ~= nil then
                table.insert(out, { ek, ev })
            end
        end
        return { __t = "tbl", v = out }
    end
    return nil
end

local function dec(x)
    if type(x) ~= "table" then return x end
    local t, v = x.__t, x.v
    if t == "hex" then
        return unhex(v)
    elseif t == "num" then
        return v == "inf" and math.huge or v == "-inf" and -math.huge or 0 / 0
    elseif t == "v3" then
        return Vector3.new(v[1], v[2], v[3])
    elseif t == "v2" then
        return Vector2.new(v[1], v[2])
    elseif t == "cf" then
        return CFrame.new(table.unpack(v))
    elseif t == "c3" then
        return Color3.new(v[1], v[2], v[3])
    elseif t == "enum" then
        return Enum[x.e][v]
    elseif t == "inst" then
        return resolve(v)
    elseif t == "buf" then
        return buffer.fromstring(unhex(v))
    elseif t == "tbl" then
        local out = {}
        for _, kv in ipairs(v) do
            local k = dec(kv[1])
            if k ~= nil then out[k] = dec(kv[2]) end
        end
        return out
    end
end

local function saveMacro()
    local ok, err = writeJson(MACRO_FILE, Store)
    if not ok then
        notify("Không lưu được file macro: " .. tostring(err))
    end
end

local function macroNames()
    local n = {}
    for _, m in ipairs(Store.macros) do
        table.insert(n, m.name)
    end
    return n
end

local function findMacro(name)
    for _, m in ipairs(Store.macros) do
        if m.name == name then return m end
    end
end

-- hook bắt mọi FireServer của RemoteEvent khi đang rec
local hooked = pcall(function()
    local old
    old = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
        if recording or learnOn then
            local m = getnamecallmethod()
            if m == "FireServer" and not checkcaller() and typeof(self) == "Instance" then
                local cn = self.ClassName
                if cn == "RemoteEvent" or cn == "UnreliableRemoteEvent" then
                    if recording then
                        table.insert(RawRemotes, {
                            t = os.clock() - t0,
                            remote = self,
                            args = table.pack(...),
                        })
                    end
                    -- Auto Upgrade v2: lấy code từ remote do chính bạn kích hoạt
                    if learnOn and self.Name == "DataRemote" then
                        local a = ...
                        local inner = type(a) == "table" and a[1]
                        if type(inner) == "table" and type(inner[1]) == "string"
                            and typeof(inner[2]) == "Instance" then
                            LearnPending = { code = inner[1], inst = inner[2] }
                        end
                    end
                end
            end
        end
        return old(self, ...)
    end))
end)

local function stopAll()
    recording, playing = false, false
    macroFinished = false
    macroToken += 1
end

local function startRec()
    if recording then
        notify("Đang rec rồi")
        return
    end
    -- đang play thì tắt Play trước
    if PlayT and PlayT.Get() then
        PlayT.Set(false)
    end
    stopAll()
    if not getHRP() then
        notify("Chưa có nhân vật")
        return
    end
    recording = true
    Moves, RawRemotes = {}, {}
    t0 = os.clock()
    local my = macroToken
    notify("Đang rec...")
    task.spawn(function()
        while alive and recording and my == macroToken do
            local h = getHRP()
            if h then
                table.insert(Moves, { t = os.clock() - t0, c = { h.CFrame:GetComponents() } })
            end
            task.wait(0.1)
        end
    end)
end

local function finishRec()
    recording = false
    macroToken += 1
    local dur = os.clock() - t0

    local moves = {}
    for _, m in ipairs(Moves) do
        local c = {}
        for i, v in ipairs(m.c) do c[i] = r4(v) end
        table.insert(moves, { t = r4(m.t), c = c })
    end

    local remotes = {}
    for _, e in ipairs(RawRemotes) do
        local p = pathOf(e.remote)
        if p then
            table.insert(remotes, { t = r4(e.t), path = p, args = enc(e.args) })
        end
    end

    if #moves == 0 and #remotes == 0 then
        notify("Macro rỗng, không lưu")
        return
    end

    local n = #Store.macros + 1
    while findMacro("Macro " .. n) do n += 1 end
    local name = "Macro " .. n

    table.insert(Store.macros, { name = name, moves = moves, remotes = remotes, duration = dur })
    saveMacro()

    MacroDD.SetValues(macroNames())
    MacroDD.SetValue(name)
    notify(("Đã lưu %s: %d move, %d remote"):format(name, #moves, #remotes))
end

local playingName
local startPlay
local upgradeMacroNow
do
local MIN_MONEY = 200 -- macro chỉ chạy khi có đủ Money trên bảng xếp hạng

local function getMoney()
    local ls = LocalPlayer:FindFirstChild("leaderstats")
    local m = ls and (ls:FindFirstChild("Money") or ls:FindFirstChild("money"))
    if not m then return nil end
    local ok, v = pcall(function() return m.Value end)
    if not ok then return nil end
    if type(v) == "string" then
        v = tonumber((v:gsub("[,%s]", "")))
    end
    return v
end

local function hasMoney()
    local v = getMoney()
    return v ~= nil and v >= MIN_MONEY
end

-- Đặt troop (code 130e): bắn xong mà troop chưa xuất hiện trong workspace.Troops thì bắn lại chỗ đó,
-- thấy troop rồi mới đi tiếp (macro tạm dừng trong lúc chờ)
local PLACE_CODE = "\226\129\130e"
local PLACE_RETRY = 1.5 -- giây chờ trước khi bắn lại

-- macro chỉ bắn 130e (đặt troop); 130y của unit trong MACRO_BUTTON_UNITS thì nhấn nút Upgrade thay vì bắn remote;
-- mọi remote khác đã rec đều không kích hoạt
local UPGRADE_CODE = "\226\129\130y" -- 130y
local MACRO_BUTTON_UNITS = { TitanCrocodileSpeakerman = true }

-- lấy (code, tên troop) từ args đã lưu của 1 remote dạng { { code, troop } }
local function peekAction(encArgs)
    local function field(tbl, key)
        if type(tbl) ~= "table" or tbl.__t ~= "tbl" then return nil end
        for _, kv in ipairs(tbl.v) do
            if kv[1] == key then return kv[2] end
        end
    end
    local inner = field(field(encArgs, 1), 1)
    local code = field(inner, 1)
    local target = field(inner, 2)
    if type(code) == "table" and code.__t == "hex" then
        code = unhex(code.v)
    end
    local name
    if type(target) == "table" and target.__t == "inst" then
        name = target.v[#target.v]
    elseif type(target) == "string" then
        name = target
    end
    return code, name
end

-- Upgrade Macro: nhấn ngay nút Upgrade của các troop mà macro đang chọn dùng (đặt 130e hoặc upgrade 130y)
function upgradeMacroNow()
    local m = MacroDD and MacroDD.Value and findMacro(MacroDD.Value)
    if not m then
        notify("Chọn macro trong dropdown trước")
        return
    end
    local names = {}
    for _, e in ipairs(m.remotes) do
        local code, tname = peekAction(e.args)
        if tname and (code == PLACE_CODE or code == UPGRADE_CODE) then
            names[tname] = true
        end
    end
    if next(names) == nil then
        notify("Macro này không có troop nào")
        return
    end
    local n = clickUnitUpgrade(names, false)
    notify(n > 0 and ("Upgrade Macro: đã nhấn " .. n .. " nút Upgrade") or "Upgrade Macro: không thấy nút Upgrade")
end

local function countTroop(name)
    local troops = workspace:FindFirstChild("Troops")
    if not troops then return 0 end
    local n = 0
    for _, t in ipairs(troops:GetChildren()) do
        if t.Name == name then n += 1 end
    end
    return n
end

local function ensurePlaced(name, before, refire, my)
    local waited, warned = 0, false
    while alive and playing and my == macroToken do
        if countTroop(name) > before then return true end
        task.wait(0.25)
        waited += 0.25
        if waited >= PLACE_RETRY then
            waited = 0
            if not warned then
                warned = true
                notify("Chờ " .. name .. " xuất hiện, đang bắn lại...")
            end
            pcall(refire)
        end
    end
    return false
end

-- trả về true nếu bắt đầu play được
function startPlay(name)
    if recording then
        notify("Đang rec, bấm Stop trước")
        return false
    end
    local m = name and findMacro(name)
    if not m then
        notify("Chọn macro trong dropdown trước")
        return false
    end

    stopAll()
    playing = true
    local my = macroToken
    local moves, remotes, dur = m.moves, m.remotes, m.duration or 0
    playingName = m.name

    local cfs = {}
    for i, mv in ipairs(moves) do
        cfs[i] = CFrame.new(table.unpack(mv.c))
    end

    notify("Đang play " .. m.name)
    task.spawn(function()
        while alive and playing and my == macroToken do
            -- chưa đủ Money thì chờ, đủ rồi mới chạy
            local warned = false
            while alive and playing and my == macroToken and not hasMoney() do
                if not warned then
                    warned = true
                    notify("Chờ đủ " .. MIN_MONEY .. " Money mới chạy macro")
                end
                task.wait(0.5)
            end
            if not (alive and playing and my == macroToken) then break end

            macroFinished = false
            local start = os.clock()
            local mi, ri = 1, 1

            while alive and playing and my == macroToken do
                local el = os.clock() - start

                while remotes[ri] and remotes[ri].t <= el do
                    local e = remotes[ri]
                    ri += 1
                    pcall(function()
                        local code, tname = peekAction(e.args)
                        -- 130y của unit trong MACRO_BUTTON_UNITS: nhấn nút Upgrade thay vì bắn remote
                        if code == UPGRADE_CODE then
                            if tname and MACRO_BUTTON_UNITS[tname] then
                                clickUnitUpgrade({ [tname] = true }, true)
                            end
                            return
                        end
                        -- ngoài 130e không kích hoạt gì khác
                        if code ~= PLACE_CODE then return end

                        local r = resolve(e.path)
                        local args = dec(e.args)
                        if not r then return end
                        local n = args.n or #args
                        -- remote đặt troop (130e): nhớ số troop cùng tên trước khi bắn
                        local a = args[1]
                        local inner = type(a) == "table" and a[1]
                        local place = type(inner) == "table" and inner[1] == PLACE_CODE and type(inner[2]) == "string"
                        local before = place and countTroop(inner[2]) or 0
                        r:FireServer(table.unpack(args, 1, n))
                        if place then
                            local tb = os.clock()
                            ensurePlaced(inner[2], before, function()
                                r:FireServer(table.unpack(args, 1, n))
                            end, my)
                            start = start + (os.clock() - tb) -- macro tạm dừng trong lúc chờ
                        end
                    end)
                    el = os.clock() - start
                end

                local hrp = getHRP()
                if hrp and cfs[1] then
                    while moves[mi + 1] and moves[mi + 1].t <= el do
                        mi += 1
                    end
                    local a, b = moves[mi], moves[mi + 1]
                    if b then
                        local alpha = (el - a.t) / math.max(b.t - a.t, 0.001)
                        hrp.CFrame = cfs[mi]:Lerp(cfs[mi + 1], alpha)
                    else
                        hrp.CFrame = cfs[mi]
                    end
                end

                if el >= dur then break end
                RunService.Heartbeat:Wait()
            end

            -- xong 1 vòng: Loop bật thì nghỉ chút rồi lặp lại;
            -- Loop tắt thì Play vẫn bật nhưng đứng yên, chỉ chạy lại khi bật Loop
            if alive and playing and my == macroToken then
                if LoopT and LoopT.Get() then
                    task.wait(0.5)
                else
                    macroFinished = true
                    notify("Play xong, bật Loop để chạy lại")
                    while alive and playing and my == macroToken and not (LoopT and LoopT.Get()) do
                        task.wait(0.2)
                    end
                    macroFinished = false
                end
            end
        end
    end)
    return true
end
end

local function onPlay(on)
    if on then
        if not startPlay(MacroDD.Value) then
            PlayT.Set(false, true)
        end
    elseif playing then
        stopAll()
    end
end

-- ---------- Đổi tên / xoá macro ----------
local function renameMacro(old, newName)
    local m = findMacro(old)
    if not m then return end
    for _, o in ipairs(Store.macros) do
        if o ~= m and o.name:lower() == newName:lower() then
            notify("Tên đã tồn tại")
            return
        end
    end
    local wasSelected = (MacroDD.Value == old)
    m.name = newName
    if playingName == old then playingName = newName end
    saveMacro()
    MacroDD.SetValues(macroNames())
    if wasSelected then
        MacroDD.SetValue(newName) -- cũng lưu lại mục đang chọn
    end
    notify("Đã đổi tên thành " .. newName)
end

local function deleteMacro(name)
    if playing and playingName == name then
        PlayT.Set(false) -- tắt Play trước khi xoá
    end
    for i, m in ipairs(Store.macros) do
        if m.name == name then
            table.remove(Store.macros, i)
            break
        end
    end
    saveMacro()
    local wasSelected = (MacroDD.Value == name)
    MacroDD.SetValues(macroNames())
    if wasSelected then
        local first = Store.macros[1]
        if first then
            MacroDD.SetValue(first.name)
        else
            Settings.macro = nil
            saveSettings()
        end
    end
    notify("Đã xoá " .. name)
end

-- ---------- Copy macro (remote + thời điểm kích hoạt) ----------
local copyMacro
do
local function luaStr(s)
    return '"' .. s:gsub('[%c"\\\128-\255]', function(c)
        return string.format("\\%03d", c:byte())
    end) .. '"'
end

local function pathExpr(p)
    local s = "game"
    for _, n in ipairs(p) do
        if n:match("^[%a_][%w_]*$") then
            s = s .. "." .. n
        else
            s = s .. "[" .. luaStr(n) .. "]"
        end
    end
    return s
end

local function sortEntries(list)
    local entries = table.move(list, 1, #list, 1, {})
    table.sort(entries, function(a, b)
        local ka, kb = a[1], b[1]
        if type(ka) == "number" and type(kb) == "number" then return ka < kb end
        if type(ka) == "number" then return true end
        if type(kb) == "number" then return false end
        return tostring(ka) < tostring(kb)
    end)
    return entries
end

-- biến dạng đã lưu (JSON) thành chữ Lua giống SimpleSpy
local function toLua(x, ind)
    ind = ind or ""
    local t = type(x)
    if t == "string" then
        return luaStr(x)
    elseif t == "number" or t == "boolean" then
        return tostring(x)
    elseif t == "table" then
        local k, v = x.__t, x.v
        if k == "hex" then
            return luaStr(unhex(v))
        elseif k == "num" then
            return v == "inf" and "math.huge" or v == "-inf" and "-math.huge" or "0/0"
        elseif k == "v3" then
            return ("Vector3.new(%s, %s, %s)"):format(v[1], v[2], v[3])
        elseif k == "v2" then
            return ("Vector2.new(%s, %s)"):format(v[1], v[2])
        elseif k == "cf" then
            return "CFrame.new(" .. table.concat(v, ", ") .. ")"
        elseif k == "c3" then
            return ("Color3.new(%s, %s, %s)"):format(v[1], v[2], v[3])
        elseif k == "enum" then
            return "Enum." .. x.e .. "." .. v
        elseif k == "inst" then
            return pathExpr(v)
        elseif k == "buf" then
            return "buffer.fromstring(" .. luaStr(unhex(v)) .. ")"
        elseif k == "tbl" then
            if #v == 0 then return "{}" end
            local inner = ind .. "    "
            local parts = {}
            for _, kv in ipairs(sortEntries(v)) do
                table.insert(parts, inner .. "[" .. toLua(kv[1], inner) .. "] = " .. toLua(kv[2], inner))
            end
            return "{\n" .. table.concat(parts, ",\n") .. "\n" .. ind .. "}"
        end
    end
    return "nil"
end

-- args của 1 remote: "local args = { ... }" (bỏ trường n của table.pack)
local function argsLua(encArgs)
    local parts = {}
    for _, kv in ipairs(sortEntries(encArgs.v or {})) do
        if kv[1] ~= "n" then
            table.insert(parts, "    [" .. toLua(kv[1], "    ") .. "] = " .. toLua(kv[2], "    "))
        end
    end
    return "local args = {\n" .. table.concat(parts, ",\n") .. "\n}"
end

function copyMacro()
    local name = MacroDD and MacroDD.Value
    local m = name and findMacro(name)
    if not m then
        notify("Chọn macro trong dropdown trước")
        return
    end
    if #m.remotes == 0 then
        notify("Macro này không có remote nào")
        return
    end

    local out = { ("-- %s | %d remote | %.2fs"):format(m.name, #m.remotes, m.duration or 0) }
    for i, e in ipairs(m.remotes) do
        table.insert(out, "")
        table.insert(out, ("-- [%d] t = %.2fs"):format(i, e.t))
        table.insert(out, argsLua(e.args))
        table.insert(out, pathExpr(e.path) .. ":FireServer(unpack(args))")
    end

    local clip = setclipboard or toclipboard or (syn and syn.write_clipboard)
    if not clip then
        notify("Executor không hỗ trợ copy")
        return
    end
    local ok = pcall(clip, table.concat(out, "\n"))
    notify(ok and ("Đã copy " .. #m.remotes .. " remote của " .. m.name) or "Copy không được")
end
end

-- ---------- Summon (mỗi 1.2s) ----------
local RARITIES = { "Basic", "Uncommon", "Rare", "Epic", "Legendary", "Mythic", "Godly", "Ultimate", "Celestial" }
local RARITY_COLORS = {
    Basic = Color3.fromRGB(170, 170, 178),    -- xám
    Uncommon = Color3.fromRGB(90, 205, 95),   -- xanh lá
    Rare = Color3.fromRGB(80, 175, 255),      -- xanh nước
    Epic = Color3.fromRGB(175, 95, 245),      -- tím
    Legendary = Color3.fromRGB(250, 210, 55), -- vàng
    Mythic = Color3.fromRGB(240, 70, 70),     -- đỏ
    Godly = Color3.fromRGB(35, 105, 225),     -- xanh nước đậm
    Ultimate = "rainbow",                     -- bảy màu
    Celestial = Color3.fromRGB(255, 105, 45), -- cam đỏ
}
local SellDD

-- Auto sell chỉ để trưng: code luôn bắn đúng như code gốc (tất cả false)
local function sellFlags()
    return {
        Legendary = false,
        Godly = false,
        Basic = false,
        Epic = false,
        Mythic = false,
        Uncommon = false,
        Rare = false,
    }
end

local function summon(crate)
    fireData({ { { "\226\129\130}", crate, sellFlags() } } })
end

local setSummonBasic = makeLooper(1.2, function() summon("BasicCrate") end)
local setSummonMythic = makeLooper(1.2, function() summon("MythicCrate") end)
local setSummonGodly = makeLooper(1.2, function() summon("GodlyCrate") end)

-- ---------- Auto walk: macro chạy xong thì mỗi 2s đi lại ngẫu nhiên ----------
local function walkOnce()
    if not macroFinished then return end
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local hrp = getHRP()
    if not (hum and hrp) then return end
    local a = math.random() * math.pi * 2
    local r = math.random(8, 20)
    hum:MoveTo(hrp.Position + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r))
end

local setWalk = makeLooper(2, walkOnce)

-- ---------- Auto tới hàng / Auto bid tele (chỉ chạy ở place 14682939953) ----------
local TeleShopT, TeleBidT
local teleShop, teleBid
do
    local TELE_PLACE = 14682939953
    local SHOP_CF = CFrame.new(2132.18042, 6.94955158, 2136.20654, 1, 0, 0, 0, 1, 0, 0, 0, 1)
    local BID_CF = CFrame.new(1956.38477, 18.8396912, 2040.87927, 1, 0, 0, 0, 1, 0, 0, 0, 1)
    local warned = false

    local function inPlace()
        if game.PlaceId == TELE_PLACE then return true end
        if not warned then
            warned = true
            notify("Chỉ hoạt động ở place " .. TELE_PLACE)
        end
        return false
    end

    local function teleportTo(cf)
        local char = LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
        local hrp = char:WaitForChild("HumanoidRootPart", 10)
        if hrp then
            hrp.CFrame = cf
        end
    end

    -- bật cái này thì cái kia tự tắt; chỉ teleport 1 lần khi bật
    function teleShop(on)
        if not on then return end
        if TeleBidT and TeleBidT.Get() then TeleBidT.Set(false, true) end
        if inPlace() then teleportTo(SHOP_CF) end
    end

    function teleBid(on)
        if not on then return end
        if TeleShopT and TeleShopT.Get() then TeleShopT.Set(false, true) end
        if inPlace() then teleportTo(BID_CF) end
    end
end

-- ---------- Skill: time stop (nhập số giây rồi bật, chờ đủ giây thì bắn 1 lần) ----------
local InfT, ChillT
local setInfTS, setChillTS
do
    local TS_CODE = "\226\129\130t"
    local NAME_INF = "InfectedFutureClockman_TimeStop"
    local NAME_CHILL = "ChillGuy_TimeStop" -- chưa có capture, tên đoán theo kiểu <Troop>_TimeStop: sửa nếu khác
    local CHILL_DELAY = 30 -- 2 ô nhập giống nhau thì Chill bắn sau Infected 30s

    local token = { inf = 0, chill = 0 }
    local infPending, infFiredAt = false, nil

    local function fireTimeStop(name)
        fireData({ { { TS_CODE, name } } })
    end

    -- đọc số giây trong ô nhập ("60" hoặc "60s")
    local function parseSeconds(obj)
        local txt = (obj.GetText():gsub("%s+", ""):gsub("[sS]$", ""))
        local n = tonumber(txt)
        if n and n >= 0 then return n end
    end

    local function waitFor(secs, tk, id)
        local t0 = os.clock()
        while alive and token[tk] == id and os.clock() - t0 < secs do
            task.wait(0.1)
        end
        return alive and token[tk] == id
    end

    function setInfTS(on)
        token.inf += 1
        local my = token.inf
        infPending, infFiredAt = false, nil
        if not on then return end
        local secs = parseSeconds(InfT)
        if not secs then
            notify("Nhập số giây cho Infected future time stop")
            InfT.Set(false, true)
            return
        end
        infPending = true
        task.spawn(function()
            if not waitFor(secs, "inf", my) then return end
            pcall(fireTimeStop, NAME_INF)
            infFiredAt = os.clock()
            infPending = false
            notify("Đã kích hoạt Infected future time stop")
        end)
    end

    function setChillTS(on)
        token.chill += 1
        local my = token.chill
        if not on then return end
        local secs = parseSeconds(ChillT)
        if not secs then
            notify("Nhập số giây cho Chill guy time stop")
            ChillT.Set(false, true)
            return
        end
        task.spawn(function()
            if not waitFor(secs, "chill", my) then return end
            -- 2 ô nhập giống nhau và Infected đang bật: đợi Infected bắn xong rồi 30s sau mới tới Chill
            local infSecs = InfT and InfT.Get() and parseSeconds(InfT)
            if infSecs and infSecs == secs then
                while alive and token.chill == my and infPending do
                    task.wait(0.1)
                end
                if infFiredAt then
                    local remain = infFiredAt + CHILL_DELAY - os.clock()
                    if remain > 0 and not waitFor(remain, "chill", my) then return end
                end
            end
            if not (alive and token.chill == my) then return end
            pcall(fireTimeStop, NAME_CHILL)
            notify("Đã kích hoạt Chill guy time stop")
        end)
    end
end

-- ---------- Auto U: nhấn U, đợi 1s, nhấn nút Upgrade xanh lá (1 lần, chỉ khi macro đang play) ----------
local setAutoU
do
    local token = 0

    -- PlayerGui.UnitManager.UnitManager.List.TitanCrocodileSpeakerman.Card.UpgradeButton
    local function getUpgradeButton()
        local node = LocalPlayer:FindFirstChild("PlayerGui")
        for _, name in ipairs({ "UnitManager", "UnitManager", "List", "TitanCrocodileSpeakerman", "Card", "UpgradeButton" }) do
            node = node and node:FindFirstChild(name)
        end
        return node
    end

    -- nhấn phím bằng input ảo (dự phòng: keypress của executor)
    local function pressKey(key, vk)
        local ok = pcall(function()
            local vim = game:GetService("VirtualInputManager")
            vim:SendKeyEvent(true, key, false, game)
            task.wait(0.05)
            vim:SendKeyEvent(false, key, false, game)
        end)
        if not ok and keypress and keyrelease then
            pcall(keypress, vk)
            task.wait(0.05)
            pcall(keyrelease, vk)
        end
    end

    -- nhấn nút: gọi thẳng hàm nối vào nút, không có thì click chuột ảo ở giữa nút
    local function pressButton(btn)
        for _, name in ipairs({ "Activated", "MouseButton1Click" }) do
            local ok, conns = pcall(getconnections, btn[name])
            if ok and type(conns) == "table" and #conns > 0 then
                for _, c in ipairs(conns) do
                    pcall(function() c:Fire() end)
                end
                return true
            end
        end
        local ok = pcall(function()
            local vim = game:GetService("VirtualInputManager")
            local gui = btn:FindFirstAncestorOfClass("ScreenGui")
            local inset = (gui and not gui.IgnoreGuiInset) and game:GetService("GuiService"):GetGuiInset() or Vector2.zero
            local c = btn.AbsolutePosition + btn.AbsoluteSize / 2 + inset
            vim:SendMouseButtonEvent(c.X, c.Y, 0, true, game, 0)
            task.wait(0.05)
            vim:SendMouseButtonEvent(c.X, c.Y, 0, false, game, 0)
        end)
        return ok
    end

    function setAutoU(on)
        token += 1
        local my = token
        if not on then return end
        task.spawn(function()
            -- chỉ chạy khi macro đang play
            while alive and my == token and not playing do
                task.wait(0.2)
            end
            if not (alive and my == token) then return end

            pressKey(Enum.KeyCode.U, 0x55)
            local t0 = os.clock()
            while alive and my == token and os.clock() - t0 < 1 do
                task.wait(0.1)
            end
            if not (alive and my == token) then return end

            -- bảng vừa mở, nút chưa kịp hiện thì chờ thêm chút
            local btn = getUpgradeButton()
            for _ = 1, 10 do
                if btn then break end
                task.wait(0.2)
                btn = getUpgradeButton()
            end
            if btn and pressButton(btn) then
                notify("Auto U: đã nhấn Upgrade")
            else
                notify("Auto U: không thấy nút Upgrade")
            end
        end)
    end
end

-- ---------- Speed (bắn 1 lần khi bật) ----------
local Speed15, Speed2

local function fireSpeed(v)
    pcall(function()
        game:GetService("ReplicatedStorage"):WaitForChild("MatchSpeedControl", 5):FireServer("SetSpeed", v)
    end)
end

-- ---------- Trading plaza: tự đổi server ----------
local setHop
do
local TeleportService = game:GetService("TeleportService")
local MIN_PLAYERS = 20  -- dưới số này thì đổi server
local WANT_PLAYERS = 55 -- ưu tiên server hơn số này (tối đa 60)
local hopOn, hopToken = false, 0
local tried = {}

local function httpGet(url)
    local ok, res = pcall(function() return game:HttpGet(url) end)
    if ok and res and res ~= "" then return res end
    local req = (syn and syn.request) or http_request or request
    if req then
        local ok2, r = pcall(function() return req({ Url = url, Method = "GET" }) end)
        if ok2 and r and r.StatusCode == 200 then return r.Body end
    end
end

local function fetchServers()
    local list, cursor = {}, ""
    for _ = 1, 3 do
        local url = "https://games.roblox.com/v1/games/" .. game.PlaceId
            .. "/servers/Public?sortOrder=Desc&excludeFullGames=true&limit=100"
        if cursor ~= "" then url = url .. "&cursor=" .. cursor end
        local body = httpGet(url)
        if not body then break end
        local ok, data = pcall(function() return HttpService:JSONDecode(body) end)
        if not ok or type(data) ~= "table" or type(data.data) ~= "table" then break end
        for _, s in ipairs(data.data) do
            table.insert(list, s)
        end
        if not data.nextPageCursor then break end
        cursor = data.nextPageCursor
        task.wait(0.4)
    end
    return list
end

-- ưu tiên server hơn 55 người (chưa full), không có thì lấy server đông nhất từ 20 người trở lên
local function pickCandidates(servers)
    local pref, rest = {}, {}
    for _, s in ipairs(servers) do
        local n = s.playing
        local cap = s.maxPlayers or 60
        if type(n) == "number" and s.id ~= game.JobId and not tried[s.id] and n < cap then
            if n > WANT_PLAYERS then
                table.insert(pref, s)
            elseif n >= MIN_PLAYERS then
                table.insert(rest, s)
            end
        end
    end
    local function byPlaying(a, b) return a.playing > b.playing end
    table.sort(pref, byPlaying)
    table.sort(rest, byPlaying)
    for _, s in ipairs(rest) do
        table.insert(pref, s)
    end
    return pref
end

-- thử lần lượt từng server; vào không được (full/lỗi) thì qua server tiếp theo
local function hopServer(my)
    local cands = pickCandidates(fetchServers())
    if #cands == 0 then
        notify("Chưa thấy server phù hợp, thử lại...")
        return false
    end
    for _, s in ipairs(cands) do
        if not (alive and hopOn and my == hopToken) then return false end
        tried[s.id] = true
        local failed, started = false, false
        local c1 = TeleportService.TeleportInitFailed:Connect(function(plr)
            if plr == LocalPlayer then failed = true end
        end)
        local c2 = LocalPlayer.OnTeleport:Connect(function(state)
            if state == Enum.TeleportState.Started
                or state == Enum.TeleportState.InProgress
                or state == Enum.TeleportState.WaitingForServer then
                started = true
            end
        end)
        notify("Đang vào server " .. s.playing .. "/" .. (s.maxPlayers or 60))
        local ok = pcall(function()
            TeleportService:TeleportToPlaceInstance(game.PlaceId, s.id, LocalPlayer)
        end)
        local t = os.clock()
        while ok and not failed and not started and os.clock() - t < 6 do
            task.wait(0.2)
        end
        c1:Disconnect()
        c2:Disconnect()
        if started and not failed then
            task.wait(30)
            return true
        end
        task.wait(0.5)
    end
    return false
end

function setHop(on)
    hopOn = on
    hopToken += 1
    local my = hopToken
    if on then
        task.spawn(function()
            while alive and hopOn and my == hopToken do
                if #Players:GetPlayers() < MIN_PLAYERS then
                    notify("Server dưới " .. MIN_PLAYERS .. " người, đang đổi server...")
                    if not hopServer(my) then
                        tried = {}
                        task.wait(5)
                    end
                end
                task.wait(5)
            end
        end)
    end
end
end

-- ---------- Support own: gift owner 100 gems ----------
local giftArgs = {
    [1] = {
        [1] = {
            [1] = "\226\129\130\163",
            [2] = "\233\150n\140\218F\21\134\191\20\180\220\233\168|",
            [3] = 11473158329,
            [4] = "\226\129\130\1",
            [5] = "\226\129\130\1",
            [6] = 100,
            [7] = ""
        }
    }
}

local function giftOwner()
    local ok = pcall(fireData, giftArgs)
    notify(ok and "Đã gửi gift 100 gems cho owner" or "Gửi gift không được, thử lại sau")
end

-- ===================== BUILD PAGES =====================
local PageAuto = makeTab("Auto", 1)
local PageMacro = makeTab("Macro", 2)
local PageSummon = makeTab("Summon", 3)
local PageSkill = makeTab("Skill", 4)
local PageTrade = makeTab("Trading plaza", 5)
local PageSupport = makeTab("Support own", 6)
local PageSetting = makeTab("UI Setting", 99, true, "⚙️")

-- tab Auto
do
    local sec = makeSection(PageAuto, "Lobby")
    LiftDD = makeDropdown(sec, "Chọn chỗ", function(v)
        Settings.lift = v
        saveSettings()
    end)
    makeButton(sec, "Làm mới danh sách", function()
        rebuild()
        LiftDD.SetValues(Values)
    end)
    makeToggle(sec, "Auto join", "AutoJoin", false, setJoin)

    sec = makeSection(PageAuto, "Game")
    makeToggle(sec, "Auto skip", "AutoSkip", false, setSkip)
    makeToggle(sec, "Auto replay", "AutoReplay", false, setReplay)
    makeToggle(sec, "Auto nightmare", "AutoNightmare", false, setNightmare)
    -- 1.5x / X2: bắn 1 lần khi bật, bật cái này thì cái kia tự tắt
    Speed15 = makeToggle(sec, "1.5x speed", "Speed15", false, function(on)
        if on then
            if Speed2 and Speed2.Get() then Speed2.Set(false, true) end
            fireSpeed(1.5)
        end
    end)
    Speed2 = makeToggle(sec, "X2 speed", "Speed2", false, function(on)
        if on then
            if Speed15 and Speed15.Get() then Speed15.Set(false, true) end
            fireSpeed(2)
        end
    end)

    sec = makeSection(PageAuto, "Auto Upgrade")
    makeButton(sec, "Auto Upgrade", autoUpgradeNow)
    makeButton(sec, "Upgrade Macro", upgradeMacroNow)
    TroopDD = makeDropdown(sec, "Choose Upgrade v4", nil, nil, { multi = true })
    TroopDD.SetValues(troopNames())
    makeToggle(sec, "Auto Upgrade v4", "AutoUpgradeV4", false, setUpgradeV4)
    -- troop mới xuất hiện / biến mất thì cập nhật danh sách
    task.spawn(function()
        local last = table.concat(troopNames(), "|")
        while alive do
            task.wait(1)
            local names = troopNames()
            local key = table.concat(names, "|")
            if key ~= last then
                last = key
                TroopDD.SetValues(names)
            end
        end
    end)

    sec = makeSection(PageAuto, "Misc")
    makeToggle(sec, "Anti AFK", "AntiAfk", true, setAntiAfk)

    sec = makeSection(PageAuto, "Teleport")
    TeleShopT = makeToggle(sec, "Auto tới hàng", "TeleShop", false, teleShop)
    TeleBidT = makeToggle(sec, "Auto bid tele", "TeleBid", false, teleBid)
end

-- tab Macro
do
    local sec = makeSection(PageMacro, "Macro")
    MacroDD = makeDropdown(sec, "Macro đã lưu", function(v)
        Settings.macro = v
        saveSettings()
    end, { rename = renameMacro, delete = deleteMacro })
    makeButtons(sec, {
        { "Rec", startRec },
        { "Stop", function()
            if recording then
                finishRec()
            else
                notify("Không đang rec")
            end
        end },
    })
    makeButton(sec, "Copy macro", copyMacro)
    LoopT = makeToggle(sec, "Loop", "MacroLoop", false, nil)
    PlayT = makeToggle(sec, "Play", "MacroPlay", false, onPlay)
    makeToggle(sec, "Auto walk", "AutoWalk", false, setWalk)
    makeToggle(sec, "Auto U", "AutoU", false, setAutoU)
end

-- tab Summon
do
    local sec = makeSection(PageSummon, "Summon")
    makeToggle(sec, "Auto Summon Basic", "SummonBasic", false, setSummonBasic)
    makeToggle(sec, "Auto Summon Mythic Crate", "SummonMythic", false, setSummonMythic)
    makeToggle(sec, "Godly Crate", "SummonGodly", false, setSummonGodly)

    sec = makeSection(PageSummon, "Auto sell")
    SellDD = makeDropdown(sec, "Auto sell", function(sel)
        local list = {}
        for _, n in ipairs(RARITIES) do
            if sel[n] then table.insert(list, n) end
        end
        Settings.sell = list
        saveSettings()
    end, nil, { multi = true, colors = RARITY_COLORS })
    SellDD.SetValues(RARITIES)
    SellDD.SetSelected(type(Settings.sell) == "table" and Settings.sell or {})
end

-- tab Skill
do
    local sec = makeSection(PageSkill, "Time stop")
    InfT = makeToggleBox(sec, "Infected future time stop", "TsInfected", setInfTS, "Nhập số giây rồi bật")
    ChillT = makeToggleBox(sec, "Chill guy time stop", "TsChill", setChillTS, "Nhập số giây rồi bật")
end

-- tab Trading plaza
do
    local sec = makeSection(PageTrade, "Server")
    makeToggle(sec, "Auto đổi server", "AutoHop", false, setHop)
end

-- tab Support own
do
    local sec = makeSection(PageSupport, "Support")
    makeButton(sec, "Gift owner scr 100 gems", giftOwner)
end

-- tab UI Setting: màu UI + độ trong suốt
do
    local PRESETS = {
        Color3.fromRGB(122, 162, 245), -- xanh
        Color3.fromRGB(165, 115, 245), -- tím
        Color3.fromRGB(90, 205, 120),  -- xanh lá
        Color3.fromRGB(240, 90, 100),  -- đỏ
        Color3.fromRGB(250, 160, 70),  -- cam
        Color3.fromRGB(245, 120, 190), -- hồng
    }
    local DEF_ACCENT = Color3.fromRGB(122, 162, 245)
    local DEF_BG = Color3.fromRGB(24, 24, 28)

    local S = {}
    local pending = false

    local function readTheme()
        Theme.accent = Color3.fromRGB(S.ar.Get(), S.ag.Get(), S.ab.Get())
        Theme.bg = Color3.fromRGB(S.br.Get(), S.bgG.Get(), S.bb.Get())
        Theme.trans = S.t.Get()
        applyTheme()
    end
    -- gom các lần kéo liên tục lại, tránh đổi màu quá dày
    local function schedule()
        if pending then return end
        pending = true
        task.delay(0.05, function()
            pending = false
            readTheme()
        end)
    end

    local function setAccentSliders(c)
        local r, g, b = toRGB(c)
        S.ar.Set(r, true)
        S.ag.Set(g, true)
        S.ab.Set(b, true)
    end
    local function setBgSliders(c)
        local r, g, b = toRGB(c)
        S.br.Set(r, true)
        S.bgG.Set(g, true)
        S.bb.Set(b, true)
    end

    local ar, ag, ab = toRGB(Theme.accent)
    local br, bgG, bb = toRGB(Theme.bg)

    local sec = makeSection(PageSetting, "Color")
    makeSwatches(sec, "Accent presets", PRESETS, function(c)
        setAccentSliders(c)
        schedule()
    end)
    S.ar = makeSlider(sec, "Accent R", 0, 255, 1, ar, schedule)
    S.ag = makeSlider(sec, "Accent G", 0, 255, 1, ag, schedule)
    S.ab = makeSlider(sec, "Accent B", 0, 255, 1, ab, schedule)

    sec = makeSection(PageSetting, "Background")
    S.br = makeSlider(sec, "Background R", 0, 140, 1, math.min(br, 140), schedule)
    S.bgG = makeSlider(sec, "Background G", 0, 140, 1, math.min(bgG, 140), schedule)
    S.bb = makeSlider(sec, "Background B", 0, 140, 1, math.min(bb, 140), schedule)

    sec = makeSection(PageSetting, "Transparency")
    S.t = makeSlider(sec, "UI transparency", 0, 0.8, 0.05, Theme.trans, schedule)
    makeButton(sec, "Reset appearance", function()
        setAccentSliders(DEF_ACCENT)
        setBgSliders(DEF_BG)
        S.t.Set(0, true)
        readTheme()
    end)
end

-- tab UI Setting
do
    local sec = makeSection(PageSetting, "Window")
    makeButton(sec, "Reset window", function()
        curSize = Vector2.new(WIN_W, WIN_H)
        Main.Size = UDim2.fromOffset(WIN_W, WIN_H)
        Main.Position = centerPos()
    end)
    makeButton(sec, "Destroy UI", function()
        genv.AutoJoinCosmosStop()
    end)
end

-- khôi phục macro đã lưu + mục đã chọn
do
    local names = macroNames()
    MacroDD.SetValues(names)
    if Settings.macro and table.find(names, Settings.macro) then
        MacroDD.SetValue(Settings.macro, true)
    elseif names[1] then
        MacroDD.SetValue(names[1], true)
    end
end

-- quét danh sách LiftDesign ở nền (không chặn UI)
task.spawn(function()
    rebuild()
    LiftDD.SetValues(Values)
    local saved = Settings.lift and findCI(Values, Settings.lift)
    if saved then
        LiftDD.SetValue(saved, true)
    elseif Values[1] then
        LiftDD.SetValue(Values[1], true)
    end
end)

selectTab("Auto")

-- nút nào đã On lần trước thì tự bật lại
for _, t in pairs(Toggles) do
    if t.Get() and t.cb then
        task.spawn(t.cb, true)
    end
end

if not hooked then
    notify("Executor không hỗ trợ hook remote, macro chỉ copy được move")
elseif #Store.macros > 0 then
    notify("Đã tải " .. #Store.macros .. " macro đã lưu")
end

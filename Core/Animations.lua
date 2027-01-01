-- QFX icon flipbooks, embedded privately. No manager, widgets or shared libraries required.
local addon, PSA = ...
local Animations = {}
PSA.Animations = Animations
local path = "Interface\\AddOns\\" .. addon .. "\\Media\\Animations\\"
local durations = {
    -- The two opposing sparks swap places in half an orbit.
    reload = 1.92 / 2, settings = 2.56, prism = 2.56,
    eclipse = 1.92, amethyst = 3.84, tide = 2.56,
}
local order = { "reload", "settings", "prism", "eclipse", "amethyst", "tide" }

function PSA.GetAlertGlowStyle()
    local db = PSA.InitDB()
    if not durations[db.alertGlowStyle] then db.alertGlowStyle = "reload" end
    return db.alertGlowStyle
end

function PSA.SetAlertGlowStyle(value)
    local db = PSA.InitDB()
    if durations[value] and value ~= db.alertGlowStyle then
        db.alertGlowStyle = value
        PSA.RefreshAlertGlows()
    end
    return PSA.GetAlertGlowStyle()
end

-- Native EditorDropdown and the settings definition consume different item fields.
function PSA.GetAlertGlowStyles()
    local items = {}
    for n, key in ipairs(order) do
        local label = PSA.UI["GLOW_STYLE_" .. key:upper()]
        items[n] = { key = key, label = label, value = key, text = label }
    end
    return items
end

local function Resize(layer, width, height)
    -- Each square cell has a 48px icon window with an 8px transparent margin.
    if width > 0 and height > 0 then layer.texture:SetSize(width * 4 / 3, height * 4 / 3) end
end

local function CreateLayer(owner, offset)
    local layer = CreateFrame("Frame", nil, owner)
    layer:Hide()
    layer:EnableMouse(false)
    layer:SetFrameLevel(owner:GetFrameLevel() + offset)
    layer:SetAllPoints(owner)
    local tex = layer:CreateTexture(nil, "OVERLAY")
    tex:SetBlendMode("ADD")
    tex:SetPoint("CENTER", layer, "CENTER")
    if tex.SetSnapToPixelGrid then tex:SetSnapToPixelGrid(false) end
    if tex.SetTexelSnappingBias then tex:SetTexelSnappingBias(0) end
    layer.texture = tex
    Resize(layer, owner:GetWidth(), owner:GetHeight())
    layer:SetScript("OnSizeChanged", Resize)

    local group = tex:CreateAnimationGroup()
    group:SetLooping("REPEAT")
    local flip = group:CreateAnimation("FlipBook")
    flip:SetOrder(1)
    flip:SetFlipBookRows(8)
    flip:SetFlipBookColumns(8)
    flip:SetFlipBookFrames(64)
    flip:SetFlipBookFrameWidth(0)
    flip:SetFlipBookFrameHeight(0)
    layer.group, layer.flip = group, flip
    layer:SetScript("OnShow", function() group:Play() end)
    layer:SetScript("OnHide", function() group:Stop() end)
    owner.psaAnimation = layer
    return layer
end

-- One reusable layer per icon. Only a change of artwork or speed needs a restart.
function Animations:SetIcon(owner, enabled, offset)
    if not owner then return end
    local layer = owner.psaAnimation
    if not enabled then
        if layer then layer:Hide() end
        return
    end
    local style, speed = PSA.GetAlertGlowStyle(), PSA.GetAlertGlowSpeed()
    layer = layer or CreateLayer(owner, offset or 1)
    if layer.style ~= style or layer.speed ~= speed then
        layer:Hide()
        if layer.style ~= style then
            layer.texture:SetTexture(path .. style .. ".blp", "CLAMP", "CLAMP", "TRILINEAR")
        end
        layer.flip:SetDuration(durations[style] / speed)
        layer.style, layer.speed = style, speed
    end
    layer:Show()
end

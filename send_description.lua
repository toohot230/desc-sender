-- send_description.lua
-- รันในเกม Volleyball Legends: ส่ง "เลเวล • สไตล์ • อบิลิตี้" เข้าช่อง Description ของแอคเคานต์นี้ในโปรแกรมจัดการ
-- ไม่ต้องใส่คีย์ในสคริปต์ มันขอคีย์จากโปรแกรมบนเครื่องเองตอนรัน (GET /api/api-key)
repeat task.wait() until game:IsLoaded()

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer
while not player do
    task.wait(0.5)
    player = Players.LocalPlayer
end

local BASE = "http://127.0.0.1:6970"
-- อ่านค่าตั้งจาก getgenv().DescConfig ถ้าไม่ตั้งจะใช้ค่าเริ่มต้นด้านล่าง
local cfg = getgenv().DescConfig or {}
local INTERVAL = cfg.Interval or 5          -- วนลูปทุกกี่วินาที
local RESEND_EVERY = cfg.ResendEvery or 5   -- ส่งซ้ำทุกกี่วินาที แม้ข้อความไม่เปลี่ยน
-- ตั้งสถานะ DONE อัตโนมัติเมื่อตรงเงื่อนไข (ปิดได้ด้วย AutoDone = false)
local AUTO_DONE = cfg.AutoDone ~= false
local DONE_STYLE = cfg.DoneStyle or "TimeskipShoyo5"
-- ใส่ได้ทั้งชื่อที่เห็นบนจอและชื่อภายในของเกม (Extra Touch = FourthTouch)
local DONE_ABILITIES = cfg.DoneAbilities or { "Extra Touch", "FourthTouch", "Magnetic Pull", "Shield Breaker" }

-- ตารางแปลงชื่อภายในของเกม -> ชื่อที่โชว์ใน Description
-- เพิ่มบรรทัดใหม่ได้เอง หรือส่งมาทาง DescConfig.AbilityNames
local ABILITY_NAMES = {
    FourthTouch = "Extra Touch",
    TeamSpirit = "Team Spirit",
}
for k, v in pairs(cfg.AbilityNames or {}) do
    ABILITY_NAMES[k] = v
end

local req = (syn and syn.request) or request or http_request

if not req then
    warn("[Desc] executor นี้ไม่มีฟังก์ชัน request")
    return
end

local apiKey

local function fetchKey()
    local ok, res = pcall(req, { Url = BASE .. "/api/api-key", Method = "GET" })
    if ok and res and res.StatusCode == 200 then
        local okJson, data = pcall(HttpService.JSONDecode, HttpService, res.Body)
        if okJson and data and data.key then
            apiKey = data.key
            return true
        end
    end
    return false
end

local function buildLine()
    -- ข้อมูลยังไม่มา (ยังอยู่หน้าโหลด/ล็อบบี้ หรือเกมเปลี่ยนชื่อ Attribute) ห้ามส่งทับ Description เดิมด้วย nil
    if player:GetAttribute("User_Level") == nil or player:GetAttribute("Gameplay_Style") == nil then
        return nil
    end
    local function a(n) return tostring(player:GetAttribute(n)) end
    local ability = a("Gameplay_Ability")
    ability = ABILITY_NAMES[ability] or ability
    return ("เลเวล %s • 🏐 สไตล์ %s • ✨ อบิลิตี้ %s"):format(
        a("User_Level"), a("Gameplay_Style"), ability)
end

local function sendDescription(text)
    if not apiKey and not fetchKey() then
        warn("[Desc] ขอคีย์จากโปรแกรมไม่ได้ (เปิดโปรแกรมและ External API อยู่หรือเปล่า)")
        return false
    end
    local ok, res = pcall(req, {
        Url = BASE .. "/api/accounts/" .. HttpService:UrlEncode(player.Name),
        Method = "PATCH",
        Headers = { ["Content-Type"] = "application/json", ["X-API-Key"] = apiKey },
        Body = HttpService:JSONEncode({ description = text }),
    })
    if not ok or not res then
        warn("[Desc] ส่งไม่สำเร็จ:", tostring(res))
        return false
    end
    if res.StatusCode == 401 then -- คีย์เปลี่ยน (เช่นกด Regenerate) ให้ขอใหม่รอบหน้า
        apiKey = nil
        return false
    end
    if res.StatusCode ~= 200 then
        warn("[Desc] HTTP", res.StatusCode, tostring(res.Body):sub(1, 120))
        return false
    end
    print("[Desc] อัปเดตแล้ว:", text)
    return true
end

-- ===== ตั้งสถานะ DONE =====
-- เทียบชื่อแบบไม่สนช่องว่าง ขีดล่าง และตัวพิมพ์ ("Extra Touch" = "ExtraTouch" = "extra_touch")
local function norm(s)
    return (tostring(s):gsub("[%s_%-]", ""):lower())
end

local function matchesTarget()
    if norm(player:GetAttribute("Gameplay_Style")) ~= norm(DONE_STYLE) then
        return false
    end
    local raw = tostring(player:GetAttribute("Gameplay_Ability"))
    local ability = norm(raw)
    local shown = norm(ABILITY_NAMES[raw] or raw) -- เทียบชื่อที่แปลงแล้วด้วย
    for _, name in ipairs(DONE_ABILITIES) do
        local n = norm(name)
        if ability == n or shown == n then
            return true -- อบิลิตี้ตรงอย่างใดอย่างหนึ่งก็พอ
        end
    end
    return false
end

local doneFinished = false
local lastDoneTry = -math.huge

local function checkDone()
    if not AUTO_DONE or doneFinished then return end
    if os.clock() - lastDoneTry < 30 then return end -- ลองซ้ำไม่ถี่เกินไป
    if not matchesTarget() then return end
    lastDoneTry = os.clock()

    if not apiKey and not fetchKey() then return end
    local url = BASE .. "/api/accounts/" .. HttpService:UrlEncode(player.Name)

    -- เช็กสถานะปัจจุบันก่อน ถ้าเป็น DONE แล้วไม่ต้องทำซ้ำ
    local okGet, resGet = pcall(req, { Url = url, Method = "GET", Headers = { ["X-API-Key"] = apiKey } })
    if okGet and resGet and resGet.StatusCode == 200 then
        local okJson, data = pcall(HttpService.JSONDecode, HttpService, resGet.Body)
        local current = okJson and data and data.account and data.account.account_status
        if current == "DONE" then
            doneFinished = true
            print("[Done] บัญชีนี้เป็น DONE อยู่แล้ว")
            return
        end
    elseif okGet and resGet and resGet.StatusCode == 401 then
        apiKey = nil
        return
    end

    local okPatch, res = pcall(req, {
        Url = url .. "/status",
        Method = "PATCH",
        Headers = { ["Content-Type"] = "application/json", ["X-API-Key"] = apiKey },
        Body = HttpService:JSONEncode({ status = "DONE" }),
    })
    if not okPatch or not res then
        warn("[Done] ส่งไม่สำเร็จ:", tostring(res))
        return
    end
    if res.StatusCode == 200 then
        doneFinished = true
        print("[Done] ตั้งสถานะ DONE แล้ว | สไตล์ " .. tostring(player:GetAttribute("Gameplay_Style"))
            .. " | อบิลิตี้ " .. tostring(player:GetAttribute("Gameplay_Ability")))
    elseif res.StatusCode == 401 then
        apiKey = nil
    elseif tostring(res.Body):find("feature_not_licensed") then
        doneFinished = true -- ลองซ้ำก็ไม่ได้ ไม่ต้องยิงต่อ
        warn("[Done] ตั้ง DONE ไม่ได้: แพ็กเกจ/ไลเซนส์ของโปรแกรมไม่รองรับสถานะ DONE")
    else
        warn("[Done] HTTP", res.StatusCode, tostring(res.Body):sub(1, 120))
    end
end

local lastText, lastSent = nil, 0
local warnedNil = false
while true do
    local text = buildLine()
    if not text then
        if not warnedNil then
            warnedNil = true
            warn("[Desc] ยังไม่เจอ User_Level/Gameplay_Style ของผู้เล่น รอข้อมูลอยู่ (อยู่ในเกมหลักแล้วหรือยัง?)")
        end
    else
        warnedNil = false
        if text ~= lastText or (os.clock() - lastSent) >= RESEND_EVERY then
            if sendDescription(text) then
                lastText = text
                lastSent = os.clock()
            end
        end

        -- ตั้ง DONE หลังจาก Description ล่าสุดส่งสำเร็จแล้วเท่านั้น
        if lastText == text then
            checkDone()
        end
    end

    task.wait(INTERVAL)
end

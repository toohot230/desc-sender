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
    local function a(n) return tostring(player:GetAttribute(n)) end
    return ("เลเวล %s • 🏐 สไตล์ %s • ✨ อบิลิตี้ %s"):format(
        a("User_Level"), a("Gameplay_Style"), a("Gameplay_Ability"))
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

local lastText, lastSent = nil, 0
while true do
    local text = buildLine()
    if text ~= lastText or (os.clock() - lastSent) >= RESEND_EVERY then
        if sendDescription(text) then
            lastText = text
            lastSent = os.clock()
        end
    end
    task.wait(INTERVAL)
end

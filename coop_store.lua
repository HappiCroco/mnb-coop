-- =============================================================================
-- CO-OP SAVES, INSIDE QUARTERMASTER'S SAVE SLOTS (1.5.0)
-- QuarterMaster switches, backs up, restores, resets and copies a save slot by a fixed
-- list of files in the game's save folder; a subfolder like coop/ is not among them, so
-- every slot used to share one co-op career and no backup had it. One name on that list
-- is used by nothing in the game: saveMNBclassic.lua. The co-op career lives in that one
-- file, so it goes wherever its slot goes.
--
-- The file holds three saves, each the text the game's serializer made (compressed):
--   campaign  the co-op campaign profile (the game's saveMNB3.lua while co-op is open)
--   backup    its backUp.lua
--   classic   the co-op Classic save (saveMNB2.lua), the US and the German career in it
--   guest     a teammate's campaign battle kept on this PC (coop_campaign.lua, THE GAME HOST)
--   german, germanBackup   the co-op campaign as the Germans (coop_campaign.lua, THE SIDE OF THE WAR)
--   mazocore  the shared Mazocore run this PC hosted last (saveMazocore.lua, coop_mazocore.lua)
-- Your own saves are never read or written here.
--
--   store.get(part) -> text or nil      store.set(part, text or nil) -> ok, error
--   store.has(part)                     store.table(part) -> the save's table, or nil
--
-- The saves of 1.4 (coop/campaign, coop/classic) go into the first slot co-op is opened in,
-- once; the old files stay where they are as a copy (store.MOVED says so).
-- =============================================================================
local store = {}

store.FILE = "saveMNBclassic.lua"
store.OLD = { campaign = "coop/campaign/saveMNB3.lua", backup = "coop/campaign/backUp.lua", classic = "coop/classic/saveMNB2.lua" }
store.MOVED = "coop/moved-into-save-slots.txt"
-- if a later game version starts using FILE itself, its file is left alone and ours go here
store.FALLBACK = { campaign = "coop/own-campaign.lua", backup = "coop/own-backup.lua", classic = "coop/own-classic.lua",
    guest = "coop/own-guest.lua", german = "coop/own-german.lua", germanBackup = "coop/own-german-backup.lua", mazocore = "coop/own-mazocore.lua" }
local PARTS = { "campaign", "backup", "classic", "guest", "german", "germanBackup", "mazocore" }

-- the file functions as they are now: coop_campaign and coop_battle wrap them later
local fs = love.filesystem
local real = { write = fs.write, read = fs.read, getInfo = fs.getInfo, createDirectory = fs.createDirectory, remove = fs.remove }

local function fileText(path)
    if not real.getInfo(path) then return nil end
    local ok, text = pcall(real.read, path)
    return ok and type(text) == "string" and #text > 0 and text or nil
end

-- Runs a save's text: its table, or nil. No globals: it is data.
local function run(text)
    if type(text) ~= "string" then return nil end
    local chunk = loadstring(text)
    if not chunk then return nil end
    setfenv(chunk, { loadstring = loadstring })
    local ok, t = pcall(chunk)
    return ok and type(t) == "table" and t or nil
end

-- the container in `path`: its parts, or nil and "none", "damaged" or "foreign"
local function readContainer(path)
    local text = fileText(path)
    if not text then return nil, "none" end
    local t = run(text)
    if not t then return nil, "damaged", text end
    if t.mnbCoop ~= 1 or type(t.files) ~= "table" then return nil, "foreign" end
    local parts = {}
    for _, name in ipairs(PARTS) do
        if type(t.files[name]) == "string" then parts[name] = t.files[name] end
    end
    return parts
end

local function encode(text)
    return love.data.encode("string", "base64", love.data.compress("string", "zlib", text))
end

local function decode(packed)
    local ok, text = pcall(function()
        return love.data.decompress("string", "zlib", love.data.decode("string", "base64", packed))
    end)
    return ok and text or nil
end

-- What is in the file, kept in memory while the file stays the same. (Two copies of the game
-- on one PC share the save folder, so it is checked on every use.)
local cache = nil -- { stamp, parts = { name -> packed }, foreign }
local texts = {}  -- name -> unpacked text

local function stampNow()
    local info = real.getInfo(store.FILE)
    return info and (tostring(info.modtime) .. ":" .. tostring(info.size)) or "none"
end

local function writeContainer(parts)
    local out = { "return {mnbCoop=1,version=1,about=\"The co-op career of this save slot (Mud and Blood Co-op)\",files={" }
    for _, name in ipairs(PARTS) do
        if parts[name] then out[#out + 1] = name .. "=\"" .. parts[name] .. "\"," end
    end
    out[#out + 1] = "}}"
    local called, ok, err = pcall(real.write, store.FILE, table.concat(out))
    if not called then return false, ok end
    return ok and true or false, err
end

local function importOld(into)
    if real.getInfo(store.MOVED) then return false end
    local any = false
    for _, name in ipairs(PARTS) do
        local text = store.OLD[name] and fileText(store.OLD[name])
        if text and run(text) then
            into.parts[name], texts[name] = encode(text), text
            any = true
        end
    end
    if not any then return false end
    if not writeContainer(into.parts) then return false end
    pcall(real.write, store.MOVED, "Since 1.5.0 the co-op saves are part of QuarterMaster's save slots (saveMNBclassic.lua).\r\n"
        .. "The saves in this folder went into the slot that was open then. They stay here as a copy; the game no longer uses them.\r\n")
    into.stamp = stampNow()
    print("[mnb_coop] co-op saves moved into this save slot")
    return true
end

local function refresh()
    local now = stampNow()
    if cache and cache.stamp == now then return cache end
    texts = {}
    local parts, why, damaged = readContainer(store.FILE)
    if not parts and why ~= "foreign" then
        if why == "damaged" then
            pcall(real.write, store.FILE .. ".damaged", damaged)
            print("[mnb_coop] save: the co-op save was damaged, kept as " .. store.FILE .. ".damaged")
        end
        -- the copy QuarterMaster keeps of the one before
        parts = readContainer(store.FILE .. ".prev")
    end
    cache = { stamp = now, parts = parts or {}, foreign = why == "foreign" }
    if why == "none" and not parts then importOld(cache) end
    return cache
end

function store.has(part)
    local c = refresh()
    if c.foreign then return fileText(store.FALLBACK[part]) ~= nil end
    return c.parts[part] ~= nil
end

function store.get(part)
    local c = refresh()
    if c.foreign then return fileText(store.FALLBACK[part]) end
    if not c.parts[part] then return nil end
    if not texts[part] then texts[part] = decode(c.parts[part]) end
    return texts[part]
end

function store.set(part, text)
    local c = refresh()
    if c.foreign then
        pcall(real.createDirectory, "coop")
        return real.write(store.FALLBACK[part], text or "")
    end
    local parts = {}
    for _, name in ipairs(PARTS) do parts[name] = c.parts[name] end
    parts[part] = text and encode(text) or nil
    local ok, err = writeContainer(parts)
    if not ok then
        print("[mnb_coop] save: could not write the co-op save: " .. tostring(err))
        return false, err
    end
    cache = { stamp = stampNow(), parts = parts, foreign = false }
    texts[part] = text
    return true
end

-- Something was reset on purpose: the copy QuarterMaster keeps of the file before goes too, or a file that is
-- damaged or deleted later would bring the old career back (refresh above). keepCopy's copies stay.
function store.forgetPrevious()
    local prev = store.FILE .. ".prev"
    if real.remove and real.getInfo(prev) then pcall(real.remove, prev) end
end

-- changes whenever the file does
store.stamp = stampNow

-- The game's ProfileStore leaves a particle's commonest values out of a save (spin = 0 and
-- the like, includes/particlePersistence) and puts them back as it loads. It writes the co-op
-- saves too (coop_campaign's redirect), so whatever reads one here has to put them back, or
-- the game's particle update stops on the first one ("field 'spin' (a nil value)").
-- A save read without that and written again has lost them for good: those get them here.
local PARTICLE_VALUES = { scale = 1, lob = 0, trail = "", faction = 0, once = 0, bounce = 0, bounced = 0,
    walled = 0, wallImmune = 0, shrink = 0, replaceable = 0, waterSplash = false, drift = 0, immunity = 0,
    sounded = 0, spin = 0, fade = 0, expand = 0, drag = 0, velocity = 0, alpha = 255, nextFrame = "",
    xoffset = 0, yoffset = 0 }

local function mendParticles(p)
    if p.particleSaveCodec then
        local ok, game = pcall(require, "includes/particlePersistence")
        if ok and type(game) == "table" then pcall(game.restore, p) end
        p.particleSaveCodec = nil
    end
    for _, name in ipairs({ "particles", "topParticles" }) do
        for _, part in ipairs(type(p[name]) == "table" and p[name] or {}) do
            -- (a cannon's casing is made and moved by its own code, with fields of its own)
            if type(part) == "table" and part.typez ~= "cannonCasing" then
                for k, v in pairs(PARTICLE_VALUES) do
                    if part[k] == nil then part[k] = v end
                end
            end
        end
    end
end

function store.table(part)
    local t = run(store.get(part))
    if t then mendParticles(t) end
    return t
end

-- A plain file next to the old saves (coop/campaign, coop/classic): the copies a restart
-- keeps. Returns true if there was something to keep.
function store.keepCopy(part, suffix)
    local text = store.get(part)
    if not text then return false end
    local path = store.OLD[part] or store.FALLBACK[part]
    pcall(real.createDirectory, path:match("^(.*)/"))
    return pcall(real.write, path .. suffix, text)
end

return store

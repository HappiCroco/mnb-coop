-- =============================================================================
-- LETTERS HOME (owner, 2026-12-25: "the death cards for campaign mode, it has 0 support")
-- Game 1.0 writes a letter to the family of every man lost in the campaign (campaignMemorial.lua,
-- condolence.lua): LETTERS HOME on the mission report, and on his cross in the memorial. In co-op only
-- the game host's was right. A teammate:
--   * got his man's letter cut to 64 characters, like any other text of a soldier who comes over the
--     network (campaign.sanitize), and before the game had finished it: how many fell on the patrol and
--     whom a medic had saved are added at its end;
--   * saw LETTERS HOME on the host's report, but couldn't open it: the game's buttons and keys don't run
--     on a teammate's window.
-- So a letter travels on its own, beside the soldier ("kia", as he dies), and once more when the
-- mission is over and the letters are finished ("letters"). The report's letters open with a click and
-- are turned with the arrow keys, as on the host's.
-- The letter is written on the host, who saw it happen, in the words of his game (German Side's too).
-- =============================================================================
local letters = {}
letters.MAX, letters.MAX_SERVICE = 8000, 400 -- bytes: a long letter is about 3000

-- text from another machine, fit to be drawn: whole UTF-8, no control characters but the line breaks
local utf8ok, utf8lib = pcall(require, "utf8")
local function clean(text, most)
    if type(text) ~= "string" or #text > most then return nil end
    text = text:gsub("[%z\1-\9\11-\31\127]", "")
    if utf8ok and not utf8lib.len(text) then return nil end
    return text ~= "" and text or nil
end

-- what goes over the network of a fallen man's letter, or nil
function letters.of(body)
    if type(body) ~= "table" or type(body.letterHome) ~= "string" then return nil end
    return { home = body.letterHome, service = body.letterService, year = tonumber(body.yearOfDeath) }
end

-- a soldier from the network carries none of his own (cut short, and with the host's mission numbers)
function letters.strip(s)
    for _, k in ipairs({ "letterHome", "letterService", "letterMission", "letterScene", "letterIncident", "letterMemory",
        "patrolKIA" }) do s[k] = nil end
end

-- The letter on this player's own headstone, in his profile p. The mission number is his own war's, not
-- the host's: the game offers a letter on the report of the mission with that number.
function letters.put(grave, letter, p)
    local home = type(letter) == "table" and clean(letter.home, letters.MAX)
    if type(grave) ~= "table" or not home then return false end
    grave.letterHome = home
    grave.letterService = clean(letter.service, letters.MAX_SERVICE)
    grave.letterMission = tonumber(p.missionCounter) or 0
    grave.patrolKIA = 1 -- (finished: the game leaves it alone)
    local year = tonumber(letter.year)
    grave.yearOfDeath = (year == 1944 or year == 1945) and year or grave.yearOfDeath
    return true
end

-- Letters cut short by co-op 1.16.0 and older: gone, so the cross shows his record without one.
function letters.mend(cimetery)
    for _, s in ipairs(cimetery) do
        if type(s) == "table" and type(s.letterHome) == "string" and #s.letterHome <= 64 then letters.strip(s) end
    end
end

-- Host: the letters of this mission, for each seat its own men's (fell: coopUid -> seat).
function letters.finished(p, fell)
    local bySeat = {}
    for _, g in ipairs(p.cimetery or {}) do
        local seat = type(g) == "table" and g.coopUid and fell[g.coopUid]
        local letter = seat and letters.of(g)
        if letter then
            letter.uid = g.coopUid
            bySeat[seat] = bySeat[seat] or {}
            table.insert(bySeat[seat], letter)
        end
    end
    return bySeat
end

-- Teammate: the finished ones, on his own headstones. Returns how many.
function letters.receive(p, list)
    local n = 0
    for i, letter in ipairs(type(list) == "table" and list or {}) do
        if i > 24 then break end
        for _, g in ipairs(p.cimetery or {}) do
            if type(letter) == "table" and type(letter.uid) == "string" and g.coopUid == letter.uid then
                if letters.put(g, letter, p) then n = n + 1 end
                break
            end
        end
    end
    return n
end

-- ---------------------------------------------------------------- on a teammate's window, the host's report
local function view() return rawget(_G, "MemorialView") end

function letters.reading()
    local v = view()
    return v ~= nil and v.reading() and true or false
end

local function sound()
    pcall(function() _G["weaponInspect" .. randNbr(5)]:clone():play() end)
end

-- a click on the report: opens the letters (the game's button, 514,683 252x35), or puts them away
function letters.click(x, y)
    local v = view()
    if not v or (menuPage ~= 4 and menuPage ~= 5) then return false end
    if v.reading() then
        v.close()
        sound()
        return true
    end
    if x > 514 and x < 766 and y > 683 and y < 718 and CampaignMemorial.missionCount() > 0 then
        v.open(#player.cimetery)
        sound()
        return v.reading() and true or false
    end
    return false
end

-- a key while one is open: left and right turn, Esc and Enter close (Space: QuarterMaster's Esc)
function letters.key(key)
    if not letters.reading() then return false end
    view().keypressed(key == "space" and "escape" or key)
    return true
end

return letters

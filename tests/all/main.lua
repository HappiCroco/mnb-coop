-- Every headless test, all at once, each in a process of its own: a line for each, and what failed.
--   lovec tests/all                       all of them
--   lovec tests/all squadtest camptest    only these
--   FULL=1                                doctrinetest and mazocoretest in full length, for a release
local LOVE, HERE = love.filesystem.getExecutablePath(), love.filesystem.getSource():gsub("[/\\]+$", "") .. "/.."
local TESTS = { "compilecheck", "cooptest", "settingstest", "hostsettingstest", "storetest", "camptest", "classictest", "hubtest", "squadtest",
    "battletest", "ordertest", "defensetest", "windowtest", "qmtest", "modtest", "ribtest", "steamtest", "cheattest", "commstest", "commandtest",
    "integritytest", "guardtest", "gametest", "germantest", "doctrinetest", "resettest", "resettest GERMAN", "synctest", "mazteamtest", "mazocoretest" }

local picked = {}
for _, a in ipairs(arg) do if a:match("^%w+$") and a ~= "all" and io.open(HERE .. "/" .. a .. "/main.lua", "rb") then picked[#picked + 1] = a end end
if #picked > 0 then TESTS = picked end

local start = love.timer.getTime()
local runs = {}
for i, name in ipairs(TESTS) do
    local folder, extra = name:match("^(%w+) ?(%w*)$")
    local set = ('set "COOP_DIR=%s"&& '):format(os.getenv("COOP_DIR") or HERE .. "/..")
    if extra ~= "" then set = set .. ('set "%s=1"&& '):format(extra) end
    runs[i] = { name = name, pipe = io.popen(set .. ('"%s" "%s/%s" 2>&1'):format(LOVE, HERE, folder)) }
end
local passes, fails, bad = 0, 0, {}
for _, r in ipairs(runs) do
    local lines, p, f = {}, nil, nil
    for line in r.pipe:lines() do
        lines[#lines + 1] = line
        local a, b = line:match("^(%d+) passed, (%d+) failed")
        if a then p, f = tonumber(a), tonumber(b) end
    end
    r.pipe:close()
    passes, fails = passes + (p or 0), fails + (f or 0)
    if not p or f > 0 then
        bad[#bad + 1] = r.name
        print(("== %s: %s"):format(r.name, p and p .. " passed, " .. f .. " failed" or "ended without a result"))
        for i, line in ipairs(lines) do if line:match("^FAIL") or line:match("^ERROR") or not p and i > #lines - 15 then print("   " .. line) end end
    end
end
print(("%d tests in %.0f seconds: %d passed, %d failed%s"):format(#TESTS, love.timer.getTime() - start, passes, fails, #bad > 0 and ". Look at: " .. table.concat(bad, ", ") or ""))
os.exit(#bad == 0 and 0 or 1)

-- The command tree (coop_command.lua): points, what can be bought, rows that open, the cap,
-- respec, what comes over the network, and what the nodes put on a soldier. Then the screen.
local MOD = os.getenv("COOP_DIR")
for _, n in ipairs({ "coop_ui", "coop_command" }) do
    package.preload["includes/mods/mnb_coop/" .. n] = function() return assert(loadfile(MOD .. "/" .. n .. ".lua"))() end
end
local command = require("includes/mods/mnb_coop/coop_command")
command.ENABLED = true -- (switched off in the release for now; its rules are still tested)

local fails, passes = 0, 0
local function check(ok, what)
    if ok then passes = passes + 1 else fails = fails + 1 print("FAIL: " .. what) end
end

function love.load()
    check(#command.NODES == 16 and #command.BRANCHES == 4, "four branches of four")
    for b = 1, 4 do
        local tiers = {}
        for _, n in ipairs(command.NODES) do if n.branch == b then tiers[n.tier] = n end end
        check(tiers[1] and tiers[2] and tiers[3] and tiers[4] and #tiers[4].ranks == 1, "branch " .. b .. ": rows 1-4, a one-rank capstone")
    end

    -- ---- points from XP
    local p = {}
    local per = command.XP_PER_POINT
    check(command.free(p) == 0 and command.state(p).earned == 0, "a new career: no points")
    check(command.credit(p, per - 1) == 0 and command.state(p).bank == per - 1, "just short: in the bank, no point yet")
    check(command.credit(p, 1) == 1 and command.state(p).earned == 1 and command.state(p).bank == 0, "one point")
    check(command.credit(p, per * 3 + 5) == 3 and command.state(p).earned == 4 and command.state(p).bank == 5, "three more, 5 XP left over")
    check(command.credit(p, -50) == 0 and command.credit(p, 0 / 0) == 0 and command.credit(p, math.huge) == 0 and command.state(p).earned == 4,
        "nothing for negative, NaN or endless XP")

    -- ---- buying: one point a rank, rows open with points in the branch
    local ok, why = command.buy(p, "picked")
    check(not ok and why:find("Needs 2 points in COMMAND"), "row 2 needs 2 points above it (" .. tostring(why) .. ")")
    check(command.buy(p, "grunt") and command.free(p) == 3, "Extra Grunt: one point")
    ok = command.buy(p, "picked")
    check(not ok, "one point in the branch isn't enough for row 2")
    check(command.buy(p, "grunt") and command.buy(p, "picked") and command.rank(command.ranks(p), "picked") == 1, "two in row 1 open row 2")
    ok, why = command.buy(p, "grunt")
    check(not ok and why == "Fully trained", "Extra Grunt has two ranks")
    check(command.buy(p, "marks") and command.free(p) == 0, "another branch's first row is open from the start")
    ok, why = command.buy(p, "hospital")
    check(not ok and why:find("No point"), "no points left (" .. tostring(why) .. ")")
    command.credit(p, per * 40)
    for _ = 1, 2 do command.buy(p, "picked") end
    check(command.buy(p, "hardened") and command.buy(p, "hardened"), "row 3 with 5 in the branch")
    check(command.buy(p, "oldHands"), "the capstone with 7 in the branch")
    local _, spent = command.free(p)
    check(spent == 2 + 3 + 2 + 1 + 1 and command.above(command.ranks(p), 1, 99) == 8, "spent " .. spent)
    for _ = 1, 2 do command.buy(p, "marks") end
    for _ = 1, 2 do command.buy(p, "reflex") end
    for _ = 1, 2 do command.buy(p, "eyes") end
    command.buy(p, "hitters")
    _, spent = command.free(p)
    check(spent == 16, "16 in use (" .. spent .. ")")
    check(command.buy(p, "radio") and command.buy(p, "radio"), "the 17th and the 18th")
    ok, why = command.buy(p, "steady")
    check(not ok and why:find("At most 18"), "the cap: at most 18 in use (" .. tostring(why) .. ")")
    check(command.free(p) == 0, "points past the cap can't be spent")

    -- ---- respec
    check(command.respec(p) and next(command.ranks(p)) == nil and command.free(p) == command.CAP, "respec: every point back, up to the cap")
    check(not command.respec(p), "nothing to respec")

    -- ---- from the network or an edited save: rows checked top down
    local clean = command.clean({ grunt = 9, picked = 1, oldHands = 1, bogus = 3, [1] = 2, radio = "x", steady = 1, marks = 3, reflex = 2, eyes = 1 })
    check(clean.grunt == 2 and clean.picked == 1 and clean.bogus == nil and clean[1] == nil, "ranks cut to what exists")
    check(clean.oldHands == nil, "a capstone without 6 above it is dropped")
    check(clean.radio == nil and clean.steady == nil, "no first row: the row under it closes too")
    check(clean.marks == 3 and clean.reflex == 2 and clean.eyes == 1, "a branch filled in order stays")
    check(next(command.clean(nil)) == nil and next(command.clean("x")) == nil, "nothing for junk")

    -- ---- what the nodes give
    local tree = command.clean({ grunt = 2, picked = 3, hardened = 2, oldHands = 1, hospital = 2, drill = 2, recruits = 2, training = 1,
        marks = 3, reflex = 2, eyes = 2, hitters = 1, radio = 2, steady = 2, medics = 2, vests = 1 })
    check(command.spent(tree) == 30, "the whole tree is 30 points")
    check(command.grunts(tree) == 2 and command.gruntAim(tree) == 12 and command.gruntSaves(tree) == 2 and command.extraSaves(tree) == 1, "command branch")
    check(command.heal(tree) == 50 and command.homeShare(tree) == 1 and command.recruitAim(tree) == 10 and math.abs(command.xpBonus(tree) - 0.15) < 1e-9,
        "logistics branch")
    check(command.radio(tree) == 20, "radio")
    local rifle = command.buffFor({ spec = "rifle" }, tree)
    local medicBuff = command.buffFor({ spec = "medic" }, tree)
    check(rifle.skillBonus == 12 and rifle.reactionBonus == 20 and rifle.detectBonus == 20 and rifle.damageBonus == 10
        and rifle.pinResist == 20 and rifle.damageResist == 10 and rifle.healBonus == nil, "a rifleman's buff")
    check(medicBuff.healBonus == 100, "a medic's healing")
    check(command.grunts({}) == 0 and command.homeShare({}) == 0.5 and command.buffFor({}, {}) == nil, "no tree: the game's own")

    -- a medic and a comms man at a battle's start, twice (the second strips the first)
    local medic = { spec = "medic", save = 2, buff = { { buffType = "hold fast", buffTimer = 999, pinResist = 25 } } }
    command.applyStart(medic, tree, true)
    command.applyStart(medic, tree, false)
    local ours = 0
    for _, b in ipairs(medic.buff) do if b.coopCommand then ours = ours + 1 end end
    check(ours == 1 and medic.buff[2].pinResist == 20 and medic.buff[2].healBonus == 100 and medic.buff[2].buffTimer == 999
        and medic.buff[2].stealth == 0, "one buff of ours, every field the game adds up set")
    check(medic.save == 3 and medic.coopRadio == nil, "Old Hands' save once; no radio for a medic")
    local comms = { spec = "comms" }
    command.applyStart(comms, tree, true)
    check(comms.coopRadio == 20 and comms.buff[1].healBonus == 0, "comms: +20 on calls, no healing")
    command.strip(medic)
    command.strip(comms)
    check(#medic.buff == 1 and medic.buff[1].buffType == "hold fast" and comms.coopRadio == nil and #comms.buff == 0, "home: ours off, the game's stay")
    local plain = { spec = "rifle" }
    command.applyStart(plain, {}, true)
    check(plain.buff == nil and plain.coopRadio == nil and (plain.save or 0) == 0, "no tree: nothing on him")

    -- ---- the screen: drawn, and a button per node + respec
    for name, size in pairs({ daFont = 12, nonoFont = 15, cardFont = 18, bigFont = 25, biggerFont = 35 }) do _G[name] = love.graphics.newFont(size) end
    local q = {}
    command.credit(q, per * 11)
    command.buy(q, "hospital")
    local canvas = love.graphics.newCanvas(1280, 720)
    love.graphics.setCanvas(canvas)
    local drew = pcall(command.draw, q, false) and pcall(command.draw, q, true) and pcall(command.draw, {}, false)
    love.graphics.setCanvas()
    check(drew, "the screen draws (with points, locked, and a new career)")
    local buttons = {}
    command.register(function(x, y, w, h, name, tip) buttons[#buttons + 1] = { name = name, tip = tip, x = x, y = y, w = w, h = h } end, q, false)
    check(#buttons == #command.NODES + 1 and buttons[#buttons].name == "coopCmdRespec", "a button per node, and RESPEC")
    check(buttons[1].tip:find("Click: 1 point") and buttons[6].tip:find("Needs 2 points in LOGISTICS"), "tooltips say what a click costs, or what is missing")
    local inside = true
    for _, b in ipairs(buttons) do if b.x < 40 or b.x + b.w > 1240 or b.y < 146 or b.y + b.h > 640 then inside = false end end
    check(inside, "every button on the screen, above the bottom line")
    buttons = {}
    command.register(function(x, y, w, h, name, tip) buttons[#buttons + 1] = { name = name, tip = tip } end, q, true)
    check(buttons[1].tip:find("Not while a mission"), "locked during a mission")

    -- switched off (1.8.3): every tree reads as empty, nothing is banked, the save keeps its ranks
    command.ENABLED = false
    local off = { coopCommand = { earned = 5, bank = 10, ranks = { grunt = 2, radio = 1 } } }
    check(next(command.ranks(off)) == nil, "off: the tree reads as empty")
    check(command.credit(off, 500) == 0 and off.coopCommand.earned == 5 and off.coopCommand.bank == 10, "off: no points banked")
    check(off.coopCommand.ranks.grunt == 2 and off.coopCommand.ranks.radio == 1, "off: the ranks on the save are kept")
    command.ENABLED = true

    print(("%d passed, %d failed"):format(passes, fails))
    love.event.quit(fails == 0 and 0 or 1)
end

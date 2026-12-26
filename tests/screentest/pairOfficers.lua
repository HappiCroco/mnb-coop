-- two real games with German Side: an American officer's three orders and the intelligence officer, on the teammate's
-- window (german-side script_usOfficers.lua). The host sets up the fight, the teammate watches.
-- (Run like pairItems.lua: STEPS=offhost and STEPS=offjoin, MODS with german-side. PAIR_PORT: another port, to run two pairs
-- at once. SEND_ALL=1 on the host: the orders' own numbers are sent too, to see what they cost. MIDDLE=1 on both: "Defend the
-- middle", whose waves get a twin on the west side; the intelligence officer must not.)
local PORT = tonumber(os.getenv("PAIR_PORT")) or 47971
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle = M.net, M.battle
    local sendAll = os.getenv("SEND_ALL") == "1"
    local middle = os.getenv("MIDDLE") == "1" -- "Defend the middle": only counts the men of a few waves; else "Hold the left"
    T.ORDER[1], T.ORDER[2] = "offhost", "offjoin"

    local function americans()
        local out = {}
        for _, d in ipairs(player.deployedTroops) do if d.faction == "axis" and d.dead == 0 then out[#out + 1] = d end end
        return out
    end
    local function said(text) -- (over somebody's head, on this window)
        for _, cue in ipairs(player.textCue) do if tostring(cue.name):find(text, 1, true) then return true end end
        return false
    end
    -- the officer and the intelligence officer, by their uniforms
    local function wearing(kit)
        for _, d in ipairs(americans()) do if d.modularVariant == kit then return d end end
    end

    function T.STEPS.offhost()
        if sendAll then germanSide.ORDER_FIELDS = {} end
        M.profile.settings.classicType = middle and 1 or 2
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        seconds(1)
        T.clickOn("coopSide_german")
        T.rested()
        T.clickOn("coopTab_classic")
        T.rested()
        T.clickOn("mnb2SubDeploy1")
        T.rested()
        untilTrue("READY", 30, function() return net.readyToStart() end)
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 20, function() return player.gameState == 0 end)
        seconds(5)
        local G, ox = germanSide, player.screenx
        check(G.active(), "a German battle")
        if middle then -- how many of him a wave brings here, over a few waves of each kind
            G.INTEL.chance = 100
            local spies, waves, bosses, lost = 0, 0, 0, 0
            for k = 1, 8 do
                for i = #player.deployedTroops, 1, -1 do
                    if player.deployedTroops[i].faction == "axis" then table.remove(player.deployedTroops, i) end
                end
                player.currentWave, player.gsIntelWave, player.logicalWaveCounter = 60 + k, nil, 60 + k
                local realRoll = G.blitzRoll
                local once = k > 4 -- (the last four with one blitz of GIs, who bring no officer of their own)
                G.blitzRoll = function() local r = once once = false return r end
                local realPick = G.pickBlitz
                G.pickBlitz = function() for _, b in ipairs(G.AMERICAN_BLITZES) do if b.id == "gi" then return b end end end
                spawnMNB2Wave()
                G.blitzRoll, G.pickBlitz = realRoll, realPick
                local side, here = {}, 0
                for _, d in ipairs(player.deployedTroops) do
                    if d.gsIntel then here = here + 1 end
                    if k > 4 and d.tag == "officer" then side[d.coopSide or "none"] = (side[d.coopSide or "none"] or 0) + 1 end
                end
                T.say(("wave %d: %d men, %d intelligence officers, officers west %d, east %d"):format(player.currentWave, #americans(), here, side.L or 0, side.R or 0))
                waves, spies = waves + 1, spies + here
                if k > 4 then bosses, lost = bosses + (side.L or 0) + (side.R or 0), lost + (side.none or 0) end
            end
            check(spies == waves, "one intelligence officer a wave, no twin: " .. spies .. " in " .. waves)
            check(bosses >= 4 and lost == 0, "the blitz's officers all have a side: " .. bosses)
            net.leave()
            seconds(1)
            return
        end
        for i = #player.deployedTroops, 1, -1 do
            if player.deployedTroops[i].faction == "axis" then table.remove(player.deployedTroops, i) end
        end
        player.forest, player.currentWave, player.deployTimer = {}, 40, 0
        local n = 0
        for _, d in ipairs(player.deployedTroops) do
            if d.playerControlled == 1 then
                n = n + 1
                d.x, d.y, d.health, d.maxHealth = ox + 150 + n % 2 * 50, 100 + n * 60, 5000, 5000
                d.targetx, d.targety = d.x, d.y
            end
        end
        local boss
        local function field()
            for i = #player.deployedTroops, 1, -1 do
                if player.deployedTroops[i].faction == "axis" then table.remove(player.deployedTroops, i) end
            end
            for i = 1, 8 do
                spawnAxisTroops(ox + 950 + i % 3 * 45, 110 + i * 58, "")
                local d = player.deployedTroops[#player.deployedTroops]
                if d.tag == "axis" then (i % 4 == 0 and G.makeCrowdMan or G.makeCrowd29)(d) end
                d.gsEliteRolled, d.health, d.maxHealth = true, 5000, 5000
                d.gsOrderWait = 999 -- (the game makes 1 man in 100 an officer by itself: that one keeps quiet)
            end
            boss = G.spawnOfficer(ox + 1040, 360)
            boss.gsOrderWait, boss.health, boss.maxHealth = 999, 5000, 5000
            spawnAxisTroops(ox + 1140, 470, "")
            local spy = player.deployedTroops[#player.deployedTroops]
            G.makeIntelMan(spy)
            spy.health, spy.maxHealth = 5000, 5000
        end
        -- everyone seen, no waves; what goes over the line meanwhile
        local function fight(time, each)
            local from, sent, snaps = love.timer.getTime(), 0, battle.stats.snaps
            local last = snaps
            untilTrue("the fight", time + 5, function()
                player.deployTimer, player.mnb2Miss = 0, 0
                for _, d in ipairs(americans()) do d.flagged = 60 end
                if battle.stats.snaps ~= last then last, sent = battle.stats.snaps, sent + battle.stats.snapBytes end
                if each then each() end
                return love.timer.getTime() - from > time
            end)
            return sent / 1024 / time, (last - snaps) / time
        end
        field()
        local function order(wanted, text) -- (his men fresh on their line: in a few seconds they are all over the field)
            field()
            fight(1)
            local given = G.giveOrder(boss)
            check(given == wanted, text .. " he gave: " .. tostring(given))
        end
        local quiet = fight(8)
        G.ORDERS.focusMen = 99
        order("charge", "Follow me!")
        local charge = fight(8)
        G.ORDERS.focusMen, G.ORDERS.chargeMen, G.ORDERS.focusRange = 2, 99, 1200
        order("focus", "Concentrate your fire!")
        local fire = fight(8)
        field()
        local shaken = 0
        for _, d in ipairs(americans()) do
            if d.tag == "axis" and not d.gsIntel and shaken < 3 then
                shaken = shaken + 1
                d.retreating, d.morale = 1, 0
                G.enemyBreaks(d)
                d.gsBroken = true
            end
        end
        fight(1.5)
        check(G.giveOrder(boss) == "hold", "Hold the line!")
        fight(6)
        T.say(("sent: %.1f KB/s before, %.1f in the charge, %.1f under the fire order"):format(quiet, charge, fire))
        T.shot("officers-host")
        check(axisCounterIntel ~= nil and G.intelMan() ~= nil, "the intelligence officer is there")
        for _ = 1, 40 do if axisCounterIntel() then break end end
        fight(4)
        net.leave()
        seconds(1)
    end

    function T.STEPS.offjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 40, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.clickOn("coopRoomReady")
        untilTrue("watching", 40, function() return battle.viewing end)
        if middle then return untilTrue("the host leaves", 60, function() return net.role ~= "client" end) end
        untilTrue("the Americans", 40, function() return wearing("usOfficer") and wearing("usIntel") and #americans() >= 10 end)
        check(germanSide.active(), "German looks here too")
        T.shot("mate-before")
        untilTrue("Follow me!", 30, function() return said("Follow me") end)
        local from, last, back = {}, {}, 0
        for _, d in ipairs(americans()) do from[d.id], last[d.id] = d.x, d.x end
        local start = love.timer.getTime()
        local pictures = 0
        untilTrue("the charge", 12, function()
            local gone = love.timer.getTime() - start
            for _, d in ipairs(americans()) do
                if last[d.id] and d.x > last[d.id] + 15 then back = back + 1 end
                last[d.id] = d.x
            end
            if gone > 1.5 and pictures == 0 then pictures = 1 T.shot("mate-charge-1") end
            if gone > 4 and pictures == 1 then pictures = 2 T.shot("mate-charge-2") end
            return gone > 6.5
        end)
        local ran, stood = 0, 0
        local each = {}
        for _, d in ipairs(americans()) do each[#each + 1] = from[d.id] and ("%.0f"):format(from[d.id] - d.x) or "new" end
        T.say("each of them, px closer: " .. table.concat(each, " "))
        for _, d in ipairs(americans()) do
            if from[d.id] and from[d.id] - d.x > 200 then ran = ran + 1 elseif from[d.id] and math.abs(from[d.id] - d.x) < 60 then stood = stood + 1 end
        end
        T.say(("on my window %d ran, %d stayed, %d jumps back"):format(ran, stood, back))
        check(ran >= 4 and stood >= 3, "half of them run, the others stay")
        check(back <= 2, "nobody jumps back and forth: " .. back)
        local own = 0
        for _, d in ipairs(player.deployedTroops) do
            for _, f in ipairs({ "gsHoldFast", "gsStand", "gsRun", "gsOrderWait", "gsIntelX" }) do if d[f] ~= nil then own = own + 1 end end
        end
        T.say(("the orders' own numbers here: %d"):format(own))
        if not sendAll then check(own == 0, "they stay with the host: " .. own) end
        untilTrue("his fire order", 20, function() return said("Concentrate your fire") or said("Take out that") or said("Get th") end)
        seconds(1)
        T.shot("mate-fire")
        untilTrue("Hold the line!", 40, function() return said("Hold the line") end)
        T.shot("mate-hold")
        untilTrue("the fire orders", 30, function() return said("I have their fire orders") end)
        local spy = wearing("usIntel")
        if check(spy ~= nil, "the intelligence officer in his own uniform") then
            T.move(spy.x - player.screenx, spy.y - (player.screeny or 0))
            T.frames(10)
            T.shot("mate-intel")
        end
        untilTrue("the host leaves", 40, function() return net.role ~= "client" end)
    end
end

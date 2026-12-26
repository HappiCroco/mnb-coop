-- two real games with German Side: the Americans' medic, mortarman and radio operator, their headquarters and their hour of air
-- superiority, on the teammate's window (german-side script_usMen.lua, script_usHq.lua). The host sets it up, the teammate watches
-- and calls a plane of his own that is turned back: his TP, not the host's.
-- (Run like pairOfficers.lua: STEPS=ushost and STEPS=usjoin, MODS with german-side. MIDDLE=1 on both: "Defend the middle",
-- whose waves get a twin on the west side; the men with a job must not.)
local PORT = tonumber(os.getenv("PAIR_PORT")) or 47973
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle = M.net, M.battle
    local middle = os.getenv("MIDDLE") == "1"
    T.ORDER[1], T.ORDER[2] = "ushost", "usjoin"

    local function wearing(kit)
        for _, d in ipairs(player.deployedTroops) do if d.faction == "axis" and d.dead == 0 and d.modularVariant == kit then return d end end
    end
    local function said(text)
        for _, cue in ipairs(player.textCue) do if tostring(cue.name):find(text, 1, true) then return true end end
        return false
    end
    local function tents()
        local n = 0
        for _, b in ipairs(player.buildings) do if b.name == "tent" and b.gsAmerican then n = n + 1 end end
        return n
    end
    function T.STEPS.ushost()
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
        if middle then -- how many of each a wave brings here
            G.MEDIC.chance, G.MORTARMAN.chance, G.INTEL.chance, G.HQ.chance = 100, 100, 0, 0
            local most, sides = { medic = 0, mortar = 0, radio = 0 }, 0
            for k = 1, 6 do
                for i = #player.deployedTroops, 1, -1 do if player.deployedTroops[i].faction == "axis" then table.remove(player.deployedTroops, i) end end
                player.currentWave, player.logicalWaveCounter, player.gsRadioDown, player.gsRadioUp = 40 + k, 0, nil, nil
                local realRoll, realCrowd = G.blitzRoll, G.extraForCrowd
                G.blitzRoll, G.extraForCrowd = function() return false end, function() return 9 end
                spawnMNB2Wave()
                G.blitzRoll, G.extraForCrowd = realRoll, realCrowd
                local here = { medic = 0, mortar = 0, radio = 0 }
                for _, d in ipairs(player.deployedTroops) do
                    if d.gsRole then here[d.gsRole] = here[d.gsRole] + 1 if d.coopSide ~= "R" then sides = sides + 1 end end
                end
                T.say(("wave %d: %d medics, %d mortarmen, %d radio operators"):format(player.currentWave, here.medic, here.mortar, here.radio))
                for role, n in pairs(here) do most[role] = math.max(most[role], n) end
            end
            check(most.medic == 1 and most.mortar == 1 and most.radio <= 1 and sides == 0, "one of each at most, no twins")
            net.leave()
            seconds(1)
            return
        end
        for i = #player.deployedTroops, 1, -1 do if player.deployedTroops[i].faction == "axis" then table.remove(player.deployedTroops, i) end end
        player.forest, player.rocks, player.currentWave, player.deployTimer = {}, {}, 40, 0
        local mine = {}
        for _, d in ipairs(player.deployedTroops) do if d.playerControlled == 1 then mine[#mine + 1] = d end end
        local function hold()
            for i, d in ipairs(mine) do
                d.x, d.y, d.health, d.maxHealth, d.actionTimer = ox + 90, 40 + i * 60, 5000, 5000, 5
                d.targetx, d.targety = d.x, d.y
                d.onFire = 0 -- (their shells land here; the game gives no radio call to a burning man)
            end
            for _, d in ipairs(player.deployedTroops) do if d.faction == "axis" then d.flagged = 60 end end
            player.deployTimer, player.mnb2Miss = 0, 0
        end
        local function wait(time, ok)
            untilTrue("the fight", time + 5, function()
                hold()
                if ok and ok() then return true end
                time = time - love.timer.getDelta()
                return time <= 0
            end)
        end
        local function gi(x, y)
            repeat
                spawnAxisTroops(ox + x, y, "")
                local d = player.deployedTroops[#player.deployedTroops]
                if G.plainAmerican(d) then d.health, d.maxHealth, d.gsEliteRolled, d.coopSide = 5000, 5000, true, "R" return d end
                table.remove(player.deployedTroops)
            until false
        end
        local medic, hurt, gun, radio = gi(900, 200), gi(700, 260), gi(900, 380), gi(1000, 520)
        G.makeMedic(medic) G.makeMortarman(gun) G.makeRadioman(radio, 1)
        hurt.maxHealth, hurt.health, hurt.noBleed = 100, 6, 1
        radio.gsCallWait = 6
        wait(20, function() return hurt.health > 10 end)
        check(hurt.health > 10, "the medic raised him")
        wait(4)
        -- the headquarters: up, not found; then found
        G.HQ.see = 0
        player.gsHq = { x = ox + 850, y = 360, stage = "site", wave = 40 }
        G.raiseHq(player.gsHq)
        for _, d in ipairs(player.deployedTroops) do if d.gsPostX then d.x, d.y, d.health, d.maxHealth = d.gsPostX, d.gsPostY, 5000, 5000 end end
        wait(5)
        G.findHq(mine[1])
        wait(5)
        -- the sky, and a plane of the teammate's
        player.gsPlaneCalls = { 40, 40 }
        G.startSky()
        -- (what the game does with a click of the teammate's: the radio man found and paid with his wallet)
        hold()
        local caller
        for _, d in ipairs(mine) do if d.dead == 0 then caller = d end end
        check(caller ~= nil, "a man of ours to call")
        caller.spec, caller.callID = "comms", 0
        local w, man = mnbCoop.wallet, nil
        local host, mate = w.get(1), w.get(2)
        w.with(2, function()
            man = player.deployedTroops[convertedId(findValidSiggy())]
            man.callID, man.callx, man.cally = 1, ox + 700, 360
            G.spendTP(2)
        end)
        check(w.get(2) == mate - 2, "the teammate pays 2 TP")
        check(G.radioCall(man) == true, "his Fw 190 turns back")
        man.callID = 0
        T.say(("TP: host %s -> %s, teammate %s -> %s"):format(tostring(host), tostring(w.get(1)), tostring(mate), tostring(w.get(2))))
        check(w.get(1) == host and w.get(2) == mate, "he has them back, the host's are as they were")
        T.shot("us-host")
        wait(9)
        destruction(player.gsHq.x, player.gsHq.y, 60)
        wait(4)
        net.leave()
        seconds(1)
    end

    function T.STEPS.usjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 40, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.clickOn("coopRoomReady")
        untilTrue("watching", 40, function() return battle.viewing end)
        if middle then return untilTrue("the host leaves", 60, function() return net.role ~= "client" end) end
        untilTrue("the men with a job", 40, function()
            local jobs = {}
            for _, d in ipairs(player.deployedTroops) do if d.gsRole then jobs[d.gsRole] = true end end
            return wearing("usMedic") and jobs.mortar and jobs.radio
        end)
        T.shot("mate-jobs")
        untilTrue("the medic", 20, function() return said("Medic coming") end)
        untilTrue("the wounded man up again", 25, function() return said("Back on my feet") end)
        T.shot("mate-raised")
        local own = 0
        for _, d in ipairs(player.deployedTroops) do
            for _, f in ipairs(germanSide.MEN_FIELDS) do if d[f] ~= nil then own = own + 1 end end
        end
        check(own == 0, "what counts down stays with the host: " .. own)
        untilTrue("the headquarters", 30, function() return tents() == 1 end)
        check(player.gsHq and not player.gsHq.seen, "not found yet")
        seconds(1)
        T.shot("mate-hq-hidden")
        untilTrue("it is found", 20, function() return player.gsHq and player.gsHq.seen end)
        seconds(0.5)
        T.shot("mate-hq-found")
        untilTrue("the sky is theirs", 20, function() return germanSide.skyIsTheirs() end)
        seconds(1)
        check(mnb2Strafe:find("turn back") ~= nil and mnb2Lightning:find("too fast") ~= nil, "his buttons say so")
        T.shot("mate-sky")
        untilTrue("blown up", 30, function() return not player.gsHq end)
        seconds(0.5)
        check(not germanSide.skyIsTheirs() and mnb2Strafe:find("turn back") == nil, "and free again")
        T.shot("mate-blown-up")
        untilTrue("the host leaves", 40, function() return net.role ~= "client" end)
    end
end

-- two real games with German Side at wave 70: jeeps of both sides drive through hedges, planted ones and the map's own, back and forth
-- (a player's report, 2026-12-26: "coop crashed around wave 70 after a jeep drove through a hedgerow"; not found yet, no trace). Nothing
-- may break on either window. (A jeep doesn't flatten a hedge, it goes through: only trucks, armoured cars and tanks do.)
-- (Run like pairOfficers.lua: STEPS=jeephost and STEPS=jeepjoin, MODS with german-side.)
local PORT = tonumber(os.getenv("PAIR_PORT")) or 47975
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle = M.net, M.battle
    T.ORDER[1], T.ORDER[2] = "jeephost", "jeepjoin"
    local function planted()
        local n = 0
        for _, t in ipairs(player.forest) do if t.gsPlanted then n = n + 1 end end
        return n
    end

    function T.STEPS.jeephost()
        M.profile.settings.classicType = 2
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
        player.forest, player.rocks, player.currentWave = {}, {}, 70
        for i = #player.deployedTroops, 1, -1 do if player.deployedTroops[i].faction == "axis" then table.remove(player.deployedTroops, i) end end
        for k = 1, 4 do G.plantBushes(ox + 250 + k * 170, 220) end
        for k = 1, 5 do -- (as the game's createHedge lines them up)
            player.forest[#player.forest + 1] = { type = 1 + k % 7, x = ox + 640, y = 420 + k * 40, size = 6, rotation = k, radius = 60 }
        end
        local own, theirs
        spawnJeep()
        own = player.deployedVehicles[#player.deployedVehicles]
        spawnKubel()
        theirs = player.deployedVehicles[#player.deployedVehicles]
        check(own and theirs and own ~= theirs, "a Kübelwagen of ours and a jeep of theirs")
        own.x, own.y, theirs.x, theirs.y = ox + 150, 220, ox + 1150, 500
        local before, left, right, time = #player.forest, true, true, 32
        local crossed, side = 0, {}
        T.shot("jeeps-before")
        untilTrue("the drive", 40, function()
            for _, v in ipairs({ own, theirs }) do
                local east = v.x > ox + 640
                if side[v] ~= nil and side[v] ~= east then crossed = crossed + 1 end
                side[v] = east
            end
            if own.x > ox + 1100 then right = false elseif own.x < ox + 200 then right = true end
            if theirs.x < ox + 200 then left = false elseif theirs.x > ox + 1100 then left = true end
            for _, v in ipairs({ own, theirs }) do
                v.health, v.maxHealth, v.operationalTimer, v.idleness, v.temporaryStop, v.driver = 5000, 5000, 999, 0, 0, 1
            end
            own.targetx, own.targety = right and ox + 1200 or ox + 100, 220
            theirs.targetx, theirs.targety = left and ox + 100 or ox + 1200, 360 + math.floor(time) % 4 * 60
            for _, d in ipairs(player.deployedTroops) do
                if d.playerControlled == 1 then d.x, d.targetx, d.health, d.maxHealth = ox + 60, ox + 60, 5000, 5000 end
            end
            player.deployTimer, player.mnb2Miss, player.currentWave = 999, 0, 70
            time = time - love.timer.getDelta()
            return time <= 0
        end)
        T.shot("jeeps-after")
        T.say(("the jeeps drove across %d times; trees and bushes: %d before, %d left (%d planted ones)"):format(crossed, before, #player.forest, planted()))
        check(crossed >= 2, "they drove through the hedges: " .. crossed)
        net.leave()
        seconds(1)
    end

    function T.STEPS.jeepjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 40, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.clickOn("coopRoomReady")
        untilTrue("watching", 40, function() return battle.viewing end)
        untilTrue("the hedges", 40, function() return planted() >= 12 end)
        T.shot("mate-jeeps-before")
        untilTrue("a jeep in a hedge", 40, function()
            for _, v in ipairs(player.deployedVehicles) do
                for _, t in ipairs(v.tag == "jeep" and player.forest or {}) do
                    if math.abs(t.x - v.x) < 40 and math.abs(t.y - v.y) < 60 then return true end
                end
            end
        end)
        T.shot("mate-jeeps-driving")
        untilTrue("the host leaves", 60, function() return net.role ~= "client" end)
    end
end

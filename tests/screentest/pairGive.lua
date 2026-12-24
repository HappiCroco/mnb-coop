-- two real games: the teammate gives his men to the host, one by one, with the right click.
-- (Run like pairItems.lua: STEPS=givehost and STEPS=givejoin; SIDE=german with german-side in MODS.)
local PORT = 47985
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, squad = M.net, M.battle, M.squad
    T.ORDER[1], T.ORDER[2] = "givehost", "givejoin"
    local ITEMS = { "molotov", "lootFaust", "HEMine", "leuchtPistole", "improvedFaust", "lootNet", "boysRifle", "pz39",
        "observationKit", "alarmKit", "shrek", "fliegerfaust", "detector", "medicBag", "toolBox", "camo", "shovel", "bangalore",
        "extinguisher", "lootSmoke", "blendkorper", "atGrenade", "contactFrag", "actionableIntel", "lootFrag" }

    local function mine(seat)
        local out = {}
        for _, t in ipairs(player.deployedTroops) do
            if t.playerControlled == 1 and t.dead == 0 and squad.ownerOf(t) == seat then out[#out + 1] = t end
        end
        return out
    end
    local function kit(t)
        local has = {}
        for _, k in ipairs(ITEMS) do if (tonumber(t[k]) or 0) > 0 then has[#has + 1] = k end end
        return table.concat(has, "+")
    end

    function T.STEPS.givehost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        seconds(1)
        if os.getenv("SIDE") == "german" then
            T.clickOn("coopSide_german")
            T.rested()
        end
        T.clickOn("coopTab_classic")
        T.rested()
        T.clickOn("mnb2SubDeploy1")
        T.rested()
        untilTrue("READY", 20, function() return net.readyToStart() end)
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 15, function() return player.gameState == 0 end)
        seconds(2)
        for i = #player.deployedTroops, 1, -1 do -- (nobody to shoot them meanwhile)
            if player.deployedTroops[i].faction == "axis" then table.remove(player.deployedTroops, i) end
        end
        local before = #mine(2)
        T.say("side " .. tostring(player.gsSide) .. ", his men " .. before .. ", mine " .. #mine(1))
        untilTrue("all his men are mine", 60, function() return #mine(2) == 0 end)
        untilTrue("he leaves", 60, function() return net.playerCount() == 1 end)
        net.leave()
        seconds(1)
    end

    function T.STEPS.givejoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        -- (his own co-op campaign stays open behind these tabs, also through the host's Classic battle: up to 1.15.1
        -- the give menu then never opened for him)
        T.rested()
        T.clickOn("coopTab_" .. (os.getenv("TAB") or "career"))
        T.rested()
        check(M.campaign.active, "my own co-op campaign is open")
        untilTrue("the ready room", 40, function() return T.find("coopRoomReady") ~= nil end)
        T.clickOn("coopRoomReady")
        untilTrue("watching", 30, function() return battle.viewing end)
        seconds(4)
        local function click(wx, wy, button)
            local x, y = wx - player.screenx, wy - (player.screeny or 0)
            T.move(x, y)
            T.frames(2)
            love.mousepressed(x, y, button or 1)
            T.frames(3)
            love.mousereleased(x, y, button or 1)
            T.frames(2)
        end
        local men = mine(2)
        check(#men > 0, "I have men: " .. #men)
        if os.getenv("TREE") then -- (a tree over one of my men, on this screen only: German Side fades it over him)
            player.forest[#player.forest + 1] = { type = 1, x = men[2].x + 60, y = men[2].y, size = 10, rotation = 1, radius = 60 }
        end
        T.shot("give-before")
        for n, t in ipairs(men) do
            T.say(("man %d %s at %d,%d carries %s; targets %s"):format(n, tostring(t.name), t.x, t.y, kit(t), tostring(net.seats[1] and net.seats[1].name)))
            local picked = n % 2 == 1 -- (every other one picked first, as a player does)
            if picked and not t.selected then click(t.x, t.y) end
            click(t.x, t.y, 2)
            if check(squad.give ~= nil, "man " .. n .. (picked and ", picked" or "") .. ": the give menu") then
                T.shot("give-" .. n)
                local g = squad.give
                click(g.x + 30 + player.screenx, g.y + 24 + 10 + (player.screeny or 0))
                untilTrue("he is the host's on my screen", 5, function() return squad.ownerOf(t) == 1 end)
            end
            love.keypressed("backspace", "backspace", false)
            seconds(0.5)
        end
        net.leave()
        seconds(1)
    end
end

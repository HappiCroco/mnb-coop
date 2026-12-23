-- two real games: the teammate drives a jeep and uses items on their own man
local PORT = 47990
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, squad, lobby = M.net, M.battle, M.squad, M.lobby
    T.ORDER[1], T.ORDER[2] = "pairhost", "pairjoin"
    local KIT = { "camo", "medicBag", "shovel", "lootNet" }

    function T.STEPS.pairhost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        seconds(1)
        T.clickOn("coopTab_classic")
        T.rested()
        T.clickOn("mnb2SubDeploy1")
        T.rested()
        untilTrue("READY", 20, function() return net.readyToStart() end)
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 15, function() return player.gameState == 0 end)
        seconds(3)
        T.say("men: " .. #player.deployedTroops .. ", tp " .. tostring(player.tp))
        local hers
        for _, t in ipairs(player.deployedTroops) do if squad.ownerOf(t) == 2 then hers = hers or t end end
        for _, k in ipairs({ "molotov", "lootFaust", "HEMine", "toolBox", "lootFrag", "lootSmoke", "shovel", "medicBag", "camo", "lootNet" }) do hers[k] = 0 end
        hers.flagged = 0
        local before = #player.deployedVehicles
        spawnJeep()
        local jeep = player.deployedVehicles[before + 1]
        T.say("jeep at " .. math.floor(jeep.x) .. "," .. math.floor(jeep.y) .. " going to " .. math.floor(jeep.targetx))
        for i = #player.deployedTroops, 1, -1 do -- (the map's Germans would shoot him meanwhile)
            if player.deployedTroops[i].faction == "axis" then table.remove(player.deployedTroops, i) end
        end
        for _, k in ipairs(KIT) do
            hers[k] = 1
            hers.health = k == "medicBag" and 40 or hers.maxHealth or 100
            if k == "shovel" then hers.stealth = 0 end
            local spent = function()
                hers.flagged = 0 -- (seen by a German of the map, he may not put up a net)
                return hers[k] == 0
            end
            if k == "medicBag" then
                untilTrue("medicBag used on her man", 25, function() return hers.medicBag == 0 end)
            else
                untilTrue(k .. " used by the teammate", 25, spent)
            end
            hers[k] = 0
            seconds(1)
        end
        local from = jeep.targetx
        untilTrue("the teammate drives the jeep", 30, function() return math.abs(jeep.targetx - from) > 100 and math.abs(jeep.targety - 420) < 3 end)
        local to = jeep.targetx
        untilTrue("it gets there", 20, function() return math.abs(jeep.x - to) < 60 end)
        T.shot("host-end")
        seconds(3)
        net.leave()
        seconds(1)
    end

    function T.STEPS.pairjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 30, function() return T.find("coopRoomReady") ~= nil end)
        T.clickOn("coopRoomReady")
        untilTrue("watching", 30, function() return battle.viewing end)
        seconds(4)
        local function click(wx, wy, button)
            local x, y = wx - player.screenx, wy - (player.screeny or 0)
            T.move(x, y)
            T.frames(2)
            love.mousepressed(x, y, button or 1)
            T.frames(2)
            love.mousereleased(x, y, button or 1)
            T.frames(2)
        end
        local function hers()
            for _, t in ipairs(player.deployedTroops) do if squad.ownerOf(t) == 2 then return t end end
        end
        for _, k in ipairs(KIT) do
            untilTrue("I carry " .. k, 30, function() local t = hers() return t and (tonumber(t[k]) or 0) > 0 end)
            seconds(0.5)
            local t = hers()
            if not t.selected then click(t.x, t.y) end
            check(hers().selected, "my man is selected")
            click(hers().x, hers().y, 2)
            check(squad.give == nil, k .. ": no give menu")
            if k == "medicBag" then
                untilTrue("the bag's aim", 5, function() return (tonumber(mousePrompt) or 0) == 80 end)
                click(hers().x, hers().y)
            end
            if k == "shovel" then seconds(1) T.shot("dug") end
            untilTrue(k .. " is gone here too", 15, function() return (tonumber(hers()[k]) or 0) == 0 end)
        end
        love.keypressed("backspace", "backspace", false)
        T.frames(3)
        click(hers().x, hers().y, 2)
        check(squad.give ~= nil, "nobody selected: the give menu opens as before")
        T.shot("give-menu")
        T.frames(2)
        click(player.screenx + 1000, 600)
        check(squad.give == nil, "and closes")
        local jeep
        for _, v in ipairs(player.deployedVehicles) do if v.tag == "jeep" then jeep = v end end
        check(jeep, "the jeep is here")
        seconds(1)
        click(jeep.x + 5, jeep.y + 5)
        check(jeep.selected, "my click selects the jeep")
        local to = jeep.x + 350
        T.say("jeep at " .. math.floor(jeep.x) .. ", sent to " .. math.floor(to))
        click(to, 420)
        seconds(1)
        T.shot("driving")
        untilTrue("the jeep gets there on my screen", 20, function() return math.abs(jeep.x - to) < 80 end)
        untilTrue("the host leaves", 30, function() return net.role ~= "client" end)
    end
end

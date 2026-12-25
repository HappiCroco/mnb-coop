-- two real games: the team panel on both windows, with L and beside each one's menu (coop_score.lua).
-- (Run like pairItems.lua: STEPS=scorehost and STEPS=scorejoin.)
local PORT = 47984
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, squad, score = M.net, M.battle, M.squad, M.score
    T.ORDER[1], T.ORDER[2] = "scorehost", "scorejoin"
    local function row(seat) for _, r in ipairs(score.rows) do if r[1] == seat then return r end end end
    local function key(k) love.keypressed(k, k, false) T.frames(3) love.keyreleased(k, k) end

    function T.STEPS.scorehost()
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
        seconds(2)
        for i = #player.deployedTroops, 1, -1 do
            if player.deployedTroops[i].faction == "axis" then table.remove(player.deployedTroops, i) end
        end
        -- three kills for him, one of them a real grenade; one for me
        local his, my
        for _, t in ipairs(player.deployedTroops) do
            if squad.ownerOf(t) == 2 then his = his or t elseif squad.ownerOf(t) == 1 then my = my or t end
        end
        local function foe(x)
            spawnAxisTroops(x, 300, "")
            local t = player.deployedTroops[#player.deployedTroops]
            t.health, t.x, t.y, t.targetx, t.targety = 50, x, 300, x, 300
            return t
        end
        for k = 1, 2 do createExplosion("faustExplosion", foe(3000 + k * 500).x, 300, his) end
        createExplosion("faustExplosion", foe(5000).x, 300, my)
        local last = foe(6000)
        fragBlast(last.x, last.y, nil, CampaignMemorial.grenade(his, last.x, last.y))
        untilTrue("3 kills his, 1 mine", 10, function() return row(2) and row(2)[2] == 3 and row(1)[2] == 1 end)
        T.say(("his row: %s, mine: %s"):format(row(2) and row(2)[2] or "-", row(1) and row(1)[2] or "-"))
        check(row(1)[5] and row(2)[5] and row(2)[6], "TP and ping in it")
        key("l")
        T.shot("score-host-L")
        key("l")
        check(not score.visible(), "closed again")
        seconds(9) -- (his own pictures first)
        key("escape")
        if pause ~= 1 then key("space") end
        seconds(1)
        check(pause == 1 and score.visible(), "beside my pause menu")
        T.shot("score-host-pause")
        T.clickOn("pause_settings")
        T.frames(5)
        check(not score.visible(), "not over the options")
        seconds(4)
        net.leave()
        seconds(1)
    end

    function T.STEPS.scorejoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the ready room", 40, function() return T.find("coopRoomReady") ~= nil end)
        T.clickOn("coopRoomReady")
        untilTrue("watching", 30, function() return battle.viewing end)
        untilTrue("my three kills here too", 25, function() return row(2) and row(2)[2] == 3 and row(1)[2] == 1 end)
        key("l")
        check(score.visible(), "L opens it here")
        T.shot("score-mate-L")
        key("l")
        key("escape")
        if not battle.menuOpen then key("space") end
        check(battle.menuOpen and score.visible(), "beside my Esc menu")
        T.shot("score-mate-menu")
        battle.openMenu(false)
        untilTrue("the host pauses", 30, function() return battle.hostIsPaused() end)
        check(score.visible(), "and while he pauses")
        T.shot("score-mate-paused")
        seconds(6) -- (the host's own pictures: alone he has no team to show)
        net.leave()
        seconds(1)
    end
end

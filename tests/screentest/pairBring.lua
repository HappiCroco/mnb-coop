-- two real games: the teammate marks command abilities on the Career page with the right button (coop_bring.lua), finds them in the row in
-- the host's battle and uses them with the mouse, and they are used up on the teammate's own save, not the host's.
-- (Run like pairHq.lua: STEPS=brhost and STEPS=brjoin. The American campaign's clocks: tests/gametest.)
local PORT = 47976
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, campaign, lobby, bring = M.net, M.battle, M.campaign, M.lobby, M.bring
    T.ORDER[1], T.ORDER[2] = "brhost", "brjoin"

    local function give(slot, id, rarity, timer)
        local s = player.skill[slot]
        s.id, s.name, s.rarity, s.use, s.timer = id, _G["skillText_" .. id], rarity, 0, timer or 0
    end
    local function rightClick(x, y)
        T.move(x, y)
        love.mousepressed(x, y, 2, false, 1)
        T.frames(2)
        love.mousereleased(x, y, 2, false, 1)
        T.frames(6)
    end

    function T.STEPS.brhost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        T.clickOn("coopSide_german")
        T.rested()
        T.clickOn("coopTab_campaign")
        T.rested()
        give(1, 5, 1)
        give(2, 8, 1)
        untilTrue("what the teammate brings", 60, function() local fr = campaign.friendRosters[2] return fr and fr.bring and #fr.bring == 3 and fr.bring[3].slot == 7 end)
        seconds(2)
        T.clickOn("coopWarTake1")
        untilTrue("READY", 40, function() return net.allReady() end)
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 20, function() return player.gameState == 0 end)
        local used = false
        local t0 = love.timer.getTime()
        while love.timer.getTime() - t0 < 60 and net.playerCount() == 2 do
            for i = #player.deployedTroops, 1, -1 do
                local d = player.deployedTroops[i]
                if d.faction == "axis" and d.x < 2500 then table.remove(player.deployedTroops, i)
                elseif d.faction == "allied" and d.playerControlled == 1 then d.health, d.pinned = d.maxHealth, 0 end
            end
            local b = player.coopBrought and player.coopBrought["2"]
            used = used or b and b.skill[1].timer > 0 and b.skill[2].timer > 0
            T.frames(1)
        end
        check(used, "the teammate used two of their own")
        check(player.skill[1].timer <= 0 and player.skill[2].timer <= 0 and player.skill[1].id == 5, "and none of mine: " .. player.skill[1].timer .. ", " .. player.skill[2].timer)
        T.shot("bring-host")
        net.leave()
        seconds(1)
    end

    function T.STEPS.brjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the host's switch", 30, function() return lobby.side() == "german" end)
        T.rested()
        T.clickOn("coopTab_career")
        T.rested()
        give(1, 10, 1) give(2, 8, 2) give(4, 9, 1) give(6, 5, 3) give(7, 7, 1)
        T.frames(6)
        local function slot(i) local b = T.find("menu_skill" .. i) return b.X + 36, b.Y + 30 end
        rightClick(slot(1))
        check(not player.skill[1].coopBring, "one for the briefing stays at home")
        for _, i in ipairs({ 2, 4, 6 }) do rightClick(slot(i)) end
        check(bring.count(player) == 3, "three are marked")
        T.shot("bring-career")
        rightClick(slot(7))
        check(bring.count(player) == 3 and not player.skill[7].coopBring, "a fourth is one too many")
        rightClick(slot(6))
        check(bring.count(player) == 2 and not player.skill[6].coopBring, "a second right click leaves it at home")
        rightClick(slot(7))
        check(player.skill[7].coopBring and player.skill[2].id == 8, "another instead; a right click gives nothing back")
        T.move(640, 690)
        T.shot("bring-career-3")
        untilTrue("the ready room", 60, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.clickOn("coopRoomReady")
        untilTrue("watching", 40, function() return battle.viewing end)
        seconds(4)
        local own = campaign.profile
        local b = player.coopBrought and player.coopBrought["2"]
        if not check(b and #b.skill == 3, "mine are in the battle") then return end
        T.shot("bring-row")
        local function button(i) for _, h in ipairs(M.squad.hudButtons) do if h.label == "playerSkill_" .. i then return h end end end
        local n = 0
        for _, h in ipairs(M.squad.hudButtons) do if h.label:find("^playerSkill_") then n = n + 1 end end
        check(n == 5, "three of mine and two of the war's in my row: " .. n)
        local function press(i)
            local h = button(i)
            if not check(h, "a button for my number " .. i) then return end
            T.move(h.X - player.screenx + 20, h.Y - player.screeny + 20)
            T.frames(4)
            T.press() T.release()
        end
        press(1)
        untilTrue("the first is used", 6, function() return b.skill[1].timer > 0 or (player.coopBrought["2"].skill[1].timer or 0) > 0 end)
        T.frames(6)
        check(own.skill[2].timer > 0, "on my own save too: " .. tostring(own.skill[2].timer))
        press(2)
        untilTrue("the second waits for its spot", 6, function() return (tonumber(mousePrompt) or 0) > 0 end)
        T.move(900, 300)
        T.press() T.release()
        untilTrue("and is fired", 6, function() return (player.coopBrought["2"].skill[2].timer or 0) > 0 end)
        T.move(640, 300)
        seconds(3)
        T.shot("bring-used")
        check(own.skill[4].timer > 0 and own.skill[7].timer == 0, "used up on my save, the third isn't")
        local left = own.skill[2].timer
        net.leave()
        untilTrue("out of the battle", 10, function() return not battle.viewing end)
        seconds(1)
        local now = own.skill -- (the lobby is back on this player's own side: campaign.profile may be the other career by now)
        check(now[2].timer > 0 and now[4].timer > 0 and math.abs(now[2].timer - left) < 60, "and they stay used when I leave: " .. tostring(now[2].timer))
    end
end

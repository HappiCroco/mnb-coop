-- two real games with German Side: the teammate (Volkssturm, with a tent of their own) sends a man into the HQ, right clicks it, picks a call from the
-- icons over it and clicks its spot; the host makes the call. Everything with the mouse, on the teammate's own window.
-- (Run like pairGerman.lua: STEPS=hqhost and STEPS=hqjoin, MODS with german-side. HQ_UNIT: the teammate's unit, "volks" by itself.)
local PORT = 47977
local UNIT = os.getenv("HQ_UNIT") or "volks"
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, campaign, lobby = M.net, M.battle, M.campaign, M.lobby
    T.ORDER[1], T.ORDER[2] = "hqhost", "hqjoin"

    local function join(unit)
        T.clickOn("coopTab_unit")
        T.rested()
        T.clickOn("coopUnitPick_" .. unit)
        T.rested()
        T.clickOn("coopUnitJoin")
        T.rested()
        check(campaign.unit() == unit, "joined " .. unit)
    end
    local function tentOf(x) -- the tent nearest to x
        local best
        for _, b in ipairs(player.buildings) do if b.name == "tent" and (not best or math.abs(b.x - x) < math.abs(best.x - x)) then best = b end end
        return best
    end
    local function rightClick(x, y)
        T.move(x, y)
        love.mousepressed(x, y, 2, false, 1)
        T.frames(2)
        love.mousereleased(x, y, 2, false, 1)
        T.frames(6)
    end

    function T.STEPS.hqhost()
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        T.clickOn("coopSide_german")
        T.rested()
        join("wehr")
        T.clickOn("coopTab_campaign")
        T.rested()
        untilTrue("the teammate's unit", 40, function()
            local fr = campaign.friendRosters[2]
            return fr and fr.soldiers[1] and fr.soldiers[1].soldier.gsGroup == UNIT
        end)
        T.clickOn("coopWarTake1")
        untilTrue("READY", 30, function() return net.allReady() end)
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 20, function() return player.gameState == 0 end)
        if not tentOf(0) then germanSide.war.tent(700, 300) end -- (a unit without a tent of its own finds one)
        local called, through = nil, nil
        local t0 = love.timer.getTime()
        while love.timer.getTime() - t0 < 75 and net.playerCount() == 2 do
            for i = #player.deployedTroops, 1, -1 do -- (nobody disturbs them)
                local d = player.deployedTroops[i]
                if d.faction == "axis" and d.x < 2500 then table.remove(player.deployedTroops, i)
                elseif d.faction == "allied" and d.playerControlled == 1 then d.health, d.pinned = d.maxHealth, 0 end
                if d.coopSeat == 2 and d.gsHqCall then called = called or d.gsHqCall end
            end
            local s = player.gsSeats and player.gsSeats["2"]
            if s and type(s.m.hqCalls) == "table" and next(s.m.hqCalls) then through = through or next(s.m.hqCalls) end
            T.frames(1)
        end
        print("HQ the host heard the call " .. tostring(called) .. ", through: " .. tostring(through))
        check(called or through, "the teammate's man made a call")
        check(through, "and it got through")
        net.leave()
        seconds(1)
    end

    function T.STEPS.hqjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        untilTrue("the host's switch", 30, function() return lobby.side() == "german" end)
        T.rested()
        join(UNIT)
        untilTrue("the ready room", 40, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.clickOn("coopRoomReady")
        untilTrue("watching", 30, function() return battle.viewing end)
        seconds(4)
        local H, mine = germanSide.hqCalls, nil
        for _, d in ipairs(player.deployedTroops) do if d.coopSeat == 2 and not d.gsSchmidt then mine = mine or d end end
        if not check(mine, "a man of mine") then return end
        local tent = tentOf(mine.x)
        if not check(tent, "a tent on the field") then return end
        -- the camera onto the tent
        player.screenx = math.max(0, tent.x - 500)
        player.masterScreenx = player.screenx
        T.frames(10)
        local function at() return tent.x - player.screenx, tent.y - player.screeny end
        local x, y = at()
        -- him into the tent: selected, and a click
        for _, d in ipairs(player.deployedTroops) do d.selected = d == mine end
        net.sendToHost({ t = "move", ids = { mine.id }, x = tent.x, y = tent.y, keys = {} })
        mine.selected = false
        for _ = 1, 25 do
            seconds(1)
            if math.abs(mine.x - tent.x) + math.abs(mine.y - tent.y) < 30 then break end
        end
        print(("HQ my man %d,%d the tent %d,%d"):format(mine.x, mine.y, tent.x, tent.y))
        -- the mouse has been over the portraits, as anybody's has: until 2026-12-29 no right click opened a tent after that
        for px = 80, 500, 20 do T.move(px, 690) end
        T.frames(6)
        T.move(at())
        T.frames(6)
        T.shot("hq-hint")
        -- beside the man in it: a click on him is his own menu
        rightClick(x + 34, y - 26)
        print("HQ open: " .. tostring(H.open ~= nil) .. " doctrine in co-op: " .. tostring(germanSide.doctrine.coop()) .. " prompt " .. tostring(mousePrompt) .. " icon " .. tostring(mouseOverIconId))
        check(H.open ~= nil, "a right click opens the tent's list")
        T.shot("hq-open")
        if not H.open then return end
        local ctx = germanSide.doctrine.ui(function() return { H.words(1, H.open) } end)
        print("HQ the first: " .. tostring(ctx[1]))
        local rx, ry, rw, rh = germanSide.doctrine.ui(function() return H.row(1) end)
        T.move(rx + rw / 2, ry + rh / 2)
        T.frames(6)
        T.shot("hq-over-icon")
        T.press() T.release()
        untilTrue("his order waits for its spot", 6, function() return (tonumber(mousePrompt) or 0) > 0 end)
        T.shot("hq-prompt")
        T.move(900, 420)
        T.press() T.release()
        untilTrue("he is on the line", 6, function() return (tonumber(mine.callID) or 0) > 0 or (tonumber(mousePrompt) or 0) == 0 end)
        seconds(3)
        T.shot("hq-calling")
        untilTrue("it is through", 45, function() return germanSide.doctrine.ui(function() return H.wait(1) end) > 0 end)
        T.shot("hq-through")
        seconds(2)
        net.leave()
        seconds(1)
    end
end

-- two real games: men of both players fall in a campaign mission, and the teammate reads the letters home on the report
-- and on his own memorial.   STEPS=lethost / STEPS=letjoin (see pairItems.lua); SIDE=german with german-side in MODS.
local PORT = 47975
return function(T)
    local M, check, seconds, untilTrue = T.coop, T.check, T.seconds, T.untilTrue
    local net, battle, campaign, letters = M.net, M.battle, M.campaign, package.loaded["includes/mods/mnb_coop/coop_letters"]
    T.ORDER[1], T.ORDER[2] = "lethost", "letjoin"
    local german = os.getenv("SIDE") == "german"
    local pre = german and "ger-" or "us-"
    if german then PORT = PORT + 1 end
    local function say(...) io.stdout:write("  " .. string.format(...) .. "\n") end
    local function flat(text) return (tostring(text):gsub("\n+", " / ")) end

    -- UNITS=1 (German): the host joins the Brandenburgers, the teammate the SS (their letters are not like the others')
    local function join(unit)
        if not (german and os.getenv("UNITS")) then return end
        T.clickOn("coopTab_unit")
        T.rested()
        T.clickOn("coopUnitPick_" .. unit)
        T.rested()
        T.clickOn("coopUnitJoin")
        T.rested()
        check(campaign.unit() == unit, "joined " .. unit)
    end

    local function mine(seat)
        local out = {}
        for _, t in ipairs(player.deployedTroops) do
            if t.playerControlled == 1 and t.dead == 0 and t.coopSeat == seat then out[#out + 1] = t end
        end
        return out
    end

    function T.STEPS.lethost()
        for name in pairs(_G) do -- (no Steam here to count a win)
            if type(name) == "string" and name:match("^steam_") then _G[name] = function() end end
        end
        T.toLobby()
        check(net.hostGame(PORT, false), "hosting")
        untilTrue("the teammate", 60, function() return net.playerCount() == 2 end)
        if german then T.clickOn("coopSide_german") T.rested() end
        join("brand")
        T.clickOn("coopTab_campaign")
        T.rested()
        seconds(os.getenv("UNITS") and 8 or 4) -- (the teammate's roster, and his unit)
        T.clickOn(german and "coopWarTake1" or "coopDeploy")
        T.rested()
        untilTrue("READY", 30, function() return net.allReady() end)
        T.clickOn("coopRoomStart")
        untilTrue("the battle", 20, function() return player.gameState == 0 end)
        if not german then -- (Omaha: ashore first)
            untilTrue("Troops ready?", 60, function() return player.beachFade == -7 end)
            untilTrue("its button", 20, function() return T.find("diffSelect6") ~= nil end)
            seconds(1)
            T.clickOn("diffSelect6")
            seconds(1)
            for _, t in ipairs(player.deployedTroops) do
                if t.playerControlled == 1 then t.x, t.targetx = t.x + 260, t.x + 260 end
            end
            untilTrue("ashore", 90, function() return player.landed == 1 end)
        end
        seconds(2)
        local shooter
        for i = #player.deployedTroops, 1, -1 do -- (nobody else falls)
            local t = player.deployedTroops[i]
            if t.faction == "axis" then shooter = shooter or t table.remove(player.deployedTroops, i) end
        end
        shooter = shooter or { faction = "axis", tag = "wehr", name = "Wehrmacht soldier", spec = "", id = 99, weapon = { tag = "m1" } } -- (some missions start without)
        local his, own = mine(2), mine(1)
        check(#his >= 3 and #own >= 2, #his .. " of his, " .. #own .. " of mine")
        local function falls(t, how)
            if how == "shot" then
                shooter.x, shooter.y = t.x + 300, t.y
                t.health = 0
                CampaignMemorial.hit(t, "shot", shooter)
                death(t, shooter.id)
            else
                t.health = 5
                CampaignMemorial.hit(t, "shot", shooter)
                t.health = 0
                death(t, nil, "bleed")
            end
        end
        falls(his[1], "shot")
        falls(own[1], "shot")
        falls(his[2], "bleed")
        seconds(3)
        for _, g in ipairs(player.cimetery) do say("fell: %s of seat %s, letter %d bytes, mission %s", g.name, tostring(g.coopSeat), #(g.letterHome or ""), tostring(g.letterMission)) end
        for _, t in ipairs(player.deployedTroops) do
            if t.playerControlled == 1 and t.dead == 0 then t.x, t.targetx, t.health = player.endLine + 90, player.endLine + 90, 100 end
        end
        untilTrue("over", 40, function() return player.gameState ~= 0 end)
        seconds(2)
        check(menuPage == 4 or menuPage == 5, "the report: page " .. tostring(menuPage))
        T.shot(pre .. "report-host")
        for i, g in ipairs(player.cimetery) do say("host %d %s: %d bytes: ...%s", i, g.name, #(g.letterHome or ""), flat(g.letterHome):sub(-160)) end
        untilTrue("he leaves", 120, function() return net.playerCount() == 1 end)
        net.leave()
        seconds(1)
    end

    function T.STEPS.letjoin()
        T.toLobby()
        seconds(2)
        net.join("127.0.0.1:" .. PORT)
        untilTrue("in the lobby", 60, function() return net.role == "client" end)
        if german and os.getenv("UNITS") then
            untilTrue("the Germans", 30, function() return M.lobby.side() == "german" end)
            T.rested()
            join("ss")
        end
        untilTrue("the ready room", 60, function() return T.find("coopRoomReady") ~= nil end)
        T.rested()
        T.clickOn("coopRoomReady")
        untilTrue("watching", 40, function() return battle.viewing end)
        untilTrue("the report", 180, function() return battle.inDebrief() or net.role ~= "client" end)
        if not check(battle.inDebrief(), "the host is still there") then return end
        seconds(3)
        T.move(640, 640)
        T.shot(pre .. "report-mate")
        local n = CampaignMemorial.missionCount()
        check(n == 3, "three letters home on the report: " .. n)
        T.click(640, 700)
        if check(letters.reading(), "a click opens them") then
            T.shot(pre .. "letter-1")
            seconds(1)
            check(letters.reading(), "and it stays open")
            love.keypressed("left", "left", false)
            T.frames(3)
            check(letters.reading(), "the arrow turns to the next")
            T.shot(pre .. "letter-2")
            love.keypressed("escape", "escape", false)
            T.frames(3)
            check(not letters.reading() and not battle.menuOpen, "Esc closes the letter, not opening the menu")
            T.click(640, 700)
            check(letters.reading(), "open again")
            T.rested()
            T.click(640, 300)
            check(not letters.reading(), "a click closes it")
        end
        T.rested()
        T.click(62, 701) -- BACK, my own way out of the report
        untilTrue("back in the lobby", 20, function() return not battle.viewing end)
        T.rested()
        T.clickOn("coopTab_career")
        T.rested()
        T.shot(pre .. "career")
        for i, g in ipairs(player.cimetery) do
            say("mine %d %s: %d bytes, mission %s of %s: ...%s", i, g.name, #(g.letterHome or ""), tostring(g.letterMission), tostring(player.missionCounter), flat(g.letterHome):sub(-160))
        end
        check(#player.cimetery == 2, "my two men on my own memorial, not his: " .. #player.cimetery)
        for _, g in ipairs(player.cimetery) do check(#(g.letterHome or "") > 200, g.name .. "'s whole letter: " .. #(g.letterHome or "")) end
        if german then for _, g in ipairs(player.cimetery) do check(g.gsFell == 1, g.name .. " fell on the war's first day: " .. tostring(g.gsFell)) end end
        for _, b in ipairs(buttons) do say("button %s at %d,%d %dx%d", b.label, b.X, b.Y, b.width, b.height) end
        local open
        for _, b in ipairs(buttons) do if b.label:lower():match("memorial") or b.label:lower():match("cimet") then open = b.label end end
        if check(open ~= nil, "a button to the memorial") then
            T.clickOn(open)
            T.rested()
            check(menuPage == 18, "the memorial: page " .. tostring(menuPage))
            T.shot(pre .. "memorial")
            MemorialView.open(1)
            T.frames(3)
            check(MemorialView.reading(), "my man's letter on his cross")
            T.shot(pre .. "memorial-letter")
            MemorialView.close()
        end
        net.leave()
        seconds(1)
    end
end

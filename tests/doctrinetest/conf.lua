-- The real game with no window, sound or Steam (see main.lua). Its own save folder.
if os.getenv("PROFILE") then -- (where the time goes: PROFILE=1 FIRST=3 LAST=3)
    local P, one, deep, states, exit = require("jit.profile"), {}, {}, {}, os.exit
    P.start("fi2", function(th, n, vm)
        local a, b = P.dumpstack(th, "pF", 1), P.dumpstack(th, "pF < ", 5)
        one[a], deep[b], states[vm] = (one[a] or 0) + n, (deep[b] or 0) + n, (states[vm] or 0) + n
    end)
    os.exit = function(...)
        P.stop()
        for _, t in ipairs({ states, one, deep }) do
            local list, all = {}, 0
            for k, n in pairs(t) do list[#list + 1] = { k, n } all = all + n end
            table.sort(list, function(x, y) return x[2] > y[2] end)
            for i = 1, math.min(18, #list) do io.write(("%5.1f%% %s\n"):format(list[i][2] * 100 / all, list[i][1])) end
            io.write("\n")
        end
        exit(...)
    end
end
function love.conf(t)
    t.identity = "coopDoctrineTest"
    t.window = false
    for _, m in ipairs({ "audio", "sound", "graphics", "window", "joystick", "physics", "video", "touch", "mouse", "keyboard" }) do t.modules[m] = false end
end

-- an error ends it at once, with its message (no error screen waiting for Esc)
function love.errorhandler(msg)
    io.write("ERROR " .. tostring(msg) .. "\n" .. debug.traceback("", 2) .. "\n")
    io.flush()
    os.exit(1)
end

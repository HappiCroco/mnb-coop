-- The real game with no window, sound or Steam (see main.lua). Its own save folder.
function love.conf(t)
    t.identity = "coopMazocoreTest"
    t.window = false
    for _, m in ipairs({ "audio", "sound", "graphics", "window", "joystick", "physics", "video", "touch", "mouse", "keyboard" }) do t.modules[m] = false end
end

-- an error ends it at once, with its message (no error screen waiting for Esc)
function love.errorhandler(msg)
    io.write("ERROR " .. tostring(msg) .. "\n" .. debug.traceback("", 2) .. "\n")
    io.flush()
    os.exit(1)
end

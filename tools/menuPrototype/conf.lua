function love.conf(t)
    t.identity = "coopMenuPrototype"
    t.window.width, t.window.height = 1280, 720
    t.window.title = "Co-op on game 1.0: menu prototype (click around; Esc = back to the start)"
end

-- an error ends it at once, with its message (no error screen waiting for Esc)
function love.errorhandler(msg)
    io.write("ERROR " .. tostring(msg) .. "\n" .. debug.traceback("", 2) .. "\n")
    io.flush()
    os.exit(1)
end

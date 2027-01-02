local Options = {}

function Options.copy(value)
    local copy = {}
    if type(value) == "table" then
        for key, option in pairs(value) do
            copy[key] = option
        end
    end
    return copy
end

return Options

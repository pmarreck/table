local codec = require('table_styled_ir')
local M = {}

local function trim(value) return (value:gsub('^[ \t\n\r\f]+', ''):gsub('[ \t\n\r\f]+$', '')) end

local function decimal(value)
    local base = value:match('^([^eE]+)[eE][+-]?[0-9]+$') or value
    if not base:match('^[+-]?[0-9]+%.?[0-9]*$') and not base:match('^[+-]?%.[0-9]+$') then return nil end
    local number = tonumber(value)
    if not number or number ~= number or math.abs(number) == math.huge then return nil end
    return number
end

local function number(value, percentage_scale)
    local percent = value:sub(-1) == '%'
    local n = decimal(percent and value:sub(1, -2) or value)
    if n and percent then return n * percentage_scale / 100 end
    return n
end

local names
local function named()
    if names then return names end
    names = {}
    for key, color in require('table_html_data').colors:gmatch('(%a+)\t([0-9a-f]+)\n') do
        names[key] = color
    end
    return names
end

local function literal(value)
    local lower = value:lower()
    if lower:sub(1, 1) == '#' then
        local hex = lower:sub(2)
        if (#hex == 4 and hex:sub(-1) == 'f') or (#hex == 8 and hex:sub(-2) == 'ff') then
            return codec.hex(hex:sub(1, #hex == 4 and 3 or 6))
        end
        return codec.hex(hex)
    end
    local method, args = lower:match('^(%a+)%((.*)%)$')
    if not method then return named()[lower] end
    if method ~= 'rgb' and method ~= 'rgba' then return nil end
    local components, alpha = {}, nil
    if args:find(',', 1, true) then
        for part in (args .. ','):gmatch('(.-),') do components[#components + 1] = trim(part) end
        if #components == 4 then alpha = table.remove(components) end
    else
        local rgb, opacity = args:match('^(.-)/(.*)$')
        for part in (rgb or args):gmatch('[^ \t\n\r\f]+') do components[#components + 1] = part end
        if opacity then alpha = trim(opacity) end
    end
    if #components ~= 3 or (alpha and (number(alpha, 1) or -1) < 1) then return nil end
    for i, value_part in ipairs(components) do
        local n = number(value_part, 255)
        if not n then return nil end
        components[i] = math.floor(math.min(255, math.max(0, n)) + .5)
    end
    return string.format('%02x%02x%02x', unpack(components))
end

function M.inline(style, scope)
    local result, priority, parts = {}, {}, {}
    local quote, depth, index = nil, 0, 1
    local function commit()
        local declaration = table.concat(parts)
        parts = {}
        local property, value = declaration:match('^([^:]*):(.*)$')
        property = trim(property or declaration):lower()
        local key = ({ color = 'c', ['background-color'] = 'bgc' })[property]
        if not key then return end
        value = trim(value or '')
        local body, flag = value:match('^(.*)!(.*)$')
        local important = flag and trim(flag):lower() == 'important'
        if important then value = trim(body) end
        local rgb = literal(value)
        if not rgb then error(scope .. ': invalid or unsupported ' .. property .. '; expected an opaque CSS color', 0) end
        if important or not priority[key] then
            result[key] = rgb
            priority[key] = important
        end
    end
    while index <= #style do
        local ch = style:sub(index, index)
        if ch == '\\' then
            parts[#parts + 1] = style:sub(index, index + 1)
            index = index + 2
        elseif not quote and style:sub(index, index + 1) == '/*' then
            local close = style:find('*/', index + 2, true)
            index = close and close + 2 or #style + 1
        else
            if quote then
                if ch == quote then quote = nil end
            elseif ch == '"' or ch == "'" then quote = ch
            elseif ch == '(' then depth = depth + 1
            elseif ch == ')' then depth = math.max(0, depth - 1)
            end
            if ch == ';' and depth == 0 and not quote then commit()
            else parts[#parts + 1] = ch end
            index = index + 1
        end
    end
    commit()
    return result
end

return M

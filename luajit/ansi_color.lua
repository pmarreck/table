local M = {}
local base = { '000000', '800000', '008000', '808000', '000080', '800080', '008080', 'c0c0c0',
    '808080', 'ff0000', '00ff00', 'ffff00', '0000ff', 'ff00ff', '00ffff', 'ffffff' }
local level = { 0, 95, 135, 175, 215, 255 }

local function palette(index)
    if index < 16 then return base[index + 1] end
    if index < 232 then
        local n = index - 16
        return string.format('%02x%02x%02x', level[math.floor(n / 36) + 1], level[math.floor(n / 6) % 6 + 1], level[n % 6 + 1])
    end
    return string.rep(string.format('%02x', 8 + (index - 232) * 10), 3)
end

local function params(value, delim)
    local out = {}
    for s in (value .. delim):gmatch('(.-)' .. delim) do out[#out + 1] = s end
    return out
end

local function byte(value)
    if value and value:match('^[0-9]+$') then
        local n = tonumber(value)
        if n and n <= 255 then return n end
    end
end

local function extended(values, start)
    local mode = values[start]
    if mode == '5' and #values == start + 1 then
        local n = byte(values[start + 1])
        if n then return palette(n) end
    elseif mode == '2' then
        local first = start + 1
        if #values == first + 3 and (values[first] == '' or values[first] == '0') then first = first + 1 end
        if #values == first + 2 then
            local r, g, b = byte(values[first]), byte(values[first + 1]), byte(values[first + 2])
            if r and g and b then return string.format('%02x%02x%02x', r, g, b) end
        end
    end
end

local function apply(state, sequence)
    local values = params(sequence, ';')
    local i = 1
    while i <= #values do
        local param = values[i]
        i = i + 1
        local plain, colon = param:match('^([^:]*):(.*)$')
        local code = (plain or param) == '' and 0 or tonumber(plain or param)
        if code == 38 or code == 48 or code == 58 then
            local error_label = ({ [38] = 'foreground', [48] = 'background', [58] = 'underline' })[code]
            local color
            if colon then
                color = extended(params(colon, ':'), 1)
            else
                local mode = values[i]
                i = i + 1
                if mode and mode:find(':', 1, true) then
                    color = extended(params(mode, ':'), 1)
                elseif mode == '2' then
                    color = extended({ mode, values[i], values[i + 1], values[i + 2] }, 1)
                    i = i + 3
                elseif mode == '5' then
                    color = extended({ mode, values[i] }, 1)
                    i = i + 1
                end
            end
            if not color then error('invalid ANSI ' .. error_label .. ' color', 0) end
            if code == 38 then state.c = color elseif code == 48 then state.bgc = color end
        elseif code and not colon then
            if code == 0 then state.c, state.bgc, state.reverse = nil, nil, false
            elseif code == 7 then state.reverse = true
            elseif code == 27 then state.reverse = false
            elseif code == 39 then state.c = nil
            elseif code == 49 then state.bgc = nil
            elseif code >= 30 and code <= 37 then state.c = palette(code - 30)
            elseif code >= 40 and code <= 47 then state.bgc = palette(code - 40)
            elseif code >= 90 and code <= 97 then state.c = palette(code - 82)
            elseif code >= 100 and code <= 107 then state.bgc = palette(code - 92)
            end
        end
    end
end

function M.scan(input, ansi)
    local output, events, state, length, index = {}, {}, {}, 0, 1
    local previous_c, previous_bgc
    while true do
        local mark = input:find('\27', index, true)
        local text = input:sub(index, mark and mark - 1 or #input)
        output[#output + 1] = text
        length = length + #text
        if not mark then break end
        local sequence, finish = input:match('^%[([0-9;:]*)m()', mark + 1)
        if not ansi or not sequence or #sequence > 128 then error('unsupported terminal escape', 0) end
        apply(state, sequence)
        local c, bgc = state.c, state.bgc
        if state.reverse then c, bgc = bgc, c end
        if c ~= previous_c or bgc ~= previous_bgc then
            local event = { offset = length + 1, c = c, bgc = bgc }
            if events[#events] and events[#events].offset == event.offset then events[#events] = event
            else events[#events + 1] = event end
            previous_c, previous_bgc = c, bgc
        end
        index = finish
    end
    return table.concat(output), events
end

function M.cell(events, field, offset)
    local start, finish = field:find('[^ ].*[^ ]')
    if not start then start = field:find('[^ ]'); finish = start end
    local first = offset + (start or 1) - 1
    local last = offset + (finish or #field) - 1
    local low, high = 1, #events + 1
    while low < high do
        local middle = math.floor((low + high) / 2)
        if events[middle].offset <= first then low = middle + 1 else high = middle end
    end
    local active = events[low - 1] or {}
    local mixed = false
    for i = low, #events do
        local event = events[i]
        if event.offset > last then break end
        if event.c ~= active.c or event.bgc ~= active.bgc then mixed = true; break end
    end
    return { c = active.c, bgc = active.bgc }, mixed
end

local function color_escape(mode, hex)
    if not hex then return '' end
    return string.format('\27[%d;2;%d;%d;%dm', mode, tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16))
end

function M.paint(value, output, prefix)
    if #value.rows == 0 then return nil end
    local lines = {}
    for line in output:gmatch('([^\n]*)\n') do lines[#lines + 1] = line end
    if #lines ~= #value.rows + 2 + (value.header and 1 or 0) then return nil end
    local top, widths = lines[1], {}
    local index, horizontal, width = 1, nil, 0
    while index <= #top do
        local consumed = prefix(top, index, 1)
        if consumed < 1 then return nil end
        local glyph = top:sub(index, index + consumed - 1)
        if index > 1 then
            horizontal = horizontal or glyph
            if glyph == horizontal then width = width + 1
            else widths[#widths + 1], width = width, 0 end
        end
        index = index + consumed
    end
    if width ~= 0 or #widths ~= #value.rows[1] then return nil end
    for _, n in ipairs(widths) do if n < 3 then return nil end end
    local group, table_meta = {}, value.metadata or {}
    for r = 1, #value.rows do
        if r == 2 and value.header then group = {} end
        group = (value.groups or {})[r] or group
        local record = (value.record_meta or {})[r] or {}
        local cell_meta = (value.cell_meta or {})[r] or {}
        local n = r + 1 + (value.header and r > 1 and 1 or 0)
        local line = lines[n]
        local consumed = prefix(line, 1, 1)
        if consumed < 1 then return nil end
        local separator = line:sub(1, consumed)
        local parts, offset = { separator }, consumed + 1
        for col, columns in ipairs(widths) do
            local length = prefix(line, offset, columns)
            if length < 1 or line:sub(offset + length, offset + length + #separator - 1) ~= separator then return nil end
            local cell = cell_meta[col] or {}
            local c = cell.c or record.c or group.c or table_meta.c
            local bgc = cell.bgc or record.bgc or group.bgc or table_meta.bgc
            parts[#parts + 1] = color_escape(38, c) .. color_escape(48, bgc) .. line:sub(offset, offset + length - 1)
                .. ((c or bgc) and '\27[0m' or '') .. separator
            offset = offset + length + #separator
        end
        if offset ~= #line + 1 then return nil end
        lines[n] = table.concat(parts)
    end
    return table.concat(lines, '\n') .. '\n'
end

return M

-- T2 represents file, group, record and field scopes with prefix markers.
local M = {}
local FS, GS, RS, US = '\28', '\29', '\30', '\31'
local open, close = '\27[', '\27]'
local escape_codes = { e = '\27', f = FS, g = GS, r = RS, u = US }
local escapes = { ['\27'] = '\27e', [FS] = '\27f', [GS] = '\27g', [RS] = '\27r', [US] = '\27u' }

local function fail(message) error(message, 0) end
local function escaped(text) return (text:gsub('[\27-\31]', escapes)) end

function M.hex(value)
    if not value:match('^[0-9a-fA-F]+$') then return nil end
    local hex = value:lower()
    if #hex == 3 then return (hex:gsub('.', function(ch) return ch .. ch end)) end
    if #hex == 6 then return hex end
end

function M.empty()
    return { rows = {}, header = false, metadata = {}, groups = {}, record_meta = {}, cell_meta = {} }
end

function M.decode(wire, utf8)
    if wire:sub(1, 3) ~= FS .. 'T2' then fail('invalid intermediate signature') end
    local index = 4
    local result = M.empty()

    local function take(prefix)
        if wire:sub(index, index + #prefix - 1) ~= prefix then return false end
        index = index + #prefix
        return true
    end

    local function text(scope, in_metadata)
        local chunks = {}
        while index <= #wire do
            local mark = wire:find('[\27-\31]', index)
            if not mark then
                chunks[#chunks + 1] = wire:sub(index)
                index = #wire + 1
                break
            end
            chunks[#chunks + 1] = wire:sub(index, mark - 1)
            index = mark
            if wire:sub(mark, mark) ~= '\27' or (in_metadata and wire:sub(mark, mark + 1) == close) then break end
            local code = wire:sub(mark + 1, mark + 1)
            if code == '' then fail(scope .. ': incomplete escape') end
            local decoded = escape_codes[code]
            if not decoded then fail(scope .. ': invalid escape') end
            chunks[#chunks + 1] = decoded
            index = mark + 2
        end
        local value = table.concat(chunks)
        if not utf8(value) then fail(scope .. ': invalid UTF-8 field') end
        return value
    end

    local function metadata(scope)
        local meta = {}
        if not take(open) or take(close) then return meta end
        while true do
            local key = text(scope, true)
            if not key:match('^[a-z][a-z0-9._-]*$') or not take(US) then
                fail(scope .. ': expected IR metadata key and value separator')
            end
            local value = text(scope, true)
            if meta[key] ~= nil then fail(scope .. ': duplicate IR metadata key "' .. key .. '"') end
            if key == 'c' or key == 'bgc' then
                local hex = M.hex(value)
                if not hex then
                    local channel = key == 'c' and 'foreground' or 'background'
                    fail(scope .. ': invalid ' .. channel .. ' color; expected 3 or 6 hex digits')
                end
                value = hex
            end
            meta[key] = value
            if take(close) then return meta end
            if index > #wire then fail(scope .. ': unterminated IR metadata block') end
            if not take(RS) then fail(scope .. ': expected IR metadata pair separator or closing escape') end
        end
    end

    result.metadata = metadata('file')
    while take(GS) do
        local start = #result.rows + 1
        local group_scope = 'group at row ' .. start
        result.groups[start] = metadata(group_scope)
        local header = start == 1 and take('H')
        if not header and not take('B') then fail(group_scope .. ': expected H or B group marker') end
        while take(RS) do
            local row_index = #result.rows + 1
            if header and row_index ~= start then fail('IR header group must contain exactly one row') end
            local row_scope = 'row ' .. row_index
            result.record_meta[row_index] = metadata(row_scope)
            result.cell_meta[row_index] = {}
            local row = {}
            while take(US) do
                local column = #row + 1
                local scope = row_scope .. ', cell ' .. column
                local meta = metadata(scope)
                if next(meta) then result.cell_meta[row_index][column] = meta end
                row[column] = text(scope, false)
            end
            if #row == 0 then fail(row_scope .. ': expected at least one cell') end
            result.rows[row_index] = row
            if header then result.header = true end
        end
        if #result.rows < start then fail(group_scope .. ': expected at least one row') end
    end
    if not take(FS) then fail('expected IR group or file terminator') end
    if index <= #wire then fail('trailing intermediate bytes') end
    return result
end

local function all_metadata(table_value, predicate)
    if predicate(table_value.metadata or {}) then return true end
    for _, entries in ipairs({ table_value.groups or {}, table_value.record_meta or {} }) do
        for _, entry in pairs(entries) do if predicate(entry) then return true end end
    end
    for _, row in pairs(table_value.cell_meta or {}) do
        for _, entry in pairs(row) do if predicate(entry) then return true end end
    end
    return false
end

function M.has_colors(value)
    return all_metadata(value, function(meta) return meta.c ~= nil or meta.bgc ~= nil end)
end

function M.encode(value, legacy)
    if not all_metadata(value, next) then return legacy(value) end
    local output = { FS .. 'T2' }
    local function append(text) output[#output + 1] = text end
    local function emit(meta)
        if not meta or not next(meta) then return end
        local keys = {}
        for key in pairs(meta) do keys[#keys + 1] = key end
        table.sort(keys)
        append(open)
        for i, key in ipairs(keys) do
            if i > 1 then append(RS) end
            append(key)
            append(US)
            append(escaped(meta[key]))
        end
        append(close)
    end
    emit(value.metadata)
    for i, row in ipairs(value.rows) do
        local group = (value.groups or {})[i]
        if i == 1 or (i == 2 and value.header) or group then
            append(GS)
            emit(group)
            append(value.header and i == 1 and 'H' or 'B')
        end
        append(RS)
        emit((value.record_meta or {})[i])
        local cell_meta = (value.cell_meta or {})[i] or {}
        for col, cell in ipairs(row) do
            append(US)
            emit(cell_meta[col])
            append(escaped(cell))
        end
    end
    append(FS)
    return table.concat(output)
end

return M

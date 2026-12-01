local styles = require('table_styled_ir')
local entities = require('table_html_entities')
local colors = require('table_html_color')
local M = {}
local raw = { script = true, style = true, title = true, textarea = true, iframe = true, xmp = true, noembed = true, noframes = true }
local groups = { thead = true, tbody = true, tfoot = true }
local malformed = 'malformed HTML tag or attribute'

local function fail(message) error(message, 0) end

local function tokens(input)
    local index = 1
    local function parse_tag(mark, closing)
        local start = mark + (closing and 2 or 1)
        local name, next_byte = input:match('^([^%s/>]+)()', start)
        if not name then fail(malformed) end
        local style
        index = next_byte
        while index <= #input do
            index = input:match('^%s*()', index)
            local ch = input:sub(index, index)
            if ch == '>' or input:sub(index, index + 1) == '/>' then
                index = index + (ch == '>' and 1 or 2)
                return { name = name:lower(), closing = closing, style = style }
            end
            local key, finish = input:match('^([^%s=/>]+)()', index)
            if not key then fail(malformed) end
            index = input:match('^%s*()', finish)
            local value = ''
            if input:sub(index, index) == '=' then
                index = input:match('^%s*()', index + 1)
                local quote = input:sub(index, index)
                if quote == '"' or quote == "'" then
                    local close = input:find(quote, index + 1, true)
                    if not close then fail(malformed) end
                    value = input:sub(index + 1, close - 1)
                    index = close + 1
                else
                    value, index = input:match('^([^%s>]*)()', index)
                end
            end
            if style == nil and key:lower() == 'style' then style = value end
        end
        fail(malformed)
    end

    local function skip_element(name)
        local from = index
        while true do
            local mark = input:find('</', from, true)
            if not mark then fail('unterminated ignored HTML element') end
            local label = input:sub(mark + 2, mark + #name + 1):lower()
            local suffix = input:sub(mark + #name + 2, mark + #name + 2)
            if label == name and suffix:match('[%s/>]') then
                local text = input:sub(index, mark - 1)
                parse_tag(mark, true)
                return text
            end
            from = mark + 2
        end
    end

    return function()
        local templates = 0
        while index <= #input do
            local next_markup = index
            local declaration
            while true do
                next_markup = input:find('<', next_markup, true) or #input + 1
                if next_markup > #input then break end
                local next_byte = input:sub(next_markup + 1, next_markup + 1)
                declaration = next_byte == '!' or next_byte == '?'
                if declaration or input:match('^</?[a-zA-Z]', next_markup) then break end
                next_markup = next_markup + 1
            end
            if index < next_markup then
                local text = input:sub(index, next_markup - 1)
                index = next_markup
                if templates == 0 then return { text = text } end
            elseif input:sub(index, index + 3) == '<!--' then
                local close = input:find('-->', index + 4, true)
                if not close then fail('unterminated HTML comment') end
                index = close + 3
            elseif declaration then
                local close = input:find('>', index + 2, true)
                if not close then fail('unterminated HTML declaration') end
                index = close + 1
            else
                local item = parse_tag(index, input:sub(index + 1, index + 1) == '/')
                if item.name == 'template' then
                    templates = item.closing and math.max(0, templates - 1) or templates + 1
                elseif not item.closing and raw[item.name] then
                    local text = skip_element(item.name)
                    if templates == 0 and item.name == 'textarea' then return { text = (text:gsub('^\n', '', 1)) } end
                elseif templates == 0 then return item end
            end
        end
        if templates > 0 then fail('unterminated ignored HTML element') end
    end
end

function M.recognizes(input)
    if input:sub(1, 3) == '\239\187\191' then input = input:sub(4) end
    if not input:match('^[ \t\n\v\f\r]*<') then return false end
    local function recognize()
        for item in tokens(input) do
            if item.name == 'table' and not item.closing then return true end
        end
        return false
    end
    local ok, value = pcall(recognize)
    return ok and value
end

local function read_colors(item, scope)
    if item.style == nil then return {} end
    return colors.inline(entities.decode(item.style, true), scope)
end

local function same_color(a, b) return a.c == b.c and a.bgc == b.bgc end

function M.parse(input)
    local table_value = styles.empty()
    local opened, closed = false, false
    local row, row_colors, only_headings, cell = nil, nil, false, nil
    local group, group_colors, last_group_colors = nil, {}, {}
    local function end_row()
        if not row then return end
        local i = #table_value.rows + 1
        if #row == 0 then fail('rows must contain at least one field') end
        if i > 1 and #row ~= #table_value.rows[1] then fail('ragged rows') end
        if i == 1 and (only_headings or group == 'thead') then table_value.header = true end
        if not same_color(group_colors, last_group_colors) or (i == 2 and table_value.header and next(group_colors)) then
            table_value.groups[i] = group_colors
        end
        last_group_colors = group_colors
        for column, chunks in ipairs(row) do row[column] = table.concat(chunks) end
        table_value.rows[i] = row
        table_value.record_meta[i] = row_colors
        row, cell = nil, nil
    end

    local normalized = input:gsub('\r\n', '\n'):gsub('\r', '\n')
    for item in tokens(normalized) do
        local name, closing = item.name, item.closing
        if name == 'table' and not closing then
            if opened then fail('expected exactly one HTML table; found another table') end
            opened = true
            table_value.metadata = read_colors(item, 'table')
        elseif opened and not closed then
            local scope = 'row ' .. (#table_value.rows + 1)
            if item.text then
                if cell then cell[#cell + 1] = entities.decode(item.text, false) end
            elseif name == 'table' then
                end_row()
                closed = true
            elseif groups[name] then
                end_row()
                group = not closing and name or nil
                group_colors = group and read_colors(item, name .. ' at row ' .. (#table_value.rows + 1)) or {}
            elseif name == 'tr' then
                end_row()
                if not closing then
                    local i = #table_value.rows + 1
                    row, only_headings, row_colors = {}, true, read_colors(item, 'row ' .. i)
                    table_value.cell_meta[i] = {}
                end
            elseif name == 'th' or name == 'td' then
                if closing then
                    cell = nil
                else
                    if not row then fail('HTML cell outside a row') end
                    local column = #row + 1
                    cell = {}
                    row[column] = cell
                    only_headings = only_headings and name == 'th'
                    local meta = read_colors(item, scope .. ', cell ' .. column)
                    if next(meta) then table_value.cell_meta[#table_value.rows + 1][column] = meta end
                end
            elseif name == 'br' and not closing and cell then
                cell[#cell + 1] = '\n'
            end
        end
    end
    if not opened then fail('expected an HTML table') end
    if not closed then fail('missing closing HTML table tag') end
    return table_value
end

local function open_tag(name, meta)
    local css = (meta and meta.c and 'color:#' .. meta.c .. ';' or '')
        .. (meta and meta.bgc and 'background-color:#' .. meta.bgc .. ';' or '')
    return '<' .. name .. (css == '' and '' or ' style="' .. css .. '"') .. '>'
end

function M.write(value)
    local output = { open_tag('table', value.metadata), '\n' }
    local function append(text) output[#output + 1] = text end
    local entities_out = { ['&'] = '&amp;', ['<'] = '&lt;', ['>'] = '&gt;', ['\n'] = '<br>', ['\r'] = '&#13;' }
    local group
    for i, row in ipairs(value.rows) do
        local header = i == 1 and value.header
        local group_meta = (value.groups or {})[i]
        if i == 1 or (value.header and i == 2) or group_meta then
            if group then append('  </' .. group .. '>\n') end
            group = header and 'thead' or 'tbody'
            append('  ' .. open_tag(group, group_meta) .. '\n')
        end
        append('    ' .. open_tag('tr', (value.record_meta or {})[i]))
        local tag = header and 'th' or 'td'
        local cell_meta = (value.cell_meta or {})[i] or {}
        for col, cell_value in ipairs(row) do
            if cell_value:find('\0', 1, true) then fail('HTML cannot represent a NUL in a cell') end
            append(open_tag(tag, cell_meta[col]))
            append((cell_value:gsub('[&<>\n\r]', entities_out)))
            append('</' .. tag .. '>')
        end
        append('</tr>\n')
    end
    if group then append('  </' .. group .. '>\n') end
    append('</table>\n')
    return table.concat(output)
end

return M

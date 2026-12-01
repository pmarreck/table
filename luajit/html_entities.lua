local M = {}
local entities
local replacement = '\239\191\189'
local c1 = {
    0x20ac, 0x81, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021,
    0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8d, 0x017d, 0x8f,
    0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
    0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0x9d, 0x017e, 0x0178,
}

local function utf8(cp)
    if cp == 0 or cp > 0x10ffff or (cp >= 0xd800 and cp <= 0xdfff) then return replacement end
    if cp < 128 then return string.char(cp) end
    local a = 128 + cp % 64
    local b = 128 + math.floor(cp / 64) % 64
    if cp < 2048 then return string.char(192 + math.floor(cp / 64), a) end
    if cp < 65536 then return string.char(224 + math.floor(cp / 4096), b, a) end
    return string.char(240 + math.floor(cp / 262144), 128 + math.floor(cp / 4096) % 64, b, a)
end

local function named_tables()
    if entities then return entities end
    entities = {}
    for key, value in require('table_html_data').entities:gmatch('([^\t\n]+)\t([^\n]+)\n') do
        entities[key] = (value:gsub('[0-9a-f]+[,]?', function(token)
            return utf8(tonumber(token:match('^[0-9a-f]+'), 16))
        end))
    end
    return entities
end

local function numeric(input, start)
    local digits, finish = input:match('^#[xX]([0-9a-fA-F]+);?()', start)
    local base = 16
    if not digits then
        digits, finish = input:match('^#([0-9]+);?()', start)
        base = 10
    end
    if not digits then return nil end
    local cp = tonumber(digits, base) or math.huge
    if cp >= 128 and cp <= 159 then cp = c1[cp - 127] end
    return utf8(cp), finish
end

function M.decode(input, attribute)
    local result, index = {}, 1
    while true do
        local mark = input:find('&', index, true)
        result[#result + 1] = (input:sub(index, mark and mark - 1 or #input):gsub('%z', replacement))
        if not mark then break end
        index = mark + 1
        local value, finish = numeric(input, index)
        if not value then
            local prefix = input:sub(index, index + 32):match('^[a-zA-Z0-9]+;?') or ''
            if #prefix > 0 then
                local known = named_tables()
                for n = #prefix, 1, -1 do
                    local key = prefix:sub(1, n)
                    if known[key] then
                        if not attribute or key:sub(-1) == ';' or not input:sub(index + n, index + n):match('[a-zA-Z0-9=]') then
                            value, finish = known[key], index + n
                        end
                        break
                    end
                end
            end
        end
        result[#result + 1] = value or '&'
        index = finish or index
    end
    return table.concat(result)
end

return M

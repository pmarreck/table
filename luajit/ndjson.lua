-- Pure JSON Lines codec; never round JSON numbers through Lua's numeric type.
local M={}
local function bad(message) error(message or 'invalid NDJSON',0) end
function M.number(s)
    local i,n=1,#s
    if s:sub(i,i)=='-' then i=i+1 end
    if s:sub(i,i)=='0' then i=i+1
    else
        local b=s:byte(i); if not b or b<49 or b>57 then return false end
        repeat i=i+1; b=s:byte(i) until not b or b<48 or b>57
    end
    if s:sub(i,i)=='.' then
        i=i+1; local start=i; local b=s:byte(i)
        while b and b>=48 and b<=57 do i=i+1; b=s:byte(i) end
        if i==start then return false end
    end
    local e=s:sub(i,i)
    if e=='e' or e=='E' then
        i=i+1; local sign=s:sub(i,i); if sign=='+' or sign=='-' then i=i+1 end
        local start=i; local b=s:byte(i)
        while b and b>=48 and b<=57 do i=i+1; b=s:byte(i) end
        if i==start then return false end
    end
    return i==n+1
end
local escaped={['"']='\\"',['\\']='\\\\',['\b']='\\b',['\f']='\\f',['\n']='\\n',['\r']='\\r',['\t']='\\t'}
local function quote(s) return '"'..s:gsub('[%z\1-\31\\"]',function(c) return escaped[c] or string.format('\\u%04x',c:byte()) end)..'"' end
local function utf8(cp)
    if cp<128 then return string.char(cp) end
    if cp<2048 then return string.char(192+math.floor(cp/64),128+cp%64) end
    if cp<65536 then return string.char(224+math.floor(cp/4096),128+math.floor(cp/64)%64,128+cp%64) end
    return string.char(240+math.floor(cp/262144),128+math.floor(cp/4096)%64,128+math.floor(cp/64)%64,128+cp%64)
end
local function compact(v)
    if v.kind=='string' then return quote(v.text) end
    if v.kind=='atom' then return v.text end
    if v.kind=='null' then return 'null' end
    local out={}
    for i,value in ipairs(v.values) do out[i]=(v.kind=='object' and quote(v.keys[i])..':' or '')..compact(value) end
    return (v.kind=='object' and '{' or '[')..table.concat(out,',')..(v.kind=='object' and '}' or ']')
end
local function cell(v)
    if v.kind=='null' then return '' end
    return (v.kind=='string' or v.kind=='atom') and v.text or compact(v)
end
-- Classify truncated/deep records before member diagnostics, like the other backends.
local function balanced(s)
    local depth,quoted,escaped=0,false,false
    for i=1,#s do
        local b=s:byte(i)
        if escaped then escaped=false
        elseif quoted and b==92 then escaped=true
        elseif b==34 then quoted=not quoted
        elseif not quoted then
            if b==91 or b==123 then depth=depth+1; if depth>128 then return false end
            elseif b==93 or b==125 then if depth==0 then return false end; depth=depth-1 end
        end
    end
    return depth==0 and not quoted
end
local function decode(s)
    if not balanced(s) then bad() end
    local i=1
    local function ws() while s:byte(i)==32 or s:byte(i)==9 or s:byte(i)==13 do i=i+1 end end
    local function take(c) if s:sub(i,i)==c then i=i+1; return true end; return false end
    local function hex()
        local text=s:sub(i,i+3)
        if #text~=4 or text:find('[^0-9a-fA-F]') then bad() end
        i=i+4; return tonumber(text,16)
    end
    local function string_value()
        if not take('"') then bad() end
        local out={}
        while true do
            local b=s:byte(i); if not b then bad() end; i=i+1
            if b==34 then return table.concat(out)
            elseif b==92 then
                local e=s:sub(i,i); i=i+1
                local plain={['"']='"',['\\']='\\',['/']='/',b='\b',f='\f',n='\n',r='\r',t='\t'}
                if plain[e] then out[#out+1]=plain[e]
                elseif e=='u' then
                    local cp=hex()
                    if cp>=55296 and cp<=56319 then
                        if not take('\\') or not take('u') then bad() end
                        local low=hex(); if low<56320 or low>57343 then bad() end
                        cp=65536+(cp-55296)*1024+low-56320
                    elseif cp>=56320 and cp<=57343 then bad() end
                    out[#out+1]=utf8(cp)
                else bad() end
            elseif b<32 then bad()
            else out[#out+1]=string.char(b) end
        end
    end
    local value
    value=function(depth)
        ws(); local c=s:sub(i,i)
        if c=='"' then return {kind='string',text=string_value()} end
        if c=='{' or c=='[' then
            if depth>=128 then bad() end
            i=i+1; ws(); local object=c=='{'; local closing=object and '}' or ']'
            local v={kind=object and 'object' or 'array',keys={},values={}}; local seen={}
            if not take(closing) then
                while true do
                    local key
                    if object then key=string_value(); ws(); if not take(':') then bad() end end
                    local child=value(depth+1)
                    if object then
                        if seen[key] then bad('duplicate NDJSON object key') end
                        seen[key]=true; v.keys[#v.keys+1]=key
                    end
                    v.values[#v.values+1]=child; ws()
                    if take(closing) then break end
                    if not take(',') then bad() end; ws()
                end
            end
            return v
        end
        local start=i
        while i<=#s do
            local b=s:byte(i)
            if b==32 or b==9 or b==13 or b==44 or b==93 or b==125 then break end
            i=i+1
        end
        local token=s:sub(start,i-1)
        if token=='null' then return {kind='null'} end
        if token=='true' or token=='false' or M.number(token) then return {kind='atom',text=token} end
        bad()
    end
    local v=value(0); ws(); if i~=#s+1 then bad() end; return v
end
function M.parse(s,header)
    local rows,kind,keys={},nil,nil; local position=1
    while position<=#s do
        local ending=s:find('\n',position,true); local line=s:sub(position,ending and ending-1 or #s):gsub('\r$','')
        position=ending and ending+1 or #s+1
        local v=decode(line)
        if v.kind~='object' and v.kind~='array' then bad() end
        if kind and kind~=v.kind then bad('NDJSON rows must all be objects or all be arrays') end
        kind=v.kind; local row={}
        if kind=='object' then
            if not keys then keys=v.keys; rows[1]=keys end
            local by_key={}; for j,key in ipairs(v.keys) do by_key[key]=cell(v.values[j]) end
            if #keys~=#v.keys then bad('NDJSON object keys differ between rows') end
            for j,key in ipairs(keys) do if by_key[key]==nil then bad('NDJSON object keys differ between rows') end; row[j]=by_key[key] end
        else for j,item in ipairs(v.values) do row[j]=cell(item) end end
        rows[#rows+1]=row
    end
    return {rows=rows,header=kind=='object' or (kind=='array' and header and #rows>0)}
end
function M.write(t,mode,empty_null)
    local keys=mode=='keys' or (mode~='arrays' and t.header)
    if keys and not t.header then bad('--keys requires header data for NDJSON output') end
    if keys then local seen={}; for _,key in ipairs(t.rows[1]) do if seen[key] then bad('NDJSON object output requires unique headers') end; seen[key]=true end end
    local out={}
    for i,row in ipairs(t.rows) do
        local is_header=t.header and i==1
        if not keys or not is_header then
            local values={}
            for j,text in ipairs(row) do
                local encoded
                if is_header then encoded=quote(text)
                elseif empty_null and text=='' then encoded='null'
                elseif M.number(text) then encoded=text else encoded=quote(text) end
                values[j]=(keys and quote(t.rows[1][j])..':' or '')..encoded
            end
            out[#out+1]=(keys and '{' or '[')..table.concat(values,',')..(keys and '}\n' or ']\n')
        end
    end
    return table.concat(out)
end
return M

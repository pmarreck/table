-- Independent acceptance derived from the NDJSON contract and RFC 8259.
-- Public API: run(binary), cases(). The latter also feeds four-CLI parity.
-- This module does not import converter implementations.
package.path='./scripts/?.lua;'..package.path
local H=require('harness')
local M={}
local vectors={}
local warning='table: --json emits NDJSON/JSONL, not a single JSON document; use --jsonl or --ndjson\n'
local function add(name,args,input,expected)
    expected.name,expected.args,expected.input=name,args,input
    vectors[#vectors+1]=expected
end
local function bytes(name,args,input,output) add(name,args,input,{output=output}) end
local function json(name,args,input,records,stderr) add(name,args,input,{records=records,stderr=stderr}) end
local function bad(name,args,input,message) add(name,args,input,{error=message or true}) end
local function csv(rows) return H.csv(rows) end
local function from(format,extra)
    local args={'--from',format,'--to','csv'}
    for _,value in ipairs(extra or {}) do args[#args+1]=value end
    return args
end
local function deep_equal(actual,expected,path)
    assert(type(actual)==type(expected),path..': JSON value type differs')
    if type(expected)~='table' then H.equal(actual,expected,path); return end
    local count=0
    for key,value in pairs(expected) do
        count=count+1
        assert(actual[key]~=nil,path..': missing JSON member '..tostring(key))
        deep_equal(actual[key],value,path..'/'..tostring(key))
    end
    local actual_count=0; for _ in pairs(actual) do actual_count=actual_count+1 end
    assert(actual_count==count,path..': extra JSON members')
end
local function json_records(output)
    assert(output=='' or output:sub(-1)=='\n','NDJSON output must end with LF')
    local records={}
    for line in output:gmatch('([^\n]*)\n') do
        assert(#line>0 and (line:sub(1,1)=='{' or line:sub(1,1)=='['),'JSON row container required')
        local quoted,escaped,depth,properties=false,false,0,0
        for i=1,#line do
            local byte=line:byte(i); assert(byte>=32,'raw JSON control character')
            local character=line:sub(i,i)
            if escaped then escaped=false
            elseif quoted and character=='\\' then escaped=true
            elseif character=='"' then quoted=not quoted
            elseif not quoted then
                assert(not character:match('%s'),'noncompact JSON output')
                if character=='{' or character=='[' then depth=depth+1
                elseif character=='}' or character==']' then depth=depth-1
                elseif character==':' and depth==1 then properties=properties+1 end
            end
        end
        assert(not quoted and not escaped,'unterminated JSON string')
        local decoded=H.json.decode(line)
        if line:sub(1,1)=='{' then
            local members=0; for _ in pairs(decoded) do members=members+1 end
            assert(properties==members,'duplicate output object member')
        end
        records[#records+1]=decoded
    end
    return records
end

local source='name,count,empty\nAlice,12,\nBob,-3.5,x\n'
local keyed={{name='Alice',count=12,empty=''},{name='Bob',count=-3.5,empty='x'}}
for _,destination in ipairs({'ndjson','jsonl'}) do
    json('destination-'..destination,{'--from','csv','--to',destination},source,keyed)
    json('keys-'..destination,{'--from','csv','--to',destination,'--keys'},source,keyed)
    json('arrays-'..destination,{'--from','csv','--to',destination,'--arrays'},source,
        {{'name','count','empty'},{'Alice',12,''},{'Bob',-3.5,'x'}})
end
for _,shortcut in ipairs({'--ndjson','--jsonl','--json'}) do
    json('shortcut-'..shortcut,{'--from','csv',shortcut},source,keyed,shortcut=='--json' and warning or '')
end
json('shortcut-autodetects-source',{'--ndjson'},source,keyed)
json('json-warning-once',{'--from','csv','--json','--json'},source,keyed,warning)
json('no-header-default-arrays',{'--from','csv','--to','ndjson','--no-header'},'alpha,2\nbeta,3\n',
    {{'alpha',2},{'beta',3}})
json('no-header-explicit-arrays',{'--from','csv','--jsonl','--arrays','--no-header'},'alpha,2\n',{{'alpha',2}})
json('numeric-headers-stay-strings',{'--from','csv','--ndjson','--arrays'},'1,2\n3,4\n',{{'1','2'},{3,4}})
json('numeric-key-names',{'--from','csv','--ndjson'},'1,2\n3,4\n',{{['1']=3,['2']=4}})
bytes('empty-explicit',{'--from','ndjson','--to','csv'},'','')
bytes('empty-output',{'--from','csv','--ndjson'},'','')
bytes('header-only-keyed',{'--from','csv','--ndjson'},'header\n','')
json('header-only-arrays',{'--from','csv','--ndjson','--arrays'},'header\n',{{'header'}})
bad('keys-without-header',{'--from','csv','--ndjson','--keys','--no-header'},'x,2\n',
    '--keys requires header data for NDJSON output')
bad('keys-empty-input',{'--from','csv','--ndjson','--keys'},'',
    '--keys requires header data for NDJSON output')
bad('keys-empty-ndjson-input',{'--from','ndjson','--ndjson','--keys'},'',
    '--keys requires header data for NDJSON output')
for _,options in ipairs({{'--keys','--arrays'},{'--arrays','--keys'}}) do
    bad('conflicting-'..options[1],{'--from','csv','--ndjson',options[1],options[2]},source,
        '--keys and --arrays cannot be used together')
end
for _,destination in ipairs({'csv','tsv','ir','markdown','ascii','ansi'}) do
    for _,option in ipairs({'--keys','--arrays','--coerce-empty-to-null'}) do
        bad('wrong-destination-'..destination..option,{'--from','csv','--to',destination,option},source,
            '--keys, --arrays and --coerce-empty-to-null require NDJSON output')
    end
end
bad('duplicate-default-headers',{'--from','csv','--ndjson'},'x,x\n1,2\n',
    'NDJSON object output requires unique headers')
bad('duplicate-explicit-headers',{'--from','csv','--ndjson','--keys'},'x,x\n1,2\n',
    'NDJSON object output requires unique headers')
bad('duplicate-header-only',{'--from','csv','--ndjson'},'x,x\n',
    'NDJSON object output requires unique headers')
json('duplicate-headers-arrays',{'--from','csv','--ndjson','--arrays'},'x,x\n1,2\n',{{'x','x'},{1,2}})
json('empty-header-key',{'--from','csv','--ndjson'},',x\n1,2\n',{{['']=1,x=2}})

local objects='{"b":"B1","a":"A1"}\n{"a":"A2","b":"B2"}\n'
for _,format in ipairs({'ndjson','jsonl'}) do
    for _,header in ipairs({{}, {'--header'}, {'--no-header'}}) do
        bytes('objects-'..format..table.concat(header),from(format,header),objects,'b,a\nB1,A1\nB2,A2\n')
    end
    bytes('array-default-'..format,from(format),'["name","value"]\n["Alice",2]\n','name,value\nAlice,2\n')
    bytes('array-explicit-header-'..format,from(format,{'--header'}),'["name","value"]\n["Alice",2]\n','name,value\nAlice,2\n')
    json('array-no-header-'..format,{'--from',format,'--ndjson','--no-header'},'["name","value"]\n["Alice",2]\n',
        {{'name','value'},{'Alice',2}})
end
json('object-no-header-still-keyed',{'--from','ndjson','--ndjson','--keys','--no-header'},'{"a":1}\n',{{a=1}})
json('objects-to-arrays',{'--from','ndjson','--ndjson','--arrays'},objects,
    {{'b','a'},{'B1','A1'},{'B2','A2'}})
bad('array-keys-without-header',{'--from','ndjson','--ndjson','--keys','--no-header'},'["a"]\n',
    '--keys requires header data for NDJSON output')
do
    local input={'{"b":"B0","a":"A0","c":"C0"}\n'}
    local rows={{'b','a','c'},{'B0','A0','C0'}}
    for index,order in ipairs({'abc','acb','bac','bca','cab','cba'}) do
        local fields={}
        for key in order:gmatch('.') do fields[#fields+1]='"'..key..'":"'..key:upper()..index..'"' end
        input[#input+1]='{'..table.concat(fields,',')..'}\n'
        rows[#rows+1]={'B'..index,'A'..index,'C'..index}
    end
    bytes('all-three-key-permutations',from('ndjson'),table.concat(input),csv(rows))
end
bytes('crlf-and-final-line',from('ndjson'),'{"x":"first"}\r\n{"x":"last"}','x\nfirst\nlast\n')
bytes('record-whitespace',from('ndjson'),' \t{ "x" : 1 } \r\n','x\n1\n')
bytes('first-object-order',from('ndjson'),'{"z":1,"10":2,"2":3,"a":4}\n','z,10,2,a\n1,2,3,4\n')
bytes('unicode-keys-distinct',from('ndjson'),'{"é":1,"é":2}\n',csv({{'é','é'},{'1','2'}}))
bytes('escaped-header',from('ndjson'),' {"quote\\\"\\nkey":"value"}\n',csv({{'quote"\nkey'},{'value'}}))
for _,case in ipairs({
    {'missing-key','{"a":1,"b":2}\n{"a":3}\n'},
    {'extra-key','{"a":1}\n{"a":2,"b":3}\n'},
    {'different-key','{"a":1}\n{"b":2}\n'},
}) do bad(case[1],from('ndjson'),case[2],'NDJSON object keys differ between rows') end
for _,input in ipairs({'{"a":1,"a":2}\n','{"a":1,"\\u0061":2}\n','{"a":1}\n{"a":2,"a":3}\n'}) do
    bad('duplicate-key-'..#vectors,from('ndjson'),input,'duplicate NDJSON object key')
end
bad('duplicate-key-missing-value',from('ndjson'),'{"a":1,"a":}\n','invalid NDJSON')
bad('duplicate-key-invalid-number',from('ndjson'),'{"a":1,"a":1e}\n','invalid NDJSON')
bad('duplicate-key-unclosed-object',from('ndjson'),'{"a":1,"a":2\n','invalid NDJSON')
bad('duplicate-key-unfinished-string',from('ndjson'),'{"a":1,"a":2,"b":"\n','invalid NDJSON')
for index,input in ipairs({'{"v":{"x":1,"x":2}}\n','{"v":{"a":1,"\\u0061":2}}\n',
    '{"v":[{"x":1,"x":2}]}\n'}) do
    bad('duplicate-nested-key-'..index,from('ndjson'),input,'duplicate NDJSON object key')
end
for _,input in ipairs({'{"a":1}\n[2]\n','["a"]\n{"a":2}\n'}) do
    bad('mixed-rows-'..#vectors,from('ndjson'),input,'NDJSON rows must all be objects or all be arrays')
end
for _,input in ipairs({'[]\n','{}\n','["a","b"]\n[1]\n','["a"]\n[1,2]\n','["a"]\n[]\n'}) do
    bad('empty-or-ragged-'..#vectors,from('ndjson'),input)
end

bytes('primitive-input-text',from('ndjson'),'{"null":null,"yes":true,"no":false,"n":1.2300e+02,"s":"001"}\n',
    'null,yes,no,n,s\n,true,false,1.2300e+02,001\n')
json('primitive-types-not-retained',{'--from','ndjson','--ndjson'},'{"a":null,"b":true,"c":false,"d":"12"}\n',
    {{a='',b='true',c='false',d=12}})
json('coerce-data-empty',{'--from','csv','--ndjson','--coerce-empty-to-null'},',b\n,x\n',{{['']=H.json.null,b='x'}})
json('coerce-array-data-only',{'--from','csv','--ndjson','--arrays','--coerce-empty-to-null'},',b\n,x\n',
    {{'','b'},{H.json.null,'x'}})
json('coerce-array-no-header',{'--from','csv','--ndjson','--no-header','--coerce-empty-to-null'},',x\n',
    {{H.json.null,'x'}})
json('coerce-null-input',{'--from','ndjson','--ndjson','--coerce-empty-to-null'},'{"v":null}\n',{{v=H.json.null}})
local numbers={}
for _,sign in ipairs({'','-'}) do for _,integer in ipairs({'0','1','99'}) do
    for _,fraction in ipairs({'','.0','.001'}) do for _,exponent in ipairs({'','e0','E+12','e-09'}) do
        numbers[#numbers+1]=sign..integer..fraction..exponent
    end end
end end
for _,number in ipairs({'9007199254740993','18446744073709551616','-999999999999999999999999999999999999999',
    '1e999999','-1E-999999','12345678901234567890.00000000000000000001','-0.00E+0002'}) do
    numbers[#numbers+1]=number
end
local number_rows,number_lines={},{}
for _,number in ipairs(numbers) do number_rows[#number_rows+1]={number}; number_lines[#number_lines+1]='['..number..']\n' end
bytes('exact-number-output',{'--from','csv','--ndjson','--no-header'},csv(number_rows),table.concat(number_lines))
local large='9007199254740993,18446744073709551616,1e999999,-0.00E+0002'
bytes('exact-number-input',from('ndjson'),'{"a":9007199254740993,"b":18446744073709551616,"c":1e999999,"d":-0.00E+0002}\n',
    'a,b,c,d\n'..large..'\n')
local strings={'001','01','-01','+1','.5','1.','1e','1e+','1e-','--1','0x10','NaN','Infinity','-Infinity',
    'true','false','null','[]','{}','[1,2]','{"x":1}',' 1','1 ','1_000','１２','1\t2'}
local string_rows,string_records={},{}
for _,value in ipairs(strings) do string_rows[#string_rows+1]={value}; string_records[#string_records+1]={value} end
json('numeric-lookalikes-stay-strings',{'--from','csv','--ndjson','--no-header'},csv(string_rows),string_records)
local escaped_rows,escaped_records={{'header'}},{}
for code=0,127 do
    local value='c'..string.char(code)..'x'
    escaped_rows[#escaped_rows+1]={value}; escaped_records[#escaped_records+1]={header=value}
end
for _,value in ipairs({'界','é','👩‍💻','💩',' ',' ','a/b','"\\quote'}) do
    escaped_rows[#escaped_rows+1]={value}; escaped_records[#escaped_records+1]={header=value}
end
json('escaped-output-ascii-and-unicode',{'--from','csv','--ndjson'},csv(escaped_rows),escaped_records)
json('escaped-object-keys',{'--from','csv','--ndjson'},csv({{'"\\\n\t界'},{'value'}}),{{['"\\\n\t界']='value'}})
bytes('decode-all-json-escapes',from('ndjson'),'["v"]\n["\\\"\\\\\\/\\b\\f\\n\\r\\t\\u0000\\u001f\\u754c\\uD83D\\uDCA9"]\n',
    csv({{'v'},{'"\\/\b\f\n\r\t\0\31界💩'}}))
local nested='{"v":[1,{"x":true},null]}\n{"v":{"k":["x",false]}}\n'
add('nested-json-text',{'--from','ndjson','--to','tsv'},nested,
    {nested_records={{1,{x=true},H.json.null},{k={'x',false}}}})
json('nested-text-is-not-output-object',{'--from','ndjson','--ndjson'},'{"v":{"k":[1]}}\n',{{v='{"k":[1]}'}})
bytes('nested-numbers-remain-exact',{'--from','ndjson','--to','tsv'},
    '{"v":[9007199254740993,1.2300E+20]}\n','v\n[9007199254740993,1.2300E+20]\n')
for _,containers in ipairs({127,128}) do
    local value=string.rep('[',containers)..'0'..string.rep(']',containers)
    local input='{"v":'..value..'}\n'
    if containers==127 then bytes('depth-128-accepted',from('ndjson'),input,csv({{'v'},{value}}))
    else bad('depth-129-rejected',from('ndjson'),input,'invalid NDJSON') end
    local array='['..value..']\n'
    if containers==127 then bytes('array-depth-128-accepted',from('ndjson',{'--no-header'}),array,csv({{value}}))
    else bad('array-depth-129-rejected',from('ndjson'),array,'invalid NDJSON') end
end
local malformed={
    '\n',' \n','\r\n','["h"]\n\n','["h"]\n \t\n',
    '1','"x"','true','null','{"x":1}{"x":2}','[1] trailing','[1] [2]',
    '{"x":}','{"x":1,}','[1,]','[+1]','[01]','[.5]','[1.]','[1e]','[--1]','[0x10]',
    '[NaN]','[Infinity]','[-Infinity]','[undefined]','[True]',
    '["\\x41"]','["\\v"]','["\\u12G4"]','["\\u123"]',
    '["\\uD800"]','["\\uDC00"]','["\\uD800\\u0041"]','["\\uD800\\uD800"]','{"\\uD800":1}',
    '["a\0b"]','["a\tb"]','["a\nb"]','["a\rb"]',
    '["\192\175"]','["\226\130"]','["\244\144\128\128"]','["\237\160\128"]',
    '\239\187\191["x"]','["h"]\n\239\187\191["x"]',
    '{"x":1}\n{"x":','{"x":1}\n{"x":"\\uD800"}',
}
for index,input in ipairs(malformed) do bad('malformed-'..index,from('ndjson'),input,'invalid NDJSON') end
for _,input in ipairs({'{"x":1}\n{"x":2}\n{"x":', '["h"]\n[1]\n[2,3]\n'}) do
    bad('late-error-no-partial-'..#vectors,from('ndjson'),input)
end
bad('late-csv-error-no-partial',{'--from','csv','--ndjson'},'v\nvalid\n"unterminated')
bad('late-invalid-utf8-no-partial',{'--from','csv','--ndjson'},'v\nvalid\n\255\n')
for _,options in ipairs({{'--to','csv'},{'--from','auto','--to','csv'}}) do
    bytes('detect-object-'..#vectors,options,'{\t"a,b":"x,y","k":1\t}\n',csv({{'a,b','k'},{'x,y','1'}}))
    bytes('detect-array-'..#vectors,options,'["a,b","c"]\n["x,y","2"]\n',csv({{'a,b','c'},{'x,y','2'}}))
    bad('detect-empty-'..#vectors,options,'')
end

function M.cases() return H.copy(vectors) end
local function hex(value) return (value:gsub('.',function(byte) return string.format('%02x',byte:byte()) end)) end
local function canonical_json(value)
    if type(value)~='table' then
        if type(value)=='number' then assert(value==value and math.abs(value)<math.huge,'nonfinite fixture number') end
        return H.json.encode(value)
    end
    local count,largest,keys=0,0,{}
    for key in pairs(value) do
        count=count+1; keys[#keys+1]=key
        if type(key)=='number' and key>=1 and key==math.floor(key) then largest=math.max(largest,key)
        else largest=math.huge end
    end
    local parts={}
    if largest==count then
        for index=1,count do parts[#parts+1]=canonical_json(value[index]) end
        return '['..table.concat(parts,',')..']'
    end
    table.sort(keys)
    for _,key in ipairs(keys) do parts[#parts+1]=H.json.encode(key)..':'..canonical_json(value[key]) end
    return '{'..table.concat(parts,',')..'}'
end
function M.vectors_json()
    local cases=M.cases()
    for _,case in ipairs(cases) do
        case.input_hex,case.input=hex(case.input),nil
        if case.output~=nil then case.output_hex,case.output=hex(case.output),nil end
    end
    return canonical_json({schema='table-ndjson-vectors/v1',cases=cases})..'\n'
end
function M.run(binary)
    H.equal(H.read('tests/ndjson-vectors.json'),M.vectors_json(),'tracked NDJSON vectors are stale')
    local names={}
    for _,case in ipairs(vectors) do
        assert(not names[case.name],'duplicate NDJSON case name'); names[case.name]=true
        local result=H.run(binary,case.args,case.input)
        local context='NDJSON acceptance '..case.name
        assert(result.signal==0,context..': terminated by signal')
        if case.error then
            assert(result.rc~=0 and result.stderr~='',context..': error was not reported')
            H.equal(result.stdout,'',context..': partial output on error')
            if type(case.error)=='string' then assert(result.stderr:find(case.error,1,true),context..': '..result.stderr) end
        else
            assert(result.rc==0,context..': '..result.stderr)
            H.equal(result.stderr,case.stderr or '',context..': unexpected stderr')
            if case.output~=nil then H.equal(result.stdout,case.output,context)
            elseif case.records then deep_equal(json_records(result.stdout),case.records,context)
            elseif case.nested_records then
                local lines={}; for line in result.stdout:gmatch('([^\n]*)\n') do lines[#lines+1]=line end
                assert(result.stdout:sub(-1)=='\n' and lines[1]=='v' and #lines==#case.nested_records+1,context..': nested rows')
                for index,expected in ipairs(case.nested_records) do deep_equal(H.json.decode(lines[index+1]),expected,context..' nested '..index) end
            else error(context..': missing independent oracle') end
        end
    end
    print('NDJSON acceptance passed: '..#vectors..' cases for '..binary)
end
return M

-- Contract-authored public CLI vectors. No converter implementation is imported.
-- API: cases() for parity/WASM adapters, run(binary) for shared acceptance.
package.path='./scripts/?.lua;'..package.path
local H=require('harness')
local M={}
local E,FS,GS,RS,US=string.char(27),string.char(28),string.char(29),string.char(30),string.char(31)
local codes={[27]='e',[28]='f',[29]='g',[30]='r',[31]='u'}
local decoded={e=E,f=FS,g=GS,r=RS,u=US}
local vectors={}
local function escape(text)
    return (text:gsub('[\27-\31]',function(byte) return E..codes[byte:byte()] end))
end
local function unescape(text)
    local out={}; local i=1
    while i<=#text do
        local byte=text:sub(i,i); i=i+1
        if byte==E then byte=assert(decoded[text:sub(i,i)],'invalid output IR escape'); i=i+1 end
        out[#out+1]=byte
    end
    return table.concat(out)
end
local function metadata(pairs)
    if not pairs or #pairs==0 then return '' end
    local out={}
    for _,pair in ipairs(pairs) do out[#out+1]=pair[1]..US..escape(pair[2]) end
    return E..'['..table.concat(out,RS)..E..']'
end
local function group(kind,pairs) return GS..metadata(pairs)..kind end
local function row(pairs) return RS..metadata(pairs) end
local function cell(text,pairs) return US..metadata(pairs)..escape(text) end
local function add(name,args,input,expect)
    expect.name,expect.args,expect.input=name,args,input
    expect.warning_flags=expect.warning_flags or 0
    vectors[#vectors+1]=expect
end
local function bytes(name,args,input,output,stderr)
    add(name,args,input,{output=output,stderr=stderr})
end
local function styled(name,args,input,cells,warning)
    add(name,args,input,{ir_cells=cells,warning_contains=warning,warning_flags=warning and 2 or 0})
end
local function bad(name,args,input,scope,properties,reason)
    add(name,args,input,{error=true,error_scope=scope,error_properties=properties,error_any=reason})
end

-- An independent output-only consumer of the specified prefix grammar.
-- It checks effective channels without pinning output metadata key order.
local function read_metadata(wire,index)
    if wire:sub(index,index+1)~=E..'[' then return {},index end
    local ending=assert(wire:find(E..']',index+2,true),'unterminated output IR metadata')
    local properties={}
    local body=wire:sub(index+2,ending-1)
    if body~='' then for pair in (body..RS):gmatch('(.-)'..RS) do
        local separator=assert(pair:find(US,1,true),'missing output IR key/value separator')
        assert(not pair:find(US,separator+1,true),'unescaped output IR value separator')
        local key,value=pair:sub(1,separator-1),unescape(pair:sub(separator+1))
        assert(properties[key]==nil,'duplicate output IR metadata')
        if key=='c' or key=='bgc' then
            assert(#value==6 and value:match('^[0-9a-f]+$'),'output IR colors must be six lowercase hex digits')
        end
        properties[key]=value
    end end
    return properties,ending+2
end
local function effective_cells(wire)
    assert(wire:sub(1,3)==FS..'T2','styled IR must use fixed FS T2 magic')
    local file,index=read_metadata(wire,4)
    local cells={}
    while wire:sub(index,index)~=FS do
        assert(wire:sub(index,index)==GS,'missing output IR group opener')
        local scope; scope,index=read_metadata(wire,index+1)
        local kind=wire:sub(index,index); index=index+1
        assert(kind=='H' or kind=='B','group type must follow group metadata')
        local rows=0
        while wire:sub(index,index)==RS do
            rows=rows+1
            local record; record,index=read_metadata(wire,index+1)
            local fields=0
            while wire:sub(index,index)==US do
                fields=fields+1
                local field; field,index=read_metadata(wire,index+1)
                local start=index
                while index<=#wire do
                    local byte=wire:sub(index,index)
                    if byte==E then assert(decoded[wire:sub(index+1,index+1)],'invalid output IR text escape'); index=index+2
                    elseif byte==FS or byte==GS or byte==RS or byte==US then break
                    else index=index+1 end
                end
                cells[#cells+1]={text=unescape(wire:sub(start,index-1)),
                    c=field.c or record.c or scope.c or file.c,
                    bgc=field.bgc or record.bgc or scope.bgc or file.bgc}
            end
            assert(fields>0,'output IR row has no fields')
        end
        assert(rows>0 and (kind~='H' or rows==1),'invalid output IR group rows')
    end
    assert(index==#wire,'output IR trailing bytes or missing terminator')
    return cells
end
local function ansi_table(cells)
    local borders,contents={},{}
    for _,text in ipairs(cells) do
        local plain=text:gsub(E..'%[[0-9;:]*m','')
        borders[#borders+1]=string.rep('-',#plain+2)
        contents[#contents+1]=' '..text..' '
    end
    local border='+'..table.concat(borders,'+')..'+\n'
    return border..'|'..table.concat(contents,'|')..'|\n'..border
end
local ir={'--from','ir','--to','ir'}
local ansi={'--from','ansi','--to','ir','--allow-lossy'}
local plain=FS..'T1'..GS..'h1'..US..'h2'..RS..'A'..US..'B'..RS..FS
bytes('plain-t1-remains-t1',ir,plain,plain)

local scoped=FS..'T2'..metadata({{'c','f00'},{'bgc','333'}})
    ..group('H',{{'c','00f'}})..row()..cell('h1')..cell('h2')
    ..group('B',{{'bgc','abc'}})..row({{'c','0f0'}})..cell('Alice',{{'c','F80'},{'bgc','123456'}})..cell('Bob')
    ..row({{'bgc','def'}})..cell('Carol')..cell('Dave',{{'c','1A2B3C'}})..FS
styled('t2-prefix-and-channel-precedence',ir,scoped,{
    {text='h1',c='0000ff',bgc='333333'},{text='h2',c='0000ff',bgc='333333'},
    {text='Alice',c='ff8800',bgc='123456'},{text='Bob',c='00ff00',bgc='aabbcc'},
    {text='Carol',c='ff0000',bgc='ddeeff'},{text='Dave',c='1a2b3c',bgc='ddeeff'},
})
styled('t2-body-group-scope-reset',ir,
    FS..'T2'..metadata({{'c','123'},{'bgc','456'}})
    ..group('B',{{'c','abc'}})..row()..cell('A',{{'bgc','def'}})
    ..group('B')..row()..cell('B')..FS,
    {{text='A',c='aabbcc',bgc='ddeeff'},{text='B',c='112233',bgc='445566'}})
local controls=E..FS..GS..RS..US..']界'
local unknown=FS..'T2'..metadata({{'vendor.file',controls}})
    ..group('B',{{'vendor.group','g'}})..row({{'vendor.row','r'}})
    ..cell(controls,{{'vendor.cell','f'}})..FS
bytes('t2-unknown-properties-and-literal-controls',ir,unknown,unknown)
styled('t2-empty-styled-cell',ir,FS..'T2'..group('B')..row()..cell('',{{'bgc','ABC'}})..FS,
    {{text='',bgc='aabbcc'}})
bad('t2-bad-file-hex',ir,FS..'T2'..metadata({{'bgc','12'}})..group('B')..row()..cell('A')..FS,
    {'file'},{'bgc','background'})
bad('t2-bad-cell-hex',ir,FS..'T2'..group('B')..row()..cell('A',{{'c','xyz'}})..FS,
    {'cell','field'},{'c','foreground'})
bad('t2-duplicate-row-property',ir,FS..'T2'..group('B')..row({{'c','f00'},{'c','0f0'}})..cell('A')..FS,
    {'row','record'},{'c','foreground'},{'duplicate','repeated'})
bad('t2-unterminated-group-metadata',ir,FS..'T2'..GS..E..'[c'..US..'00ff00',
    {'group','body'},nil,{'unterminated','terminator','unclosed','missing'})
bad('t2-metadata-cannot-follow-cell-text',ir,FS..'T2'..group('B')..row()..US..'A'..metadata({{'c','f00'}})..FS,
    {'cell','field'})

local html='<!doctype html><html><body><table class="ignored"><thead><tr><th colspan="9">h1</th><th>h2</th></tr></thead>'
    ..'<tbody><tr onclick="ignored"><td rowspan="7" title="ignored">A&amp;B<em>&lt;tag&gt;</em></td>'
    ..'<td data-any="ignored">Q&#x1F4A9;&copy;</td></tr></tbody></table></body></html>'
bytes('html-text-entities-and-ignored-attributes',{'--to','csv'},html,'h1,h2\nA&B<tag>,Q💩©\n')
bytes('html-textarea-reads-text-without-interpreting-tags',{'--from','html','--to','csv'},
    '<table><tr><td><textarea>\nSaved &amp; <table>text</textarea></td></tr></table>',
    'Saved & <table>text\n')
bytes('detect-csv-quoted-complete-html-cell',{'--to','csv'},
    'a,b\n"<table><tr><td>x</td></tr></table>",y\n',
    'a,b\n<table><tr><td>x</td></tr></table>,y\n')
bytes('detect-csv-quoted-partial-html-cell',{'--to','csv'},
    'a,b\n"<table>",y\n','a,b\n<table>,y\n')
bytes('detect-leading-html-bom-whitespace-and-comma',{'--to','csv'},
    '\239\187\191 \t\n<table><tr><th>h1</th><th>h2</th></tr><tr><td>A,B</td><td>C</td></tr></table>',
    'h1,h2\n"A,B",C\n')
bytes('html-nested-inert-templates-do-not-expose-tables',{'--from','html','--to','csv'},
    '<template><template></template><table><tr><td>hidden</td></tr></table></template>'
        ..'<table><tr><td>visible</td></tr></table>','visible\n')
styled('html-effective-channel-inheritance',{'--from','html','--to','ir'},
    '<table style="color:#f00;background-color:#123456"><thead style="color:#00f"><tr><th>h</th></tr></thead>'
    ..'<tbody style="color:#0f0"><tr style="background-color:#abc"><td style="color:#F80">A</td></tr>'
    ..'<tr><td>B</td></tr></tbody></table>',
    {{text='h',c='0000ff',bgc='123456'},{text='A',c='ff8800',bgc='aabbcc'},{text='B',c='00ff00',bgc='123456'}})
local unsafe_text='<img src=x onerror=alert(1)>&copy; A&B "quoted"'
local unsafe_csv=H.csv({{'header'},{unsafe_text}})
add('html-output-escapes-cell-text',{'--from','csv','--to','html'},unsafe_csv,
    {html_output=true,forbidden_markup={'<img','<script'},roundtrip={from='html',to='csv',output=unsafe_csv}})
local output_color=FS..'T2'..group('B')..row()..cell('A',{{'c','f00'},{'bgc','0f0'}})..FS
local output_cells={{text='A',c='ff0000',bgc='00ff00'}}
add('html-output-retains-both-color-channels',{'--from','ir','--to','html'},output_color,
    {html_output=true,forbidden_markup={},roundtrip={from='html',to='ir',ir_cells=output_cells}})
add('ansi-output-retains-visible-cell-colors',{'--from','ir','--to','ansi','--color','always'},output_color,
    {stderr='table: visual output may clip, pad, or sanitize cell contents\n',
        roundtrip={args={'--from','ansi','--to','ir','--allow-lossy'},ir_cells=output_cells}})
bad('html-invalid-color-is-scoped',{'--from','html','--to','ir'},
    '<table><tr><td style="color:#xyz">A</td></tr></table>',{'cell','field','td'},{'color','foreground'})
bad('html-css-nbsp-is-not-whitespace',{'--from','html','--to','ir'},
    '<table><tr><td style="color:\194\160red">A</td></tr></table>',{'cell','field','td'},{'color','foreground'})
bad('html-physical-ragged-rows',{'--from','html','--to','csv'},
    '<table><tr><th>a</th><th>b</th></tr><tr><td colspan="2">x</td></tr></table>')
bad('html-multiple-tables-ambiguous',{'--from','html','--to','csv'},
    '<table><tr><td>A</td></tr></table><table><tr><td>B</td></tr></table>')

styled('ansi-base-and-bright-palette',ansi,ansi_table({
    E..'[31mA'..E..'[0m',E..'[91mB'..E..'[0m',E..'[44mC'..E..'[0m',E..'[104mD'..E..'[0m'}),
    {{text='A',c='800000'},{text='B',c='ff0000'},{text='C',bgc='000080'},{text='D',bgc='0000ff'}})
styled('ansi-indexed-cube-and-gray',ansi,ansi_table({E..'[38;5;196;48;5;244mA'..E..'[0m'}),
    {{text='A',c='ff0000',bgc='808080'}})
styled('ansi-rgb-semicolons',ansi,ansi_table({E..'[38;2;255;128;0;48;2;18;52;86mA'..E..'[0m'}),
    {{text='A',c='ff8000',bgc='123456'}})
styled('ansi-rgb-and-indexed-colons',ansi,ansi_table({E..'[38:2::17:34:51;48:5:196mA'..E..'[0m'}),
    {{text='A',c='112233',bgc='ff0000'}})
styled('ansi-channel-defaults-and-full-reset',ansi,
    ansi_table({E..'[31;44mA',E..'[39mB',E..'[49mC',E..'[31;44m'..E..'[0mD'}),
    {{text='A',c='800000',bgc='000080'},{text='B',bgc='000080'},{text='C'},{text='D'}})
styled('ansi-first-visible-run-and-warning',ansi,ansi_table({E..'[31mA'..E..'[32mB'..E..'[0m'}),
    {{text='AB',c='800000'}},{'color'})
bytes('unsupported-color-output-warns',{'--from','ir','--to','csv'},
    FS..'T2'..group('B')..row()..cell('A',{{'c','0f0'}})..FS,'A\n','table: color data was discarded\n')
vectors[#vectors].warning_flags=1

local function any_text(text,choices,words)
    for _,choice in ipairs(choices or {}) do
        local pattern=words and ('%f[%w]'..choice:gsub('(%W)','%%%1')..'%f[%W]') or choice
        if words and text:find(pattern) or not words and text:find(pattern,1,true) then return true end
    end
    return false
end
local function check_cells(wire,expected,context)
    local actual=effective_cells(wire)
    H.equal(#actual,#expected,context..': wrong cell count')
    for index,field in ipairs(expected) do for _,key in ipairs({'text','c','bgc'}) do
        assert(actual[index][key]==field[key],context..': cell '..index..' '..key
            ..' expected '..tostring(field[key])..', got '..tostring(actual[index][key]))
    end end
end
function M.cases() return H.copy(vectors) end
local function hex(value) return (value:gsub('.',function(byte) return string.format('%02x',byte:byte()) end)) end
local function canonical_json(value)
    if type(value)~='table' then return H.json.encode(value) end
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
        if case.roundtrip and case.roundtrip.output~=nil then
            case.roundtrip.output_hex,case.roundtrip.output=hex(case.roundtrip.output),nil
        end
    end
    return canonical_json({schema='table-html-color-vectors/v1',cases=cases})..'\n'
end
function M.run(binary)
    H.equal(H.read('tests/html-color-vectors.json'),M.vectors_json(),'tracked HTML/color vectors are stale')
    local names={}
    for _,case in ipairs(vectors) do
        assert(not names[case.name],'duplicate HTML/color case name'); names[case.name]=true
        local result=H.run(binary,case.args,case.input)
        local context='HTML/color acceptance '..case.name
        assert(result.signal==0,context..': crashed')
        if case.error then
            assert(result.rc~=0 and result.stderr~='',context..': rejection missing')
            H.equal(result.stdout,'',context..': partial stdout on rejection')
            local diagnostic=result.stderr:lower():gsub('^table:%s*','')
            if case.error_scope then assert(any_text(diagnostic,case.error_scope),context..': error must identify scope: '..result.stderr) end
            if case.error_properties then assert(any_text(diagnostic,case.error_properties,true),context..': error must identify property: '..result.stderr) end
            if case.error_any then assert(any_text(diagnostic,case.error_any),context..': wrong error reason: '..result.stderr) end
        else
            assert(result.rc==0,context..': '..result.stderr)
            if case.warning_contains then
                for _,text in ipairs(case.warning_contains) do assert(result.stderr:lower():find(text,1,true),context..': warning missing') end
            else H.equal(result.stderr,case.stderr or '',context..': unexpected stderr') end
            if case.output~=nil then H.equal(result.stdout,case.output,context)
            elseif case.ir_cells then
                check_cells(result.stdout,case.ir_cells,context)
            elseif case.roundtrip then
                assert(result.stdout~='',context..': empty generated output')
                if case.html_output then
                    assert(result.stdout:lower():find('<table[%s>]'),context..': no generated table')
                    for _,text in ipairs(case.forbidden_markup) do assert(not result.stdout:lower():find(text,1,true),context..': unescaped cell markup') end
                end
                local args=case.roundtrip.args or {'--from',case.roundtrip.from,'--to',case.roundtrip.to}
                local restored=H.run(binary,args,result.stdout)
                assert(restored.rc==0 and restored.signal==0,context..': generated output cannot be read')
                if case.roundtrip.ir_cells then check_cells(restored.stdout,case.roundtrip.ir_cells,context..': roundtrip')
                else H.equal(restored.stdout,case.roundtrip.output,context..': generated output changed cell text') end
                H.equal(restored.stderr,'',context..': unexpected roundtrip warning')
            else error(context..': no oracle') end
        end
    end
    print('HTML/color acceptance passed: '..#vectors..' cases for '..binary)
end
return M

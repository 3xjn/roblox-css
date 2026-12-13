--!optimize 2
-- Run in the gallery client. Compare the internal read-only path with both
-- public edge operations, including source ranges and hanging metadata.
local css = game.ReplicatedStorage.RobloxStylingDemo.Css
local whitespace = require(css.Whitespace)
local edges = require(css.LineWhitespace)
local content = require(css.TextContent)
local wrap = require(css.TextWrap)
local node = {children={}}
local function process(text, mode, overflow)
	local policy={collapse=mode,wrap="wrap",wrapStyle="auto",overflowWrap=overflow or "normal"}
	local atoms,why=whitespace.process({{source=node,text=text,policy=policy}})
	assert(atoms,why)
	for _,atom in atoms do table.freeze(atom) end
	return table.freeze(atoms)
end
for byte=0,255 do
	assert(content.hasHardBreak(string.char(byte))==(byte>=10 and byte<=13))
end
for _,code in {0x85,0x2028,0x2029} do assert(content.hasHardBreak(utf8.char(code))) end
local cases=0
for _,mode in {"collapse","preserve-breaks","preserve","break-spaces"} do
	for _,text in {"", "   "," a  b "," a\t ","a\n b","a\u{1680}","a\u{2002}"," \u{200e} x \u{200f} ","é  東","a\u{2028}b"} do
		local source=process(text,mode)
		local copy,reason=edges.trimStart(source)
		if copy then copy,reason=edges.trimEnd(copy) end
		local view,why=edges.trimForRead(source)
		assert(why==reason and (view~=nil)==(copy~=nil))
		if view then
			assert(#copy==#view)
			for i,atom in view do
				assert(copy[i]~=source[i] and copy[i]~=atom)
				for key,value in copy[i] do assert(value==atom[key],key) end
				if source[i].discarded==atom.discarded then assert(atom==source[i]) end
			end
			for _,ending in {"soft","forced","end"} do
				local a,x=edges.classifyHanging(copy,ending)
				local b,y=edges.classifyTrimmed(view,ending)
				assert(x==y and (a~=nil)==(b~=nil))
				for k,v in a or {} do assert(b[k]==v) end
				for k,v in b or {} do assert(a[k]==v) end
			end
		end
		cases+=1
	end
end
local style={properties={
	["font-size"]={{kind="dimension",value="12",unit="px"}},
	["line-height"]={{kind="number",value="1"}},
},unresolved={},priorities={},variables={}}
local context={width=4,nativeTextLine=true,fonts={resolveStyle=function() return {font=Font.fromEnum(Enum.Font.Arial)} end}}
local function check(text,overflow,expected)
	local lines,why=wrap.resolve(node,style,process(text,"collapse",overflow),context)
	assert(lines,why)
	local actual={}
	for _,line in lines do table.insert(actual,line.runs[1].text) end
	assert(table.concat(actual,"|")==expected,table.concat(actual,"|"))
end
context.measureText=function(text)
	-- A later shaped boundary can fit after an earlier boundary overflowed.
	return Vector2.new(if text=="a b" then 6 elseif text=="a b c" then 4 else #text,12)
end
check("a b c d","normal","a b c|d")
check("ab cd ef","normal","ab|cd|ef")
check("abcdefgh","normal","abcdefgh")
check("abcdefgh","anywhere","abcd|efgh")
local requests={}
context.measureText=function(text)
	requests[text]=true
	if text=="ab" then return nil,"pending-text-measurement" end
	return Vector2.new(#text,12)
end
local lines,why=wrap.resolve(node,style,process("ab cd ef","collapse"),context)
assert(not lines and why=="pending-text-measurement" and requests["ab cd"])
return {trimming=cases,wrapping=5}

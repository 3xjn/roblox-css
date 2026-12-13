--!optimize 2
local css = game.ReplicatedStorage.RobloxStylingDemo.Css
local typography = require(css.Typography)
local glyph = require(css.GlyphStyle)
local fonts = require(css.Fonts).create()
local style = {unresolved={},properties={
	color={{kind="word",value="currentcolor"}},
	["font-size"]={{kind="dimension",value="14",unit="px"}},
	["line-height"]={{kind="number",value="1.5"}},
}}
local metrics = {ascent=0.98,descent=0.28}
fonts:register("sans-serif",Enum.Font.BuilderSans,metrics)
local function check(expected)
	assert(typography.fontSize(style) == 14 and typography.lineHeight(style,metrics) == 21)
	local paint, failure = glyph.resolve(style,fonts,{inheritedColor={r=0,g=0,b=0,alpha=1}})
	assert(paint,failure)
	assert(paint.size == expected, tostring(paint.size))
	local node = {children={}}
	local line, reason = require(css.TextLine).resolve(node,style,{
		{source=node,text="E",codepoint=69,kind="text",policy={wrap="nowrap"}},
	},{
		fonts=fonts,width=200,nativeTextLine=true,
		measureText=function(text,shape)
			assert(text=="E" and shape.size==paint.size)
			return Vector2.new(60,shape.size)
		end,
	})
	assert(line,reason)
	assert(line.height==21 and line.advance==60)
end
check(14)
metrics.nativeSizeBias = 1
local release = fonts:register("sans-serif",Enum.Font.BuilderSans,metrics)
check(17)
assert(typography.nativeTextSize(0,metrics)==0)
assert(typography.nativeTextSize(16,metrics)==19)
assert(typography.nativeTextSize(14.5,nil)==14.5)
assert(not pcall(typography.nativeTextSize,14,{nativeSizeBias=1}))
release()
check(14)
metrics.nativeAdvanceSize = 100
local reset = fonts:register("sans-serif",Enum.Font.BuilderSans,metrics)
local function resolve(measure, geometry)
	local node = {children={}}
	return require(css.TextLine).resolve(node,style,{
		{source=node,text="E",codepoint=69,kind="text",policy={wrap="nowrap"}},
	},{fonts=fonts,width=200,nativeTextLine=true,measureText=measure,geometry=geometry})
end
local requested = {}
local function sample(text,shape)
	assert(text=="E" and shape.features=="" and shape.direction=="ltr")
	table.insert(requested,shape.size)
	return Vector2.new(if shape.size==17 then 11 else 61,shape.size)
end
local line = assert(resolve(sample))
assert(table.concat(requested,",")=="17,100")
assert(math.abs(line.advance - 61 * 14 * 1.26 / 101) < 1e-6)
assert(line.height==21 and line.runs[1].width==11)
local tall = assert(resolve(function(_,shape) return Vector2.new(shape.size,25) end))
assert(tall.height==21 and tall.runs[1].height==25 and tall.runs[1].y==-2)
local failed, failure = resolve(function(_,shape)
	if shape.size==100 then return nil,"sample-failure" end
	return Vector2.new(11,17)
end)
assert(not failed and failure=="sample-failure")
table.clear(requested)
local missing, reason = resolve(function(text,shape)
	sample(text,shape)
	return nil,"pending-text-measurement"
end)
assert(not missing and reason=="pending-text-measurement" and table.concat(requested,",")=="17,100")
table.clear(requested)
local custom = assert(resolve(sample,function()
	return {advance=12,ascent=12,descent=3,nativeHeight=17,nativeBaseline=12}
end))
assert(custom.advance==12 and #requested==1 and requested[1]==17)
reset()
check(14)
return true

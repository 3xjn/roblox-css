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
return true

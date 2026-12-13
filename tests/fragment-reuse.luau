--!optimize 2
-- Run in the gallery client. Exercise the same full-tree invalidation proof
-- as a sibling mounting while an existing control changes its attributes.
local css = game.ReplicatedStorage.RobloxStylingDemo.Css
local measurements = require(css.BlockMeasurements)
local fragments = require(css.FormattingFragments)
local normalize = require(css.Parent.CssReact.Html).normalizeStyle
local toInline = require(css.Parent.CssReact.StyleObjects).toInline
local gui = Instance.new("ScreenGui")
gui.Parent = game.Players.LocalPlayer.PlayerGui
local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(320,180)
frame.Parent = gui
local host = require(css.NativeHost).create(frame,{version=1,nodes={},properties={}}, {})
local ok, result = pcall(function()
	local function block(height)
		return {tag="div",inlineStyle=toInline(normalize({display="block",height=height,width="80px"}))}
	end
	local root = host:add(block("160px"))
	local first = host:add(block("20px"),root)
	local item = host:add(block("40px"),root)
	local scene,plan = host._scene,nil
	host._scene=function(snapshot)
		local current,why = scene(snapshot)
		plan=current
		return current,why
	end
	local function flush()
		plan=nil
		assert(host:flushSync())
		return assert(plan.boxes[item])
	end
	local original=flush()
	local origin=assert(fragments.origin(original))
	assert(table.isfrozen(original.metrics) and table.isfrozen(original.metrics.padding))
	local y=original.y
	host:setAttribute(item,"aria-expanded","true")
	host:setState(item,"hover",true)
	host:update(first,block("50px"))
	host:add(block("4px"),root)
	local moved=flush()
	assert(moved~=original and fragments.origin(moved)==origin and moved.metrics==original.metrics)
	assert(original.y==y and moved.y==y+30,"Retained placement leaked across parent layouts")
	host:update(item,block("36px"))
	host:add(block("4px"),root)
	local resized=flush()
	assert(resized.height==36 and fragments.origin(resized)~=origin)

	local cache=measurements.create()
	local snapshot={roots={root},styles={},viewport=frame.AbsoluteSize,layoutRevision=1,initialFontSize=16}
	snapshot.styles[root]=host:getComputedStyle(root)
	for _,child in root.children do snapshot.styles[child]=host:getComputedStyle(child) end
	local function update(inputs,scope)
		local _,_,entries=measurements.prepare(cache,snapshot,inputs,scope)
		return entries[item],entries[root]
	end
	local inputs={attributes={src=true},states={checked=true}}
	local function change(contract,key,value,isState,reuse)
		local old,parent=update(contract,true)
		if isState then host:setState(item,key,value) else host:setAttribute(item,key,value) end
		local new,ancestor=update(contract,true)
		assert((old==new)==reuse and (parent==ancestor)==reuse,key)
	end
	change(inputs,"data-unused","1",false,true)
	change(inputs,"hover",false,true,true)
	change(inputs,"checked",true,true,false)
	change(inputs,"src","a",false,false)
	change(nil,"data-unused","2",false,false)
	change(nil,"hover",true,true,false)
	local scoped=update(inputs,true)
	local broad=update(inputs,false)
	assert(scoped~=broad)
	host:setAttribute(item,"placeholder","new text")
	assert(update(inputs,false)~=broad)
	return {placement=moved.y-y,dependencies=8}
end)
host:destroy()
gui:Destroy()
assert(ok,result)
return result

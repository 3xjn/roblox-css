--!optimize 2
-- Studio client. Exercise the formatter, committed geometry and playback API.
local css = game.ReplicatedStorage.RobloxStylingDemo.Css
local react = css.Parent.CssReact
local normalize = require(react.Html).normalizeStyle
local inline = require(react.StyleObjects).toInline
local root = Instance.new("ScreenGui")
root.Parent = game.Players.LocalPlayer.PlayerGui
local parent = Instance.new("Frame")
parent.Size = UDim2.fromOffset(400, 300)
parent.BackgroundTransparency = 1
parent.Parent = root
local host = require(css.NativeHost).create(parent, {version=1,nodes={},properties={}}, {})
local function add(owner, props)
	return host:add({tag="div",inlineStyle=inline(normalize(props))},owner)
end
local function run()
	local frame = add(nil, {display="block",width="300px"})
	local props = {display="block",width="60px",height="0px",overflow="hidden",
		transitionProperty="height, width",transitionDuration="300ms",transitionTimingFunction="linear"}
	local box = add(frame,props)
	local child = add(box,{display="block",height="100px",width="50px"})
	local row = add(frame,{display="block",height="12px"})
	local function update()
		host:setInlineStyle(box,inline(normalize(props)))
		assert(host:flushSync())
	end
	local function geometry()
		local view = assert(host:getGuiObject(box))
		local nextRow = assert(host:getGuiObject(row))
		local h = assert(host:getLayoutBox(box)).height
		assert(math.abs(nextRow.AbsolutePosition.Y-view.AbsolutePosition.Y-h)<=1, "Sibling layout lag")
		assert(host:getLayoutBox(child).height==100,"Child was scaled instead of clipped")
		return h
	end
	assert(host:flushSync())
	assert(geometry()==0 and #host:getPlaybacks(box)==0)
	props.height="100px"
	update()
	local handle=assert(host:getPlaybacks(box)[1],"Missing height playback")
	assert(handle.state()=="running" and host:getPlaybacks(frame,true)[1]==handle and #host:getPlaybacks(frame)==0)
	task.wait(.09)
	local intermediate = geometry()
	assert(intermediate>0 and intermediate<100,"Missing intermediate height")
	props.zIndex=2
	update()
	assert(host:getPlaybacks(box)[1]==handle,"Unrelated paint restarted transition")
	local sampled = geometry()
	props.zIndex=3
	update()
	assert(geometry()==sampled,"Same-frame style changes advanced layout motion")
	props.height="0px"
	update()
	local reverse=assert(host:getPlaybacks(box)[1])
	assert(handle.state()=="canceled" and reverse.timing().duration<.3,"Expected shortened reversal")
	task.wait(.36)
	assert(geometry()==0 and reverse.state()=="finished")
	props.width="140px"
	props.height="80px"
	update()
	local both=host:getPlaybacks(box)
	assert(#both==2,"Expected two independent dimensions")
	local style=host:getComputedStyle(box)
	host:invalidateScene(false)
	assert(host:flushSync())
	assert(host:getComputedStyle(box)==style,"Repeated layout lost the committed sample")
	task.wait(.36)
	assert(geometry()==80 and host:getLayoutBox(box).width==140)
	props.height="auto"
	update()
	assert(geometry()==100 and #host:getPlaybacks(box)==0,"Intrinsic height must use normal formatting")
	props.height="40px"
	update()
	props.display="none"
	props.height="80px"
	update()
	assert(#host:getPlaybacks(box)==0, "Hidden element cannot animate")
	props.display="block"
	props.height="40px"
	update()
	assert(geometry()==40 and #host:getPlaybacks(box)==0,"A newly rendered box has no previous size")
	props.height="10px"
	update()
	local last=assert(host:getPlaybacks(box)[1])
	host:remove(box)
	assert(host:flushSync())
	assert(last.state()=="canceled" and #host:getPlaybacks(frame,true)==0)
	return {intermediate=intermediate,reverseSeconds=reverse.timing().duration,removed=last.state()}
end
local ok,result=pcall(run)
host:destroy()
root:Destroy()
if not ok then error(result) end
return result

--!optimize 2
-- Run in a Studio client with RobloxStylingDemo.Css installed.
local css = game.ReplicatedStorage.RobloxStylingDemo.Css
local host = require(css.NativeHost)
local colors = require(css.Colors)
for _, literal in {"#F08", "#F08a", "#FF0088", "#ff0088AA"} do
	local value = assert(colors.resolve({{kind="word",value=literal}},{}))
	assert(value.r==1 and value.g==0 and value.b==8/15)
	assert(value.alpha==(if #literal==5 or #literal==9 then 2/3 else 1))
end
for _, literal in {"#1", "#fff00", "#rrff00", "#000000000"} do
	assert(not colors.resolve({{kind="word",value=literal}},{}))
end
local react = css.Parent.CssReact
local normalize = require(react.Html).normalizeStyle
local toInline = require(react.StyleObjects).toInline
do
	local layout = require(css.LayoutStyles)
	local root = require(css.StyleRoot).createRoot({version=1,nodes={},properties={}}, {})
	local parent = root:add({tag="div"})
	local child = root:add({tag="span",inlineStyle=toInline(normalize({width="inherit",left="inherit"}))},parent)
	local sibling = root:add({tag="span"},parent)
	local overridden = root:add({tag="span",inlineStyle=toInline(normalize({color="#00ff00",width="5px"}))},parent)
	local descendant = root:add({tag="span"},sibling)
	local initialOverride
	local function change(width,left,color)
		root:update(parent,{inlineStyle=toInline(normalize({width=width,left=left,color=color or "#ff0000"}))})
		assert(root:flushSync())
		local current = root:getComputedStyle(parent)
		local inherited = root:getComputedStyle(child)
		local own = root:getComputedStyle(overridden)
		initialOverride = initialOverride or own
		assert(layout.sameTokens(own.properties.color,initialOverride.properties.color))
		assert(layout.sameTokens(own.properties.width,initialOverride.properties.width))
		for _,node in {child,sibling,descendant} do
			assert(layout.sameTokens(root:getComputedStyle(node).properties.color,current.properties.color))
		end
		for _,field in {"width","left"} do
			assert(layout.sameTokens(inherited.properties[field],current.properties[field]),"stale "..field)
		end
		return current,root:getComputedStyle(sibling)
	end
	local initial, untouched = change("20%","10%")
	local wider, stable = change("30%","10%")
	assert(layout.sameProjection(initial,wider,nil,nil)==false)
	assert(layout.sameProjection(initial,wider,"width",nil)==true)
	assert(layout.sameProjection(initial,wider,nil,{left=true})==true)
	assert(layout.sameProjection(initial,wider,nil,{width=true})==false)
	assert(stable==untouched)
	local shifted = change("20%","35%")
	assert(not layout.sameExcept(wider,shifted,"left") and not layout.sameExcept(wider,shifted,"width"))
	assert(layout.sameExcept(initial,shifted,"left"))
	local original = change("20%","10%")
	assert(layout.same(initial,original))
	local fresh, recolored = change("40%","10%","#0000ff")
	assert(layout.sameProjection(original,fresh,nil,nil)==nil and recolored~=untouched)
	local pixels = change("70px","10%","#0000ff")
	assert(layout.sameProjection(fresh,pixels,nil,nil)==nil)
	change("35px","20px","#ff0000")
	change("70px","10%","#0000ff")
	root:destroy()
end
local root = Instance.new("ScreenGui")
root.Parent = game.Players.LocalPlayer.PlayerGui
local function make()
	local parent = Instance.new("Frame")
	parent.Size = UDim2.fromOffset(480, 120)
	parent.BackgroundTransparency = 1
	parent.Parent = root
	local instance = host.create(parent, {version = 1, nodes = {}, properties = {}}, {})
	local inputs = {}
	local function add(container, props)
		local node = instance:add({tag = "div",inlineStyle=toInline(normalize(props))}, container)
		inputs[node] = props
		return node
	end
	local frame = add(nil, {position="relative", width="100%", height="60px", display="block"})
	local bar = add(frame, {width="20%", height="4px", display="block", ["min-width"]="6px"})
	local anchor = add(frame, {position="absolute", left="20%", top="10px", width="12px", height="12px"})
	local child = add(anchor, {position="absolute", left="50%", top="0px", width="2px", height="2px"})
	local fixed = add(anchor, {position="fixed", left="8px", top="10px", width="6px", height="6px"})
	local scene = instance._scene
	local result = {parent=parent, host=instance, nodes={frame,bar,anchor,child,fixed}}
	function result:set(index, name, value)
		local node = self.nodes[index]
		inputs[node][name] = value
		instance:setInlineStyle(node,toInline(normalize(inputs[node])))
	end
	instance._scene = function(snapshot)
		local plan, reason = scene(snapshot)
		result.plan = plan
		return plan, reason
	end
	assert(instance:flushSync())
	return result
end
local fast, reference = make(), make()
local count, hits, placements = 0, 0, 0
local function check(amount, mutate, expectReuse)
	local original = fast.plan.boxes[fast.nodes[1]]
	local previous = fast.host._renderer._boxCache.keys[fast.nodes[3]]
	for _, tree in {fast,reference} do
		if mutate then mutate(tree) end
		tree:set(2,"width",amount)
		tree:set(3,"left",amount)
		if tree == reference then
			tree.host._clearSceneCache()
			tree.host._styles:invalidate()
			tree.host._renderer._boxCache = nil
			table.clear(tree.host._renderer._paintCache)
		end
		assert(tree.host:flushSync())
	end
	for i,node in fast.nodes do
		local a = fast.plan.boxes[node]
		local b = reference.plan.boxes[reference.nodes[i]]
		for _,key in {"x","y","width","height"} do
			assert(math.abs(a[key]-b[key]) < 1e-6, amount .. " mismatch on " .. i .. " " .. key)
		end
		local view, other = fast.host:getGuiObject(node), reference.host:getGuiObject(reference.nodes[i])
		assert((view.AbsolutePosition - other.AbsolutePosition).Magnitude < 0.001
			and (view.AbsoluteSize - other.AbsoluteSize).Magnitude < 0.001, amount .. " native mismatch on " .. i)
	end
	if expectReuse then
		local current = fast.host._renderer._boxCache.keys[fast.nodes[3]]
		if previous and current and current.base.nativePaint == previous.base.nativePaint then
			assert(current.base ~= previous.base and current.base.position ~= previous.base.position)
			placements += 1
		end
		assert(fast.plan.boxes[fast.nodes[1]] == original, "unnecessary layout at " .. amount)
		hits += 1
	end
	count += 1
end
local ok, reason = pcall(function()
	for _, value in {"0%", "0.25%", "23.5%", "50%", "100%", "120%", "1%"} do check(value,nil,true) end
	assert(placements > 0, "No moved box reused paint")
	check("20%",function(t) t:set(3,"top","25%") end,false)
	check("55%",function(t) t:set(3,"top","50%") end,false)
	check("60%",function(t) t:set(3,"width","24px") end,false)
	check("61%",function(t) t:set(3,"backgroundColor","#ff0000") end,false)
	check("62%",function(t) t:set(3,"backgroundColor","#0000ff") end,false)
	local anchor = fast.host:getGuiObject(fast.nodes[3])
	assert(anchor.BackgroundColor3==Color3.fromRGB(0,0,255),"moved box retained stale paint")
	check("63%",nil,true)
	check("25%",function(t) t:set(1,"width","300px") end,false)
	check("75%",nil,true)
	check("50%",function(t) t:set(2,"marginLeft","auto") end,false)
	check("55%",nil,false)
	check("40px",nil,false)
	check("70%",nil,false)
end)
fast.host:destroy()
reference.host:destroy()
root:Destroy()
assert(ok, reason)
return {cases=count, reused=hits, placements=placements}

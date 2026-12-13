--!optimize 2
-- Run in a Studio client with RobloxStylingDemo.Css installed.
local css = game.ReplicatedStorage.RobloxStylingDemo.Css
local host = require(css.NativeHost)
local react = css.Parent.CssReact
local normalize = require(react.Html).normalizeStyle
local toInline = require(react.StyleObjects).toInline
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
local count, hits = 0, 0
local function check(amount, mutate, expectReuse)
	local original = fast.plan.boxes[fast.nodes[1]]
	for _, tree in {fast,reference} do
		if mutate then mutate(tree) end
		tree:set(2,"width",amount)
		tree:set(3,"left",amount)
		if tree == reference then tree.host._clearSceneCache() end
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
		assert(fast.plan.boxes[fast.nodes[1]] == original, "unnecessary layout at " .. amount)
		hits += 1
	end
	count += 1
end
local ok, reason = pcall(function()
	for _, value in {"0%", "0.25%", "23.5%", "50%", "100%", "120%", "1%"} do check(value,nil,true) end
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
return {cases=count, reused=hits}

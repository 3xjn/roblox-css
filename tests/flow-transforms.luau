--!optimize 2
-- Studio client. Compare a warm flow fragment with a fresh positioned layout.
local css = game.ReplicatedStorage.RobloxStylingDemo.Css
local host = require(css.NativeHost)
local flex = require(css.FlexScene)
local normalize = require(css.Parent.CssReact.Html).normalizeStyle
local toInline = require(css.Parent.CssReact.StyleObjects).toInline
local root = Instance.new("ScreenGui")
root.Parent = game.Players.LocalPlayer.PlayerGui

local function make()
	local parent = Instance.new("Frame")
	parent.Size = UDim2.fromOffset(480, 120)
	parent.Parent = root
	local instance = host.create(parent, {version = 1, nodes = {}, properties = {}}, {})
	local function add(container, props)
		return instance:add({tag = "div", inlineStyle = toInline(normalize(props))}, container)
	end
	local frame = add(nil, {position = "relative", display = "flex", width = "400px", height = "80px"})
	add(frame, {width = "40px", height = "12px"})
	local subject = add(frame, {display = "flex", width = "100px", height = "24px"})
	local child = add(subject, {position = "absolute", left = "50%", top = "4px", width = "10px", height = "8px"})
	assert(instance:flushSync())
	return {host = instance, frame = frame, subject = subject, child = child}
end

local fast, reference = make(), make()
local resolves, checks = 0, 0
local resolve = flex.resolve
flex.resolve = function(node, ...)
	if node == fast.frame or node == fast.subject then resolves += 1 end
	return resolve(node, ...)
end
local function check(changes, resize)
	local before = resolves
	local props = {display = "flex", width = if resize then "120px" else "100px", height = "24px"}
	-- Append transforms without changing the cascade order of size declarations.
	local style = require(css.Parent.CssReact.StyleObjects).merge(normalize(props), normalize(changes))
	for _, tree in {fast, reference} do
		tree.host:setInlineStyle(tree.subject, toInline(style))
		if tree == reference then tree.host._clearSceneCache() end
		assert(tree.host:flushSync())
	end
	for _, key in {"subject", "child"} do
		local a = fast.host:getGuiObject(fast[key])
		local b = reference.host:getGuiObject(reference[key])
		assert((a.AbsolutePosition - b.AbsolutePosition).Magnitude < 0.01, key .. " position")
		assert((a.AbsoluteSize - b.AbsoluteSize).Magnitude < 0.01, key .. " size")
		assert(a.AbsoluteRotation == b.AbsoluteRotation, key .. " rotation")
	end
	if resize then
		assert(resolves > before, "missed sizing change")
	else
		assert(resolves == before, "reformatted flex on transform " .. checks)
	end
	checks += 1
end
local ok, reason = pcall(function()
	local initial = fast.host:getGuiObject(fast.child).AbsolutePosition
	check({rotate = "90deg"})
	assert(math.abs(fast.host:getGuiObject(fast.subject).AbsoluteRotation) == 90, "missing rotation")
	assert((fast.host:getGuiObject(fast.child).AbsolutePosition - initial).Magnitude > 10, "stale containing block")
	check({rotate = "180deg"})
	check({translate = "10px 5px"})
	check({transform = "translateX(25%)"})
	check({scale = "1.2"})
	check({})
	assert((fast.host:getGuiObject(fast.child).AbsolutePosition - initial).Magnitude < 0.01, "stale reset")
	check({rotate = "45deg"}, true)
end)
flex.resolve = resolve
fast.host:destroy()
reference.host:destroy()
root:Destroy()
assert(ok, reason)
return {checks = checks, resolves = resolves}

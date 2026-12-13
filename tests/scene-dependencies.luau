--!optimize 2
-- Run in the gallery client. Check both dependency identity and native paint.
local css = game.ReplicatedStorage.RobloxStylingDemo.Css
local dependencies = require(css.SceneDependencies)
local root, middle, leaf = {}, {}, {}
middle.parent, leaf.parent = root, middle
local function style(color, failure)
	return {properties={color=color}, unresolved={color=failure}}
end
local red = {{kind="word",value="red"}}
local styles = {[root]=style(red), [middle]=style(nil), [leaf]=style(nil)}
local previous
local function update()
	local read, paths = dependencies.create(styles, previous)
	local path = read(leaf)
	previous = paths
	return path
end
local initial = assert(update())
local before = previous[root]
styles[root] = style(red)
styles[root].properties.width = {{kind="word",value="auto"}}
assert(update()==initial and previous[root]~=before)
styles[root] = style(red, "pending")
local pending = assert(update())
assert(pending~=initial)
styles[root] = style(red)
local resolved = assert(update())
assert(resolved~=pending)
styles[root] = nil
local missing = assert(update())
styles[root] = style(nil)
assert(update()~=missing)
middle.parent = nil
local detached = assert(update())
middle.parent = root
assert(update()~=detached)
root.parent = leaf
assert(update()==nil)

local normalize = require(css.Parent.CssReact.Html).normalizeStyle
local toInline = require(css.Parent.CssReact.StyleObjects).toInline
local gui = Instance.new("ScreenGui")
gui.Parent = game.Players.LocalPlayer.PlayerGui
local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(300,120)
frame.Parent = gui
local host = require(css.NativeHost).create(frame,{version=1,nodes={},properties={}}, {})
local function inline(color, background)
	return toInline(normalize({display="block",width="80px",height="32px",color=color,backgroundColor=background}))
end
local ok, failure = pcall(function()
	local parent = host:add({tag="div",inlineStyle=inline("#ff0000","#ffffff")})
	local child = host:add({tag="div",inlineStyle=inline("currentColor","currentColor")},parent)
	local function check(expected)
		local ready, reason = host:flushSync()
		assert(ready,reason)
		local view = assert(host:getGuiObject(child))
		assert(view.BackgroundColor3==expected and view.BackgroundTransparency==0,tostring(view.BackgroundColor3))
		return host._renderer._boxCache.keys[child].base
	end
	local first = check(Color3.new(1,0,0))
	host:setInlineStyle(parent,inline("#ff0000","#000000"))
	assert(check(Color3.new(1,0,0))==first,"Background edit invalidated descendant")
	host:setInlineStyle(parent,inline("#0000ff","#000000"))
	assert(check(Color3.new(0,0,1))~=first,"Foreground edit reused stale paint")
end)
host:destroy()
gui:Destroy()
assert(ok,failure)
return true

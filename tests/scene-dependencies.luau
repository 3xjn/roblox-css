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
	local prepare = require(css.ScenePreparation)
	local snapshot = {
		roots={parent}, viewport=Vector2.new(300,120), layoutRevision=1,
		styles={[parent]=host:getComputedStyle(parent)},
	}
	local function format(box, previous)
		return prepare.prepare({boxes={[parent]=box}}, snapshot, host._renderer._fonts,
			nil, nil, nil, nil, previous, {})
	end
	local box = table.clone(host._renderer._boxCache.keys[parent].base.source)
	box.zIndex = 2
	box.runs = {
		{text="a",x=0,y=0,width=8,height=16},
		{text="b",x=8,y=0,width=8,height=16,zIndex=4},
	}
	local result, why, previous = format(box)
	assert(result, why)
	local nextBox = table.clone(box)
	nextBox.zIndex = 9
	local changed, problem, cache = format(nextBox,previous)
	assert(changed,problem)
	local current = changed.boxes[parent]
	assert(previous.keys[parent].base ~= cache.keys[parent].base)
	assert(result.boxes[parent].runs[1].zIndex == 2 and current.runs[1].zIndex == 9)
	assert(current.runs[2].zIndex == 4 and current.nativePaint == result.boxes[parent].nativePaint)
	local invalid = table.clone(nextBox)
	invalid.zIndex = 1.5
	local rejected, reason = format(invalid,cache)
	assert(not rejected and reason == "invalid-native-stacking-rank")
	local ref = Vector2.new(80,32)
	local carrier = assert(prepare.rebasePaint(current,ref,cache,false))
	assert(prepare.rebasePaint(current,ref,cache,false)==carrier)
	assert(prepare.rebasePaint(current,ref+Vector2.one,cache,false)~=carrier)
	local group = assert(prepare.rebasePaint(current,ref,cache,true))
	assert(prepare.rebasePaint(current,ref,cache,true)==group)
	current.paint.groupClip = true
	assert(prepare.rebasePaint(current,ref,cache,true)~=group)

	local image = table.clone(box)
	image.kind, image.runs = "image", nil
	image.image = {source="rbxasset://textures/whiteCircle.png", natural={width=10,height=10}}
	local initialImage, failureImage, firstCache = format(image)
	assert(initialImage,failureImage)
	local same, _, secondCache = format(table.clone(image),firstCache)
	assert(same and firstCache.keys[parent].base == secondCache.keys[parent].base)
	image.image.natural.width = 20
	local resized, _, resizedCache = format(table.clone(image),secondCache)
	assert(resized and resizedCache.keys[parent].base ~= secondCache.keys[parent].base)
	image.image.source = "rbxasset://textures/blackBkg_round.png"
	local updated, _, updatedCache = format(table.clone(image),resizedCache)
	assert(updated and updatedCache.keys[parent].base ~= resizedCache.keys[parent].base)
	assert(updated.boxes[parent].image.source == image.image.source)
	image.image.useCurrentColor = true
	local tinted, _, tintedCache = format(table.clone(image),updatedCache)
	assert(tinted and tintedCache.keys[parent].base ~= updatedCache.keys[parent].base)
end)
host:destroy()
gui:Destroy()
assert(ok,failure)
return true

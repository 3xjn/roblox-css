--!optimize 2
-- Studio client. Drive both hosts with identical fractional CSS lengths.
local css = game.ReplicatedStorage.RobloxStylingDemo.Css
local react = css.Parent.CssReact
local normalize = require(react.Html).normalizeStyle
local inline = require(react.StyleObjects).toInline
local surface = Instance.new("ScreenGui")
surface.Parent = game.Players.LocalPlayer.PlayerGui
local function make(absolute)
	local mount = Instance.new("Frame")
	mount.Size = UDim2.fromOffset(480,360)
	mount.Parent = surface
	local host = require(css.NativeHost).create(mount, {version=1,nodes={},properties={}}, {})
	local tree = {host=host,nodes={},values={}}
	local function add(id,parent,values)
		tree.values[id] = values
		tree.nodes[id] = host:add({tag="div", inlineStyle=inline(normalize(values))},tree.nodes[parent])
	end
	local function column()
		return {display="flex",flexDirection="column",width="320px",rowGap="8px"}
	end
	if absolute then
		add("root",nil,{display="block",position="relative",width="320px",height="200px"})
		add("float","root",{display="block",position="absolute",right="8px",bottom="6px",width="50px",height="15px"})
	else
		add("root",nil,column())
		add("section","root",column())
		add("header","section",{display="block",height="30px"})
		add("stack","section",{display="block",width="100%"})
		for i=1,2 do
			add("item"..i,"stack",{display="block",paddingBottom="2px"})
			add("title"..i,"item"..i,{display="block",height="21px"})
			add("clip"..i,"item"..i,{display="block",height="15px",overflow="hidden"})
			add("child"..i,"clip"..i,{display="block",paddingTop="30px"})
		end
		add("end","stack",{display="block",height="24px"})
	end
	local scene=host._scene
	host._scene=function(snapshot)
		local plan,why=scene(snapshot)
		tree.plan=plan
		return plan,why
	end
	function tree:set(id,property,value)
		self.values[id][property]=value
		host:setInlineStyle(self.nodes[id],inline(normalize(self.values[id])))
	end
	assert(host:flushSync())
	return tree
end
local checks,hits=0,0
local function exercise(absolute)
	local fast,reference=make(absolute),make(absolute)
	local probe=if absolute then "root" else "title1"
	local function check(change, expected)
		local original=fast.plan.boxes[fast.nodes[probe]]
		for _,tree in {fast,reference} do
			change(tree)
			if tree==reference then tree.host._clearSceneCache() end
			assert(tree.host:flushSync())
		end
		checks+=1
		for id,node in fast.nodes do
			local other=reference.nodes[id]
			local a,b=fast.plan.boxes[node],reference.plan.boxes[other]
			for _,field in {"x","y","width","height"} do
				assert(math.abs(a[field]-b[field])<1e-6,checks.." "..id.." "..field)
			end
			local view,ref=fast.host:getGuiObject(node),reference.host:getGuiObject(other)
			assert((view.AbsolutePosition-ref.AbsolutePosition).Magnitude<0.01 and
				(view.AbsoluteSize-ref.AbsoluteSize).Magnitude<0.01 and view.ClipsDescendants==ref.ClipsDescendants,
				"Native mismatch "..checks.." "..id)
		end
		local reused=fast.plan.boxes[fast.nodes[probe]]==original
		assert(reused==expected, "Case "..checks.." expected reuse "..tostring(expected))
		if reused then hits+=1 end
	end
	for i=0,30 do
		check(function(tree)
			local amount=i*1.375
			if absolute then tree:set("float","width",amount.."px")
			else
				tree:set("clip1","height",amount.."px")
				tree:set("clip2","height",(51-amount).."px")
			end
		end,true)
	end
	if absolute then
		check(function(t) t:set("float","height","22.5px") end,true)
		check(function(t) t:set("root","width","265px");t:set("float","width","64px") end,false)
	else
		check(function(t) t:set("child1","height","50%") end,false)
		check(function(t) t:set("clip1","height","80px") end,false)
		check(function(t) t:set("child1","height",nil);t:set("stack","maxHeight","90px") end,false)
		check(function(t) t:set("clip1","height","50px") end,false)
	end
	fast.host:destroy()
	reference.host:destroy()
end
local ok,reason=pcall(function() exercise(false);exercise(true) end)
surface:Destroy()
assert(ok,reason)
return {cases=checks,reused=hits}

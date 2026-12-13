--!optimize 2
-- Compare a live incremental tree against a full recascade after each mutation.
local css = game.ReplicatedStorage.RobloxStylingDemo.Css
local root = require(css.StyleRoot)
local selectors = require(css.Selectors)
local function token(kind, value, children)
	return {kind=kind, value=value, children=children}
end
local function branch(...) return token("selector", "", {...}) end
local function attr(name) return {kind="attribute", attribute=name, value=""} end
local function pseudo(name, ...) return token("pseudo", ":"..name, {...}) end
local function comb(value) return token("combinator", value) end
-- Same final rule and match count, different rollback candidates. Warm each
-- plan on a twin before interleaving changes to the two selector inputs.
do
	local function choice(selector, value)
		return {kind="rule",selectors={{text=value,tokens={selector},specificity={0,1,0}}},
			children={{kind="declaration",property="--choice",value=value,
				tokens={token("word",value)},important=false,validity="valid"}}}
	end
	local r = root.createRoot({version=1,properties={},nodes={
		{kind="at-rule",name="layer",params="base",children={
			choice(attr("left"),"one"),choice(attr("right"),"two")}},
		choice(token("tag","div"),"revert-layer"),
	}})
	local function add(name)
		return r:add({tag="div",attributes={[name]=""}})
	end
	local a, b, c, d = add("left"), add("left"), add("right"), add("right")
	local function check(expected)
		assert(r:flushSync())
		for i,node in {a,b,c,d} do
			assert(r:getComputedStyle(node).variables["--choice"][1].value == expected[i], "wrong rollback")
		end
	end
	check({"one","one","two","two"})
	r:setAttribute(b,"left",nil)
	r:setAttribute(b,"right","")
	r:setAttribute(c,"right",nil)
	r:setAttribute(c,"left","")
	check({"one","two","one","two"})
	r:destroy()

	-- A relational selector may change while its guard is inactive. Both
	-- directions must be visible as soon as the media type changes.
	local guarded = root.createRoot({version=1,properties={},nodes={
		choice(token("tag","div"),"base"),
		{kind="at-rule",name="media",params="print",tokens={},
			condition={kind="media-type",name="print"},
			children={choice(pseudo("has",branch(attr("live"))),"active")}},
	}})
	local parent = guarded:add({tag="div"})
	local child = guarded:add({tag="div"},parent)
	local function expect(media, value)
		guarded:setEnvironment({mediaType=media,viewportWidth=800,viewportHeight=600})
		assert(guarded:flushSync())
		assert(guarded:getComputedStyle(parent).variables["--choice"][1].value == value,"stale guarded :has")
	end
	expect("screen","base")
	guarded:setAttribute(child,"live","")
	assert(guarded:flushSync())
	expect("print","active")
	expect("screen","base")
	guarded:setAttribute(child,"live",nil)
	expect("print","base")
	guarded:destroy()

	-- The first selector always matches. Its higher-specificity alternative
	-- can beat a later rule once both attribute reads become true.
	local alternative=choice(token("tag","div"),"alternative")
	table.insert(alternative.selectors,{text="[a][b]",tokens={attr("a"),attr("b")},specificity={0,2,0}})
	local site=root.createRoot({version=1,properties={},nodes={
		alternative,choice(attr("fallback"),"fallback"),
	}})
	local item=site:add({tag="div",attributes={fallback=""}})
	local function selected(value)
		assert(site:flushSync())
		assert(site:getComputedStyle(item).variables["--choice"][1].value==value,"stale selector specificity")
		return site._cascadeResults[item][""].selection.indices
	end
	local indices=selected("fallback")
	site:setAttribute(item,"b","")
	site:setAttribute(item,"a","")
	assert(selected("alternative")==indices,"attribute-only change rebuilt candidate index")
	site:setAttribute(item,"b",nil)
	assert(selected("fallback")==indices,"new dependency was not retained")
	site:setAttribute(item,"a",nil)
	site:setAttribute(item,"fallback",nil)
	assert(selected("alternative")==indices,"batched changes rebuilt candidate index")
	site:update(item,{className="changed"})
	assert(selected("alternative")~=indices,"class mutation reused old candidate index")
	site:destroy()
end
local nth = pseudo("nth-child")
nth.nth = {a=0,b=2,of={branch(attr("selected"))}}
local sheet = {version=1,nodes={},properties={}}
local function rule(name,...)
	table.insert(sheet.nodes,{
		kind="rule", selectors={{text=name,tokens={...},specificity={0,1,0}}},
		children={{kind="declaration",property="--"..name,value="1",tokens={{kind="number",value="1"}},important=false,validity="valid"}},
	})
end
rule("descendant",pseudo("has",branch(attr("live"))))
rule("direct",pseudo("has",branch(comb(">"),attr("live"))))
rule("peer",pseudo("has",branch(comb("+"),attr("selected"))))
rule("later",pseudo("has",branch(comb("~"),attr("selected"))))
rule("deep",pseudo("has",branch(comb("+"),attr("selected"),comb(" "),attr("live"))))
rule("following",attr("live"),comb("~"),token("tag","div"))
rule("item",attr("selected"),comb("+"),token("tag","div"))
rule("filtered",nth)
rule("empty",pseudo("empty"))
rule("last",pseudo("last-child"))
rule("first",pseudo("first-of-type"))
rule("hover",pseudo("hover"))
rule("inside",pseudo("focus-within"))
rule("pressed",pseudo("active"))
rule("nested",pseudo("not",branch(pseudo("is",branch(attr("live")),branch(pseudo("disabled"))))))
rule("ancestor",attr("selected"),comb(" "),token("class","target"))
rule("relational",pseudo("has",branch(pseudo("checked"))))
local any = token("universal","*")
local group = token("class","group")
rule("root",pseudo("root"))
rule("parent",group,comb(" > "),any)
rule("grand",pseudo("is",branch(group,comb(" "),any)))
rule("nestedParent",pseudo("where",branch(pseudo("is",branch(group,comb(">"),any)))))
rule("fallback",pseudo("is",branch(group,comb(">"),any),branch(attr("live"))))
rule("inverse",pseudo("not",branch(group,comb(">"),any)))
rule("adjacent",group,comb("+"),any)
local function make()
	local r = root.createRoot(sheet,{})
	local t = {r=r,nodes={}}
	function t:add(id,parent)
		self.nodes[id] = r:add({tag="div",className="target"},self.nodes[parent])
	end
	t:add(1)
	t:add(2,1)
	t:add(3,1)
	t:add(4,1)
	t:add(5,2)
	return t
end
local fast, reference = make(),make()
reference.r._sheet=table.clone(reference.r._sheet)
reference.r._sheet.selectorIndex=nil
local steps, comparisons = 0,0
local function winners(t,i)
	return t.r._cascadeResults[t.nodes[i]][""].winners
end
local function step(change)
	steps+=1
	for _,t in {fast,reference} do change(t.r,t.nodes,t) end
	reference.r:invalidate()
	assert(fast.r:flushSync())
	assert(reference.r:flushSync())
	for i in fast.nodes do
		local a,b=winners(fast,i),winners(reference,i)
		for _,rule in sheet.nodes do
			local key=rule.children[1].property
			assert((a[key]~=nil)==(b[key]~=nil),("step %d node %d stale %s"):format(steps,i,key))
			local expected = selectors.matches(rule.selectors[1].tokens,fast.nodes[i],fast.nodes[1])
			assert((a[key]~=nil)==expected,("step %d node %d prepared %s"):format(steps,i,key))
			comparisons+=1
		end
	end
end
local ok,why=pcall(function()
	-- Replace the first successful :has witness in the same commit. The
	-- declarations stay identical, but removing the new witness must flip
	-- the result even though the earlier match short-circuited before it.
	local resolutions = 0
	local probe = root.createRoot({version=1,nodes={sheet.nodes[1]},properties={}}, {
		onProfile=function(sample)
			if sample.phase=="style.resolve" then resolutions+=1 end
		end,
	})
	local parent = probe:add({tag="div"})
	local first = probe:add({tag="div",attributes={live=""}},parent)
	local second = probe:add({tag="div"},parent)
	assert(probe:flushSync())
	local before = probe._cascadeResults[parent][""].winners
	assert(before["--descendant"])
	resolutions=0
	probe:setState(first,"active",true)
	probe:setAttribute(second,"unread","1")
	probe:update(first,{attributes={live="",unread="2"}})
	assert(probe:flushSync())
	assert(resolutions==0,"unread fields scheduled style resolution")
	probe:setAttribute(first,"live",nil)
	probe:setAttribute(second,"live","")
	assert(probe:flushSync())
	assert(resolutions==1,"only the observing parent needs resolution")
	assert(probe._cascadeResults[parent][""].winners==before,"unchanged cascade was rebuilt")
	probe:setAttribute(second,"live",nil)
	assert(probe:flushSync())
	assert(not probe._cascadeResults[parent][""].winners["--descendant"],"stale :has observation")
	local inline = {declarations={sheet.nodes[2].children[1]}}
	probe:update(second,{states={hover=true},inlineStyle=inline})
	assert(probe:flushSync())
	assert(probe:getComputedStyle(second).variables["--direct"],"unread state hid inline write")
	probe:update(second,{attributes={unread="3"},inlineStyle={declarations={}}})
	assert(probe:flushSync())
	assert(not probe:getComputedStyle(second).variables["--direct"],"unread attribute hid inline removal")
	probe:destroy()
	local generated=table.clone(sheet.nodes[1])
	generated.selectors={{text="[live]::before",tokens={attr("live"),pseudo(":before")},specificity={0,1,1}}}
	local pseudoRoot=root.createRoot({version=1,nodes={generated},properties={}}, {})
	local owner=pseudoRoot:add({tag="div"})
	for _,enabled in {false,true,false} do
		pseudoRoot:setAttribute(owner,"live",if enabled then "" else nil)
		assert(pseudoRoot:flushSync())
		local style=assert(pseudoRoot:getComputedPseudoStyle(owner,"before"))
		assert((style.variables["--descendant"]~=nil)==enabled,"pseudo-only read missed a mutation")
	end
	pseudoRoot:destroy()
	step(function() end)
	local index = require(css.SelectorIndex)
	local all = index.candidates(fast.r._sheet.selectorIndex,fast.nodes[5],nil)
	local tracked = index.candidates(fast.r._sheet.selectorIndex,fast.nodes[5],nil,function() end)
	assert(#all-#tracked==4,"unexpected number of excluded structural rules")
	step(function(r,n) r:update(n[1],{className="target group"}) end)
	assert(winners(fast,5)["--grand"] and not winners(fast,5)["--parent"])
	step(function(r,n) r:update(n[2],{className="group"}) end)
	assert(winners(fast,5)["--nestedParent"] and winners(fast,3)["--adjacent"])
	step(function(r,n) r:update(n[1],{className="target"}) end)
	step(function(r,n) r:update(n[2],{className="target"}) end)
	assert(not winners(fast,5)["--grand"])
	assert(winners(fast,3)["--empty"] and winners(fast,4)["--last"])
	-- The ancestors observe hover, active, focus and :has predicates on
	-- node 5, but disabled is local. Keep only its traversal path.
	step(function(r,n)
		r:setState(n[5],"disabled",true)
		if r==fast.r then
			assert(r._dirtyNodes[n[5]]==true)
			assert(r._dirtyNodes[n[2]]==false and r._dirtyNodes[n[1]]==false)
			assert(r._dirtyNodes[n[3]]==nil and r._dirtyNodes[n[4]]==nil)
		end
	end)
	step(function(r,n)
		r:setState(n[5],"disabled",false)
		r:setState(n[5],"focus",true)
		if r==fast.r then
			assert(r._dirtyNodes[n[2]]==true and r._dirtyNodes[n[1]]==true)
		end
	end)
	assert(winners(fast,1)["--inside"] and winners(fast,2)["--inside"])
	step(function(r,n) r:setState(n[5],"focus",false) end)
	-- Sibling-order predicates read sibling tags, not their subtrees.
	local untouched = winners(fast,3)
	step(function(r,n) r:setAttribute(n[5],"live","") end)
	assert(winners(fast,3) == untouched, "irrelevant descendant rematched sibling")
	assert(winners(fast,1)["--descendant"] and not winners(fast,1)["--direct"])
	step(function(r,n) r:setAttribute(n[2],"selected","") r:setAttribute(n[3],"selected","") end)
	assert(winners(fast,3)["--filtered"] and winners(fast,2)["--peer"] and winners(fast,5)["--ancestor"])
	step(function(r,n) r:reorder(n[1],{n[3],n[2],n[4]}) end)
	local sibling = winners(fast,4)
	step(function(r,n) r:reparent(n[5],n[4]) end)
	assert(winners(fast,4) ~= sibling, "child insertion must rematch :empty")
	local unrelated = winners(fast,4)
	step(function(r,n,t) t:add(6,3) r:setState(n[6],"checked",true) end)
	assert(winners(fast,4) == unrelated, "unread sibling child list rematched")
	assert(winners(fast,1)["--relational"])
	for _,state in {"hover","active","focus","disabled","checked"} do
		for _,value in {true,false} do step(function(r,n) r:setState(n[5],state,value) end) end
	end
	step(function(r,n) r:remove(n[6]) n[6]=nil end)
	step(function(r,n) r:setAttribute(n[2],"live","") end)
	step(function(r,n) r:reparent(n[5],n[1]) end)
	step(function(r,n) r:setAttribute(n[3],"selected",nil) end)
	step(function(r,n) r:setAttribute(n[4],"selected","") r:setAttribute(n[2],"selected",nil) end)
	assert(winners(fast,3)["--later"] and not winners(fast,3)["--peer"])
	step(function(r,n) r:update(n[3],{text="hello"}) end)
	step(function(r,n) r:update(n[3],{tag="span",className=""}) end)
	step(function(r,n) r:remove(n[2]) n[2]=nil end)
	step(function(r,n) r:reparent(n[5],nil) end)
	assert(winners(fast,5)["--root"])
	step(function(r,n) r:reparent(n[5],n[1]) end)
	assert(not winners(fast,5)["--root"])
end)
fast.r:destroy()
reference.r:destroy()
assert(ok,why)
-- Compare the cached union with an independent scan of the same candidate
-- rules. Include grouped selectors whose other branches read extra fields.
local Index = require(css.SelectorIndex)
local State = require(css.StateInvalidation)
local function selector(target,...)
	return {pseudoElement=target,tokens={...}}
end
local rules = {
	{conditions={},selectors={selector(nil,group,comb(">"),attr("child"))}},
	{conditions={},selectors={selector(nil,token("class","a"),attr("one")),
		selector(nil,token("id","other"),attr("two")),selector("before",group,attr("pseudo"))}},
	{conditions={},selectors={selector(nil,token("tag","span"),nth)}},
	{conditions={},selectors={selector(nil,pseudo("is",branch(group),branch(token("id","other"))),attr("alt"))}},
	{conditions={},selectors={selector("before",token("tag","div"),pseudo("hover"))}},
}
for _,entry in rules do entry.declarations={} end
local indexed = {rules=rules,selectorIndex=Index.create(rules)}
local cache = {}
local checks=0
for pass=1,2 do
	for _,tag in {"DIV","span"} do
		for _,id in {"other","unrelated"} do
			for _,classes in {{},{group=true},{a=true},{a=true,group=true},{group=false}} do
				local node={tag=tag,id=id,classes=classes}
				for _,name in {"","before","after"} do
					local target=if name=="" then nil else name
					local selected={}
					for _,i in Index.candidates(indexed.selectorIndex,node,target) do table.insert(selected,rules[i]) end
					local expected,a=State.dependencies({rules=selected},node,target)
					local actual,b=State.dependencies(indexed,node,target,cache)
					assert(a==b)
					for k in expected do assert(actual[k],k) end
					for k in actual do assert(expected[k],k) end
					actual.unrelated=true
					checks+=1
				end
			end
		end
	end
end
return {steps=steps,comparisons=comparisons,dependencies=checks}

--!optimize 2
-- Run in a gallery client. Compare siblings against uncached computation.
local variables = require(game.ReplicatedStorage.RobloxStylingDemo.Css.Variables)
local function word(value)
	return {{kind="word", value=value}}
end
local registrations = {
	["--private"] = {inherits=false, initial=word("default"), syntaxDefinition={universal=true}},
	["--inherited"] = {inherits=true, initial=word("fallback"), syntaxDefinition={universal=true}},
}
local parent = {
	properties={}, unresolved={}, priorities={},
	variables={["--private"]=word("secret"), ["--color"]=word("red")},
	unresolvedVariables={["--private"]="hidden", ["--color"]="pending"},
}
local cache = {}
local defaults = variables.prepareDefaults(registrations)
local function resolve(input, winners, memo, base)
	return variables.compute(winners, input, registrations, error, {}, nil, defaults, nil, base, nil, memo)
end
local function check(input, winners, base)
	local actual = resolve(input, winners, cache, base)
	local expected = resolve(input, winners, nil, base)
	for _, key in {"--private", "--color", "--inherited"} do
		assert(actual.variables[key] == expected.variables[key], key)
		assert(actual.unresolvedVariables[key] == expected.unresolvedVariables[key], key)
	end
	return actual
end
local overrides = {
	["--private"]={tokens=word("inherit")},
	["--color"]={tokens=word("initial")},
}
local first = check(parent, overrides)
assert(first.variables["--private"][1].value == "secret" and not first.variables["--color"])
assert(first.unresolvedVariables["--private"] == "hidden")
local second = check(parent, {})
assert(second.variables["--private"][1].value == "default" and second.variables["--color"][1].value == "red")
assert(second.unresolvedVariables["--color"] == "pending" and not second.unresolvedVariables["--private"])
assert(second.variables["--inherited"][1].value == "fallback")
assert(second.variables ~= cache[parent].values and second.unresolvedVariables ~= cache[parent].pending)
check(parent, overrides)
check(parent, {}, first)
local replacement = table.clone(parent)
replacement.variables = {["--color"]=word("blue")}
replacement.unresolvedVariables = {}
assert(check(replacement, {}).variables["--color"][1].value == "blue")
check(parent, {})
-- A variable passes through an intermediate element without substitution.
-- The leaf reads it indirectly, including when it is initially absent.
local storage = game.ReplicatedStorage
local root = require(storage.RobloxStylingDemo.Css.StyleRoot)
local sheet = require(storage.CompiledCossExample.Stylesheet)
local passes = 0
local tree = root.createRoot(sheet, {
	environment = {viewportWidth=1100, viewportHeight=720, initialFontSize=16, mediaType="screen"},
	onProfile = function(sample)
		if sample.phase == "style.values" then passes += 1 end
	end,
})
local function px(n)
	return {kind="dimension", value=tostring(n), unit="px"}
end
local function ref(name)
	return {kind="function", value="var", children={{kind="word", value=name}, {kind="div", value=","}, px(9)}}
end
local function declaration(key, token)
	return {kind="declaration", property=key, tokens={token}, value=token.value, important=false, validity="valid"}
end
local top = tree:add({tag="div"})
local middle = tree:add({tag="div"}, top)
local leaf = tree:add({tag="div", inlineStyle={declarations={
	declaration("--alias", ref("--gap")), declaration("width", ref("--alias")),
}}}, middle)
assert(tree:flushSync())
local old = tree:getComputedStyle(middle)
local function change(n, extra)
	local declarations = {}
	if n then table.insert(declarations, declaration("--gap", px(n))) end
	if extra then table.insert(declarations, declaration("--unused", px(extra))) end
	passes = 0
	tree:update(top, {inlineStyle={declarations=declarations}})
	assert(tree:flushSync())
	local now = tree:getComputedStyle(middle)
	assert(now ~= old and now.variables ~= old.variables)
	local value = now.variables["--gap"]
	assert((value and tonumber(value[1].value)) == n)
	assert(tonumber(tree:getComputedStyle(leaf).properties.width[1].value) == (n or 9))
	local previous = old
	old = now
	return previous
end
assert(not change(12).variables["--gap"])
assert(passes == 2, "Only the provider and consumer should resolve values: " .. passes)
change(12, 1)
assert(passes == 1, "Unused variables should propagate without consuming them: " .. passes)
assert(change(24, 1).variables["--gap"][1].value == "12")
assert(change(nil).variables["--gap"][1].value == "24")
-- Recomputing a different declaration can reuse the prepared width.
-- Its dependency must remain live even when that computation was cached.
local direct = tree:add({tag="div", inlineStyle={declarations={
	declaration("width", ref("--gap")), declaration("height", ref("--unused")),
}}}, middle)
local shadow = tree:add({tag="div", inlineStyle={declarations={
	declaration("--gap", px(7)), declaration("width", ref("--gap")),
}}}, middle)
assert(tree:flushSync())
change(31, 16)
change(31, 25)
assert(tonumber(tree:getComputedStyle(direct).properties.height[1].value) == 25)
change(48, 25)
assert(tonumber(tree:getComputedStyle(direct).properties.width[1].value) == 48)
assert(tonumber(tree:getComputedStyle(shadow).properties.width[1].value) == 7)
change(nil)
assert(tonumber(tree:getComputedStyle(direct).properties.width[1].value) == 9)
tree:destroy()
return true

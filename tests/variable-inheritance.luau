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
return true

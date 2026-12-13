--!strict

local Types = require(script.Parent.Types)

local function anchor(tokens: { Types.SelectorToken }): (string?, string?)
	local start = 1
	for index, token in tokens do
		if token.kind == "combinator" then
			start = index + 1
		end
	end
	local kind: string? = nil
	local value: string? = nil
	for index = start, #tokens do
		local token = tokens[index]
		-- Only direct, required tokens in the subject compound are anchors.
		-- Prefer a direct requirement to an alternative set from a function.
		if token.kind == "id" then
			return "ids", token.value
		end
		if token.kind == "class" then
			kind, value = "classes", token.value
		elseif not kind and token.kind == "tag" then
			kind, value = "tags", string.lower(token.value)
		end
	end
	return kind, value
end

type Anchor = { kind: string, value: string }

local alternatives: ({ Types.SelectorToken }) -> { Anchor }?
alternatives = function(tokens: { Types.SelectorToken }): { Anchor }?
	local kind, value = anchor(tokens)
	if kind and value then
		return { { kind = kind, value = value } }
	end
	local start = 1
	for index, token in tokens do
		if token.kind == "combinator" then
			start = index + 1
		end
	end
	for index = start, #tokens do
		local token = tokens[index]
		if token.kind ~= "pseudo" or (token.value ~= ":is" and token.value ~= ":where") then
			continue
		end
		local result: { Anchor } = {}
		local complete = token.children ~= nil and #token.children > 0
		for _, branch in token.children or {} do
			local anchors = if branch.kind == "selector" and branch.children then alternatives(branch.children) else nil
			if not anchors then
				complete = false
				break
			end
			for _, item in anchors do
				table.insert(result, item)
			end
		end
		-- Every possible branch must require an anchor on the subject. Negation,
		-- relational selectors and a branch such as '*' retain the broad path.
		if complete then
			return result
		end
	end
	return nil
end

-- Only mandatory predicates can exclude a rule. A single positive branch
-- tests the same subject. Negation, siblings and disjunctions stay broad.
local function structural(tokens: { Types.SelectorToken }): (string?, string?)
	for i = #tokens, 1, -1 do
		local token = tokens[i]
		if token.kind == "combinator" then
			local relation = token.value:match("^%s*(.-)%s*$")
			if relation ~= ">" and relation ~= "" then return nil, nil end
			for j = i - 1, 1, -1 do
				local previous = tokens[j]
				if previous.kind == "combinator" then break end
				if previous.kind == "class" then return relation, previous.value end
			end
			break
		elseif token.kind == "pseudo" then
			if token.value == ":root" then return "root", nil end
			local choices = token.children
			if (token.value == ":is" or token.value == ":where") and choices and #choices == 1 then
				local branch = choices[1]
				if branch.kind == "selector" and branch.children then
					local relation, name = structural(branch.children)
					if relation then return relation, name end
				end
			end
		end
	end
	return nil, nil
end

local function add(buckets: Types.SelectorBuckets, index: number, kind: string?, value: string?)
	local bucket = buckets.universal
	if kind and value then
		local map = if kind == "ids" then buckets.ids elseif kind == "classes" then buckets.classes else buckets.tags
		if not map[value] then
			map[value] = {}
		end
		bucket = map[value]
	end
	-- Selectors from one rule can share a bucket. Rules arrive in source
	-- order, so duplicate references for this rule are adjacent there.
	if bucket[#bucket] ~= index then
		table.insert(bucket, index)
	end
end

local SelectorIndex = {}

function SelectorIndex.create(rules: { Types.PreparedRule }): Types.SelectorIndex
	local result: Types.SelectorIndex = { targets = {}, declarationOffsets = {} }
	local declarations = 0
	for index, rule in rules do
		result.declarationOffsets[index] = declarations
		declarations += #rule.declarations
		for _, selector in rule.selectors do
			local target = selector.pseudoElement or ""
			local buckets = result.targets[target]
			if not buckets then
				buckets = { universal = {}, structural = {}, ids = {}, classes = {}, tags = {} }
				result.targets[target] = buckets
			end
			local kind, value = anchor(selector.tokens)
			local choices = if kind then nil else alternatives(selector.tokens)
			if not choices and not kind and #rule.conditions == 0 then
				local relation, className = structural(selector.tokens)
				if relation then
					table.insert(buckets.structural, {index=index,relation=relation,className=className})
					continue
				end
			end
			if choices then
				for _, item in choices do
					add(buckets, index, item.kind, item.value)
				end
			else
				add(buckets, index, kind, value)
			end
		end
	end
	return result
end

function SelectorIndex.visitAnchors(buckets: Types.SelectorBuckets, node: Types.Node, visit: ({ number }?) -> ())
	visit(buckets.tags[string.lower(node.tag)])
	if node.id then visit(buckets.ids[node.id]) end
	for name, present in node.classes do
		if present then visit(buckets.classes[name]) end
	end
end

function SelectorIndex.candidates(index: Types.SelectorIndex, node: Types.Node, target: string?,
	observe: ((Types.Node, string?, string?) -> ())?): { number }
	local buckets = index.targets[target or ""]
	if not buckets then
		return {}
	end
	local result = {}
	local seen: { [number]: boolean } = {}
	local function add(bucket: { number }?)
		for _, rule in bucket or {} do
			if not seen[rule] then
				seen[rule] = true
				table.insert(result, rule)
			end
		end
	end
	add(buckets.universal)
	-- Broad dependency analysis and public matching still visit every rule.
	-- During tracked matching record negative ancestry checks too, so class
	-- changes or moving a subtree can activate a previously excluded rule.
	local observed = 0
	for _, guard in buckets.structural do
		if seen[guard.index] then continue end
		local matches = observe == nil
		if observe then
			if guard.relation == "root" then
				matches = node.parent == nil
			else
				local parent = node.parent
				local depth = 0
				while parent do
					depth += 1
					if depth > observed then
						observe(parent, nil, nil)
						observed = depth
					end
					if parent.classes[guard.className :: string] then matches = true; break end
					if guard.relation == ">" then break end
					parent = parent.parent
				end
			end
		end
		if matches then
			seen[guard.index] = true
			table.insert(result, guard.index)
		end
	end
	SelectorIndex.visitAnchors(buckets, node, add)
	table.sort(result)
	return result
end

return SelectorIndex

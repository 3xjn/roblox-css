--!optimize 2
--!strict
-- Propagate definite block heights through unconstrained vertical stacks.
-- Rebuild positions from the current inputs each frame, never from rounded
-- native coordinates or accumulated deltas.
local Types = require(script.Parent.Types)
local Scene = require(script.Parent.SceneTypes)
local BlockSizing = require(script.Parent.BlockSizing)
local Measurements = require(script.Parent.Measurements)
type Node = Types.Node
type Box = Scene.Box
type Styles = {[Node]: Types.ComputedStyle}
local StackProjection = {}

local function word(style: Types.ComputedStyle, name: string, default: string): string
	local tokens = style.properties[name]
	if not tokens then return default end
	return if #tokens == 1 then tokens[1].value else ""
end

local function simple(style: Types.ComputedStyle): boolean
	local props = style.properties
	return not props["min-height"] and not props["max-height"] and not props["block-size"]
		and not props["min-block-size"] and not props["max-block-size"]
		and not props["aspect-ratio"] and not props["flex-basis"] and not props.flex
		and not props["flex-grow"] and not props["flex-shrink"]
		and word(style,"position","static") == "static"
		and word(style,"writing-mode","horizontal-tb") == "horizontal-tb"
end

local function definite(style: Types.ComputedStyle): boolean
	local height = style.properties.height
	return height ~= nil and #height == 1 and height[1].kind == "dimension" and height[1].unit == "px"
end

function StackProjection.apply(plan: Scene.Plan, previous: Styles, styles: Styles,
	changed: {[Node]: boolean}): Scene.Plan?
	local affected: {[Node]: boolean} = {}
	local roots: {[Node]: boolean} = {}
	for node in changed do
		if not definite(previous[node]) or not definite(styles[node]) then return nil end
		local cursor: Node? = node
		while cursor do
			if affected[cursor] then break end
			affected[cursor] = true
			if not cursor.parent then roots[cursor] = true end
			cursor = cursor.parent
		end
	end
	local counts: {[Scene.Key]: number} = {}
	for _, box in plan.boxes do
		-- Fixed-position compensation, descendant margin collapse and
		-- baseline sharing each require the ordinary formatter.
		local margin = box.metrics.margin
		if box.outOfFlow or margin.top.value ~= 0 or margin.bottom.value ~= 0
			or margin.top.auto or margin.bottom.auto then return nil end
		if box.parent then counts[box.parent] = (counts[box.parent] or 0) + 1 end
	end
	local boxes = table.clone(plan.boxes)
	local lists = table.clone(plan.lists or {})
	local function resize(node: Node): boolean
		local original, style = plan.boxes[node], styles[node]
		if not original or original.node ~= node or original.parent ~= node.parent or not style or not simple(style)
			or original.editor or original.image or original.runs
			or (original.baselines and (original.baselines.first or original.baselines.last))
			or (counts[node] or 0) ~= #node.children then return false end
		local box = table.clone(original)
		boxes[node] = box
		local list = lists[node]
		local display = word(style,"display","inline")
		local inset = box.metrics.verticalInset
		if changed[node] then
			-- A clipped block establishes a formatting context. Its children
			-- must size independently of the changing containing height.
			if display ~= "block" or list or (node.parent and lists[node.parent])
				or word(style,"overflow-y","visible") ~= "hidden" then return false end
			for _, child in node.children do
				local childStyle, view = styles[child], boxes[child]
				if affected[child] or not childStyle or not view or view.parent ~= node
					or not simple(childStyle) or word(childStyle,"display","inline") ~= "block"
					or childStyle.properties.height then return false end
			end
			local used = BlockSizing.resolveBlock(style, box.metrics, {
				width = box.width - box.metrics.horizontalInset, lengths = box.lengths,
			})
			if not used then return false end
			box.height = used.height
			return true
		end
		if style.properties.height then return false end
		local gap = 0
		if list then
			local source = list.plan
			local rowGap = style.properties["row-gap"]
			if display ~= "flex" or word(style,"flex-direction","row") ~= "column"
				or source.horizontal or source.manual or source.mainAlign ~= "start"
				or #source.items ~= #node.children or (rowGap and Measurements.hasPercentage(rowGap))
				or word(style,"flex-wrap","nowrap") ~= "nowrap" then return false end
			gap = source.gap
			list = table.clone(list)
			list.plan = table.clone(source)
			list.plan.items = table.clone(source.items)
			lists[node] = list
		elseif display ~= "block" then return false end
		local oldY, y = 0, 0
		for index, child in node.children do
			local before = plan.boxes[child]
			if not before or before.parent ~= node or before.node ~= child then return false end
			if affected[child] and not resize(child) then return false end
			local view = boxes[child]
			if list then
				local item = list.plan.items[index]
				local childStyle = styles[child]
				if not childStyle or not simple(childStyle) or item.node ~= child or item.height ~= before.height
					or list.views[child] ~= child or (childStyle.properties.height and not definite(childStyle)) then return false end
				if view.height ~= before.height then
					local copy = table.clone(item)
					copy.height = view.height
					list.plan.items[index] = copy
				end
			else
				if math.abs(before.y - oldY) > 1e-7 then return false end
				if view.y ~= y then
					if view == before then view = table.clone(view); boxes[child] = view end
					view.y = y
				end
			end
			local space = if index == #node.children then 0 else gap
			oldY += before.height + space
			y += view.height + space
		end
		if math.abs(oldY + inset - original.height) > 1e-7 then return false end
		box.height = y + inset
		if list then list.plan.height = y end
		return true
	end
	for root in roots do if not resize(root) then return nil end end
	local result = table.clone(plan)
	result.boxes = boxes
	if plan.lists then result.lists = lists end
	return result
end

return StackProjection

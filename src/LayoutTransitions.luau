--!optimize 2
--!strict
-- Sample computed lengths before formatting so that siblings, overflow and
-- native hit testing see the same geometry. Only successful scenes own clocks.
local Types = require(script.Parent.Types)
local Measurements = require(script.Parent.Measurements)
local Transitions = require(script.Parent.Transitions)
local Scalar = require(script.Parent.NativeScalarTransition)
local Values = require(script.Parent.NativeValueTransition)
local Playback = require(script.Parent.Playback)
local SceneTypes = require(script.Parent.SceneTypes)
type Styles = {[Types.Node]: Types.ComputedStyle}
type Tracks = {[Types.Node]: {[string]: Scalar.Controller}}
local LayoutTransitions = {}

local function length(style: Types.ComputedStyle, name: string, context: Measurements.Context): number?
	local tokens = style.properties[name]
	if not tokens or style.unresolved[name] then return nil end
	local value = Measurements.resolve(tokens, context)
	if not value or value.percentage ~= nil or value.unresolved then return nil end
	if value.dimension == "number" and value.value == 0 then return 0 end
	if value.dimension == "length" and math.abs(value.value) < math.huge then return math.max(0, value.value) end
	return nil
end

function LayoutTransitions.create(parent: Instance, invalidate: () -> ())
	local previous: Styles = {}
	local boxes: {[SceneTypes.Key]: SceneTypes.Box} = {}
	local displayed: Styles = {}
	local running: Tracks = {}
	local displayedAt: number? = nil
	local fresh: {Scalar.Controller} = {}
	local muted = false
	local function repaint()
		if not muted then invalidate() end
	end
	local function discard()
		for _, controller in fresh do controller:destroy() end
		table.clear(fresh)
		muted = false
	end
	local function prepare(snapshot: SceneTypes.Snapshot): (SceneTypes.Plan) -> ()
		local now = time()
		local authored = snapshot.styles
		local nextTracks: Tracks = {}
		local programs: {[Types.Node]: {Values.Plan<number>}} = {}
		local context = {rootFontSize = snapshot.initialFontSize or 16}
		for node, style in authored do
			local before = previous[node]
			local current = running[node]
			-- Retain the sampled style identity for the formatter, but only
			-- while every length still has its committed playback.
			if current and before == style and displayedAt == now
				and (not current.width or current.width:active())
				and (not current.height or current.height:active()) then
				if snapshot.styles == authored then snapshot.styles = table.clone(authored) end
				snapshot.styles[node] = displayed[node]
				nextTracks[node] = current
				continue
			end
			local properties = style.properties
			if not before or not boxes[node] or (not current and (before == style or
				(not properties["transition-duration"] and not properties["transition-delay"]))) then continue end
			local sampled: Types.ComputedStyle? = nil
			for _, name in {"height","width"} do
				local controller = if current then current[name] else nil
				if not controller and before.properties[name] == properties[name] then continue end
				local value: number?
				if controller and before == style then
					if not controller:active() then continue end
					value = controller:current()
				else
					local config = Transitions.resolve(style, name)
					if not config then continue end
					local target = length(style, name, context)
					if not target then continue end
					if not controller then
						if config.duration + config.delay <= 0 then continue end
						local origin = length(before, name, {rootFontSize=boxes[node].lengths.rootFontSize or context.rootFontSize})
						if not origin or origin == target then continue end
						-- Synchronous layout reads and retargeting in one simulation
						-- step must see the same sample, even across multiple commits.
						controller = Scalar.create(parent, "CssLayoutProgress", repaint, function() end, time)
						table.insert(fresh, controller)
						muted = true
						controller:apply(origin, nil)
						muted = false
					end
					local program = controller:prepare(target, config)
					if not program or not program.run then continue end
					value = program.value
					if not program.retained then
						programs[node] = programs[node] or {}
						table.insert(programs[node], program)
					end
				end
				if not sampled then
					if snapshot.styles == authored then snapshot.styles = table.clone(authored) end
					sampled = table.clone(style)
					sampled.properties = table.clone(properties)
					snapshot.styles[node] = sampled
					nextTracks[node] = {}
				end
				nextTracks[node][name] = controller
				sampled.properties[name] = {{kind="dimension", value=tostring(math.max(0, assert(value))), unit="px"}}
			end
		end
		return function(plan: SceneTypes.Plan)
			muted = true
			-- display:none and hidden ancestors remove boxes without removing
			-- their logical nodes. Such elements cannot retain a running clock.
			for node in nextTracks do
				if not plan.boxes[node] then nextTracks[node] = nil end
			end
			for node, tracks in running do
				for name, controller in tracks do
					if not nextTracks[node] or nextTracks[node][name] ~= controller then controller:destroy() end
				end
			end
			for node, changes in programs do
				for _, program in changes do
					if nextTracks[node] then program.owner:commit(program) else program.owner:destroy() end
				end
			end
			table.clear(fresh)
			boxes = plan.boxes
			previous, displayed, running = authored, snapshot.styles, nextTracks
			displayedAt = now
			muted = false
		end
	end
	local function playbacks(node: Types.Node, subtree: boolean?, result: {Playback.Handle})
		for owner, tracks in running do
			local ancestor: Types.Node? = owner
			if subtree then
				while ancestor and ancestor ~= node do ancestor = ancestor.parent end
			end
			if ancestor ~= node then continue end
			for _, controller in tracks do
				local handle = controller:playback()
				if handle then table.insert(result, handle) end
			end
		end
	end
	return {
		prepare=prepare, discard=discard, playbacks=playbacks,
		style=function(node: Types.Node, target: Types.ComputedStyle?): Types.ComputedStyle?
			return if running[node] and target == previous[node] then displayed[node] else target
		end,
		destroy=function()
			discard()
			for _, tracks in running do
				for _, controller in tracks do controller:destroy() end
			end
			previous, displayed, running, boxes = {}, {}, {}, {}
		end,
	}
end
export type Manager = typeof(LayoutTransitions.create(nil :: any, function() end))
return LayoutTransitions

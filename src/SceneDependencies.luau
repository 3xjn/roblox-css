--!strict

local Types = require(script.Parent.Types)
local SceneAnimations = require(script.Parent.SceneAnimations)
local sameTokens = require(script.Parent.LayoutStyles).sameTokens
local SceneDependencies = {}

-- Insets are consumed by formatting. After a certified inset-only update,
-- native paint depends on the same style and the new source placement.
-- Never use this identity for layout, computed style or event queries.
local paintBases: { [Types.ComputedStyle]: Types.ComputedStyle } = setmetatable({}, {__mode = "k"}) :: any
function SceneDependencies.insetProjection(style: Types.ComputedStyle, base: Types.ComputedStyle)
	-- Keyframes can substitute variables independently of the cascade.
	if style.variables ~= base.variables and SceneAnimations.has(style) then return end
	paintBases[style] = paintBases[base] or base
end

-- ScenePreparation consumes the local style for boxes and glyph runs.
-- Its only style read up the logical parent chain is foreground(): color
-- tokens and their resolution failure, including ancestors without boxes.
-- Geometry, clipping, resources and hidden parents are checked separately.
export type Path = {
	read node: Types.Node,
	read style: Types.ComputedStyle?,
	read parent: Types.Node?,
	read parentColor: {}?,
	read color: {},
}
export type Paths = { [Types.Node]: Path }
export type Reader = (Types.Node) -> Path?

-- One reader belongs to one stable preparation snapshot. The default host's
-- revision guard cancels that pass if the logical graph changes while yielded.
-- Only current paths survive in the returned map; no history is accumulated.
function SceneDependencies.create(styles: { [Types.Node]: Types.ComputedStyle }, previous: Paths?): (Reader, Paths)
	local paths: Paths = {}
	local active: { [Types.Node]: boolean } = {}
	local invalid: { [Types.Node]: boolean } = {}
	local read: Reader
	read = function(node: Types.Node): Path?
		if paths[node] then
			return paths[node]
		end
		if invalid[node] or active[node] then
			return nil -- Cycles cannot certify reuse; normal preparation diagnoses them.
		end
		active[node] = true
		local parent = node.parent
		local ancestor = if parent then read(parent) else nil
		active[node] = nil
		if parent and ancestor == nil then
			invalid[node] = true
			return nil
		end
		local old = if previous then previous[node] else nil
		local path: Path
		local style = styles[node]
		local paint = if style then paintBases[style] or style else nil
		local parentColor = if ancestor then ancestor.color else nil
		local sameParent = old and old.parent == parent and old.parentColor == parentColor
		if old and sameParent and old.style == paint then
			path = old
		else
			-- Keep a token, never the old path or an old tree. Missing styles
			-- must invalidate even when neither snapshot specifies a color.
			local color = {}
			if old and sameParent and old.style and paint
				and sameTokens(old.style.properties.color, paint.properties.color)
				and old.style.unresolved.color == paint.unresolved.color then
				color = old.color
			end
			path = { node = node, style = paint, parent = parent, parentColor = parentColor, color = color }
		end
		paths[node] = path
		return path
	end
	return read, paths
end

return SceneDependencies

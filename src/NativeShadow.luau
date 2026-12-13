--!optimize 2
--!strict

local NativeColors = require(script.Parent.NativeColors)
local NativeDimensions = require(script.Parent.NativeDimensions)
local Transitions = require(script.Parent.Transitions)
local ShadowTransition = require(script.Parent.ShadowTransition)
local ShadowSlice = require(script.Parent.ShadowSlice)
local ShadowPaint = require(script.Parent.ShadowPaint)
local Profiler = require(script.Parent.Profiler)

export type Corners = ShadowTransition.Corners
export type Spec = ShadowTransition.Spec
export type Prepared = {
	x: number,
	y: number,
	width: number,
	height: number,
	pw: number,
	ph: number,
	key: string,
	slice: ShadowSlice.Plan?,
	widthIndependentKey: string?,
	columnOffset: number?,
	discardLeft: number?,
	skipAfter: number?,
	skippedRows: number?,
}
type Workspace = {
	count: number,
	red: { number },
	green: { number },
	blue: { number },
	alpha: { number },
	data: buffer,
}
type RasterLayer = { key: string, indices: { number }, values: { number } }
type RasterCache = {
	key: string,
	outerClip: { number },
	innerClip: { number }?,
	layers: { [number]: RasterLayer },
}
export type View = ShadowTransition.State<Prepared> & {
	bounds: Prepared?,
	cache: RasterCache?,
	label: ImageLabel,
	image: EditableImage?,
	sharedKey: string?,
	key: string?,
	workspace: Workspace?,
	rasterize: (View, Spec, Prepared, number, number) -> (buffer?, string?),
	upload: (EditableImage, Prepared, buffer) -> (),
}
local NativeShadow = {}
type SharedRaster = { image: EditableImage, references: number }
-- Only live, immutable rasters are shared. The last view releases the image;
-- inactive states and animation samples never accumulate in a global cache.
local sharedRasters: { [string]: SharedRaster } = {}
-- Keep only the bytes of recently uploaded static shadows across unmounts.
-- Never retain EditableImages, view workspaces or intermediate animation frames.
-- A wave of small controls must not evict an expensive blurred surface.
-- Each independent LRU has half of the 2 MiB pixel budget.
type Cache = { recent: { [string]: buffer }, order: { string }, bytes: number }
local small: Cache = {recent = {}, order = {}, bytes = 0}
local large: Cache = {recent = {}, order = {}, bytes = 0}
local byteLimit = 1024 * 1024
local function retain(cache: Cache, key: string, data: buffer)
	local recent, order = cache.recent, cache.order
	local size = buffer.len(data)
	if size > byteLimit or recent[key] then return end
	while cache.bytes + size > byteLimit or #order >= 32 do
		local oldest = assert(table.remove(order, 1))
		cache.bytes -= buffer.len(recent[oldest])
		recent[oldest] = nil
	end
	local copy = buffer.create(size)
	buffer.copy(copy, 0, data)
	recent[key] = copy
	table.insert(order, key)
	cache.bytes += size
end
local available: boolean? = nil
local scale = ShadowSlice.sampleScale
local function finite(n: number): boolean
	return n == n and math.abs(n) < math.huge
end

local function supported(): boolean
	if available == nil then
		local probe: EditableImage? = nil
		local ok = pcall(function()
			probe = game:GetService("AssetService"):CreateEditableImage({ Size = Vector2.new(1, 1) })
			assert(probe, "EditableImage allocation failed")
			assert(Content.fromObject(probe :: EditableImage))
		end)
		if probe then
			probe:Destroy()
		end
		available = ok
	end
	return available == true
end

local function rasterWork(spec: Spec, layer: ShadowPaint.Shadow): number
	if layer.color.alpha == 0 then
		return 0
	end
	if layer.blur == 0 then
		return 3
	end
	local corner = spec.border + math.abs(layer.spread)
	for _, radius in spec.corners or {} do
		corner = math.max(corner, radius + spec.border + math.abs(layer.spread))
	end
	-- Horizontal filtering uses rounded-row spans and the Gaussian CDF, not
	-- a second kernel convolution. Bound the antialiased corner spans plus
	-- their constant/interior/inverse runs; vertical filtering retains taps.
	local spans = 2 * (math.ceil(math.sqrt(2 * corner * scale)) + 2) + 5
	return 2 * math.ceil(layer.blur * scale * 1.5) + 1 + spans + 3
end

function NativeShadow.prepare(spec: Spec, width: number, height: number): (Prepared?, string?)
	if not supported() then
		return nil, "native-editable-shadow-unavailable"
	end
	if not finite(width) or not finite(height) or width < 0 or height < 0 then
		return nil, "invalid-raster-shadow-geometry"
	end
	if not finite(spec.border) or spec.border < 0 then
		return nil, "invalid-raster-shadow-border"
	end
	local left: number = -1
	local top: number = -1
	local right: number = width + 1
	local bottom: number = height + 1
	local key = { string.format("%.17g:%.17g:%.17g", width, height, spec.border) }
	local work = 0
	for _, radius in spec.corners or {} do
		if not finite(radius) or radius < 0 then
			return nil, "invalid-raster-shadow-corner"
		end
	end
	local corners = spec.corners
	table.insert(
		key,
		if corners
			then string.format(
				"%.17g:%.17g:%.17g:%.17g",
				corners.topLeft,
				corners.topRight,
				corners.bottomRight,
				corners.bottomLeft
			)
			else "square"
	)
	for _, layer in spec.layers do
		for _, n in
			{
				layer.x,
				layer.y,
				layer.blur,
				layer.spread,
				layer.color.r,
				layer.color.g,
				layer.color.b,
				layer.color.alpha,
			}
		do
			if not finite(n) then
				return nil, "invalid-raster-shadow-layer"
			end
		end
		if layer.blur < 0 then
			return nil, "invalid-raster-shadow-blur"
		end
		local margin = math.ceil(layer.blur * 1.5) + 1
		left = math.min(left, -margin)
		top = math.min(top, -margin)
		right = math.max(right, width + margin)
		bottom = math.max(bottom, height + margin)
		if not layer.inset and layer.color.alpha > 0 then
			left = math.min(left, layer.x - layer.spread - margin)
			top = math.min(top, layer.y - layer.spread - margin)
			right = math.max(right, width + layer.x + layer.spread + margin)
			bottom = math.max(bottom, height + layer.y + layer.spread + margin)
		end
		work += rasterWork(spec, layer)
		table.insert(
			key,
			string.format(
				"%.17g:%.17g:%.17g:%.17g:%s:%.17g:%.17g:%.17g:%.17g",
				layer.x,
				layer.y,
				layer.blur,
				layer.spread,
				tostring(layer.inset),
				layer.color.r,
				layer.color.g,
				layer.color.b,
				layer.color.alpha
			)
		)
	end
	left = math.floor(left)
	top = math.floor(top)
	right = math.ceil(right)
	bottom = math.ceil(bottom)
	local pw, ph = (right - left) * scale, (bottom - top) * scale
	local slice = ShadowSlice.prepare(width, left, right - left, ph, ShadowSlice.edge(spec))
	if slice then
		pw = slice.pixelWidth
	end
	if not finite(pw) or not finite(ph) or pw < 1 or ph < 1 or pw > 1024 or ph > 1024 or pw * ph * work > 16000000 then
		return nil, "raster-shadow-budget-provider-required"
	end
	return {
		x = left,
		y = top,
		width = right - left,
		height = bottom - top,
		pw = pw,
		ph = ph,
		key = table.concat(key, "|"),
		slice = slice,
		widthIndependentKey = if slice then string.format("%.17g:%.17g|", height, spec.border)
			.. table.concat(key, "|", 2) else nil,
	},
		nil
end

local function radii(corners: Corners?, inset: number, spread: number, width: number, height: number): { number }
	local result = {}
	local c = corners or { topLeft = 0, topRight = 0, bottomRight = 0, bottomLeft = 0 }
	for _, raw in { c.topLeft, c.topRight, c.bottomRight, c.bottomLeft } do
		local radius = math.max(0, raw - inset)
		local amount = spread
		if amount > 0 and radius < amount then
			amount *= 1 + (radius / amount - 1) ^ 3
		end
		table.insert(result, math.max(0, radius + amount))
	end
	local factor = 1
	for _, pair in
		{
			{ width, result[1] + result[2] },
			{ width, result[3] + result[4] },
			{ height, result[1] + result[4] },
			{ height, result[2] + result[3] },
		}
	do
		if pair[2] > 0 then
			factor = math.min(factor, math.max(0, pair[1]) / pair[2])
		end
	end
	for i, radius in result do
		result[i] = radius * factor
	end
	return result
end

local function inside(
	x: number,
	y: number,
	left: number,
	top: number,
	right: number,
	bottom: number,
	r: { number }
): number
	if
		right <= left
		or bottom <= top
		or x < left - 0.5 / scale
		or y < top - 0.5 / scale
		or x > right + 0.5 / scale
		or y > bottom + 0.5 / scale
	then
		return 0
	end
	local radius, cx, cy = 0, 0, 0
	if x < left + r[1] and y < top + r[1] then
		radius, cx, cy = r[1], left + r[1], top + r[1]
	elseif x > right - r[2] and y < top + r[2] then
		radius, cx, cy = r[2], right - r[2], top + r[2]
	elseif x > right - r[3] and y > bottom - r[3] then
		radius, cx, cy = r[3], right - r[3], bottom - r[3]
	elseif x < left + r[4] and y > bottom - r[4] then
		radius, cx, cy = r[4], left + r[4], bottom - r[4]
	end
	local distance = if radius == 0
		then math.min(x - left, right - x, y - top, bottom - y)
		else radius - math.sqrt((x - cx) ^ 2 + (y - cy) ^ 2)
	-- Subpixel coverage prevents a moving edge from stepping between sample cells.
	return math.clamp(distance * scale + 0.5, 0, 1)
end

-- Only reflect exact grid coordinates. Fractional offsets that would
-- round differently at the opposite corner keep independent samples.
local function onGrid(value: number): boolean
	return math.abs(value) < 1048576 and value * 4 % 1 == 0
end

local function coverage(
	p: Prepared,
	left: number,
	top: number,
	right: number,
	bottom: number,
	r: { number },
	inverse: boolean,
	mirrors: { [number]: number }?
): { number }
	local result = table.create(p.pw * p.ph, if inverse then 1 else 0)
	if right <= left or bottom <= top then
		return result
	end
	local edge = 0.5 / scale
	-- Keep all rounding in the original raster coordinate system, even when
	-- only evaluating a strip. Shifting p.x can change a boundary by one ulp.
	local offset = p.columnOffset or 0
	local firstX = math.max(offset, math.ceil((left - edge - p.x) * scale - 0.5))
	local lastX = math.min(offset + p.pw - 1, math.floor((right + edge - p.x) * scale - 0.5))
	local firstY = math.max(0, math.ceil((top - edge - p.y) * scale - 0.5))
	local skipped = p.skippedRows or 0
	local split = p.skipAfter or p.ph
	local lastY = math.min(p.ph - 1, math.floor((bottom + edge - p.y) * scale - 0.5) - skipped)
	local rowSum = (top + bottom - 2 * p.y) * scale - 1
	local reflect = rowSum % 1 == 0 and r[1] == r[4] and r[2] == r[3]
		and onGrid(r[1]) and onGrid(r[2]) and onGrid(top) and onGrid(bottom) and onGrid(p.y)
	local straight = false
	for y = firstY, lastY do
		local sourceY = if y > split then y + skipped else y
		if reflect and sourceY * 2 > rowSum then
			local other = rowSum - sourceY
			if other > split + skipped then other -= skipped
			elseif other > split then other = -1 end
			if other >= firstY then
				table.move(result, other * p.pw + 1, (other + 1) * p.pw, y * p.pw + 1)
				if mirrors then mirrors[y] = other end
				straight = false
				continue
			end
		end
		local py = p.y + (sourceY + 0.5) / scale
		local leftRadius = if py < top + r[1] then r[1] elseif py > bottom - r[4] then r[4] else 0
		local rightRadius = if py < top + r[2] then r[2] elseif py > bottom - r[3] then r[3] else 0
		-- Between the corners a fully covered row depends on x alone.
		-- Fractional top and bottom rows must still evaluate their distances.
		local uniform = leftRadius == 0 and rightRadius == 0 and py - top >= edge and bottom - py >= edge
		if straight and uniform then
			table.move(result, (y - 1) * p.pw + 1, y * p.pw, y * p.pw + 1)
			continue
		end
		straight = uniform
		local firstCore = math.ceil((math.max(left + leftRadius, left + edge) - p.x) * scale - 0.5)
		local lastCore = math.floor((math.min(right - rightRadius, right - edge) - p.x) * scale - 0.5)
		local core = math.clamp(math.min(py - top, bottom - py) * scale + 0.5, 0, 1)
		local row = y * p.pw + 1 - offset
		for x = firstX, lastX do
			-- The row interior has constant coverage. Only the two curved/edge
			-- regions need the distance calculation (and its square root).
			local value = if x >= firstCore and x <= lastCore
				then core
				else inside(p.x + (x + 0.5) / scale, py, left, top, right, bottom, r)
			result[row + x] = if inverse then 1 - value else value
		end
	end
	return result
end

local function blur(values: { number }, width: number, height: number, sigma: number, clip: { number },
	firstColumn: number, mirrors: { [number]: number }, destination: { number }?, alpha: number): ({ number }, { number })
	local indices, weights = {}, {}
	local function store(i: number, value: number)
		if not (value > 0) then return end
		if destination then
			local a = value * alpha
			destination[i] = a + destination[i] * (1 - a)
		else
			table.insert(indices, i)
			table.insert(weights, value)
		end
	end
	if sigma == 0 then
		for i, coverageValue in values do
			store(i, coverageValue * clip[i])
		end
		return indices, weights
	end
	local radius = math.ceil(sigma * 3)
	local kernel, total = {}, 0
	for offset = -radius, radius do
		local weight = math.exp(-offset ^ 2 / (2 * sigma ^ 2))
		kernel[offset + radius + 1] = weight
		total += weight
	end
	for index, weight in kernel do
		kernel[index] = weight / total
	end
	local prefix: { number } = { [0] = 0 }
	for index, weight in kernel do
		prefix[index] = prefix[index - 1] + weight
	end
	-- Only horizontal samples are read again. Clip the vertical pass directly
	-- into the sparse layer, retaining the original kernel summation order.
	local horizontal = table.create(width * height, 0)
	-- Rounded-rectangle rows have constant spans and fractional edge coverage.
	-- Sum its contiguous spans through the Gaussian CDF instead of convolving
	-- the same interior pixel once per kernel tap.
	local spanStarts: { number } = {}
	local spanEnds: { number } = {}
	local spanValues: { number } = {}
	local lastCount = -1
	-- A full vertical kernel contained in a run of identical rows has
	-- the same sum at every y. Clip opacity is still sampled per pixel.
	local uniform = table.create(height, false)
	local runStart = 0
	local firstActive, lastActive = height, -1
	for y = 0, height - 1 do
		-- The horizontal convolution has identical input values. The vertical
		-- pass still accumulates in source order and applies its own clip.
		local other = mirrors[y]
		if other then
			table.move(horizontal, other*width+1, (other+1)*width, y*width+1)
			lastActive = y
			lastCount = -1
			continue
		end
		local spanCount = 0
		local same = true
		local first = 0
		local previous = 0
		for x = 0, width do
			local value = if x < width then values[y * width + x + 1] else 0
			if value ~= previous then
				if previous > 0 then
					spanCount += 1
					if same and (spanStarts[spanCount] ~= first or spanEnds[spanCount] ~= x - 1
						or spanValues[spanCount] ~= previous) then same = false end
					spanStarts[spanCount], spanEnds[spanCount], spanValues[spanCount] = first, x - 1, previous
				end
				first = x
				previous = value
			end
		end
		-- Identical span lists have identical horizontal convolutions. Reuse
		-- the computed doubles, including every fractional edge sample.
		local duplicate = same and spanCount == lastCount
		if not duplicate then runStart = y end
		if y - runStart >= 2 * radius then uniform[y - radius + 1] = true end
		lastCount = spanCount
		if spanCount == 0 then continue end
		firstActive = math.min(firstActive, y)
		lastActive = y
		if duplicate then
			table.move(horizontal, (y-1)*width+1, y*width, y*width+1)
			continue
		end
		-- Scatter each span only into columns its kernel can reach. Traversing
		-- spans in source order preserves the exact per-pixel accumulation.
		local row = y * width + 1
		for index = 1, spanCount do
			local firstX, lastX, value = spanStarts[index], spanEnds[index], spanValues[index]
			local left, right = firstX + radius, lastX + radius + 1
			for x = math.max(firstColumn, firstX - radius), math.min(width - 1, lastX + radius) do
				horizontal[row + x] += (prefix[math.min(2 * radius + 1, right - x)]
					- prefix[math.max(0, left - x)]) * value
			end
		end
	end
	local repeated: {number}? = nil
	for y = math.max(0, firstActive-radius), math.min(height-1, lastActive+radius) do
		if not uniform[y+1] then
			repeated = nil
		elseif not repeated then
			repeated = table.create(width)
		end
		local firstOffset = math.max(-radius, firstActive-y)
		local lastOffset = math.min(radius, lastActive-y)
		local firstRow = (y + firstOffset) * width + 1
		local x = firstColumn
		while x < width do
			local i = y * width + x + 1
			local opacity = clip[i]
			if opacity == 0 then
				x += 1
				continue
			end
			-- Neighboring columns share the filter taps. Each accumulator
			-- retains double precision and the scalar summation order.
			if not repeated and x+3 < width and clip[i+1] > 0 and clip[i+2] > 0 and clip[i+3] > 0 then
				local a,b,c,d = 0,0,0,0
				local sample = firstRow + x
				for k = firstOffset + radius + 1, lastOffset + radius + 1 do
					local weight = kernel[k]
					a += horizontal[sample] * weight
					b += horizontal[sample+1] * weight
					c += horizontal[sample+2] * weight
					d += horizontal[sample+3] * weight
					sample += width
				end
				store(i, math.clamp(a, 0, 1) * opacity)
				store(i+1, math.clamp(b, 0, 1) * clip[i+1])
				store(i+2, math.clamp(c, 0, 1) * clip[i+2])
				store(i+3, math.clamp(d, 0, 1) * clip[i+3])
				x += 4
				continue
			end
			local sum = if repeated then repeated[x+1] else nil
			if sum == nil then
				sum = 0
				local sample = firstRow + x
				for kernelIndex = firstOffset + radius + 1, lastOffset + radius + 1 do
					sum += horizontal[sample] * kernel[kernelIndex]
					sample += width
				end
				if repeated then repeated[x+1] = sum end
			end
			store(i, math.clamp(sum, 0, 1) * opacity)
			x += 1
		end
	end
	return indices, weights
end

-- Keep one central row whose complete vertical kernels lie in straight
-- spans of every layer and both clips. Removing adjacent identical rows
-- cannot change a retained convolution. Keep the original y coordinates
-- for corner distances, fractional offsets and radius normalization.
local function compactRows(spec: Spec, p: Prepared, height: number): Prepared
	local corner = 0
	for _, radius in spec.corners or {} do corner = math.max(corner, radius) end
	local top = math.max(corner, spec.border)
	local bottom = top
	for _, layer in spec.layers do
		local inset = if layer.inset then spec.border else 0
		local spread = if layer.inset then -layer.spread else layer.spread
		-- The normalized radius is bounded by the unscaled corner plus
		-- positive spread. Negative spread moves the straight edge inward.
		local edge = math.max(inset, corner) + math.max(0, -spread)
			+ math.ceil(layer.blur * scale * 1.5) / scale
		top = math.max(top, edge + layer.y)
		bottom = math.max(bottom, edge - layer.y)
	end
	local first = math.ceil((top - p.y) * scale) + 1
	local last = math.floor((height - bottom - p.y) * scale) - 2
	if first < 0 or last >= p.ph or last - first < 4 then return p end
	local compact = table.clone(p)
	compact.skipAfter = first
	compact.skippedRows = last - first
	compact.ph -= last - first
	return compact
end

local function expandRows(p: Prepared, data: buffer): buffer
	local skipped = p.skippedRows
	if not skipped then return data end
	local stride = p.pw * 4
	local head = (assert(p.skipAfter) + 1) * stride
	local result = buffer.create(buffer.len(data) + skipped * stride)
	buffer.copy(result, 0, data, 0, head)
	local copied = 1
	while copied <= skipped do
		local rows = math.min(copied, skipped + 1 - copied)
		buffer.copy(result, head + (copied - 1) * stride, result, head - stride, rows * stride)
		copied += rows
	end
	buffer.copy(result, head + skipped * stride, data, head)
	return result
end

local function pixels(view: View, spec: Spec, p: Prepared, width: number, height: number): (buffer?, string?)
	width = if p.slice then p.slice.bodyWidth else width
	local black, visible = true, 0
	for _, layer in spec.layers do
		local c = layer.color
		if c.alpha ~= 0 then
			visible += 1
			if c.r ~= 0 or c.g ~= 0 or c.b ~= 0 then black = false end
		end
	end
	if visible == 0 then return buffer.create(p.pw * p.ph * 4), nil end
	p = compactRows(spec, p, height)
	local count = p.pw * p.ph
	local run = view.running
	local workspace = if run then view.workspace else nil
	if workspace and workspace.count == count then
		buffer.fill(workspace.data, 0, 0)
	end
	if not workspace or workspace.count ~= count then
		-- A running transition can gain layers or color on the next frame.
		local composite = run ~= nil or visible > 1
		local channels = if composite and (run or not black) then count else 0
		workspace = {
			count = count,
			red = table.create(channels, 0),
			green = table.create(channels, 0),
			blue = table.create(channels, 0),
			alpha = table.create(if composite then count else 0, 0),
			data = buffer.create(count * 4),
		}
		if run then
			view.workspace = workspace
		end
	end
	local scratch = assert(workspace)
	local red, green, blue, alpha = scratch.red, scratch.green, scratch.blue, scratch.alpha
	local outerR = radii(spec.corners, 0, 0, width, height)
	local border = spec.border
	local key = string.format("%.17g:%.17g:%.17g:%.17g:%d:%d:%.17g", width, height, p.x, p.y, p.pw, p.ph, border)
		.. ":" .. tostring(p.columnOffset or 0) .. ":" .. tostring(p.discardLeft or 0) .. ":"
		.. tostring(p.skipAfter) .. ":" .. tostring(p.skippedRows) .. ":" .. table.concat(outerR, ":")
	local cache = view.cache
	if not cache or cache.key ~= key then
		local outerClip = coverage(p, 0, 0, width, height, outerR, true)
		cache = { key = key, outerClip = outerClip, innerClip = nil, layers = {} }
		view.cache = cache
	end
	local masks: RasterCache = assert(cache)

	for index = #spec.layers, 1, -1 do
		local layer = spec.layers[index]
		if layer.color.alpha == 0 then
			continue
		end
		local color, failure = NativeColors.fromRgba(layer.color)
		if not color then
			return nil, failure
		end
		local inset = if layer.inset then border else 0
		local spread = if layer.inset then -layer.spread else layer.spread
		local left, top = inset + layer.x - spread, inset + layer.y - spread
		local right, bottom = width - inset + layer.x + spread, height - inset + layer.y + spread
		local shapeR = radii(spec.corners, inset, spread, right - left, bottom - top)
		if layer.inset and not masks.innerClip then
			local innerR = radii(spec.corners, border, 0, width - 2 * border, height - 2 * border)
			masks.innerClip = coverage(p, border, border, width - border, height - border, innerR, false)
		end
		local clips = if layer.inset then assert(masks.innerClip) else masks.outerClip
		local maskKey = string.format(
			"%.17g:%.17g:%.17g:%.17g:%s",
			layer.x,
			layer.y,
			layer.blur,
			layer.spread,
			tostring(layer.inset)
		)
		local saved = masks.layers[index]
		local raster: RasterLayer
		if saved and saved.key == maskKey then
			raster = saved
		else
			local mirrors = {}
			local mask = coverage(p, left, top, right, bottom, shapeR, layer.inset, mirrors)
			-- A transient resize strip is assembled into the final RGBA
			-- image immediately. Composite black layers without allocating
			-- sparse color-animation masks for the discarded strip.
			local destination = if p.columnOffset and black and visible > 1 and not run then alpha else nil
			local indices, values = blur(mask, p.pw, p.ph, layer.blur * scale / 2, clips,
				p.discardLeft or 0, mirrors, destination, 1 - color.transparency)
			if destination then continue end
			raster = { key = maskKey, indices = indices, values = values }
			masks.layers[index] = raster
		end

		-- Geometry owns this sparse coverage. Color-only animation updates
		-- composite the affected samples without scanning transparent interiors.
		if visible == 1 then
			-- A single layer has no destination contribution. Preserve the
			-- multiply/divide rounding for fractional RGB and tiny coverage.
			local data = scratch.data
			local opacity = 1 - color.transparency
			local r, g, b = color.value.R, color.value.G, color.value.B
			for sampleIndex, offset in raster.indices do
				local a = raster.values[sampleIndex] * opacity
				if a > 0 then
					local start = (offset - 1) * 4
					if not black then
						buffer.writeu8(data, start, math.round(math.clamp(r * a / a, 0, 1) * 255))
						buffer.writeu8(data, start + 1, math.round(math.clamp(g * a / a, 0, 1) * 255))
						buffer.writeu8(data, start + 2, math.round(math.clamp(b * a / a, 0, 1) * 255))
					end
					buffer.writeu8(data, start + 3, math.round(math.clamp(a, 0, 1) * 255))
				end
			end
			return expandRows(p, data), nil
		end
		if black then
			for sampleIndex, offset in raster.indices do
				local a = raster.values[sampleIndex] * (1 - color.transparency)
				alpha[offset] = a + alpha[offset] * (1 - a)
			end
			continue
		end
		for sampleIndex, offset in raster.indices do
			local a = raster.values[sampleIndex] * (1 - color.transparency)
			red[offset] = color.value.R * a + red[offset] * (1 - a)
			green[offset] = color.value.G * a + green[offset] * (1 - a)
			blue[offset] = color.value.B * a + blue[offset] * (1 - a)
			alpha[offset] = a + alpha[offset] * (1 - a)
		end
	end
	local data = scratch.data
	-- A zero-initialized RGBA buffer already has the exact RGB channels
	-- for a stack of black layers. Animated workspaces are cleared above.
	if black then
		for i, a in alpha do
			if a > 0 then
				buffer.writeu8(data, i * 4 - 1, math.round(math.clamp(a, 0, 1) * 255))
				if run then alpha[i] = 0 end
			end
		end
		return expandRows(p, data), nil
	end
	for i = 1, count do
		local a = alpha[i]
		if a > 0 then
			buffer.writeu8(data, (i - 1) * 4, math.round(math.clamp(red[i] / a, 0, 1) * 255))
			buffer.writeu8(data, (i - 1) * 4 + 1, math.round(math.clamp(green[i] / a, 0, 1) * 255))
			buffer.writeu8(data, (i - 1) * 4 + 2, math.round(math.clamp(blue[i] / a, 0, 1) * 255))
			buffer.writeu8(data, (i - 1) * 4 + 3, math.round(math.clamp(a, 0, 1) * 255))
			if run then
				red[i], green[i], blue[i], alpha[i] = 0, 0, 0, 0
			end
		end
	end
	return expandRows(p, data), nil
end

local function upload(image: EditableImage, p: Prepared, data: buffer)
	image:WritePixelsBuffer(Vector2.zero, Vector2.new(p.pw, p.ph), data)
end

local function release(image: EditableImage?, sharedKey: string?)
	if not image then
		return
	end
	if sharedKey then
		local entry = assert(sharedRasters[sharedKey])
		assert(entry.image == image and entry.references > 0)
		entry.references -= 1
		if entry.references > 0 then
			return
		end
		sharedRasters[sharedKey] = nil
	end
	image:Destroy()
end

-- A horizontal slice proves that the left edge and center are independent
-- of the right edge, including the full Gaussian support. Reuse those exact
-- bytes on width changes. The dirty strip includes a halo for the horizontal
-- pass, which is discarded when assembling the final upload.
local function resizePixels(view: View, spec: Spec, p: Prepared, width: number, height: number): (buffer?, string?)
	local old = view.bounds
	if not old or not p.slice or not old.slice or not p.widthIndependentKey
		or p.widthIndependentKey ~= old.widthIndependentKey or old.x ~= p.x or old.y ~= p.y
		or old.ph ~= p.ph or view.sharedKey ~= old.key then return nil, nil end
	local cache = if old.pw * old.ph >= 32768 then large else small
	local previous = cache.recent[old.key]
	if not previous then return nil, nil end
	if old.pw == p.pw and old.slice.bodyWidth == p.slice.bodyWidth then
		return previous, nil
	end
	local split = math.min(old.slice.center.Max.X, p.slice.center.Max.X)
	local halo = 0
	for _, layer in spec.layers do
		halo = math.max(halo, math.ceil(layer.blur * scale * 1.5))
	end
	local start = split - halo
	if start <= 0 then return nil, nil end
	local strip = table.clone(p)
	strip.columnOffset = start
	-- The halo contributes to horizontal input spans only. Its output
	-- columns come from the previous image and are never sampled vertically.
	strip.discardLeft = halo
	strip.pw -= start
	local right, failure = view.rasterize(view, spec, strip, width, height)
	if not right then return nil, failure end
	local data = buffer.create(p.pw * p.ph * 4)
	for row = 0, p.ph - 1 do
		local target = row * p.pw * 4
		buffer.copy(data, target, previous, row * old.pw * 4, split * 4)
		buffer.copy(data, target + split * 4, right, (row * strip.pw + halo) * 4, (p.pw - split) * 4)
	end
	return data, nil
end

local function write(
	view: View,
	spec: Spec,
	p: Prepared,
	width: number,
	height: number,
	share: boolean
): (boolean, string?)
	if view.key == p.key then
		return true, nil
	end
	local position, a = NativeDimensions.pair(p.x, p.y, Vector2.new(width, height))
	local size, b = NativeDimensions.pair(p.width, p.height, Vector2.new(width, height))
	if not position or not size then
		return false, a or b
	end
	local previous = view.image
	local entry = if share then sharedRasters[p.key] else nil
	local image: EditableImage? = if entry then entry.image else nil
	local reuse = false
	if not image then
		local cache = if p.pw * p.ph >= 32768 then large else small
		local data = if share then cache.recent[p.key] else nil
		if data then
			table.remove(cache.order, assert(table.find(cache.order, p.key)))
			table.insert(cache.order, p.key)
		else
			local pixelsData, failure
			if share then pixelsData, failure = resizePixels(view, spec, p, width, height) end
			if not pixelsData and not failure then
				pixelsData, failure = view.rasterize(view, spec, p, width, height)
			end
			if not pixelsData then return false, failure end
			data = pixelsData
		end
		-- A shared texture is immutable, even when this view is its last user.
		-- Animated samples must first acquire a private writable image.
		reuse = previous ~= nil and view.sharedKey == nil and previous.Size == Vector2.new(p.pw, p.ph)
		local allocated, result = pcall(function()
			return if reuse
				then previous
				else game:GetService("AssetService"):CreateEditableImage({ Size = Vector2.new(p.pw, p.ph) })
		end)
		if not allocated or not result then
			return false, "native-editable-shadow-allocation-failed"
		end
		image = result
		local written, writeFailure = pcall(view.upload, result, p, data)
		if not written then
			if not reuse then
				result:Destroy()
			end
			return false, tostring(writeFailure)
		end
		if share then retain(cache, p.key, data) end
	end
	local target = assert(image)
	local ok, err = pcall(function()
		view.label.ImageContent = Content.fromObject(target)
		view.label.ScaleType = if p.slice then Enum.ScaleType.Slice else Enum.ScaleType.Stretch
		view.label.SliceCenter = if p.slice then p.slice.center else Rect.new()
		view.label.SliceScale = if p.slice then 1 / scale else 1
		view.label.Position = position
		view.label.Size = size
	end)
	if not ok then
		if not entry and not reuse then
			target:Destroy()
		end
		return false, tostring(err)
	end
	if share then
		if not entry then
			entry = { image = target, references = 0 }
			sharedRasters[p.key] = entry
		end
		local shared = assert(entry)
		shared.references += 1
	end
	local oldKey = view.sharedKey
	view.image = target
	view.sharedKey = if share then p.key else nil
	view.key = p.key
	view.bounds = p
	if previous ~= target then
		release(previous, oldKey)
	end
	return true, nil
end
local function prepareTransition(from: Spec, to: Spec, width: number, height: number): (Prepared?, string?)
	local startBounds, failure = NativeShadow.prepare(from, width, height)
	local endBounds, endFailure = NativeShadow.prepare(to, width, height)
	if not startBounds or not endBounds then
		return nil, failure or endFailure
	end
	local x = math.min(startBounds.x, endBounds.x)
	local y = math.min(startBounds.y, endBounds.y)
	local w = math.max(startBounds.x + startBounds.width, endBounds.x + endBounds.width) - x
	local h = math.max(startBounds.y + startBounds.height, endBounds.y + endBounds.height) - y
	local bounds: Prepared = {
		x = x,
		y = y,
		width = w,
		height = h,
		pw = w * scale,
		ph = h * scale,
		key = "transition",
	}
	bounds.slice = ShadowSlice.prepare(width, bounds.x, bounds.width, bounds.ph, ShadowSlice.edge(from, to))
	if bounds.slice then
		bounds.pw = bounds.slice.pixelWidth
	end
	local work = 0
	for index = 1, math.max(#from.layers, #to.layers) do
		local a, b = from.layers[index], to.layers[index]
		work += 4 * math.ceil(math.max(if a then a.blur else 0, if b then b.blur else 0) * scale * 1.5) + 3
	end
	if bounds.pw > 1024 or bounds.ph > 1024 or bounds.pw * bounds.ph * work > 16000000 then
		return nil, "raster-transition-budget-provider-required"
	end
	return bounds, nil
end

local function prepareFrame(spec: Spec, bounds: Prepared, width: number, height: number): (Prepared?, string?)
	-- A fixed raster envelope preserves the native body's size and hit target.
	local prepared, failure = NativeShadow.prepare(spec, width, height)
	if not prepared then
		return nil, failure
	end
	local frame = table.clone(bounds)
	frame.key = prepared.key
		.. string.format(
			"|transition:%.17g:%.17g:%d:%d:%.17g",
			frame.x,
			frame.y,
			frame.pw,
			frame.ph,
			if frame.slice then frame.slice.bodyWidth else width
		)
	return frame, nil
end

function NativeShadow.create(parent: Instance, onDiagnostic: ((string) -> ())?, onProfile: Profiler.Sink?): View
	local label = Instance.new("ImageLabel")
	label.Name = "CssShadow"
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Active = false
	label.Selectable = false
	label.Parent = parent
	local view: View
	local backend: ShadowTransition.Backend<Prepared> = {
		key = function(plan)
			return plan.key
		end,
		prepareTransition = prepareTransition,
		prepareFrame = prepareFrame,
		write = function(spec, prepared, width, height, share)
			return write(view, spec, prepared, width, height, share)
		end,
		releaseTransient = function(settled)
			view.workspace = nil
			if settled then
				view.cache = nil
			end
		end,
	}
	view = {
		parent = label,
		backend = backend,
		label = label,
		image = nil,
		sharedKey = nil,
		key = nil,
		current = nil,
		target = nil,
		targetKey = nil,
		width = nil,
		height = nil,
		running = nil,
		playback = nil,
		driver = nil,
		tween = nil,
		changed = nil,
		completed = nil,
		onDiagnostic = onDiagnostic,
		rasterize = Profiler.wrap(onProfile, "shadow.raster", pixels),
		upload = Profiler.wrap(onProfile, "shadow.upload", upload),
		destroyed = false,
		cache = nil,
		bounds = nil,
		workspace = nil,
	} :: View
	return view
end

function NativeShadow.apply(
	view: View,
	spec: Spec,
	prepared: Prepared,
	width: number,
	height: number,
	config: Transitions.Config?
): (boolean, string?)
	return ShadowTransition.apply(view, spec, prepared, width, height, config)
end
function NativeShadow.destroy(view: View)
	if view.destroyed then
		return
	end
	ShadowTransition.destroy(view)
	view.current = nil
	view.cache = nil
	view.bounds = nil
	view.target = nil
	view.onDiagnostic = nil
	view.rasterize = pixels
	view.upload = upload
	view.label:Destroy()
	release(view.image, view.sharedKey)
	view.image = nil
	view.sharedKey = nil
	view.key = nil
end
return NativeShadow

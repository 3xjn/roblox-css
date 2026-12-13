--!optimize 2
-- Studio client, with EditableImage enabled. Compare each upload with an
-- independent rasterization and release every live image between mounts.
local shadows = require(game.ReplicatedStorage.RobloxStylingDemo.Css.NativeShadow)
local parent = Instance.new("Frame")
local draws = 0
local function render(width, tint, inset, height)
	height = height or 12
	local spec = {
		border = 1,
		corners = { topLeft = 3, topRight = 4, bottomLeft = 2, bottomRight = 1 },
		layers = {{x = 1, y = 1, spread = 0, blur = 2, inset = inset,
			color = {r = tint, g = 0.25, b = 0.15, alpha = 0.63}}},
	}
	local p = assert(shadows.prepare(spec, width, height))
	local ref = shadows.create(parent)
	local expected = buffer.tostring(assert(ref.rasterize(ref, spec, p, width, height)))
	shadows.destroy(ref)
	local view = shadows.create(parent, nil, function(sample)
		if sample.phase == "shadow.raster" then draws += 1 end
	end)
	local upload = view.upload
	local actual
	view.upload = function(image, plan, data)
		actual = buffer.tostring(data)
		upload(image, plan, data)
	end
	assert(shadows.apply(view, spec, p, width, height))
	assert(actual == expected, "Shadow upload differs from uncached bytes")
	shadows.destroy(view)
	assert(view.image == nil)
	return actual
end
local original = render(41, 0.9, false)
local first = draws
assert(render(41, 0.9, false) == original and draws == first)
assert(render(41, 0.8, false) ~= original)
assert(render(41, 0.9, true) ~= original)
local large = render(41, 0.7, false, 400)
for i = 1, 33 do render(15 + i, i / 40, false) end
local before = draws
assert(render(41, 0.7, false, 400) == large and draws == before)
assert(render(41, 0.9, false) == original and draws == before + 1)
parent:Destroy()
return { uploads = 40, rasterizations = draws }

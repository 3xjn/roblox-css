--!optimize 2
-- Studio client. Compare every resized upload to an uncropped, cold raster.
local shadows = require(game.ReplicatedStorage.RobloxStylingDemo.Css.NativeShadow)
local parent = Instance.new("Frame")
local cases, strips, draws, uploads = 0,0,0,0
local function exercise(spec, height)
	local view = shadows.create(parent)
	local raster, upload = view.rasterize, view.upload
	local expected, fullWidth
	view.rasterize = function(owner, current, plan, w, h)
		draws += 1
		if plan.pw < fullWidth then strips += 1 end
		return raster(owner,current,plan,w,h)
	end
	view.upload = function(image,plan,data)
		uploads += 1
		if buffer.tostring(data) ~= expected then
			for i=0,buffer.len(data)-1 do
				local a,b = buffer.readu8(data,i),string.byte(expected,i+1)
				assert(a==b, string.format("pixel %d,%d channel %d got %d expected %d split %d pw %d %s",
					i//4%plan.pw,i//4//plan.pw,i%4,a,b,plan.slice.center.Max.X,plan.pw,plan.key))
			end
		end
		upload(image,plan,data)
	end
	local function check(width)
		local plan = assert(shadows.prepare(spec,width,height))
		fullWidth = plan.pw
		local ref = shadows.create(parent)
		expected = buffer.tostring(assert(ref.rasterize(ref,spec,plan,width,height)))
		shadows.destroy(ref)
		local ok,why = shadows.apply(view,spec,plan,width,height)
		assert(ok,why)
		cases += 1
	end
	check(47)
	for i=1,17 do check(47 + 2 * (i/17)^2) end
	check(77)
	check(76.999)
	check(45.3)
	check(25.8)
	check(90.35)
	spec.layers[1].color.r = 0.78
	check(90.45)
	spec.border += 0.25
	check(91.3)
	height += 0.125
	check(91.35)
	check(91.55)
	shadows.destroy(view)
end
local function layer(x,y,blur,spread,inset)
	return {x=x,y=y,blur=blur,spread=spread,inset=inset,color={r=0.15,g=0.3,b=0.1,alpha=0.47}}
end
exercise({border=0,corners={topLeft=8,topRight=8,bottomLeft=8,bottomRight=8},
	layers={layer(0,1,3,0,false),layer(0,1,2,-1,false)}},30)
exercise({border=1.25,corners={topLeft=2,topRight=7.7,bottomLeft=4.8,bottomRight=3},
	layers={layer(-1.25,1.5,1.75,0.8,true),layer(2,-1,3.25,1.5,false)}},18.75)
exercise({border=2,layers={layer(-3,2,0,-1,false),layer(0,0,0,3,true)}},19)
exercise({border=1,layers={layer(0,-1,0,0,false)}},30)
-- Multi-layer black strips composite directly. Exercise the fallback to
-- reusable color masks when exercise() subsequently changes the tint.
local black = {layer(0,1,3,0,false),layer(0,1,2,-1,false),layer(0,-1,0,0,true)}
for _,item in black do item.color={r=0,g=0,b=0,alpha=0.05} end
exercise({border=1,corners={topLeft=8,topRight=8,bottomLeft=8,bottomRight=8},layers=black},30)
-- Exercise the same retained workspace as an animation, including a
-- transparent frame between color changes. RGB never affects coverage.
do
	local view=shadows.create(parent)
	view.running={}
	local spec={border=0,corners={topLeft=8,topRight=8,bottomLeft=8,bottomRight=8},
		layers={layer(0,1,3,0,false),layer(0,1,2,-1,false)}}
	-- Transition samples share the endpoint canvas even at zero opacity.
	local plan=assert(shadows.prepare(spec,52.0625,30))
	local function paint(red,alpha)
		for _,item in spec.layers do item.color={r=red,g=0,b=0,alpha=alpha} end
		return buffer.tostring(assert(view.rasterize(view,spec,plan,52.0625,30)))
	end
	local colored=paint(1,0.47)
	local black=paint(0,0.47)
	assert(colored~=black)
	for i=1,#colored,4 do
		assert(black:sub(i,i+2)=="\0\0\0" and black:byte(i+3)==colored:byte(i+3))
	end
	assert(paint(0,0)==string.rep("\0",#colored),"nonzero transparent frame")
	-- Force the general compositor with a second layer outside the fixed
	-- canvas. Its zero coverage must leave the first layer byte-identical.
	local other=spec.layers[2]
	other.x=1000
	for _,red in {0,0.5,1} do
		local reference=paint(red,0.47)
		other.color.alpha=0
		local direct=buffer.tostring(assert(view.rasterize(view,spec,plan,52.0625,30)))
		assert(direct==reference,"single-layer composition differed")
	end
	other.x=0
	assert(paint(1,0.47)==colored and paint(0,0.47)==black,"stale workspace channels")
	view.running=nil
	shadows.destroy(view)
end
-- A single kernel-height crop cannot reuse any vertical sums. Compare
-- each center row against the full raster across corners and clip changes.
local rows = 0
for _, inset in {false, true, "mixed", "symmetric"} do
	local spec = {border=1.25, corners={topLeft=5,topRight=3,bottomLeft=7,bottomRight=4},
		layers={layer(0.5,5,2,-0.25,inset == true)}}
	if inset == "symmetric" then
		-- The uncropped raster can reflect its bottom corners. A short
		-- crop around a bottom row cannot use the distant top samples.
		spec.corners={topLeft=8,topRight=5,bottomLeft=8,bottomRight=5}
		table.insert(spec.layers, layer(0,-1,1.5,0,true))
	elseif inset == "mixed" then
		-- Unequal support on opposite sides of the shared straight band.
		table.insert(spec.layers, layer(-0.25,-4.75,1.75,2.125,true))
		table.insert(spec.layers, layer(1.5,0,0,-2,false))
	end
	local width, height = 41.25, 65.5
	local plan = assert(shadows.prepare(spec,width,height))
	local view = shadows.create(parent)
	local full = buffer.tostring(assert(view.rasterize(view,spec,plan,width,height)))
	local radius, stride = 6, plan.pw * 4
	for row = radius, plan.ph - radius - 1 do
		local crop = table.clone(plan)
		crop.ph = radius * 2 + 1
		crop.y += (row - radius) / 2
		local pixels = buffer.tostring(assert(view.rasterize(view,spec,crop,width,height)))
		assert(pixels:sub(radius * stride + 1, (radius + 1) * stride)
			== full:sub(row * stride + 1, (row + 1) * stride), "Vertical blur mismatch at row " .. row)
		rows += 1
	end
	shadows.destroy(view)
end
parent:Destroy()
assert(strips > 30 and cases == uploads and draws < cases)
return {cases=cases,strips=strips,draws=draws,uploads=uploads,rows=rows}

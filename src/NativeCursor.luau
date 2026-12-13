--!optimize 2
--!strict
-- A single mouse is shared by every root. Resolve overlapping descendants
-- once after their enter/leave events, never on every frame of a drag.
local NativeCursor = {}
local input = game:GetService("UserInputService")
local players = game:GetService("Players")
local guiService = game:GetService("GuiService")
local hand = "rbxasset://SystemCursors/PointingHand"
local registered: {[Instance]: string} = {}
local previous: string? = nil
local queued = false

local function refresh()
	queued = false
	local player = players.LocalPlayer
	local gui = player and player:FindFirstChildOfClass("PlayerGui")
	local pointer = false
	if gui and input.MouseEnabled then
		local pos = input:GetMouseLocation() - guiService:GetGuiInset()
		for _, hit in gui:GetGuiObjectsAtPosition(pos.X, pos.Y) do
			local value = registered[hit]
			if value then
				pointer = value == "pointer"
				break
			end
			if hit.Active then break end
		end
	end
	if pointer and previous == nil then
		previous = input.MouseIcon
		input.MouseIcon = hand
	elseif not pointer and previous ~= nil then
		if input.MouseIcon == hand then input.MouseIcon = previous end
		previous = nil
	end
end

local function schedule()
	if queued then return end
	queued = true
	task.defer(refresh)
end

function NativeCursor.bind(target: GuiObject, cursor: string?): (() -> ())?
	if not cursor or not players.LocalPlayer then return nil end
	registered[target] = cursor
	local enter = target.MouseEnter:Connect(schedule)
	local leave = target.MouseLeave:Connect(schedule)
	schedule()
	return function()
		enter:Disconnect()
		leave:Disconnect()
		registered[target] = nil
		schedule()
	end
end

return NativeCursor

-- Preview of the redesigned Status screen, opened with K so it does not fight
-- the current menu on J. Once you are happy with it, open StatusMenu from the
-- menu's own J handler instead and delete this script.

local ContextActionService = game:GetService("ContextActionService")

local StatusMenu = require(script.Parent:WaitForChild("StatusMenu"))

local menu = StatusMenu.new({ ToggleKeyLabel = "K" })

-- The other tabs still live in the current menu; say which one was asked for.
menu.TabRequested:Connect(function(tabName)
	print("[StatusMenu] tab requested:", tabName)
end)

ContextActionService:BindAction("StatusMenuPreviewToggle", function(_, state)
	if state == Enum.UserInputState.Begin then
		menu:Toggle()
	end
	return Enum.ContextActionResult.Sink
end, true, Enum.KeyCode.K)
ContextActionService:SetTitle("StatusMenuPreviewToggle", "Stats")

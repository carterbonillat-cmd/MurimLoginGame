-- Preview of the redesigned Status screen, opened with K so it does not fight
-- the current menu on J. Once you are happy with it, open StatusMenu from the
-- menu's own J handler instead and delete this script.
--
-- Try the other looks by setting a "Theme" attribute on this script in Studio:
-- Ember (default), Plum or Sheet.

local ContextActionService = game:GetService("ContextActionService")

local StatusMenu = require(script.Parent:WaitForChild("StatusMenu"))

local theme = script:GetAttribute("Theme")
local menu = StatusMenu.new({
	Theme = if type(theme) == "string" then theme else "Ember",
	ToggleKeyLabel = "K",
})

ContextActionService:BindAction("StatusMenuPreviewToggle", function(_, state)
	if state == Enum.UserInputState.Begin then
		menu:Toggle()
	end
	return Enum.ContextActionResult.Sink
end, true, Enum.KeyCode.K)
ContextActionService:SetTitle("StatusMenuPreviewToggle", "Stats")

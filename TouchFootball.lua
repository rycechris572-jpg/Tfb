-- Check for table that is shared between executions.
if not shared then
	return warn("No shared, no script.")
end

-- Replace an earlier run instead of stacking a second copy.
if shared.TouchFootball then
	shared.TouchFootball.detach()
end

-- Module table.
local TouchFootball = {}
TouchFootball.detached = false

-- Services.
local playersService = game:GetService("Players")
local runService = game:GetService("RunService")
local userInputService = game:GetService("UserInputService")
local virtualInput = game:GetService("VirtualInputManager")
local replicatedStorage = game:GetService("ReplicatedStorage")
local workspaceService = game:GetService("Workspace")

-- Constants.
local COLORS = {
	window = Color3.fromRGB(18, 18, 20),
	side = Color3.fromRGB(22, 22, 24),
	card = Color3.fromRGB(24, 24, 26),
	line = Color3.fromRGB(46, 46, 50),
	field = Color3.fromRGB(30, 30, 33),
	tab = Color3.fromRGB(40, 40, 44),
	text = Color3.fromRGB(235, 235, 238),
	dim = Color3.fromRGB(150, 150, 156),
	accent = Color3.fromRGB(150, 96, 118),
	good = Color3.fromRGB(90, 200, 120),
	bad = Color3.fromRGB(220, 70, 70),
	enemy = Color3.fromRGB(220, 80, 80),
	teammate = Color3.fromRGB(90, 200, 120),
	ball = Color3.fromRGB(255, 190, 80),
}

local BALL_WORDS = { "football", "pigskin", "ball" }
-- Moves that get an on-screen button. Keys are named after the setting they use.
local SKILLS = {
	{ id = "sneaky", label = "Sneaky", on = "sneakyOn", show = "sneakyButton", toggle = "sneakyToggle", key = "sneakyKey" },
	{ id = "dribble", label = "Poker", on = "dribbleOn", show = "dribbleButton", toggle = "dribbleToggle", key = "dribbleKey" },
	{ id = "juggle", label = "Juggle", on = "juggleOn", show = "juggleButton", toggle = "juggleToggle", key = "juggleKey" },
}

-- Keys a keybind row cycles through on devices without a keyboard.
local BIND_CHOICES = { "None", "Q", "E", "R", "F", "C", "V", "X", "Z", "G", "H", "LeftShift", "LeftControl", "Space", "MouseButton1", "MouseButton2" }

local DEFAULT_MENU_KEY_1 = "B"
local DEFAULT_MENU_KEY_2 = "P"

-- State.
local localPlayer = playersService.LocalPlayer
local currentCamera = workspaceService.CurrentCamera
local connections = {}
local espObjects = {}
local ballObjects = nil
local fovCircle = nil
local infoUpdaters = {}
local activeDrag = nil
local listeningBind = nil
local ballCache = nil
local ballScanAt = 0
local lastCatchAt = 0
local statusDot = nil
local statusText = nil
local statusNoteUntil = 0
local skillButtons = {}
local compact = false
local gui = nil
local window = nil
local lockButton = nil
local reopenButton = nil
local aimLocked = false
local lockTarget = nil
local skillState = { sneakyHeld = nil, dribbleAt = 0, juggleAt = 0 }

local Settings = {
	-- Visuals.
	espEnabled = false,
	espBoxes = true,
	espNames = true,
	espDistance = true,
	espTracers = false,
	espTeammates = true,
	espMaxDistance = 600,
	ballEsp = true,
	ballTracer = true,
	ballDistance = true,

	-- Aimbot.
	aimEnabled = false,
	aimKey = "MouseButton2",
	aimMethod = "Camera",
	aimTargets = "Teammates",
	aimPart = "HumanoidRootPart",
	aimFov = 160,
	aimShowFov = true,
	aimSmooth = 0.35,
	aimPredict = true,
	aimThrowSpeed = 90,

	-- Skills.
	autoCatch = false,
	catchRange = 18,
	catchPart = "HumanoidRootPart",
	ballName = "",
	speedOn = false,
	speedValue = 24,
	jumpOn = false,
	jumpValue = 60,

	-- Moves. Each one presses the key the game uses for it, so set that key first.
	sneakyOn = false,
	sneakyKey = "None",
	sneakyToggle = "None",
	sneakyButton = true,
	dribbleOn = false,
	dribbleKey = "None",
	dribbleToggle = "None",
	dribbleButton = true,
	dribbleRate = 0.15,
	dribbleNeedBall = true,
	juggleOn = false,
	juggleKey = "None",
	juggleToggle = "None",
	juggleButton = true,
	juggleRate = 0.35,
	juggleNeedBall = true,

	-- Misc.
	lockButton = true,
	lockMode = "Toggle",
	lockSticky = true,

	menuKey1 = DEFAULT_MENU_KEY_1,
	menuKey2 = DEFAULT_MENU_KEY_2,
}

---Create an instance, apply properties, then parent it last.
---@param className string
---@param properties table
---@param parent Instance?
---@return Instance
local function create(className, properties, parent)
	local instance = Instance.new(className)
	for property, value in pairs(properties) do
		instance[property] = value
	end

	instance.Parent = parent
	return instance
end

---Round the corners of a gui object.
---@param parent Instance
---@param radius number
local function corner(parent, radius)
	create("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

---Add a thin outline to a gui object.
---@param parent Instance
---@param color Color3?
local function outline(parent, color)
	create("UIStroke", {
		Color = color or COLORS.line,
		Thickness = 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, parent)
end

---Keep a connection so detach can drop it.
---@param signal RBXScriptSignal
---@param callback function
---@return RBXScriptConnection
local function connect(signal, callback)
	local connection = signal:Connect(callback)
	table.insert(connections, connection)
	return connection
end

---Show a short note in the status footer.
---@param text string
local function notify(text)
	if statusText then
		statusText.Text = text
		statusNoteUntil = os.clock() + 3
	end
end

---Check whether a bound key or mouse button is held.
---@param name string
---@return boolean
local function isBindDown(name)
	if name == "None" then
		return false
	end

	local keyOk, keyCode = pcall(function()
		return Enum.KeyCode[name]
	end)
	if keyOk and keyCode then
		return userInputService:IsKeyDown(keyCode)
	end

	local mouseOk, inputType = pcall(function()
		return Enum.UserInputType[name]
	end)
	if mouseOk and inputType then
		return userInputService:IsMouseButtonPressed(inputType)
	end

	return false
end

---Name a pressed input the way the keybind rows store it.
---@param input InputObject
---@return string?
local function bindName(input)
	if input.UserInputType == Enum.UserInputType.Keyboard then
		return input.KeyCode.Name
	end

	local inputType = input.UserInputType
	if inputType == Enum.UserInputType.MouseButton1 or inputType == Enum.UserInputType.MouseButton2 or inputType == Enum.UserInputType.MouseButton3 then
		return inputType.Name
	end

	return nil
end

---Check whether a player is on our team.
---@param player Player
---@return boolean
local function isTeammate(player)
	return player.Team ~= nil and player.Team == localPlayer.Team
end

---Check whether a player fits the aimbot target mode.
---@param player Player
---@return boolean
local function matchesTargetMode(player)
	if Settings.aimTargets == "Everyone" then
		return true
	end

	-- Without teams there is nobody to tell apart, so everyone qualifies.
	if localPlayer.Team == nil then
		return true
	end

	if Settings.aimTargets == "Teammates" then
		return isTeammate(player)
	end

	return not isTeammate(player)
end

--------------------------------------------------------------------------------
-- Ball
--------------------------------------------------------------------------------

---Check whether a part looks like the football.
---@param instance Instance
---@return boolean
local function isBall(instance)
	if not instance:IsA("BasePart") then
		return false
	end

	local name = instance.Name:lower()
	local custom = Settings.ballName:lower()
	if custom ~= "" then
		return name == custom
	end

	for _, word in ipairs(BALL_WORDS) do
		if name:find(word, 1, true) then
			return true
		end
	end

	return false
end

---Find the football, rescanning at most once a second.
---@return BasePart?
local function getBall()
	if ballCache and ballCache.Parent then
		return ballCache
	end

	local now = os.clock()
	if now - ballScanAt < 1 then
		return nil
	end

	ballScanAt = now
	ballCache = nil

	local fallback = nil
	for _, instance in ipairs(workspaceService:GetDescendants()) do
		if isBall(instance) then
			if not instance.Anchored then
				ballCache = instance
				return instance
			end

			fallback = fallback or instance
		end
	end

	ballCache = fallback
	return fallback
end

---Find who is carrying the ball, if anyone.
---@param ball BasePart
---@return Player?
local function getCarrier(ball)
	local model = ball:FindFirstAncestorOfClass("Model")
	if not model then
		return nil
	end

	return playersService:GetPlayerFromCharacter(model)
end

--------------------------------------------------------------------------------
-- Drawing helpers
--------------------------------------------------------------------------------

---Create a drawing object.
---@param kind string
---@param properties table
---@return table
local function newDrawing(kind, properties)
	local object = Drawing.new(kind)
	for property, value in pairs(properties) do
		object[property] = value
	end

	return object
end

---Remove every drawing in a table.
---@param objects table
local function removeDrawings(objects)
	for _, object in pairs(objects) do
		pcall(function()
			object:Remove()
		end)
	end
end

---Hide every drawing in a table.
---@param objects table
local function hideDrawings(objects)
	for _, object in pairs(objects) do
		object.Visible = false
	end
end

---Create the drawings used for one player.
---@return table
local function createPlayerEsp()
	return {
		box = newDrawing("Square", { Thickness = 1, Filled = false, Visible = false }),
		name = newDrawing("Text", { Size = 13, Center = true, Outline = true, Font = 2, Visible = false }),
		tracer = newDrawing("Line", { Thickness = 1, Visible = false }),
	}
end

---Update the player ESP.
local function updatePlayerEsp()
	local viewport = currentCamera.ViewportSize
	local origin = Vector2.new(viewport.X / 2, viewport.Y)
	local cameraPosition = currentCamera.CFrame.Position

	for _, player in ipairs(playersService:GetPlayers()) do
		if player == localPlayer then
			continue
		end

		local objects = espObjects[player]
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local show = Settings.espEnabled and root ~= nil and humanoid ~= nil and humanoid.Health > 0
		local teammate = isTeammate(player)

		if show and teammate and not Settings.espTeammates then
			show = false
		end

		local distance = 0
		if show then
			distance = (root.Position - cameraPosition).Magnitude
			show = distance <= Settings.espMaxDistance
		end

		local screenPos, onScreen
		if show then
			screenPos, onScreen = currentCamera:WorldToViewportPoint(root.Position)
			show = onScreen
		end

		if not show then
			if objects then
				hideDrawings(objects)
			end

			continue
		end

		if not objects then
			objects = createPlayerEsp()
			espObjects[player] = objects
		end

		local color = teammate and COLORS.teammate or COLORS.enemy
		local top = currentCamera:WorldToViewportPoint(root.Position + Vector3.new(0, 3, 0))
		local bottom = currentCamera:WorldToViewportPoint(root.Position - Vector3.new(0, 3.5, 0))
		local height = math.abs(bottom.Y - top.Y)
		local width = height * 0.55

		objects.box.Visible = Settings.espBoxes
		objects.box.Color = color
		objects.box.Size = Vector2.new(width, height)
		objects.box.Position = Vector2.new(screenPos.X - width / 2, top.Y)

		local label = Settings.espNames and player.Name or ""
		if Settings.espDistance then
			label = label .. string.format(" [%d]", math.floor(distance))
		end

		objects.name.Visible = label ~= ""
		objects.name.Color = color
		objects.name.Text = label
		objects.name.Position = Vector2.new(screenPos.X, top.Y - 16)

		objects.tracer.Visible = Settings.espTracers
		objects.tracer.Color = color
		objects.tracer.From = origin
		objects.tracer.To = Vector2.new(screenPos.X, bottom.Y)
	end
end

---Update the football ESP.
local function updateBallEsp()
	if not ballObjects then
		ballObjects = {
			ring = newDrawing("Circle", { Thickness = 2, Filled = false, NumSides = 24, Radius = 12, Color = COLORS.ball, Visible = false }),
			label = newDrawing("Text", { Size = 14, Center = true, Outline = true, Font = 2, Color = COLORS.ball, Visible = false }),
			tracer = newDrawing("Line", { Thickness = 1, Color = COLORS.ball, Visible = false }),
		}
	end

	local ball = Settings.ballEsp and getBall() or nil
	if not ball or not ball.Parent then
		hideDrawings(ballObjects)
		return
	end

	local screenPos, onScreen = currentCamera:WorldToViewportPoint(ball.Position)
	if not onScreen then
		hideDrawings(ballObjects)
		return
	end

	local viewport = currentCamera.ViewportSize
	local distance = (ball.Position - currentCamera.CFrame.Position).Magnitude
	local position = Vector2.new(screenPos.X, screenPos.Y)

	ballObjects.ring.Visible = true
	ballObjects.ring.Position = position

	local carrier = getCarrier(ball)
	local label = carrier and ("BALL - " .. carrier.Name) or "BALL"
	if Settings.ballDistance then
		label = label .. string.format(" [%d]", math.floor(distance))
	end

	ballObjects.label.Visible = true
	ballObjects.label.Text = label
	ballObjects.label.Position = position + Vector2.new(0, 18)

	ballObjects.tracer.Visible = Settings.ballTracer
	ballObjects.tracer.From = Vector2.new(viewport.X / 2, viewport.Y)
	ballObjects.tracer.To = position
end

--------------------------------------------------------------------------------
-- Aimbot
--------------------------------------------------------------------------------

---Where a target will be once a throw reaches them.
---@param part BasePart
---@return Vector3
local function predictPosition(part)
	if not Settings.aimPredict then
		return part.Position
	end

	local distance = (part.Position - currentCamera.CFrame.Position).Magnitude
	local flightTime = distance / math.max(Settings.aimThrowSpeed, 1)
	return part.Position + part.AssemblyLinearVelocity * flightTime
end

---Pick the target closest to the cursor inside the FOV circle.
---@return BasePart?
---@return Vector3?
local function getAimTarget()
	local mouse = userInputService:GetMouseLocation()
	local bestPart, bestPosition, bestDistance = nil, nil, math.huge

	for _, player in ipairs(playersService:GetPlayers()) do
		if player == localPlayer or not matchesTargetMode(player) then
			continue
		end

		local character = player.Character
		local part = character and (character:FindFirstChild(Settings.aimPart) or character:FindFirstChild("HumanoidRootPart"))
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not (part and humanoid and humanoid.Health > 0) then
			continue
		end

		local position = predictPosition(part)
		local screenPos, onScreen = currentCamera:WorldToViewportPoint(position)
		if not onScreen then
			continue
		end

		local distance = (Vector2.new(screenPos.X, screenPos.Y) - mouse).Magnitude
		if distance <= Settings.aimFov and distance < bestDistance then
			bestPart, bestPosition, bestDistance = part, position, distance
		end
	end

	return bestPart, bestPosition
end

---Check whether a locked target can still be aimed at.
---@param part BasePart
---@return boolean
local function isLiveTarget(part)
	local character = part.Parent
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return part:IsDescendantOf(workspaceService) and humanoid ~= nil and humanoid.Health > 0
end

---Lock the aimbot on or off from the on-screen button.
---@param value boolean
local function setAimLock(value)
	if value and not Settings.aimEnabled then
		notify("Turn the aimbot on first")
		return
	end

	aimLocked = value
	lockTarget = nil
end

---Run the aimbot for this frame.
local function updateAimbot()
	if not fovCircle then
		fovCircle = newDrawing("Circle", { Thickness = 1, Filled = false, NumSides = 48, Color = COLORS.accent, Visible = false })
	end

	local active = Settings.aimEnabled
	fovCircle.Visible = active and Settings.aimShowFov
	fovCircle.Radius = Settings.aimFov
	fovCircle.Position = userInputService:GetMouseLocation()

	TouchFootball.silentPart = nil
	TouchFootball.silentPosition = nil

	if not active then
		aimLocked = false
	end

	if not active or not (isBindDown(Settings.aimKey) or aimLocked) or userInputService:GetFocusedTextBox() then
		if not aimLocked then
			lockTarget = nil
		end

		return
	end

	-- A locked aim stays on the same player until they are gone.
	local part, position
	if aimLocked and Settings.lockSticky and lockTarget and isLiveTarget(lockTarget) then
		part, position = lockTarget, predictPosition(lockTarget)
	else
		part, position = getAimTarget()
		lockTarget = aimLocked and part or nil
	end

	if not part then
		return
	end

	if Settings.aimMethod == "Mouse" then
		TouchFootball.silentPart = part
		TouchFootball.silentPosition = position
		return
	end

	local cframe = currentCamera.CFrame
	local goal = CFrame.lookAt(cframe.Position, position)
	currentCamera.CFrame = cframe:Lerp(goal, math.clamp(Settings.aimSmooth, 0.02, 1))
end

---Make the mouse report the aimed position while Mouse method has a target.
local function installMouseHook()
	if not hookmetamethod then
		return
	end

	local mouse = localPlayer:GetMouse()
	local oldIndex
	oldIndex = hookmetamethod(game, "__index", newcclosure(function(self, key)
		local position = TouchFootball.silentPosition
		if position and not TouchFootball.detached and self == mouse and not checkcaller() then
			if key == "Hit" then
				return CFrame.new(position)
			elseif key == "Target" then
				return TouchFootball.silentPart
			end
		end

		return oldIndex(self, key)
	end))
end

--------------------------------------------------------------------------------
-- Skills
--------------------------------------------------------------------------------

---Touch the ball with a body part when it is loose and in range.
local function updateAutoCatch()
	if not Settings.autoCatch or not firetouchinterest then
		return
	end

	local now = os.clock()
	if now - lastCatchAt < 0.1 then
		return
	end

	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local ball = getBall()
	if not (root and ball and ball.Parent) then
		return
	end

	-- Never reach for a ball somebody else is holding.
	local carrier = getCarrier(ball)
	if carrier and carrier ~= localPlayer then
		return
	end

	if carrier == localPlayer or (ball.Position - root.Position).Magnitude > Settings.catchRange then
		return
	end

	local part = root
	if Settings.catchPart == "Hands" then
		part = character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm") or root
	end

	lastCatchAt = now
	firetouchinterest(ball, part, 0)
	firetouchinterest(ball, part, 1)
end

---Apply the walk speed and jump power toggles.
local function updateMovement()
	local character = localPlayer.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end

	if Settings.speedOn then
		humanoid.WalkSpeed = Settings.speedValue
	end

	if Settings.jumpOn then
		humanoid.UseJumpPower = true
		humanoid.JumpPower = Settings.jumpValue
	end
end

--------------------------------------------------------------------------------
-- Moves
--------------------------------------------------------------------------------

local MOUSE_BUTTONS = { MouseButton1 = 0, MouseButton2 = 1, MouseButton3 = 2 }

---Press or release a key or mouse button by the name a keybind row stores.
---@param name string
---@param down boolean
---@return boolean
local function sendInput(name, down)
	if name == "None" then
		return false
	end

	local button = MOUSE_BUTTONS[name]
	if button then
		local location = userInputService:GetMouseLocation()
		return (pcall(function()
			virtualInput:SendMouseButtonEvent(location.X, location.Y, button, down, game, 0)
		end))
	end

	local keyOk, keyCode = pcall(function()
		return Enum.KeyCode[name]
	end)
	if not keyOk or not keyCode then
		return false
	end

	if pcall(function()
		virtualInput:SendKeyEvent(down, keyCode, false, game)
	end) then
		return true
	end

	-- The executor's own input functions want a virtual key code, which is the uppercase letter.
	local code = keyCode.Value
	if code >= 97 and code <= 122 then
		code -= 32
	end

	local sender = down and keypress or keyrelease
	return sender ~= nil and (pcall(sender, code))
end

---Press a key and let go a moment later.
---@param name string
local function tapInput(name)
	if sendInput(name, true) then
		task.delay(0.03, function()
			sendInput(name, false)
		end)
	end
end

---Check whether we are holding the ball or it is right next to us.
---@return boolean
local function hasBall()
	local character = localPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local ball = getBall()
	if not (root and ball and ball.Parent) then
		return false
	end

	if getCarrier(ball) == localPlayer then
		return true
	end

	return (ball.Position - root.Position).Magnitude <= 14
end

---Switch a move on or off from a button, a hotkey or the menu.
---@param spec table
---@param value boolean
local function setSkill(spec, value)
	Settings[spec.on] = value
	if value and Settings[spec.key] == "None" then
		notify("Set the game key for " .. spec.label)
	end
end

---Run the moves that are switched on.
local function updateSkills()
	local typing = userInputService:GetFocusedTextBox() ~= nil

	-- Sneaky holds its key down for as long as it is on.
	local wantSneaky = Settings.sneakyOn and Settings.sneakyKey ~= "None" and not typing
	if wantSneaky and not skillState.sneakyHeld then
		if sendInput(Settings.sneakyKey, true) then
			skillState.sneakyHeld = Settings.sneakyKey
		end
	elseif not wantSneaky and skillState.sneakyHeld then
		sendInput(skillState.sneakyHeld, false)
		skillState.sneakyHeld = nil
	end

	if typing then
		return
	end

	local now = os.clock()
	if Settings.dribbleOn and Settings.dribbleKey ~= "None" and now - skillState.dribbleAt >= Settings.dribbleRate then
		if not Settings.dribbleNeedBall or hasBall() then
			skillState.dribbleAt = now
			tapInput(Settings.dribbleKey)
		end
	end

	if Settings.juggleOn and Settings.juggleKey ~= "None" and now - skillState.juggleAt >= Settings.juggleRate then
		if not Settings.juggleNeedBall or hasBall() then
			skillState.juggleAt = now
			tapInput(Settings.juggleKey)
		end
	end
end

---Keep the on-screen buttons showing the state of their move.
local function updateSkillButtons()
	for _, spec in ipairs(SKILLS) do
		local button = skillButtons[spec.id]
		if button then
			local on = Settings[spec.on]
			button.Visible = Settings[spec.show]
			button.Text = spec.label .. "\n" .. (on and "ON" or "OFF")
			button.BackgroundColor3 = on and COLORS.accent or COLORS.field
		end
	end

	if lockButton then
		local target = aimLocked and lockTarget and lockTarget.Parent
		lockButton.Visible = Settings.lockButton
		lockButton.Text = "Lock\n" .. (aimLocked and (target and target.Name:sub(1, 7) or "ON") or "OFF")
		lockButton.BackgroundColor3 = aimLocked and COLORS.accent or COLORS.field
	end

	if reopenButton and window then
		reopenButton.Visible = not window.Visible
	end
end

--------------------------------------------------------------------------------
-- Discovery
--------------------------------------------------------------------------------

---Print text to the console and the output.
---@param text string
local function report(text)
	print(text)
	if rconsoleprint then
		pcall(rconsoleprint, text .. "\n")
	end
end

---Find the football and say where it lives.
local function scanBall()
	ballScanAt = 0
	ballCache = nil

	local ball = getBall()
	if not ball then
		notify("Ball not found")
		report("[TouchFootball] no football found, set a Ball Name")
		return
	end

	notify("Ball found: " .. ball.Name)
	report("[TouchFootball] football: " .. ball:GetFullName() .. " (" .. ball.ClassName .. ")")
end

---List every remote in ReplicatedStorage and copy the list.
local function logRemotes()
	local lines = {}
	for _, instance in ipairs(replicatedStorage:GetDescendants()) do
		if instance:IsA("RemoteEvent") or instance:IsA("RemoteFunction") or instance:IsA("UnreliableRemoteEvent") then
			table.insert(lines, instance.ClassName .. ": " .. instance:GetFullName())
		end
	end

	local text = table.concat(lines, "\n")
	report("[TouchFootball] " .. #lines .. " remotes\n" .. text)
	if setclipboard then
		pcall(setclipboard, text)
	end

	notify(#lines .. " remotes logged")
end

--------------------------------------------------------------------------------
-- GUI
--------------------------------------------------------------------------------

local tabs = {}
local selectedTab = nil

---Show one tab and hide the rest.
---@param name string
local function selectTab(name)
	selectedTab = name
	for tabName, tab in pairs(tabs) do
		local on = tabName == name
		tab.page.Visible = on
		tab.button.BackgroundTransparency = on and 0 or 1
		tab.button.TextColor3 = on and COLORS.text or COLORS.dim
		tab.bar.Visible = on
	end
end

---Add a tab with two card columns.
---@param name string
---@param order number
---@param content Frame
---@param sidebar Frame
---@return table
local function addTab(name, order, content, sidebar)
	local button = create("TextButton", {
		Size = UDim2.new(1, 0, 0, 30),
		BackgroundColor3 = COLORS.tab,
		BackgroundTransparency = 1,
		Text = name,
		TextColor3 = COLORS.dim,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		AutoButtonColor = false,
		LayoutOrder = order,
	}, sidebar)
	corner(button, 6)
	create("UIPadding", { PaddingLeft = UDim.new(0, 14) }, button)

	local bar = create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, -10, 0.5, 0),
		Size = UDim2.fromOffset(2, 16),
		BackgroundColor3 = COLORS.accent,
		BorderSizePixel = 0,
		Visible = false,
	}, button)

	local page = create("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
	}, content)

	local columns = {}
	for index, side in ipairs({ "Left", "Right" }) do
		local column = create("ScrollingFrame", {
			Name = side,
			Position = UDim2.new(index == 1 and 0 or 0.5, index == 1 and 0 or 4, 0, 0),
			Size = UDim2.new(0.5, -4, 1, 0),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 2,
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			CanvasSize = UDim2.new(),
		}, page)
		create("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, column)
		create("UIPadding", { PaddingRight = UDim.new(0, 4), PaddingBottom = UDim.new(0, 8) }, column)
		columns[side] = column
	end

	connect(button.MouseButton1Click, function()
		selectTab(name)
	end)

	-- Small screens get one column.
	if compact then
		columns.Left.Size = UDim2.fromScale(1, 1)
		columns.Right.Visible = false
	end

	local tab = { button = button, bar = bar, page = page, columns = columns, cards = 0 }
	tabs[name] = tab
	return tab
end

---Add a card to one of a tab's columns.
---@param tab table
---@param side string Left or Right.
---@param title string
---@return Frame
local function addCard(tab, side, title)
	tab.cards += 1

	local card = create("Frame", {
		Size = UDim2.new(1, 0, 0, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = COLORS.card,
		BorderSizePixel = 0,
		LayoutOrder = tab.cards,
	}, tab.columns[compact and "Left" or side])
	corner(card, 6)
	outline(card)
	create("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, card)
	create("UIPadding", {
		PaddingTop = UDim.new(0, 10),
		PaddingBottom = UDim.new(0, 10),
		PaddingLeft = UDim.new(0, 12),
		PaddingRight = UDim.new(0, 12),
	}, card)

	create("TextLabel", {
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundTransparency = 1,
		Text = title,
		TextColor3 = COLORS.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		LayoutOrder = 0,
	}, card)

	return card
end

---Next layout order inside a card.
---@param card Frame
---@return number
local function nextOrder(card)
	return #card:GetChildren()
end

---Create a row with a label on the left.
---@param card Frame
---@param text string
---@param height number?
---@return Frame
local function addRow(card, text, height)
	local row = create("Frame", {
		Size = UDim2.new(1, 0, 0, height or 26),
		BackgroundTransparency = 1,
		LayoutOrder = nextOrder(card),
	}, card)

	create("TextLabel", {
		Size = UDim2.new(1, -110, 0, 26),
		BackgroundTransparency = 1,
		Text = text,
		TextColor3 = COLORS.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.Gotham,
		TextSize = 12,
	}, row)

	return row
end

---Add a checkbox row bound to a setting.
---@param card Frame
---@param text string
---@param key string
local function addToggle(card, text, key)
	local row = create("Frame", {
		Size = UDim2.new(1, 0, 0, 24),
		BackgroundTransparency = 1,
		LayoutOrder = nextOrder(card),
	}, card)

	local box = create("TextButton", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.fromOffset(16, 16),
		BackgroundColor3 = COLORS.field,
		Text = "",
		AutoButtonColor = false,
	}, row)
	corner(box, 3)
	outline(box)

	local fill = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(8, 8),
		BackgroundColor3 = COLORS.accent,
		BorderSizePixel = 0,
	}, box)
	corner(fill, 2)

	create("TextLabel", {
		Position = UDim2.fromOffset(26, 0),
		Size = UDim2.new(1, -26, 1, 0),
		BackgroundTransparency = 1,
		Text = text,
		TextColor3 = COLORS.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.Gotham,
		TextSize = 12,
	}, row)

	local function refresh()
		fill.Visible = Settings[key] == true
	end

	refresh()
	connect(box.MouseButton1Click, function()
		Settings[key] = not Settings[key]
		refresh()
	end)
end

---Add a slider row bound to a setting.
---@param card Frame
---@param text string
---@param key string
---@param minimum number
---@param maximum number
---@param step number
---@param suffix string?
local function addSlider(card, text, key, minimum, maximum, step, suffix)
	local row = create("Frame", {
		Size = UDim2.new(1, 0, 0, 36),
		BackgroundTransparency = 1,
		LayoutOrder = nextOrder(card),
	}, card)

	create("TextLabel", {
		Size = UDim2.new(1, -70, 0, 18),
		BackgroundTransparency = 1,
		Text = text,
		TextColor3 = COLORS.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.Gotham,
		TextSize = 12,
	}, row)

	local valueLabel = create("TextLabel", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 0),
		Size = UDim2.fromOffset(70, 18),
		BackgroundTransparency = 1,
		TextColor3 = COLORS.dim,
		TextXAlignment = Enum.TextXAlignment.Right,
		Font = Enum.Font.Gotham,
		TextSize = 12,
	}, row)

	local bar = create("Frame", {
		Position = UDim2.fromOffset(0, 24),
		Size = UDim2.new(1, 0, 0, 6),
		BackgroundColor3 = COLORS.field,
		BorderSizePixel = 0,
	}, row)
	corner(bar, 3)

	local fill = create("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = COLORS.accent,
		BorderSizePixel = 0,
	}, bar)
	corner(fill, 3)

	local function refresh()
		local alpha = math.clamp((Settings[key] - minimum) / (maximum - minimum), 0, 1)
		fill.Size = UDim2.fromScale(alpha, 1)

		local shown = step < 1 and string.format("%.2f", Settings[key]) or tostring(math.floor(Settings[key]))
		valueLabel.Text = shown .. (suffix or "")
	end

	local function setFromX(x)
		local alpha = math.clamp((x - bar.AbsolutePosition.X) / math.max(bar.AbsoluteSize.X, 1), 0, 1)
		local raw = minimum + (maximum - minimum) * alpha
		Settings[key] = math.clamp(math.floor(raw / step + 0.5) * step, minimum, maximum)
		refresh()
	end

	refresh()
	connect(bar.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			activeDrag = setFromX
			setFromX(input.Position.X)
		end
	end)
end

---Add a row that cycles through fixed options.
---@param card Frame
---@param text string
---@param key string
---@param options table
local function addCycle(card, text, key, options)
	local row = addRow(card, text)
	local button = create("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(104, 22),
		BackgroundColor3 = COLORS.field,
		TextColor3 = COLORS.text,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		AutoButtonColor = false,
	}, row)
	corner(button, 4)
	outline(button)

	local function refresh()
		button.Text = tostring(Settings[key])
	end

	refresh()
	connect(button.MouseButton1Click, function()
		local index = table.find(options, Settings[key]) or 0
		Settings[key] = options[index % #options + 1]
		refresh()
	end)
end

---Add a keybind row; click it, then press a key or mouse button.
---@param card Frame
---@param text string
---@param key string
local function addKeybind(card, text, key)
	local row = addRow(card, text)
	local button = create("TextButton", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(104, 22),
		BackgroundColor3 = COLORS.field,
		TextColor3 = COLORS.text,
		Font = Enum.Font.Gotham,
		TextSize = 11,
		AutoButtonColor = false,
	}, row)
	corner(button, 4)
	outline(button)

	local function refresh()
		button.Text = Settings[key]
	end

	refresh()
	connect(button.MouseButton1Click, function()
		-- No keyboard to press a key on, so each tap picks the next one.
		if not userInputService.KeyboardEnabled then
			local index = table.find(BIND_CHOICES, Settings[key]) or 0
			Settings[key] = BIND_CHOICES[index % #BIND_CHOICES + 1]
			refresh()
			return
		end

		button.Text = "..."
		listeningBind = function(name)
			Settings[key] = name
			refresh()
		end
	end)
end

---Add a text box row bound to a setting.
---@param card Frame
---@param text string
---@param key string
---@param placeholder string
local function addInput(card, text, key, placeholder)
	local row = addRow(card, text)
	local box = create("TextBox", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(104, 22),
		BackgroundColor3 = COLORS.field,
		Text = Settings[key],
		PlaceholderText = placeholder,
		PlaceholderColor3 = COLORS.dim,
		TextColor3 = COLORS.text,
		ClearTextOnFocus = false,
		Font = Enum.Font.Gotham,
		TextSize = 11,
	}, row)
	corner(box, 4)
	outline(box)

	connect(box.FocusLost, function()
		Settings[key] = box.Text
		ballScanAt = 0
		ballCache = nil
	end)
end

---Add a full width button.
---@param card Frame
---@param text string
---@param callback function
local function addButton(card, text, callback)
	local button = create("TextButton", {
		Size = UDim2.new(1, 0, 0, 26),
		BackgroundColor3 = COLORS.accent,
		Text = text,
		TextColor3 = COLORS.text,
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		AutoButtonColor = true,
		LayoutOrder = nextOrder(card),
	}, card)
	corner(button, 4)
	connect(button.MouseButton1Click, callback)
end

---Add a read only row that follows a function.
---@param card Frame
---@param text string
---@param getter function
local function addInfo(card, text, getter)
	local row = addRow(card, text)
	local label = create("TextLabel", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, 0, 0.5, 0),
		Size = UDim2.fromOffset(104, 22),
		BackgroundTransparency = 1,
		TextColor3 = COLORS.dim,
		TextXAlignment = Enum.TextXAlignment.Right,
		Font = Enum.Font.Gotham,
		TextSize = 11,
	}, row)

	table.insert(infoUpdaters, function()
		label.Text = getter()
	end)
end

---Create a draggable on-screen button; a tap fires onTap, a press and release fire onDown and onUp.
---@param config table
---@return TextButton
local function makeDraggableButton(config)
	local size = compact and 50 or 62
	local button = create("TextButton", {
		Name = config.name,
		Position = config.position,
		Size = UDim2.fromOffset(config.size or size, config.size or size),
		BackgroundColor3 = COLORS.field,
		Text = config.text or "",
		TextColor3 = COLORS.text,
		Font = Enum.Font.GothamMedium,
		TextSize = compact and 10 or 11,
		AutoButtonColor = false,
		Visible = config.visible ~= false,
		ZIndex = 5,
	}, gui)
	corner(button, 31)
	outline(button, COLORS.accent)

	local startPoint, startPosition
	local dragged = false

	local function isPointer(input)
		return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
	end

	connect(button.InputBegan, function(input)
		if isPointer(input) then
			startPoint = input.Position
			startPosition = button.Position
			dragged = false

			if config.onDown then
				config.onDown()
			end
		end
	end)

	connect(userInputService.InputChanged, function(input)
		if not startPoint or not (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			return
		end

		local delta = input.Position - startPoint
		if delta.Magnitude > 6 then
			dragged = true
		end

		if dragged then
			button.Position = UDim2.new(startPosition.X.Scale, startPosition.X.Offset + delta.X, startPosition.Y.Scale, startPosition.Y.Offset + delta.Y)
		end
	end)

	connect(userInputService.InputEnded, function(input)
		if startPoint and isPointer(input) then
			startPoint = nil

			if config.onUp then
				config.onUp()
			end

			if not dragged and config.onTap then
				config.onTap()
			end
		end
	end)

	return button
end

---Where the nth on-screen button sits down the right edge.
---@param index number
---@return UDim2
local function stackPosition(index)
	local size = compact and 50 or 62
	return UDim2.new(1, -(size + 14), 0.5, -110 + index * (size + 8))
end

---Build the window, sidebar and every tab.
local function buildGui()
	local parent = (gethui and gethui()) or game:GetService("CoreGui")
	gui = create("ScreenGui", {
		Name = "TouchFootball",
		ResetOnSpawn = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		IgnoreGuiInset = true,
	}, parent)

	-- Phones get a smaller window, a slimmer sidebar and a single column.
	local viewport = (workspaceService.CurrentCamera or currentCamera).ViewportSize
	compact = viewport.X < 720 or viewport.Y < 460
	local windowWidth = compact and math.clamp(viewport.X - 16, 300, 500) or 700
	local windowHeight = compact and math.clamp(viewport.Y - 16, 220, 320) or 430
	local sideWidth = compact and 104 or 180
	local footerHeight = compact and 34 or 40

	window = create("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(windowWidth, windowHeight),
		BackgroundColor3 = COLORS.window,
		BorderSizePixel = 0,
	}, gui)
	corner(window, 8)
	outline(window)

	local sidebar = create("Frame", {
		Size = UDim2.new(0, sideWidth, 1, 0),
		BackgroundColor3 = COLORS.side,
		BorderSizePixel = 0,
	}, window)
	corner(sidebar, 8)
	outline(sidebar)

	-- The title block doubles as the drag handle.
	local handle = create("Frame", {
		Size = UDim2.new(1, 0, 0, 56),
		BackgroundTransparency = 1,
	}, sidebar)
	create("TextLabel", {
		Position = UDim2.fromOffset(14, 10),
		Size = UDim2.new(1, -44, 0, 26),
		BackgroundTransparency = 1,
		Text = compact and "Football" or "Touch Football",
		TextColor3 = COLORS.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.GothamBold,
		TextSize = compact and 15 or 18,
	}, handle)
	create("TextLabel", {
		Position = UDim2.fromOffset(14, 36),
		Size = UDim2.new(1, -20, 0, 12),
		BackgroundTransparency = 1,
		Text = "TF SCRIPT",
		TextColor3 = COLORS.dim,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.Gotham,
		TextSize = 9,
	}, handle)

	local dragStart, windowStart
	connect(handle.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragStart = input.Position
			windowStart = window.Position
		end
	end)
	connect(userInputService.InputChanged, function(input)
		if dragStart and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local moved = input.Position - dragStart
			window.Position = UDim2.new(windowStart.X.Scale, windowStart.X.Offset + moved.X, windowStart.Y.Scale, windowStart.Y.Offset + moved.Y)
		end
	end)
	connect(userInputService.InputEnded, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragStart = nil
			activeDrag = nil
		end
	end)

	-- Hides the menu; the reopen button brings it back.
	local closeButton = create("TextButton", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 10),
		Size = UDim2.fromOffset(24, 24),
		BackgroundColor3 = COLORS.field,
		Text = "-",
		TextColor3 = COLORS.text,
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		AutoButtonColor = true,
	}, sidebar)
	corner(closeButton, 4)
	connect(closeButton.MouseButton1Click, function()
		window.Visible = false
	end)

	local tabList = create("ScrollingFrame", {
		Position = UDim2.fromOffset(8, 56),
		Size = UDim2.new(1, -16, 1, -(56 + footerHeight + 16)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 0,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
	}, sidebar)
	create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, tabList)

	local function header(text, order)
		create("TextLabel", {
			Size = UDim2.new(1, 0, 0, 20),
			BackgroundTransparency = 1,
			Text = text,
			TextColor3 = COLORS.dim,
			TextXAlignment = Enum.TextXAlignment.Left,
			Font = Enum.Font.Gotham,
			TextSize = 11,
			LayoutOrder = order,
		}, tabList)
	end

	local content = create("Frame", {
		Position = UDim2.fromOffset(sideWidth + 12, 10),
		Size = UDim2.new(1, -(sideWidth + 22), 1, -20),
		BackgroundTransparency = 1,
	}, window)

	-- Footer status.
	local footer = create("Frame", {
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 10, 1, -10),
		Size = UDim2.new(1, -20, 0, footerHeight),
		BackgroundColor3 = COLORS.field,
		BorderSizePixel = 0,
	}, sidebar)
	corner(footer, 6)
	outline(footer)
	statusDot = create("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 10, 0.5, 0),
		Size = UDim2.fromOffset(8, 8),
		BackgroundColor3 = COLORS.bad,
		BorderSizePixel = 0,
	}, footer)
	corner(statusDot, 4)
	statusText = create("TextLabel", {
		Position = UDim2.fromOffset(26, 0),
		Size = UDim2.new(1, -30, 1, 0),
		BackgroundTransparency = 1,
		Text = "Ball not found",
		TextColor3 = COLORS.text,
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.Gotham,
		TextSize = 11,
	}, footer)

	-- Tabs.
	header("Features", 0)
	local aimbotTab = addTab("Aimbot", 1, content, tabList)
	local skillsTab = addTab("Skills", 2, content, tabList)
	local visualsTab = addTab("Visuals", 3, content, tabList)
	header("Utility", 4)
	local miscTab = addTab("Misc", 5, content, tabList)

	-- Aimbot.
	local aim = addCard(aimbotTab, "Left", "Aimbot")
	addToggle(aim, "Enabled", "aimEnabled")
	addKeybind(aim, "Aim Key", "aimKey")
	addCycle(aim, "Method", "aimMethod", { "Camera", "Mouse" })
	addCycle(aim, "Targets", "aimTargets", { "Teammates", "Enemies", "Everyone" })
	addCycle(aim, "Target Part", "aimPart", { "HumanoidRootPart", "Head" })

	local lock = addCard(aimbotTab, "Right", "Lock Button")
	addToggle(lock, "On-Screen Lock Button", "lockButton")
	addCycle(lock, "Mode", "lockMode", { "Toggle", "Hold" })
	addToggle(lock, "Keep Same Target", "lockSticky")

	local targeting = addCard(aimbotTab, "Right", "Targeting")
	addSlider(targeting, "FOV", "aimFov", 30, 600, 5, " px")
	addToggle(targeting, "Show FOV", "aimShowFov")
	addSlider(targeting, "Camera Smoothness", "aimSmooth", 0.02, 1, 0.01, "")
	addToggle(targeting, "Lead Moving Targets", "aimPredict")
	addSlider(targeting, "Throw Speed", "aimThrowSpeed", 20, 300, 5, " st/s")

	-- Skills.
	local catching = addCard(skillsTab, "Left", "Catching")
	addToggle(catching, "Auto Catch", "autoCatch")
	addSlider(catching, "Catch Range", "catchRange", 4, 60, 1, " studs")
	addCycle(catching, "Catch Part", "catchPart", { "HumanoidRootPart", "Hands" })
	addInput(catching, "Ball Name", "ballName", "auto")

	local movement = addCard(skillsTab, "Right", "Movement")
	addToggle(movement, "Walk Speed", "speedOn")
	addSlider(movement, "Speed", "speedValue", 16, 60, 1, "")
	addToggle(movement, "Jump Power", "jumpOn")
	addSlider(movement, "Power", "jumpValue", 50, 150, 1, "")

	local dribble = addCard(skillsTab, "Left", "Poker Dribble")
	addToggle(dribble, "Enabled", "dribbleOn")
	addKeybind(dribble, "Game Key", "dribbleKey")
	addKeybind(dribble, "Toggle Key", "dribbleToggle")
	addSlider(dribble, "Tap Rate", "dribbleRate", 0.05, 0.6, 0.01, "s")
	addToggle(dribble, "Only With Ball", "dribbleNeedBall")
	addToggle(dribble, "On-Screen Button", "dribbleButton")

	local sneaky = addCard(skillsTab, "Right", "Auto Sneaky")
	addToggle(sneaky, "Enabled", "sneakyOn")
	addKeybind(sneaky, "Game Key", "sneakyKey")
	addKeybind(sneaky, "Toggle Key", "sneakyToggle")
	addToggle(sneaky, "On-Screen Button", "sneakyButton")

	local juggle = addCard(skillsTab, "Right", "Auto Juggle")
	addToggle(juggle, "Enabled", "juggleOn")
	addKeybind(juggle, "Game Key", "juggleKey")
	addKeybind(juggle, "Toggle Key", "juggleToggle")
	addSlider(juggle, "Juggle Rate", "juggleRate", 0.1, 1.2, 0.01, "s")
	addToggle(juggle, "Only With Ball", "juggleNeedBall")
	addToggle(juggle, "On-Screen Button", "juggleButton")

	for index, spec in ipairs(SKILLS) do
		skillButtons[spec.id] = makeDraggableButton({
			name = "Skill" .. spec.id,
			position = stackPosition(index),
			visible = false,
			onTap = function()
				setSkill(spec, not Settings[spec.on])
			end,
		})
	end

	lockButton = makeDraggableButton({
		name = "AimLock",
		position = stackPosition(#SKILLS + 1),
		text = "Lock\nOFF",
		onTap = function()
			if Settings.lockMode == "Toggle" then
				setAimLock(not aimLocked)
			end
		end,
		onDown = function()
			if Settings.lockMode == "Hold" then
				setAimLock(true)
			end
		end,
		onUp = function()
			if Settings.lockMode == "Hold" then
				setAimLock(false)
			end
		end,
	})

	reopenButton = makeDraggableButton({
		name = "Reopen",
		position = UDim2.new(0, 12, 0, 80),
		size = 44,
		text = "TF",
		visible = false,
		onTap = function()
			window.Visible = true
		end,
	})

	-- Visuals.
	local players = addCard(visualsTab, "Left", "Players")
	addToggle(players, "Enabled", "espEnabled")
	addToggle(players, "Boxes", "espBoxes")
	addToggle(players, "Names", "espNames")
	addToggle(players, "Distance", "espDistance")
	addToggle(players, "Tracers", "espTracers")
	addToggle(players, "Show Teammates", "espTeammates")
	addSlider(players, "Max Distance", "espMaxDistance", 50, 2000, 10, " studs")

	local ball = addCard(visualsTab, "Right", "Football")
	addToggle(ball, "Football ESP", "ballEsp")
	addToggle(ball, "Tracer", "ballTracer")
	addToggle(ball, "Distance", "ballDistance")

	-- Misc.
	local interface = addCard(miscTab, "Left", "Interface")
	addKeybind(interface, "Menu Key 1", "menuKey1")
	addKeybind(interface, "Menu Key 2", "menuKey2")

	local discovery = addCard(miscTab, "Right", "Discovery")
	addButton(discovery, "Scan Football", scanBall)
	addButton(discovery, "Log Remotes", logRemotes)
	addInfo(discovery, "Football", function()
		local ball = ballCache
		return ball and ball.Parent and ball.Name or "none"
	end)
	addButton(discovery, "Unload", function()
		TouchFootball.detach()
	end)

	selectTab("Aimbot")
end

--------------------------------------------------------------------------------
-- Main loop
--------------------------------------------------------------------------------

---Run every feature for one frame.
local function onRender()
	currentCamera = workspaceService.CurrentCamera
	if not currentCamera then
		return
	end

	pcall(updatePlayerEsp)
	pcall(updateBallEsp)
	pcall(updateAimbot)
	pcall(updateAutoCatch)
end

---Refresh the status footer and read only rows.
local function onStatusTick()
	local ball = getBall()
	if statusDot then
		statusDot.BackgroundColor3 = ball and COLORS.good or COLORS.bad
	end

	if statusText and os.clock() >= statusNoteUntil then
		statusText.Text = ball and "Football found" or "Ball not found"
	end

	for _, updater in ipairs(infoUpdaters) do
		pcall(updater)
	end
end

---Handle menu keys and keybind listening.
---@param input InputObject
---@param processed boolean
local function onInputBegan(input, processed)
	local name = bindName(input)
	if not name then
		return
	end

	if listeningBind then
		local callback = listeningBind
		listeningBind = nil
		callback(input.KeyCode == Enum.KeyCode.Backspace and "None" or name)
		return
	end

	if processed or userInputService:GetFocusedTextBox() then
		return
	end

	for _, spec in ipairs(SKILLS) do
		if Settings[spec.toggle] ~= "None" and name == Settings[spec.toggle] then
			setSkill(spec, not Settings[spec.on])
		end
	end

	if name == Settings.menuKey1 or name == Settings.menuKey2 then
		window.Visible = not window.Visible
	end
end

---Drop everything this script made.
function TouchFootball.detach()
	if TouchFootball.detached then
		return
	end

	TouchFootball.detached = true
	if skillState.sneakyHeld then
		sendInput(skillState.sneakyHeld, false)
		skillState.sneakyHeld = nil
	end

	TouchFootball.silentPosition = nil
	TouchFootball.silentPart = nil

	for _, connection in ipairs(connections) do
		connection:Disconnect()
	end

	table.clear(connections)

	for _, objects in pairs(espObjects) do
		removeDrawings(objects)
	end

	table.clear(espObjects)

	if ballObjects then
		removeDrawings(ballObjects)
		ballObjects = nil
	end

	if fovCircle then
		pcall(function()
			fovCircle:Remove()
		end)
		fovCircle = nil
	end

	if gui then
		gui:Destroy()
		gui = nil
	end

	if shared.TouchFootball == TouchFootball then
		shared.TouchFootball = nil
	end
end

---Start the script.
local function initializeScript()
	buildGui()
	installMouseHook()

	connect(runService.RenderStepped, onRender)
	connect(runService.Heartbeat, function()
		pcall(updateMovement)
		pcall(updateSkills)
		pcall(updateSkillButtons)
	end)
	connect(userInputService.InputBegan, onInputBegan)
	connect(userInputService.InputChanged, function(input)
		if activeDrag and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			activeDrag(input.Position.X)
		end
	end)

	-- Drop the drawings of players who leave.
	connect(playersService.PlayerRemoving, function(player)
		local objects = espObjects[player]
		if objects then
			removeDrawings(objects)
			espObjects[player] = nil
		end
	end)

	task.spawn(function()
		while not TouchFootball.detached do
			pcall(onStatusTick)
			task.wait(0.5)
		end
	end)

	shared.TouchFootball = TouchFootball
	notify("Loaded")
end

---@param error string
local function onInitializeError(error)
	warn("Failed to initialize.")
	warn(error)
	warn(debug.traceback())
	TouchFootball.detach()
end

xpcall(initializeScript, onInitializeError)

return TouchFootball

-- TODO: a lot of these are constants now, can cleanup code
local SURFACE_PLATFORM
local SURFACE_MEDAL

modApi.events.onFtldatFinalized:subscribe(function()
	SURFACE_PLATFORM = sdlext.surface("img/strategy/hangar_platform_L.png")
	SURFACE_MEDAL = sdlext.surface("img/ui/hangar/victory_2.png")
end)

local hangar = {}
modApi.hangar = hangar

hangar._isRandomOrCustomSquad = false
hangar._isMechlessCustomSquad = false

function hangar:_isWindowOpen()
	return sdlext.isSquadSelectionWindowVisible() or
	       sdlext.isCustomizeSquadWindowVisible() or
	       sdlext.isPilotSelectionWindowVisible() or
	       sdlext.isDifficultySettingsWindowVisible() or
	       sdlext.isMechColorWindowVisible()
end

function hangar:_isSquadSelectionOpen()
	return false
		or sdlext.isSquadSelectionWindowVisible()
		or sdlext.isCustomizeSquadWindowVisible()
end

--[[
	If this returns true, it means that there is some sort of window
	open (pilots, squads, acievements, custom squad edit), and normal
	hangar UI is not accessible.
--]]
function hangar:isWindowState()
	return sdlext.isHangar() and self:_isWindowOpen()
end

--[[
	If this returns true, it means that there are no windows open,
	and the player can interact with normal hangar UI
	(back/start game buttons, color picker, mech skill icons, etc.)
--]]
function hangar:isWindowlessState()
	return sdlext.isHangar() and not self:_isWindowOpen()
end

function hangar:getOrigin()
	local origin = GetScreenCenter()

	-- Hangar UI is drawn at a different offset when
	-- window height is less than 1032px.
	-- This probably scales at certain thresholds when
	-- the UI can be scaled cleanly, but I can't test
	-- resolutions greater than 1920x1080, and it's
	-- difficult to extrapolate from one data point.
	if ScreenSizeY() < 1032 then
		origin.x = origin.x - 460
		origin.y = origin.y - 335
	else
		origin.x = origin.x - 385
		origin.y = origin.y - 285
	end

	return origin
end


-- //////////////////////////////////////////////////////////////////////
-- Current mech detection

hangar._selectedSquad = nil
hangar._selectedSquadChoice = nil
hangar._selectedSquadIndex = nil
hangar._selectedMechs = {}
hangar._fetchedMechs = {}
hangar._oldGetImages = {}
hangar._pawns = {}

function hangar._clearFetchedMechs()
	for i = #hangar._fetchedMechs, 1, -1 do
		hangar._fetchedMechs[i] = nil
	end
end

function hangar:_clearSelectedMechs()
	local clearedSquad = self._selectedSquad
	local clearedSquadChoice = self._selectedSquadChoice
	local clearedSquadIndex = self._selectedSquadIndex
	local clearedMechs = copy_table(self._selectedMechs)

	self._selectedSquad = nil
	self._selectedSquadChoice = nil
	self._selectedSquadIndex = nil
	for i = #self._selectedMechs, 1, -1 do
		self._selectedMechs[i] = nil
	end

	if clearedSquad then
		modApi.events.onHangarSquadCleared:dispatch(clearedSquad, clearedSquadChoice, clearedSquadIndex)
		modApi.events.onHangarMechsCleared:dispatch(clearedMechs)
	end
end

function hangar:_tryPopulateSelectedSquad(squadId, squad)
	for i = 1, 3 do
		if squad[i+1] ~= self._selectedMechs[i] then
			-- Mech mismatch, continue to next squad
			break
		end

		if i == 3 then
			-- Found a squad with 3 matching mech ids
			self._selectedSquad = squadId

			-- Find corresponding squad index
			for index, squadData in ipairs(modApi.mod_squads) do
				if squadData.id == squadId then
					self._selectedSquadIndex = index
					break
				end
			end

			-- Find corresponding squad choice
			for index, redirectedIndex in ipairs(modApi.squadIndices) do
				if redirectedIndex == self._selectedSquadIndex then
					self._selectedSquadChoice = modApi:squadIndex2Choice(index)
					break
				end
			end

			return true
		end
	end
end

function hangar:_populateSelectedMechs(fetchedMechIds)
	if #self._selectedMechs > 0 then
		self:_clearSelectedMechs()
	end

	for i = 1, 3 do
		self._selectedMechs[i] = fetchedMechIds[i]
	end

	if self._isRandomOrCustomSquad then
		self._selectedSquad = "Custom"
		self._selectedSquadChoice = -1
		self._selectedSquadIndex = -1
	else
		Assert.True(#self._selectedMechs == 3)

		for squadId, squad in pairs(modApi.mod_squads_by_id) do
			if self:_tryPopulateSelectedSquad(squadId, squad) then
				break
			end
		end
	end

	Assert.True(true
		and self._selectedSquad ~= nil
		and self._selectedSquadChoice ~= nil
		and self._selectedSquadIndex ~= nil
	)

	modApi.events.onHangarSquadSelected:dispatch(self._selectedSquad, self._selectedSquadChoice, self._selectedSquadIndex)
	modApi.events.onHangarMechsSelected:dispatch(self:getSelectedMechs())
end

function hangar._defaultGetImage(self)
	return self.Image
end

function hangar._restoreGetImages()
	for _, id in ipairs(hangar._pawns) do
		_G[id].GetImage = hangar._oldGetImages[id]
	end

	hangar._pawns = {}
end

function hangar._overrideGetImages()
	if #hangar._pawns ~= 0 then
		hangar._restoreGetImages()
	end

	local wasPrimaryCallExecuted = false

	for k, v in pairs(_G) do
		if type(v) == "table" and v ~= PawnTable and v.Health and v.Image then
			table.insert(hangar._pawns, k)

			if v.GetImage then
				hangar._oldGetImages[k] = v.GetImage
			else
				hangar._oldGetImages[k] = hangar._defaultGetImage
			end

			v.GetImage = function(self)
				local isPrimaryCall = not wasPrimaryCallExecuted

				if true
					and isPrimaryCall
					and hangar:isWindowlessState()
					and #hangar._fetchedMechs < 3
				then
					table.insert(hangar._fetchedMechs, k)
				end

				if isPrimaryCall then
					wasPrimaryCallExecuted = true
				end
				local result = hangar._oldGetImages[k](self)
				if isPrimaryCall then
					wasPrimaryCallExecuted = false
				end

				return result
			end
		end
	end
end

function hangar:getSelectedMechs()
	return copy_table(self._selectedMechs)
end

function hangar:getSelectedSquad()
	return self._selectedSquad
end

function hangar:getSelectedSquadChoice()
	return self._selectedSquadChoice
end

function hangar:getSelectedSquadIndex()
	return self._selectedSquadIndex
end

-- Associated entries in Buttons global are not updated to reflect changing dimensions,
-- need to hardcode them.
hangar._languageRectsMap = nil
function hangar:_getLanguageRectsMap()
	if not self._languageRectsMap then
		self._languageRectsMap = {
			-- TODO: these very much have moved
			["btnBack"] = {
				[Languages.English] = { x = 520, w = 103 },
				[Languages.Chinese_Simplified] = { x = 520, w = 89 },
				[Languages.French] = { x = 307, w = 141 },
				[Languages.German] = { x = 429, w = 141 },
				[Languages.Italian] = { x = 471, w = 161 },
				[Languages.Polish] = { x = 280, w = 141 },
				[Languages.Portuguese_Brazil] = { x = 481, w = 129 },
				[Languages.Russian] = { x = 479, w  = 125 },
				[Languages.Spanish] = { x = 459, w = 121 },
				[Languages.Japanese] = { x = 517, w = 106 },
			},
			["btnStart"] = {
				[Languages.English] = { x = 803, w = 117 },
				[Languages.Chinese_Simplified] = { x = 830, w = 89 },
				[Languages.French] = { x = 623, w = 297 },
				[Languages.German] = { x = 763, w = 157 },
				[Languages.Italian] = { x = 807, w = 113 },
				[Languages.Polish] = { x = 645, w = 274 },
				[Languages.Portuguese_Brazil] = { x = 785, w = 135 },
				[Languages.Russian] = { x = 779, w = 141 },
				[Languages.Spanish] = { x = 755, w = 165 },
				[Languages.Japanese] = { x = 798, w = 122 },
			},
		}
	end

	return self._languageRectsMap
end

function hangar:_getLanguageButton(name, languageIndex)
	languageIndex = languageIndex or modApi:getLanguageIndex()
	local buttons = self:_getLanguageRectsMap()[name]
	return buttons[languageIndex] or buttons[Languages.English]
end

function hangar:getBackButtonRect()
	return self:_getLanguageButton("btnBack", languageIndex)
end

function hangar:getStartButtonRect()
	return self:_getLanguageButton("btnStart", languageIndex)
end

modApi.events.onHangarEntered:subscribe(
	hangar._overrideGetImages
)

modApi.events.onHangarLeaving:subscribe(
	hangar._restoreGetImages
)

hangar._expectedMedalOffsets = { 186, 209 }
function hangar:_isIrregularMedalHeight()
	-- if victory medals are drawn at y coordinate 186
	-- relative to hangar origin, we know that we have
	-- selected Random or Custom squad.
	-- If this value changes with a game update,
	-- we will default to guessing that we are looking
	-- at a regular squad until the mod loader can
	-- be updated as well.
	if SURFACE_MEDAL:wasDrawn() then
		local medalOffset = SURFACE_MEDAL.y - self:getOrigin().y

		if not list_contains(self._expectedMedalOffsets, medalOffset) then
			LOGF("Unexpected medal offset %s detected - Notify mod loader maintainers", medalOffset)
		end

		return medalOffset == 186
	end

	return false
end

-- Update populated mechs when we detect fetchedMechs is of size 3
-- Remove hook if we detect that we are no longer in the hangar,
-- or a squad selection window is open.
function hangar:_conditionalPopulateSelectedMechs()
	modApi:conditionalHook(
		function()
			return false
				-- Remove hook if not in the hangar
				or not sdlext.isHangar()
				or hangar:_isSquadSelectionOpen()
				or #hangar._fetchedMechs == 3
		end,
		function()
			if true
				and sdlext.isHangar()
				and not hangar:_isSquadSelectionOpen()
			then
				hangar:_populateSelectedMechs(hangar._fetchedMechs)
			end
		end
	)
end

function hangar._populateSelectedSquad()
	if not sdlext.isHangar() then
		return
	end

	hangar._isRandomOrCustomSquad = hangar:_isIrregularMedalHeight()
	hangar._isMechlessCustomSquad = SURFACE_PLATFORM:wasDrawn() == false

	hangar._clearFetchedMechs()
	hangar:_clearSelectedMechs()

	if hangar._isMechlessCustomSquad then
		hangar:_populateSelectedMechs({})
	else
		hangar:_conditionalPopulateSelectedMechs()
	end
end

modApi.events.onSquadSelectionWindowHidden:subscribe(hangar._populateSelectedSquad)
modApi.events.onCustomizeSquadWindowHidden:subscribe(hangar._populateSelectedSquad)

hangar._oldScreenY = nil
hangar._platformHeight = nil
hangar._isLeavingHangar = false
function hangar._trackPlatformMovement()
	if hangar._isLeavingHangar then return end

	if SURFACE_PLATFORM:wasDrawn() then
		-- Resizing the screen can make it appear
		-- the platform is moving, since the
		-- whole ui is being repositioned to fit
		-- within the new extents.
		local new_screen_y = ScreenSizeY()
		if hangar._oldScreenY ~= new_screen_y then
			hangar._oldScreenY = new_screen_y
			hangar._platformHeight = SURFACE_PLATFORM.y
		end

		if hangar._platformHeight == nil then
			hangar._platformHeight = SURFACE_PLATFORM.y
		elseif SURFACE_PLATFORM.y > hangar._platformHeight then
			hangar._isLeavingHangar = true

			local isStartingGame = true
			modApi.events.onHangarLeaving:dispatch(isStartingGame)
		end
	end
end

function hangar._onHangarEntered()
	hangar._platformHeight = nil
	hangar._isLeavingHangar = false

	hangar._populateSelectedSquad()

	-- Clear fetchedMechs every frame in order to let the
	-- game populate the 3 first indices with the 3 first
	-- mechs. While in the hangar, these 3 mechs will be
	-- the mechs we have selected.
	modApi.events.onFrameDrawn:subscribe(hangar._clearFetchedMechs)
	modApi.events.onFrameDrawn:subscribe(hangar._trackPlatformMovement)
end

modApi.events.onHangarEntered:subscribe(hangar._onHangarEntered)

function hangar._onHangarUiHidden()
	hangar._clearFetchedMechs()
	hangar:_clearSelectedMechs()

	if not hangar._isLeavingHangar then
		local isStartingGame = false
		modApi.events.onHangarLeaving:dispatch(isStartingGame)
	end

	local unsubscribe_successful = modApi.events.onFrameDrawn:unsubscribe(hangar._clearFetchedMechs)
	Assert.True(unsubscribe_successful, "Unsubscribe clearFetchedMechs")
	local unsubscribe_successful = modApi.events.onFrameDrawn:unsubscribe(hangar._trackPlatformMovement)
	Assert.True(unsubscribe_successful, "Unsubscribe trackPlatformMovement")
end

modApi.events.onHangarUiHidden:subscribe(hangar._onHangarUiHidden)
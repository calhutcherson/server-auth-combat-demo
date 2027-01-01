--!strict
-- Slot-based animation player (e.g. "Combat", "Damaged"). Game modules register slots via AddSlot
-- identically on client and server before MoveSim.Lock (via AnimationSlots). Missing/blank slots are skipped.
--
-- Enforces PresentationConfig.MaxTracks to stay under Server Authority's active track cap by stopping older
-- animations in the same group and immediately clearing fading tracks when over budget.
-- MoveSim drives move/basic-attack animations on both sides; the server drives all other animations (see Announcer).

local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local PresentationConfig =
	require(ReplicatedStorage:WaitForChild("Core"):WaitForChild("Configs"):WaitForChild("PresentationConfig"))

local MOVEMENT = "Movement" -- group used by SetMovement
local MAX_TRACKS, FADE = PresentationConfig.MaxTracks, PresentationConfig.Movement.Fade

export type Resolver = (character: Model, group: string, moment: string) -> string?

local animations: { [string]: Animation } = {} -- pre-created Animation instances (MoveSim cannot create instances during sim)
local idsOf: { [string]: { [string]: true } } = {} -- animation IDs indexed by group
local lasting: { [string]: true } = {} -- looping/sustained animations stopped explicitly by the caller
local slots: { [string]: { [string]: string } } = {} -- default animation IDs by [group][moment]
local others: { [string]: { [string]: { string } } } = {} -- alternate animation IDs returned by custom resolvers
local loopedGroups: { [string]: Enum.AnimationPriority } = {}
local holdMoments: { [string]: true } = {} -- movement slots that play once and freeze on their last pose
local heldSlot: { [Model]: string } = setmetatable({}, { __mode = "k" }) :: any -- tracks active held animationId so hitches/rollbacks never replay from 0
local loopedSlots: { [string]: true } = {} -- non-movement slots forced to loop regardless of authored Loop flag
local resolver: Resolver? = nil
local HOLD_MARGIN = 0.04 -- stop just before track.Length so Roblox does not auto-stop the track

local function add(group: string, animationId: string?, isLasting: boolean): boolean
	if not animationId or animationId == "" then
		return false
	end
	if not animations[animationId] then
		local animation = Instance.new("Animation")
		animation.AnimationId = animationId
		animations[animationId] = animation
	end
	idsOf[group] = idsOf[group] or {}
	idsOf[group][animationId] = true
	if isLasting then
		lasting[animationId] = true
	end
	return true
end

local AnimationPlayer = {}

AnimationPlayer.Movement = MOVEMENT

-- Registers the default animation for a slot. Set isLasting for sustained animations (e.g. moves) that
-- must be stopped explicitly; others play once. Ignores nil/blank IDs.
function AnimationPlayer.AddSlot(group: string, moment: string, animationId: string?, isLasting: boolean)
	if add(group, animationId, isLasting) then
		slots[group] = slots[group] or {}
		slots[group][moment] = animationId :: string
	end
end

-- Registers an alternate animation ID for a slot (used when the resolver returns it).
function AnimationPlayer.AddOther(group: string, moment: string, animationId: string?, isLasting: boolean)
	if add(group, animationId, isLasting) then
		others[group] = others[group] or {}
		others[group][moment] = others[group][moment] or {}
		table.insert(others[group][moment], animationId :: string)
	end
end

-- Marks a Movement slot to play once and hold its final pose instead of looping (e.g. LongJump).
function AnimationPlayer.HoldLastFrame(moment: string)
	holdMoments[moment] = true
end

-- Forces a specific non-movement slot to loop even if the uploaded clip has Loop = false.
function AnimationPlayer.LoopSlot(group: string, moment: string)
	loopedSlots[group .. "\0" .. moment] = true
end

-- Forces all animations in this group to loop with the given priority.
function AnimationPlayer.SetLooped(group: string, priority: Enum.AnimationPriority)
	loopedGroups[group] = priority
end

-- Registers a custom ID resolver (checked first for skin overrides; nil/blank falls back to the base slot).
function AnimationPlayer.UseResolver(new: Resolver)
	assert(not resolver, "There is a resolver already")
	resolver = new
end

-- Returns the animation ID to play for a character's slot, or nil if missing/blank.
function AnimationPlayer.IdOf(character: Model, group: string, moment: string): string?
	local named = if resolver then resolver(character, group, moment) else nil
	if named and named ~= "" then
		return named
	end
	return slots[group] and slots[group][moment]
end

-- Returns all possible animation IDs registered for a slot (default and alternates).
function AnimationPlayer.AllIdsOf(group: string, moment: string): { string }
	local ids = table.clone(others[group] and others[group][moment] or {})
	table.insert(ids, slots[group] and slots[group][moment] :: any) -- nil adds nothing
	return ids
end

local function animatorOf(character: Model): Animator?
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return humanoid and humanoid:FindFirstChildOfClass("Animator")
end

-- Immediately stops a track before the next step (Stop(0) alone lets fading tracks linger).
local function cut(track: AnimationTrack)
	if not track.IsPlaying then
		track:Play(0)
	end
	track:Stop(0)
end

local TRIM_PASSES = { true, false } -- fading tracks first, then live one-shot tracks

-- Trims active tracks down to `most`, removing fading tracks first, then oldest one-shot tracks.
local function makeRoom(animator: Animator, most: number)
	local tracks = animator:GetPlayingAnimationTracks()
	local count = #tracks
	for _, onlyFading in TRIM_PASSES do
		for _, track in tracks do
			if count <= most then
				return
			end
			local id = track.Animation and track.Animation.AnimationId or ""
			if
				(onlyFading and not track.IsPlaying)
				or (not onlyFading and track.IsPlaying and animations[id] and not lasting[id])
			then
				cut(track)
				count -= 1
			end
		end
	end
end

-- Stops other animations in the same group, preserving lasting animations unless the new one is also lasting
-- (e.g. an attack ends its windup, while a hit during a dash does not cancel the dash).
local function supersede(animator: Animator, group: string, animationId: string)
	local ids = idsOf[group]
	for _, track in animator:GetPlayingAnimationTracks() do
		local id = track.Animation and track.Animation.AnimationId or ""
		if id == animationId or not ids[id] then
			continue
		elseif not track.IsPlaying then
			cut(track)
		elseif not lasting[id] or lasting[animationId] then
			track:Stop()
		end
	end
end

-- Playing a slot again restarts its track.
-- Tracks are looked up every time, as a rewind may replace them.
function AnimationPlayer.Play(character: Model, group: string, moment: string)
	local animation = animations[AnimationPlayer.IdOf(character, group, moment) or ""]
	local animator = animatorOf(character)
	if not animation or not animator then
		return
	end
	supersede(animator, group, animation.AnimationId)
	local track = animator:GetTrackByAnimationId(animation.AnimationId)
	if not track then
		makeRoom(animator, MAX_TRACKS - 1)
		track = animator:LoadAnimation(animation)
	end
	local priority = loopedGroups[group]
	if priority then
		track.Looped = true
		track.Priority = priority
	else
		if loopedSlots[group .. "\0" .. moment] then
			track.Looped = true
		elseif not lasting[animation.AnimationId] then
			track.Looped = false -- non-lasting animations must not loop
		end
		if group ~= MOVEMENT and track.Length > 0 and track.Priority == Enum.AnimationPriority.Core then
			track.Priority = Enum.AnimationPriority.Action
		end
	end
	track:Play()
end

-- Plays a looping Movement animation at `speed`, replacing other movement tracks (nil/blank falls back to Roblox defaults).
-- Safe to call every simulation step; no-ops if the target track is already active (including after rewind).
function AnimationPlayer.SetMovement(character: Model, moment: string?, speed: number)
	local animator = animatorOf(character)
	if not animator then
		return
	end
	local animationId = if moment then AnimationPlayer.IdOf(character, MOVEMENT, moment) else nil
	local ids = idsOf[MOVEMENT] or {}
	local current: AnimationTrack? = nil
	local rest = {}
	for _, track in animator:GetPlayingAnimationTracks() do
		local id = track.Animation and track.Animation.AnimationId or ""
		if id == animationId then
			current = track
		elseif ids[id] and lasting[id] then
			table.insert(rest, track)
		end
	end
	local hold = moment ~= nil and holdMoments[moment] == true
	if not hold or heldSlot[character] ~= animationId then
		heldSlot[character] = nil
	end
	local isNew = animationId ~= nil and not (current and current.IsPlaying)
	for _, track in rest do
		if track.IsPlaying then
			track:Stop(FADE)
		elseif isNew then
			cut(track) -- allow only one track to fade out at a time
		end
	end
	if animationId and isNew then
		local track: AnimationTrack
		if current then
			track = current
		else
			makeRoom(animator, MAX_TRACKS - 1)
			track = animator:LoadAnimation(animations[animationId])
		end
		local resumeHold = hold and heldSlot[character] == animationId and track.Length > 0
		-- Resume from current TimePosition if a looping track was still fading.
		local from = if resumeHold
			then math.max(track.Length - HOLD_MARGIN, 0)
			elseif current and not hold then current.TimePosition
			else 0
		track.Looped = not hold
		track.Priority = Enum.AnimationPriority.Movement -- above Roblox defaults, below action animations
		track:Play(if resumeHold then 0 else FADE, 1, if resumeHold then 0 else speed)
		track.TimePosition = from
		if hold then
			heldSlot[character] = animationId
		end
	elseif current then
		if hold and current.Length > 0 and current.TimePosition >= math.max(current.Length - HOLD_MARGIN, 0) then
			local stopAt = math.max(current.Length - HOLD_MARGIN, 0)
			if current.Speed ~= 0 then
				current:AdjustSpeed(0)
			end
			if current.TimePosition > stopAt then
				current.TimePosition = stopAt
			end
		elseif current.Speed ~= speed then
			current:AdjustSpeed(speed)
		end
	end
end

-- Enforces PresentationConfig.MaxTracks (including Roblox defaults). Call each step after all animations are triggered.
function AnimationPlayer.Trim(character: Model)
	local animator = animatorOf(character)
	if animator then
		makeRoom(animator, MAX_TRACKS)
	end
end

-- Stops the slot's active track if playing.
function AnimationPlayer.Stop(character: Model, group: string, moment: string)
	local animationId = AnimationPlayer.IdOf(character, group, moment)
	local animator = animatorOf(character)
	local track = if animationId and animator then animator:GetTrackByAnimationId(animationId) else nil
	if track then
		track:Stop()
	end
end

-- Stops any playing looped tracks in `ids` except `except`. Non-looped tracks end naturally.
function AnimationPlayer.StopLoops(character: Model, ids: { [string]: true }, except: string?)
	local animator = animatorOf(character)
	if not animator then
		return
	end
	-- Iterate playing tracks rather than `ids`, since this runs every step and `ids` covers all move skins.
	for _, track in animator:GetPlayingAnimationTracks() do
		local animation = track.Animation
		if
			track.IsPlaying
			and track.Looped
			and animation ~= nil
			and ids[animation.AnimationId]
			and animation.AnimationId ~= except
		then
			track:Stop()
		end
	end
end

-- Preloads every registered Animation on the client so the first LoadAnimation does not stall.
function AnimationPlayer.Preload()
	if not RunService:IsClient() then
		return
	end
	local list = {}
	for _, animation in animations do
		table.insert(list, animation)
	end
	if #list > 0 then
		task.spawn(function()
			ContentProvider:PreloadAsync(list)
		end)
	end
end

return AnimationPlayer

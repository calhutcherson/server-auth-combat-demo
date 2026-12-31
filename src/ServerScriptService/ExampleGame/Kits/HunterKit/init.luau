--!strict
-- Hunter's kit: Toll Of The Bells passive + Found You, Blooming Vine, Crushing Slam, No Escape.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Config = require(ReplicatedStorage.ExampleGame.Configs.Characters.HunterKit)
local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitSessions = require(ServerScriptService.Core.KitSessions)

local BloomingVine = require(script.BloomingVine)
local CrushingSlam = require(script.CrushingSlam)
local FoundYou = require(script.FoundYou)
local NoEscape = require(script.NoEscape)
local TollOfTheBells = require(script.TollOfTheBells)

type Session = KitSessions.Session

local abilities: { [string]: (session: Session, slot: number) -> () } = {
	FoundYou = FoundYou.Use,
	BloomingVine = BloomingVine.Use,
	CrushingSlam = CrushingSlam.Use,
	NoEscape = NoEscape.Use,
}

for name, state in Config.States :: any do
	CharacterBody.RegisterState(name, { Config = state })
end

return {
	Start = function(session: Session)
		local character = assert(session.Player.Character, "HunterKit needs a character")
		local body = assert(CharacterBody.Get(character), "HunterKit needs a CharacterBody")
		session.Data.Character = character
		session.Data.Body = body
		TollOfTheBells.Start(session)
	end,

	Activate = function(session: Session, slot: number)
		local id = session:AbilityIn(slot) :: string
		if abilities[id] and not session:IsBusy() then
			abilities[id](session, slot)
		end
	end,

	Reactivate = function(session: Session, slot: number)
		local id = session:AbilityIn(slot) :: string
		local slam: (() -> ())? = session.Data.FoundYouSlam
		if id == "FoundYou" and slam then
			slam()
		end
	end,
}

--!strict
-- SupportKit kit: Auxilium Venit passive, SupportStrike (Q), Rejuvenare (E), Oasis Aestiva (R).

local ServerScriptService = game:GetService("ServerScriptService")

local CharacterBody = require(ServerScriptService.Core.CharacterBody)
local KitSessions = require(ServerScriptService.Core.KitSessions)

local OasisAestiva = require(script.OasisAestiva)
local Passives = require(script.Passives)
local Rejuvenare = require(script.Rejuvenare)
local SupportStrike = require(script.SupportStrike)

type Session = KitSessions.Session

local abilities: { [string]: (session: Session, slot: number) -> () } = {
	SupportStrike = SupportStrike.Use,
	Rejuvenare = Rejuvenare.Use,
	OasisAestiva = OasisAestiva.Use,
}

return {
	Start = function(session: Session)
		local character = assert(session.Player.Character, "SupportKit needs a character")
		local body = assert(CharacterBody.Get(character), "SupportKit needs a CharacterBody")
		session.Data.Character = character
		session.Data.Body = body
		Passives.Start(session)
	end,

	Activate = function(session: Session, slot: number)
		local id = session:AbilityIn(slot) :: string
		if abilities[id] and not session:IsBusy() then
			abilities[id](session, slot)
		end
	end,
}

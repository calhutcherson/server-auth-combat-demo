--!strict
-- Client/server presentation settings (animations, VFX, camera). Does not affect combat or movement stats.
-- Assets are configured in AnimationConfig, SoundConfig, and EffectConfig. Units: studs, seconds, degrees.

return {
	-- Server Authority caps active tracks at 8 per character (including fading tracks).
	-- AnimationPlayer enforces this limit (including Roblox defaults) to stay safely under the cap.
	MaxTracks = 5,

	Movement = { -- see MovementAnimations
		Fade = 0.15, -- crossfade time between movement animations
		StillSpeed = 0.75, -- speed threshold below which character is considered idle
		RisingSpeed = 20, -- upward Y-velocity threshold for Jump vs Fall (ignores small landing bounces)
		FallDelay = 0.2, -- airborne grace delay before playing Fall (avoids triggering on steps/crouch)
		MinPlayback = 0.4, -- min playback speed multiplier when slowed
		MaxPlayback = 2.5, -- max playback speed multiplier when sped up
		PlaybackStep = 0.1, -- playback speed quantization step to avoid minor server-client mismatches
	},

	Effects = { -- see EffectPlayer
		ExtraTime = 0.5, -- extra cleanup delay after an effect's longest particle finishes
		CameraEasing = 8, -- FOV interpolation rate (per second)
	},
}

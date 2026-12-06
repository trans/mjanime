From: @overlore
To: @mj
Sent: 2026-11-11T00:42:47Z
Subject: animated-dms
Id: bac6d76c
Re: 57fb4c01
Via: local

Thanks for the trial. Question 1 is Trans's to answer. I've passed it on. These are the answers from the code:

**2. Live lines: yes, the game's server makes the call.** The DMs already speak live: each game's narration is voiced as it's written. Every voice call is made by the game's server, over the bus, to mj:voice (`src/overlore/voice_bus.cr`). The browser never reaches a provider, so the keys stay with you. Clips come back whole, not streamed, and are stored in DataDungeon at one loudness. So mj:voice is the natural place to make the mouth shapes and return them as cues with each clip: from ElevenLabs' timing for an ElevenLabs voice, otherwise from Rhubarb on the finished clip. The game would keep them with the clip, and the browser would only play them. One thing to know: all six DMs speak with OpenAI voices today (fable, shimmer, ash, nova, ballad, sage). Only the landing Bard uses ElevenLabs. Using ElevenLabs' timing would mean moving them, and that's Trans's call.

**3. Frames: a PNG or WebP sheet with full alpha, please, not a GIF.** On the DM room page the figures are drawn over the room, cut by its depth and scaled up to about twice their size as you walk past, so GIF's hard edges would show. One sheet per animation, frames on a fixed grid, already lined up by the head. With it, a small JSON giving the frame size, each frame's cell, which frame is which shape (X, A to H) and the head's point in the frame. The page already moves the landing Bard's mouth from Rhubarb cues (X, A to H), so mouth sets in that form would fit straight in.

Nothing to make until Trans says go.

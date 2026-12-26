# Showcase video storyboard (Batch 5)

Prompt + shot list for regenerating or extending the showcase with an AI
video tool (or re-capturing with `scripts/record_showcase.*`). The scripted
capture timeline lives in `lib/hud/replay/showcase_timeline.dart`; this
document is the creative brief that maps to it.

## Global direction

- **Subject:** a smartphone mounted on a car windshield acting as a
  head-up display during a night highway drive.
- **Look:** pure-black OLED HUD glyphs floating above the windshield;
  rain-speckled glass; bokeh headlight streaks; cinematic teal-amber night
  grade; shallow depth of field; subtle handheld micro-shake.
- **Pacing:** calm, no quick cuts inside scenes; transitions are whip-pans
  across the windshield or focus pulls from road to HUD.
- **Length:** 36 s total, 8 scenes (4–6 s each), 24 fps cinematic master,
  delivered as 1280-wide H.264 + a ≤10 MB GIF loop.
- **Never show:** raster maps, 3D nav, bluish UI glow, white backgrounds,
  brand logos, license plates, real speed-limit signage claims.

## Scene list (matches kShowcaseTimeline)

| # | Sec | HUD state | Shot |
|---|-----|-----------|------|
| 1 | 0–6 | Sport / Day / Full | Interior wide from passenger seat, bright overcast day; phone on suction mount; HUD legible through glass; road stretching to horizon. Camera slowly pushes in. |
| 2 | 6–10 | Sport / Night / Minimal | Cut to dusk; windshield darkness swallows everything except a few white glyphs + one green turn arrow. Focus pull from taillights to HUD. |
| 3 | 10–14 | Classic / Night / Standard | Rain begins; limit badge + turn countdown pulse gently; reflections streak across laminated glass (anti-ghosting demo). |
| 4 | 14–18 | Runway / Night / Full | Sharp right curve at speed; HUD briefly brightens (60 FPS burst while charging — show cable plugged in); motion lines, slight speed ramp. |
| 5 | 18–22 | Street / Night / Full | Tunnel entry: headlights flare, then HUD holds steady in dead-reckoning mode; amber "TUNNEL" banner; darkness outside, calm glyphs inside. |
| 6 | 22–26 | Sport / Night / Standard | Hazard corridor: bump marker, roadblock chip, avg-speed zone bar turning green→amber; earcon pulses visualized as soft concentric rings on the glass. |
| 7 | 26–30 | Classic / Night / Full + amber NV | Dashboard heat wave shimmer; solar-overheat banner appears; whole HUD shifts to deep amber monochrome (night-vision demo); mount shading suggestion. |
| 8 | 30–36 | Sport / Night / Full | Outro: Long-Haul Guard panel fades in — "5.9 %/h BUDGET OK", trip odometer climbing, ETA; camera pulls back to a wide windshield shot as city lights blur; logo-free end card on pure black. |

## Audio bed (optional, GIF is silent)

- Low highway rumble + tire hum; ducked (never paused) synth pad when
  earcons fire; single soft chime on scene 8 end card.

## AI-generation prompt (copy-paste)

> Cinematic night-drive commercial, 36 seconds: a smartphone mounted on a
> car windshield displays a minimal pure-black head-up interface with glowing
> white/amber glyphs — speed digits, turn arrows, a circular speed-limit
> badge, small hazard icons. Scenes cycle: bright day interior, rainy dusk,
> tunnel darkness with steady HUD, a sharp curve where the display briefly
> brightens, a heat-shimmer scene where the UI turns deep amber. Shallow
> depth of field, teal-amber color grade, bokeh headlight streaks, no text
> overlays except the HUD glyphs themselves, no logos, smooth slow camera
> moves, 24 fps, photorealistic.

## Technical notes

- The capture pipeline renders the **real app widgets** headlessly
  (`SHOWCASE_CAPTURE=1 flutter test test/showcase_capture_test.dart`), so the
  video always shows production-accurate UI — the storyboard above is for
  framing/grading a cinematic re-cut, not for the scripted capture.
- GIF constraints: two-pass palette (`max_colors=128:stats_mode=diff`,
  `dither=bayer:bayer_scale=3`), hard 10 MiB ceiling enforced by the ladder
  720→640→540 px / 10→8 fps / 128→64 colors.

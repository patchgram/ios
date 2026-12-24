# PremiumUI

Patchgram (fork) behaviour. The root `CLAUDE.md` lists every feature guide.

## Old Design: Premium "What's included"

Upstream 13.x rewrote the Premium demo pager (`PremiumLimitsListScreen`) and its list pages (limits, stories,
Business) on `ResizableSheetComponent`. Under Old Design the pager is Telegram 12.0's, ported whole into
`submodules/PremiumUI/Sources/Legacy12/` with its types renamed (`PatchgramLegacyPremiumLimitsListScreen`,
`LegacyLimitsPageComponent`, …). Callers build it through `makePremiumLimitsListScreen(...)`, which picks the design
and returns a `PremiumLimitsListScreenController` (`action`, `disposed`); never call either class directly. Perks and
limits added after 12.0 (copy protection, AI tools, rich text, the message length limit) are added to the 12.0 pages
as 13.5 draws them, so a new perk needs adding in both places.

## Demo videos are kept

The demos played with `videoRendering: .decodedAtDisplaySize` ("What's included" and Patchgram's usage examples) read a
plain copy in `<account>/patchgram-demo-videos` (`submodules/PatchgramDemoVideoCache`). The copy outlives the screen and
is cleared from Storage Usage with "Misc"; a view that lives through the clearing loads it again on its next `play()`.
Until 2026-12-24 every view copied the video to `tmp/phone-demo-*` and removed it when it closed, so a killed app left
the copies behind (105 MB on a device); they are removed when a demo is first copied, or with "Misc". More about the player:
`submodules/TelegramUI/Components/PatchgramUsageExampleScreen/CLAUDE.md`.

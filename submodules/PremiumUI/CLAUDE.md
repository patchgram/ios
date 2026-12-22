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

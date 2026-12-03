# Patchgram for iOS

Patchgram is an unofficial Telegram client for iOS, a fork of
[Telegram-iOS](https://github.com/TelegramMessenger/Telegram-iOS) with extra
features on top of the stock app.

## License

Patchgram is distributed under the GNU General Public License, version 2, the
same license as Telegram-iOS. See [LICENSE](LICENSE).

## Before you build

The repository contains no credentials. Everything that needs one ships with a
placeholder; fill in your own:

| What | Where |
|---|---|
| Telegram `api_id` / `api_hash` ([my.telegram.org](https://my.telegram.org/apps)), Apple team id, bundle id | `build-system/appstore-configuration.json` (or your own copy of `build-system/template_minimal_development_configuration.json`) |
| Link downloader (a [Cobalt](https://github.com/imputnet/cobalt) instance) and its key | `submodules/PatchgramChatFeatures/Sources/PatchgramMediaDownloadConfiguration.swift` |
| Watch app team id and API credentials | `Telegram/WatchApp/project.yml` |

## Build

Clone the repository with submodules and build through
`build-system/Make/Make.py` with your own Telegram API credentials and Apple
signing configuration. The supported full build command is documented in
[CLAUDE.md](CLAUDE.md) and [AGENTS.md](AGENTS.md).

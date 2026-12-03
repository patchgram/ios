<p align="center">
  <img src=".github/assets/logo.png" alt="Patchgram" width="160">
</p>

<h1 align="center">Patchgram for iOS</h1>

<p align="center">
  <a href="https://t.me/patchgram">Telegram channel</a> ·
  <a href="https://t.me/patchgrambot">Telegram bot</a>
</p>

Patchgram is an unofficial Telegram client for iOS, a fork of
[Telegram-iOS](https://github.com/TelegramMessenger/Telegram-iOS) with extra
features on top of the stock app.

- Telegram channel: [t.me/patchgram](https://t.me/patchgram)
- Telegram bot: [t.me/patchgrambot](https://t.me/patchgrambot)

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

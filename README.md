<p align="center">
  <img src=".github/assets/logo.png" alt="Patchgram" width="160">
</p>

<h1 align="center">Patchgram for iOS</h1>

<p align="center">
  <a href="https://t.me/patchgram">Channel</a> ·
  <a href="https://t.me/patchgrambot">Bot</a>
</p>

Patchgram is an unofficial Telegram client for iOS, a fork of
[Telegram-iOS](https://github.com/TelegramMessenger/Telegram-iOS) with extra
features on top of the stock app.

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

## Deep links

Every Patchgram setting can be opened with a `pg://` link. The full list is in
[PATCHGRAM-DEEP-LINKS.md](PATCHGRAM-DEEP-LINKS.md).

## License

Patchgram is distributed under the GNU General Public License, version 2. See
[LICENSE](LICENSE).

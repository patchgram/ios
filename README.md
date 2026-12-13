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

The repository ships without any credentials: every value that needs one is a
placeholder you fill in yourself.

**Required**

- **Telegram API credentials.** Get an `api_id` and `api_hash` at
  [my.telegram.org](https://my.telegram.org/apps) and put them, together with
  your Apple team id and bundle id, into
  `build-system/appstore-configuration.json`.

- **Backend.** The Patchgram backend's endpoints and keys are not in the source:
  they come from the `"patchgram"` object of the same configuration file. It
  holds the API origin and client key, the domains whose certificates are
  pinned, the website (privacy policy and terms), the
  [Cobalt](https://github.com/imputnet/cobalt) instance the link downloader
  uses and its key, the Ed25519 public key Premium responses are signed with,
  the built-in WS-proxy domains and every API route. The shipped values are
  neutral placeholders (`example.com`); `build-system/Make/PatchgramConfiguration.py`
  checks them at build time and stops the build if the object is missing or
  malformed.

**Optional**

- **Apple Watch app.** Set its team id and API credentials in
  `Telegram/WatchApp/project.yml`.

## Build

Build through `build-system/Make/Make.py` with your own configuration and Apple
signing. The supported full build command is documented in
[CLAUDE.md](CLAUDE.md) and [AGENTS.md](AGENTS.md).

## Deep links

Every Patchgram setting can be opened with a `pg://` link:

- [🇬🇧 English](PATCHGRAM-DEEP-LINKS.md)
- [🇷🇺 Русский](PATCHGRAM-DEEP-LINKS.ru.md)

## License

Patchgram is distributed under the GNU General Public License, version 2. See
[LICENSE](LICENSE).

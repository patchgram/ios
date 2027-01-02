# Diagnostic logs

Patchgram ▸ Settings ▸ **Diagnostic Logs** (`pg://settings/diagnostic-logs`) and **Logs** (`pg://settings/logs`):
what slows a tap down, from the server's answers to what the screen showed.

## The switch

Off by default, stored on this device (`UserDefaults`, key `PatchgramDiagnosticLogs`, read when the shared logger is
set), main app only: the extensions have defaults of their own. On, Patchgram writes its diagnostic log
(`PatchgramDiagnostics`, TelegramCore) and keeps Telegram's file log on meanwhile (`Logger.patchgramForcesFileLog`:
MTProto's and the app's text logs, both engines), whatever Telegram's own setting (`LoggingSettings.logToFile`, the
debug menu's switch) says; off, that setting applies again. Off, each entry point costs one lock-free flag read.

## The diagnostic log

`<app group>/telegram-data/logs/patchgram-diagnostics/<UTC start>-<process>-<pid>.jsonl`: one JSON object per line,
one file per process launch (a new one past 8 MB), the newest 96 MB kept. Every line starts with `ts` (UTC, ms), `t`
(ms since the process started), `proc`, `cat`, `ev`; the other keys are sorted.

- **`net`**, from `NetworkRequestGate` (every request of every account's network, workers and downloads too):
  `send` (`id`, `method`, `bytes`, `req`), then `done` (`ms` in the client, `netMs` on the wire, `bytes`, `res`
  constructor, `desc`), `fail` (`code`, `error`) or `cancel`. `acc` is the account's directory. `req` and `desc` are
  Telegram's redacted descriptions (below), cut at 1500 characters, made on the diagnostics queue, never the engine's; `upload.*` gets none (file bytes). `connection` records each network's state (no proxy
  address).
- **Operations** the user waits for, `begin` then steps with `ms` since it, under one `key`:
  - `chat.open` (key: peer id, `/thread` for topics and threads): `begin` at `navigateToChatController` (or the chat
    controller's init when pushed another way), `route` (the postbox reads it waits on), `controller`, `appeared`,
    `history.initial`, `load.messages`/`load.empty`, `spinner.hidden`.
  - `profile.open` (peer id): `begin` (screen init), `data`, `ready`, `appeared`.
  - `picker.open`, the screens that pick chats, channels or users (key: the screen): `peerSelection` (forward and
    "choose a chat": `ready` with `visibleRows`), `contactSelection` (`ready` with `visibleRows`),
    `contactMultiselection` (`list`, `limits`, `peers`, `ready`), `share` (both sheets, `design`: `peers` or
    `list.loading`/`list.loaded` with the count), `shareWithPeers` (`ready`); each also `appeared`. Their searches
    are `search` operations: the chat picker's is the chat list's, the user pickers' have `in: contacts`.
  - `search` (key: an FNV-1a hash of the query, seeded anew each launch; `len` only, never the text): `begin` when the text changes,
    `peers.request.<scope>`/`peers.answer.<scope>` (the remote peer search; its results then wait a fixed 0.4 s),
    `messages.request.<tab>`/`messages.answer.<tab>`, `shown.partial.<tab>`/`shown.final.<tab>`; `loadMore` events.
  - `chatlist` (key `folder:<id>`, 0 is All): `begin` when a page is made, `content` when it first has rows;
    `folder.switch` events.
- **`app`**: `logging.on`/`logging.off`, `main.stall` (`ms` the main queue took to answer, checked every 100 ms,
  logged from 250 ms).
- **`bubble.glass`**, from `MessageGlassDiagnostics` (ChatMessageBackground), while New Design's Message glass is on
  screen: what the app knows about the bubbles' glass, checked every 0.5 s and written when it changed.
  - `settings`: `kind` (`system`: UIKit's glass following the system; `system.level`: the system's glass at New Design's
    own `level`; `telegram`: Telegram's own; `flat`: Old Design), `message` (the part's switch), `suspended` (the video
    message recorder holds the glass off), `captured` (the screen is recorded or mirrored), `reduceTransparency`,
    `lowPower`, `thermal` (0 nominal to 3 critical).
  - `visible`: the glass panels on screen (`visible`), how many the app shows (`shown`), their `kinds`, how many are
    under a layer that renders them `offscreen` (`opacity`, `rasterize`, `mask`; glass can lose its backdrop there), and
    the `missing` ones: `msg` (`peer:namespace:id`), `out`, `frame` in the window, `alpha`, and `why` (`noPanel`,
    `notLaidOut`, `noMaterial`, `materialHidden`, `materialEmpty`, `hidden`, `transparent`, `suspended`).
  - `snapshot`: the same for every bubble on screen plus the settings, written on a screenshot (`reason: screenshot`) and
    when a screen recording starts or ends (`capture`). **To mark a missing bubble, take a screenshot at that moment.**
  This is the app's side only: a bubble that is `shown` here and not on the display is lost in the system's renderer.

## What is redacted

The logs are made to be shared, so a description shows only the strings `shownTextFields` lists
(`State/Serialization.swift`): names of a kind of thing, such as a language, a currency or a MIME type. Every other
string prints as `[[redacted]]`, and bytes (login tokens, password proofs) as their size, so a new method or
constructor is redacted without anyone listing it. The tables beside it add the values that are not strings (a
location, a birthday). Ids stay. MTProto's file log uses the same descriptions, and while Diagnostic Logs is on they are
redacted whatever the debug menu's "Redact Sensitive Data" says. **Add a field to `shownTextFields` only when no value
of it can come from a person.** `ApiDescriptionTests` runs every constructor and function of the schema through a copy
of the logger (`TelegramApi/Tests/LoggerDescription.swift`: re-copy it). Lines the app writes to Telegram's log
itself are not covered: a few name a channel, a bot's username or a file.

## The archive

The **Logs** page (`patchgramDiagnosticLogsController`, laid out as Crash Logs) lists one row per diagnostic file, that
is per launch with the switch on, newest first, with its start time and size; a row shares that launch or deletes it
(the file being written is closed first), and Share All and Delete All take them all. Sharing builds a zip
(`PatchgramDiagnosticArchive`, PatchgramSettingsUI): `patchgram-logs-<UTC start>/`, for one launch with only the Telegram
log files written while it ran, sent through the app's share sheet:

- `00-README.txt`, `01-manifest.json` (app, build, system, device, API layer, files with sizes),
  `02-summary.json` (requests by method with p50/p90/max and total time, the 50 slowest requests, errors by method,
  the slowest operations step by step, stalls, the last connection changes);
- `10-events/`: the diagnostic files, oldest first;
- `20-telegram-logs/<app-logs|notification-logs|…>/`: Telegram's `log-*`/`critlog-*` files, each name prefixed with its
  UTC creation time, since Telegram's own names do not sort;
- `30-share-sheet/share-diagnostics.log`: the share sheet's own journal of its grid (`ShareScreenDiagnostics`), when
  present.

Not covered: the legacy chat list's first load, media downloads' progress (their `upload.getFile` parts are in `net`),
and the chat screen's own rendering after the placeholder goes.

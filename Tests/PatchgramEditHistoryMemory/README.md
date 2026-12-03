# Edit-history allocation regression

Run `bash Tests/PatchgramEditHistoryMemory/run.sh` from the repository root.

The native fixture compiles the production Postbox encoder/decoder and edit-history attribute with minimal domain stubs. It checks byte-for-byte compatibility with the legacy history format, preservation of all versions and formatting, lazy background reads/writes, append isolation, and cache accounting.

The test instruments `WriteBuffer` reallocations in a temporary copy of the production source. Serializing 2,000 versions must reserve the complete buffer instead of repeatedly reallocating the accumulated history. No diagnostic counters are compiled into the app. Timing output is informational; assertions use allocation volume and entity-decoding counts.

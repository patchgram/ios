# Patchgram Xcode Project Generation

Run the command from the repository root:

```sh
source ~/.zshrc 2>/dev/null
python3 build-system/Make/Make.py \
  --overrideXcodeVersion \
  --cacheDir /private/tmp/telegram-bazel-cache \
  generateProject \
  --configurationPath build-system/appstore-configuration.json \
  --xcodeManagedCodesigning \
  --disableExtensions \
  --buildNumber=1 \
  > /private/tmp/patchgram-generate-project.log 2>&1
echo "EXIT $?"
```

A successful run prints `EXIT 0` and creates or updates:

```text
Telegram/Patchgram.xcodeproj
```

Check the generated configuration without printing credentials:

```sh
head -2 build-input/configuration-repository/variables.bzl
tail -40 /private/tmp/patchgram-generate-project.log
```

The expected configuration uses Xcode-managed code signing and the
`com.patchgram` bundle identifier. Bazel also needs read/write access to its
output base under `/var/tmp` or `/private/var/tmp`. A restricted sandbox can
fail with exit code 36 before project generation; rerun the command with that
filesystem access enabled.

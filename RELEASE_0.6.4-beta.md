## 📦 Version 0.6.4-beta – Safer Downloads

> [!IMPORTANT]
> **Coming from v0.5.0-beta or earlier?** Update every device you use. Old versions overwrite the file list without merging and can remove changes made by a new one.
>
> **Android:** if your installed version is older than 0.6.0-beta, uninstall it first, then install this APK and enter your bot token again. Your files on Discord are not affected. 0.6.0-beta and later update normally.

### ✨ New

* An interrupted download continues where it left off, even after restarting the app. Only the missing parts are downloaded again.
* A part that fails because of a network or server error is retried automatically.

### 🐛 Fixed

* Downloading on Windows no longer overwrites a file with the same name in `Downloads`. The new file is saved as `photo (1).jpg`, `photo (2).jpg` and so on.
* Temporary parts are no longer written to `Downloads`, where they could replace a file of yours named `part1.txt`.
* Downloading a shared file no longer leaves a `.txt` file in `Downloads`.
* Android now also saves a file that fails the hash check, with a warning. This includes images uploaded before 0.6.3-beta, whose EXIF data was removed by Discord.

See also the [0.6.3-beta notes](https://github.com/KeremKuyucu/DiscordStorage/releases/tag/v0.6.3-beta) for the image metadata fix and the [0.6.0-beta notes](https://github.com/KeremKuyucu/DiscordStorage/releases/tag/v0.6.0-beta) for the new design, Android support and multi-device sync.

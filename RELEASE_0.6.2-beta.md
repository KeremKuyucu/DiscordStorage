## 📦 Version 0.6.2-beta – Share Link Fixes

> [!IMPORTANT]
> **Coming from v0.5.0-beta or earlier?** Update every device you use. Old versions overwrite the file list without merging and can remove changes made by a new one.
>
> **Android:** if your installed version is older than 0.6.0-beta, uninstall it first, then install this APK and enter your bot token again. Your files on Discord are not affected. 0.6.0-beta and later update normally.

### 🐛 Fixed

* Sharing a file now fails with an error when the link of one of its parts cannot be fetched. Before, the app reported the link as ready, but the file could not be downloaded with it.
* When a failed share is retried from the transfer panel, its link is now shown.
* The app now says that share links expire after about 24 hours. It used to say a few days. Share the file again to get a new link.

New here? See the [0.6.0-beta notes](https://github.com/KeremKuyucu/DiscordStorage/releases/tag/v0.6.0-beta) for the new design, Android support and multi-device sync.

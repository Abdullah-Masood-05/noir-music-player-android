> [!WARNING]
> **Personal test build — not an official Noir Player release.** For the normal app, download the latest release instead.

This build exists only to show Noir Player in **OnePlus / OPPO Live Alerts** (the "dynamic island" pill) on OxygenOS / ColorOS 15, where the system only shows music apps whose package name is on its built-in allowlist.

**What's different from the normal app**
- It uses the package name `com.blueocean.huoledj`, which belongs to an unrelated music app on that allowlist. Noir Player is not affiliated with that app.
- It installs **next to** the normal Noir Player as a separate app called **Noir Player Live**, with its own library scan, playlists and settings.
- Built from branch [`personal/oneplus-live-alerts`](https://github.com/Abdullah-Masood-05/noir-music-player-android/tree/personal/oneplus-live-alerts) (same code as Noir Player plus the package name and app label).

**Known caveats**
- If the app that really owns `com.blueocean.huoledj` is installed, this build can't be installed (and vice versa).
- Google Play Protect may warn about it because the package name belongs to another developer.
- OnePlus can change its allowlist at any time, so the pill may stop appearing after a system update. OxygenOS 16 shows any music player as a Live Alert, so this build isn't needed there.
- It doesn't receive in-place updates from the normal Noir Player releases.

**This build:** Noir Player {version} with a test of the **redesigned Settings screen** (rounded grouped cards, chevrons on rows that open a picker, a round back button, and red switches across the app), on top of the official 2.5.0 release: a **Spotify-style queue** (Settings → Playback, on by default) with "Play next" and "Add to queue" on song menus, swipe a song **right** to queue it (Music tab, playlists, albums, artists), and an editable queue with "Now playing", "Next in queue" and "Next from" — drag to reorder, swipe left to remove, Clear queue, and Edit to remove or move songs up. Queued songs play first, keep their order when you shuffle, and stay when you start another list or restart the app. It updates the previous Noir Player Live build in place — same package name and signing key.

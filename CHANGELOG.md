# Changelog

Release notes for Noir Player. Each `## [x.y.z] - Title` section becomes the
notes of the matching GitHub release.

## [2.5.6] - Help when a download fails

### ⬇️ Downloads
- **A failed download now suggests trying a VPN**, because YouTube sometimes blocks a connection or a country. If a VPN is already on, switching its country can help too.
- The suggestion is left out when a VPN can't help, for example when the phone is full or no matching song was found.

### 📦 Installing
- **2.5.6 updates over 2.5.5 in place.** Your playlists, queue and settings stay as they are.

## [2.5.5] - Repeat off stops after the song

### 🔁 Player
- **Turning repeat off now stops the music when the current song ends**, instead of moving on to the next one. Press Play to hear the song again, or Next to move on.
- **Songs you added to the queue yourself still play** with repeat off, then the music stops.
- Repeat all and repeat one work as before.

### 📦 Installing
- **2.5.5 updates over 2.5.4 in place.** Your playlists, queue and settings stay as they are.

## [2.5.4] - Discover songs no longer get stuck

### 🛠️ Fixes
- **Songs carry on after a lost connection.** A Discover song that lost its connection, for example while driving, could freeze until you closed the app. It now gets a new link if it needs one and continues from the same spot.
- **No signal for a while?** It keeps trying for about 3 minutes, then pauses and keeps your place. Press Play to carry on.
- **Controls stay available.** The notification, lock screen and car controls no longer switch off when a song fails.

### 🎵 Player
- **"Reconnecting…"** shows on the player and mini player while a song is getting its connection back.

### 📦 Installing
- **2.5.4 updates over 2.5.3 in place.** Your playlists, queue and settings stay as they are.

## [2.5.3] - Cancel in Discover and a cleaner look

### 🔎 Discover
- **Cancel a song that's loading.** Tap the ✕ inside the spinner and the song won't start.
- **Cancel a download.** Tap the ✕ inside the progress ring to stop it. The unfinished file is removed, and you can download the song again straight away.

### 🎨 Cleaner look
- **A new search bar** in Discover and the Library: taller, shaped like the Settings cards, and red while you type.
- **Simpler lists.** Discover songs are flat rows like the Library's, and lists appear at once instead of sliding in.
- **Less decoration.** No red glow around the artwork and play button, smaller corners on artwork and Library cards, and flat colours instead of gradients on placeholders, playlist cards and the side menu.

### 📦 Installing
- **2.5.3 updates over 2.5.2 in place.** Your playlists, queue and settings stay as they are.

## [2.5.2] - Synced lyrics

### 🎤 New: lyrics that follow the song
- **A Lyrics button on the player.** Tap the speech-bubble button next to Up next and the artwork gives way to the lyrics. The seek bar and controls stay where they are; tap the button again to go back.
- **Synced, line by line.** The current line is highlighted and kept about a third of the way down the screen. Scroll by hand and it waits a few seconds before following again. Tap any line to jump to that part of the song.
- **Where lyrics come from**, in this order: a `.lrc` or `.txt` file next to the song, lyrics stored in the song's own tags (MP3, FLAC, Ogg, Opus, M4A), then LRCLIB and YouTube Music online. What was found is kept on your phone, so the next play is instant.
- **Fix the timing or the match.** The lyrics menu nudges the timing by half a second either way, and "Search again" lets you pick the right lyrics by hand or mark a song as having none.
- **Your choice.** Turn off **Settings → Playback → Online lyrics** to never look lyrics up online. Only the song's title, artist, album and length are sent when it's on.

### 📦 Installing
- **2.5.2 updates over 2.5.1 in place.** Your playlists, queue and settings stay as they are.

## [2.5.1] - A cleaner Settings screen

### 🎨 Settings, redesigned
- **Grouped cards.** Appearance, Library, Playback, Notification, Timer and Discover each sit in their own rounded card, with thin dividers between rows.
- **Clearer rows.** Rows that open a picker (music folder, playback speed, seek interval, sleep timer, API keys) end in a › arrow, and the theme choices show their icon on the right.
- **A round back button** and a larger title at the top.
- **Red switches** with a white thumb, here and everywhere else in the app.

### 📦 Installing
- **2.5.1 updates over 2.5.0 in place.** Your playlists, queue and settings stay as they are.

## [2.5.0] - Spotify-style queue

### 🎶 New: a queue like Spotify's
- **Play next and Add to queue.** Every song menu in your library, playlists, albums and artists now has "Play next" (top of your queue) and "Add to queue" (end of your queue). Whole playlists, albums and artists can be queued with "Queue all songs".
- **Swipe right to queue.** On the Music tab and on playlist, album and artist songs, swipe a song to the right to add it to your queue.
- **An editable queue.** The queue screen shows "Now playing", "Next in queue" and "Next from: …" (the playlist or album you started). Drag songs to reorder them, swipe left to remove one, "Clear queue" to empty your queue, or tap Edit to tick several songs and remove them or move them up.
- **Your queue comes first.** Queued songs play before the rest of the list, in the order you chose. Shuffle never moves them, they stay when you start another playlist or album (and after a Discover song), and they're still there after you restart the app.
- **Prefer the old way?** Turn off **Settings → Playback → Spotify-style queue** to go back to the simple "Up next" list.

### 📦 Installing
- **2.5.0 updates over 2.4.0 in place.** Your playlists and settings stay as they are.

## [2.4.0] - Discover search ranked by YouTube Music

### 🔎 Discover
- **Search now asks YouTube Music directly, so popular songs come first.** The song you mean is usually right at the top: searching "enemy" now shows Imagine Dragons & JID first instead of a list of lesser-known tracks. If YouTube Music can't answer, search falls back to Last.fm as before. The trending list still comes from Last.fm.
- **Playing or downloading a search result uses that exact song**, instead of looking it up again by name, so you get the version you tapped.
- **Search results show YouTube Music's square covers**, and downloads embed them.

### 🛠️ Fixes
- A slow, older search can no longer replace the results of a newer one, including after you clear the search box.

### ⚙️ Under the hood
- The music-library plugin (`on_audio_query`) is now bundled with the app and built with Flutter's current Kotlin setup, so the app keeps building with future Flutter versions. How your library is read hasn't changed.

### 📦 Installing
- **2.4.0 updates over 2.3.0 in place.** Your playlists and settings stay as they are.

## [2.3.0] - Built on Flutter 3.50

### ⚡ Under the hood
- **Noir Player now runs on Flutter 3.50 and Dart 3.14** (it was on Flutter 3.35). That brings a year of Flutter fixes and speed-ups: smoother rendering with Impeller (Vulkan on Android, with OpenGL as a fallback on older phones), faster startup of the graphics engine, and lower touch latency on iPhone.
- **Updated building blocks:** NewPipe Extractor 0.27.1 (the same version as the NewPipe app, so Discover keeps up with YouTube), audio_service 0.18.19 with Noir Player's OnePlus / Oppo / Vivo lock-screen button fix carried over, and newer versions of just_audio, Riverpod, the image cache and other packages.
- Android builds now use Android Gradle Plugin 9, Kotlin 2.4 and Java 17.

### ✨ New
- **Predictive back gesture (Android 13+).** Swiping back now shows a preview of the screen you're going back to, and lets you change your mind half-way.

### 📱 iPhone
- Noir Player now needs **iOS 15 or newer**, and uses the scene-based app lifecycle Apple's newest Xcode requires.

### 📦 Installing
- **2.3.0 updates over 2.2.1 in place.** Your playlists and settings stay as they are.

## [2.2.1] - Player and Discover fixes

### 🛠️ Fixes
- **No more dark band above the album cover on the player.** The cover's glow was being cut off in a straight line along its top edge; it now fades out evenly all around.
- **The loading circle on a Discover song stops once the song plays.** It used to keep spinning until the song ended; now the playing indicator takes its place as soon as the song starts.

### 📦 Installing
- **2.2.1 updates over 2.2.0 in place.** Your playlists and settings stay as they are.

## [2.2.0] - Discover gets songs straight from YouTube on iPhone too

### ▶️ Discover (iOS)
- **Discover now reaches YouTube from your iPhone too.** Like on Android, the phone searches YouTube Music itself and finds the song's audio with YouTubeKit, so playing and downloading no longer depend on the server's shared limit. If YouTube can't be reached that way, Discover falls back to the server as before.
- **Downloads on iOS are faster and nicer**: several pieces at once with real progress, saved as M4A (YouTube's original audio, no re-encoding) with the album cover, title and artist inside.
- This is new on iPhone. If a song won't play or download, please [open an issue](https://github.com/Abdullah-Masood-05/noir-music-player-android/issues) with the message the app showed, or say how it went in [Discussions](https://github.com/Abdullah-Masood-05/noir-music-player-android/discussions).

### 📦 Installing
- **Android:** nothing changed for Android in this release. 2.2.0 updates over 2.1.0 in place, and your playlists and settings stay as they are.
- **iPhone / iPad:** sideload `NoirPlayer-iOS-v2.2.0-unsigned.ipa` the same way as before (for example with Sideloadly or AltStore).

## [2.1.0] - Discover gets songs straight from YouTube

### ▶️ Discover
- **Discover now reaches YouTube from your phone (Android).** Finding, playing and downloading a song is done on the phone itself with NewPipe Extractor, the library behind the NewPipe app. There's no API key, no shared limit and no server in between, so Discover can't run out of requests any more.
- **Better matches.** Songs are looked up on YouTube Music first, so you get the official audio rather than a music video with an intro.
- **Faster downloads.** A download fetches several pieces of the song at once, and a song you just played downloads without searching for it again.
- **Downloads show real progress**, and are saved as M4A (YouTube's original audio quality, no re-encoding), with the album cover, title and artist inside the file.
- **Deleted downloads lose their tick.** If you delete a song you downloaded from Discover, it no longer shows as downloaded, so you can download it again.
- On Android, the YouTube and RapidAPI key settings are gone, since the phone reaches YouTube itself. The Last.fm key (for the trending list and search) is still there.
- **The progress bar works for Discover songs.** In the notification, on the lock screen and in OnePlus Live Alerts it was greyed out, because the song's length got lost right after it loaded. It now stays, so you can see where you are and drag to seek.
- **Fewer "Source error" failures.** If a song's audio doesn't load, Noir Player gets a fresh link and tries once more on its own.
- **Clear error messages.** When a song still can't be played or downloaded, the message says why: the audio server couldn't be reached (often your network, Private DNS, an ad blocker or a VPN), it refused the request, the song isn't available right now, or the server is having trouble. A short detail at the end (like `server, HTTP 403`) helps when reporting it.
- A song that fails to load no longer stays in the mini player looking like it's playing.

### 🛠️ Fixes
- **No more silent playback after another app.** If YouTube (or another app) paused your song and you pressed play again, the song could run with no sound until you skipped to the next one. Noir Player now asks Android for the audio again properly, so the sound comes back straight away.
- Seeking while paused is remembered, so the app resumes from there next time.

### 📦 Installing
- **2.1.0 updates over 2.0.3 in place.** Your playlists and settings stay as they are.

## [2.0.3] - Downloads keep their album cover

### ⬇️ Downloads
- **Downloaded songs keep their album cover.** The cover is saved inside the MP3, so it shows in the Library, the player, the lock screen and other music apps, instead of the letterboxed video thumbnail some downloads came with.
- Downloads are also tagged with the song's proper title and artist, rather than the video's title and channel name.

## [2.0.2] - Discover covers are back

### 🎨 Discover
- **Every Discover song shows its album cover again**, in the list, the player, the mini player and on the lock screen. Covers are looked up by song and artist from Deezer and Apple Music, and only a cover for the same song and artist is used: when there's no sure match, the plain placeholder stays instead of a wrong picture.
- **Covers load quickly and only once.** They're remembered on your phone, so a song you've seen before shows its cover straight away, even offline.
- Remixes, live and slowed versions get their own covers, separate from the original song.

### 📦 Installing
- **2.0.2 updates over 2.0.1 in place.** Your playlists and settings stay as they are.

## [2.0.1] - Lock screen controls fixed, seek buttons added

### 🔒 Lock screen & system media controls
- **Play, pause, next and previous now work from the lock screen and from the expanded Media player** (the pop-up you get from the quick-settings media card). On OnePlus phones these buttons did nothing and showed three loading dots instead; seeking was the only thing that worked.

- **Back and forward buttons on the lock screen**, like other music players: circular arrows beside play skip back and forward by your seek interval. They're on by default; turn them off in Settings → **Seek buttons on lock screen**. Some phones only show them when the player is expanded.
- **Modern lock-screen buttons:** previous, play / pause, next and the seek arrows use the same rounded style as the rest of Android, instead of the old bold icons, and are a little larger so they're easier to tap.
- **A proper Noir Player icon** in the status bar, notification and lock-screen player header, instead of a blurred square.

### 🛠️ What was wrong and what changed
- **The buttons were sent to a part of the app that didn't exist.** When you press a button in the media notification, Android hands it to a small receiver that the app has to declare. Noir Player declared the wrong one, so every press from the lock screen and the Media player was quietly dropped. Stock Android's own controls send these commands another way, which is why the regular notification and in-app buttons always worked. Noir Player now declares the right receiver.
- **Presses go straight to the playing music.** Even once delivered, a press could be lost: the background audio library restarted its service to handle it, and Android 12 and newer can refuse that while the app is in the background. Noir Player now uses a patched copy of that library that passes the press directly to the music already playing.
- **Seek buttons stay in the notification.** On Android 13 and newer the library only offered back / forward to the system's own media controls, but OnePlus's lock screen and Media player build their buttons from the notification, so they never appeared there.
- **Play uses the standard play key.** The library sent Play as a special key that OnePlus, Oppo and Vivo system controls drop. It now sends the normal play key, and Noir Player checks whether music is actually playing before deciding to play or pause.

### 📦 Installing
- **2.0.1 updates over 2.0.0 in place.** Your playlists and settings stay as they are.

## [2.0.0] - Faster everywhere, Up next and quick play

### ⚡ Faster
- **Noir Player has been rebuilt inside for speed.** Scrolling a big library is smoother, play/pause and favourites respond instantly, and only the parts of the screen that change are redrawn.
- **Your library loads once** and is shared by Music, Audio, Albums and Artists, so switching tabs is instant and artist covers appear without a wait.
- **Cover art is remembered** while you scroll, so it no longer flickers back in, and Discover covers are kept between launches.

### 🎵 Library
- **The Music tab is arranged A–Z:** songs sit under letter headings (# for titles that don't start with a letter) showing how many songs each has, with every song numbered. Play, Shuffle and tapping a song follow that order.
- **Play and Shuffle buttons** above every song list play everything shown, including search results, and show how many songs there are.
- **Fast scroll:** drag the scroll bar to move quickly through a long library. A new search starts at the top of the results.
- **A ⋮ menu on every song** with Play and Add to playlist, so you no longer need to know about long-press. Each song's length now sits next to its artist.
- If Noir Player can't read your music, the Library says so with a **Try again** button instead of loading forever.
- Songs you download in Discover **show up in the Library straight away.**

### ▶️ Player
- **Up next:** see the queue in the order it will play, shuffle included, and tap any song to jump to it.
- **Swipe the mini player** left for the next song or right for the previous one.
- Gentle **vibration feedback** on play/pause, skip and favourites.
- The little bars that mark the playing song **move only while it plays** and hold still when paused.

### 📦 Installing
- **2.0.0 updates over 1.2.5 in place.** Your playlists and settings stay as they are.

## [1.2.5] - Rounded app icon

### 🎨 Look
- **The app icon has softly rounded corners** on Android, so it sits more neatly next to your other apps.

### 📦 Installing
- **1.2.5 updates over 1.2.4 in place.** Your playlists and settings stay as they are.

## [1.2.4] - Picks up where you left off

### ⏯️ Player
- **Noir Player remembers the last song you played.** Close the app after listening and, when you open it again, the mini player shows that song paused where you stopped, ready to continue with one tap. Turn this off in Settings with **Resume last song**.
- Songs streamed from Discover aren't remembered; the app reopens on the last song from your library.

### 📦 Installing
- **1.2.4 updates over 1.2.3 in place.** Your playlists and settings stay as they are.

## [1.2.3] - Launch screen and smaller downloads

### 🚀 Launch
- **The launch screen shows the Noir Player logo on its own.** On Android 12 and newer it no longer appears inside a white square.

### 📦 Downloads
- **Smaller Android downloads.** Each release now includes APKs built for one processor type (`arm64-v8a` for most phones from the last few years, `armeabi-v7a` for older 32-bit phones, `x86_64` for emulators), plus an Android App Bundle for app stores. The universal APK is still there; pick it if you're not sure.

### 📦 Installing
- **1.2.3 updates over 1.2.2 in place.** Your playlists and settings stay as they are.

## [1.2.2] - Clearing Library search

### 🔎 Library
- **The clear (✕) button in Library search empties the search box** as well as the filter, so you can start a new search straight away.

### 📦 Installing
- **1.2.2 updates over 1.2.1 in place.** Your playlists and settings stay as they are.
- Noir Player for Android needs **Android 7.0 or newer**.

## [1.2.1] - Skip buttons and your own seek interval

### ⏯️ Player
- **Skip back and forward from the player screen.** New buttons beside previous / play / next jump back or ahead by your seek interval, and their icons show how far. Shuffle and repeat move to a row just below so everything fits comfortably, even on smaller phones.
- **Choose your seek interval.** Settings now has a **Playback** section where you pick 5, 10, 15, 30 or 60 seconds, or **Custom…** for anything from 1 to 300 seconds. The same interval is used by the player buttons, the notification and lock screen, and headset seek.

### 🔔 Notification & system media controls
- **The seek-buttons switch takes effect right away** and uses your interval, with no need to pause or skip a song first. On Android 13 and newer these buttons appear in the expanded media player, and some phones hide them.
- **Noir Player asks for notification permission once.** System surfaces such as OnePlus Live Alerts, the Samsung Now Bar and Xiaomi's island need it to show what's playing. If you say no, a short message points you to the app's settings. Whether a pop-up pill appears is up to your phone's system: OxygenOS 16, for example, shows music players as a Live Alert.
- **Clearer "Stop on application swipe" wording**, so it's plain what happens when you swipe Noir Player away from recents.

### ℹ️ About
- **About shows the app's real version**, read from the installed build (for example "Version 1.2.1 (7)").

### 📦 Installing
- **1.2.1 updates over 1.2.0 in place.** Your playlists and settings stay as they are.
- Noir Player for Android needs **Android 7.0 or newer**.

## [1.2.0] - Discover through Noir Player's server

### 🧭 Discover
- **Discover runs through Noir Player's server**, the same one Noir Player for Desktop uses. Trending tracks, search and downloads work right after you install, with nothing to set up.
- **Bring your own keys if you like.** Under **Settings → Discover** you can add your own **Last.fm**, **YouTube Data API** or **RapidAPI** key. Any service you add a key for is called directly with it; the rest keep going through Noir Player's server. Keys stay on your device, and clearing a field hands that service back to the server.

### 🎵 Now playing, everywhere
- **Cleaner song info on your system media controls.** The notification, the lock screen, the Samsung Now Bar and other system media controls show the song's title, artist and album without "<unknown>" placeholders: a song with no artist tag reads "Unknown Artist", and a missing album is simply left out.
- **Cover art from the first moment.** The song Noir Player restores when it starts shows its cover art right away, even before you press play.

### 📱 iPhone
- **An unsigned iOS build is attached** to this release as `NoirPlayer-iOS-v1.2.0-unsigned.ipa`. Sideload it with a tool such as Sideloadly or AltStore.

### ⚠️ Before you install
- **1.2.0 is signed with a new, permanent release key.** If an earlier version of Noir Player is installed, Android won't update over it, so **uninstall it first**, then install 1.2.0. Playlists and settings stored on the device aren't carried over.
- From here on, updates install over 1.2.0 normally.
- Noir Player for Android needs **Android 7.0 or newer**.

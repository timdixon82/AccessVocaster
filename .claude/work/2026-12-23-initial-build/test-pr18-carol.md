# Test report: PR 18, clear and rebuild spoken phrases (Carol)

Head 49dc824, branch clear-speech-cache. Tier 1 combined review. Verdict: rework (one small item).

## Findings

### Deletion safety: pass
- clear() in PhraseCache.swift lists only the cache folder (directory = root + SHA-256 hash of voice, rate, language, version). No untrusted input in the path.
- It skips the folder if it is a symlink or not a directory. It removes only entries ending .pcm that are regular files and not symlinks. Subfolders and other files stay. No recursion.
- Tests cover: outside file, symlink and its target, notes file, subfolder file, symlinked cache folder. 
- Race: a swap between check and delete needs same-user write access to a 0700 folder. removeItem on a link removes only the link. Acceptable.

### Rebuild runs once: pass
- clearAndRebuild refuses while `rebuilding` or `isBuilding`. The flag is cleared in end() only for the current cache. A voice or rate change resets it. Test shows a second request returns false, finish reported once, and a later rebuild is allowed.

### Menu: pass
- Item sits after Test announcement, before the separator. Disabled title carries the reason, so VoiceOver reads the reason. Tests cover order, enabled and disabled.

### Announcement route: pass (needs Tim's ears)
- Completion uses NSAccessibility announcementRequested only, posted once from the main queue. No tone or phrase is played. Same API already used in SettingsWindow.swift.

### Tones and settings file: pass by reading
- stopSound cancels playback and releases the core queue via done(). No settings write anywhere in the diff.

### Guide step: pass
- Keyboard-only, plain language, no em dashes, sits under the existing H2 as an H3.

### Missing test: fail
- AnnouncementPlayer.stopSound() has no unit test (no reference in macos/Tests). It changes the generation counter, clears current and cut, and calls done once. Add a test: stop mid-play releases the queue once, and the next announcement plays.

### Audio rules and repo hygiene
- check-swift-audio-rules.sh could not be run from the read-only worktree (it needs the worktree as working directory). A manual grep for AVAudioEngine, say, Process, NSTask and posix_spawn across the five touched source files found nothing. The lint CI job passed. No audio files in the PR file list.

## CI at review time
All pass except two still pending: Disk image (arm64) and rust.

## Only Tim's VoiceOver run can confirm
- "Spoken phrases rebuilt." is spoken once and with no sound.
- The disabled item reads its reason.
- Tones keep playing during the build.
- Speech stops when the item is pressed.

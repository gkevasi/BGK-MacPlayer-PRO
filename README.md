# Mac Player PRO

**Version:** 1.2.47  
**Platform:** macOS  
**Language:** Greek and English  
**Project status:** Community test build

Mac Player PRO is a macOS music and video player. The project provides sequential and shuffle playback, Crossfade for music, a media library window, search and filters, labels, favorites, playback history, Rank, and video playback.

## Features

- Music and video playback from folders on the Mac
- Sequential and shuffle playback
- Crossfade for music
- Separate media-list window with search and filters
- Labels and favorites
- Playback history and Rank
- Video preview and enlarged video window
- Greek and English interface and complete user manuals

## Requirements

- macOS 13 or later
- Xcode compatible with the project settings
- Apple Silicon or Intel Mac, subject to testing on the target architecture

## Build from source

1. Download or clone this repository.
2. Open `MacPlayer.xcodeproj` in Xcode.
3. Select the `MacPlayer` scheme and a macOS destination.
4. Choose **Product > Build** or press **Command-B**.

The included `BUILD-APP.command` is an optional local build helper. Code signing, notarization, distribution packaging, and installation should be configured and verified by the distributor. A successful local build does not mean the app is notarized.

## Documentation

- [Greek user manual](docs/manuals/USER-MANUAL-GR.txt)
- [English user manual](docs/manuals/USER-MANUAL-EN.txt)
- [v1.2.40 release notes, Greek and English](docs/release-notes/RELEASE-NOTES-v1.2.40-GR-EN.txt)
- [Community testing notes, Greek and English](docs/COMMUNITY-TESTING-GR-EN.txt)

## Privacy

The project archive is source code and documentation, not a copy of the user's personal media library. Application settings and library data are described in the user manuals as local to the Mac. Review the source and privacy behavior before distributing a binary build.

## Credits

- **Βασίλειος Γκέκας Κωνσταντίνου:** product idea, design, requirements, and testing.
- **ChatGPT (OpenAI):** AI-assisted development support, code analysis, and documentation.

## License

No open-source license has been selected yet. Until a license is added, do not assume permission to reuse, modify, or redistribute this source code.

## Application Screenshots

### 1. Welcome Screen
![Welcome](screenshots/01-Welcome.png)

### 2. Mini Mode
![Mini Mode](screenshots/02-Mini-Mode.png)

### 3. Extended Mode
![Extended Mode](screenshots/03-Extended-Mode.png)

### 4. Playback Preferences
![Playback Preferences](screenshots/04-Playback-Preferences.png)

### 5. Rank and History
![Rank and History](screenshots/05-Rank-History.png)

### 6. Tag Editor
![Tag Editor](screenshots/06-Tag-Editor.png)

### 7. Light Appearance
![Light Appearance](screenshots/07-Light-Appearance.png)

### 8. Delete Mode
![Delete Mode](screenshots/08-Delete-Mode.png)

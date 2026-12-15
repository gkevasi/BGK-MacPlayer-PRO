MAC PLAYER PRO v1.2.40
COMPLETE USER MANUAL

1. PURPOSE AND FEATURES
Mac Player PRO is a macOS application for playing music and video files from folders on your Mac. It provides sequential and shuffle playback, Crossfade, a separate media-list window, search and filters, labels, file-organization tools, playback history and play counts. The interface supports Greek and English.

2. FIRST LAUNCH AND ABOUT
The welcome screen shows the application icon, name and version. From this screen you can select Greek or English, open the complete manual, check for a newer release and choose Open Player.
Inside the Player, the selected-language flag icon between Appearance and Folder opens the About window. You can return to About at any time to change the language, read the complete manual or open the GitHub Releases page. Your language choice is saved in the app settings. The application always starts in Mini mode, even if Extended mode was selected during the previous session.
The update check on the welcome screen checks the latest GitHub Release. The update button in About opens the GitHub Releases page. A new version is downloaded and installed from the page that opens; the application does not silently install updates in the background.

3. SELECTING A FOLDER AND THE MEDIA LIBRARY
Choose Folder and select the folder containing your media files. The Player shows the folder name, the number of loaded files and the total size of the loaded library. The Media List is a separate window and can be used alongside the Player.
Video files are recognized as media, shown in the list with a VIDEO badge and displayed in a distinct color. Video titles use yellow in the Player's dark appearance and a darker golden yellow in its light appearance. The Media List follows its own appearance setting, so changing only the Player appearance does not change the list's video-label color.

4. PLAYBACK CONTROLS
- Previous: move to the previous file according to the current playback state.
- Play / Pause: start or temporarily pause playback.
- Stop: stop playback.
- Next (orange): move to the next file.
- Volume: adjust audio volume.
- Timeline: seek within the current file where supported.
The blue Next Track button selects the next file. In Sequence mode it follows the same navigation path as the orange Next control. In Shuffle mode it searches for a suitable random candidate without interrupting the current file. If a candidate fails its check, it is marked problematic and another candidate is tried. The search stops when a suitable file is found or candidates are exhausted. Duration metadata for the selected next file is read independently.

5. SEQUENCE, SHUFFLE AND CROSSFADE
Sequence plays files in order. Shuffle selects files in random order. Crossfade blends the end of one music track into the beginning of the next. Silence analysis applies to music files and is not run for videos. Silence indicators remain orange, visually separate from the yellow video marking.

6. VIDEO PLAYBACK
When a video is selected, an embedded VideoPlayer appears in the main window. The interface displays the VIDEO badge, file size, playback time, total duration, remaining time and timeline.
While a video is playing, the standard Player layout adapts so that next-item information and the Previous, Play/Pause, Stop and Next controls remain visible directly below the preview. The preference queue and playback history are temporarily hidden so they cannot push the controls below the visible area. The music layout remains unchanged.
The Enlarge button opens a separate video window with macOS full-screen support. It reuses the same playback session. Closing or leaving the enlarged view returns the video to the Player without starting a separate playback session.

7. MEDIA LIST
Open the Media List window. Rows show an item number, media name and Rank. The currently playing file is highlighted. Videos have a VIDEO badge and a distinct color. Selection highlighting remains separate from the video-type marking.
Use search to locate files. Folder and label filters narrow the displayed results. The list is independent from the playback controls.

8. EDIT MODE
Choose Edit in the list window. Select one file with a click, a continuous range with Shift-click, or individual files with Command-click. Edit mode displays file sizes, which can help identify duplicates. Search can filter names and filename suffixes, for example “copy”.
Available actions:
- Labels: bulk Add, Replace or Remove. Add retains existing labels and adds new ones. Replace removes the old labels and keeps only the new ones. Remove deletes the labels you enter; an empty field removes all labels.
- Rename: rename one selected file.
- Delete: choose whether to remove files only from the app's list/library or move them to the macOS Trash.
The currently playing file is protected from editing and deletion. While Edit mode is active, automatic current-item tracking and list scrolling are suspended so playback changes do not move the list while you are selecting files. Choose Done to leave Edit mode.

9. LABELS AND FAVORITES
Labels help group and search media. For MP3 files, labels are also written to a private ID3 TXXX field. The app keeps local label data for other formats as well. Files use a UUID-based identity so renaming does not discard their labels. The star beside the current music-track information adds or removes the “Favorite” label.

10. RANK AND HISTORY
Rank shows how many times a file has been played. Choose Rank / History in the Media List window to open the ranking and recent-playback view.

11. APPEARANCE AND WINDOW MODES
The Appearance button switches the Player between light and dark appearance. The Media List keeps its own appearance. Mini / Extended controls switch the Player/list layout where supported.

12. DATA STORAGE AND PRIVACY
Application settings and library data are stored locally on your Mac. The version checker contacts GitHub to check published releases. Do not include private media files or personal data when reporting a problem.

13. BUILDING FROM THE SOURCE PROJECT
This package contains the Xcode project source. Open MacPlayer.xcodeproj in Xcode on a Mac, select the appropriate run destination and Build/Run. Compilation, code signing, notarization and installation behavior must be verified in the macOS environment used by the developer/distributor. This ZIP should not by itself be considered a notarized, ready-to-install application.

14. BUG REPORTS
When reporting a problem, include the Mac Player PRO version, macOS version, Mac model (Intel or Apple Silicon), exact reproduction steps and any Xcode/application error message. Avoid attaching personal music or video files.

CREDITS
Product concept, product design, requirements and testing: Gkekas Vasileios Konstantinou.
AI-assisted software-development support, code analysis and documentation: ChatGPT (OpenAI).
Mac Player PRO combines the creator's product direction and testing with AI-assisted development. Credit for the concept, design decisions and testing belongs to the project creator.

Manual version: v1.2.40


## First launch and About panel
The first launch displays the welcome panel with language selection, the user guide and update checking. After selecting “Open Player”, subsequent launches open the Player directly. To change the language or reopen the guide, click the blue language flag icon between “Appearance” and “Folder”. The About panel has a visible “Close” button, and the update check appears above the language selector.

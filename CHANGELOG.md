# powertoys

## 1.11.0

### Minor Changes

- 5894bf9: Apps can check for updates daily or weekly at a set time and notify you of new ones. Set the schedule from the bell on the Apps page. Each update is notified once, and a check missed while the Mac was asleep or the app was closed runs when it wakes or opens.

### Patch Changes

- 758d886: Apps finds App Store updates before the App Store's own list does by checking each app's App Store page for its Mac release. Releases that need a newer macOS, or Apple silicon on an Intel Mac, are left out.
- 074b56e: Lanes keeps a display's rows when it's turned off, unplugged or slow to wake, and restores their order, stacks and widths when it returns. It also puts back windows that macOS moves while displays come and go.

## 1.10.1

### Patch Changes

- 1e56eb1: External displays' volume and brightness keys, and per-app volume, keep working after the Mac wakes from sleep, without turning Displays & Audio off and on. Keyboard and mouse features also check after wake that macOS is still passing them input, and reconnect if it isn't.

## 1.10.0

### Minor Changes

- 584f087: Clipboard history can now type an item out one key at a time with ⌘T or the Type button, for fields that block pasting. Speed and how line breaks are typed can be set on the Clipboard page; Esc stops typing.
- 750e6b8: Cleaner can now clean temporary files in /tmp and your own temporary folder, which macOS no longer clears while your Mac stays on. By default, only what hasn't been used for 3 days goes; a folder with something newer in it stays, and only its older contents go. Turn on "Clean everything, however new" to remove everything not in use. Files in use, sockets and pipes running apps use to talk to each other, and other users' files are always left alone.

### Patch Changes

- 750e6b8: Cleaner's "Xcode build data" now also empties the build folder Xcode is set to use, when you've moved it from the usual DerivedData folder. Apps built there are also removed from macOS's list of apps, so they stop piling up as extra entries in System Settings.

## 1.9.1

### Patch Changes

- dc7035d: Apps now shows the updates the App Store has found on newer versions of macOS, such as those for Keynote, Numbers and Pages, which it used to miss. If it can't read the App Store's list of updates, it checks the App Store's public listing instead of calling apps up to date.
- 3b9b99d: Closing a tab in an app like Ghostty no longer rearranges Lanes. The tab that shows next takes the closed tab's place in the row.

## 1.9.0

### Minor Changes

- ab50f8f: Lanes has two new layout settings. Turn off "Fill the display's height" to let each window keep its own height at the top of the display instead of being stretched; drag its edge to change it. Windows you stack go one below the other at their own heights when they fit. "Space between windows" leaves a gap between windows and around the edges of the display.

## 1.8.0

### Minor Changes

- 13c00ba: New Network module, off until you turn it on. Throttle the whole Mac with presets such as 3G, Edge or lossy Wi‑Fi, or your own speeds, delay and packet loss, for all traffic, DNS lookups only, chosen hosts or ports, stopping on a timer or when the app quits. Switch DNS servers, flush the DNS cache, add per-domain resolvers, turn a proxy on and off, see connection and Wi‑Fi details, run Apple's speed test, watch each app's network use, and show upload and download speed as its own menu bar item. Changes go through PowerToys' helper, which you allow once in System Settings. A throttle, and a proxy pointing at this Mac, end when PowerToys quits; DNS and other proxy settings stay.

  Awake's root helper is now that same PowerToys helper, shared by both modules. If you had Keep awake with the lid closed on, it's off after updating and Awake says why: turn it on again and allow PowerToys once more under Login Items & Extensions in System Settings. The old helper is removed from there.

### Patch Changes

- b9a88a4: Apps no longer shows updates for an up-to-date Android Studio or Claude. Android Studio and JetBrains IDEs such as IntelliJ IDEA and PyCharm are now checked against the list of releases they update from, on the channel they're on, and show their full version, such as 2026.2.2 Patch 1. Claude is checked with its own update service. Both used to be estimated from Homebrew's list, which can be ahead of what an app offers. Apps that share an update list, such as several JetBrains IDEs, download it once per check.
- 481751e: Swiping a Lanes row on the trackpad now steps it one window at a time, sliding smoothly like the mouse wheel, instead of dragging every window along with your fingers and snapping back. A short flick moves one window; keep swiping for more. The overview follows your fingers, and the coasting after you lift no longer moves the row. Switching tabs in an app with native tabs, such as Ghostty, no longer rearranges the row: the tab you switch to takes the place of the one before.

## 1.7.1

### Patch Changes

- 8e6c6d3: Lanes and Zones can't be on together any more, since each undid what the other did to a window. Turning one on turns the other off, and its page says so while the other is on. If both were on, Lanes stays on

## 1.7.0

### Minor Changes

- 87be807: Lanes shows where a window will land while you drag it along its row: an outline of its place, which follows the drag and goes away when you let go
- 1d5e9f8: Lanes shows the whole row while you scroll it with a swipe or the mouse wheel, with a picture of each window, the part on screen framed and the window the row is on picked out. Pick top, middle or bottom of the display for it, or turn it off

### Patch Changes

- 3d863eb: Lanes keeps its rows when the Mac sleeps and wakes, waiting for a display that takes a while to come back instead of starting the rows over

## 1.6.0

### Minor Changes

- 15e4676: Lanes, a new module that keeps each display's windows in one row that scrolls sideways. New windows open beside the one you're using; shortcuts move along the row, reorder and stack windows and step through widths; a swipe or the mouse wheel with keys you choose scrolls it; and turning it off puts every window back

## 1.5.0

### Minor Changes

- c81d975: Awake can keep a MacBook awake with its lid closed, through a helper you allow once in System Settings; sleep comes back when the session ends, the battery drops below 20% or the app quits

### Patch Changes

- 375dd61: With "Keep in menu bar" on, ⌘Q closes the window and leaves the app in the menu bar, like closing it; ⌥⌘Q or right-clicking the menu bar icon quits

## 1.4.2

### Patch Changes

- 33ddcf2: The menu bar icon no longer turns into a coffee cup while Awake is on. The Awake tile is highlighted while a connected display keeps the Mac awake, and tapping it, the Awake shortcut, or Stop pauses that hold until the display is unplugged
- 03a7c58: File Locksmith and Ports & Processes no longer signal a process whose ID was reused by another since it was listed

## 1.4.1

### Patch Changes

- 2b3d59f: App volume now works: macOS refused System Audio Recording even after it was allowed, because the app was missing the description macOS requires for it. If it still shows as needed after updating, turn PowerToys off and on again under System Audio Recording Only in System Settings
- fddbc45: Defaults Browser saves a new copy of a domain if its saved copy was deleted, instead of offering to restore a copy that's gone

## 1.4.0

### Minor Changes

- 8c93e85: Awake: a new "While a display is connected" switch keeps a laptop (not a desktop, whose screens are all external) awake whenever an external display is plugged in, separate from timed sessions, and lets it sleep again once the display is unplugged, even if that happened while the Mac was asleep. While it's holding the Mac awake, the menu bar icon shows the cup and Awake reads "Held by display"

### Patch Changes

- c4a8bea: Defaults Browser starts off on a fresh install
- 8d77e05: App updates: Chrome, Brave and VS Code are checked with their own update services, and apps with no other source are checked against Homebrew's public cask list, marked with an info symbol explaining where the version came from

## 1.3.0

### Minor Changes

- 9a6a975: Displays & Audio: Play together turns on several outputs at once, such as two pairs of Bluetooth headphones, as one PowerToys Multi-Output device, with a volume slider for each and one for them all in the menu bar, volume keys that change them all with Use volume keys on, and app volume working through it too
- a401786: Apps: a new module for the apps in your Applications folders. Uninstall one with its containers, settings, caches, logs, shared containers and launch agents, each with a checkbox, sorted by name, size or when it was last opened; untick the app to remove only its data and start it afresh. Everything goes to the Trash. Check for updates looks up newer versions in the App Store, apps' own Sparkle update feeds and Homebrew, without installing anything

### Patch Changes

- 89c25d9: Sidebar and Overview: modules are sorted by name within each group, and the groups now run System, Windows & input, Tools, Developer. Screen Ruler moves from Developer to Tools

## 1.2.0

### Minor Changes

- 0bce5ef: Ports & Processes: Listeners are labelled with the project they serve, the git repository they run in (worktrees by their repository), or else their working folder, in the menu bar and Settings, and can be searched by it

### Patch Changes

- 034f2f6: Menu bar: Opening Settings or clipboard history from the menu bar popup now closes the popup

## 1.1.0

### Minor Changes

- 65b7e23: Keep in menu bar when closed: Closing the window can hide the Dock icon while modules keep running in the menu bar, and right-clicking the menu bar icon shows a menu to quit

## 1.0.0

### Major Changes

- de99d1f: First stable release

## 0.1.0

### Minor Changes

- 7995b97: New Batch Rename module: Rename many files at once with find and replace or regular expressions, `{name}`, `{n}` and `{date}` (the date a photo was taken) in the new name, and case changes. A preview marks names that clash or can't be used, files can swap names, and the last rename can be undone
- f7a42a2: New Cleaner module: See CPU, memory and disk use, quit the busiest processes, and delete caches, logs, build data and unused Docker images to free space, and move data left by uninstalled apps to the Trash
- 8d71857: New Displays & Audio module: Switch speakers and microphones from the menu bar or a shortcut, mute the microphone everywhere (it stays muted when you switch mics), set each app's volume or mute it, and change external displays' brightness and speaker volume over DDC on Apple silicon, optionally with the keyboard's brightness, volume and mute keys (and F14/F15 or a volume knob), showing macOS's own indicator
- 7995b97: New File Locksmith module: See which processes are using a file, folder or disk, including a terminal whose working folder is on it, and quit or force quit them. Check as administrator to include system processes such as Spotlight, then eject the disk from the same page
- 7995b97: New Finder Extras module: Make a new file in the folder Finder is showing, copy the selected paths (in full, from ~, or quoted for Terminal), open the selected folder in Terminal, iTerm, Ghostty, Warp and other terminals, and save resized copies of selected images, each from a shortcut you assign or from a PowerToys submenu when you right-click files or empty space in Finder
- 4c83e16: First release: Zones, Clipboard, Awake, System Toggles, Hosts & Env, Ports & Processes, Launch Agents, Color Picker, Text Extractor and Defaults Browser
- 16950b6: New Keys module: Remap keys and shortcuts everywhere or in one app, or turn them off, and make Caps Lock Escape, Control or Hyper (⌃⌥⇧⌘), optionally Escape when tapped on its own
- bad4c36: New Pin & Crop module: Keep a live copy of any window floating above the others, or crop part of one into a floating live thumbnail. Double-click a pin to use the real window in its place
- 315a764: New Screen Ruler module: Freeze the screen and see the space between the nearest edges around the pointer; click to copy it, or drag over an area to copy its size, in points or pixels
- f4d12fe: New Scroll & Mouse module: Reverse scrolling for the mouse wheel and trackpad separately, smooth wheel scrolling, and Back, Forward or any keys on the middle and side buttons
- eae1611: New Window Switcher module: Switch between windows rather than apps, with previews, including minimized windows and those of hidden apps. Hold the shortcut's modifiers and tap its key to step through; let go to switch. Shows as a grid or a stack of cards, dims the screen around the selected window, and closes, minimizes, hides or quits from the keyboard

### Patch Changes

- 879e00a: Smaller downloads: The DMG now uses stronger compression, making the download about a quarter smaller

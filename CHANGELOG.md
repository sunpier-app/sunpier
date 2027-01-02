# What's new

Versions follow [semantic versioning](https://semver.org): the last number is for fixes, the middle one for new features. 1.0.0 is the first App Store version. The number in brackets inside the app is the build.

## 1.2.0

![Cameras and photos side by side on the open iPhone Duo, the histogram over a photo in the editor, and the filters of the Library with sliders](https://raw.githubusercontent.com/sunpier-app/sunpier/main/design/releases/1.2.0.png)

### Added

- Import several LUTs at once. The same file twice stays one look. ([#54](https://github.com/sunpier-app/sunpier/issues/54))
- Open a .cube file from Files, or share it to Sunpier, and it joins your looks. ([#55](https://github.com/sunpier-app/sunpier/issues/55))
- Filter the Library with sliders for ISO, aperture, shutter speed, exposure compensation and focal length, and by flash, shape (tall or wide, and ratios such as 4:3) and date, and choose as many as you like. ([#56](https://github.com/sunpier-app/sunpier/issues/56))
- A histogram over the photo while you edit. It moves with every change. Turn it on under ••• in the editor. A button beside the curve shows another one behind it. ([#58](https://github.com/sunpier-app/sunpier/issues/58))
- On the open iPhone Duo, two things at once: your cameras and their photos, the grid and a photo, or a photo and its tools. ([#59](https://github.com/sunpier-app/sunpier/issues/59))

### Fixed

- A zoomed wide photo can no longer be moved off the screen, into the empty space above and below it. ([#57](https://github.com/sunpier-app/sunpier/issues/57))

## 1.1.0

![Widgets, the button in Control Center, Show after a download, the details of a photo and soft edges](https://raw.githubusercontent.com/sunpier-app/sunpier/main/design/releases/1.1.0.png)

### Added

- A widget for the Home Screen with your last three photos and a button that connects to your camera. Tap a photo to open it. With several cameras, hold the widget and tap Edit Widget to pick one.
- A small widget too: your last photo and the button that connects.
- A button for Control Center, the Lock Screen and the Action button that opens Sunpier and connects to the camera you used last.
- The widgets and the button come with the version from Apple. The install file on GitHub doesn't have them.
- After a download, tap Show to see what you got: one photo opens by itself, several open the Library.

### Changed

- Share one photo from Apple Photos or Files to Sunpier, and it opens straight in the editor. Several photos go to the Library.
- In Apple Photos, the album with everything from the app is now called Sunpier, instead of "All downloads". The one you have gets the new name by itself and keeps its photos. You can also rename it in Photos, and Sunpier still finds it.
- When you name an album, Cancel and Create have different colors.
- Messages such as "1 photo removed" are swiped away downwards only, no longer to a side.
- The flash in a photo's details says Yes or No, instead of "Did not fire".
- The details of a photo come up with your finger, and the photo moves up with them. You can turn back halfway, and swipe to the next photo with the details open.
- Soft edges and Color edges can be moved, like Swirl: drag on the photo to choose what stays sharp. Soft edges also has a size, with a slider or by pinching.

### Fixed

- A slider pulled past its end no longer moves away from your finger.
- iOS now blocks every web request without encryption, except those to the Panasonic GX8, which can't do better.
- Holding a lens effect no longer cuts off part of its circle.
- The details of an edited photo name only the photo, and no longer the files that Photos keeps for the edit.

## 1.0.2

### Fixed

- A double tap on a lens effect hides it or shows it again every time, also when the effect was selected or let go before.
- Photos you delete from a camera's page disappear right away. When none are left, the page closes and the camera leaves the list.
- Messages such as "1 photo removed" can be swiped away by any part of them, not only by their text.
- A photo on the camera no longer stays black when you swipe back to it, or when its preview fails. The next ones load in advance again after a download.
- The loader sits in the middle of the photo.
- The message about the last download makes room for Download when you pick other photos. Before, a warning hid the button until you closed it.
- The albums at the bottom leave as soon as you let go of a photo outside of them.
- The empty Library offers your iPhone's photos in the same way as Cameras does.
- Drop photos on New album at the top of the Library to start an album with them. The albums at the bottom now only come up when the ones on top are out of reach.

### Changed

- This is Sunpier Lite, free and without Pro. The last line of Settings says so. Pro comes later: the film looks, and changing many photos at once.

## 1.0.1

### Fixed on iOS 27

- Looks and lens effects take taps again after you pull their list up. The search field is now above the list.
- A photo you add from Cameras opens fully, where it could stay an empty page.
- VoiceOver says when Edit needs Pro.

### Fixed

- In Spanish, the button for all looks is no longer cut off.

### Changed

- The editor's bottom bar uses the full width of the screen, and the chosen tool sits in a wide pill. Drag the pill to move to another tool.

## 1.0.0

**ShutterDock is now called Sunpier.** It installs next to the old app. Your photos and albums are in Apple Photos and show up by themselves. For your posts and notes, save them to a file in the old app's Library menu and open that file in the new one, then delete the old app.

### New

- Edit many photos at once: select them, tap Edit, and swipe between them. A tick decides whether a change goes to all photos or only to the one on screen. Every photo keeps its earlier edits and its own crop.
- Contact support, in Settings, opens an email to us. No GitHub account needed.
- Auto, in Adjust, balances light and color with one tap, and a slider sets how much. You can still change everything after it. With many photos, each gets its own balance.
- Eight film looks of our own, from soft negatives to hard black and white.
- Sunpier Pro, in the App Store version: the film looks and changing many photos at once. Everything else is free.
- Filter the Library by camera, lens, look, RAW or video, and combine filters.
- Open a photo from the Share menu of Files, or of Apple Photos, without making a second copy.
- Drag across photos to select many, in the Library and in a camera's gallery.
- Pinch the photos to see more or fewer in a row. They follow your fingers, and the photo between them stays there.
- Drag the scroll handle to go through a long list fast, with the day beside it.
- Hold a photo and drag it into an album, or into another app. Chosen photos go into an album together.
- Undo, after removing photos from an album or from Sunpier.
- Hold the app's icon on the Home Screen to connect to your last camera, open the Library or add photos.
- Tap an open tab again to go back to its start.
- Looks you try stay in the row until you close the editor, so you can compare them.
- An open photo in the Library has a menu to add it to an album, add a post or write a note.
- Chosen photos have the same tick as in Apple's photo picker, in the Library and in a camera's gallery.
- Search finds a lens effect by its name or its group.
- Swirl can be moved and made larger or smaller.
- In Lens, tap the chosen effect to let go of it. Your fingers then move and zoom the photo.
- You can feel it when you pick a look, turn or crop, move a favorite, select photos, or save.

- Curves cover less of the photo, and a button makes them larger.
- A post outside the known networks is named after its site, such as Behance, or whatever you type.
- Drag a message down or to a side to close it.

### Fixed

- In light mode, the Library no longer turns black for a moment when the editor opens.
- A photo let go over an album always goes into it.

- Only photos that Sunpier changed count as edited, not portraits straight from the iPhone's camera.
- The titles of Cameras and Library start large on the page, and stay on the left of the bar while scrolling.
- Albums are no longer cut off when you hold them, or hold a photo over them.
- The ticks on chosen photos are always orange.
- The first screen has a button for all brands and models, so nobody without one of the six on it gets stuck.
- Choosing your first camera fades into the list of cameras instead of pushing everything around.

## 0.5.0

The first version to download. It moves photos from a Fujifilm X30, Nikon D5300, Nikon 1 V3 or Panasonic GX8 to your iPhone over wifi, edits them, and keeps track of where you posted them. The versions below were test builds.

### New

- Curves for light, red, green and blue, drawn over the photo.
- Whites, blacks and clarity.
- Free crop: drag any edge or corner, and see the ratio while it changes.
- Undo and redo every step of an edit.
- Copy an edit and paste it onto one photo or many. Each photo keeps its own crop.
- Looks work like Lens: hold one to make it a favorite, see them all in groups, and hold and drag your favorites into your own order. Search finds a look by name. Favorite effects can be reordered too.
- "Save my edit as a look" and "Import a LUT" are together under My looks.
- The Add screen shows the camera series of each brand, with a tick on the ones that were tested.
- Photos added from the Cameras tab open right away, and so does the newest of several.
- Lights of the Lens tool stay on their place in the photo when you crop, turn or flip it, and show while you do.
- Drag anywhere to move a lens effect, also far outside the photo.
- Sliders hold for a moment at their starting value, with a light tap you can feel.
- Settings, with the app icon, access, help and privacy.
- Something is hidden in the app. Keep tapping.
- The app speaks Spanish when the iPhone does.

### Fixed

- A look now goes on top of the effects, so a black and white look also takes the color out of flares and light leaks.
- The choices in Lens, Crop and Frame look the same.
- A black frame no longer blends into the editor.
- After "Save as a copy", the viewer no longer stays on the first photo.

## 0.4.0

### New

- Lens layers: put up to ten effects on top of each other, each with its own strength, size, turn, softness and color. Double tap a layer to hide it.
- 21 lens effects, among them beams, window light, sunstar, cinema flare, halo, prism, star filter, fog, bokeh, snow and rain. Pick them from pictures of your own photo, and hold one to make it a favorite.
- The light can sit outside the photo, and two fingers move, scale and turn an effect.
- After "Save as a copy", the copy shows.
- Add photos from this iPhone, and edit, share and note them like the others. They aren't copied, and they show under the camera that took them.
- "Remove from ShutterDock" takes a photo out of the app and leaves it in Apple Photos.

### Fixed

- The photos of one camera no longer show its name twice.
- How a photo was taken shows in its details in the Library again.
- The photo you tap is the one that opens. Another one could show instead, which made a saved copy look unedited.
- The add button is in the top right corner on both screens.

## 0.3.0

The first numbered release.

### New

- Lens effects: sun rays, flare, streaks, swirl, soft edges and color edges, with a light you drag over the photo.
- A new logo, a boat at sunset, with four app icons: Orange, Light, Dark and Ocean.
- The version number, below the app icons.

### Fixed

- A photo saved as a copy shows its edit when you open it, not only in the grid.
- The editor's tools no longer darken the bottom of tall photos.

## Before 0.3.0

Test builds, without releases: connecting to the Fujifilm X30, Nikon D5300, Nikon 1 V3 and Panasonic GX8, downloading in the background, the Library with albums, the editor with looks and LUTs, sharing, posts and notes, and importing from an SD card or Files.

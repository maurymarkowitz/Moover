Moover
===

Moover is a macOS app that converts video files like movies and TV shows into a format that plays well with Apple's Home Sharing. Among its features, it:

* Uses Apple Intelligence to figure out the file called `NGE x23.mkv` means the 23rd episode of *Neon Genesis Evangelion*.
- Uses that information to look up the artwork, episode information, chapters and subtitles from various internet sites.
- Automatically fixes minor issues like converting .mkv files to .mp4.
- Lets you know graphically if anything important is missing.
- Saves it all back out in an Apple-happy QuickTime file...
- ...and even updates the filename to something a human can read, like `Neon Genesis Evangelion S01E23.m4v`.

In most cases, you simply drop your files on Moover, wait a few seconds for it to find the information, and then click the "Play" button to write it back out. It can even drop the resulting file into the TV app to make it immediately available on your home network.

## Credits

Moover is written by Maury Markowitz. The primary way to get in touch is through the project's GitHub page, where you can file an Issue (see items at the top) for bug reports or feature requests. Pull's are greatfully accepted!

Moover is a fork of the fantastic Subler program by Damiano Galassi. In essence, Moover is Subler turned upside-down; Subler normally starts in the track listing but allows you to move to the Queue, but Moover starts in the Queue and allows you to move to the track listing. This may sound like a minor change, but give them both a whirl and see what you think.

## Using Moover

The main window that appears when you open Moover shows a list of media files you dropped on the Moover application, or added through the menus or on-screen `+` button. The window is divided into two parts, the file information on the left and the program/metadata information on the right.

As each file is added, Moover examines the file to see if it contains the expected data and that it's in a format that works well in QuickTime-based players. It makes sure there is a main video track and least one audio track, and also looks for subtitles, although those are optional. It uses a color code to tell you if all is good - blue means the data is there and is already in the correct format, green indicates a minor issue that will be corrected when the file is written out, and yellow and red mean you should open it in Subler. Missing things, like subtitles, are shown in grey. If everything is blue, green, or is grey you are good to go. Loading up this data is basically instant.

Once the basic file information has been examined, Moover attempts to identify what the file actually contains. Depending on the source, this might have been encoded directly into the filename, and Moover has expanded the Subler code to more carefully examine the name and figure this out. If that fails, it then looks inside the file to see if there is any "metadata" that identifies it. Sadly, the files with dumb names almost always lack anything useful. Finally it asks Apple Intelligence to have a look, which looks in any text or other information files in the same folder. This is surprisingly accurate, but takes a few seconds, so watch the spinner to see if it's done. If none of these work, you can type it in by hand. Generally all you need is to select the type, TV or Movie, add a name, and if it's a TV show, add the season and episode numbers.

When there's enough data entered, Moover contacts the appropriate web sites to look for that video and downloads the various "metadata". This includes things like the program or episode artwork, capsule summaries, air dates and so forth. These are the items that appear in the list views in the TV app and in the Apple TV's Computers app. You don't need this data, but it makes the display much richer. A color code is used here as well; blue means the expected data already exists, green that it was found on the web, and red means the lookup failed. If if failed, you may wish to try manually changing the name and trying again. If you're stuck, try going to the web site in your browser and using their search feature, you'll often find it has a different name or additional bits that are confusing the lookup.

Once you feel you have the information you want, click the "Play" button in the upper right. Moover will apply the changes to the files and save them out with the changes you requested.

### Build and run

Moover is completely open source and you can compile and build your own copy as long as you have Xcode installed on your machine. To do so:

1. Clone the repository and include all submodules
```
git clone --recurse-submodules <repository-url>
```
2. If you already cloned without submodules and need to add the submodules manually, `cd` into the project directory and clone the dependency submodules with
```
git submodule update --init --recursive
```
3. Open `Subler.xcodeproj` in XCode
4. Build and run the project by selecting the 'Moover' scheme (`Product` -> `Scheme` -> `Moover`) and clicking the 'Run' button in Xcode’s toolbar.



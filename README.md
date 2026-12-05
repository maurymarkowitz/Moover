Moover
===

Moover is a macOS app that converts video files like movies and TV shows into a format that plays well with Apple's Home Sharing. Among its features, it:

* Uses Apple Intelligence to figure out, for instance, `NGE x23.mkv` is the 23rd episode of *Neon Genesis Evangelion*.
- Uses that information to look up the artwork, episode information, chapters and subtitles from various internet sites.
- Automatically fixes minor issues like converting .mkv files to .mp4.
- Lets you know graphically if anything important is missing.
- Saves it all back out in an Apple-happy m4v file with a useful name like `Neon Genesis Evangelion S01E23.m4v`.
- Sends it to the TV app, ready to play on all your devices.

In most cases, you simply drop supported video files or folders on the Moover icon, or drop them into the queue window. Moover scans folders, including nested folders, and adds supported videos to the queue. Wait a few seconds for it to find the information, then click the "Play" button to write the files out. It can even drop the resulting file into the TV app to make it immediately available on your home network.

## Credits

Moover was originally written by Maury Markowitz. The primary way to get in touch is through the [project's GitHub page](https://github.com/MooverApp/Moover), where you can file an [Issue](https://github.com/MooverApp/Moover/issues) for bug reports or feature requests. Pull's are greatfully accepted!

Moover is a fork of the fantastic [Subler](https://subler.org/) program by Damiano Galassi. Moover is essentially Subler turned upside-down; Subler normally starts in the track listing and allows you to move to the Queue, but Moover starts in the Queue and allows you to move to the track listing. This may sound like a minor change, but give them both a whirl and see what you think.

## Getting Moover

Moover is available from the [Releases](https://github.com/MooverApp/Moover/releases) page, or you can [click here](https://github.com/MooverApp/Moover/releases/latest) to go directly to the latest version.

When you first open Moover, Gatekeeper may block it because it has not been notarized. To allow Moover to run, first try opening it, then open **System Settings** and choose **Privacy & Security**. In the **Security** section, click **Open Anyway** next to the Moover message, confirm that you want to open it, and enter your password if prompted. This allows Moover as an exception; you do not need to turn off Gatekeeper for other apps.

## Using Moover

Complete details, with useful (??) images are available in the [Moover user manual](Documentation/Moover%20user%20manual.md). For unattended processing, see the [AppleScript guide](Documentation/AppleScript.md). But here's the TLDR version:

The main window that appears when you open Moover shows media files you dropped on the Moover icon or into the queue window, or added through **File > Open in Queue…** or the **Add Item** toolbar button. When you drop or choose a folder, Moover scans it and adds supported video files, including those in nested folders. The window is divided into two parts, the file information on the left and the program/metadata information on the right.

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
3. Open `Moo.xcodeproj` in XCode
4. Build and run the project by selecting the 'Moover' scheme (`Product` -> `Scheme` -> `Moover`) and clicking the 'Run' button in Xcode’s toolbar.



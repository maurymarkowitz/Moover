Moover
======

**Copyright © 2026 Maury Markowitz**

[![GPL license](https://img.shields.io/badge/license-GPL-brightgreen)](http://opensource.org/licenses/gpl-license)
![PRs welcome](https://img.shields.io/badge/PRs-welcome-brightgreen)

This software is released under the GNU General Public License v2 (GPL-2.0). See [LICENSE](LICENSE) for details.

Moover is a macOS app that converts video files like movies and TV shows into a format that plays well with Apple's QuickTime and Home Sharing. Among its features, it:

- Figures out`NGE x23.mkv` is the 23rd episode of *Neon Genesis Evangelion*.
- Uses that information to look up the artwork, episode information, chapters and subtitles from various internet sites.
- Lets you know if anything important is missing.
- Automatically converts compatible formats like MKV and DTS.
- Saves it all back out in an Apple-happy QuickTime file with a useful name like `Neon Genesis Evangelion S01E23.m4v`.
- Sends it to the TV app, ready to play on all your devices.

In most cases, you simply drop supported video files or folders on the Moover icon, or drop them into the queue window. Moover scans folders, including nested folders, and adds supported videos to the queue. Wait a few seconds for it to find the information, then click the "Go" button to write the files out. It can even drop the resulting file into the TV app to make it immediately available on your home network.

## Getting Moover

Moover is available from the [Releases](https://github.com/MooverApp/Moover/releases) page, or you can [click here](https://github.com/MooverApp/Moover/releases/latest) to go directly to the latest version. Download the zip file, open it, and copy the program to your Applications folder.

When you first open Moover, Gatekeeper may block it because it has not been notarized. To allow Moover to run, first try opening it, then open **System Settings** and choose **Privacy & Security**. In the **Security** section, click **Open Anyway** next to the Moover message, confirm that you want to open it, and enter your password if prompted.

## Using Moover

Complete details are available in the [Moover user manual](Documentation/Moover%20user%20manual.md). For atomatic conversions, see the [AppleScript guide](Documentation/AppleScript.md). Here's the TLDR version:

The main window that appears when you open Moover shows media files you dropped on the Moover icon or into the queue window, or using the **Add Item** toolbar button in the queue window. When you add a folder instead of a file, Moover scans it and adds all supported video files, including those in nested folders.

Moover examines the files to see if they're in a format that works well in QuickTime-based players. It makes sure there is a main video track and least one audio track. It uses a color code to tell you if all is good - blue means the data is there and is already in the correct format, green indicates a minor issue that will be corrected when the file is written out, and yellow and red mean you should open it in the Editor. You can hover the mouse over any of these icons for further information.

It then looks for optional things like cover artwork and subtitle tracks. Those columns are on the right. This are much more likely to be missing, and this is where Moover does most of its work. It tries to figure out what the show inside actually is, using a varieity of methods like reading the filename and (optionally) asking Apple Intelligence. If all of those fail, you can type in the title and select TV or Movie, and provide the season and episode number if you know it. Once it has enough information it goes out to various web sites and tries to find good matches.

There's four bits of data Moover looks for, the "metadata" which is the capsule summary and lists of actors and things like that, the cover artwork that shows up in the TV app, subtitles and chapter markers. The first two work right almost every time, there's a bunch of good sources for this and one of them has what you're looking for almost every time. Subtitles are less easy to find, because they have to be linked to a particular release, and often it can't really tell it if matches or not. Chapters would be easy, but the web sites keep disappearing. The icons here are similar to the ones for the file, but if you see a ? icon you might want to hover over it because it means there's something weird and just wants you to have a look.

Once you feel you have the information you want, click the "Go" button in the upper right. Moover will apply the changes to the files and save them out.

### Build and run

Moover is completely open source and you can compile and build your own copy as long as you have Xcode installed on your machine. To do so:

1. Clone the repository and include all submodules
```
git clone --recurse-submodules https://github.com/maurymarkowitz/Moover.git
```
2. Open `Moover.xcodeproj` in XCode
3. Build and run the project by selecting the 'Moover' scheme (`Product` -> `Scheme` -> `Moover`) and clicking the 'Run' button in Xcode’s toolbar.

## Credits

Moover was written by Maury Markowitz. The primary way to get in touch is through the [project's GitHub page](https://github.com/MooverApp/Moover), where you can file an [Issue](https://github.com/MooverApp/Moover/issues) for bug reports or feature requests. Pull's are greatfully accepted!

Moover is a fork of the fantastic [Subler](https://subler.org/) program by Damiano Galassi. Moover is essentially Subler turned upside-down; Subler normally starts in the track editor and allows you to move to the queue, but Moover starts in the queue and allows you to move to the track editor. Give them both a whirl and see which fits your needs better.

### Online services

Metadata and artwork for television shows is provided by [TheTVDB.com](https://www.thetvdb.com/) Please consider adding missing information or subscribing.
Metadata and artwork for movies is provided by [TheMovieDB.com](https://www.themoviedb.org/). This product uses the TMDb API but is not endorsed or certified by TMDb.
Subtitle search and downloads are provided by [OpenSubtitles.com](https://www.opensubtitles.com/) through the OpenSubtitles API. Use of the service and its subtitle files is subject to OpenSubtitles' terms.
Chapter information is provided by the [ChapterDB.org archive hosted by Plex](https://chapterdb.plex.tv/), using chapter data contributed by the ChapterDB community.

# Moover user manual

Moover helps prepare video files for QuickTime and the Apple TV app by identifying the contents, checking its file and media formats and other data, and updating the data when needed. It then writes a new file that has been converted to a format that is sure to play on your Apple devices, and has various nice bits like artwork and show details that it downloads from the internet.

Moover is based on [Subler](https://subler.org), which was originally aimed at more technical edits like adding and removing soundtracks, adding subtitles (thus the name), and similar tasks. Moover has these features as well, but presents these in a way that streamlines the most common tasks. In most cases you simply open the original file in Moover, it will find any missing data for you and show you what it could and could not find online, and then you press Go to write out the new file. Done!

This manual is in three parts. The first is a brief overview of the user interface and the next describes common situations and actions. The third part is a much deeper dive into how the system works internally and all of the extensive preferences. But first...
## Some jargon

Media files, short for "multimedia", contain many different sorts of data - video, soundtracks, text for subtitles, and so forth. In the lingo, what you might call "the file" is known as a "container" because it contains all of these different bits and pieces inside. In the MP4 file format, these bits and pieces are known as "atoms", and contain both the data and a flag to tell programs what sort of data it is. For instance, video data is stored in a `moov` atom, which is where Moover gets its name.

Among the various bits is a collection of "metadata", entries that are not holding data, but a description of the container as a whole. For instance, one useful bit of metadata is the movie poster artwork, which is placed in a `covr` atom (named for album covers from the early iTunes days). Other useful metadata includes the season and episode number for TV shows, which the TV app uses to sort the display and determine the next-up when you're watching a series. Other atoms include things like the year it was released, the actors, director, and so on.

Adding or removing atoms from a container, or changing their format, is known as "muxing" or "remuxing".
## The basic UI

Moover's user interface is based around a batch-processing screen known as the "queue". It shows a list of files you want to update and any data it needs or is missing. When you hit Go, the files will be saved out and then marked off as completed. 

![The Moover queue](User_manual_images/main-queue.png)

The queue display has three basic parts - some buttons at the upper right for simple operations, the main display of the queue list, and then a small status bar at the bottom. In this example, the queue contains five files, two movies and three TV shows.
In the upper left we see the buttons are lit up for "Go" (the triangle), conversion settings, and the add file button. The remove file button is greyed out because there is no file selected in the queue.

![Queue action buttons](User_manual_images/queue-action-buttons.png)
### File information

On the left of the queue list are the columns about the file and the type of data inside:

![File and track status columns](User_manual_images/file-status-columns.png)

When a file is added to the queue, Moover does a quick scan to determine the format of the container and the various media within it, and fills out these columns:

| Column | What it shows |
| --- | --- |
| **Filename** | The original file name. |
| **Con** | Container format. |
| **Vid** | Video track format. |
| **Aud** | Audio track format. |

The filename is simply the name of the file you opened. The small circles to the right of the filename are the important parts. These are color coded to indicate whether or not the media inside is ready to be played in QuickTime. The colors in these columns mean:

| Color | Meaning |
| --- | --- |
| **Blue** | The item is already in the desired state; no conversion or update is needed, eg. the file is Apple's m4v. |
| **Green** | A minor change is needed, eg. it's in MKV format and needs to be re-saved as m4v. |
| **Yellow** | Moover can continue, but the change requires rewriting or re-encoding a track or the entire file. |
| **Red** | Moover cannot read or convert the item. Read the tooltip for the specific issue. |

In the past, you would expect to see lots of yellows here, as there were a bunch of different container formats like AVI, DIVX and WMV. These have to be completely re-written into m4v format to work on Apple systems. It's most likely the case that if you come across such a file, the internal data is also in a format that won't work right. Converting these is possible, but time consuming, and best done in other tools like Handbrake. You can bring the result recoded file back to Moover when it's done.

Starting around 2010, mp4/m4v (MPEG-4) and mkv (Matroska) container formats began to dominate, and H.246 and AAC data encoding within them became almost universal. Any file newer than 2014 is highly likely to be in a format that is either immediately compatible, like MPEG-4, or easily converted, like MKV. These days you're unlikely to find anything that can't be directly converted, unless the file is pretty old.

So in this example, the last TV show is already in mp4 format so it's a blue check - good to go. The other files are all mkv, so they need to be re-written, but that's not too expensive so they're green. All of them have H.264 video inside, so they just get copied over as-is. Two of the audio columns are green, meaning there's no soundtrack in the default format, 2-channel AAC, but there is a soundtrack that can be converted to that losslessly, in this case 2-channel AC3.

All of this is automatic and doesn't need any external information. The system will show green or blue in almost every case, and clicking Go in these cases will produce playable files.

### Metadata information

On the right of the queue list are the columns about the identity of the media inside the container and its related metadata. And this is generally where things get interesting:

![Metadata columns](User_manual_images/metadata-columns.png)

The columns are:

| Column | What it shows |
| --- | --- |
| **Name** | The (hopefully) identified TV show or movie title. |
| **Type** | The media type: **TV**, **Movie**, or **Video**. Video means it wasn't properly identified. |
| **Year** | Release year, when known. |
| **Season** | TV season number. |
| **Episode** | TV episode number. |
| **Info** | Show info. Double-click to open the metadata editor. |
| **Art** | Artwork. Double-click to open the artwork picker. |
| **Subs** | Subtitles. Double-click to open the subtitles picker. |
| **Chap** | Chapter info. Double-click to open the chapter editor. |

Let's start with the name column. This is one of the more complex bits of the program, because the media inside the container may or may not be indicated by the name. For instance, the well-known 4K77 project to make a high quality version of the original 35 mm print of *Star Wars* named the resulting file `4k77_NoDNR_v1.4.qsv.mkv`. This really doesn't tell you much. However, it's inside a folder called "Star Wars Trilogy - Project 4K", which gives us a lot more to work with. Additionally, there's several text files in a subfolder which contain descriptions of the files. Moover uses all of this data to try to figure out what's inside. There's a lot more detail on this works below.

If Moover can't figure out what's inside, you'll have to add it. Click on the name and select Edit to type in what you think it is, and then select if its a Movie or TV Show. That last bit is important, because different web sites need to be called depending on the type. If it is a TV show, it also needs the Season and Episode for the web sites to work. Sometimes the automated systems will get the name but confuse other details like the episode number, and list a movie as a TV show. In these cases, you can directly edit the columns it needs. Those changes will be remembered and won't be written over when it does the fetch.

Once Moover has enough info, it begins examining the rest of the data, the four columns to the right. If you open a file that has this information inside it already, the status icons should turn blue immediately. But the reason you downloaded Moover was to add the missing items, and in most cases these icons will briefly turn into "busy spinners" as it goes out to various web sites for more details. When the lookup completes, most times the icon will turn green to tell you it found the information online, and changes the icon to a plus sign to tell you its going to add it. There are also cases where there is *some* information in the file, but not everything you asked for, and in that case the icon will be a blue plus sign.

### A note about subtitles and chapters

Subtitles and chapters both consist of a list of times and the text for that time. For instance, one entry in a subtitle file might be "43:06: Hello, McFly?!" and a typical chapter entry might be "1:53:02: End credits". These have to be moved around in time when the movie is re-cut, otherwise they won't line up with the action very well. Unfortunately, no one offers a solution for this problem. Some web sites list a version name or a runtime that might be useful, but that's often not filled out.

Moover tries its best to find the right set based on the original filename, but people often change that so it rarely works. If it fails, it also checks the time to see if there's one whose runtime matches really closely, and picks that one. But this is also listed maybe 50% of the time. Subtitles are generally more likely to work simply because there's lost of them uploaded and it often finds a good hit. Chapter info is much less available, so you should, like in the image above, expect to see a lot of grey circles.
## A typical workflow

Getting started in Moover is as simple as dropping the files on the Moover icon. If you want a more classic approach, open Moover first and then use the **Add Item** button in the toolbar, or drag the files into the queue window. You can also add or drag in folders, in which case Moover will look through all of the contents and adds  anything it can read.

After adding the files into the queue, Moover will begin identifying them using a couple of different methods (see below). Normally this is very quick, but on occasion, and assuming you have the option turned on, Moover might as Apple Intelligence to have a look. This can take up to 20 seconds to start up, but once it's up and running it can process additional files very quickly.

Once it has identified as many of the files that it can, it begins looking at the metadata. If everything asked for is available - show info, artwork, subtitles in a particular language, etc., then it's done and the blue checks will appear and you are good to go. But in most cases, it will find some information missing and go and look that up. This is generally pretty quick, almost instant for movies and maybe two seconds for TV shows.

And once that is complete, its back to you. Scan the results and see if there's anything you want to change. Want to add default chapters? Now is the time. You should also check the Edit column to see what Moover is planning on doing to each file - maybe you don't want subtitles in one of them, or you want to strip out unused audio tracks. A click on the info button shows you everything you need to know.

When you're happy with the results, press the Go button and off it goes. This can take a while, converting a two hour movie from MKV to mp4 can take a couple of minutes, for instance.
## Inner workings

Moover is an extension of Subler, which concentrates on more heavily automating the conversion process than the more manual flow in Subler. You don't need to click buttons to get show info or select which audio tracks you want, all of that is figured out internally. This section describes these systems in more detail, and the data they work on.
### Container formats

Apple's ecosystem is based on the MP4 file format, which is largely a modified version of their long-used QuickTime MOV file format with additional input from a number of other companies. The format has the disadvantage that it contains patented bits, which means it raises all sorts of issues for people writing certain types of open software. For this reason, the open source people created Matroska, better known on the 'net as MKV, which is completely open.

The difference between MP4 and MKV is minimal. Both ultimately do the same thing and contain the same sorts of information. For the types of files Moover is designed to handle, there's no features that one has the other doesn't, and there's no real difference in the resulting file performance or size. If Apple added MKV support to QuickTime, which would be very easy, then there would be one less reason to need Moover. Yet here you are.

Converting a file from MKV to MP4 is a straightforward process, and is lossless, the resulting MP4 contains all of the data found in the original MKV. It does need to re-write the entire file though, and that can take a couple of minutes. It's worth pointing out that Moover can also convert the older MOV format as well, although those are not widely seen these days.

In the past, other common container formats included AVI and WMV, but Moover does not currently support these. You can almost always convert these types of files using Handbrake, and then drop the resulting MP4 on to Moover to add the rest of the data.
### Video formats

Moover is aimed at converting media files to a format useful in the Apple ecosystem - and everything else too as MP4 support is universal. For this to work, the video data, or "track", inside the file has to be in a format QT understands. 

|  Moover Support | QuickTime Support | Notes |
| :--- | :--- | :--- |
| **H.264 / AVC** (`avc1`, `avc3`, Dolby Vision) | **Yes** (Universal) | Plays natively across all Macs without conversion, including Dolby Vision profiles. |
| **H.265 / HEVC** (`hvc1`, `hev1`, HDR10/DV) | **Yes** (Modern Macs) | Requires macOS High Sierra or later. QuickTime requires the `hvc1` tag (Subler automatically converts `hev1` to `hvc1` on save). |
| **AV1** (`av01`) | **Hardware-dependent** | Plays natively only on Macs with **M3, M4, or newer** Apple silicon chips. M1, M2, and Intel Macs cannot decode it natively. |
| **MPEG-4 Visual** (`mp4v`) | **Partial** | Standard Simple Profile streams play natively, while legacy DivX/Xvid features (like packed bitstream or GMC) may trigger a conversion prompt. |
| **MPEG-1 Video** | **Yes** | Natively supported in macOS AVFoundation without conversion. |
| **JPEG / Photo-JPEG** | **Yes** | Natively supported, typically used for cover art tracks or still-image video streams. |
| **MPEG-2 Video** | **No** | Subler can mux MPEG-2 into an MP4, but QuickTime Player will force an automatic transcode to H.264 before playing. |
| **VP8 / VP9** *(Not supported)* | **No** | Neither Subler nor QuickTime Player supports VP8/VP9 video tracks inside MP4 containers. |
| **Apple ProRes / DNxHD** *(Not supported)* | **Yes** (in `.mov`) | QuickTime plays ProRes natively inside `.mov` containers, but Subler cannot mux them into `.mp4`. |
In most cases the video inside the file will be in H.264 format and can be directly copied to the new container without any modification. Any recent Mac also supports H.265, which is increasingly common on other platforms as well. The issue in this case is that QT only plays the hvc1 format, not the hev1. What's the difference? In hvc1, details about the resolution, playback speed and so on are stored once at the beginning of the file. hev1 spreads this out repeatedly through the file, which is intended to be used on streaming systems where you might start playing from the middle. But the good news is that Moover will convert hev1 to hvc1 for you, which is why you will sometimes see green checkmarks in the video column instead of blue.
### Audio formats

| Subler Support (`MP42Foundation`) | QuickTime Player Support | Notes |
| :--- | :--- | :--- |
| **AAC / HE-AAC** (`mp4a` — Passthrough & Encode) | **Yes** (Universal) | The gold standard for MP4 and Apple devices. Subler can pass through existing AAC or encode any source audio to AAC via Apple's CoreAudio. |
| **AC3 / Dolby Digital** (`ac-3` — Passthrough & Encode) | **Yes** (Modern Macs) | Supported natively in QuickTime on macOS Sierra and later. Subler can pass it through or transcode surround sources to AC3. |
| **E-AC3 / Dolby Digital Plus** (`ec-3` — Passthrough & Encode) | **Yes** (Modern Macs) | Supported natively in QuickTime (including Dolby Atmos JOC). Subler supports both passthrough and encoding. |
| **ALAC / Apple Lossless** (`alac` — Passthrough & Encode) | **Yes** (Universal) | Natively supported across all Apple devices and QuickTime. Subler can encode lossless tracks (like FLAC or TrueHD) directly to ALAC. |
| **MP3 / MPEG-1 Layer 3** (`mp4a` / `.mp3` — Passthrough) | **Yes** (Universal) | Subler passes MP3 tracks straight into MP4, and QuickTime plays them natively without conversion. |
| **Opus** (`Opus` — Passthrough & Encode) | **Yes** (Modern Macs) | Supported natively in QuickTime on macOS High Sierra / Catalina and later. Subler supports both passthrough and encoding. |
| **FLAC** (`fLaC` — Passthrough / Decode-only) | **Partial** (Container-dependent) | QuickTime plays standalone `.flac` files, but FLAC inside `.mp4` can fail on older macOS versions. Subler usually converts FLAC to **ALAC** (lossless) or **AAC**. |
| **Linear PCM** (`lpcm` — Passthrough) | **Yes** (in `.mov` / `.wav`) | QuickTime plays LPCM natively in `.mov` or `.wav`, though standard MP4 containers prefer AAC or ALAC. |
| **DTS / DTS-HD MA** *(Decode/Convert only)* | **No** | Neither MP4 nor QuickTime natively supports DTS. Subler decodes it via FFmpeg and converts it to **AAC**, **AC3**, or **E-AC3**. |
| **Dolby TrueHD** *(Decode/Convert only)* | **No** | Not supported for passthrough in Subler or QuickTime. Subler decodes it and converts to **ALAC** (for lossless), **E-AC3**, or **AAC**. |
| **Vorbis** *(Decode/Convert only)* | **No** | Common in MKV/WebM files. Subler cannot mux Vorbis into MP4 and automatically converts it to **AAC** (or another selected codec). |

### Figuring out the contents

One of the major features in Moover is an expanded set of systems to try to figure out what the file contains from a wider variety of places. This allows it to more accurately perform lookups on the various online services.

Moover first looks inside the file for any hints in the metadata. Apple's MP4 files generally have things like the name of the show and its season and episode so those generally work perfectly. If the file contains any show or movie ID's, for services like TheMovieDB, it uses those first as they are unique. If that's missing, it will try with the name, date and season and episode if those are available.

MKV is another story. Although the format itself is perfectly capable of storing the same details, it is often hit or miss whether the files actually do have that data in them, or if it's complete. The basic logic in either case was to look for season or episode details, in which case it knows it's a TV show. If that's missing, it assumes its a movie and looks in the release date which can help the lookups.

If the metadata was missing or not detailed enough, it falls back to looking in the filename. This was the original start to the Moover project, which was a set of improvements to this part of Subler. The original filename parser looks for certain bits like "S03E10", which indicates this is a TV show for season 3 episode 10. However, this was very much a hit-or-miss process, as the number of different formats used in the wild is simply too great for any simple parser to handle.

For Moover, a modified version of the GuessIt system was added. [GuessIt project](https://github.com/guessit-io/guessit/tree/develop) was a major effort around 2010 to come up with a system that could parse just about any of the "standard" filename formats. It applies much more logic to the bits and pieces it finds. In order to develop it under Swift, a random selection of 100,000 real-world filenames was scraped from the [MagnetDB](https://magnetdb.secretlab.page) database. Magnet catalogs almost 30 million torrents and extracts the 950 million unique files inside. The GuessIt code in Moover correctly matches 80% of this set. In comparison to Subler's system, GuessIt also does things like looking at the name of the folder it's in, which is often where the actual name is encoded. For instance, in the example above, *It's a Wonderful Life* is the name of the folder, and GuessIt will figure it out even if the file was named "wonderful.mkv". In the case where both the original Subler parser and the rules parser both get reasonable data back, Moover chooses the rules based parser as it is generally more likely to be correct.

The video world seems to abhor a standard, and even the hundreds of rules in GuessIt fail from time to time. For that reason, Moover also has Apple Intelligence support. This can read not only the names of the files and folders, but also looks inside text files like the common .nfo files found in most collections (and .txt and .xml as well), and ties all of this back to the file. For instance, in the case of the 4K77 releases, there are .nfo files for 4k77 and 4k83 inside a sub-folder that contain the names of the movies inside. AI figures out the movie names from these text files. Unfortunately, in this particular case they didn't bother to add one for 4k80, so that one is up to you to add manually.

Apple Intelligence is only used as a last resort, and only if you turn on the user setting that allows it. That's because it has a long startup time, on the order of 20 seconds. Once it's up it can process multiple files rapidly, but it's often the case that if only one or two fail you may as well type in the names yourself. It can be extremely useful in the case where you have many files that didn't match, it can figure them all out in one pass.

### Info

When Moover adds a file to the queue, it examines it to see if it already has metadata like the name of the episode or the capsule summary. This is the text you see when you are in the TV app or on an Apple TV looking at the items in your collection. If there is enough data that it thinks its complete, it marks the Info column for that entry with a blue check.

This is not the common case. In most cases these details are incomplete or entirely missing. In that case, Moover looks to see if it successfully decoded the name, type, and in the case of TV, season and episode. If there's enough data, it then goes to Apple, TheMovieDB or TheTVDB to try to see if it can successfully match. If that works, it then downloads those details and marks it with a green plus. You might also see a blue plus, meaning there was some info already in the file, but Moover is adding more from another source.

You can also double-click the icon to open the viewer/editor. It's a good idea to do this even if you get a green check, as the lookups sometimes return data for some other show. In that case, you can edit the name and other values to try to tighten the search up. Whenever you make a change that might help the lookups, Moover automatically runs it again.

One bit of the process needs a bit more explanation. In some cases the file will contain enough information in the metadata to get the show name and episode details, but it doesn't contain the episode name. For instance, it can figure out that it's *The Simpsons*, but not that it's *Treehouse of Horror*. In that case you will see the Name field has only the show name, but then the episode appears after a second or two.

![Metadata editor](User_manual_images/metadata-editor.png)


## Read the queue

The left side of each row describes the source file and its tracks. The metadata side describes how Moover has identified the media and what metadata or artwork is available.

The **Name**, **Type**, **Year**, **Season**, and **Episode** fields help Moover identify the item and look up matching metadata. You can select another suggested title or edit the title directly. Season and episode are used for TV shows.

### Status colors

The colored dots summarize what Moover found and what processing will need to do. Hover over a dot for details about the input, output, and recommended action.

| Color | Meaning |
| --- | --- |
| **Blue** | The item is already in the desired state; no conversion or update is needed for that indicator. |
| **Green** | Moover can handle the needed change with a straightforward conversion or has found the requested data. |
| **Yellow** | Moover can continue, but the change requires rewriting or re-encoding a track or file. |
| **Red** | Moover cannot read or convert the item, or a metadata/artwork lookup did not find a suitable match. Read the tooltip for the specific issue. |

The **S** indicator has one special case: a **black ring** means the file has no subtitle or text track. That is okay when no subtitles are needed. A black status dot can also mean a status is not yet known; hover over it for the current explanation.

The **D** and artwork **A** indicators show whether details or artwork are already present or were found online. Blue means the file already has that data. Green means a lookup found data. Red means the lookup could not confirm a suitable result. Hover for the sources checked and the reason.

## Review and edit an item

Review the **Name** and **Type** before processing, especially when the source filename is unclear or contains a release label instead of a title. Choose **TV** or **Movie** when appropriate. For TV, verify the season and episode numbers.

Hover over the **C**, **V**, **A**, **S**, **D**, and artwork **A** indicators to see a tooltip with additional information. Use the **D** indicator to open the metadata editor, or the artwork **A** indicator to choose artwork.

A red indicator calls for review before processing. The tooltip explains whether the file could not be read, a track needs an unsupported conversion, or an online lookup failed or disagreed with the selected title or episode.


## How the lookup works

To match the file to the metadata lookup, Subler used a system that looked for a few key items in the filename. This sometimes failed and required manual overrides to get working. Moover started as a separate project that noticed more of the filename variations that were seen in the wild. While adding that code, I came across the [GuessIt project](https://github.com/guessit-io/guessit/tree/develop), which used an entirely different way of applying these rules, and also had a much wider set of them. Moover implemented all of these patterns as well.

But even GuessIt failed in a lot of real-world cases, due largely to the laziness of the person making the original files (me). Files with names like "4k77" or "nge 2" simply don't have enough information in them. Annoyingly, another one of those lazy naming systems is Apple's iTunes Store, which doesn't include the season and episode numbers in a way that's easily readable.

To handle these harder cases, a new parser using Apple Intelligence was added. This looks not only at the filename, but also the name of the enclosing folder, any text files in the folder, and other hints. It figured out that "4k77" was the reprint of *Star Wars*, and that "nge 2" was a burn of my *Neon Genesis Evangelion* DVD collection. Using AI greatly increases the number of files that will match, with the downside that it has a long startup time so when it does have to call this code you get to watch the spinner.

No matter how good these parsers are, at some point it's going to fail. When it does, double-click on the Name and type it in, and select the Type, TV or Movie. If it's a TV show, add the season and episode (season can be blank if there's only one). Once enough information is available, it will go and look it up. Manually typed in values override the automated entries, so if you get the name exactly as it is on the websites, it works every time.

## AppleScript automation

Use the queue commands for unattended processing. See the [AppleScript guide](AppleScript.md) for examples, status values, completion counts, and the separate document-editing commands.

### Custom metadata and sets

In the metadata editor, use the add-field menu to select release fields such as Edition, Release Group, Encoding Settings or Streaming Provider. Choose **Custom Field…** to enter another field name and namespace; Moover defaults to `com.moover`. Adding the same key through this dialog adds another value. Existing text values can be edited independently. Binary values and source snapshots are preserved and shown read-only. The original OpenSubtitles hash is protected and read-only.

Use **Save Set…** to reuse the current fields, or create/edit a metadata set under **Settings → Sets**. Custom fields are included in saved sets and obey the set's keep/replace annotations setting. Click **Done** to save settings edits. File hashes and importer snapshots are excluded from reusable sets so they are not copied to a different file.


QuickTime creation timestamps appear separately as **Creation Date**; they do not become release dates. Unsupported source metadata is retained in read-only source snapshots when the file fits the supported reader limits. These snapshots preserve original bytes for future use in Moover; other applications do not automatically interpret them as native QuickTime fields. Source snapshots are excluded from reusable sets and removed by Clear Metadata.

![Artwork editor](User_manual_images/artwork-editor.png)

![Subtitles editor](User_manual_images/subtitles-editor.png)

![Chapters editor](User_manual_images/chapters-editor.png)

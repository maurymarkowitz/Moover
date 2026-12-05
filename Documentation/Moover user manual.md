# Moover User Manual

Moover helps prepare video files for the Apple TV app by identifying the contents, checking its metadata and tracks, and updating the file when needed. The result is a new file that has been converted to a format that is sure to play on your Apple devices, and has various nice bits like artwork and show details that it downloads from the internet.

Moover is based on Subler, which is aimed at more technical edits like adding and removing soundtracks, adding subtitles, and similar tasks. Moover has these features as well, but presents these in a way that streamlines the most common tasks. In most cases you simply open the original file in Moover, it will find any missing data for you and show you what it could and could not find online, and then you press Go to write out the new file. Done!

All of this functionality is based on being able to determine what the video file contains, the movie or TV show for instance. Moover uses a variety of new ways to figure out what's inside and having this extra logic means the majority of files will be correctly identified.
## Some jargon

Media files, short for "multimedia", contain many different sorts of data - video, soundtracks, text for subtitles, and so forth. In the lingo, what you might call "the file" is known as a "container" because it contains all of these different bits and pieces inside. Those bits and pieces are known as "atoms", and contain both the data and a flag to tell programs what sort of data it is. For instance, video data is stored in a `moov` atom, which is where Moover gets its name.

Among the various bits is a collection of "metadata", data that is not holding media, but a description of the container as a whole. A useful bit of metadata is poster artwork, which is placed in a `covr` atom (named for album covers from the early iTunes days). Other useful metadata includes the season and episode number for TV shows, which the TV app uses to sort and determine the next-up when you're watching a series. Other atoms include things like the year it was released, the actors, director, and so on.

Adding or removing atoms from a container, or changing their format, is sometimes known as "remuxing".
## The basic UI

Moover's user interface is based around a batch-processing screen known as the "queue". It shows a list of files you want to update and any data it needs or is missing. When you hit Go, the files will be saved out in turn and then marked off as completed.

The queue display has three basic parts - some buttons at the upper right for simple operations, the main display of the queue list, and then a small status bar at the bottom.
### File information

On the left of the queue list are the columns about the file and the type of data inside. When a file is added to the queue, Moover does a quick scan to determine the format of the container and the various media within it, and fills out these columns:

| Column | What it shows |
| --- | --- |
| **Filename** | The original file name. |
| **C** | Container format. |
| **V** | Video track format. |
| **A** | Audio track format. |
| **S** | Subtitle and text track format. |
The filename is simply the name of the file you opened. The small circles to the right of the filename are the important parts. These are color coded to indicate whether or not the media inside is ready to be played in QuickTime. The colors in these columns mean:

| Color | Meaning |
| --- | --- |
| **Blue** | The item is already in the desired state; no conversion or update is needed, eg. the file is Apple's m4v. |
| **Green** | A minor change is needed, eg. it's in MKV format and needs to be re-saved as m4v. |
| **Yellow** | Moover can continue, but the change requires rewriting or re-encoding a track or the entire file. |
| **Red** | Moover cannot read or convert the item. Read the tooltip for the specific issue. |
In the past, you would expect to see lots of yellows here, as there were a bunch of different container formats like AVI, DIVX and WMV. These have to be completely re-written into m4v format to work on Apple systems. It's most likely the case that if you come across such a file, the internal data is also in a format that won't work right. Converting these is possible, but time consuming.

Starting around 2010, MPEG-4 and MKV (Matroska) container formats began to dominate, and H.246 and AAC data encoding within them became almost universal. Any file newer than 2015 at the latest is highly likely to be in a format that is either immediately compatible, like MPEG-4, or easily converted, like MKV. These days it's unlikely to find anything that can't be easily converted, unless the file is pretty old.
### Metadata information

On the right of the queue list are the columns about the identity of the media inside the container and its related metadata. For instance, the Name column is the "proper name" for the TV show or movie, regardless of what the filename says. The columns are:

| Column | What it shows |
| --- | --- |
| **Lookup status** | Whether Moover is waiting, identifying the filename, searching online, finished, or needs your review. |
| **Name** | The identified TV show or movie title. |
| **Type** | The media type: **TV**, **Movie**, or **Video**. Video means it wasn't properly identified. |
| **Year** | Release year, when known. |
| **Season** | TV season number. |
| **Episode** | TV episode number. |
| **D** | Metadata details status. Double-click this indicator to open the metadata editor. |
| **A** | Artwork status. Double-click this indicator to open the artwork chooser. |
In order to find the right metadata on the 'net, Moover needs to have a correct name, and if it's a TV show, the season and episode - the season is optional if there's only one like a miniseries. If you open a file that has this metadata inside it already, this should immediately appear and the D and A indicators should be blue. But this is rarley the case, after all, that's why you downloaded Moover. In most cases, Moover has to attempt to ID the video. The narrow status column to the left of the metadata fields shows filename and online lookup progress:

- **Magnifying glass** — waiting to be checked.
- **Spinning indicator** — identifying the filename or downloading metadata.
- **Green checkmark** — lookup completed successfully.
- **Orange question mark** — no suitable match was found; review the title and details and try again.

## How the lookup works

To match the file to the metadata lookup, Subler used a system that looked for a few key items in the filename. This sometimes failed and required manual overrides to get working. Moover started as a separate project that noticed more of the filename variations that were seen in the wild. While adding that code, I came across the [GuessIt project](https://github.com/guessit-io/guessit/tree/develop), which used an entirely different way of applying these rules, and also had a much wider set of them. Moover implemented all of these patterns as well.

But even GuessIt failed in a lot of real-world cases, due largely to the laziness of the person making the original files (me). Files with names like "4k77" or "nge 2" simply don't have enough information in them. Annoyingly, another one of those lazy naming systems is Apple's iTunes Store, which doesn't include the season and episode numbers in a way that's easily readable.

To handle these harder cases, a new parser using Apple Intelligence was added. This looks not only at the filename, but also the name of the enclosing folder, any text files in the folder, and other hints. It figured out that "4k77" was the reprint of *Star Wars*, and that "nge 2" was a burn of my *Neon Genesis Evangelion* DVD collection. Using AI greatly increases the number of files that will match, with the downside that it has a long startup time so when it does have to call this code you get to watch the spinner.

No matter how good these parsers are, at some point it's going to fail. When it does, double-click on the Name and type it in, and select the Type, TV or Movie. If it's a TV show, add the season and episode (season can be blank if there's only one). Once enough information is available, it will go and look it up. Manually typed in values override the automated entries, so if you get the name exactly as it is on the websites, it works every time.
## A typical workflow

Getting started in Moover is as simple as dropping the files on the Moover icon. If you want a more classic approach, open Moover first and then use the **Add Item** in the toolbar, or drag the files into the window.

As each file is added
## Doing the lookups

If you're going to add metadata to a video, its important you fetch it for the right video.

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

## AppleScript automation

Use the queue commands for unattended processing. See the [AppleScript guide](AppleScript.md) for examples, status values, completion counts, and the separate document-editing commands.

## Resources

Images used in this manual belong in the `Resources` folder beside this document. Use descriptive filenames and refer to them with relative Markdown paths, for example:

```markdown
![The queue window](Resources/queue-window.png)
```

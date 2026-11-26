# Moover User Manual

Moover helps prepare video files for the Apple TV app by identifying the contents, checking its metadata and tracks, and converting the file when needed. The result is a new file that has been converted to a format that is sure to play on your Apple devices, and has various nice bits like artwork and show details that it downloads from the internet.

Moover is based on Subler, which is aimed at more technical edits like adding and remove soundtracks or subtitles. The difference is that Moover presents these functions differently in order to streamline common conversions. In most cases you simply open the original file in Moover, it will find any missing data for you and show you what it could and could not find online, and then you press Go to write out the new file.

All of this functionality is based on being able to determine what the video file contains, the movie or TV show for instance. This is an area of major improvement in Moover, which uses a variety of ways to figure out what's inside. This includes using Apple Intelligence which does a really great job even when its given very little to go on. Having this extra logic means the vast majority of files will be correctly identified.

## Some jargon

Media files, short for "multimedia", contain many different sorts of data, video, sound, text for subtitles, and so forth. In the lingo, what you might call "the file" is known as a "container" because it has all of these different bits and pieces inside. Those bits and pieces are known as "atoms", and contain both the data and a flag to tell programs what sort of data is inside. For instance, video data is stored using a moov atom, which is where Moover gets its name.

Among the pieces is a collection of "metadata", data that is not holding the media itself, but a description of the media. Perhaps the most useful metadata is cover artwork, which is placed in a covr atom. Other useful metadata includes the season and episode number for TV shows, which the TV app uses to sort and determine the next-up when you're watching a series, and things like the actors, director, and so on. Putting this metadata into your files is Moover's primary purpose.

## Add files to the queue

Open Moover, then drag video files into the queue or choose **Add Item** in the toolbar. Opening files with Moover adds them to the queue. The queue is the main workspace: each row represents one file.

Use **Start** to process the queue. While Moover is working, the button changes to **Stop**. Use **Settings** to show or hide the queue options. You can add more files while reviewing the queue.

## Read the queue

The left side of each row describes the source file and its tracks. The metadata side describes how Moover has identified the media and what metadata or artwork is available.

| Column | What it shows |
| --- | --- |
| **Filename** | The source file's name. |
| **C** | Container readiness, such as MP4 or QuickTime. |
| **V** | Video track readiness. |
| **A** | Audio track readiness. |
| **S** | Subtitle and text track readiness. |
| **Lookup status** | Whether Moover is waiting, identifying the filename, searching online, finished, or needs your review. |
| **Name** | The identified TV show or movie title. Choose a suggested match or edit the title. |
| **Type** | The media type: **TV**, **Movie**, or **Video**. Video means no TV or Movie type has been selected. |
| **Year** | Release year, when known. |
| **Season** | TV season number. |
| **Episode** | TV episode number. |
| **D** | Metadata details status. Double-click this indicator to open the metadata editor. |
| **A** | Artwork status. Double-click this indicator to open the artwork chooser. |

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

### Lookup status icon

The narrow status column beside the metadata fields shows filename and online lookup progress:

- **Magnifying glass** — waiting to be checked.
- **Spinning indicator** — identifying the filename or downloading metadata.
- **Green checkmark** — lookup completed successfully.
- **Orange question mark** — no suitable match was found; review the title and details.

## Review and edit an item

Review the **Name** and **Type** before processing, especially when the source filename is unclear or contains a release label instead of a title. Choose **TV** or **Movie** when appropriate. For TV, verify the season and episode numbers.

Hover over the **C**, **V**, **A**, **S**, **D**, and artwork **A** indicators to see a tooltip with additional information. Use the **D** indicator to open the metadata editor, or the artwork **A** indicator to choose artwork.

A red indicator calls for review before processing. The tooltip explains whether the file could not be read, a track needs an unsupported conversion, or an online lookup failed or disagreed with the selected title or episode.

## Resources

Images used in this manual belong in the `Resources` folder beside this document. Use descriptive filenames and refer to them with relative Markdown paths, for example:

```markdown
![The queue window](Resources/queue-window.png)
```

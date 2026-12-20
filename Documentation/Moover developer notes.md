
# Moover developer notes

Moover started as a minor effort to develop a more robust version of Subler's filename parser. The original code did not support a number of common styles I was finding in real-world filenames, like roman numerals and a huge variety of ways to represent TV show information. Using a Swift Playground I started developing a series of updated regex patterns to deal with these. I also noticed the Subler implemented the parsing by creating a Perl script and then running it externally in the shell, which struck me as odd, so I re-wrote that to use Swift's built-in regex processing instead.

And then I got busy at work and forgot all about it.

Three years later I burned a copy of my Hitchhiker's Guide DVDs that had been in the basement for a decade. After Handbraking them I ran them through Subler and remembered all the issues I had encountered back then. So I started fixing them. And that other thing... oh, and this thing that always bugged me... Soon enough I had made so many changes that there was no way they could be merged back into the Subler code, and I was only getting started.

And so Moover was born.
## The basic concept

Moover is ultimately a re-skinning of the Subler system, which makes it "queue first" instead of "editor first".

In Subler, the UI is geared around the editor window, which allows you to perform track-level actions. You can use the editor to fetch information about the video, add or remove subtitle languages, and so forth. It also includes a separate Queue window which semi-automates these actions across multiple files. So instead of opening each file and adding metadata, in the queue you can add all of the files and then click Go and all of them will be written out at once.

In my personal use, I found the queue was much more aligned with what I actually wanted to do in the majority of cases. I wanted to add show info, cover artwork and English subtitles. The problem was that where was often a couple of things you needed to override and you could only do that in the editor, not the queue. The queue also lacked information about whether or not the data you were looking for was available and was going to work when you pushed the Go button.

So Moover attempts to address these issues. It makes the queue display much more feature-rich so you can tell at a glance what is good to go and what you need to look at. And although it is centered on the queue, it also modifies the way the entries in the queue work so they can be easily passed back and forth between the queue and the editor window and accumulate the changes made in either. Many architechtural changes and additional features were needed to make this work smoothly, and these will be described in the following sections.
## Using MP42File vs QueueActions

The largest internal change between Subler and Moover is the way that the data in the queue is handled.

In Subler, the original editor windows are backed by a document object known as MP42File. When you make edits in the editor, they make changes to this object. This gives you change tracking, undo, and so forth. When you save out, it blends together the changes you made into the original data.

The queue works on an entirely different basis. It stores basic information for each row like the filename and such, along with a series of QueueActions that it will apply when you hit the Go button. The original object is not directly edited like it is in the editor, instead the system gathers up the additional information you request into other objects, and then applies the Actions to blend some or all of that new data into the file. So it looks up artwork when you add the file, but it only adds it when you Go. That means you can't do direct edits on the underlying file on the queue. So for instance, if you want to remove one soundtrack, you have to move to the editor.

In Mover, the queue has been refactored to make the MP42File more accessable. Although in many workflows there's no change, you simply apply the QueueActions to the file as before, now there is also a direct link between the queue item and the file, so you can also make row-by-row edits. For instance, if you wanted to remove a single soundtrack from the file, that could only be done in the editor, but now you can do that in the queue as well. The QueueActions still fire when you hit Go, but now they are working on the file that you may have made edits to, and it figures out which you made so it doesn't overwrite them. It's basically blending the two systems together.

It also means you can move between the two editors - you can open the file in the queue, move to the editor and remove a subtitle track (for instance), and then save and go back to the queue. This should all be seamless, and let me know if it isn't.
## Name parsing

There are a bewildering array of ways people name their files and we often need to read these in order to figure out what the file contains. Moover started as experiments with additions to the original regex system, and had made some progress when I stopped. When I picked it up again Subler had improved its logic and my changes were no longer as useful, but I was still finding that most of my files wouldn't parse correctly. I really wanted crack it once and for all, but the ad-hoc collection of files I was using for testing was really not enough. So I went looking for some sort of sample that I could use to develop a more robust parser. And that led me to two projects:
### MagnetDB

[MagnetDB](https://magnetdb.secretlab.page/) is a collection effort run by the University of Oklahoma. It catalogs approximately 30 million torrents and collects filenames from them. It then cross-indexes them to find the 950 million unique files in them, and then matches those it can, the movies and TV shows, with their entry on IMDB. The database can be downloaded from their page. I used a script to extract a random selection of 10,000 and 100,000 media files to match against.

The database is a goldmine for this sort of development. For instance, I found that the well-known re-cut of the original \*Star Wars\* movie is named "4k77_NoDNR_v1.4.qsv.mkv". Thanks for that one, whomever is to blame! There was no way a filename parser, no matter how sophisticated, is going to figure that out. I did run both the Subler and my own regex against the complete collection, and that gave me a baseline - no point in adding new patterns if they don't beat these numbers.

But while looking for this data, I also came across...
### GuessIt

[GuessIt](https://github.com/guessit-io/guessit) is a Python library that uses a selection of regex patterns to find various bits of data in the filename, but much more importantly, has a rules engine to rank them. So instead of stopping once one of the patterns matches, it checks them all and then ranks the result to pick the best one. This makes it *much* smarter about the patterns of data in the line, so, for instance, it doesn't confuse a 264 in the name of the movie with the x264 that was added to the name to indicate the type of media, or the x24 that someone else used to indicate episode 24. Its been around for a while, so I have no idea why I didn't find it the first time I started playing with the code.

I ported the rules engine from Python to Swift and then began porting the rules over in batches, comparing the results to the ones the Subler system returned on the 100,000 file database. After a few hours, the system hit 80% correct matches, at which point I stopped because the additional rules were applying to fewer and fewer files (it took dozens of changes to go from 78 to 80%). This was also well in advance of the Subler engine, or my own attempts to improve on it (which it didn't) so I stopped adding rules at that point. At some point I'll add the rest, but for now it's more than good enough.

One of the major reasons GuessIt is able to get many more files correct is that it not only looks at the file itself, but the surrounding folders. It's often the case that the files have odd names, or use the episode title, while the folder name it's inside of has the text you're actually looking for. For instance, the TV app places an episode of a show inside a folder with the show name, then inside that is a Season 1 folder, and inside the episode files with a number and an name, like "01 Pilot.m4v". GuessIt looks at all of this, and in a lot of cases it's able to ID the file when a regex on the filename would fail.

In my acid test case, the 4k77 release is inside a folder called "Star Wars Trilogy - Project 4K". Now in *this* case, even GuessIt doesn't get us there. Even if it could figure out to strip off the "Project 4K", that leaves "Star Wars Trilogy" on the folder and "4k77" on the file, which really doesn't help.

But there is something that *can* figure that out...
### Adding Apple Intelligence

I did some digging online and found that it is almost trivially easy to hand this sort of data to Apple Intelligence. So I gave it the instructions that it was "an expert in determining the name of the movie or tv show episode from the filename and surrounding files", passed in the filename and path and a list of "interesting" files, and asked it for ranked results.
And this works *very well indeed.* It not only looks at the filename and surrounding folder names, but it also looks inside any local files like the .nfo that you often find packed in with the media. For instance, in the 4k77 case there was a folder that had two files improbably named "05-Star.Wars.4K77.2160p.UHD.No-DNR.35mm.x265-v1.4.nfo" and "Return.of.the.Jedi.4K83.2160p.35mm.x265.10bit.SDR.v2.0-SMPTE.nfo". Based on the content of these files, it was able to figure out that 4k77 was Star Wars and 4k83 was Return of the Jedi. Presto! Only The Empire Strikes Back failed, and that's not AI's fault, they left that .nfo file out of the folder.

The only downside I found was that there is significant setup overhead. Even on my fast machine it takes about 10 seconds to start it up. After that it's fast, so you can parse a bunch of files in a couple of seconds, but that demands you arrange your code so it can parse the results apart again from the batch result. So in Moover, AI is only used if none of the other methods returned a "high confidence" match, and even then, only if the user has it turned on in their preferences.

I should point out this is entirely on-machine and uses only local data and inference. It's based on Apple's default language library and doesn't go to the web for anything. I suspect the results could be further improved if I allowed it to check on IMDB to see if it's guesses are known there, but for now the success rate is good enough for me. The only oddity I noticed is that it would change run-to-run, for instance sometimes it returned "Star Wars" with a date of 2019 (which is the release date for that version) and sometimes "Star Wars 4k77" and no date. I found that you can solve this one simply by setting the temperature to 0.0, which tells it not to guess and always return the top-ranked result.

And that's where Moover is today. It calls both the latest Subler ruleset (using Swift's regex parser though, not using Perl) and my GuessIt port, and then ranks the results and picks the best one. If neither returns anything useful, it calls AI, if you let it, and that mostly works. Since then I have found only one file where I had to type in the name.
## Metadata and artwork

Subler includes a system that can look up metadata like show info and artwork on Apple, iTunes Store, TheMovieDB and TheTVDB. Which one it uses depends on the type of file and what bits of data are already inside it.

First it looks at any metadata inside the file. This is solid information when it is present. It first looks for a name, the TV type flag, season and episode. If all of those are present it has to be a TV show, so does a lookup on TheTVDB. If any are missing and the type is TV, it doesn't do the lookup at all. It then looks if it has the name, movie type flag and release date, and looks on TheMovieDB instead. Curiously, it does look up various ID codes, like TVDB, when it opens the file, but it doesn't use them for the lookups even though these are unique.

If neither of those match, it tries again with the filename parser. In this case it considers it to be a TV show if it contains anything that looks like an episode. This leads to many false matches, because real-world filenames are filled with things that look like an episode - like the 4k77 which it thinks is episode 77 of Star Wars, and would then try to look on TheTVDB and fail.

In Moover, the addition of the newer filename parsing helps a *lot*. You'll get the right hit on the websites almost every time. When it does get a hit, it has additional logic that compares what came back from the web site. This often catches issues like when the movie has been re-released or there are several movies with the same name. If the original metadata and filename parsing found a release date or year, and the data coming back is different, it indicates this in the display with a ? asking the user to have a look. If the hit is considered high-confidence, it also pulls any missing data back into the fields. For instance, it adds the episode name to the Name field, which offers a super-easy way to ensure you got what you asked for.

Artwork works in a different fashion. In this case, it asks all four services for a list of artwork, and then sorts the results and presents them in the editor. The first one that matches the user's preferences, if any, is automatically selected. Moover didn't change this logic, it worked perfectly as-as, but the improved name parsing helps here too.
## Subtitles

The original purpose of Subler, and the origin of its name, is its ability to edit subtitle tracks. Moover extends the original system with a more powerful language picker and online lookup.

The subtitle editor now consists of two halves, a preference screen where you select your desired languages, and a similar picker in each file. When a file is added to the queue, the system adds any languages it inside indicates whether or not it is one you have chosen with a check mark. So for instance if you have selected English, and it finds English and French in the file, it will show both languages in the queue entry but English will be checked and French will not.

If any languages are selected in preferences but not found in the file, it then examines the folder and subfolders for any suitable subtitle files. It's quite common for there to be a separate sub-folder called "Subs" or something like that, and it contains a whole bunch of la, normally .SRTs but also other formats. If it finds one that is useful, it will add it to the list, check it, and show that it's going to be added with a plus sign.

If the selected language is not found in the files, it next looks for video subtitles inside the file, known as "VobSubs". If the language is found there, it uses an OCR to convert it to text and adds it.

If a user's chosen language preference isn't found in those locations, it then performs a lookup on one of several online services. Due to licensing issues, currently that's limited to OpenSubtitles. Support was added for Wysie, but they require each user to have their own key and that key has to be stored in the Keychain. OpenSubtitles uses a single program-wide key instead of user keys, and you can distribute that in the program. Support for Wysie and other systems will follow post-1.0.

Now here is the problem with subtitles... Since the text has to line up with the action in the show, even minor changes to the timing of the file can render the subtitles useless. This is rarely a problem for subtitles found inside the file or in a sidecar, but it is very often a problem when you find them online. Even minor changes to the container format or encoding can cause problems. So on OpenSubtitles, you often fine many subtitle files for each "release", which is generally tied to the original name of the file it came from. If someone changes the filename, boom, you can't find it any more.

To help deal with these problems, OpenSubtitles added a "hash" to identify files without using the filename. It's based on the first and last 64kb of the file, so it's quick to calculate even on large files. The hash value is uploaded with new subtitles so it can be found again even if you change the name of the file. Moover has added code to calculate these hashes, so initial lookups always add them, although it appears they rarely work. It also has some code to save these into new metadata atoms, ORIGINAL\_FILENAME and ORIGINAL\_HASH, so if it does work you can use it again even after Moover has re-written the file and changed the name.

So for now, the online support is largely experimental. It will definitely need tweeking, and maybe it will also need some sort of picker when there's a couple of possible hits. But for 1.0 the goal is to get it out there and see how it goes.
## Chapters

Subler has features to allow you to make default chapters and give them standard names. Moover extends the system with several new features and online lookup.

When a file is added to the queue, Moover looks for chapter information inside. If it's there, you can edit it it in the chapter editor. It also applies the original Subler prefs to delete existing chapters, insert default ones, and rename them if they are found.

On top of this, Moover also looks up chapters online. This is not as useful as it might seem, for two reasons.

One is that chapters have the same issue as subtitles when it comes to timing. If you find chapters online but its for some other version of the video, you might forward to the next chapter and find yourself in the middle of a scene. Moover examines the online results and ranks them by play time trying to find a useful hit. Unfortunately the sources don't always report the runtime, it's there maybe 35% of the time. Other times you can sort of guess by the time on the last chapter, but that;s really hit-and-miss. Bad chapters are generaly worse that default ones in these cases, so Moover will reject anything that more than a few seconds off. Improvements to this logic are an open task.

But that doesn't mean the online chapters are not useful even if they don't match perfectly. In the case where Moover finds chapters online but also inside the original file, it looks to see if the ones inside the file are "generic", like Chapter 1, Chapter 2 etc, or if the names are missing entirely. If that case, it looks to see if the number of chapters is the same. If so, it assumes the names found online are correct, and keeps the original times but changes just the names. When it works, it works great!

The other problem with chapters is that there the online availability is poor at this time. There used to be ChapterDB.org, which worked like TMDB and TVDB, but they went offline some time ago. Plex has a read-only version online, but it stops at 2020 and isn't accepting new entries. Moover does support this, but it isn't useful for anything recent. There is a new ChapterDB.net, but it's pretty new and the licensing arrangements have not been worked out yet, so it is not currently supported.

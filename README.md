# Speakeasy

A dark, distraction-free writing window you can type in or talk to. Speech is turned into text by
Whisper (large-v3-turbo) running entirely on your Mac. Your voice and your writing are not sent
anywhere, unless you turn on backups to a folder you choose, such as Google Drive.

Needs a Mac with Apple silicon (M1 or later) and macOS 14 (Sonoma) or later.

## Installing

Open Terminal (it's in Applications, in the Utilities folder), paste this line, and press Return:

    curl -fsSL https://raw.githubusercontent.com/poolej/speakeasy/main/get.sh | bash

It downloads about 2 GB, including the Whisper speech model, so it takes a while. If the Mac
doesn't have Apple's command line tools yet, a window opens asking to install them: click
Install, and the rest carries on by itself when they're done.

When it finishes, Speakeasy opens and starts listening. The first time, macOS asks to use the
microphone and to use the Documents folder: allow both. To keep it in the Dock, right-click its Dock icon, then Options, then
Keep in Dock.

Speakeasy's program goes in a Speakeasy folder in your home folder. Your writing is kept
separately, in the Speakeasy folder in Documents (Documents/Speakeasy). Writing from older
versions, which kept it in a drafts folder inside the program's folder, moves there by itself.

## Updating

Paste the same line into Terminal again. It quits Speakeasy if it's open (quitting saves first),
updates it, and never touches your writing.

## Using it

Click the app in the Dock. It starts the speech server, which takes a few seconds, and stops it
when you quit. Quitting or closing the window saves first.

- Speakeasy starts listening as soon as it opens. Command-L stops and starts it again. A red dot in the top right means it's listening.
- Grey text is Whisper's working guess; it turns solid when you pause.
- "Um" and "uh" are left out, and pauses don't turn into "...". Everything else is written as you say it.
- Words go in where the cursor is. Click somewhere else while it's listening and it carries on there;
  anything you'd already said stays in the old place.
- Everything else is in the menu bar: File has New Document (⌘N), List Documents… (⌘O), Save Version (⌘S), Save As… (⇧⌘S) and Earlier Versions…,
  Edit has Copy All (⌥⌘C), View has Full Screen, Speech has listening, the microphone to use
  and read back, and Help
  has the list of voice commands. Short notes ("opened Panda", "saved") show at the bottom for
  a moment.

Documents: each one is a plain text file in Documents/Speakeasy. Use File > List Documents… (⌘O) to
open, start, rename or close one. File > Save As… (⇧⌘S) copies the open one to a new name and carries
on in the copy. You can also say these, each as a sentence on its own with a pause
after it. Like every command, they start with "Check":

- "Check, list documents" (or "Check, open document") shows the list; then say a name or click
  one, or say "cancel".
- "Check, open document Panda" opens Panda.
- "Check, new document" starts a new one called document_01 (then document_02, and so on).
  "Check, new document Salamander" names it Salamander.
- "Check, close document" saves and closes the one that's open.

## Voice commands

Say "Check" and a command, as a sentence of its own: "Check, comma." "Check, new paragraph." It also
works at the end of a sentence ("...and that was that. Check, new paragraph."). "Check" anywhere
else, or followed by anything that isn't a command, is written down as usual.

To see them all in the app, say "Check, list commands" (or "Check, what are the commands I can
use?"), or choose Speech > List Commands… (⌘/).

- "new paragraph", "new line"
- "period", "comma", "question mark", "exclamation point", "colon", "semicolon", "dash": the
  mark replaces whatever punctuation was at the end of the last words
- "open quote", "close quote"
- "scratch that": undoes the last thing added or changed, one step at a time
- "go to top", "go to end": dictation carries on from the start or the end of the document
- "delete last paragraph": the paragraph you were just dictating ("scratch that" brings it back)
- "capitalize that", "all caps that", "lowercase that": the last thing said
- "read that back to me": reads the last paragraph aloud; "read it all back": the whole document
- "stop": stops listening

To use a different trigger word, add it to settings.json in the speakeasy folder, for example
`"trigger": "zap"`, and restart Speakeasy.

## Corrections

If Whisper keeps getting a word wrong, such as a name, choose Edit > Corrections… and add a line
like this to the list:

    Sarah -> Sara

From then on, every time Whisper writes "Sarah", Speakeasy writes "Sara". It's whole words
only, and a capital at the start of a sentence is kept. The right spellings are also given to
Whisper as a hint, so it gets them right more often in the first place. The list is
corrections.txt in the program's folder (~/Speakeasy); it stays on this Mac.

## Read back

Speech > Read Back Paragraph (⌘R) reads the paragraph before the cursor, or the selected text;
Read Back Everything (⇧⌘R) reads the whole document. Esc or ⌘. stops it. The microphone is
ignored while it reads. Choose the voice under Speech > Voice. The natural-sounding Premium and
Enhanced voices are free: System Settings > Accessibility > Read & Speak > System voice > Manage
Voices (Speech > Voice > Get More Voices… opens it).

## Multiple speakers

During a Zoom, Teams or browser call, press ⇧⌘L (or Speech > Listen to Multiple Speakers), and
Speakeasy writes down both sides, like a script:

    MULTIPLE SPEAKERS · Mon, Dec 21 at 2:00 PM

    ME: Thanks for joining. Did you get the draft?

    THEM: I did, last night.

ME is your microphone. THEM is what the call app plays, which Speakeasy hears directly from
macOS, so it works with headphones too. Nothing is recorded: the sound is turned into text and
thrown away. The first time, macOS asks to let Speakeasy record audio from other apps: allow it.
It takes a few seconds to start; the status line says when it's hearing the call. Press ⇧⌘L or
⌘L again to stop. Voice commands are off while it listens to multiple speakers.

Let the other people know you're taking automatic notes. In some places, a transcript of a
conversation needs everyone's consent.

Listening to multiple speakers needs macOS 14.2 or later.

## Your writing is safe

- Saves happen as you write. A save from an out-of-date window is refused, and its text is kept in
  Documents/Speakeasy/backups as a conflict file instead, so newer writing is never overwritten.
- Only one window can be live at a time; opening another locks the older one.
- Documents/Speakeasy/backups keeps dated copies of each document: every 5 minutes while it changes, before
  any save that cuts a lot of text, and when the server starts. They're all kept for 7 days, then the
  last one of each day.
- Saving is automatic. File > Save Version (⌘S) marks a moment you may want to come back to; those
  copies are kept for good.
- File > Earlier Versions… shows all the copies of the open document. Restore puts one back, after keeping
  a copy of what's there now; Open as New Document leaves the open one alone. Renaming a document
  in Speakeasy keeps its versions with it.

## Backups to Google Drive (optional)

Install Google Drive for desktop and sign in to the Google account you want to use. In
Speakeasy, open Documents and click "Choose backup folder…", then pick that account's My Drive.
A "Speakeasy" folder is made there with the latest copy of every document, plus a "daily"
folder with one dated copy per day. While Speakeasy is open, it copies changed documents there
every 5 minutes, and again when you quit. Google Drive uploads them on its own.

Offline, Google Drive keeps the copies on the Mac and uploads them once it's back online. If
Google Drive isn't running or is signed out, the Documents panel shows that backup couldn't
happen; your writing is still saved on the Mac, and backup catches up by itself once Google
Drive is back. Each Mac chooses its own folder, so each person backs up to
their own account. The choice is stored in settings.json, which stays on that Mac.

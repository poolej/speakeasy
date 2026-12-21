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

When it finishes, Speakeasy opens. The first time you press Talk, macOS asks to use the
microphone: allow it. To keep it in the Dock, right-click its Dock icon, then Options, then
Keep in Dock.

Speakeasy goes in a Speakeasy folder in your home folder, and your writing is kept in the drafts
folder inside it. Don't delete that folder.

## Updating

Paste the same line into Terminal again. It quits Speakeasy if it's open (quitting saves first),
updates it, and never touches your writing.

## Using it

Click the app in the Dock. It starts the speech server, which takes a few seconds, and stops it
when you quit. Quitting or closing the window saves first.

- Command-L starts and stops listening. A red dot in the top right means it's listening.
- Grey text is Whisper's working guess; it turns solid when you pause.
- Move the mouse to show the controls at the bottom: Talk, Documents, Copy all, Full screen,
  and the microphone menu.

Documents: each one is a plain text file in the drafts folder. Use the Documents button to open,
start, rename or close one. You can also say these, each as a sentence on its own with a pause
after it:

- "Open document" shows the list; then say a name, or "cancel".
- "Open document Panda" opens Panda.
- "New document Salamander" starts a new one.
- "Close document" saves and closes the one that's open.

## Meetings

Click Meeting (in the bar at the bottom) during a Zoom, Teams or browser meeting, and Speakeasy
writes down both sides, like a script:

    MEETING · Mon, Dec 21 at 2:00 PM

    ME: Thanks for joining. Did you get the draft?

    THEM: I did, last night.

ME is your microphone. THEM is what the meeting app plays, which Speakeasy hears directly from
macOS, so it works with headphones too. Nothing is recorded: the sound is turned into text and
thrown away. The first time, macOS asks to let Speakeasy record audio from other apps: allow it.
It takes a few seconds to start; the status line says when it's hearing the meeting. Click End
meeting when you're done. Voice commands are off during a meeting.

Let the other people know you're taking automatic notes. In some places, a transcript of a
conversation needs everyone's consent.

Meeting mode needs macOS 14.2 or later.

## Your writing is safe

- Saves happen as you write. A save from an out-of-date window is refused, and its text is kept in
  drafts/backups as a conflict file instead, so newer writing is never overwritten.
- Only one window can be live at a time; opening another locks the older one.
- drafts/backups keeps dated copies of each document: every 5 minutes while it changes, before
  any save that cuts a lot of text, and when the server starts.

## Backups to Google Drive (optional)

Install Google Drive for desktop and sign in to the Google account you want to use. In
Speakeasy, open Documents and click "Choose backup folder…", then pick that account's My Drive.
A "Speakeasy" folder is made there with the latest copy of every document, plus a "daily"
folder with one dated copy per day. While Speakeasy is open, it copies changed documents there
every 5 minutes, and Google Drive uploads them on its own.

Offline, Google Drive keeps the copies on the Mac and uploads them once it's back online. If
Google Drive isn't running or is signed out, the Documents panel shows that backup couldn't
happen; your writing is still saved on the Mac, and backup catches up by itself once Google
Drive is back. Each Mac chooses its own folder, so each person backs up to
their own account. The choice is stored in settings.json, which stays on that Mac.

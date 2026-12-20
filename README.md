# Local Dictation

A dark, distraction-free writing window you can type in or talk to. Speech is turned into text by
Whisper (large-v3-turbo) running entirely on your Mac. Your voice and your writing are not sent
anywhere, unless you turn on backups to a folder you choose, such as Google Drive.

Needs a Mac with Apple silicon (M1 or later) and macOS 14 or later. The installer takes care of
Python and everything else.

## Setting it up on a Mac

1. Get Apple's command line tools, if the Mac doesn't have them. In Terminal, run this and click
   Install in the window that opens. Wait for it to finish:

       xcode-select --install

2. Get the code. It stays in this folder, along with your writing, so pick a place to keep it
   (this puts it in your home folder):

       cd ~
       git clone https://github.com/poolej/local-dictation.git

   This repository is private, so git asks for a GitHub username and password. For the password,
   use an access token, not your GitHub password. On someone else's Mac, use a fine-grained token
   that can only read this one repository (GitHub: Settings, Developer settings, Personal access
   tokens, Fine-grained tokens; Repository access: only local-dictation; Contents: Read-only).

3. Install. This downloads about 2 GB, including the Whisper speech model:

       cd ~/local-dictation
       bash install.sh

4. Drag Local Dictation from the Finder window that opens to the Dock, and click it. The first
   time you press Talk, macOS asks to use the microphone: allow it.

To update later, quit the app and run this. Your writing isn't touched:

    cd ~/local-dictation && git pull && bash install.sh

Don't delete the local-dictation folder: your documents are in its drafts folder. If you move it,
run `bash install.sh` again in the new place.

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

## Your writing is safe

- Saves happen as you write. A save from an out-of-date window is refused, and its text is kept in
  drafts/backups as a conflict file instead, so newer writing is never overwritten.
- Only one window can be live at a time; opening another locks the older one.
- drafts/backups keeps dated copies of each document: every 5 minutes while it changes, before
  any save that cuts a lot of text, and when the server starts.

## Backups to Google Drive (optional)

Install Google Drive for desktop and sign in to the Google account you want to use. In Local
Dictation, open Documents and click "Choose backup folder…", then pick that account's My Drive.
A "Local Dictation" folder is made there with the latest copy of every document, plus a "daily"
folder with one dated copy per day. Each Mac chooses its own folder, so each person backs up to
their own account. The choice is stored in settings.json, which stays on that Mac.

# Local Dictation

A dark, distraction-free writing window you can type in or talk to. Speech is turned into text by
Whisper (large-v3-turbo) running entirely on your Mac. Your voice and your writing are not sent
anywhere, unless you turn on backups to a folder you choose, such as Google Drive.

Needs a Mac with Apple silicon (M1 or later), Google Chrome, and Python 3.10 or later.

## Setting it up on a Mac

1. Get the code. In Terminal, go to a folder you'll keep it in and run:

       git clone https://github.com/poolej/local-dictation.git
       cd local-dictation

2. Install the speech model's software:

       python3 -m pip install -r requirements.txt

3. Run the server once by hand, so it can download the Whisper model (about 1.6 GB, one time
   only). When it prints "Ready", press Control-C to stop it:

       python3 server.py

4. Build the app and put it in your Dock:

       ./make_app.sh

   This makes "Local Dictation.app" in the same folder. Drag it to the Dock. Leave the app in
   this folder; it starts the server from here. The first time you click it, macOS may ask
   whether Local Dictation can control Google Chrome: allow it. Chrome will ask once to use the
   microphone: allow that too.

## Using it

Click the app in the Dock. It starts the speech server if it isn't running and opens the writing
window, or brings it to the front if it's already open.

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

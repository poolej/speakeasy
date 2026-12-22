"""Local live dictation server.

Runs Whisper large-v3-turbo (mlx-whisper) entirely on this Mac. The browser page
streams 16 kHz microphone audio here in small chunks; this server re-transcribes the
current phrase as it grows (provisional text) and locks it in once you pause
(final text). Nothing is sent off the machine: Hugging Face is forced offline and the
server only listens on 127.0.0.1.

Run:
    python3 server.py
then open http://127.0.0.1:8765 (normally the Speakeasy app does both; see README.md).
"""

import hashlib
import json
import difflib
import os
import re
import shutil
import signal
import subprocess
import threading
import time
import unicodedata
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

# Use the model already on disk and never call out. The very first run on a new Mac has no
# model yet, so that one run downloads it (about 1.6 GB) from Hugging Face.
_HF_CACHE = Path(os.environ.get("HF_HUB_CACHE")
                 or Path(os.environ.get("HF_HOME", Path.home() / ".cache" / "huggingface")) / "hub")
FIRST_RUN = not (_HF_CACHE / "models--mlx-community--whisper-large-v3-turbo").exists()
if not FIRST_RUN:
    os.environ["HF_HUB_OFFLINE"] = "1"
    os.environ["TRANSFORMERS_OFFLINE"] = "1"

import mlx_whisper  # noqa: E402
import numpy as np  # noqa: E402

MODEL = "mlx-community/whisper-large-v3-turbo"
SR = 16000
PORT = 8765
HERE = Path(__file__).resolve().parent

FRAME = int(0.03 * SR)          # 30 ms frames for the speech detector
SPEECH_RMS = 0.012              # a frame louder than this counts as speech
SILENCE_TO_FINALIZE = 0.8       # seconds of quiet after speech that ends a phrase
MAX_PHRASE = 25.0               # force a phrase to end at this length (seconds)

# Whisper sometimes "hears" these in near-silence; drop them when they stand alone.
HALLUCINATIONS = {
    "thank you.", "thank you", "thanks for watching!", "thanks for watching.",
    "you", "bye.", ".",
}

# A punctuated sentence in the prompt nudges Whisper to punctuate and capitalize.
PUNCT_HINT = "Hello. This is a dictated draft of a book, written with full punctuation, capital letters, and quotation marks."
# Hesitations: this nudges Whisper to write a pause as "...", which no_ellipses then takes out.
# Without it, it writes a period at every pause ("The ferry. Left at. Seven."), and those
# can't be told from real ones.
PAUSE_HINT = "Well... I think... it's hard to say. And... maybe we... could try."

# Every document is a .txt file in Documents/Speakeasy, where people expect to find them.
DRAFTS = Path(os.environ.get("SPEAKEASY_DOCS") or Path.home() / "Documents" / "Speakeasy")
OLD_DRAFTS = HERE / "drafts"     # where they were kept before
BACKUPS = DRAFTS / "backups"
STATE = DRAFTS / ".last_open"    # name of the document that was open last
DEFAULT_DOC = "draft"

SNAPSHOT_EVERY = 5 * 60     # while the text is changing, keep a dated copy at most this often
BIG_CUT = 300               # a save that removes more than this many characters gets a copy first
KEEP_ALL_DAYS = 7           # keep every snapshot this long; after that, the last one of each day
SAVE_LOCK = threading.Lock()

# Off-machine backup: copies of every document go into a folder the person picks on this Mac,
# normally a Google Drive folder, which the Google Drive app then uploads. The choice is kept
# in settings.json next to this file and never leaves this Mac.
SETTINGS = HERE / "settings.json"
BACKUP_EVERY = 5 * 60       # copy changed documents to the backup folder this often (seconds)
BACKUP_SUBFOLDER = "Speakeasy"
BACKUP_LOCK = threading.Lock()
BACKUP_STATE = {"last": None, "error": None}


class Session:
    def __init__(self):
        self.lock = threading.Lock()
        self.doc_context = ""
        self.reset()

    def reset(self):
        self.buf = np.zeros(0, dtype=np.float32)
        self.finals = []
        self.interim = ""
        self.command = None
        self.edits = []

    def context(self):
        # the text just before the cursor, plus whatever was said so far this session
        text = plain_characters(no_ellipses((self.doc_context + " " + " ".join(self.finals)).strip()))
        # the right spellings go first, so the hint never ends with them (see echoes_prompt)
        return (spelling_hint() + PUNCT_HINT + " " + PAUSE_HINT + " " + text[-300:]).strip()


S = Session()      # your microphone
T = Session()      # meeting mode: what the meeting app plays (sent by the Mac app)
MODEL_LOCK = threading.Lock()
# Meeting mode: each finished phrase from either side becomes a labeled line. Audio is never
# kept; only the text is.
MEETING = {"on": False, "lines": []}
MEETING_LOCK = threading.Lock()


def frame_rms(audio):
    n = len(audio) // FRAME
    if n == 0:
        return np.zeros(0)
    frames = audio[: n * FRAME].reshape(n, FRAME)
    return np.sqrt((frames ** 2).mean(axis=1))


def has_speech(audio):
    rms = frame_rms(audio)
    # need a few loud frames, not one click
    return int((rms > SPEECH_RMS).sum()) >= 4


def trailing_silence(audio):
    rms = frame_rms(audio)
    quiet = 0
    for v in rms[::-1]:
        if v > SPEECH_RMS:
            break
        quiet += 1
    return quiet * FRAME / SR


# Over noise, Whisper can get stuck: one word, phrase or odd symbol over and over, up to its limit.
STUCK = re.compile(r"(?P<one>\S+(?:\s+\S+){0,7}?)(?:\s+(?P=one)){7,}(?:\s+\S+)?\s*$"
                   r"|(?P<run>\S{1,12}?)(?P=run){11,}", re.I)


def plain_characters(text):
    """Only what belongs in English writing: no made-up symbols, emoji or other alphabets."""
    def ok(c):
        if c.isascii():
            return c.isprintable() or c in "\n\t"
        kind = unicodedata.category(c)
        if kind[0] == "L":
            return unicodedata.name(c, "").startswith(("LATIN", "GREEK"))
        return kind[0] in "MNPZ" or kind == "Sc" or c in "°©®™×÷±"
    return "".join(c for c in text if ok(c))


def run_whisper(audio, prompt, temperature=0.0):
    with MODEL_LOCK:
        result = mlx_whisper.transcribe(
            audio,
            path_or_hf_repo=MODEL,
            language="en",
            temperature=temperature,
            condition_on_previous_text=False,
            initial_prompt=prompt,
            verbose=None,
        )
    parts = []
    for seg in result.get("segments", []):
        unsure = seg.get("avg_logprob", 0) < -1.0
        if unsure and seg.get("no_speech_prob", 0) > 0.6:
            continue
        said = seg["text"].strip()
        # a word or two it's not sure of is a noise, unless it could be a command
        if unsure and len(said.split()) <= 3 and not said.lower().startswith(trigger_word()):
            continue
        parts.append(said)
    return " ".join(p for p in parts if p).strip()


def transcribe(audio, prompt):
    if len(audio) < int(0.3 * SR) or not has_speech(audio):
        return ""
    raw = run_whisper(audio, prompt)
    if STUCK.search(raw):            # try once more, a little differently: there may be words in there
        raw = run_whisper(audio, prompt.replace(PAUSE_HINT, ""), 0.2)
        stuck = STUCK.search(raw)
        if stuck:                    # keep what came before it got stuck
            raw = raw[:stuck.start()].strip()
    text = re.sub(r"[ \t]{2,}", " ", plain_characters(raw)).strip()
    if not re.search(r"[^\W_]", text):
        return ""
    if text.lower() in HALLUCINATIONS or only_filler(text) or from_hint(text) or echoes_prompt(text, prompt) or sound_label(text):
        return ""
    return apply_corrections(text)


# Words Whisper gets wrong, and what they should be: one per line, "Sarah -> Sara".
# It's kept next to this program, not with the documents, and never goes to GitHub.
CORRECTIONS = HERE / "corrections.txt"
CORRECTIONS_START = """# Speakeasy corrections: what Whisper writes -> what it should be. One per line.
# Whole words only; a capital at the start is kept. Lines starting with # are ignored.
# Changes count from the next thing you say.
"""
_corrections = {"mtime": None, "list": []}


def load_corrections():
    """[(pattern, right), ...], read again whenever the file changes."""
    try:
        mtime = CORRECTIONS.stat().st_mtime
    except OSError:
        return []
    if mtime != _corrections["mtime"]:
        pairs = []
        for line in CORRECTIONS.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "->" not in line:
                continue
            wrong, right = (part.strip() for part in line.split("->", 1))
            if wrong and right:
                pairs.append((wrong, right))
        pairs.sort(key=lambda p: -len(p[0]))          # "mop mop" before "mop"
        _corrections.update(mtime=mtime, list=[
            (re.compile(r"(?<!\w)" + r"[\s-]*".join(map(re.escape, w.split())) + r"(?!\w)", re.I), r)
            for w, r in pairs])
    return _corrections["list"]


def apply_corrections(text):
    for pattern, right in load_corrections():
        def fix(m, right=right):
            said = m.group(0)
            return right[0].upper() + right[1:] if said[:1].isupper() else right
        text = pattern.sub(fix, text)
    return text


def spelling_hint():
    """The right spellings, so Whisper is likelier to get them right in the first place."""
    words = list(dict.fromkeys(r for _, r in load_corrections()))
    return ", ".join(words) + ". " if words else ""


def _grams(words, n=4):
    return {" ".join(words[i:i + n]) for i in range(len(words) - n + 1)}


# Over noise, Whisper sometimes rewords the style hint: "...written with full punctuation,
# capital letters, and letters." Four words in a row from it, taking in one of its unusual
# words, means it's made up. ("draft of a book" alone is something a writer might say.)
_HINT_WORDS = re.sub(r"[^a-z ]+", " ", PUNCT_HINT.lower()).split()
HINT_GRAMS = {g for g in _grams(_HINT_WORDS)
              if {"dictated", "punctuation", "capital", "quotation"} & set(g.split())}


def from_hint(text):
    words = re.sub(r"[^a-z ]+", " ", text.lower()).split()
    pause = " ".join(re.sub(r"[^a-z ]+", " ", PAUSE_HINT.lower()).split())
    return bool(_grams(words) & HINT_GRAMS) or (len(words) >= 6 and " ".join(words) in pause)


# What Whisper says over noise: "Thank you. Thank you. Bye." A phrase made only of these is dropped.
FILLER = {"thank you", "thanks", "thank you very much", "thanks for watching", "bye", "bye bye", "byebye",
          "goodbye", "you"}


def only_filler(text):
    parts = [re.sub(r"[^a-z ]+", "", p.lower()).strip() for p in re.split(r"[.!?,]+", text)]
    parts = [p for p in parts if p]
    return bool(parts) and all(p in FILLER for p in parts)


def sound_label(text):
    """Whisper names sounds instead of words: "BELL RINGS", "[Music]", "(applause)"."""
    t = text.strip()
    if re.fullmatch(r"[\[(*♪][^\])]*[\])*♪]?[.!]?", t):
        return True
    words = re.findall(r"[A-Za-z']+", t)
    return 2 <= len(words) <= 4 and all(w.isupper() and len(w) >= 3 for w in words)


def echoes_prompt(text, prompt):
    """On noise, Whisper sometimes just repeats the text it was given as a hint."""
    norm = lambda t: re.sub(r"[^a-z0-9]+", " ", t.lower()).strip()
    t, p = norm(text), norm(prompt or "")
    if not t:
        return False
    if len(t) >= 12 and t in p:
        return True
    # a short one that's exactly the last words it was given
    if len(t) >= 6 and p.endswith(t):
        return True
    # or a stuck loop: the same few words over and over
    w = t.split()
    return len(w) >= 12 and len(set(w)) <= len(w) // 4


COMMAND = re.compile(r"^(new|open) document(?: called| named)?[ ,:]+(.+)$", re.I)
CLOSE = re.compile(r"^close (?:the |this |current |the current )?document$", re.I)
LIST = re.compile(r"^(?:open|show|list)(?: a| the| my| all)? documents?$", re.I)
# "Check, list commands": show every command. Several ways of asking.
HELP = re.compile(r"^(?:(?:list|show)(?: me)?(?: (?:all|the|my))*(?: voice)? commands"
                  r"|help|what can i say"
                  r"|what (?:are|is) the(?: voice)? commands?(?: (?:i|that i) can (?:use|say))?"
                  r"|what commands can i (?:use|say))$", re.I)
HELP_CLOSE = re.compile(r"^(?:cancel|close(?: the)?(?: commands| list)?|hide(?: the)? commands)$", re.I)
NEW_BARE = re.compile(r"^(?:start |make |create )?(?:a )?new document$", re.I)


def next_default_name():
    """document_01, document_02, ...: the first one not already taken."""
    taken = {n.lower() for n in doc_names()}
    n = 1
    while f"document_{n:02d}" in taken:
        n += 1
    return f"document_{n:02d}"


def as_command(text):
    """'Check, new document Salamander.' or 'Check, open document Panda.' as a phrase of its own.
    Like every other command, it needs the trigger word first."""
    # Whisper often hears "Check, list documents" as one word: "Checklist documents"
    lead = re.match(r"\s*" + re.escape(trigger_word()) + r"(?:\b|(?=list\b))[\s.,!?:;-]*", text, re.I)
    if not lead:
        return None
    text = text[lead.end():].strip().strip(".!?,;: ").strip()
    if CLOSE.match(text):
        return {"action": "close", "name": None}
    if LIST.match(text):
        return {"action": "list", "name": None}
    if HELP.match(text):
        return {"action": "help", "name": None}
    if HELP_CLOSE.match(text):
        return {"action": "unhelp", "name": None}
    if NEW_BARE.match(text):
        return {"action": "new", "name": next_default_name()}
    m = COMMAND.match(text)
    if not m:
        return None
    name = clean_name(m.group(2))
    return {"action": m.group(1).lower(), "name": name} if name else None


# Editing commands start with the trigger word, as a sentence of their own: "Check, comma."
# A phrase may end with one or more ("...last night. Check, new paragraph.").
DEFAULT_TRIGGER = "check"
EDITS = [
    (r"new paragraph|next paragraph", {"edit": "paragraph"}),
    (r"new line|next line|line break", {"edit": "line"}),
    (r"period|full stop", {"edit": "punct", "mark": "."}),
    (r"comma", {"edit": "punct", "mark": ","}),
    (r"question mark", {"edit": "punct", "mark": "?"}),
    (r"exclamation (?:point|mark)", {"edit": "punct", "mark": "!"}),
    (r"semi ?colon", {"edit": "punct", "mark": ";"}),
    (r"colon", {"edit": "punct", "mark": ":"}),
    (r"dash", {"edit": "punct", "mark": " —"}),
    (r"(?:open|begin|start) quotes?|quote", {"edit": "openquote"}),
    (r"(?:close|end) quotes?|unquote", {"edit": "closequote"}),
    (r"scratch that|delete that|undo that|undo", {"edit": "scratch"}),
    (r"(?:capitalize|caps|cap) that", {"edit": "case", "how": "title"}),
    (r"(?:all caps|upper ?case) that", {"edit": "case", "how": "upper"}),
    (r"(?:lower ?case|no caps) that", {"edit": "case", "how": "lower"}),
    (r"(?:go|jump|move) to (?:the )?(?:top|start|beginning)(?: of (?:the )?(?:document|page))?"
     r"|(?:top|start|beginning) of (?:the )?(?:document|page)", {"edit": "goto", "where": "start"}),
    (r"(?:go|jump|move) to (?:the )?(?:end|bottom)(?: of (?:the )?(?:document|page))?"
     r"|(?:end|bottom) of (?:the )?(?:document|page)", {"edit": "goto", "where": "end"}),
    (r"delete (?:the )?(?:last|previous|that) paragraph", {"edit": "delpara"}),
    (r"stop listening|stop dictating|stop", {"edit": "stop"}),
    (r"read (?:it )?all back(?: to me)?|read (?:the )?whole (?:thing|document)(?: back)?(?: to me)?|read everything(?: back)?(?: to me)?", {"edit": "read", "what": "all"}),
    (r"read (?:that|it|this) back(?: to me)?|read back", {"edit": "read", "what": "last"}),
]


def trigger_word():
    return (load_settings().get("trigger") or DEFAULT_TRIGGER).strip().lower()


def split_edits(text):
    """'I went home. Check, comma.' -> ('I went home.', [comma]). Only a trigger that starts
    the phrase or a sentence counts, followed by nothing but a known command."""
    word = re.escape(trigger_word())
    edits = []
    while True:
        starts = [m.start() for m in re.finditer(r"(?:^|(?<=[.!?\u2026]))\s*" + word + r"\b", text, re.I)]
        if not starts:
            return text, edits
        cut = starts[-1]                        # the last trigger that starts a sentence
        said = re.sub(r"[^a-z ]+", " ", text[cut:].lower())
        said = " ".join(said.split()[1:])       # what follows the trigger word
        hit = next((e for pat, e in EDITS if re.fullmatch(pat, said)), None)
        if not hit:
            return text, edits
        edits.insert(0, dict(hit))
        text = text[:cut].strip()


# Whisper writes "..." where you hesitate. A pause is just a pause, so they're taken out.
DOTS = re.compile(r"\s*(?:\u2026|\.(?:\s?\.)+)[\s.\u2026]*")
UNFINISHED = set("a an the and or but nor of to in on at by for from with as if that than my your his her its our "
                 "their this these those is are was were be been am i you we they he she it can could will would "
                 "should to not so because when while who which what".split())
HESITATION = {"um", "uh", "er", "well", "yeah", "yes", "no", "okay", "ok", "hmm"}


def no_ellipses(text):
    def fix(m):
        before, after = text[:m.start()], text[m.end():]
        if not before or not after:
            return ""
        if after[0] in "\"'\u201d\u2019)?!,;:" and not re.match(r"[\"']\w", after):
            return ""
        if before[-1] in ".?!,;:\u2014-(\"\u201c":
            return " "
        last = re.split(r"[\s\u2014-]+", before)[-1].lower().strip("\"'\u201c\u2018(")
        if last in HESITATION:
            return ", "
        if last in UNFINISHED or not after[0].isupper():
            return " "
        return ", " if re.match(r"I\b", after) else ". "    # a capital: most likely a new sentence
    return DOTS.sub(fix, text).strip()


# "Um" and "uh" are left out, along with the commas around them. ("Uh-oh", "uh-huh" and
# capitals like UM stay, and so does everything else that was said.)
_UM = r"(?:[Uu]mm*|[Uu]hh*|[Uu]hm+|[Ee]rm+)(?![\w'\u2019-])"
FILLERS = re.compile(r"(?P<lead>[,\s]*)(?<![\w'\u2019-])" + _UM + r"(?:[,\s]+" + _UM + r")*(?P<tail>[,\s]*)")
LEADS_ON = UNFINISHED | {"like", "have", "has", "had", "do", "does", "did", "just", "really", "very", "about", "into", "feel"}


def no_fillers(text):
    out = text
    pos = 0
    while (m := FILLERS.search(out, pos)):
        before, after = out[:m.start()], out[m.end():]
        first = m.group(0).lstrip(", \t\n")[0].isupper()
        if not before or before[-1] in ".?!:;\u2014\"\u201c(":      # it began the sentence
            gap = " " if before and before[-1] not in "\"\u201c(" else ""
            if first:
                after = after[:1].upper() + after[1:]
            if after[:1] in tuple(".?!"):                       # it was the whole sentence
                after = after[1:].lstrip()
        elif not after or not re.match(r"[\w\"'\u201c\u2018(]", after):    # it ended the sentence
            gap = ""
        else:
            last = re.split(r"[\s\u2014]+", before)[-1].lower().strip("\"'\u201c\u2018(")
            next_ = re.match(r"[\"'\u201c\u2018(]*([\w'\u2019]*)", after).group(1).lower()
            commas = "," in m.group("lead"), "," in m.group("tail")
            if last == next_:
                gap = ", "                                      # "and, um and" -> "and, and"
            else:
                gap = ", " if all(commas) and last not in LEADS_ON else " "
        out = before + gap + after
        pos = len(before)
    return out.strip()


def finalize_locked(sess=S):
    text = transcribe(sess.buf, sess.context())
    # voice commands are off in a meeting: other people's words must never run one
    cmd = as_command(text) if text and not MEETING["on"] else None
    if text and not cmd and not MEETING["on"] and sess is S:
        text, edits = split_edits(text)
        sess.edits += edits
    text = no_fillers(no_ellipses(text))
    if cmd:
        sess.command = cmd
    elif text:
        sess.finals.append(text)
        if MEETING["on"]:
            with MEETING_LOCK:
                MEETING["lines"].append({"who": "them" if sess is T else "me", "text": text})
    sess.buf = np.zeros(0, dtype=np.float32)
    sess.interim = ""


def handle_chunk(samples, sess=S):
    t0 = time.time()
    with sess.lock:
        sess.buf = np.concatenate([sess.buf, samples])
        dur = len(sess.buf) / SR
        if not has_speech(sess.buf):
            # nothing said yet: keep only a short lead-in so the phrase start isn't clipped
            sess.buf = sess.buf[-int(0.5 * SR):]
            sess.interim = ""
        elif trailing_silence(sess.buf) >= SILENCE_TO_FINALIZE or dur >= MAX_PHRASE:
            finalize_locked(sess)
        elif sess is S:
            # the other side gets no grey working guess: it would halve the speed of yours
            sess.interim = no_fillers(no_ellipses(transcribe(sess.buf, sess.context())))
        return state(t0) if sess is S else {"ok": True}


def state(t0=None):
    cmd, S.command = S.command, None   # hand a voice command to the page once
    edits, S.edits = S.edits, []
    with MEETING_LOCK:                 # and each meeting line once
        lines, MEETING["lines"] = MEETING["lines"], []
    return {
        "final": " ".join(S.finals),
        "interim": S.interim,
        "hearing": has_speech(S.buf),   # speech heard that isn't words yet: still working on it
        "command": cmd,
        "edits": edits,
        "lines": lines,
        "ms": int((time.time() - t0) * 1000) if t0 else 0,
    }


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def _json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path in ("/", "/index.html"):
            body = (HERE / "index.html").read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
        else:
            self._json({"error": "not found"}, 404)

    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        data = self.rfile.read(length) if length else b""
        if self.path == "/chunk":
            samples = np.frombuffer(data, dtype="<f4").astype(np.float32)
            self._json(handle_chunk(samples))
        elif self.path == "/chunk/them":
            samples = np.frombuffer(data, dtype="<f4").astype(np.float32)
            self._json(handle_chunk(samples, T) if MEETING["on"] else {"ok": False})
        elif self.path == "/start":
            body = json.loads(data or b"{}")
            meeting = bool(body.get("meeting"))
            with S.lock, T.lock:
                S.reset(); T.reset()
                S.doc_context = T.doc_context = body.get("context", "")[-300:]
                with MEETING_LOCK:
                    MEETING.update(on=meeting, lines=[])
                self._json(state())
        elif self.path == "/save":
            body = json.loads(data)
            self._json(*save_doc(body.get("name"), body["text"], body.get("base")))
        elif self.path == "/load":
            body = json.loads(data or b"{}")
            self._json(*load_doc(body.get("name")))
        elif self.path == "/new":
            body = json.loads(data or b"{}")
            self._json(*new_doc(body.get("name", "")))
        elif self.path == "/rename":
            body = json.loads(data or b"{}")
            self._json(*rename_doc(body.get("name"), body.get("to", "")))
        elif self.path == "/saveas":
            body = json.loads(data or b"{}")
            self._json(*save_doc_as(body.get("name"), body.get("to", "")))
        elif self.path == "/versions":
            body = json.loads(data or b"{}")
            self._json(*list_versions(body.get("name")))
        elif self.path == "/version":
            body = json.loads(data or b"{}")
            self._json(*read_version(body.get("name"), body.get("id")))
        elif self.path == "/version/save":
            body = json.loads(data or b"{}")
            self._json(*save_version(body.get("name")))
        elif self.path == "/version/restore":
            body = json.loads(data or b"{}")
            self._json(*restore_version(body.get("name"), body.get("id"), body.get("base")))
        elif self.path == "/version/open":
            body = json.loads(data or b"{}")
            self._json(*open_version(body.get("name"), body.get("id")))
        elif self.path == "/close":
            with SAVE_LOCK:
                remember_open("")   # nothing open: next start shows the document list
            self._json({"closed": True})
        elif self.path == "/backup/status":
            self._json(backup_status())
        elif self.path == "/backup/choose":
            self._json(*choose_backup_folder())
        elif self.path == "/backup/now":
            run_backup()
            self._json(backup_status())
        elif self.path == "/backup/off":
            with BACKUP_LOCK:
                settings = load_settings(); settings.pop("backup_folder", None); save_settings(settings)
            self._json(backup_status())
        elif self.path == "/docs":
            self._json({"docs": list_docs(), "folder": str(DRAFTS)})
        elif self.path == "/stop":
            t0 = time.time()
            with S.lock, T.lock:
                finalize_locked(S)
                if MEETING["on"]:
                    finalize_locked(T)
                r = state(t0)
                MEETING["on"] = False
                self._json(r)
        elif self.path == "/clear":
            with S.lock:
                S.reset()
                self._json(state())
        else:
            self._json({"error": "not found"}, 404)


def warm_up():
    # load the model once so the first real phrase isn't slow
    t = np.linspace(0, 1, SR, dtype=np.float32)
    mlx_whisper.transcribe(0.05 * np.sin(2 * np.pi * 220 * t), path_or_hf_repo=MODEL,
                           language="en", verbose=None)


def clean_name(name):
    # a document name becomes a file name: keep letters, numbers, spaces, - and _
    name = re.sub(r"[^\w \-]", "", name or "").strip()
    name = re.sub(r"\s+", " ", name)[:80].strip()
    return "" if name.startswith(".") else name


def doc_path(name):
    return DRAFTS / f"{name}.txt"


def doc_names():
    return [f.stem for f in DRAFTS.glob("*.txt")] if DRAFTS.exists() else []


def find_doc(name, fuzzy=False):
    """The existing document with this name, ignoring capitals (and, for voice, near misses)."""
    names = doc_names()
    for n in names:
        if n.lower() == name.lower():
            return n
    if fuzzy:
        close = difflib.get_close_matches(name.lower(), [n.lower() for n in names], n=1, cutoff=0.75)
        if close:
            return next(n for n in names if n.lower() == close[0])
    return None


def list_docs():
    docs = []
    for n in doc_names():
        st = doc_path(n).stat()
        docs.append({"name": n, "modified": st.st_mtime, "size": st.st_size})
    return sorted(docs, key=lambda d: -d["modified"])


def read_doc(name):
    p = doc_path(name)
    return p.read_text(encoding="utf-8") if p.exists() else ""


def version_of(text):
    # the version is a fingerprint of the saved text, so it survives restarts and
    # also notices if the file was changed in another program
    return hashlib.sha256(text.encode("utf-8")).hexdigest()[:16]


def remember_open(name):
    DRAFTS.mkdir(parents=True, exist_ok=True)
    STATE.write_text(name, encoding="utf-8")


def last_open():
    if STATE.exists():
        saved = STATE.read_text(encoding="utf-8").strip()
        if not saved:
            return None          # the last document was closed
        n = find_doc(saved)
        if n:
            return n
    if find_doc(DEFAULT_DOC):
        return find_doc(DEFAULT_DOC)
    docs = list_docs()
    return docs[0]["name"] if docs else DEFAULT_DOC


def doc_info(name):
    text = read_doc(name)
    return {"name": name, "text": text, "version": version_of(text), "path": str(doc_path(name))}


def load_doc(name=None):
    with SAVE_LOCK:
        if name:
            found = find_doc(clean_name(name), fuzzy=True)
            if not found:
                return {"error": f"There's no document called {name}."}, 404
            name = found
        else:
            name = last_open()
            if name is None:
                return {"name": None, "text": "", "version": None, "path": str(DRAFTS)}, 200
            if not doc_path(name).exists():
                # first run: make the empty document, or every save of it would be refused
                write_doc(name, "")
        remember_open(name)
        return doc_info(name), 200


def new_doc(name):
    with SAVE_LOCK:
        if not (name or "").strip():
            name = next_default_name()   # no name given: document_01, document_02, ...
        name = clean_name(name)
        if not name:
            return {"error": "A document needs a name with at least one letter or number."}, 400
        existing = find_doc(name)
        if existing:
            # never replace a document: opening a name that's taken opens that document
            remember_open(existing)
            return {**doc_info(existing), "existed": True}, 200
        DRAFTS.mkdir(parents=True, exist_ok=True)
        doc_path(name).write_text("", encoding="utf-8")
        remember_open(name)
        return doc_info(name), 200


def rename_doc(name, to):
    with SAVE_LOCK:
        to = clean_name(to)
        if not name or not doc_path(name).exists():
            return {"error": "That document doesn't exist any more."}, 404
        if not to:
            return {"error": "A document needs a name with at least one letter or number."}, 400
        clash = find_doc(to)
        if clash and clash != name:
            return {"error": f"There's already a document called {clash}."}, 409
        if to != name:
            # a change of capitals only still needs a two-step rename on the Mac's disk
            tmp = doc_path(name).with_suffix(".renaming")
            doc_path(name).rename(tmp)
            tmp.rename(doc_path(to))
            rename_snapshots(name, to)
        remember_open(to)
        return doc_info(to), 200


def save_doc_as(name, to):
    """Copy a document to a new name and carry on in the copy. The first one stays as it is."""
    with SAVE_LOCK:
        to = clean_name(to)
        if not name or not doc_path(name).exists():
            return {"error": "That document doesn't exist any more."}, 404
        if not to:
            return {"error": "A document needs a name with at least one letter or number."}, 400
        clash = find_doc(to)
        if clash:
            return {"error": f"There's already a document called {clash}."}, 409
        write_doc(to, read_doc(name))
        remember_open(to)
        return doc_info(to), 200


def stamp():
    return time.strftime("%Y-%m-%d_%H%M%S")


def unique(path):
    # never overwrite an existing backup, even two in the same second
    n = 2
    while path.exists():
        path = path.with_name(f"{path.stem.rsplit('~', 1)[0]}~{n}{path.suffix}")
        n += 1
    return path


SNAP = re.compile(r"^(?P<name>.+)_\d{4}-\d{2}-\d{2}_\d{6}(?:_[a-z_]+)?(?:~\d+)?$")


def snapshots_of(name):
    # backups are named <document>_<date>_<time>.txt; conflict copies start with conflict_
    out = []
    for f in BACKUPS.glob("*.txt") if BACKUPS.exists() else []:
        m = SNAP.match(f.stem)
        if m and not f.stem.startswith("conflict_") and m.group("name") == name:
            out.append(f)
    return out


def snapshot(name, text, label=""):
    if not text.strip():
        return
    BACKUPS.mkdir(parents=True, exist_ok=True)
    unique(BACKUPS / f"{name}_{stamp()}{label}.txt").write_text(text, encoding="utf-8")
    prune_snapshots(name)


def rename_snapshots(name, to):
    # a renamed document keeps its earlier versions
    for f in snapshots_of(name):
        new = f.with_name(to + f.name[len(name):])
        try:
            f.rename(new if new.name.lower() == f.name.lower() else unique(new))
        except OSError:
            pass    # that copy stays under the old name; the document itself is renamed


# ---------- earlier versions (File > Earlier Versions…): the dated copies in backups ----------
VERSION_NOTES = {"saved_by_you": "saved by you", "before_big_cut": "before a big cut", "before_restore": "before a restore",
                 "server_start": "when Speakeasy started"}
SNAP_WHEN = re.compile(r"_(\d{4}-\d{2}-\d{2}_\d{6})(?:_([a-z_]+))?(?:~(\d+))?$")
NO_VERSION = {"error": "That version isn't there any more."}, 404


def list_versions(name):
    """A document's dated copies, newest first, leaving out repeats of the same text. Of
    several copies in a row with the same text, one saved with ⌘S is the one listed."""
    with SAVE_LOCK:
        if not name or not doc_path(name).exists():
            return {"error": "That document doesn't exist any more."}, 404
        found = []
        for f in snapshots_of(name):
            when, label, n = SNAP_WHEN.search(f.stem).groups()
            try:
                found.append((when, int(n or 1), label, f.name, f.read_text(encoding="utf-8")))
            except (OSError, UnicodeDecodeError):
                continue
        found.sort(key=lambda v: v[:2], reverse=True)
        out, newer = [], read_doc(name)      # copies that match what's there now aren't earlier
        same = None                          # the listed copy of the run being looked at
        for when, _, label, fname, text in found:
            if text != newer:
                same = None
            mine = label == "saved_by_you"
            if text != newer or (mine and not (same and same["note"] == VERSION_NOTES[label])):
                if same:
                    out.remove(same)
                same = {"id": fname, "when": time.mktime(time.strptime(when, "%Y-%m-%d_%H%M%S")),
                            "words": len(text.split()), "note": VERSION_NOTES.get(label, "")}
                out.append(same)
            newer = text
        return {"versions": out}, 200


def version_file(name, vid):
    # only ever one of this document's own copies, never any other path
    return next((f for f in snapshots_of(name or "") if f.name == vid), None)


def read_version(name, vid):
    with SAVE_LOCK:
        f = version_file(name, vid)
        return ({"text": f.read_text(encoding="utf-8")}, 200) if f else NO_VERSION


def save_version(name):
    """⌘S: keep a copy of the document as it is now, for good."""
    with SAVE_LOCK:
        if not name or not doc_path(name).exists():
            return {"error": "That document doesn't exist any more."}, 404
        text = read_doc(name)
        if not text.strip():
            return {"error": "There's nothing to save yet."}, 400
        mine = sorted(f for f in snapshots_of(name) if "_saved_by_you" in f.stem)
        if not mine or mine[-1].read_text(encoding="utf-8") != text:    # pressing it twice keeps one
            snapshot(name, text, "_saved_by_you")
        return {"saved": True}, 200


def restore_version(name, vid, base):
    """Put an earlier version back, after keeping a copy of what's there now."""
    with SAVE_LOCK:
        f = version_file(name, vid)
        if not f or not doc_path(name).exists():
            return NO_VERSION
        text, current = f.read_text(encoding="utf-8"), read_doc(name)
        if base != version_of(current):
            return {"error": "This document was changed somewhere else, so nothing was restored."}, 409
        if text != current:
            snapshot(name, current, "_before_restore")
            write_doc(name, text)
        return doc_info(name), 200


def open_version(name, vid):
    """Make a new document from an earlier version. The document it came from isn't touched."""
    with SAVE_LOCK:
        f = version_file(name, vid)
        if not f:
            return NO_VERSION
        when = time.strptime(SNAP_WHEN.search(f.stem).group(1), "%Y-%m-%d_%H%M%S")
        base = to = f"{name[:55].strip()} {time.strftime('%Y-%m-%d %H%M', when)}"
        n = 2
        while find_doc(to):
            to = f"{base} {n}"
            n += 1
        write_doc(to, f.read_text(encoding="utf-8"))
        remember_open(to)
        return doc_info(to), 200


def last_snapshot_age(name):
    snaps = [f.stat().st_mtime for f in snapshots_of(name)]
    return time.time() - max(snaps) if snaps else float("inf")


def prune_snapshots(name):
    # keep every snapshot from the last week; for older days keep only the last one of the
    # day. Conflict copies, and versions the person saved with ⌘S, are never deleted.
    cutoff = time.time() - KEEP_ALL_DAYS * 86400
    by_day = {}
    for f in snapshots_of(name):
        mt = f.stat().st_mtime
        if mt >= cutoff or "_saved_by_you" in f.stem:
            continue
        by_day.setdefault(time.strftime("%Y-%m-%d", time.localtime(mt)), []).append((mt, f))
    for files in by_day.values():
        files.sort()
        for _, f in files[:-1]:
            f.unlink()


def write_doc(name, text):
    DRAFTS.mkdir(parents=True, exist_ok=True)
    tmp = doc_path(name).with_suffix(".tmp")
    tmp.write_text(text, encoding="utf-8")
    tmp.replace(doc_path(name))  # atomic: a crash mid-save can't leave a half-written file


def save_doc(name, text, base):
    """Save only if the window saving it had the latest version. Never overwrite newer text."""
    with SAVE_LOCK:
        if not name or not doc_path(name).exists():
            # unknown or renamed document: keep the text, touch nothing else
            BACKUPS.mkdir(parents=True, exist_ok=True)
            path = unique(BACKUPS / f"conflict_{clean_name(name) or 'unnamed'}_{stamp()}.txt")
            path.write_text(text, encoding="utf-8")
            return {"conflict": True, "kept": str(path)}, 409
        current = read_doc(name)
        cur_version = version_of(current)
        if text == current:
            return {"saved": len(text), "version": cur_version}, 200
        if base != cur_version:
            # this window is out of date: keep its text in a separate file, touch nothing else
            BACKUPS.mkdir(parents=True, exist_ok=True)
            path = unique(BACKUPS / f"conflict_{name}_{stamp()}.txt")
            path.write_text(text, encoding="utf-8")
            return {"conflict": True, "kept": str(path), "version": cur_version}, 409
        if len(current) - len(text) > BIG_CUT:
            snapshot(name, current, "_before_big_cut")
        elif last_snapshot_age(name) >= SNAPSHOT_EVERY:
            snapshot(name, current)
        write_doc(name, text)
        return {"saved": len(text), "version": version_of(text)}, 200


def backup_docs():
    # each time the server starts, keep a dated copy of every document as it was
    for n in doc_names():
        snapshot(n, read_doc(n), "_server_start")


def load_settings():
    try:
        return json.loads(SETTINGS.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}


def save_settings(settings):
    tmp = SETTINGS.with_suffix(".tmp")
    tmp.write_text(json.dumps(settings, indent=2), encoding="utf-8")
    tmp.replace(SETTINGS)


def backup_folder():
    f = load_settings().get("backup_folder")
    return Path(f) if f else None


def backup_status():
    folder = backup_folder()
    return {"folder": str(folder) if folder else None, "last": BACKUP_STATE["last"],
            "error": BACKUP_STATE["error"] if folder else None}


def choose_backup_folder():
    """Show the Mac's folder picker, opened where Google Drive keeps its folders."""
    start = Path.home() / "Library" / "CloudStorage"
    if not start.exists():
        start = Path.home()
    script = (
        'tell me to activate\n'
        f'set f to choose folder with prompt "Choose where Speakeasy should back up your documents. '
        f'A folder called {BACKUP_SUBFOLDER} will be made inside it." '
        f'default location (POSIX file "{start}")\n'
        'POSIX path of f'
    )
    r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True)
    if r.returncode != 0:
        return {**backup_status(), "cancelled": True}, 200
    chosen = Path(r.stdout.strip())
    folder = chosen if chosen.name == BACKUP_SUBFOLDER else chosen / BACKUP_SUBFOLDER
    settings = load_settings(); settings["backup_folder"] = str(folder); save_settings(settings)
    BACKUP_STATE["last"] = None
    run_backup()
    return backup_status(), 200


def copy_if_changed(text, dest):
    data = text.encode("utf-8")
    if dest.exists() and dest.read_bytes() == data:
        return False
    tmp = dest.with_name(dest.name + ".tmp")
    tmp.write_bytes(data)
    tmp.replace(dest)
    return True


def run_backup():
    """Copy changed documents to the backup folder, plus one dated copy of everything per day.
    Never deletes anything there: a renamed or deleted document keeps its old copy."""
    folder = backup_folder()
    if not folder:
        return
    with BACKUP_LOCK:
        try:
            if not folder.parent.exists():
                raise OSError(f"The backup folder isn't there: {folder.parent}. Is Google Drive running and signed in?")
            folder.mkdir(exist_ok=True)
            with SAVE_LOCK:
                docs = {n: read_doc(n) for n in doc_names()}
            for name, text in docs.items():
                copy_if_changed(text, folder / f"{name}.txt")
            settings = load_settings()
            today = time.strftime("%Y-%m-%d")
            if settings.get("last_daily") != today and docs:
                day = folder / "daily" / today
                day.mkdir(parents=True, exist_ok=True)
                for name, text in docs.items():
                    copy_if_changed(text, day / f"{name}.txt")
                settings["last_daily"] = today
                save_settings(settings)
            BACKUP_STATE.update(last=time.time(), error=None)
        except OSError as e:
            BACKUP_STATE["error"] = str(e)


def backup_loop():
    while True:
        time.sleep(BACKUP_EVERY)
        run_backup()


def back_up_and_exit(signum, frame):
    """The app stops the server when it quits (after the page has saved): back up first,
    so the latest writing reaches the backup folder without waiting for the next launch."""
    try:
        run_backup()
    finally:
        os._exit(0)


def move_into(src, dest):
    """Move what's in src into dest, never replacing anything already there."""
    dest.mkdir(parents=True, exist_ok=True)
    for item in src.iterdir():
        target = dest / item.name
        if item.name == ".DS_Store":
            continue
        if not target.exists():
            shutil.move(str(item), str(target))
        elif item.is_dir() and target.is_dir():
            move_into(item, target)
    if [p.name for p in src.iterdir()] == [".DS_Store"]:
        (src / ".DS_Store").unlink()  # Finder's hidden view settings, nothing of yours
    try:
        src.rmdir()                  # only if it's empty now; anything left stays put
    except OSError:
        pass


def move_old_documents():
    """Documents used to live in the drafts folder next to the program. Move them to
    Documents/Speakeasy once, so they're all in the place people look."""
    if OLD_DRAFTS.is_dir() and OLD_DRAFTS.resolve() != DRAFTS.resolve():
        had = any(p.name != ".DS_Store" for p in OLD_DRAFTS.iterdir())
        move_into(OLD_DRAFTS, DRAFTS)
        if had:
            print(f"Documents moved to {DRAFTS}", flush=True)


if __name__ == "__main__":
    move_old_documents()
    if not CORRECTIONS.exists():
        CORRECTIONS.write_text(CORRECTIONS_START, encoding="utf-8")
    backup_docs()
    run_backup()
    threading.Thread(target=backup_loop, daemon=True).start()
    signal.signal(signal.SIGTERM, back_up_and_exit)
    signal.signal(signal.SIGINT, back_up_and_exit)
    if FIRST_RUN:
        print("First run: downloading Whisper large-v3-turbo (about 1.6 GB, one time only)...", flush=True)
    print("Loading Whisper large-v3-turbo (local)...", flush=True)
    warm_up()
    print(f"Ready: open http://127.0.0.1:{PORT}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()

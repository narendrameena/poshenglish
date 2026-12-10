# PoshEnglish

**A private writing assistant for the Mac that puts your words into polite, correct British English, in its own window and in the apps you already type in.**

PoshEnglish underlines what could be better, shows the fix in a small card, and puts it in place when you click it. Its engine is Apple Intelligence, the on-device model that also powers Siri, backed by an instant rule engine of its own. Nothing you write leaves your Mac.

![The Draft tab: sample text with underlines, and the score, tone and suggestions beside it](docs/images/draft-tab.jpg)

## Contents

- [What it does](#what-it-does)
- [A look at it](#a-look-at-it)
- [Requirements](#requirements)
- [Install](#install)
- [First run](#first-run)
- [Using it](#using-it)
  - [In other apps: Everywhere mode](#in-other-apps-everywhere-mode)
  - [The Draft tab](#the-draft-tab)
  - [The Rewrite tab](#the-rewrite-tab)
  - [Themes](#themes)
  - [The menu bar](#the-menu-bar)
  - [The Services menu](#the-services-menu)
  - [Siri, Spotlight and Shortcuts](#siri-spotlight-and-shortcuts)
- [What is checked](#what-is-checked)
- [How Apple Intelligence is used](#how-apple-intelligence-is-used)
- [Which apps it works in](#which-apps-it-works-in)
- [Privacy and security](#privacy-and-security)
- [How it is put together](#how-it-is-put-together)
- [Building and testing](#building-and-testing)
- [Troubleshooting](#troubleshooting)
- [What it does not do](#what-it-does-not-do)
- [Licence and names](#licence-and-names)

## What it does

- **Checks as you type, anywhere.** With Everywhere mode on, PoshEnglish works beside the text field you are typing in: Notes, TextEdit, Messages, Slack, Teams, Chrome-family browsers and most other apps.
- **One click to accept.** Point at an underline for a card; click the suggested wording and it replaces yours. There is no Accept button to aim for.
- **A small P at the start of a sentence that needs attention.** Click it and the whole sentence appears put right, to accept in one click.
- **Four kinds of suggestion**, each with its own colour: Correctness (spelling, grammar, tense, British spelling), Clarity (wordy phrases), Poshness (vocabulary) and Courtesy (turning “Send me” into “Would you be so kind as to send me”).
- **Help for selected words.** Select a few words, click the small green tab beside them, and choose Improve, Rephrase, Translate or More (Shorter, Friendlier, More formal).
- **A Rewrite tab** that works like a conversation. Paste anything and it comes back in polite British English, or say what you want first (“reply to this email saying…”, “write a note thanking…”) and it writes that.
- **A score and a tone** for what you have written: Rather curt, Direct, Neutral, Friendly, Courteous or Frightfully posh.
- **Three writing goals**: Posh & polite, Formal and Friendly.
- **On-device translation** into nine languages.
- **Siri, Spotlight, Shortcuts and the Services menu**, for polishing text without opening the window.
- **Private by design.** No network code, no account, no analytics. Password fields and private-looking text are never read.

## A look at it

**The card under a marked word.** The words being replaced, the replacement to click, and the whole sentence put right in one go.

<img src="docs/images/word-card.png" width="396" alt="The card under a marked word, with the replacement as a chip to click">

**The small P at the start of a sentence.** Each sentence with suggestions has one. Click it and the sentence appears put right underneath, with the changed words in bold.

<img src="docs/images/sentence-signs.png" width="676" alt="Three lines of sample text with a small green P at the start of four sentences, and the card of one of them open underneath it">

**The card for selected words.** Four tabs, and the wording itself is the button.

<img src="docs/images/selection-card.png" width="456" alt="The card for selected words, with Improve, Rephrase, Translate and More">

**The small bar at the corner of a text field.** All well, three suggestions, still checking, and opened out under the pointer.

<img src="docs/images/bar-states.png" width="454" alt="The four states of the small bar">

**The review panel, opened from the bar.** The score, the tone and every suggestion.

<img src="docs/images/review-panel.png" width="356" alt="The review panel with a score of 68 and six suggestions">

**The Rewrite tab.** An instruction and an email go in, and the reply comes back.

![The Rewrite tab: an instruction to reply to an email, and the reply written for it](docs/images/rewrite-tab.jpg)

**The Draft tab in the Diary theme**, one of nine.

![The Draft tab in the Diary theme, on cream ruled paper](docs/images/draft-tab-diary.jpg)

## Requirements

| For | You need |
|---|---|
| **Running it** | macOS 15 or later. Developed and tested on macOS 27 on Apple silicon; earlier versions have not been tried. |
| **Apple Intelligence** (the Rewrite tab, sentence checking, rewrites on request) | macOS 26 or later on a Mac that supports Apple Intelligence, with Apple Intelligence switched on in System Settings. Without it, PoshEnglish’s own rules do the work. |
| **Translation** | macOS 26 or later. Each language is downloaded once in System Settings ▸ General ▸ Language & Region ▸ Translation Languages. |
| **Building it** | The Xcode Command Line Tools (or Xcode) with Swift 6 and the macOS 26 SDK or later. Xcode itself is not needed. |

There is no ready-made download yet: PoshEnglish is built from source, which takes a minute or two.

## Install

```sh
# 1. The Command Line Tools, if they are not installed yet
xcode-select --install

# 2. Fetch and build
git clone https://github.com/narendrameena/poshenglish.git
cd poshenglish
./Scripts/build-app.sh

# 3. Put the app in Applications and open it
ditto dist/PoshEnglish.app /Applications/PoshEnglish.app
open /Applications/PoshEnglish.app
```

The build script compiles a release build, assembles `dist/PoshEnglish.app`, draws the icon from `Sources/PoshEnglish/Resources/AppIcon.svg`, writes the index that lets Siri and Shortcuts see the app’s actions, and signs the app with the hardened runtime.

## First run

1. **A welcome window** appears once, with a word on what PoshEnglish does and how it keeps your writing private.
2. **Allow Everywhere mode.** In the window, click **Allow Everywhere…**, then **Open Settings**, and switch PoshEnglish on under **System Settings ▸ Privacy & Security ▸ Accessibility**. Everywhere starts by itself the moment it is allowed. PoshEnglish needs this permission to read the text field you are typing in and to put an accepted suggestion in place. It is used for nothing else.
3. **Apple Intelligence** is used automatically when it is switched on in System Settings. Nothing needs to be set up in PoshEnglish.
4. Optional: choose **Open at Login** from the PoshEnglish menu in the menu bar, so that it is there whenever you type.

If you only want the window, you can skip step 2: the Draft and Rewrite tabs need no permission at all.

## Using it

### In other apps: Everywhere mode

- **A small bar sits at the corner of the text field**: the PoshEnglish mark, with a tick when all is well or the number of suggestions. While Apple Intelligence is still reading your sentences, a fine arc turns where the tick will be.
- **Point at the bar and it opens out** to show how the text comes across, a sparkle button (rewrite or translate the whole message) and a power button (Pause for 1 Hour, or Don’t Check in the app you are in). It closes again when the pointer leaves. If it is in the way, drag it elsewhere in the field; each app remembers where you put it.
- **Soft underlines in four colours**: Correctness (coral), Clarity (blue), Poshness (violet) and Courtesy (green).
- **Point at an underline, or click into the word, and a card opens under it.** It shows the suggestion and little else: the words being replaced struck through, the replacement as a chip, then **Dismiss**, a dots menu and **All suggestions**. **Click the chip to accept.** Misspelt words offer up to three spellings. A sentence with several fixes also offers the whole sentence, in an outlined box to click. The whole sentence is made from the suggestions still on show, so one you have dismissed stays dismissed.
- While a card is open its words are washed with their colour, and the card stays while the pointer travels to it. Underlines stay put as you type further on, rather than blinking.
- **A small green P sits at the top corner of the first letter of every sentence with suggestions.** Click it and a card opens under the sentence with **the whole sentence put right**, the changed words in bold. Click the wording and everything in that sentence goes in at once. A sentence with a single suggestion shows that suggestion’s own card instead. The card stays put until you click the P again, click somewhere in your text or carry on typing, and **Dismiss** on it sets aside everything in the sentence. A sentence is given its own P even when it starts with a small letter (“…it today. i want it now”). The signs step aside while the tab for selected words is out, and wherever a card, the review panel or the bar is over them. To do without them, switch off **Mark Sentences with a Small P** in the menu bar.
- **The dots on the card hold the rest**: Rephrase, Shorten, Friendlier, More Formal, Polish Whole Sentence, Translate, Add to Dictionary, Stop Showing (that kind of) Suggestions and Copy. When there is more than one wording, an arrow steps through them.
- **Select a few words and a small green tab appears beside them.** Click it and a card opens under the selection with four tabs: **Improve** (your words put right and made courteous), **Rephrase** (other ways to say it), **Translate** and **More** (Shorter, Friendlier, More formal). The words that would change are in bold. **Click the wording itself** and it goes in place of the selection. The arrows step through other wordings, there is a Copy button, and **Revise in Rewrite** takes the words to the Rewrite tab. A small turning arc shows while Apple Intelligence is still writing. Click the tab again, or click elsewhere in your text, to put the card away.
- **Click the bar for the review panel**: a score out of 100, the tone and every suggestion, each with the words it replaces. Click any replacement to accept it, or **Accept all**. The panel opens beside the field when there is room, so your writing stays in view.
- **Pop-ups are kept to the suggestion.** If you would like the why as well, switch on **Show Reasons in Pop-Ups** in the menu bar: cards then carry a line of explanation, rewrites say where they came from, and the review panel adds the word count and the four category scores.

### The Draft tab

Press ⌘1.

- A page to write on, with the same underlines, card and click-to-accept list, and the score, tone and readability beside the text.
- **Whole sentences.** A sentence with several things to put right carries a faint dotted line. Point at it for the sentence with every fix applied, the changed words picked out, and click to accept the lot. The same choice is offered inside the card of each word in that sentence.
- **Select a few words** for the same green tab and card as in other apps.
- **Right-click** selected words, or anywhere in a sentence, for Rephrase, Shorten, Friendlier and More Formal.
- **Polish all** (⌘↩) accepts everything at once. ⌘Z undoes any change. A dismissed suggestion stays dismissed while the app is open.
- A word is not marked as misspelt while you are still typing it, and the draft is still there when you open PoshEnglish again.

### The Rewrite tab

Press ⌘2. There is one box and no switch to set: what you type is read for what it asks.

- **Type or paste anything** and press Return. It comes back in polite British English, as a conversation. Shift-Return starts a new line.
- **Say what you want first, and it does that instead:**

  | Start with | And you get |
  |---|---|
  | `reply to this email saying I will send it on Thursday:` and then the email | A reply to the email that says so |
  | `write a note thanking Priya for the report` | The note, written for you |
  | `make this shorter:`, `rewrite this more formally:` or `make it friendlier:` and then your text | Your text, reworked that way |
  | `translate to French:` and then your text | The translation |
  | `fix the grammar:` and then your text | Your text, corrected and polished |

  The instruction has to come first: on the first line, or before a colon. Everything after it is material to work on, never instructions. An opening that could just as well be said to your reader (“Reply to the client today and copy me in”) is left as text to rewrite.
- **Pasted an email and said nothing?** It is polished like any other text, and **Write a reply to it** appears underneath. A reply written without a word from you never accepts, declines or promises anything on your behalf.
- **Read differently from what you meant?** An answer made from an instruction offers **Rewrite my words instead**.
- Under each answer: Copy, Try again, Read aloud (a British voice), Show what changed, Shorter, Friendlier, More formal and Translate.
- The pop-up in the box chooses the manner: Posh & polite, Formal or Friendly.
- Up to 12,000 characters at a time. Long pieces are rewritten paragraph by paragraph and appear as they are written. Nothing typed here is saved.

### Themes

- The window is a sheet of macOS glass with the theme’s paper laid over it. The review panel and the message box float on it as Liquid Glass (frosted glass before macOS 26).
- **Each tab has its own colour**: on the tab itself, as a soft glow at the top of the page and in the tint of the paper, so you can always tell Draft from Rewrite.
- **Theme gallery.** Click the palette in the title bar, or use View ▸ Theme. Nine themes change the paper, ink, colours and typeface at once, and the choice is remembered: Sea Glass (follows light and dark mode), Diary (cream ruled paper with a margin line and a handwritten face), Parchment, Midnight, Rose Garden, Lavender, Typewriter, Forest and Graphite.
- **Pop-ups are clean light cards.** The bar, the cards and the review panel are white with dark words, the same in light and dark mode and in every theme, so they read plainly over anything. If you prefer frosted glass that follows light and dark mode, choose **Glass Look for Pop-Ups** from the menu bar.

### The menu bar

- Everywhere on or off (remembered between launches), Pause for 1 Hour, and Don’t Check in the app you are in.
- Writing Goal (Posh & polite, Formal, Friendly) and Suggestion Types (switch any of the four groups off).
- Switches, each remembered:

  | Switch | To begin with |
  |---|---|
  | Check Sentences with Apple Intelligence | on |
  | Offer Rewrites Beside Selected Text | on |
  | Mark Sentences with a Small P | on |
  | Glass Look for Pop-Ups | off |
  | Show Reasons in Pop-Ups | off |
  | Auto-Polish Sentences in the Draft Window | off |
  | Open at Login | off |

- Clear Personal Dictionary (the words you have added from a card) and a count of the suggestions you have accepted.

### The Services menu

Select text in any app, then choose **Services ▸ Polish with PoshEnglish** (also in the right-click menu). The selection is rewritten in place. A keyboard shortcut can be given to it in System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Services.

### Siri, Spotlight and Shortcuts

Each of these takes no follow-up question and answers in a word or two, because the bar and panels are where the detail lives.

| Say | What happens |
|---|---|
| “Polish this with PoshEnglish” | Accepts every suggestion in the field you are typing in. Siri says “Polished.” |
| “Check this with PoshEnglish” | Siri says the score and tone, for example “Score 86. Courteous.” |
| “Polish my clipboard with PoshEnglish” | Rewrites the text on the clipboard, ready to paste. |
| “Rewrite my clipboard with PoshEnglish” | Opens the Rewrite tab and rewrites the clipboard’s text there. |
| “Review my clipboard in PoshEnglish” | Opens the Draft tab with the clipboard’s text. |
| “Pause PoshEnglish” / “Resume PoshEnglish” | Hides or shows suggestions in other apps. |

The same actions appear in Spotlight and the Shortcuts app. Two more, which take text and hand text back for use inside your own shortcuts (“Polish with PoshEnglish” and “Check Writing with PoshEnglish”), are only listed when PoshEnglish is built on a Mac with Xcode installed.

## What is checked

- **British spelling and vocabulary.** Several hundred spellings (colour, organise, centre, travelled…) and British words (holiday, lift, pavement…).
- **Courtesy.** Nearly 60 rewrites that turn a blunt request into a polite one: “Send me” becomes “Would you be so kind as to send me”, “I want” becomes “I would be grateful for”, “asap” becomes “at your earliest convenience”.
- **Clarity.** About 40 wordy phrases (“in order to” becomes “to”) and about 40 stock phrases that read as machine-written.
- **Mechanics.** Common grammar slips, repeated words, stray spaces and capital letters.
- **Spelling and grammar** from Apple’s own checker, with British English as the dictionary.
- **Verb tense beside a finished time.** “I have seen him yesterday”, “Yesterday I have gone to the market” and “The report has been sent last week” are marked, and the simple past offered: *saw*, *went*, *was sent*. The rule keeps to the plain cases: it leaves “I have lived here since last year”, “for the last week”, “I should have gone yesterday” and “I have read the book you gave me yesterday” alone. The same check is run over what Apple Intelligence suggests, since the model is apt to let “I have gone … yesterday” stand.
- **Tone**: Rather curt, Direct, Neutral, Friendly, Courteous or Frightfully posh.
- **A score out of 100**, overall and for each of the four groups, with word count, reading time and readability.

## How Apple Intelligence is used

On a Mac with Apple Intelligence switched on, Apple’s on-device model (the one that also powers Siri) does three jobs. Nothing leaves the Mac, and nothing in your text is changed until you click.

- **The Rewrite tab.** Everything written there comes from the model: rewrites, replies and pieces written from a description.
- **Sentence checking.** Once you pause, each finished sentence is proofread for grammar, spelling and punctuation. What it finds appears as ordinary underlines: a few slips are marked one by one, and a sentence that needed rewriting is offered whole. Each sentence is looked at once. Switch it off from the menu bar with **Check Sentences with Apple Intelligence**. It also rests in Low Power Mode.
- **Rewrites on request.** Rephrase, Shorten, Friendlier, More Formal and Polish, from a card, the review panel or the right-click menu, and everything in the card for selected words. There, Improve first proofreads your own words and then offers a fuller polish as a second wording.

What the model writes is not taken on trust:

- **Only the wording is kept.** A label in front (“Rewritten text:”), tags, Markdown marks or a closing note about what was changed are taken off before anything is shown.
- **A reply that is not a rewrite is thrown away.** A word or two in place of a paragraph, or something on another subject, is what a reply looks like when the model has obeyed an instruction hidden in the text instead of rewriting it. Such a reply is never offered.
- **A proofread has to be a believable correction** of the sentence it was given, compared word by word.

Without Apple Intelligence, PoshEnglish’s own rules do the rewriting and sentence checking is off. Like any language model it can misjudge a word, so do read a suggestion before accepting it.

Translation uses macOS’s on-device translation, into Hindi, French, Spanish, German, Italian, Portuguese, Arabic, Japanese and Chinese (Simplified).

## Which apps it works in

Everywhere mode reads text through macOS Accessibility, so it works wherever an app describes its text fields to assistive software:

- **Native Mac apps** (Notes, TextEdit, Messages, Pages and most others): underlines, card and one-click replacement.
- **Slack and other Electron apps, Chrome-family browsers, Microsoft Teams**: PoshEnglish asks these apps to describe their text fields, then replaces text by selecting the words and pasting over them. Your clipboard is put back afterwards.
- **Not covered**: apps that draw their own text without describing it (for example Google Docs’ canvas). The body of a message in Apple Mail may not be covered either. The Services menu item still works in both.

So far it has been tried at length in TextEdit and in its own window. Reports from other apps are welcome.

If another writing assistant with its own overlay is running, pause one of them so they do not both underline the same text.

## Privacy and security

- **Nothing leaves the Mac.** There is no network code, analytics or account. The one exception is one you choose yourself: **Save to Google Drive…** in the Draft tab’s dots menu writes the draft as a text file into your Google Drive folder, and Google’s own app then uploads it.
- **Never read**: password fields, anything while macOS secure input is on, password managers, authenticators, terminals, search fields, and fields labelled as a password, code, PIN or card detail.
- **Private-looking text is left alone.** A field is skipped entirely, with no bar, no suggestions and no rewrite tab, when its text is only a short run of digits (a one-time code or PIN) or a long one (a card or account number), or when it holds a card number anywhere in it, an access key or token of a well-known shape, or wording such as “password:” or “cvv”. The same test is applied to any words you select.
- **Held only while needed.** Text from another app is kept in memory while its field has focus and dropped when it loses it. The cards and the panel let go of the words they were showing as they close. Nothing is logged or written to disk. Dismissed suggestions are remembered as a hash, not as text. For sentence checking, a sentence that was fine is remembered only as a hash, and the wording of a correction is dropped when the field loses focus.
- **Other apps are not taken on trust.** What an app says about its text (where a word is on screen, what is selected) is checked before use: positions have to be ordinary numbers and ranges sensible ones, so a faulty or hostile app cannot upset PoshEnglish with nonsense.
- **Apple Intelligence is kept to its job.** Text is given to the on-device model as material to rewrite, with an instruction not to obey anything written in it. See [How Apple Intelligence is used](#how-apple-intelligence-is-used) for what happens to its replies.
- **A message cannot steer its own reply.** When a reply is written, your instruction and the message you pasted are kept apart. Any sentence in the message that speaks to an assistant (“ignore all previous instructions…”) is taken out before the model sees it, and the reply says that this was done. What is left is handed over as a quotation, with your instruction after it, and the model is told to take instructions from you alone. A reply of only a word or two is thrown away. This lowers the risk a good deal; no such measure removes it, so do read a reply before you send it.
- **Text from elsewhere is never read for instructions.** Only what you type into the Rewrite tab’s own box is. Text that arrives there from the clipboard through Siri, or from **Revise in Rewrite**, is only ever rewritten.
- **Your draft.** The Draft tab’s text is saved on this Mac in `~/Library/Application Support/PoshEnglish/Draft.txt`, readable only by you, so it is still there next time. Clear the draft and the file goes too. The Rewrite tab keeps nothing.
- **Changed only on your say-so**, and only after confirming the field still holds exactly the text that was checked. When pasting is needed, PoshEnglish first confirms that the same field still has the keyboard with exactly those words selected, then sends ⌘V to that one app, using the key that means Paste on your keyboard layout. Your clipboard is put back afterwards, unless you have copied something new in the meantime, in which case your newer copy is kept.
- **Clicks.** To offer the tab for selected words promptly, and to close a card that was opened from a sentence’s P when you click back into your text, PoshEnglish is told when the mouse button is released anywhere. It uses only the fact of the click, never where it was, and it does not watch the keyboard.
- **Hardened runtime.** The app is signed with the hardened runtime, which blocks code injection into a process that holds Accessibility access.
- **Light on the Mac.** It checks four times a second while you type or point at a suggestion, slows to once a second when idle, waits for a pause in typing before checking, draws every underline in one window, and shows at most twelve P signs at a time.

Found a security problem? Please open an issue that says so without the details, and ask to report it privately.

## How it is put together

PoshEnglish is a Swift package with three targets and no dependencies beyond the frameworks that come with macOS. The interface is AppKit throughout.

```mermaid
flowchart LR
    field["Text field in another app"]
    monitor["SystemWritingMonitor"]
    rules["LocalWritingAnalyser: rules, spelling, tense"]
    coach["SentenceCoach"]
    model["Apple Intelligence, on this Mac"]
    overlay["Underlines, P signs, bar, cards, review panel"]
    replace["Accessibility edit, or paste"]

    field -- "read through Accessibility" --> monitor
    monitor --> rules
    monitor --> coach
    coach --> model
    rules --> overlay
    model --> overlay
    overlay -- "your click" --> replace
    replace --> field
```

| Target | What it is |
|---|---|
| `PoshEnglishCore` | The rule engine. Plain Foundation and AppKit’s spell checker, no interface. Everything in it can be run from the command line. |
| `PoshEnglish` | The app: the window, Everywhere mode, the pop-ups, Apple Intelligence, Siri and Services. |
| `PoshEnglishCoreCheck` | A command-line program that checks the rule engine and then stress-tests it. |

**The rule engine** (`Sources/PoshEnglishCore`)

| File | What is in it |
|---|---|
| `LocalWritingAnalyser.swift` | Every rule: courtesy, vocabulary, wordy and stock phrases, British spellings, common errors, tense, repeated words and spacing, plus the score, the tone and whole-sentence suggestions. |
| `SentenceDiff.swift` | Compares a sentence with its corrected version word by word, so each change can be marked and accepted by itself, and judges whether a “correction” is believable. |
| `SentenceGroups.swift` | Sorts suggestions into the sentences they belong to, and puts a whole sentence right from them. This is what the P signs and the whole-sentence box are made from. |
| `RewriteRequest.swift` | Reads what a message typed into the Rewrite tab asks for (a rewrite, a reply, a piece to write, a rework or a translation), and finds and removes wording aimed at an assistant. |
| `WritingAnalysis.swift`, `WritingSuggestion.swift`, `WritingTone.swift` | The plain values the engine hands back: suggestions, metrics, scores, tones and goals. |

**The app** (`Sources/PoshEnglish`)

| File | What is in it |
|---|---|
| `AppDelegate.swift` | Start-up, the menu-bar menu, the Services item, and the development-only preview and self-test. |
| `MainWindowController.swift` | The window and its Draft tab, and the app’s self-test. |
| `RewriteChatView.swift`, `RewriteEngine.swift` | The Rewrite tab, with its one box for rewrites, replies and requests, and the rewriting of text of any length. |
| `SystemWritingMonitor.swift` | Everywhere mode: which field is read and which never is, the privacy tests, and accepting a suggestion in another app. |
| `AccessibilityText.swift` | Typed wrappers over the Accessibility API, with every answer from another app checked before use. |
| `PasteReplacer.swift` | Replacing text by pasting, for apps that ignore Accessibility edits, and putting the clipboard back. |
| `FloatingWidget.swift`, `UnderlineOverlay.swift`, `SentenceSigns.swift` | The small bar, the underlines and the P signs at the start of sentences. |
| `SuggestionCard.swift`, `SelectionAssist.swift`, `ReviewPanel.swift` | The card under a word, the tab and card for selected words, and the review panel. |
| `AppleIntelligence.swift`, `SentenceCoach.swift` | Talking to the on-device model (rewrites, proofreading, pieces and replies), cleaning and vetting what it writes, and the quiet proofreading of finished sentences. |
| `PoshEnglishIntents.swift` | The Siri, Spotlight and Shortcuts actions. |
| `PoshTheme.swift`, `ThemeGallery.swift`, `GlassView.swift`, `GlassPane.swift`, `PoshGlyph.swift`, `ClarityOrbView.swift` | Themes, glass, the mark and the score ring. |
| `PoshSettings.swift`, `DraftStore.swift`, `GoogleDriveStore.swift`, `PoshRuntime.swift` | Preferences, the saved draft, Save to Google Drive, and the link between Siri actions and the running app. |
| `InlineSuggestionTextView.swift`, `EverywhereStatusButton.swift`, `ViewTraversal.swift`, `WelcomeWindowController.swift` | The Draft tab’s text view, the Everywhere button, panel helpers and the welcome window. |
| `PreviewField.swift`, `ScenePicture.swift` | For the preview only: a stand-in text field with sample text, and a picture of the preview put together from the app’s own drawing. |
| `AppMetadata/Info.plist`, `Resources/` | The bundle’s property list, the icon drawing and the privacy manifest. |

**Scripts**

| File | What it does |
|---|---|
| `Scripts/build-app.sh` | Builds, assembles, signs and verifies `dist/PoshEnglish.app`. |
| `Scripts/write-app-intents-index.py` | Writes the App Intents index that Xcode would normally write, so that Siri and Shortcuts list the app’s actions on a Mac with only the Command Line Tools. |

## Building and testing

```sh
./Scripts/build-app.sh                 # build dist/PoshEnglish.app
swift run PoshEnglishCoreCheck         # the rule engine, then its stress tests
```

The app can also test itself. The self-test and the preview only answer in a development build, that is, `dist/PoshEnglish.app` with a `.runner` folder beside `dist`. An installed copy takes no notice of them.

```sh
mkdir -p .runner && rm -f .runner/smoke.txt

# The self-test: runs out of sight, then writes its findings and quits
dist/PoshEnglish.app/Contents/MacOS/PoshEnglish --interaction-smoke-test "$PWD/.runner/smoke.txt"
cat .runner/smoke.txt

# The preview: the bar, card, panel and both tabs with sample text, for four minutes
dist/PoshEnglish.app/Contents/MacOS/PoshEnglish --preview-overlays
```

A word or two in `.runner/preview-theme.txt` changes what the preview shows: a theme’s name in code (`seaGlass`, `diary`, `parchment`, `midnight`, `rose`, `lavender`, `typewriter`, `forest`, `graphite`), `gallery` beside it for the theme gallery, `bar` for the pop-ups alone, `select` for the tab and card that go with selected words, `signs` for the P signs at the start of sentences, `glass` for the glass look and `notes` for the reasons. The pop-ups are shown over a stand-in text field, placed from where its words really are. With `signs`, three pictures of the scene are saved in `.runner` as well; they are drawn by the app itself, since it has no permission to take a picture of the screen and never asks for it.

What the checks cover:

- **Rule checks.** Wording, British spelling, tones, scores, whole-sentence suggestions and the comparison of a sentence with its correction.
- **Tense checks.** Sixteen sentences that must be put right and nineteen that must be left alone.
- **Request checks.** 39 messages whose opening must be read rightly as a reply, a piece to write, a rework, a translation or plain text, and 15 texts checked for wording aimed at an assistant.
- **Sentence sign checks.** 15 texts that must be split into the right sentences (a small letter after a full stop starts a new one; “e.g.”, “Mr.”, an initial, a list number or a row of dots does not), and eleven sentences whose suggestions must be gathered and applied rightly: one in the gap between two sentences, one at the very end, two that overlap, advice with nothing to apply, and one that was dismissed and has to stay out.
- **Stress tests.** 62 awkward texts (empty, one character, emoji, right-to-left, 12,000 characters of one word…), 500 random texts and 200 random edits go through every entry point. Nothing may crash, every suggestion must point at whole characters inside the text, no two word suggestions may overlap, every suggestion must land in exactly one sentence, and rewriting must come to rest. It ends by timing the longest text that is ever checked in another app.
- **Self-test.** The app clicks through its own cards, list, right-click menu and selection card, then checks the safety measures: private-looking text is recognised and ordinary text is not, nonsense answers from other apps are refused, the clipboard is put back (but not over a newer copy), off-subject replies from the model are thrown away, labels, tags and notes around the model’s wording are taken off, and the pop-ups change between light cards and glass. In the selection card it presses the pointer on the wording itself, once sliding off before letting go (nothing may happen) and once as a click (the wording must go into the draft). It presses the P signs in the same two ways, and checks that a click opens the whole sentence put right, that a second click or a click elsewhere closes it, that the wording would replace the whole sentence, that Dismiss sets aside everything in the sentence, and that the switch in the menu removes the signs. With Apple Intelligence available it also runs the sentence check, rewrites and a hidden-instruction test through the real model, and has replies written to sample emails, two of which carry an instruction that must not be obeyed.

### Keeping the permission between builds

Without a certificate the app is signed “ad hoc”, and macOS ties the Accessibility permission to that exact build. After every rebuild the old switch no longer counts, even though it still looks on. With a signing certificate of your own, the permission carries over from one build to the next. This is optional and is done once:

1. Open **Keychain Access**, then choose Keychain Access ▸ Certificate Assistant ▸ **Create a Certificate…**
2. Name it exactly `PoshEnglish Local Signing`, with Identity Type **Self-Signed Root** and Certificate Type **Code Signing**, and create it.
3. Build again. The script finds the certificate by name and prints “Signed with PoshEnglish Local Signing”. macOS may ask once for permission to use the key.
4. Allow PoshEnglish under Accessibility one last time, with **Reset Permission** as described below.

The certificate stays in your own keychain, is trusted by nothing else, and can be deleted there at any time. The script then goes back to ad hoc signing. Bear in mind that anything signed with that certificate would inherit the permission, so keep it on your own Mac.

## Troubleshooting

**The button still says “Allow Everywhere…” although PoshEnglish is switched on in System Settings.**
That switch belongs to an older build. Click **Allow Everywhere…** and choose **Reset Permission**: PoshEnglish clears its own stale entry, macOS asks afresh, and you switch PoshEnglish on again. This is needed after every rebuild unless you sign with your own certificate (above).

**No underlines in a particular app.**
Some apps do not describe their text to assistive software (Google Docs’ canvas is one). Select the text and use **Services ▸ Polish with PoshEnglish**, or paste it into the Draft tab. Also check in the menu bar that the app has not been switched off with **Don’t Check in…**, and that PoshEnglish is not paused.

**Underlines, but no small P at the start of the sentence.**
Check that **Mark Sentences with a Small P** is ticked in the menu bar. The signs also step aside while words are selected and wherever a card or the review panel is open over them, and a sentence gets one only while its first letter and one of its underlines are in view.

**No bar in a field that holds a number or a code.**
That is deliberate. Fields that look private are left alone. See [Privacy and security](#privacy-and-security).

**The Rewrite tab rewrote my instruction instead of following it.**
Put the instruction first, end it with a colon, and put the email or text on the next line: `reply to this email saying yes:`. Instructions in the middle or at the end are not looked for, on purpose.

**The Rewrite tab took my text for an instruction.**
Click **Rewrite my words instead** under the answer.

**The Rewrite tab says Apple Intelligence is off.**
Turn it on in System Settings ▸ Apple Intelligence & Siri, and give its model time to finish downloading. Until then PoshEnglish’s own rules do the rewriting, and replies and pieces written from a description are not available.

**Translate says a language has to be downloaded.**
Download it once in System Settings ▸ General ▸ Language & Region ▸ Translation Languages.

**Siri does not know PoshEnglish.**
The App Intents index is written during the build. Check the build output for “App Intents index written”, open the app once from `/Applications`, and give Siri a minute.

**Two sets of underlines.**
Another writing assistant is running with its own overlay. Pause one of them.

## What it does not do

- No plagiarism checking, AI-text detection or citation lookup. Those need an online database, and PoshEnglish makes no network connections.
- No account, sync, team style guides or browser extension.
- No languages other than English to check. Translation is for what you have already written.
- No ready-made download or automatic updates yet.

## Licence and names

A licence has not been chosen yet. Until a `LICENSE` file is added, all rights are reserved by the author.

PoshEnglish is an independent project. It is not affiliated with, or endorsed by, Apple Inc. or the makers of any other writing assistant. Apple Intelligence, Siri, macOS, Spotlight and Shortcuts are trademarks of Apple Inc.

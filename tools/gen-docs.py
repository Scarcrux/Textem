#!/usr/bin/env python3
"""Generates the Textem user guides and public release history.

Run from the repository root:  python3 -I tools/gen-docs.py
(--check only compares; the pre-commit hook runs that.)
Every UI name below must match the app (Sources/scarcrux-textem/MainMenu.swift,
SettingsView.swift, StatusItemController.swift). Edit the content here, not the
generated HTML.
"""
import html, pathlib

SITE = "https://textem.scarcrux.com"
UPDATED = "2027-01-01"
OUT = pathlib.Path("docs/docs")

GROUPS = [
    ("start", "Start here", ["install", "sign-in"]),
    ("everyday", "Everyday use", ["notifications", "codes", "downloads", "accounts-shortcuts"]),
    ("yours", "Make it yours", ["settings", "privacy-offline"]),
    ("help", "Help", ["troubleshooting"]),
]

def shot(name, alt, caption, narrow=False, dark=True):
    source = f'<source srcset="/media/{name}-dark.png" media="(prefers-color-scheme: dark)">' if dark else ""
    src = f"/media/{name}-light.png" if dark else f"/media/{name}.png"
    cls = "shot narrow" if narrow else "shot"
    return (f'<figure class="{cls}"><picture>{source}<img src="{src}" alt="{html.escape(alt)}" loading="eager"></picture>'
            f'<figcaption>{caption}</figcaption></figure>')

def k(*keys):
    return "".join(f"<kbd>{key}</kbd>" for key in keys)

PAGES = {
"install": dict(
    title="Install Textem",
    lead="Download the signed app, move it to Applications, and allow notifications.",
    sections=[
    ("Before you start", """
<ul><li>A Mac with <strong>macOS 13 (Ventura) or later</strong>, Apple silicon or Intel.</li>
<li>An <strong>Android phone with Google Messages</strong>, signed in to a Google account.</li>
<li>Multiple Google accounts need macOS 14 or later; Textem Codes in AutoFill needs macOS 15 or later.</li></ul>
<p>Textem is a free, unofficial macOS wrapper for Google Messages for web. It shows Google's own web client in a Mac window and adds notifications, a Dock badge, shortcuts and more.</p>"""),
    ("Download and install", """
<ol><li><a href="https://github.com/Scarcrux/Textem/releases/latest/download/Textem.dmg">Download Textem.dmg</a>.</li>
<li>Open the disk image and drag <strong>Textem</strong> onto <strong>Applications</strong>.</li>
<li>Open Textem from Applications. It is signed with a Developer ID and notarized by Apple, so it opens without a security warning.</li></ol>"""),
    ("Allow notifications", """
<p>The first time Textem runs, macOS asks whether it may send notifications. Choose <strong>Allow</strong> so new texts show up as banners you can reply to. You can change this later in System Settings &gt; Notifications &gt; Textem.</p>"""),
    ("Keep it up to date", """
<p>While it is open, Textem checks for a new version once a day and asks before installing anything. To check now, choose <strong>Textem &gt; Check for Updates…</strong>. To turn the daily check off, open <strong>Textem &gt; Settings…</strong> (""" + k("⌘", ",") + """) and switch off <strong>Automatically check for updates</strong>.</p>"""),
    ],
    related=["sign-in", "notifications", "troubleshooting"]),

"sign-in": dict(
    title="Sign in and pair with your phone",
    lead="Connect Textem to Google Messages on your phone. You only do this once.",
    sections=[
    ("Don't use a passkey", """
<div class="callout warn"><p><strong>Passkeys can't work inside Textem.</strong> Apple only lets an app use passkeys for websites it owns, and Textem doesn't own google.com. When Google asks how to sign in, choose <strong>Enter your password</strong>, and pick a non-passkey second step.</p></div>"""),
    ("Pair", """
<p>Textem shows these steps the first time it opens. You can see them again any time with <strong>Help &gt; Sign-in Help…</strong>.</p>
""" + shot("onboarding", "Textem's sign-in guide with four pairing steps", "Textem's built-in sign-in guide.", narrow=True) + """
<ol><li>On your phone, open <strong>Google Messages</strong>, tap your <strong>account menu</strong> (top right), then <strong>Device pairing</strong>.</li>
<li>In Textem, sign in with the <strong>same Google account</strong> and choose <strong>Enter your password</strong>.</li>
<li>For the second step, choose a Google prompt ("Tap Yes"), an SMS or email code, or an authenticator app.</li>
<li>Your phone shows three emoji. Tap the one that matches what Textem shows.</li></ol>
<p>Textem then stays signed in across restarts.</p>"""),
    ("One computer at a time", """
<p>Google allows one active computer per account. If you open Messages for web in a browser or on another computer, that one becomes active and Textem disconnects. To switch back, press """ + k("⇧", "⌘", "R") + """ (<strong>View &gt; Reload from Origin</strong>).</p>"""),
    ],
    related=["install", "troubleshooting", "accounts-shortcuts"]),

"notifications": dict(
    title="Notifications and quick replies",
    lead="See new texts as notifications, reply without opening Textem, and control what a banner shows.",
    sections=[
    ("New-message notifications", """
<p>When a text arrives and Textem isn't the frontmost app, a notification shows the sender and the message. Click it to open that exact conversation. The Dock icon and the menu-bar icon show your unread count.</p>"""),
    ("Read or mute a conversation", """
<p>While Textem is in the background, choose <strong>Mark as Read</strong> on a notification. Textem briefly selects that conversation and returns to your previous view. If a draft or an interruption prevents confirmation, check the conversation in Textem.</p>
<p>To read everything at once, choose <strong>Mark All as Read…</strong> from the File, Dock or menu-bar menu. Textem asks first, then opens each unread conversation that is loaded in the list. Senders may see read receipts.</p>
<p>Choose <strong>Mute for 1 Hour</strong> to silence that conversation on this Mac. Other conversations can still notify you.</p>"""),
    ("Reply from the notification", """
<ol><li>Hover over the notification and click <strong>Reply</strong>.</li>
<li>Type your reply and press Return.</li></ol>
<p>Textem sends it to the conversation the notification came from, even if a different one is open. If Textem is locked, unlock it first. If Textem locks while a reply is sending, check its status after unlocking. When the status is unknown, check the conversation before resending.</p>"""),
    ("Mute or hide what banners show", """
<p>In <strong>Textem &gt; Settings…</strong>, under <strong>Notifications</strong>:</p>
<ul><li><strong>Mute notifications</strong> stops banners. The Dock badge still updates.</li>
<li><strong>Hide sender and message preview</strong> shows only "New message".</li></ul>
<p>Mute is also in the menu-bar icon's menu.</p>"""),
    ("Sound and Dock bounce", """
<p>In <strong>Textem &gt; Settings…</strong>, under <strong>Notifications</strong>:</p>
<ul><li><strong>Sound</strong>: choose <strong>Default</strong>, <strong>None</strong>, or one of the Mac's built-in sounds. Textem plays each one as you pick it.</li>
<li><strong>Choose Audio File…</strong> uses your own sound: a readable audio clip shorter than 30 seconds. It then appears in the Sound menu.</li>
<li><strong>Bounce the Dock icon</strong>: <strong>Off</strong>, <strong>Once</strong>, or <strong>Until I open Textem</strong>, when a message arrives while Textem is in the background. It isn't available with <strong>Menu bar only</strong>, which hides the Dock icon.</li></ul>
<p>macOS Notifications settings and Focus can still silence sounds.</p>"""),
    ("Test that notifications work", """
<p>Choose <strong>Help &gt; Diagnostics &gt; Send Test Notification</strong>. If no banner appears, see <a href="/docs/troubleshooting/#no-notifications">No notifications</a>.</p>"""),
    ],
    related=["codes", "privacy-offline", "troubleshooting"]),

"codes": dict(
    title="Verification codes",
    lead="Copy a code from a text in one click, or pick it from AutoFill in Safari.",
    sections=[
    ("Copy Code on the notification", """
<p>When a text with a verification code arrives, its notification gets a <strong>Copy Code</strong> button. Click it, then paste where you need the code.</p>
<ul><li>A code can be copied for <strong>3 minutes</strong> after it arrives.</li>
<li>Codes stay in memory only, and are copied marked as private so clipboard managers that respect that don't save them.</li>
<li>To copy the most recent code at any time, choose <strong>Edit &gt; Copy Latest Code</strong> (""" + k("⇧", "⌘", "C") + """).</li>
<li>To turn the button off: <strong>Textem &gt; Settings…</strong> &gt; <strong>Verification Codes</strong> &gt; <strong>Copy Code button in notifications</strong>.</li></ul>
<p>Detection is cautious: it needs verification wording and exactly one 4–8 digit code, and ignores your own messages, promo codes, phone numbers and amounts. Notifications only offer newly received codes.</p>"""),
    ("Copy codes automatically", """
<p>Turn on <strong>Copy codes automatically</strong> in <strong>Settings &gt; Verification Codes</strong> to copy each new code as soon as it arrives, ready to paste. It's off by default.</p>
<ul><li>Textem clears the code from the clipboard after a minute, unless you've copied something else since.</li>
<li>Other apps can read the clipboard in the meantime, so leave this off if that concerns you.</li>
<li>It never copies while Textem is locked.</li></ul>"""),
    ("Copy from a conversation or another app", """
<p>If the open conversation contains a detected verification code, choose <strong>Copy Code</strong> or use <strong>Show Message</strong> to find the original text. Check the age before using the code. The bar goes away when a newer message arrives or you reply.</p>
<p>To copy a fresh code while you are in another app, turn on <strong>Global Copy Latest Code shortcut</strong> in <strong>Settings &gt; Verification Codes</strong>. Choose <strong>Change Shortcut…</strong>, press a letter or number with at least two modifiers including Command or Control, then click <strong>Save</strong>. The global shortcut uses codes received in the active Textem account in the last three minutes.</p>"""),
    ("Textem Codes in AutoFill <span class=\"badge\">Experimental · macOS 15+</span>", """
<p>Textem can also offer fresh codes in Safari's AutoFill, the way Apple's Messages app does. This is experimental and hasn't yet been confirmed showing up in every app.</p>
<ol><li>Open <strong>System Settings &gt; General &gt; AutoFill &amp; Passwords</strong> and turn on <strong>Textem Codes</strong>.</li>
<li>In <strong>Textem &gt; Settings…</strong> &gt; <strong>Verification Codes</strong>, turn on <strong>AutoFill verification codes (Experimental)</strong>.</li>
<li>When a site asks for a code, click the code field, open AutoFill and choose <strong>Textem Codes</strong>, then the code.</li></ol>
""" + shot("autofill-list", "The Textem Codes sheet listing two recent codes with Fill buttons", "Choosing a code from Textem Codes.", narrow=True) + """
<p>If the text ends in the form <code>@example.com #123456</code>, macOS can also suggest that code directly on example.com. Apple's own "From Messages" suggestions only read Apple's Messages and Mail apps, so Textem uses Apple's AutoFill provider system instead.</p>"""),
    ],
    related=["notifications", "privacy-offline", "troubleshooting"]),

"downloads": dict(
    title="Save photos and attachments",
    lead="Save pictures and files from a conversation to the folder you choose.",
    sections=[
    ("Save a photo or file", """
<ul><li><strong>A photo:</strong> Control-click it (or right-click) and choose <strong>Download Image</strong>.</li>
<li><strong>A file attachment</strong>, such as a PDF: click the download arrow on the attachment in the conversation.</li></ul>
<p>Textem saves it to your downloads folder, and macOS marks it as downloaded from the internet, the same as a file saved in Safari.</p>"""),
    ("Choose where files go", """
<p>In <strong>Textem &gt; Settings…</strong>, under <strong>Downloads</strong>, set <strong>Save downloads to</strong>:</p>
<ul><li><strong>Downloads</strong>: your Downloads folder (the default).</li>
<li><strong>Ask each time</strong>: Textem shows a save window so you pick the name and place.</li>
<li><strong>Other folder</strong>: click <strong>Choose…</strong> and pick a folder. Until you do, files go to Downloads.</li></ul>"""),
    ("Saving the same file again", """
<p>Textem never replaces a file. If a file with the same name is already there, the new copy gets a number, such as <code>Receipt 2.pdf</code>, so you keep both.</p>"""),
    ("When saving is off", """
<p>Nothing is saved while Textem is locked or in <strong>Offline Mode</strong>. Unlock Textem, or choose <strong>Go Online</strong>, and try again. Only Google Messages itself can start a download inside Textem.</p>"""),
    ],
    related=["privacy-offline", "notifications", "troubleshooting"]),

"accounts-shortcuts": dict(
    title="Accounts, menu bar and shortcuts",
    lead="Use more than one Google account, run Textem from the menu bar, and learn the shortcuts.",
    sections=[
    ("Multiple Google accounts", """
<p>On macOS 14 or later, use the <strong>Accounts</strong> menu to <strong>Add Account…</strong>, switch between accounts, <strong>Rename Current Account…</strong> or <strong>Remove Current Account…</strong>. Each account keeps its own separate session, so you pair each one once.</p>"""),
    ("Menu bar and background", """
<p>The menu-bar icon shows your unread count. Its menu has <strong>Show Textem</strong>, your accounts, <strong>Settings…</strong>, and quick switches for <strong>Launch at Login</strong>, <strong>Menu Bar Only</strong>, <strong>Mute Notifications</strong> and <strong>Quit When Window Closed</strong>.</p>
<p>The same choices are in <strong>Textem &gt; Settings…</strong> under <strong>General</strong>: <strong>Launch at login</strong>, <strong>Start hidden</strong>, <strong>Menu bar only</strong> (hides the Dock icon) and <strong>Quit when the window is closed</strong>.</p>
""" + shot("settings", "Textem Settings with General, Updates, Notifications and Verification Codes", "Textem's Settings window.", narrow=True)),
    ("Keyboard shortcuts", """
<table class="keys"><thead><tr><th>Action</th><th>Shortcut</th></tr></thead><tbody>
<tr><td>Show or hide Textem from any app</td><td>""" + k("⌥", "⌘", "M") + """</td></tr>
<tr><td>New conversation</td><td>""" + k("⌘", "N") + """</td></tr>
<tr><td>Copy latest verification code (in Textem)</td><td>""" + k("⇧", "⌘", "C") + """</td></tr>
<tr><td>Copy latest verification code from any app (off by default; turn on and change it in Settings)</td><td>""" + k("⌃", "⌥", "⌘", "C") + """</td></tr>
<tr><td>Find on page / next / previous</td><td>""" + k("⌘", "F") + " " + k("⌘", "G") + " " + k("⇧", "⌘", "G") + """</td></tr>
<tr><td>Zoom in / out / actual size</td><td>""" + k("⌘", "+") + " " + k("⌘", "−") + " " + k("⌘", "0") + """</td></tr>
<tr><td>Reload / reload from origin (reconnect)</td><td>""" + k("⌘", "R") + " " + k("⇧", "⌘", "R") + """</td></tr>
<tr><td>Settings</td><td>""" + k("⌘", ",") + """</td></tr>
</tbody></table>
<p><strong>Window &gt; Always on Top</strong> keeps Textem above other windows.</p>"""),
    ],
    related=["notifications", "privacy-offline", "install"]),

"settings": dict(
    title="Settings at a glance",
    lead="Every Textem setting in one place, with links to the guide that explains it.",
    sections=[
    ("Open Settings", """
<p>Choose <strong>Textem &gt; Settings…</strong> (""" + k("⌘", ",") + """) or <strong>Settings…</strong> in the menu-bar icon's menu. Changes apply right away.</p>"""),
    ("General", """
<table class="keys"><thead><tr><th>Setting</th><th>What it does</th></tr></thead><tbody><tr><td><strong>Launch at login</strong></td><td>Opens Textem when you log in to your Mac.</td></tr><tr><td><strong>Start hidden</strong></td><td>Opens into the menu bar without a window.</td></tr><tr><td><strong>Menu bar only</strong></td><td>Hides the Dock icon; Textem stays in the menu bar.</td></tr><tr><td><strong>Quit when the window is closed</strong></td><td>Closing the window quits Textem instead of leaving it running.</td></tr></tbody></table><p>More: <a href="/docs/accounts-shortcuts/#menu-bar-and-background">Menu bar and background</a>.</p>"""),
    ("Updates", """
<table class="keys"><thead><tr><th>Setting</th><th>What it does</th></tr></thead><tbody><tr><td><strong>Automatically check for updates</strong></td><td>Checks once a day and asks before installing.</td></tr><tr><td><strong>Check for Updates…</strong></td><td>Checks now.</td></tr></tbody></table><p>More: <a href="/docs/install/#keep-it-up-to-date">Keep it up to date</a>.</p>"""),
    ("Notifications", """
<table class="keys"><thead><tr><th>Setting</th><th>What it does</th></tr></thead><tbody><tr><td><strong>Mute notifications</strong></td><td>Stops banners; the Dock badge still updates.</td></tr><tr><td><strong>Hide sender and message preview</strong></td><td>Banners say only “New message”.</td></tr><tr><td><strong>Sound</strong></td><td>Default, None, a built-in Mac sound, or your own.</td></tr><tr><td><strong>Choose Audio File…</strong></td><td>Adds your own sound, shorter than 30 seconds.</td></tr><tr><td><strong>Bounce the Dock icon</strong></td><td>Off, Once, or Until I open Textem, for messages that arrive while Textem is in the background.</td></tr></tbody></table><p>More: <a href="/docs/notifications/">Notifications and quick replies</a>.</p>"""),
    ("Verification Codes", """
<table class="keys"><thead><tr><th>Setting</th><th>What it does</th></tr></thead><tbody><tr><td><strong>Copy Code button in notifications</strong></td><td>Adds Copy Code to notifications for texts with a code.</td></tr><tr><td><strong>Copy codes automatically</strong></td><td>Copies each new code and clears it after a minute. Off by default.</td></tr><tr><td><strong>Global Copy Latest Code shortcut</strong></td><td>Copies a fresh code from any app. <strong>Change Shortcut…</strong> picks the keys.</td></tr><tr><td><strong>AutoFill verification codes (Experimental)</strong></td><td>Offers codes in Safari's AutoFill on macOS 15 or later. <strong>Delete Saved AutoFill Codes…</strong> clears them.</td></tr></tbody></table><p>More: <a href="/docs/codes/">Verification codes</a>.</p>"""),
    ("App Lock", """
<table class="keys"><thead><tr><th>Setting</th><th>What it does</th></tr></thead><tbody><tr><td><strong>Require Touch ID or your Mac password to open Textem</strong></td><td>Locks Textem at launch and when your Mac sleeps or locks.</td></tr><tr><td><strong>Lock immediately when I switch away</strong></td><td>Also locks when you leave, minimize or close the window.</td></tr><tr><td><strong>Lock after inactivity in Textem</strong></td><td>Never, 1, 5 or 15 minutes, or 1 hour.</td></tr></tbody></table><p>More: <a href="/docs/privacy-offline/#lock-the-textem-window">Lock the Textem window</a>.</p>"""),
    ("Privacy", """
<table class="keys"><thead><tr><th>Setting</th><th>What it does</th></tr></thead><tbody><tr><td><strong>Blur message previews</strong></td><td>Blurs previews and messages until you hover.</td></tr><tr><td><strong>Hide avatars</strong></td><td>Removes contact pictures.</td></tr></tbody></table><p>More: <a href="/docs/privacy-offline/#privacy-options">Privacy options</a>.</p>"""),
    ("Downloads", """
<table class="keys"><thead><tr><th>Setting</th><th>What it does</th></tr></thead><tbody><tr><td><strong>Save downloads to</strong></td><td>Downloads, Ask each time, or Other folder.</td></tr></tbody></table><p>More: <a href="/docs/downloads/">Save photos and attachments</a>.</p>"""),
    ("Advanced", """
<table class="keys"><thead><tr><th>Setting</th><th>What it does</th></tr></thead><tbody><tr><td><strong>Show phone companion tools</strong></td><td>Adds the Phone menu for the experimental Android companion. Needs Android developer tools.</td></tr></tbody></table>"""),
    ],
    related=["notifications", "codes", "privacy-offline"]),

"privacy-offline": dict(
    title="Privacy options and Offline Mode",
    lead="Hide what's on screen, know what Textem connects to, and browse saved content offline.",
    sections=[
    ("Privacy options", """
<p>In <strong>Textem &gt; Settings…</strong>:</p>
<ul><li><strong>Privacy &gt; Blur message previews</strong>: previews and messages are blurred until you hover over them.</li>
<li><strong>Privacy &gt; Hide avatars</strong>: removes contact pictures.</li>
<li><strong>Notifications &gt; Hide sender and message preview</strong>: banners say only "New message".</li></ul>
<p>These change only what's shown on your Mac. Read receipts and what you send are unaffected.</p>"""),
    ("Lock the Textem window", """
<p>In <strong>Settings &gt; App Lock</strong>, turn on <strong>Require Touch ID or your Mac password to open Textem</strong> (on a Mac without Touch ID it asks for your Mac password). Textem locks at launch and when your Mac sleeps or locks. You can also choose <strong>Lock immediately when I switch away</strong>, and pick <strong>Lock after inactivity in Textem</strong>: <strong>Never</strong>, 1, 5, 15 minutes or 1 hour.</p>
<p>Choose <strong>Lock Textem</strong> from the app menu or the Textem menu-bar icon to lock immediately. To unlock, choose <strong>Use Touch ID</strong>, or <strong>Use Mac Password…</strong> if macOS requires your password.</p>
<p>While Textem is locked:</p>
<ul><li>Its existing notifications are cleared, and new ones say only "Unlock Textem to see details."</li>
<li>Locked notifications offer <strong>Reply</strong> (which asks you to unlock before sending) but not <strong>Copy Code</strong>, so a banner never reveals that a code arrived.</li>
<li>The global copy-code shortcut asks macOS to unlock first, without bringing Textem to the front.</li>
<li>Attachments can't be saved, and codes aren't copied automatically.</li>
<li>The unread count in the Dock and menu bar stays visible.</li></ul>
<p>The lock protects the Textem window. Your session and saved files rely on your Mac login and FileVault.</p>"""),
    ("What Textem connects to", """
<p>Textem shows Google's own Messages for web and talks to Google. It adds no analytics, telemetry, accounts or relay servers, and your session is stored on your Mac. The only other connection is the daily update check to textem.scarcrux.com, which you can turn off in <strong>Settings &gt; Updates</strong>. To keep Google's sign-in working inside an app, Textem turns off WebKit's cross-site tracking prevention for its own Google session; this doesn't affect Safari.</p>"""),
    ("Offline Mode <span class=\"badge\">Experimental</span>", """
<p><strong>View &gt; Offline Mode</strong> pauses Google Messages and shows what Textem has saved on this Mac. Choose <strong>Go Online</strong> to return. The choice is remembered across restarts.</p>
<p>Today it shows phone history and pictures saved through Textem's developer Android companion; without the companion it's empty. Ordinary conversations aren't stored offline.</p>"""),
    ],
    related=["notifications", "codes", "troubleshooting"]),

"troubleshooting": dict(
    title="Troubleshooting and updating",
    lead="Fix the common problems, and what to expect when Textem updates.",
    sections=[
    ("“Can't reach Google Messages”", """
<p>If the page fails to load (offline, after sleep, a network blip), Textem retries on its own after 1, 2, 4, 8 and 16 seconds and shows the reason. Click <strong>Try Again</strong> or press """ + k("⇧", "⌘", "R") + """.</p>"""),
    ("The window is blank or the inbox never appears", """
<p>If the page loads but your conversations never appear, Textem reloads it once after about 40 seconds. If they still don't appear, it shows the <strong>Try Again</strong> screen. Quitting and reopening Textem also fixes it.</p>"""),
    ("“Trying to reach your phone”", """
<p>Google Messages on your phone needs to be on and connected. Opening the Messages app on your phone usually fixes it.</p>"""),
    ("A message says “View on your phone”", """
<p>Google sends some messages, usually business messages with rich cards, images or buttons, only to your phone. Google Messages for web never receives them, so Textem can't show them. Open them on your phone.</p>"""),
    ("Disconnected after using Messages in a browser", """
<p>Only one computer can be active per account. Press """ + k("⇧", "⌘", "R") + """ in Textem to make it the active one again.</p>"""),
    ("Sign-in verification fails", """
<p>You probably chose a passkey. Sign in again, choose <strong>Enter your password</strong>, and pick a non-passkey second step. See <a href="/docs/sign-in/">Sign in and pair</a>.</p>"""),
    ("No notifications", """
<ol><li>Check System Settings &gt; Notifications &gt; Textem allows alerts.</li>
<li>Check <strong>Mute notifications</strong> is off in Textem's Settings and in the menu-bar menu.</li>
<li>Notifications appear when Textem isn't the frontmost app.</li>
<li>Choose <strong>Help &gt; Diagnostics &gt; Send Test Notification</strong> to test delivery on its own.</li></ol>"""),
    ("Updating", """
<p>Textem checks for updates once a day while it's open and asks before installing. Choose <strong>Textem &gt; Check for Updates…</strong> to check now.</p>
<p><strong>Coming from 1.0b1?</strong> Textem's app identity changed in 1.0b2, so that one update has to be downloaded by hand. Your settings and Google sign-in carry over. Afterwards, Textem shows a short sheet, once, to turn notifications, Textem Codes and launch at login back on. You can open it again with <strong>Help &gt; After Updating…</strong>.</p>
""" + shot("after-updating", "Sheet listing notifications, Textem Codes, launch at login and phone companion with buttons", "The After Updating sheet.", narrow=True)),
    ],
    related=["sign-in", "notifications", "install"]),
}

def slug_id(title):
    import re
    plain = re.sub(r"<[^>]+>", "", html.unescape(title))
    return re.sub(r"[^a-z0-9]+", "-", plain.lower()).strip("-")

def nav(current):
    parts = ['<a class="all-guides" href="/docs/">Documentation home</a>']
    for _, name, slugs in GROUPS:
        items = "".join(
            f'<li><a href="/docs/{s}/"{" aria-current=\"page\"" if s == current else ""}>{html.escape(PAGES[s]["title"])}</a></li>'
            for s in slugs)
        parts.append(f"<h2>{name}</h2><ul>{items}</ul>")
    return "".join(parts)

def head(title, description, path, current="docs"):
    docs_current = ' aria-current="page"' if current == "docs" else ""
    news_current = ' aria-current="page"' if current == "news" else ""
    t = html.escape(title); d = html.escape(description)
    return f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{t}</title>
<meta name="description" content="{d}">
<link rel="canonical" href="{SITE}{path}">
<meta property="og:title" content="{t}"><meta property="og:description" content="{d}">
<meta property="og:type" content="article"><meta property="og:url" content="{SITE}{path}">
<meta property="og:site_name" content="Textem"><meta property="og:image" content="{SITE}/og-image.png">
<meta property="og:image:width" content="1200"><meta property="og:image:height" content="630">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" href="/favicon.png" type="image/png"><link rel="apple-touch-icon" href="/apple-touch-icon.png">
<link rel="stylesheet" href="/topbar.css"><link rel="stylesheet" href="/docs/docs.css">
</head><body>
<a class="skip-link" href="#main-content">Skip to content</a>
<header class="site-topbar"><a class="tb-brand" href="/"><img src="/media/app-icon.png" width="28" height="28" alt="">Textem</a>
<nav aria-label="Site"><a class="tb-overview" href="/">Overview</a><a href="/docs/"{docs_current}><span class="tb-long">Documentation</span><span class="tb-short">Docs</span></a><a href="/whats-new/"{news_current}><span class="tb-long">What’s New</span><span class="tb-short">New</span></a><a class="tb-github" href="https://github.com/Scarcrux/Textem">GitHub</a><a class="tb-download" href="https://github.com/Scarcrux/Textem/releases/latest/download/Textem.dmg">Download</a></nav></header>
"""

FOOT = f"""<footer><p>Textem documentation · Updated {UPDATED}</p>
<p>Unofficial. Not affiliated with, endorsed by, or sponsored by Google. “Google Messages” is a trademark of Google LLC.</p>
<a href="/docs/">Documentation</a> · <a href="/">Back to Textem</a> · <a href="https://github.com/Scarcrux/Textem">GitHub</a> · <a href="https://github.com/Scarcrux/Textem/issues">Report a problem</a> · © 2026 <a href="https://scarcrux.com">Scarcrux LLC</a></footer>"""

def page(slug):
    p = PAGES[slug]
    group = next((gid, name) for gid, name, slugs in GROUPS if slug in slugs)
    toc = "".join(f'<li><a href="#{slug_id(h)}">{h}</a></li>' for h, _ in p["sections"])
    body = "".join(f'<section id="{slug_id(h)}"><h2>{h}</h2>{c.strip()}</section>' for h, c in p["sections"])
    related = "".join(f'<li><a href="/docs/{r}/">{html.escape(PAGES[r]["title"])}</a></li>' for r in p["related"])
    return (head(f'{p["title"]} | Textem Documentation', p["lead"], f"/docs/{slug}/")
        + f'<div class="doc-layout"><aside class="sidebar"><nav aria-label="Documentation topics">{nav(slug)}</nav></aside>'
        + f'<div class="reading"><details class="mobile-nav"><summary>Browse the documentation</summary><nav aria-label="Documentation topics">{nav(slug)}</nav></details>'
        + f'<main id="main-content" tabindex="-1"><nav class="breadcrumbs" aria-label="Breadcrumb"><a href="/docs/">Documentation</a><span>/</span><a href="/docs/#{group[0]}">{group[1]}</a></nav>'
        + f'<article><h1>{html.escape(p["title"])}</h1><p class="lead">{html.escape(p["lead"])}</p>'
        + f'<nav class="contents" aria-label="On this page"><h2>On this page</h2><ul>{toc}</ul></nav>{body}'
        + f'<aside class="related"><h2>Related</h2><ul>{related}</ul></aside></article></main>'
        + FOOT + "</div></div>\n</body></html>\n")

def index():
    cards = []
    for gid, name, slugs in GROUPS:
        items = "".join(
            f'<a class="guide-card" href="/docs/{s}/"><h3>{html.escape(PAGES[s]["title"])}</h3><p>{html.escape(PAGES[s]["lead"])}</p></a>'
            for s in slugs)
        cards.append(f'<section class="category" id="{gid}"><h2>{name}</h2><div class="guide-grid">{items}</div></section>')
    return (head("Documentation | Textem", "Step-by-step documentation for Textem, the free macOS wrapper for Google Messages for web.", "/docs/")
        + f'<div class="doc-layout"><aside class="sidebar"><nav aria-label="Documentation topics">{nav(None)}</nav></aside>'
        + f'<div class="reading"><details class="mobile-nav"><summary>Browse the documentation</summary><nav aria-label="Documentation topics">{nav(None)}</nav></details>'
        + '<main id="main-content" tabindex="-1"><h1>Learn your way around.</h1>'
        + '<p class="lead">Install Textem, pair it with your phone, and get the most out of notifications, verification codes and shortcuts.</p>'
        + "".join(cards) + "</main>" + FOOT + "</div></div>\n</body></html>\n")

def changelog(news_html):
    """CHANGELOG.md, converted from the What's New entries so the two can't drift."""
    import re
    def md(fragment):
        fragment = re.sub(r"<strong>(.*?)</strong>", r"**\1**", fragment, flags=re.S)
        fragment = re.sub(r"<code>(.*?)</code>", r"`\1`", fragment, flags=re.S)
        fragment = re.sub(r'<a href="([^"]+)">(.*?)</a>', r"[\2](\1)", fragment, flags=re.S)
        fragment = re.sub(r"<[^>]+>", "", fragment)
        return html.unescape(re.sub(r"\s+", " ", fragment)).strip()
    out = ["# Changelog", "",
           "Textem's public releases, newest first. Generated by `tools/gen-docs.py` from the",
           f"[What's New]({SITE}/whats-new/) page; edit the entries there, not here.", ""]
    for entry in re.findall(r'<article class="release-entry".*?</article>', news_html, flags=re.S):
        title = md(re.search(r"<h2[^>]*>(.*?)</h2>", entry, flags=re.S).group(1))
        date = re.search(r'<time datetime="([^"]+)"', entry).group(1)
        out += [f"## {title} ({date})", ""]
        body = re.sub(r'<p class="release-(?:date|links)">.*?</p>', "", entry, flags=re.S)
        for tag, inner in re.findall(r"<(li|p)>(.*?)</\1>", body, flags=re.S):
            if tag == "p" and out[-1] != "": out.append("")
            out.append(("- " if tag == "li" else "") + md(inner))
            if tag == "p": out.append("")
        if out[-1] != "": out.append("")
        links = [f"[{md(t)}]({u})" for u, t in re.findall(r'<a href="([^"]+)">(.*?)</a>',
                 (re.search(r'<p class="release-links">(.*?)</p>', entry, flags=re.S) or [None, ""])[1])]
        if links: out += [" · ".join(links), ""]
    return "\n".join(out).rstrip() + "\n"

def whats_new():
    return (head("What’s New | Textem", "Release highlights and downloads for Textem.", "/whats-new/", current="news")
        + """<div class="release-history">
<main id="main-content" tabindex="-1">
<h1>What’s New</h1>
<p class="lead">Release highlights, update instructions, and downloads for Textem.</p>
<article class="release-entry" aria-labelledby="beta-12">
<p class="release-date"><time datetime="2027-01-01">January 1, 2027</time> · Latest</p>
<h2 id="beta-12">1.0 public beta 12</h2>
<ul>
<li>Signing in no longer shows a blocked-page notice for Google’s YouTube step.</li>
<li>Fixed: the blocked-page notice covered the window’s close, minimize and zoom buttons.</li>
</ul>
<p>On beta 2 or later, choose <strong>Textem → Check for Updates…</strong>. On beta 1, download the app and replace the old copy in Applications.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/releases/download/v1.0.0-beta.12/Textem.dmg">Download beta 12</a><a href="https://github.com/Scarcrux/Textem/releases/tag/v1.0.0-beta.12">Full beta 12 release notes</a></p>
</article>
<article class="release-entry" aria-labelledby="beta-11">
<p class="release-date"><time datetime="2026-12-29">December 29, 2026</time></p>
<h2 id="beta-11">1.0 public beta 11</h2>
<ul>
<li>The <strong>Copy Code</strong> bar now goes away once you reply to the conversation.</li>
<li>Fixed: turning App Lock off did nothing when <strong>Lock immediately when I switch away</strong> was on.</li>
</ul>
<p>On beta 2 or later, choose <strong>Textem → Check for Updates…</strong>. On beta 1, download the app and replace the old copy in Applications.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/releases/download/v1.0.0-beta.11/Textem.dmg">Download beta 11</a><a href="https://github.com/Scarcrux/Textem/releases/tag/v1.0.0-beta.11">Full beta 11 release notes</a></p>
</article>
<article class="release-entry" aria-labelledby="beta-10">
<p class="release-date"><time datetime="2026-12-29">December 29, 2026</time></p>
<h2 id="beta-10">1.0 public beta 10</h2>
<ul>
<li>Choose <strong>Mark All as Read…</strong> from the File, Dock or menu-bar menu. Textem asks first, and senders may see read receipts.</li>
<li>If you cancel the unlock after replying from a notification, Textem keeps the reply and asks after your next unlock whether to send or discard it.</li>
<li>When Textem blocks a page, it now names the site and offers to open it in your browser.</li>
<li>This release also includes security and privacy improvements.</li>
</ul>
<p>On beta 2 or later, choose <strong>Textem → Check for Updates…</strong>. On beta 1, download the app and replace the old copy in Applications.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/releases/download/v1.0.0-beta.10/Textem.dmg">Download beta 10</a><a href="https://github.com/Scarcrux/Textem/releases/tag/v1.0.0-beta.10">Full beta 10 release notes</a></p>
</article>
<article class="release-entry" aria-labelledby="beta-9">
<p class="release-date"><time datetime="2026-12-16">December 16, 2026</time></p>
<h2 id="beta-9">1.0 public beta 9</h2>
<ul>
<li>Choose <strong>Mark as Read</strong> or <strong>Mute for 1 Hour</strong> from a notification. Reading a conversation stops its Dock bounce and updates the badge.</li>
<li>Get notifications from up to five accounts on macOS 14 or later. Textem warns you if it can’t read the inbox layout.</li>
<li>Right-click the Dock icon to mute notifications, copy a verification code, lock Textem or open Settings.</li>
<li>The code prompt checks only the latest message. You can authorize a shortcut to copy a code while keeping the window locked.</li>
</ul>
<p>On beta 2 or later, choose <strong>Textem → Check for Updates…</strong>. On beta 1, download the app and replace the old copy in Applications.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/releases/download/v1.0.0-beta.9/Textem.dmg">Download beta 9</a><a href="https://github.com/Scarcrux/Textem/releases/tag/v1.0.0-beta.9">Full beta 9 release notes</a></p>
</article>
<article class="release-entry" aria-labelledby="beta-8">
<p class="release-date"><time datetime="2026-12-10">December 10, 2026</time></p>
<h2 id="beta-8">1.0 public beta 8</h2>
<ul>
<li>Save photos and file attachments from conversations. In <strong>Settings → Downloads</strong>, choose Downloads, a custom folder, or a prompt each time. Saving the same file again keeps both copies.</li>
<li>Bring your own notification sound with <strong>Settings → Notifications → Choose Audio File…</strong>, and control when the Dock icon bounces.</li>
<li>Choose whether to copy incoming verification codes automatically. The conversation prompt checks the latest message and stays within its bar.</li>
</ul>
<p>On beta 2 or later, choose <strong>Textem → Check for Updates…</strong>. On beta 1, download the app and replace the old copy in Applications.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/releases/download/v1.0.0-beta.8/Textem.dmg">Download beta 8</a><a href="https://github.com/Scarcrux/Textem/releases/tag/v1.0.0-beta.8">Full beta 8 release notes</a></p>
</article>
<article class="release-entry" aria-labelledby="beta-6">
<p class="release-date"><time datetime="2026-11-24">November 24, 2026</time></p>
<h2 id="beta-6">1.0 public beta 6</h2>
<p><strong>Important fix for App Lock.</strong> In betas 4 and 5, a locked Textem stopped receiving messages, so no notifications arrived until you unlocked. Textem now keeps receiving messages while locked and notifies you without showing the sender or text. The lock screen still covers everything, and the hidden page can’t be clicked, typed into or read by VoiceOver.</p>
<p>On beta 2 or later, choose <strong>Textem → Check for Updates…</strong>. On beta 1, download the new app and replace the old copy in Applications.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/releases/download/v1.0.0-beta.6/Textem.dmg">Download beta 6</a><a href="https://github.com/Scarcrux/Textem/releases/tag/v1.0.0-beta.6">Full beta 6 release notes</a></p>
</article>
<article class="release-entry" aria-labelledby="beta-5">
<p class="release-date"><time datetime="2026-11-24">November 24, 2026</time></p>
<h2 id="beta-5">1.0 public beta 5</h2>
<ul><li>While Textem is locked, notifications no longer show a <strong>Copy Code</strong> button, so a locked banner never reveals that a code arrived. <strong>Reply</strong> stays and asks you to unlock first.</li>
<li>App Lock has its own section in <strong>Settings</strong>, which explains what locking does: notifications are cleared, the unread count stays, and your files rely on your Mac login and FileVault.</li>
<li>The lock screen leads with Touch ID when your Mac has it, and asks only for your password when it doesn’t.</li>
<li>The global copy-code shortcut unlocks with the macOS prompt without bringing Textem to the front.</li>
<li>The sign-in guide can be closed, <strong>Delete Saved AutoFill Codes…</strong> asks before deleting, and AutoFill messages in Settings are in plain language.</li></ul>
<p>On beta 2, 3 or 4, choose <strong>Textem → Check for Updates…</strong>. On beta 1, download the new app and replace the old copy in Applications.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/releases/download/v1.0.0-beta.5/Textem.dmg">Download beta 5</a><a href="https://github.com/Scarcrux/Textem/releases/tag/v1.0.0-beta.5">Full beta 5 release notes</a></p>
</article>
<article class="release-entry" aria-labelledby="beta-4">
<p class="release-date"><time datetime="2026-11-24">November 24, 2026</time></p>
<h2 id="beta-4">1.0 public beta 4</h2>
<ul><li>Lock the Textem window with Touch ID or your Mac password. Choose when it locks in <strong>Settings → Privacy</strong>.</li>
<li>Copy a verification code from an open conversation, or set your own global shortcut in <strong>Settings → Verification Codes</strong>.</li>
<li>Notification clicks return to the original conversation after unlock. If locking interrupts a reply, Textem tells you when its send status is uncertain.</li></ul>
<p>On beta 2 or 3, choose <strong>Textem → Check for Updates…</strong>. On beta 1, download the new app and replace the old copy in Applications.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/releases/download/v1.0.0-beta.4/Textem.dmg">Download beta 4</a><a href="https://github.com/Scarcrux/Textem/releases/tag/v1.0.0-beta.4">Full beta 4 release notes</a></p>
</article>
<article class="release-entry" aria-labelledby="beta-3">
<p class="release-date"><time datetime="2026-11-20">November 20, 2026</time></p>
<h2 id="beta-3">1.0 public beta 3</h2>
<p>The new <strong>After Updating</strong> guide helps you restore notifications, Textem Codes, and launch at login after moving from 1.0b1. You can reopen it from <strong>Help → After Updating…</strong>.</p>
<p>Beta 2 users can choose <strong>Textem → Check for Updates…</strong>. If you’re still on beta 1, download the new app once and replace your old copy in Applications.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/releases/download/v1.0.0-beta.3/Textem.dmg">Download beta 3</a><a href="https://github.com/Scarcrux/Textem/releases/tag/v1.0.0-beta.3">Full beta 3 release notes</a></p>
</article>
<article class="release-entry" aria-labelledby="beta-2">
<p class="release-date"><time datetime="2026-11-19">November 19, 2026</time></p>
<h2 id="beta-2">1.0 public beta 2</h2>
<p>Textem moved to a new macOS app identifier and carries over your Google sign-in and settings. If the inbox loads without showing conversations, Textem retries once and then offers <strong>Try Again</strong>.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/releases/tag/v1.0.0-beta.2">Full beta 2 release notes and download</a></p>
</article>
<article class="release-entry" aria-labelledby="beta-1">
<p class="release-date"><time datetime="2026-11-18">November 18, 2026</time></p>
<h2 id="beta-1">1.0 public beta 1</h2>
<p>Textem entered public beta with message notifications and inline replies, multiple accounts on macOS 14 or later, menu-bar-only mode, and experimental verification-code AutoFill on macOS 15 or later.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/commit/e68c630">Public beta announcement on GitHub</a></p>
</article>
<article class="release-entry" aria-labelledby="alpha">
<p class="release-date"><time datetime="2026-11-18">November 18, 2026</time></p>
<h2 id="alpha">0.1.0 alpha</h2>
<p>The first public download introduced signed and notarized builds for Intel and Apple silicon Macs and a signed in-app update feed.</p>
<p class="release-links"><a href="https://github.com/Scarcrux/Textem/commit/065cdf5">Alpha release record on GitHub</a></p>
</article>
</main>
<footer>
<p>Unofficial. Not affiliated with, endorsed by, or sponsored by Google. “Google Messages” is a trademark of Google LLC.</p>
<p><a href="/docs/">Documentation</a> · <a href="https://github.com/Scarcrux/Textem/releases">All releases on GitHub</a> · © 2026 <a href="https://scarcrux.com">Scarcrux LLC</a></p>
</footer></div>
</body></html>
""")


def outputs():
    """Every generated file and its content."""
    files = {OUT / "index.html": index()}
    for slug in PAGES:
        files[OUT / slug / "index.html"] = page(slug)
    news = whats_new()
    files[OUT.parent / "whats-new" / "index.html"] = news
    files[pathlib.Path("CHANGELOG.md")] = changelog(news)
    return files

if __name__ == "__main__":
    import sys
    files = outputs()
    if "--check" in sys.argv:
        # Pre-commit: the committed pages must be exactly what this script
        # produces, so a hand edit to the HTML (or a script edit without a
        # regenerate) can't land and then be wiped by the next run.
        stale = [str(path) for path, text in files.items()
                 if not path.exists() or path.read_text(encoding="utf-8") != text]
        if stale:
            print("Generated docs are out of date with tools/gen-docs.py:")
            print("\n".join("  " + name for name in stale))
            print("Put the change in tools/gen-docs.py, run `python3 -I tools/gen-docs.py`, and stage the result.")
            sys.exit(1)
        sys.exit(0)
    for path, text in files.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
    print("wrote", len(PAGES) + 1, "guides, What’s New and CHANGELOG.md")

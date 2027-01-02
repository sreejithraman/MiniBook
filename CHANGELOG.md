# Changelog

What people using MiniBook will notice, newest first. Each TestFlight build's What to Test notes are
made from the section for its version, so write entries as plain text for testers.
[How the notes are made](Docs/releases.md#what-to-test).

## 1.3.0

- If a connection closes while MiniBook is still preparing a file you dropped, that file is no longer sent after MiniBook
  reconnects. A notice says that it wasn't sent, and asks you to drop it again. To try it: drop a large file that's still
  in iCloud onto your computer's desktop, leave MiniBook for a minute, then come back.
- The Mac's Apps panel is simpler. Your Spaces are in one row that you swipe sideways, and the keys below are Spotlight,
  Mission Control and Quit. Quit now asks first, right where you tapped. Hide App, Sleep and the Mac's battery are in
  More, and the Full View button is gone from this panel. To try it: with Show Apps on, open the apps panel and swipe
  the Spaces, then tap Quit and Cancel.
- The toolbar's keys ignore taps while the toolbar is moving by itself.
- Omarchy workspaces now show windows where they are on your screen. Turn on Show Windows, resize a window or float it over another, then hold the workspace to choose a small window.
- On computers that support resizing, Fit This Device now fills the space around the toolbar.
  Drag the handle above Trackpad or Apps up for a taller trackpad or down for more desktop. Double-tap it to reset the height.
  Open Trackpad or Apps to fit the desktop in the space left above or beside the panel. Switch between the two,
  then close the panel to restore the larger desktop. Resizing can move windows on your computer.
  Text may look smaller in windows where Retina won't fit at every toolbar position.
- On an open iPhone Duo, the desktop and panels now use the space below the clock on either side. On the outer screen,
  the desktop can fit below the camera, and the trackpad, Apps and the row above iOS's keyboard reach across where clear.
  Try opening Apps with the toolbar on the left, then turn your Duo sideways. On a folded Duo with Fit This Device,
  tap the info button in the Apps row for Remote Login instructions when the Mac’s apps aren’t available.
- Dragging the toolbar is steadier. It stays small and under your finger until you let go, and an outline shows only when
  you're near a place where it can land. Let go on the outline and it lands there. Let go anywhere else and it goes back.
  To try it: open the trackpad, hold the toolbar's handle and drag it to each side.
- On a closed iPhone Duo held upright, the trackpad gets shorter when that makes more room for the desktop.
  Drag the toolbar to the left, open Trackpad or Apps, then shrink the toolbar to see how much fits.
- When MiniBook types a password and leaves Return to you, a Return button appears if the keyboard is closed.
  It stays for six seconds, or longer with VoiceOver or Switch Control on. To try it, open the trackpad, select
  a password field on your Mac, tap Mac Password, then tap Return.
- It's easier to see that the toolbar's keys can be swiped. Each key has a faint shape, and where there are more than fit,
  the last one is cut in half. When there are more keys than fit, they slide a little and back once in up to three
  sessions. Once you swipe them yourself, the hint stops. With Reduce Motion they stay still. To try it: open a computer,
  wait a moment without touching the screen, then swipe the keys.
- With TailRemote and Fit This Device, tapping a Space on another display now explains why you
  can’t see it and leaves that display alone when MiniBook can identify it. Connection details
  now say TailRemote.
  To try it, connect to a Mac with two displays using TailRemote and Fit This Device. With Show Apps on, tap a Space on the other display.
- In Edit Computer, Clear Entered Passwords now keeps the passwords already saved for that computer.
- A computer saved without a name now shows its own name in Computers once MiniBook knows it, in place of its address.
  A Mac or an Omarchy desktop with WayShare gives it when you connect, and one on your network can give it before that.
  When you add a computer from Nearby, Name now starts empty too, so the list follows if that computer is renamed.
  A name you type always wins, and clearing it brings back the computer's own. If a computer's own name matches
  another computer's name, its address is shown too. Names you typed stay as they are. To try it: add a computer by its
  address, leave Name empty, connect, then disconnect.
- Fixed a pointer that could look large, blurry or the wrong shape after reconnecting. Try reconnecting and moving over text, a link and the desktop.
- When a password field is open on your Mac, MiniBook now offers two choices: Mac Password types the one saved for this
  Mac, and Other… opens a box where you can pick one from Passwords or your password manager above the keyboard, or type
  it. If no password is saved for the Mac, there's one button, Enter Password…. You press Return yourself. If the field
  closes or changes while the box is open, nothing is typed. The box says so and takes no more keys until you tap OK. To
  try it: click a password field on your Mac, for example on a website, then tap Other….
- MiniBook makes more checks before it types a saved password. On a Mac or a plain VNC computer, Login Password in the
  Paste menu now asks first when MiniBook can't tell that a password field is selected there. Tap Type Password to go
  on, or Cancel. To try it: with no password field selected, hold Paste in the toolbar, choose Login Password, then tap
  Cancel.
- MiniBook checks more carefully what is on screen before it types a password. If that may have changed, it types nothing
  and asks you to try again.
- Unlock now unlocks your computer in one step: tap it, pass Face ID or Touch ID if you require it, and MiniBook types
  the password and presses Return. It does that only while your computer confirms over SSH that your own lock screen is
  asking, so turn on Show Apps for a Mac or Show Windows for Omarchy. Otherwise you press Return yourself, as before, and
  also if the answer takes over half a second or Omarchy has a fingerprint reader. A password is sent once for each tap,
  and MiniBook tells you if the computer is still locked. After the first Unlock that works, it offers once to require
  Face ID for that computer's passwords. To try it: with Show Apps on, lock your Mac with Control-Command-Q, then tap
  Unlock.
- In Computers, choose Set Up a Mac or Set Up Omarchy and tap TailRemote for setup instructions.
  New Macs use Screen Sharing by default. When MiniBook finds TailRemote, choose it under
  Connection Method in Add or Edit Computer to connect over Tailscale without your Mac password.
  Switch back to Screen Sharing to use your saved settings. On Omarchy, turn off Use TailRemote
  to use WayShare. You can also add a computer by pasting the full HTTPS address ending in .ts.net:7443.
- Turn on Play Sound to hear the desktop and use Mute Sound
  during the session. Turn on Fit This Device to request a virtual display.
  If TailRemote can’t provide one, MiniBook opens the primary display and shows a brief notice.
  Rotate the device while connected to a virtual display and check that the desktop fits again.
  If the host refuses a resize, MiniBook keeps the desktop open and tells you.
  MiniBook prefers HEVC and falls back to H.264. Check that small text stays sharp in both
  orientations. Adaptive Quality follows the display refresh rate up to 120 fps.
- If TailRemote changes video codecs during a session, MiniBook reconnects with H.264.
  If another viewer takes over, MiniBook waits for you to reconnect. If the computer is
  locked, unlock it on the computer and try again.
- For a TailRemote computer, turn on Data Saver to limit video to 30 fps and 3 Mbps.
  Switch between Adaptive Quality and Data Saver during a session in the Quality menu.
- Turn on Share Clipboard to copy text between MiniBook and your Mac or Omarchy. The clipboard setting in
  MiniBook controls when text is sent. Observe Only keeps the clipboards separate.
- The toolbar is new. It's one bar of glass that stays the same whether the keyboard, the trackpad, your apps or
  nothing is open. The panels come first, then your keys, then Touch Mode, Zoom, Paste and More. Swipe along the
  keys to see them all: Control, Option, Shift and Command, Escape, Tab, the ones you pinned, arrows and shortcuts
  such as ⌘C. The separate rows above the iOS keyboard and below the trackpad are gone.
- Tap a panel's button to open it and tap it again to close it. The toolbar and the desktop stay where they are as
  you switch. Where the toolbar is short, one button stands for all the panels: tap it to open or close the last one,
  or hold it, slide to another and let go. Where the toolbar beside the desktop is too short for your keys while the
  iOS keyboard is up, as on an iPhone Duo on its side, they have a row in the middle above the keyboard.
- Your Mac's running apps are now in a row at the top of the trackpad and the apps page, and above the iOS keyboard. Held
  upright it's there unless the desktop would become too low, and sideways where there's room. Your
  Omarchy workspaces are too, except on the Workspaces page, whose map shows them all. Tap one to switch. This replaces
  sliding on the apps button.
- Held upright, the row of apps or workspaces now stays above the iOS keyboard, even where the desktop gets smaller
  for it, as with a tall desktop. It stays away only where the desktop would become too low. On a shut iPhone Duo, the row of
  keys above the keyboard is wider too, and where the toolbar gets short, Paste moves into More. With the title bar showing
  and a tall keyboard, the toolbar moves to the bottom until you close the keyboard. To try it: hold an iPhone or a shut
  iPhone Duo upright and open the keyboard.
- There's one Paste button. Tap it to paste from this device. Hold it for Login Password and Password…. If iOS asks
  each time, a tip shows the setting that stops it. If pasting is off in Settings, MiniBook says so.
- More is now a panel of large buttons, in the same place as the keyboard and the trackpad. Tap More again to go back to
  what you had open. Your computer's name is at the top and shows how it's connected, with Disconnect beside it.
  Zoom, Displays and All Shortcuts open in the same panel, and it keeps your place when you go back. A dimmed button says why
  when you tap it. To try it: with the iOS keyboard open, tap More, scroll, then tap More again.
- Paste's choices and the extra keys open over the desktop, and the iOS keyboard stays up.
- The handle at the end of the toolbar shrinks it to a small pill when you tap it, and brings it back when you tap it again.
  It's the lighter end with six dots. Hold it until the dots become arrows, then drag to move the toolbar. Near
  each place it can go, an outline shows where it will land. To try it: hold the handle, then drag to each edge of
  the screen.
- iPad and an open iPhone Duo now have MiniBook's own keyboard, with your computer's keys. The keyboard and trackpad
  each have a button that's always there, one tap apart. Upright, the toolbar, the desktop and the row of workspaces
  stay where they are as you switch, and the trackpad has Escape at the start of that row too. Hold the keyboard button
  to choose Keyboard, Keyboard and Trackpad, or iOS Keyboard. While the toolbar is small, and at the largest text sizes,
  it's More → Keyboard Type. iPad and iPhone Duo each remember their choice. Choose the iOS keyboard for other
  languages, accents, emoji and swipe typing. With a hardware keyboard attached, MiniBook's stays hidden until you tap
  its button. In Settings, Default Input now says Keyboard. To try it: tap the keyboard, then the trackpad, then hold
  the keyboard.
- On iPad and an open iPhone Duo, your Mac's row of apps now always shows with the trackpad and MiniBook's
  keyboard, upright and sideways. Held upright, it stays in the same place as you switch between them. Where
  there's no room for the function keys as well, as when you hold the device sideways, it takes their place,
  with Escape at its start. Then hold fn and tap a number for F1 to F12. On Macs that accept them, the
  brightness, Dictation and Do Not Disturb keys are now also in Shortcuts, the last button of the toolbar's
  keys, under F1–F12, and in More → All Shortcuts. To try it: turn on Show Apps, open the keyboard, then turn
  the device.
- While fn is on, the keys of MiniBook's keyboard now show what they'll send: F1 to F12 on the number row, home, end,
  pg up and pg dn on the arrows, forward delete and enter. They light up like fn itself and go back when fn goes off.
  Omarchy and a Duo folded like a laptop have this too. To try it: open MiniBook's keyboard, tap fn, then tap 1 for F1.
- The first time you open the keyboard on iPad or an open iPhone Duo, a small switch beside the toolbar lets you choose
  MiniBook's keyboard or iOS's. Tap Done to put it away. You can change your choice later by holding the keyboard button.
- With the trackpad beside the desktop, drag its edge to give it from just enough for its buttons up to half of the room.
  A width saved before is brought into that range. The current workspace stays in view at the top of a narrow trackpad.
- Your Omarchy workspaces above the keyboard and trackpad are now in your theme's color, so they no longer look like number
  keys, and there's a little more room below them. The one you're on is solid and names its app. With more than fit, swipe
  the row for the rest. To try it: open the keyboard, then tap another workspace.
- Fixed: moving the toolbar up from the bottom of an iPhone could swipe you out of MiniBook. The toolbar is now clear of
  the area iOS uses for that swipe.
- The toolbar starts where it leaves the most room for the desktop: at the bottom on an upright iPhone, iPad or open
  iPhone Duo, at the side on a sideways iPhone, and beside the camera on a shut or sideways iPhone Duo. It keeps clear of
  the camera and the clock, and gives way when the Dynamic Island grows. A place you choose is remembered, for a shut
  iPhone Duo separately. On a shut Duo, Files and Displays are in More.
- MiniBook now remembers the toolbar's place separately for upright and sideways on iPhone, iPad and iPhone Duo. If you
  had the toolbar at the side, it may move to the bottom when you hold the device upright after updating. Drag it back
  once and MiniBook will remember.
- The space around the desktop now shows a soft, blurred version of it. It stays black with Reduce Transparency or Low Power
  Mode on.
- In More → Edit Toolbar, choose which keys to pin and what stays beside the handle when the toolbar is small. It has a
  preview and a searchable list of keys to add.
- Fixed: a tap on ⌘ in the toolbar could press Escape instead, most often on an iPad or near the right side of ⌘.
- Fixed: when you recorded a shortcut on an iPad and hid the on-screen keyboard, the keys of a connected keyboard were
  ignored until you tapped the shortcut.
- Fixed: Compose Text could open without a keyboard, so you had to tap the text first.
- Fixed: on an open iPhone Duo held upright, the toolbar could float high above the trackpad with an empty gap below it.
- Fixed: as the iOS keyboard opened, a tap on a toolbar button could shrink the toolbar.
- Fixed: with the iOS keyboard open, turning an iPhone or iPad sideways and back could leave the toolbar behind the
  keyboard. To try it: open the keyboard, then turn the device sideways and quickly back.
- Fixed: a tap could be ignored after More or the trackpad had opened. To try it: open More, then tap Compose Text.
- Fixed: in a right-to-left language, the camera of a shut iPhone Duo covered the end of the toolbar.
- Fixed: after turning the device, the "Hold to switch panels" tip could cover the button it's about, so taps on it did
  nothing. To try it: on an iPhone, tap that button until the tip shows, turn the phone sideways, then tap it again.
- Fixed: Open Settings on the tip beside Paste was hard to read.
- Paste now says Nothing to Paste when you haven’t copied any text. It names the setting first only when iOS really refused.
  A copy that takes a moment to arrive, such as one from your Mac or iPad, gets up to three seconds, also with ⌘V.
- The Apps page on an upright iPhone shows six Spaces at a time, not three. The trackpad below them is a little lower.
- Fixed: on the Workspaces map, a wide card could show “+1” though it had room for the window.
- Fixed: with the largest text sizes, a large label covered the desktop while you moved the toolbar.
- Fixed: near a corner of the screen, a tip’s arrow could point past its button.
- If you paste and start typing, your keys wait for the paste. Finishing the paste no longer clears a word you’re
  composing or repeats Tab after you lift your finger. The demo has no Paste button.
- When MiniBook detects a lock, unlock or switch to or from a password field, it discards input
  still waiting to be sent and asks you to check the field.
- When you switch displays, MiniBook waits for a picture from the display you chose before sending
  new input. If Dictate moves into Shortcuts, you can start dictation there.
- If another window turns clipboard sharing off, Reset to Defaults warns you before turning it back on.
  If a key or server changes while you’re confirming its removal, MiniBook keeps the new one.
- Choosing a different SSH key type or storage option now protects your draft. You can’t change the
  details while the key is being saved.
- If you cancel while MiniBook is looking up the destination, it won’t send the file.
  You can send files to an open folder once its contents have loaded.
- Computers now show their own color and symbol, and a session opens from its computer's picture. Welcome,
  the setup guides and the main buttons are clearer and stay within reach at large text sizes.
- While a session is open, VoiceOver skips the list of computers behind it.
- Tap the computer's name at the top of a session to see how it's connected. Switch displays and open Files
  from there too. What you type while one of these is open stays on this device. Every transfer names the
  folder it goes to, and you can choose another one. If that folder has changed since, nothing is sent and
  MiniBook says so. If a transfer fails, a mark stays until you've looked. When Files is missing from
  the title bar, Files in More shows progress even if Files is pinned.
- With Show Apps on, More → Zoom has Whole Window and Window Width, which zoom to the window in front on your Mac.
  Desktop Only is now called Fit & Hide Controls.
- MiniBook is better at remembering whether you had the keyboard or the trackpad open. If a mouse is
  connected when a session opens, the trackpad starts hidden.
- On an upright iPhone, Full View opens the whole Apps page. The Workspaces page has its map and buttons right in the panel,
  with a trackpad below them where there's room.
- On the map of workspaces, those with windows have the most room, and an empty one is a small tile to tap or to drop a
  window on. To try it: drag a window to an empty workspace, and the map makes room for it.
- Signing in now shows which computer or server is asking, and keeps the user name you typed if the password
  was wrong. If the SSH tunnel fails, you can agree to connect once without it. After a dropped connection,
  nothing you type or tap reaches the computer until its new picture is there.
- Controls and Gestures shows each gesture with a small picture. In the demo you can try each one straight
  away.
- A computer's settings are easier to scan, with SSH on its own page and problems explained next to the
  field. Settings has Reset to Defaults. MiniBook names the computer, key or SSH server before you delete or
  forget it.
- On the Workspaces page, windows now have their apps' icons. Touch and hold a workspace to list its
  windows in a wider glass popover. A green checkmark shows the current window. Tap a window to go to
  it, or slide to it and let go. The highlight follows your finger.
  The arrow beside a window moves it to any of the ten workspaces, also an empty one from 6 to 10. With a
  mouse, right-click a workspace instead. An app whose icon can't be found shows its first letter.
- On a folded iPhone, connection messages stay clear of the fold. At large text sizes, long notices scroll
  and no longer cover the SSH setup steps.
- Hold Delete on the iOS keyboard to keep deleting until you lift your finger. Try it on a long line.
- What is on in the toolbar and on the keyboard is now marked in the app icon's colors: blue for a Mac,
  green for an Omarchy desktop and neutral for any other computer. Once MiniBook can see the computer's windows or apps over SSH, it uses
  the computer's own color instead: the accent of the Omarchy theme, or the Mac's accent color. The mark
  slides as you switch between the keyboard, trackpad and other pages, and a small dot shows what else is
  on. The app, Space or workspace you're on is marked the same way.
- On an iPhone Duo folded like a laptop, the keyboard and trackpad have a quieter look, with flat keys
  that light up under your finger. Where a Mac's top row has its own keys, such as brightness, their F1
  to F12 names show only while fn is on. The toolbar no longer repeats what is right below it, such as
  esc and tab on the keyboard, and dims while you type. The hint on the trackpad goes away once you've
  used it. The computer's own button has left the toolbar there: Disconnect is in More, and so is
  Connection while the computer's name isn't at the top.
- Hold an iPhone Duo like a book, and the trackpad opens on the half across from the desktop the first
  time. If you hide it, it stays hidden.
- The Computers widget has a new look: each computer is a block of its own color, with its picture and when
  you last used it. The colors are blue for a Mac, green for an Omarchy desktop and gray for any other
  computer until MiniBook has seen the Mac's accent color or the Omarchy theme's. To choose one yourself,
  touch and hold the computer in MiniBook, tap Edit, open Appearance and pick it under Widget Color. Widgets
  you already have change by themselves.
- The Computers widget and the Connect control now let iOS hide your computers' names while your iPhone
  or iPad is locked. For the widget, this follows what you allow when locked in Settings, under Face ID &
  Passcode or Touch ID & Passcode.
- MiniBook now offers Unlock on an Omarchy desktop at its lock screen too, if Show Windows is on. The
  first time, it asks for the password you unlock that computer with, which isn't the one you connect
  with. MiniBook types it, you press Return, and it's saved once it has worked. To try it: turn on Show
  Windows, lock the desktop and tap Unlock.
- If you need to try again when signing in or unlocking a computer, the next question no longer
  disappears as the previous one closes.
- If you connect to a Mac that's already locked, MiniBook now offers Unlock in more cases. Before, you
  often had to press a key first. It works if Remote Management is turned on in the Mac's Sharing
  settings, except in High Performance, and for most Macs whose apps you see on the Apps page while your
  own account is on the screen. Otherwise, choose Paste Password in More, then Login Password.
- Fixed: the password that Unlock or Login Password types could arrive incomplete if your Mac's display
  was asleep or you had just connected. MiniBook now wakes the Mac first, which can take up to ten
  seconds, and shows Getting Your Mac Ready… meanwhile. Typing, tapping the desktop or switching displays
  cancels it.
- If SSH is turned off on an Omarchy desktop, MiniBook can now turn it on for you. Tap Show Windows, or
  in Files tap Sign In over SSH and then Turn On SSH. MiniBook shows Omarchy's own command, opens a
  terminal there and enters it. You press Return, type that computer's password and, once it's done, tap
  Connect. From then on, SSH there accepts only keys, no passwords. MiniBook adds a key for this device.
- New help for sharing an Omarchy desktop with MiniBook: choose Set Up Omarchy in Computers.
- The Workspaces page now shows more of an Omarchy desktop. Tap “hidden” beside the number of the
  workspace you're on to list windows that are minimized or in the scratchpad, and tap one to bring it
  back. Each workspace shows how it arranges its windows, with the signs of Omarchy's own bar: a square
  for tiling, a triangle for floating and a circle for scrolling. The new Layout button below changes the
  workspace you're on.
- The Workspaces page now shows the same workspaces as Omarchy's own bar: 1 to 5, and any other in use.
  That leaves more room for your windows and their names. On a narrow page, the button for hidden windows
  no longer covers the workspace's number.
- On an Omarchy desktop, you can add more buttons to the toolbar: Minimize Window, Change Layout,
  Scratchpad, Clipboard Manager, Screenshot and Lock Screen. Choose Edit Toolbar in More. Minimize Window
  needs Omarchy 4.6 or later with its dock turned on. On 4.5 it works only on floating workspaces.
- On an Omarchy desktop, All Keyboard Shortcuts in More, and in the menu bar of an iPad with a keyboard, now
  lists Omarchy's own shortcuts, such as Keybindings, Clipboard Manager and Scratchpad, instead of a
  Mac's. There, in Edit Toolbar and in VoiceOver, keys have Omarchy's names: Ctrl, Alt, Super and Print.
- On an Omarchy desktop, the modifier keys on the toolbar and on the iPhone Duo's keyboard now
  say ctrl, alt and super instead of showing a Mac's symbols.
- On an Omarchy desktop, swiping with three fingers on the trackpad now does what it does on Omarchy
  4.6's own: right for the next workspace, left for the previous one, up for the console and down for the
  Omarchy menu. Before, it sent a Mac's shortcuts. The console needs Omarchy 4.5 or later.
- If typing or pasting is still in progress, MiniBook may ask you to tap a window or app action again.
- The pointer now glides on when you flick it on the trackpad, and slows to a stop, so crossing a large
  desktop takes fewer strokes. Touch the trackpad to stop it; that doesn't click. Pointer Momentum in
  Settings sets how far it goes, and 0% turns it off. To try it: flick across the trackpad, then move
  slowly onto a small button and check that the pointer stays where you leave it.
- When the trackpad is beside the desktop, you can now drag the handle at its inner edge to make it wider,
  or narrower down to a strip for your thumb. Double-tap the handle for the usual width. MiniBook remembers
  the width. A narrow trackpad has no keys below it, and the Workspaces and Apps pages never get narrower
  than usual.
- On an Omarchy desktop, and on any other computer that isn't a Mac, pinching on the trackpad now zooms
  the desktop at the pointer. Before, it did nothing. On a Mac, a pinch still goes to the app you're in.
- Zooming with a pinch on the desktop now works the first time more often: when one finger stays still,
  when a finger was already resting on the screen, and when you pinch again after lifting only one finger.
  To try it: pinch several times in a row, then scroll with two fingers and check that it still scrolls.
- Fixed: turning your device restarted the picture of an Omarchy desktop whose monitor can't change size,
  and could end the connection. Now the picture is only fitted to the new shape.
- On an Omarchy desktop, the toolbar's Launcher button is now called Apps, as in Omarchy, with a grid
  instead of a magnifying glass. On any computer, Zoom
  now has a plus in its magnifying glass, so it no longer looks like Spotlight.
- Fixed: you couldn't connect to an Omarchy desktop that had locked and turned its display off. MiniBook
  now turns the display on and connects, if you connect through SSH or have used Show Windows with that
  computer. It can take about ten seconds. If MiniBook can't do that, it says that the display may be off
  and what to try.
- Fixed: on the latest Omarchy, your workspaces and windows disappeared from MiniBook as soon as a window
  was in the scratchpad, minimized to the dock or in the console. With more than one monitor on Omarchy
  4.6 or later, the second one's workspaces were numbered from 11. They are 1 to 10 again, as in
  Omarchy's own bar.
- Holding ⌘, ⌥, ⌃, ⇧, fn or Super now applies to every key you tap until you lift, not only the first.
  This works on the Mac keyboard of an iPhone Duo folded like a laptop, where it applies to clicks on the
  trackpad too, and on the toolbar. A quick tap still applies to the next key only,
  and Paste now counts as that key. To try it: hold ⌘ and tap C, then V.
- Fixed: on a Mac, ⌥ with a letter or number typed the plain character. Now you get what the Mac's own
  keyboard types, such as @ from ⌥L on a German Mac, and ⌥E then E gives é. To try it: turn on ⌥ and tap
  C for ç. Works with most keyboard layouts in Latin letters, but not yet with punctuation.
- Fixed: ⇧ above the iOS keyboard did nothing to letters, numbers and punctuation. Now it
  makes them capitals and symbols, as on a Mac keyboard.
- The toolbar's keys, such as the arrows, now repeat while you hold them.
- Fixed: a modifier could be lost when you typed quickly. A quick ⌘ with → in the bar above the iOS
  keyboard could send the arrow without ⌘, and on the Mac keyboard a modifier you tapped while another
  key was still down was forgotten.
- Fixed: with clipboard sharing off, pasting while a key such as ⌘ or ⇧ was on in MiniBook could press
  shortcuts on the Mac instead of typing the text. With ⌘ on, pasting a word with a q in it could quit
  the app. Now you get the text as you copied it, and the key turns off.
- Fixed: the tip about pressing and sliding on Zoom covered the button and was partly off the screen, and
  tapping its Close button could click on the computer instead. Now it's beside the toolbar and closes.
- Fixed: on an iPad, the iOS keyboard's own key for hiding it left System Keyboard on in MiniBook, and a
  hardware keyboard stopped typing until you tapped the button twice. Now System Keyboard goes off, you
  can go on typing, and one tap brings the keyboard back.
- If a computer is on but Screen Sharing or SSH is turned off, MiniBook now says that it refused the
  connection and what to turn on, instead of saying that it didn't respond. For an Omarchy desktop, it
  says where SSH is in the Omarchy menu. It tells you sooner, too: it no longer sends a wake message to a
  computer that is on, and over Tailscale it says so within about ten seconds. Through an SSH tunnel it
  can only tell this about SSH, not about Screen Sharing.
- While MiniBook waits for a sleeping computer it has just woken, the connecting screen now says Waking…
  instead of Contacting computer….
- Fixed: if you left a Mac and opened it again straight away, you could get an error saying the Mac
  closed the connection. On macOS 27.3 a Mac may briefly turn away whoever has just left. MiniBook now
  shows Closing the last session… for up to two seconds, or five after High Performance. If the Mac still
  closes the connection, it waits about eight seconds more and tries once more. You can cancel at any
  time.
- Fixed: if High Performance couldn't start, for example because a firewall blocks its video, a Mac on
  macOS 27.3 could close the connection just as MiniBook switched to Standard, and you got an error. Now
  MiniBook waits about eight seconds and tries once more.
- Fixed: if someone at the Mac disconnected you, MiniBook could connect again by itself a few seconds
  later. Now the session ends, and you choose whether to reconnect.
- Returning to MiniBook just after iOS had ended a session in the background could take fifteen seconds
  or more on macOS 27.3. That's now usually a few seconds.
- App icons on the Apps page now show at once when you connect to a saved Mac again, instead of loading
  each time. MiniBook keeps them on your device, out of backups, and deletes them when you delete the
  Mac, change its address or turn Show Apps off.
- The Mac's battery and Sleep are now on the Apps page also where there's only room for its row of keys.
- More now has Applications, under On the Mac, which opens the Mac's Applications panel. In Edit
  Toolbar you can put it on the toolbar too. On macOS 15 and earlier it should open Launchpad instead,
  but we haven't been able to try that. If you have such a Mac, let us know what it does.
- On a Mac with two displays, the Spaces on the Apps page now follow the display you're looking at in
  MiniBook, and turn to its Space when you choose the other display. If you quickly tap another Space
  while the Mac is still on its way to the first, it now goes to the last one you tapped, and MiniBook
  tells you if it couldn't get there.
- If Move Left a Space or Move Right a Space on your toolbar can't work because the shortcut is turned
  off on the Mac, MiniBook now says so and where to turn it on, as the Apps page does. It can only tell
  for a Mac whose apps you see on the Apps page.
- Fixed: several problems with Sleep on the Apps page. If you opened the same Mac again straight away,
  MiniBook could end on Disconnected. Now it connects again, and wakes the Mac if it's set up for that.
  If the Mac turned down going to sleep, or hadn't heard you, the session ended all the same. Now it goes
  on.
- Fixed: if you started sliding from the Mac's apps button and it was cancelled straight away, the Mac
  could still switch to the last app. Now the Mac's app switcher is closed first.
- If a computer's settings or one of its passwords can't be saved, MiniBook now says which, and keeps
  what you typed so that you can try again.
- Fixed: if you saved a separate password for SSH, MiniBook now uses it right away when it signs in to
  show windows, apps or files.
- If you turn on Require Face ID for a computer and type a new password over the saved one before saving,
  MiniBook asks for Face ID once.
- If a shortcut connects to a computer you've since deleted, it now asks you to choose one that's saved
  in MiniBook. Before, the question said only Computer.
- In More, Show Apps and Show Windows now say that they use SSH, and Curtain Mode says why it isn't
  available. For a computer set to View Only, All Keyboard Shortcuts is dimmed there, like everything
  else you can't use.
- VoiceOver now tells you about every file that couldn't be sent or received. A second one that failed
  shortly after the first could go unsaid.

## 1.2.0

- Privacy Policy in Settings now opens MiniBook's own page on sree.world instead of GitHub.
- A new app icon: a small laptop in blue glass, which turns deep blue when your Home Screen's icons
  are set to dark. There are two more to choose from in Settings, under App Icon: Omarchy, green with
  tiled windows, and Both, with the green windows above a blue keyboard.
- When you turn on Require Face ID for a computer's password, sessions that are already open now follow
  it too, not only the next one: Login Password and Unlock ask you first. Turning the setting off asks
  you first, too. On some devices the setting is Require Touch ID or Require Passcode.
- Fixed: on an iPad with MiniBook in two windows, saving a computer's settings in one could remove a
  password you had just saved in the other, or undo a change made there. Saving now changes only what
  you edited. To try it: rename a computer in one window, but don't save yet. In the other window,
  connect to it and save its password. Then save the new name in the first. Next time, MiniBook
  shouldn't ask for the password.
- Fixed: if a computer turned down its saved password and you saved the right one in another window
  meanwhile, signing in in the first window could remove the new one. Choosing Enter Password Again
  could also remove a saved password that works. Now only a password that was turned down goes.
- The toolbar is now in groups: your computer, zoom and More, then your apps or workspaces, then the
  keys you use most, then the keyboard and trackpad. Each group floats on its own, so more of the
  desktop shows between them. Where there's less room, some buttons move into More. Drag the double
  chevron to move them all to another edge.
- On an iPhone Duo folded shut, the toolbar is along the bottom and stays clear of the clock and
  signal, wherever you move it.
- Switch apps on a Mac from the toolbar: press the apps button, slide and lift. MiniBook holds ⌘Tab
  while you slide, so you see the Mac's own switcher. Tap the button for the Mac's Apps page. On an
  Omarchy desktop it shows your workspace instead: slide to another, or tap for the Workspaces page.
- Escape, Tab, Return, Spotlight, Mission Control and Screenshot are now on the toolbar, or behind its
  ⌘ button when space is short. Omarchy desktops get the launcher, terminal, full screen and close
  window.
- Choose what's on the toolbar. Touch and hold one of its keys, or choose Edit Toolbar in More, then
  add, remove and reorder keys, shortcuts and commands such as Paste or Mute Sound. Tap Record
  Shortcut to make a button of your own key combination, with or without a keyboard attached. Macs,
  Omarchy desktops and other computers each keep their own set on this device. Reset to Defaults
  brings back the original keys.
- Fixed: on an iPad, a tap on the middle or right of the toolbar's Apps button hid the toolbar in place
  of opening the page. Omarchy's Workspaces button had the same problem.
- Full Screen, Files and Mute Sound have moved into More, where they're always in the same place.
  Disconnect is further up in More, so you can reach it on an iPhone without scrolling.
- The clipboard button on the toolbar now opens a short menu: Paste for what you copied on this device,
  Login Password for the computer's own password, and Password… for one from your password manager. A
  choice you can't use says why. You no longer need to touch and hold, and the blue dot is gone. With
  the iOS keyboard open, passwords are in More above it, under Paste Password. On an iPhone held
  upright, tap the apps or workspace button beside More for the Apps or Workspaces page.
- On a Mac, the Apps page now has a map of your Spaces above the running apps. Each card shows a
  Space with its windows where they are, marked with their apps' icons. Tap a card to go to that
  Space, tap an icon to go to that window's app, or touch and hold a card to pick one of its apps.
  With many Spaces, swipe sideways for the rest; your apps stay below. If the Mac can't list its
  Spaces, you see the one on screen with buttons for the previous and next.
- On an Omarchy desktop, touch and hold a workspace on the Workspaces page to list its windows by
  their whole titles, then tap one to go to it. Dragging a window to another workspace works as before.
- On a Mac, More now has Mission Control, App Exposé and Show Desktop, under On the Computer.
- Connect to a computer without opening MiniBook first. Ask Siri to "Connect to Studio Mac in
  MiniBook", or use the Connect to Computer and Disconnect actions in Shortcuts. Add the Computers
  widget to your Home Screen for the ones you used last, or a Connect control to Control Center,
  the Lock Screen or the Action button. Tap one to connect. If you're editing a computer, writing
  text to send or adding an SSH key at the time, MiniBook asks before it discards that.
- On a Mac, a new Apps page sits beside the keyboard and trackpad. With Remote Login turned on in the
  Mac's Sharing settings, tap Show Apps to sign in over SSH: it lists the Mac's running apps with
  their icons. Tap one to bring it to the front, or touch and hold it to hide or quit it. It also
  shows the Mac's battery and has a Sleep button, which puts the Mac to sleep and disconnects.
  Without SSH, its keys still switch apps, hide or quit the app in front, and open Spotlight and
  Mission Control.
- On a Mac, the laptop keyboard's top row now works like a MacBook's: display brightness, Mission
  Control, Spotlight, the Mac's own Dictation and Do Not Disturb. Each tap on a brightness key is
  one step. Need the F-key instead? Tap fn first, or hold it. Where MiniBook can't send brightness,
  Dictation or Do Not Disturb, those keys stay F-keys. So do the volume and media keys, which
  Screen Sharing doesn't pass on.
- Dictate on the remote computer: choose Dictate in More and speak. Each phrase is typed at the
  cursor as soon as MiniBook is sure of it, and a bar at the top shows what it heard. Tap Stop to
  finish. Speech is recognised on your device, the audio isn't saved, and dictation never presses
  Return, so nothing is sent or run until you choose.
- When your Mac shows its lock screen or asks for a password, MiniBook offers Unlock (or Fill
  Password) at the top of the screen. Tap it to type the Mac's saved password, after Face ID if
  you set the password to need it. MiniBook doesn't press Return for you, so press it yourself to
  sign in.
- MiniBook can wake a Mac that's asleep on the same network. Add its MAC address under Connection
  when you edit the computer, or sign in to Files over SSH once and MiniBook fills it in. Then
  choose Wake from the computer's menu in the library. MiniBook also tries a wake when you connect to
  a Mac that doesn't answer. For now the wake goes straight to the Mac's IP address, so save it by
  its IP address and turn on "Wake for network access" on the Mac. Waking it by its network name is
  coming.
- Each computer now shows what it is beside its name: a MacBook, iMac, Mac mini, Mac Studio or Mac
  Pro, or the Omarchy logo for an Omarchy desktop. Macs on your network say which Mac they are, so
  even one you haven't connected to yet gets its icon. Over Tailscale or mobile data, MiniBook asks
  the Mac which it is once you've signed in over SSH, with Show Apps or in Files. Until then it shows
  a desktop and a laptop together, which means a Mac of some kind.
- Or choose the icon yourself: edit a computer and tap Icon, under its name. Your choice shows in the
  library, widgets, Siri, Shortcuts and Control Center, and VoiceOver reads it. It only changes the
  picture, not what the computer can do. Automatic goes back to what MiniBook found out.
- If your connection drops just as an image you copied on the remote computer is arriving, the image
  now reaches your device once MiniBook reconnects.
- Connected to an Omarchy desktop through WayShare? Fold iPhone Duo like a laptop for a row of its
  workspaces above the keyboard, with full screen, close window and the Omarchy menu beside them.
  Tap Show Windows to sign in over SSH, then tap any window to bring it forward.
- The new Workspaces page beside the keyboard and trackpad is a map of your Omarchy desktop. Tap a
  window to go to it, or drag it onto another workspace to move it there. It works on any iPhone or
  iPad, not only with iPhone Duo folded like a laptop.
- The keyboard, trackpad and Workspaces buttons now sit together at the end of the toolbar, in the
  same order everywhere, with Hide after them while one is open. Tap one, or press and slide along
  them and lift on the one you want. The toolbar stays put while you slide.
- The row above the iOS keyboard has a button beside Hide that goes back to the trackpad or
  Workspaces, whichever you used last. Press and slide on it to choose.
- One magnifier replaces the two zoom buttons and the trackpad's zoom rail. Press it, then slide
  along the toolbar to zoom around the pointer. Tap it to switch between the whole desktop and the
  zoom you last chose.
- Tapping beside an open menu to close it no longer also clicks on the remote computer.
- The “?” button is now only in the demo. Otherwise, find the guide in More → Controls and Gestures.
- Need more room on the trackpad under Workspaces? Keep sliding up over the map: the whole panel is a
  trackpad until you lift your finger.
- Seeing your Omarchy windows no longer needs an SSH key set up by hand. If Show Windows is turned
  down, unlock the desktop and tap Set Up: MiniBook makes a key for your iPhone and opens a terminal
  there. Tap Add This iPhone when you see it, and your windows appear.
- On an Omarchy desktop, tap “super” then K for the list of shortcuts. Tap the Omarchy logo to
  the right of the laptop keyboard’s space bar or in the workspace row to open the Omarchy menu.
- Windows lost off every screen of your Omarchy desktop, such as old “not responding” messages, no
  longer fill its workspaces. The map counts them on the workspace you're on instead. Tap “off
  screen” there to bring one back or close it. Closing now works on Hyprland's own “not responding”
  messages too, on screen or off.
- WayShare desktops now connect in High Performance over cellular too, instead of dropping to Standard
  Mode. MiniBook asks for less data there, so fast movement may look softer than on Wi-Fi.
- Connecting to a locked Omarchy desktop no longer shows just a black picture: MiniBook wakes its
  screen. If the screen goes dark again while you're connected, tap “Screen asleep. Tap to wake.”
- SSH sign-in details for a computer are now always under Edit → SSH, with or without the tunnel.
- Reconnecting to a WayShare server no longer replaces something you've just copied with something
  older you sent there. To try it over an encrypted connection, set the clipboard to Automatically,
  copy a link, let it reach the Linux computer, turn on Airplane Mode, copy something else, then
  reconnect and paste on your device.
- Picture in Picture: go to another app and your session stays live in a small window, with sound,
  instead of disconnecting after about 25 seconds. You can also start it from More, or turn off Start
  Automatically in Settings. Try it on cellular, and for longer than a minute.
- Coming back after a longer time away picks up quietly, with your last picture still clear, instead
  of warning that the connection was interrupted.
- At home, browsing a Mac's files over SSH works with Tailscale off, even if you saved the Mac by its
  Tailscale address. Try it by connecting on your home Wi-Fi and opening Files.
- High Performance video from WayShare servers keeps moving on cellular and weak Wi-Fi. Lost data
  used to freeze the whole picture for seconds. Now part of it may look smeared for a moment. Try it
  with a video or scrolling text on the remote screen.
- Connecting to a WayShare server in High Performance is faster and no longer times out so easily.
  Standard mode with WayShare uses far less data. Try both on cellular.
- Making MiniBook's window very short no longer ends a High Performance session with a WayShare
  server. Try it on iPad by dragging the window down to a thin strip.
- Give a computer an away address, such as its Tailscale name, when you add or edit it. MiniBook uses
  it when the first address doesn't answer, and finds your Mac nearby when you're home.
- When a computer saved by its Tailscale address can't be reached, MiniBook says whether Tailscale
  looks off on this device, can open Tailscale, and tries again when you come back. Try it by
  turning Tailscale off and connecting.
- MiniBook tries again by itself when your network comes back after a computer couldn't be reached.
- Enter a Mac's short Tailscale name or address and MiniBook offers its full name, which works in
  more places.
- Reconnecting straight after a High Performance session waits for your Mac to let go of it, instead
  of dropping to Standard and blaming another viewer. Try disconnecting and reconnecting at once.
- MiniBook now connects to an encrypted WayShare server that already has text copied. To try it, copy
  text on the Linux computer, connect, then paste on your device.

## 1.1.0

- The MiniBook privacy policy is linked from Settings → About.
- With the iOS keyboard open on iPhone, the session controls move into the row above it. Swipe
  that row for more keys. More and Hide stay put, and swiping no longer types on your Mac.
- Hold a key to repeat it. Hold Shift, Command or another modifier while you press a key or click.
- The laptop keyboard on iPhone Duo previews each character above your finger, changes its labels
  with Shift and taps lightly as you type. Key clicks are optional in Settings → Mac Keyboard.
- When the toolbar is collapsed, the keyboard is still one tap away. Tap the double chevron to
  bring the controls back.
- Turning your device away and back while the display resizes no longer resizes your Mac twice.
- The dot for a new clipboard copy no longer returns after you paste that copy.
- High Performance mode supports video from WayShare servers.
- If High Performance needs an encrypted connection, MiniBook now says so instead of blaming your
  account's permissions.
- VNC sessions could get stuck when the other computer closed the connection. They now end.
- Once you've connected to a Mac you saved by its Tailscale or VPN address, it no longer appears
  again under On This Network.
- The app has a new name, MiniBook, and a new icon.
- The keyboard and trackpad switch in the laptop layout is easier to read and tap.
- Sound from your Mac stops when you leave the app and resumes when you return. This also fixes a
  crash when stalled audio restarted.
- Tap Try Demo in Computers to practise clicking, scrolling and typing without a Mac.
- Choose More → Compose Text to write or dictate text and check it before sending.
- Drag the toolbar to any edge of the display. MiniBook remembers where you put it.
- Fold iPhone Duo like a laptop for a keyboard and trackpad below the Mac display. Open it flat and
  choose Desktop Only to fill the screen with your Mac.

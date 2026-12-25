# Changelog

What people using MiniBook will notice, newest first. Each TestFlight build's What to Test notes are
made from the section for its version, so write entries as plain text for testers.
[How the notes are made](Docs/testflight.md#what-to-test).

## 1.3.0

- On an iPhone Duo folded like a laptop, the keyboard and trackpad have a quieter look: flat keys that
  light up under your finger. Where a Mac's top row has its own keys, such as brightness, their F1 to
  F12 names show only while fn is on.
- What is on in the toolbar and on the keyboard is now marked in the app icon's colors: blue for a Mac,
  green for an Omarchy desktop. Once MiniBook can see the computer's windows or apps over SSH, it uses the
  computer's own colors instead: the accent of the Omarchy theme, or the Mac's accent color. The mark slides as you switch between the keyboard, trackpad and other
  pages, and a small dot shows what else is on.
- The map of a Mac's Spaces and apps, and an Omarchy desktop's workspaces, are marked the same way: the
  workspace or app you're on is a lit tile that slides to the next one, and the Space you're on has a
  thin lit edge.
- On an iPhone Duo folded like a laptop, the toolbar no longer repeats what is right below it, such as
  esc, tab and return on the keyboard, or Spotlight on the Apps page. They come back when you switch to a
  page without them. The toolbar also dims while you type, until you touch it or pause.
- Zoom in the toolbar now has a plus in its magnifying glass, so it no longer looks like Spotlight.
- If you connect to a Mac that's already locked, MiniBook now offers Unlock in more cases. It types the
  password you use for that Mac, and you press Return yourself. Before, you often had to press a key
  first. It works if Remote Management is turned on in the Mac's Sharing settings, except in High
  Performance, and for most Macs whose apps you see on the Apps page while your own account is on
  the screen. Otherwise, choose Login Password in the Paste button's menu.
- Fixed: the password that Unlock or Login Password types could arrive incomplete if your Mac's display
  was asleep or you had just connected. MiniBook now wakes the Mac first, which can take up to ten
  seconds, and shows "Getting Your Mac Ready…" meanwhile. Typing, tapping the desktop or switching
  displays cancels it.
- MiniBook now offers Unlock on an Omarchy desktop at its lock screen too, if Show Windows is on. The
  first time, it asks for the password you unlock that computer with, which isn't the one you connect
  with. MiniBook types it, you press Return, and it's saved once it has worked. To try it: turn on Show
  Windows, lock the desktop and tap Unlock.
- Fixed: on a Mac, ⌥ with a letter or number typed the plain character. Now you get what the Mac's own
  keyboard types, such as @ from ⌥L on a German Mac, and ⌥E then E gives é. To try it: turn on ⌥ and tap C
  for ç. Works with most keyboard layouts in Latin letters, but not yet with punctuation.
- The hint on the trackpad now goes away once you've used it.
- If a computer is on but Screen Sharing or SSH is turned off, MiniBook now says that it refused the
  connection and what to turn on, instead of saying that it didn't respond. Through an SSH tunnel it
  can only tell this about SSH, not about Screen Sharing.
- Computers set up to be woken are no longer sent a wake message when they're already on but refuse
  the connection, so MiniBook tells you sooner.
- If a computer refuses the connection over Tailscale, MiniBook now says so within about ten seconds. It
  no longer waits up to half a minute for the computer's other address, nor sends it a wake message
  first.
- Fixed: you couldn't connect to an Omarchy desktop that had locked and turned its display off. MiniBook now
  turns the display on and connects, if you connect through SSH or have used Show Windows with that
  computer. It can take about ten seconds. If MiniBook can't do that, it says that the display may be off
  and what to try.
- While MiniBook waits for a sleeping computer it has just woken, the connecting screen now says
  Waking… instead of Contacting computer….
- Fixed: if you chose Sleep on the Apps page just as the connection that shows the Mac's apps had ended,
  the session ended although the Mac was still awake. Now it goes on, and you can choose Sleep again
  once the apps are back.
- Fixed: if the Mac turned down going to sleep when you chose Sleep on the Apps page, the session ended
  as if it had. Now it goes on, and MiniBook tells you.
- Fixed: if the session ended while the Mac was falling asleep, the connection for files stayed open
  until you tapped Close.
- Fixed: if you chose Sleep and then opened the same Mac again straight away, from the library or with
  Siri, a widget or a control, MiniBook could end on Disconnected. Now it connects again. If the Mac is
  set up to be woken, MiniBook waits up to ten seconds for it to fall asleep, then wakes it.
- Fixed: if you left a Mac and opened it again straight away, you could get an error saying the Mac closed
  the connection. On macOS 27.3 a Mac may briefly turn away whoever has just left. MiniBook now shows
  Closing the last session… for up to two seconds, or five after High Performance. If the Mac still closes
  the connection, it waits about eight seconds more and tries once more. You can cancel at any time.
- Fixed: if High Performance couldn't start, for example because a firewall blocks its video, a Mac on macOS
  27.3 could close the connection just as MiniBook switched to Standard, and you got an error. Now MiniBook
  waits about eight seconds and tries once more.
- Fixed: if someone at the Mac disconnected you, MiniBook could connect again by itself a few seconds later.
  Now the session ends, and you choose whether to reconnect.
- Returning to MiniBook just after iOS had ended a session in the background could take fifteen seconds or
  more on macOS 27.3. That's now usually a few seconds.
- Fixed: with clipboard sharing off, pasting while a key such as ⌘ or ⇧ was on in MiniBook could press
  shortcuts on the Mac instead of typing the text. With ⌘ on, pasting a word with a q in it could quit the
  app. Now you get the text as you copied it, and the key turns off.
- The Computers widget and the Connect control now let iOS hide your computers' names while your iPhone
  or iPad is locked. For the widget, this follows what you allow when locked in Settings, under Face ID
  & Passcode or Touch ID & Passcode. Connecting still asks you to unlock first.
- The Computers widget has a new look: each computer is a block of its own color, with its picture and when
  you last used it. Tap one to connect. The colors are blue for a Mac and green for an Omarchy desktop
  until MiniBook has seen the computer's own, the Mac's accent color or the Omarchy theme's. Widgets you
  already have change by themselves.
- You can also choose a computer's color for the widget: touch and hold the computer, tap Edit, and pick
  one under Widget Color.
- If a shortcut connects to a computer you've since deleted, it now asks you to choose one that's saved
  in MiniBook. Before, the question said only Computer.
- On an iPhone Duo folded like a laptop, holding ⌘, ⌥, ⌃, ⇧, fn or Super on the Mac keyboard now
  applies to every key you tap until you lift, not only the first, and to clicks on the trackpad. A
  quick tap still applies to the next key only. Holding one and lifting without pressing anything
  else no longer leaves it on. To try it: hold ⌘ and tap C, then V.
- Holding ⌘, ⌥, ⌃, ⇧, fn or Super in the bar above the iOS keyboard works the same way now: it applies
  to every key you tap, there or on the keyboard, until you lift. A quick tap still applies to the next
  key only, and Paste now counts as that key. To try it: show the keyboard in a session, hold ⌘ in the
  bar and tap C, then V.
- Fixed: with quick, overlapping fingers, a modifier could be lost. On the Mac keyboard, one you tap while
  another key is still down now applies to the next key. One you hold and lift a moment early still
  applies to the key or trackpad click you had already started, including a two-finger tap.
- Fixed: ⇧ in the bar above the iOS keyboard did nothing to letters, numbers and punctuation. Now it
  makes them capitals and symbols, as on a Mac keyboard.
- Fixed: a very quick key combination on the bar above the iOS keyboard, such as ⌘ with →, could send the
  arrow without ⌘ and leave ⌘ on for the next key. Swiping the bar still works as before.
- Fixed: on an iPad, the iOS keyboard's own key for hiding it left System Keyboard on in MiniBook, and a
  hardware keyboard stopped typing until you tapped the button twice. Now System Keyboard goes off, you
  can go on typing, and one tap brings the keyboard back. The same goes if iOS closes the keyboard by
  itself.
- Fixed: if you started sliding from the Mac's apps button and it was cancelled straight away, the Mac
  could still switch to the last app. Now the Mac's app switcher is closed first.
- If Move Left a Space or Move Right a Space on your toolbar can't work because the shortcut is turned
  off on the Mac, MiniBook now says so and where to turn it on, as the Apps page does. It can
  only tell for a Mac whose apps you see on the Apps page.
- On a Mac with two displays, the Spaces on the Apps page now follow the display you're looking at in
  MiniBook, and turn to its Space when you choose the other display. A Space that changes on the other
  display, or while you're scrolling through them, no longer moves the page.
- Fixed: on a Mac with two displays, a quick second tap on another Space could be ignored while the
  pointer was still moving to the first one's display. The Mac now goes to the last Space you tapped,
  and MiniBook tells you if it couldn't get there.
- The Workspaces page now also shows an Omarchy desktop's windows that are minimized or in the
  scratchpad. Tap “hidden” beside the number of the workspace you're on to list them, and tap one to bring
  it back to that workspace.
- The Workspaces page now shows how each workspace of an Omarchy desktop arranges its windows, with the
  signs of Omarchy's own bar: a square for tiling, a triangle for floating and a circle for scrolling. The
  new Layout button below changes the workspace you're on.
- On an Omarchy desktop, you can add more buttons to the toolbar: Minimize Window, Change Layout,
  Scratchpad, Clipboard Manager, Screenshot and Lock Screen. Choose Edit Toolbar in More. Minimize Window
  needs Omarchy 4.6 or later with its dock turned on. On 4.5 it works only on floating workspaces.
- On an Omarchy desktop, the Keyboard Shortcuts menu, Edit Toolbar and VoiceOver now name the keys as
  Omarchy does: Ctrl, Alt, Super and Print.
- Fixed: on the latest Omarchy, your workspaces and windows disappeared from MiniBook as soon as a window
  was in the scratchpad, minimized to the dock or in the console. (Omarchy with Hyprland 0.57 or later.)
- Fixed: with more than one monitor on Omarchy 4.6 or later, the second one's workspaces were numbered
  from 11 in MiniBook. They are 1 to 10 again, as in Omarchy's own bar.
- On an Omarchy desktop, Keyboard Shortcuts in More now lists Omarchy's own shortcuts, such as
  Keybindings, Clipboard Manager and Scratchpad, instead of a Mac's. With a keyboard attached to an iPad,
  so does the menu bar.
- On an Omarchy desktop, swiping with three fingers on the trackpad now does what it does on Omarchy 4.6's
  own: right for the next workspace, left for the previous one, up for the console and down for the
  Omarchy menu. Before, it sent a Mac's shortcuts. The console needs Omarchy 4.5 or later.
- If SSH is turned off on an Omarchy desktop, MiniBook can now turn it on for you. Tap Show Windows, or in
  Files tap Sign In over SSH and then Turn On SSH. MiniBook shows Omarchy's own command, opens a terminal
  there and enters it. You press Return and type that computer's password, and your windows or files appear.
  From then on, SSH there accepts only keys, no passwords. MiniBook adds one for this device.
- New help for sharing an Omarchy desktop with MiniBook: choose How to Set Up Omarchy in Computers.
- MiniBook now also says where to turn SSH on in the Omarchy menu, instead of asking you to check Remote
  Login, which only a Mac has.
- On an Omarchy desktop, the toolbar's Launcher button is now called Apps, as in Omarchy, with a grid
  instead of a magnifying glass.
- On an Omarchy desktop, the button that changes workspace and the button for the Workspaces page no
  longer look the same. The first shows # until MiniBook knows your workspace's number, and until
  then VoiceOver calls it Workspace Switcher.
- If a computer's settings or one of its passwords can't be saved, MiniBook now says which, and keeps
  what you typed so that you can try again.
- Fixed: if you saved a separate password for SSH, MiniBook now uses it right away when it signs in to
  show windows, apps or files.
- If you turn on Require Face ID for a computer and type a new password over the saved one before
  saving, MiniBook asks for Face ID once.
- App icons on the Apps page now show at once when you connect to a saved Mac again, instead of loading each
  time. MiniBook keeps them on your device, out of backups, and deletes them when you delete the Mac, change
  its address or turn Show Apps off.
- The Mac's battery and Sleep are now on the Apps page also where there's only room for its row of keys.
- More now has Applications, under On the Computer, which opens the Mac's Applications panel. In Edit
  Toolbar you can put it on the toolbar too. On macOS 15 and earlier it should open Launchpad instead,
  but we haven't been able to try that. If you have such a Mac, let us know what it does.
- In More, Show Apps and Show Windows now say that they use SSH, and Curtain Mode says why it isn't
  available. Both were meant to before, but iOS left them out.
- For a computer set to View Only, Keyboard Shortcuts in More is now dimmed, like everything else there
  that you can't use.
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

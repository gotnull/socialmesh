# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- Screen readers read the whole title of an empty screen, including its highlighted word.
- In a Handshake conversation, text typed while a message is going out stays in the field, and Send shows as unavailable until the radio has it. A sketch, Morse message or tune is cleared once it goes, even if its sheet was closed first, and reopening the sheet cannot send it twice.
- Handshake Morse keeps what was tapped and what was typed apart: Clear and Send act only on the one on screen. Send stays off while the message holds a sequence that is not a letter or a character Morse cannot carry, so what goes out is exactly what is shown.
- Handshake diagnostics record counts and outcomes, never the Morse or notes being entered.
- A Handshake conversation counts a message as read only once it is on screen with nothing covering it and the app open.
- The Handshake screen looks for people automatically only while it is in view, and people found while it is covered stay new until it shows again. The first-visit introduction steps aside when a request arrives, and the empty screen says "Find people nearby" until a look is actually under way.
- A Handshake request that is waiting for airtime reads as waiting for a reply once the radio sends it, and an accepted request stays in Requests as Connecting until the conversation opens. Clearing people nearby says so when it could not run.
- Handshake games: a refused answer to an offer is retried with Accept or Decline, a refused resignation asks again before it is retried, and a retry is withdrawn once the game moves on. The X on a finished game asks before deleting it from this phone. Show game opens the game you picked and outlines it, and each Connect Four column takes a tap across its full width.
- Primary buttons, red confirm buttons and your Handshake message bubbles use shades of the accent and red that keep white text at 4.5:1 or more, and Cancel and links in messages use readable colours. Links in Handshake messages and the sketch size meter work with screen readers.
- The moving mesh behind the Handshake introduction keeps moving smoothly for as long as it is on screen, without starting over every 14 seconds.
- A notification about a Handshake user nearby appears only after you have seen the Handshake introduction, with notifications on, and not while a Handshake screen is open in front of you.
- Firmware updates recognise the Heltec MeshPocket V2 as an nRF52840 board.
- The menu button on MeshCore tabs stays a menu button after the theme changes. Before, it could turn into a back arrow that left a blank screen. The Dashboard tab's menu button had the same problem, but its back arrow did nothing.
- After switching between a MeshCore radio and a Meshtastic radio, screens that need a connected radio see the new connection straight away. Before, some of them, such as Change Region's Save button, treated the radio as disconnected until the app was restarted.

## [2.2.0] - 2026-12-21

### Added

- Long-press a received MeshCore channel message and choose Path to see the repeaters it passed, in order, each named when one known repeater or room server matches its hash. The path is known for messages received while the app is connected to the radio.

### Fixed

- Disconnected from a MeshCore radio, the banner offers Scanner beside Reconnect, and the device sheet offers Scan for Devices (Cancel reconnect while a reconnect runs), so another radio, Meshtastic or MeshCore, can be chosen without waiting for the reconnect to the saved radio to time out.
- A node that NodeDex first learns of from the radio's stored node list is dated from when the radio last heard it, and is not counted as an encounter. Before, a node silent for months could show as discovered and encountered at the moment the app connected.

## [2.1.0] - 2026-12-18

### Added

- MeshCore room login can remember the room's password on this device. Opening the room's chat then logs in with it, and logs in again after the radio reconnects. Clear app data with keys and credentials removes remembered room passwords.

### Fixed

- A MeshCore room with no password can be joined with the password left empty.
- A room's chat shows whether you have joined it, with a banner that opens the room login. When the room grants read-only access, the banner says so and the message field is disabled. The login message also states read-only access instead of only "Joined".

## [2.0.1] - 2026-12-17

### Fixed

- The MeshCore Frequency scan updates the packet count while it listens on a preset. Before, the count often stayed at 0 until the preset finished.
- Region presets with the same radio settings, such as EU/UK (Narrow) and Switzerland, are one row in the Frequency scan and are listened to once. Before, the scan listened on the same setting twice and split its traffic across two rows.
- What's New shows the CarPlay and Apple Watch pages only on iPhone, as neither works on Android or iPad. On those devices a new install opens What's New on the newest page that applies to it.

## [2.0.0] - 2026-12-16

### Added

- SocialMesh runs on iPad as a native iPad app. Navigation moves to a rail at the side, and on larger windows each list sits beside what you pick from it: nodes and their details, conversations and the chat, NodeDex and a node's page, NodeDex groups and their nodes, Settings and Telemetry menus beside the open page. The map keeps its node list beside it, the dashboard and telemetry charts fill the width in columns, and both Meshtastic and MeshCore radios are covered. Narrowing the window, such as in Split View, opens what you picked full screen with your unsent message kept.
- On iPad, SocialMesh runs in one window at a time; a second window explains that the app is open in another.
- An automation trigger can watch several nodes. Add each node to the trigger's node filter, and it fires for whichever of them it applies to, such as a low battery on any of five family radios.
- The node silent trigger can wait up to 24 hours, in steps from 5 minutes. Before, it stopped at 2 hours, which is shorter than a quiet node's normal gap between broadcasts.
- MeshCore Tools has a Frequency scan. Choose region presets and a listening time, and the radio listens on each preset in turn and shows how many packets it heard there, busiest first. The radio's own settings are put back when the scan ends or is stopped, and on the next connection if the scan was cut short. Tap a preset that had traffic to open Radio Settings on its values. The screen stays on while a scan runs. Needs MeshCore companion firmware 1.18 or later.

### Fixed

- The Devices screen shows each radio on one row, with its signal reading beside the bars, instead of a details table under every radio. The list no longer moves while you pick a radio: the search banner stays in place between scans, radios keep the order in which they were found, and the radio you last used stays at the top.
- In MeshCore Radio Settings, the Region preset changes to Custom as soon as a bandwidth, spreading factor or coding rate is picked that no preset uses. Before, it kept showing the last preset's name.
- A MeshCore radio keeps receiving after Radio Settings moves it to a frequency far from its old one, such as another region. Before, it heard nothing until it next sent something. On companion firmware older than 1.18 the radio restarts after such a change.
- Node details, the node list and the scanner no longer cut off long labels in other languages or at larger text sizes; the text wraps instead.
- Automations, custom widgets, NodeDex, tasks, incidents and traceroute history stay on the phone when the app cannot open them at start-up, and load again on the next launch. Only a file that is damaged is replaced, and the old copy is kept.
- The Add Endpoint form scrolls when the keyboard leaves too little room on short screens, so its button can always be reached.
- Time labels near the right edge of telemetry charts stay inside the chart instead of running off it.
- A one-word label too long for its space, such as "Classification" in NodeDex details or "Encounters" on the NodeDex album cover, shrinks to fit instead of breaking in the middle of the word.
- A MeshCore direct message shows as delivered only when the person you sent it to confirms that message. Before, a confirmation could mark a different message delivered, and a message sent just before leaving the chat could keep its old status.
- On iPhone, a MeshCore radio that was switched off or out of range reconnects as soon as it is back, while the app is open. Before, the app stayed disconnected until it was restarted. The MeshCore device sheet also has Reconnect while the radio is disconnected.
- MeshCore discovery notifications work on phones set to a language the app is not translated into.
- The scanner's device count includes only the radios it lists, so it no longer reports a device above an empty list.
- The NodeDex link sheet marks a node online only when it was heard in the last 2 hours, the same rule as the node list.
- In the Messages contact list, the last message shows on up to two lines instead of one, for Meshtastic and MeshCore contacts.
- On iPhone, with Auto-reconnect off, the app no longer reconnects to a Meshtastic radio by itself after the connection drops, whether the app is open or in the background.
- On Android, with Auto-reconnect off, the app no longer keeps retrying a Meshtastic radio after the connection drops, and turning Auto-reconnect off stops retries already under way. The background connection notification is removed when the link drops instead of still reading "Connected".

## [1.90.0] - 2026-12-09

### Added

- On Android, the Devices screen lists attached USB serial radios so you can connect over a data cable.
- Swipe a message to reply in Meshtastic channel and direct chats.
- NodeDex has a NodeDex data screen, opened from the NodeDex menu, with what NodeDex records, its history limits, Clear location history and Clear NodeDex. Clear NodeDex covers the radio in use, or every radio if you choose.
- Settings, Account has Delete cloud data, which deletes everything Cloud Sync stores for your account and the app settings saved to it, with or without a subscription. It reports success only when nothing is left on the server.
- NodeDex data has Export NodeDex and Import NodeDex, free for everyone, so NodeDex can move to a new phone. An export is a file protected by a password you choose, and it includes your groups. Import also opens unencrypted exports from earlier versions.
- A node's NodeDex page has Forget this node, which deletes everything NodeDex recorded about it. A forgotten or cleared node returns only if your radio hears it again.

### Changed

- With Provide phone location on, your phone's position goes to your connected radio, and the radio's Position settings, Smart Broadcast included, decide how often it is broadcast. Settings has a new Location update interval for how often the phone updates the radio, from 10 seconds to 15 minutes.
- Position settings for a radio without GPS say when your phone supplies its location.
- NodeDex no longer uploads entries to Cloud Sync, and the Cloud Sync screens and help no longer list NodeDex. NodeDex data that was stored in Cloud Sync has been deleted; the NodeDex on your devices is unchanged.
- Clear app data also clears NodeDex on this device, for every radio you have used, including NodeDex groups and the presence history, and deletes its Cloud Sync copy.
- NodeDex keeps less history about other radios: presence history for 30 days, each node's latest position exactly and older positions rounded to about 110 metres, all positions removed after 90 days, and visited areas for 12 months after a node was last seen there. History recorded before the update stays as it is unless you apply the limits to it from NodeDex, History limits.
- NodeDex records a node's position only when your radio hears it live, never from the radio's stored node list.
- Clear all data is now Clear app data, and its confirmation lists exactly what is deleted and what is kept. Keys and credentials are kept unless you choose to delete them, which asks for its own confirmation.
- Reset local data is now Reset messages and nodes, and its confirmation lists what it deletes and keeps.
- Deleting your account asks you to sign in again before anything is deleted, and stops with a message if any of your data on our servers cannot be removed.
- Sharing a Sigil Card sends only the card image made on your phone. Nothing is uploaded, and a nickname you gave the node is never sent to SocialMesh.
- SocialMesh sends identity information over the radio only when you act, never in reply to a request from another node.
- While file transfer is turned off, SocialMesh ignores incoming file offers and transfer packets.
- SocialMesh no longer declares the microphone permission on Android. No released feature records audio.
- Sharing an automation with a geofence shares its radius but not its location. Whoever imports it picks their own location before turning it on.
- The privacy policy, updated 8th December 2026, describes what Cloud Sync stores, and SocialMesh asks you to accept it again.
- After Clear app data, settings saved to your account are no longer written back at the next launch. Settings, Account offers Restore settings to bring them back.
- Deleting your account while a Cloud Sync subscription is set to renew first says that the App Store or Google Play keeps charging until you cancel it there, and offers the subscription page.
- When an automation or widget is deleted with Cloud Sync on, the cloud keeps only a deletion marker, without the item's content, so your other devices remove it too.
- The Data Export screen no longer has Clear everything on this screen, which repeated what Settings already offers. Each kind of data on that screen still has its own Clear button.
- On iPhone, NodeDex is no longer included in iCloud or computer backups. To move NodeDex to a new phone, use Export NodeDex and Import NodeDex.
- NodeDex records where other radios were, and the areas they and your radio were in, only after you turn on Record node positions in NodeDex data. It is off by default, including after updating. Positions already saved are kept.

### Fixed

- The detailed Android connection notification shows the radio's known node count and the actual time of its last message.
- First-run setup saves progress after pairing and hands the connection back to automatic reconnect.
- Deleting your account removes every database the app keeps on the phone, including incident, NodeBoard, operations, pet, translation and overlay data.
- The Cloud Sync card names your actual plan: monthly, yearly, or included with your account.
- Clear app data keeps the profile name and Member since date saved to your account.

## [1.89.0] - 2026-12-03

### Changed

- Share Channel shows the channel's QR code and shares a link that carries the channel itself, so it works offline and without signing in. The Share Invite Link option is gone; Share Channel covers it.
- Channel links and invite links made with earlier versions open a message asking for the channel's QR code instead.
- The private key backup in Security settings is kept in this phone's secure storage and stays on this phone.
- IFTTT webhook keys and custom webhook URLs are kept in the phone's secure storage and are left out of synced settings.
- A device configuration backup file holds the radio's settings, channels and admin keys but not its private key. The private key has its own backup in Security settings.
- English text uses Australian spelling throughout, such as colour, centre, neighbour and optimise.

### Fixed

- The back of a NodeDex card fits its details on a short card, such as a phone held sideways, instead of running past the bottom edge.
- The help text under the IFTTT key field wraps instead of being cut off.

## [1.88.0] - 2026-12-01

### Fixed

- Returning to SocialMesh on Android while a Meshtastic radio is still configuring lets the current connection finish. A session that becomes ready during Bluetooth recovery now stays connected.
- On Android, SocialMesh reconnects to a paired Meshtastic radio on its own after the connection is lost, however long the radio is gone. It connects to the radio directly instead of waiting to see it in a short scan, keeps trying every 30 seconds rather than giving up after a minute, and does this after every connection, including the automatic one when the app starts. While it is reconnecting, the notification says so instead of still showing the radio as connected.
- MeshCore channel messages show who sent them. The sender's name was shown as Unknown with the name left at the start of the message text, while the notification for the same message showed it correctly.
- A MeshCore direct message sent with automatic routing no longer reports "Failed to send message" when its delivery receipt arrives late over a long route. A late receipt for an earlier attempt now counts as delivered, so the app stops sending further copies.

## [1.87.0] - 2026-11-29

### Added

- MeshCore Trace Path can follow a route you build yourself. Choose Build a route, then tap repeaters by name in the order the trace should travel, or type a key prefix for one your radio has not heard. Drag hops to reorder them, reverse the route with one tap, and pick whether the trace comes back the same way. The hop hash can be 1, 2 or 4 bytes, and the sheet shows how many hops that leaves room for. When several known repeaters share a hop's prefix, the hop says how many. The route stays put between attempts until you connect a different radio. A result offers Trace again, and for a one-way route Trace reversed, which runs the hops in the other order.
- When a MeshCore trace to a contact times out, Find where it stops retraces the contact's route one repeater further each time until a hop does not answer. It names that hop and the last one that did, and shows the signal each way on every link that answered. Edit as route opens the contact's route in Build a route so you can change a hop and try again.

### Changed

- MeshCore trace results show each radio link instead of each hop. A trace that comes back the same way lists every link once with how well it was heard each way, such as Out 6.0 dB and Back 2.5 dB between you and a repeater, so a link that works one way but not the other stands out. A one-way trace lists its links in the order travelled. When there are several links, the one with the lowest reading is marked as the weakest. Hops are named when one known repeater, or a companion relaying with client repeat on, matches them.
- Opening Trace Path from a contact's page now selects that contact.
- Channel messages and room posts that waited on your MeshCore radio while the app was disconnected now arrive as one notification per channel or room, such as "Public: 3 messages received while disconnected", instead of one alert each. A channel or room with a single waiting message still shows it, direct messages still notify one by one, and messages that arrive while connected are unchanged.

### Fixed

- Saving a MeshCore repeater's frequency, bandwidth, spreading factor or coding rate from its admin settings now works. The app sent the four values separated by spaces, which repeater firmware rejects because it expects commas.
- The repeater admin setting to sync the repeater's clock on login now does so. Logging in as admin to a repeater with it on sends the phone's time, which the repeater accepts only if it moves its clock forward. The setting was saved but never used.
- Repeater admin settings no longer count a setting as saved when the repeater refused it. The summary now quotes the repeater's reply, and after a radio change it says the change takes effect when the repeater reboots.
- MeshCore radio settings no longer show placeholder values when opened before the radio has reported its settings. The sheet now waits for the radio's own values, and Apply stays off until they arrive, so firmware defaults can never be written to the radio by mistake.
- The region preset in MeshCore radio settings switches to Custom as soon as you type a frequency or power that no longer matches it.
- Help text under the fields in MeshCore repeater admin settings wraps instead of being cut off after one line.
- The Apply and Clear buttons on a MeshCore contact's manual path sheet no longer hide behind the keyboard.

## [1.86.0] - 2026-11-28

### Added

- The MeshCore QR scanner can read a contact or channel QR code from a picture in your photo library, such as a screenshot someone sent you. Tap the photo button next to the torch.

### Changed

- The US bandwidth note in MeshCore radio settings is now shown as information instead of a warning. It appears on the standard USA/Canada preset that MeshCore radios in the US use, so the amber warning style suggested something was wrong with a normal setup. The wording is unchanged.

## [1.85.0] - 2026-11-26

### Changed

- Each radio's node list is now kept in its own encrypted database, one entry per node, instead of one long text value in the app's settings that was rewritten in full on every change. Saving a few nodes on a large mesh no longer rewrites them all, and the app no longer loads every node through its settings at launch. Existing node lists move across the first time each radio connects.
- Shake to report a bug samples the phone's motion sensor about 15 times a second instead of 50 while the app is open, so it uses less battery. A firm shake still opens the report.
- A first connect to a radio or MQTT feed with thousands of nodes fills the node list about five times faster: a 20,000-node radio now takes about 3 seconds instead of about 15. Nodes arriving in a burst are added a few times a second rather than one at a time, and a single new node still appears straight away.

### Fixed

- The node list from your first connection to a radio is saved. Connecting to a radio the app had never seen showed its nodes but often saved only some of them, or none, so the list was nearly empty the next time you opened the app without the radio. A later connection saved it as normal.
- Switching from one Bluetooth radio to another without closing the app no longer leaves some of the first radio's nodes in the second radio's node list. They were never saved, so closing and reopening the app showed the right list.
- Radio Data offers to share or move a radio's data only to radios of the same kind: Meshtastic with Meshtastic and MeshCore with MeshCore. A MeshCore and a Meshtastic radio were offered to each other, though their data has nothing in common.
- Filter chips, section headers and other counts outside a sentence now show a thousands separator too, such as All 20,004, in the same style as the rest of the app for your language. 1.84.0 added it only to counts inside text such as Nodes (20,004).
- A failed connect on the Devices screen now says what went wrong in plain words, such as that the connection timed out or the device disconnected, instead of showing the raw error text from the Bluetooth plugin.
- When a MeshCore radio drops out by itself, such as going out of range or switching off, the app now notices straight away: it shows MeshCore Disconnected and starts reconnecting, or sets up the background reconnect while the app is in the background. It used to keep showing the radio as connected and only reconnected the next time the app came to the front.
- MeshCore screens such as Messages no longer stay on MeshCore Disconnected after the radio has connected. A connection that completed at the moment the app started tracking the radio's state could be missed, so the screen kept the old state while the device sheet showed the radio as connected.

## [1.84.0] - 2026-11-25

### Added

- MQTT settings can find the root topics in use near you. The search button on the Root Topic field listens to your broker for a minute and lists your region, state and city topics with the nodes heard on each, plus the other active topics nearby. Picking one fills in the field; nothing is sent to the radio until you save. It also checks a typed topic against the firmware's rules. The Root Topic field now accepts the firmware's full 31 characters instead of 30.
- Node cards in the Nodes list show the node's hardware model, such as Heltec V4, once the node has announced it.
- Radiation readings (microroentgen per hour) from a node's environment sensor now show in Environment Metrics, with their own filter and chart, on the dashboard Environment widget, on World Mesh node cards and in the environment CSV export. A node with only a radiation sensor now records history too.

### Fixed

- Usage analytics and crash reporting now stay off from the moment the app first starts until you choose to share them. On a fresh install they were briefly on before the app switched them off, and crashes recorded while crash reporting was off could be sent later if you turned it on. Those are now deleted instead.
- Crash reports you choose to share no longer include your saved radio's Bluetooth identifier, profile text from a failed profile save, or email addresses, phone numbers and keys found in error messages and the steps leading up to a crash.
- Buying a pack you already own no longer opens the payment options. The App Store or Google Play and Stripe were offered side by side even when the pack was already unlocked through the other one, or through the Complete Pack, so it could be paid for twice. The app now says you already own it and charges nothing.

- Resend now works on a direct message that only a relay node acknowledged. Tapping it used to do nothing visible: the message went out again, but its bubble kept showing the relay's tick. It now shows the new attempt and its outcome. A message the recipient has already confirmed is never sent again.
- After you disconnect from a MeshCore radio over Bluetooth, the Devices screen lists it as MeshCore straight away. It briefly showed a Meshtastic badge until the scan found the radio, and tapping it in that moment tried a Meshtastic connection.
- While the Devices screen is still searching, it says it is looking for Meshtastic and MeshCore radios when MeshCore support is on, instead of Meshtastic devices only.
- Connecting to a radio, or an MQTT feed, that reports thousands of nodes no longer freezes the app. NodeDex linked every recently heard node to every other, copying each node's links per pair, so a node database of 20,000 froze the app for minutes while its memory climbed; it now links the 64 most recently heard nodes in each window and keeps each node's 256 strongest links. Node names from a large node database are also saved in batches rather than one full rewrite per node. A first connect to a 20,000-node radio now finishes in about 15 seconds.
- Counts of 1,000 or more show a thousands separator in your language, such as Nodes (20,004).

## [1.83.1] - 2026-11-25

### Changed

- Meshtastic protobufs updated to v2.8.3. Radio Configuration shows a FEM LNA that the radio has set to automatic as automatic, instead of saying the radio has none, and leaves the setting as it is when you save.

### Fixed

- Searching Settings for Clear Stale Nodes now shows its After x Days slider while the setting is on, as the full Settings list does.
- The Devices screen no longer says a saved Wi-Fi or USB radio was not found just because a Bluetooth scan did not list it; that scan only finds Bluetooth radios. When a saved Wi-Fi or USB radio really cannot be reached, the banner now gives advice for that connection instead of Bluetooth advice.

## [1.83.0] - 2026-11-24

### Added

- MeshCore messages that other apps send compressed now read as normal text instead of a string starting "s:".
- MeshCore Nodes can broadcast your contact across the whole mesh as well as to nearby radios.
- MeshCore contacts can be added from meshcore-open's contact card links (`meshcore://contact/add?...`), pasted or scanned, with the contact's name and type.
- MQTT settings and the node status message no longer cut an emoji in half when text reaches the byte limit; half an emoji is invalid text and could break how the screen draws it.
- English text now spells "favourite" the Australian way throughout.
- Each MeshCore radio now keeps its own message history and unread counts, as Meshtastic radios do. Connecting a different MeshCore radio no longer shows the previous radio's conversations, and switching back brings them back. Existing history moves to the first MeshCore radio you connect after updating.
- MeshCore message history is now stored in an encrypted database, like Meshtastic messages, instead of plain app settings. Existing history moves across on first launch, one conversation at a time, so nothing is lost if the app is closed partway through.
- MeshCore contact cards say "1 hop" instead of "1 hops", with correct plural forms in every language.
- Adding a MeshCore contact whose shared name is longer than the radio stores no longer fails; the name is shortened to fit.
- MeshCore Trace Path now follows the contact's own route out and back, as meshcore-open does, so contacts more than one hop away can be traced. A failed or timed-out trace offers Retry and Back, and the sheet explains that a chat contact answers only if it repeats packets.
- MeshCore Trace Path has a search field for picking a contact, and its Run trace button stays at the bottom of the sheet, above the keyboard. With a few hundred contacts most could not be reached, and the button sat below the whole list.
- MeshCore channels can now be cleared of their messages on this device from the channel's long-press menu, as Meshtastic channels can.

### Fixed

- MeshCore contacts now appear where they really are on the map. Positions were read at a tenth of their real coordinates, which moved a network in New Zealand to central Africa and piled every contact that had never shared a location off the West African coast, at latitude 0 and longitude 0, where nothing should have been drawn at all. Both are fixed. Your own position on the path overlay and the Tools screen had the same error.
- A MeshCore radio's full contact list now loads. Syncing stopped after about twenty contacts when the app asked the radio for its own details at the same moment, and the short list was shown as if it were complete. With a few hundred contacts on the radio, most never appeared on the map or in Nodes.
- MeshCore map markers now match the Meshtastic map: a circle in the contact's own colour with its initials, a small badge for chat, repeater, room or sensor, and a "?" badge once a contact has not been heard for a day instead of fading out. Your own radio pulses, like your own node does on the Meshtastic map. The old markers were drawn off-centre, with the badge hanging outside the circle. Marker clustering is now one setting shared by both maps.
- MeshCore Nodes now warns when the radio's contact list is full and new contacts are not being saved, and a contact the radio removes to make room for a new one disappears from the list straight away instead of lingering until the next refresh.
- MeshCore messages waiting on the radio no longer stall behind channel data. When the queue held binary channel data the app waited for a reply it never recognised, then stopped fetching until its next check about a minute later.
- MeshCore Trace Path now shows the signal on the last leg back into your radio, which the firmware reports and the app dropped, and reads traces that use multi-byte path hashes.
- A MeshCore radio set below 0 dBm now shows its real transmit power instead of a figure near 250 dBm, and its storage figures are read at their full size.
- MeshCore routes through networks that use 2- or 3-byte path hashes now read correctly. The app took the whole path length byte as the hop count, so such a route showed as 65 or more hops, its path bytes were cut wrongly, and writing the contact back changed its route. Hop counts, the route on the map and contact writes now follow the hash width.
- A MeshCore message relayed once is now shown as "via 1 hop" instead of "direct".
- MeshCore sensor telemetry no longer loses readings after an unrecognised value. The app skipped several sensor types (power, concentration, distance, energy, direction, colour and generic sensors) by the wrong number of bytes, which garbled or dropped every reading after them.
- MeshCore room server posts no longer start with stray characters. A room forwards each post with four bytes of its author's key ahead of the text, and the app showed those bytes as text. Replies to repeater and room server CLI commands also stay in the CLI screen instead of appearing as chat messages.
- MeshCore direct message threads now survive closing the app. The Contacts list under Messages was rebuilt from a saved contact list that was never written, so after a restart it showed "No conversations yet" even though every message was still stored. Threads are now rebuilt from the stored messages themselves.
- MeshCore messages now stop at what the radio can send. The composer allowed 500 bytes, so a direct message over 158 bytes failed outright and a long channel post went out cut short while your own copy showed it in full. The composer now shows a byte counter and holds direct messages to 158 bytes and channel posts to 160 bytes less your node name and ": ", replies included.
- MeshCore contact auto-add settings now work. A radio in its default state adds every contact it hears and ignores the per-type filters, yet the settings showed every type switched off, and turning one on or off changed nothing. The settings now show what the radio really does, and the first change switches the radio over to using the filters, keeping its other settings as they were.
- Adding a MeshCore contact from a pasted link now describes what the link holds: the contact's signed advert, with its name, type and location when shared. The confirmation used to say "Full (path + location)", but a link carries no route; the radio works the route out itself.
- Searching MeshCore Nodes for a name that matches nothing no longer hides the search field. The "No matches" screen used to replace the whole list, search bar included, and its "Show all contacts" button reset only the filter chips, so a search left behind from earlier could not be cleared. The search bar and chips now stay in place, as on the Meshtastic Nodes screen, and "Show all contacts" clears the search too.
- MeshCore names with accents or emoji now show correctly for contacts, channels and your own radio. They were read one byte at a time, so "Port Phillip 📡" came out as "Port Phillip ð¡".
- MeshCore contacts now show when they were really last heard. Every contact counted as just heard each time the list loaded, so the map, the dashboard's online count and sorting treated week-old contacts as fresh. Contacts not heard for a day now get the stale badge on the map.
- Setting or forcing a MeshCore contact's route, and sending a message with automatic routing, no longer unfavourites the contact, revokes its telemetry permissions or wipes its location. Each of those saves rewrote the contact without them.
- MeshCore direct messages close to the 160-byte limit are no longer lost. The app dropped any frame over 172 bytes while the radio sends up to 176, and the radio had already handed the message over, so it never arrived.
- Applying MeshCore radio settings no longer switches off client repeat. The app left the repeat setting out, which the radio reads as off and saves.
- Searching MeshCore Nodes or Messages with the keyboard open now shows the results. The list shrank to a sliver above the keyboard, so only the top edge of the first match was visible.
- "Broadcast my contact" on MeshCore now works. It asked the radio to share its own entry from the contact list, which it never has, so it always failed; it now sends the radio's own advert. Send Advert on the Tools screen and the dashboard also report a failure instead of always saying it was sent.
- SocialMesh now sets a MeshCore radio's clock each time it connects. A radio without a clock of its own came back from a restart with the wrong time, and other radios ignored its adverts as repeats, so it seemed to vanish from their maps and contact lists.
- Sharing a MeshCore contact as a meshcore:// link now works, and links from other MeshCore apps import. The app expected the radio's export in a different format, so sharing failed for almost every contact you had heard directly.

## [1.82.0] - 2026-11-24

### Added

- Range Test now records the Range Test module's own packets. Press Start and every `seq` packet your radio hears is saved with its SNR, RSSI, this phone's location and the distance to the sender, even after you leave the screen. Recorded tests are listed on the Range Test screen, where each shows how many packets arrived out of how many were sent and flags the gaps. A test exports as CSV, with the radio's rangetest.csv columns, or as KML for Google Earth and other map apps, with each packet placed where it was heard and coloured by signal. The radio's own CSV only exists on ESP32 boards with Wi-Fi, so this is the only record for most radios. Range Test is still hidden on firmware 2.8 and later, which no longer includes the module.

### Fixed

- Saving Range Test settings on a receiver no longer turns it into a sender. The screen replaced a sender interval of 0 with 60 seconds, so every save made the radio broadcast test packets. Off now means receive only. The other interval choices match the official app, and sending is refused while the primary channel uses a public key, because a sender on that channel would broadcast test packets to every radio within range of it.
- Range Test no longer sends its own direct messages to a chosen node and reads unrelated node updates as results. Those were not Range Test packets and cost airtime on every interval.
- Range Test lists every reading from the current test instead of only the last 10. A reading the radio did not report SNR, RSSI or distance for now shows "--" in that column and is left out of the averages. Before, it showed -10 dB, -100 dBm and 0 km, which looked like real measurements.

## [1.81.0] - 2026-11-23

### Added

- The Scanner's "Connecting..." screen now has a Cancel button when you tap a Meshtastic radio, not only while it auto-reconnects. Cancel stops the attempt and drops back to the list of radios, so a connection that hangs no longer needs a force quit. A cancelled attempt that finishes late no longer marks the radio connected or shows an error.

### Fixed

- VoiceOver and TalkBack now read the settings cog at the bottom of the side menu as a "Settings" button. It used to be announced with no name at all.
- Connecting to a radio from the Scanner no longer leaves the screen stuck on "Connecting..." after an earlier attempt to a different radio failed. The new radio connected in the background while the Scanner waited on the old one, and only a force quit got past it.

## [1.80.0] - 2026-11-19

### Added

- Traceroute history shows the round trip time beside the hop counts: how long the reply took, from sending the request to getting the response. Only traceroutes run from now on have it; older entries did not keep the send time.

### Fixed

- Channel message notifications name the channel again when it has no name of its own: an unnamed primary channel now reads "Primary Channel" instead of leaving the title cut off after "in". Notifications that arrive while the app is in the background also use the translated channel label rather than English.
- A message no longer stays on "Sending" when you leave the chat before the radio has taken it. It now moves to sent, or to failed with a retry button, whether or not the chat is still open.
- Muting a channel now sticks after the app restarts. The channel menu showed "Mute Notifications" for a channel that was already muted, and tapping it switched that channel's notifications back on.

## [1.79.1] - 2026-11-17

### Fixed

- Remove Stale Nodes now waits for the radio to confirm each removal before sending the next. A radio that falls behind can no longer drop removals the app counted as done, and a radio that stops answering ends the run with those nodes reported as not removed.

## [1.79.0] - 2026-11-17

### Added

- Remove nodes that have not been heard for a chosen number of days. Device Management > Remove Stale Nodes shows how many nodes a threshold of 1 to 180 days removes, then removes them from the radio and the app; Settings > Data & Storage > Clear Stale Nodes does the same for the app after every connect. Favourites, ignored nodes, nodes never heard and your own radio are always kept, and nodes with a PKC key are kept for at least 7 days.

### Changed

- Searching inside a chat now also matches the sender's long or short name, so you can find every message a node sent to a channel, not just messages containing the word you typed.

### Fixed

- Switching radios while a waypoint was arriving no longer raises an error in the background.
- MeshCore radios with more than eight channels now show all of them. SocialMesh read only slots 0 to 7, so channels in higher slots, including private ones, were missing; it now reads as many slots as the radio reports and can add channels in any free slot.

## [1.78.0] - 2026-11-16

### Added

- Set the status message your radio broadcasts to the mesh (firmware 2.8 and later). Open your own node's details and tap the Status row; other nodes see the status in their node list. Saving does not restart the radio, and saving an empty field clears the status. The same row works on a node you are administering remotely once it has answered.

### Fixed

- Saving Mesh Beacon settings no longer starts a "device rebooting" countdown or waits for the radio to reconnect. The radio applies them without restarting.
- Searching Settings for remote administration shows the same Remote Administration card as the full list: the node you are configuring, how many nodes you can administer, and the Admin Keys note. It used to show a plain row that looked the same whether or not you were configuring another node.
- While you are configuring another node through remote administration, Settings > Region / Frequency now opens Radio Configuration for that node and names it, instead of changing the region of the radio your phone is connected to and rebooting it.
- Device Config shows the same remote administration banner as the other radio settings screens.
- Settings > MQTT now says when nothing from the server can reach your radio because no channel has Downlink Enabled turned on, and where to turn it on. Downlink is off by default, so MQTT could show as connected while no messages ever arrived.
- Channels on the default key now say "Public default key" instead of "No encryption" in the channel list, and the channel's menu and QR sheet no longer call them "Encrypted". Their messages are encrypted, but with a key every Meshtastic radio has. The labels and the Encrypted filter now follow the firmware's rules, so a secondary channel with no key of its own shows its primary channel's state, and the one-byte key 0 counts as no encryption.
- MQTT through the phone (MQTT Client Proxy) now connects when the radio's server address is empty. The radio treats an empty address as the default Meshtastic server with its public login, and the app now does the same instead of refusing to connect.

### Changed

- The lock beside each channel now shows how exposed the channel is, as in the official Meshtastic app: green for a channel with its own key, yellow for no key or the public default key, red when such a channel shares precise location, and a warning badge when it also sends that location to MQTT.
- The copyright line on the launch screen, the splash screen, the Scanner and Settings > Open source licences now names GOTNULL PTY. LTD., the company that publishes SocialMesh, and says the app is licensed under GPL-3.0-or-later. It used to name SocialMesh, which is the app's name rather than a company, and claimed all rights reserved, which the GPL licence contradicts.
- The Terms of Service and Privacy Policy now name GOTNULL PTY. LTD., PO Box 5062, Moreland West VIC 3055, Australia, as the company you are dealing with. Before, the Terms called the agreement one between you and SocialMesh, which is the app's name, and the Privacy Policy named no company at all. Because of this, the app asks everyone to accept the updated Terms and Privacy Policy once.

## [1.77.0] - 2026-11-06

### Fixed

- Connecting to a Meshtastic radio no longer floods the mesh. Every time the app connected or reconnected, it asked every node in the radio's node list for its position, one after another. With a few hundred nodes that was a few hundred radio transmissions, plus every reply, on each reconnect. It no longer does. The radio already hands over each node's last known position when it connects.
- Refreshing positions from the Map, the Dashboard quick action or a widget button now asks only the nodes heard in the last two hours, the most recently heard first, and at most 16 of them, which is as many as the radio can queue at once. It used to ask every node the radio had ever stored, including ones long out of range, and the radio dropped whatever did not fit in its queue or pushed out other nodes' traffic to make room.

## [1.76.0] - 2026-11-03

### Added

- A lost or replaced radio's stored data can be handed to the new radio. In Settings > Radio data, the Move action on the old radio's row moves its messages, nodes and history to another radio, such as the replacement you have just connected. What the new radio had stored itself is kept as a separate entry you can delete, so nothing is overwritten. The old radio then leaves the list, and if it ever connects again it starts with no data.
- Contacts, the Dashboard, Settings and the telemetry logs (Device Metrics, Environment, Power, Air Quality, Position, PAX Counter, Detection Sensor and Traceroute History) show a scroll bar while you scroll. Press and hold it to drag through a long list.

### Changed

- Updated to the Meshtastic 2.8.2 protocol definitions. The app now knows the Seeed MeshPager X2, Radioddity Nodara and RAKwireless WisMesh Pod by name, and shows the Seeed Wio Tracker L2 under its released name. The description of the All (Skip Decoding) rebroadcast mode now says what current firmware does: it behaves like All, because skipping decoding only ever applied to the Repeater role, which firmware no longer supports.
- Radio settings screens now say when they are changing a remote node. While Remote Administration points at another node, a banner at the top of each config screen names it, so you can see where a save will go before you make it. Device Management already did this; the other screens did not.
- Position settings no longer offer the GPS pin choices on boards whose maker wires the GPS, such as the T-Beam, T-Echo and Wireless Tracker. Those pins are fixed in the hardware, so setting them did nothing. Boards built by hand keep the settings, and so does any radio whose model the app does not know yet.
- Reset Node Database no longer empties the node list for every radio set to share data. On a radio that shares data with another, it resets only the radio, which relearns the mesh, and the app keeps the shared list, since it holds the other radios' history too. The Reset Node Database row and its confirmation say which of the two will happen. A radio that keeps its own data is reset as before, on the radio and in the app.

### Fixed

- Message history survives a restart again. On some phones it vanished every time. The message database is encrypted, and its key could be deleted while the database stayed on disk, either by Settings > Clear all data or, on Android, by the secure storage plugin wiping its whole store after an unrelated error. From then on the app could not open the database at launch, held messages in memory only and lost them on the next restart. Clear all data keeps the key now and the plugin no longer wipes its store. A database that can no longer be opened is set aside (kept, not deleted) and a new one started, so messages are saved again. History written under the deleted key stays unreadable.
- MeshCore messages reach the app again. If Messages was open before the radio connected, which is usual after a restart, the app never asked the radio for waiting messages for the rest of the session. Messages that arrived while the phone was away now come in as soon as the contact list has loaded, a burst arrives in full instead of one at a time, and nothing is pulled from the radio before its sender can be matched, so none are dropped.
- A long MeshCore contact list now loads in full over a slow Bluetooth link. The app gave the whole list 10 seconds and kept whatever had arrived by then. It now waits as long as contacts keep coming.
- Settings > Message history now does what it says. The limit you picked was saved but never applied, and the app always kept the newest 500 messages in each conversation while the setting showed 100. The limit is now how many messages each Meshtastic conversation keeps: 500 (the default), 1,000, 2,000 or 5,000. A saved limit below 500 counts as 500, so no conversation loses messages it already had. Lowering the limit trims a conversation to the new size the next time a message arrives in it.
- Radios set to share another radio's data show the full shared node list after you switch between them. Switching from one to the other emptied the list and only reloaded the stored nodes when the storage changed, which it does not when both radios use the same data, so the list held just the nodes the new radio sent itself. Which one you saw depended on the radio you were connected to before.
- Connecting a radio for the first time no longer risks what it stored in its first seconds. The radio reports who it is several times while the connection settles, and each report moved its new storage into place at the same moment as the others. One of them could fail, and if the storage was still small, a late one could delete what the first had just moved. The reports now take their turn.
- Waypoints are saved again after you switch to another radio. The waypoint list stayed tied to the store of the radio it first loaded with, and a switch replaced that store with one that was never opened. From then on, waypoints you created or received were neither saved nor shown, the map kept the previous radio's waypoints, and the minute-by-minute expiry cleanup failed until the app restarted. The list now moves to the new radio's waypoints when you switch.
- A saved radio that is switched off no longer blinks in and out of the Scanner list. Its placeholder row came back at the start of every 10-second scan after a scan had already reported it not found.

## [1.75.0] - 2026-10-22

### Fixed

- After a force quit, the app reconnects to your radio on its own again. On slower phones the reconnect at launch started before Bluetooth had reported that it was on, took it as off and gave up, and nothing tried again.
- When the Scanner reconnects to your saved radio by itself, it now returns you to the app once the radio is connected. It used to stay on "Auto-reconnecting...", and tapping Cancel there disconnected the radio it had just connected.
- If Bluetooth was off when you opened the app, turning it on now reconnects your radio. Before, nothing happened until you went to the Scanner.
- The Scanner no longer holds you on "Auto-reconnecting..." while a background reconnect that could not find your radio waits to try again. It shows the device list so you can pick a radio, and if the background reconnect reaches the radio while you wait, it returns you to the app.
- A radio that is switched off, goes out of range or is taken by another device now drops off the Scanner list within about half a minute. It used to stay listed with its last signal strength, and tapping it timed out.
- The Scanner shows the name a radio is broadcasting now. A radio re-flashed with different firmware could appear under its old name, such as a Meshtastic radio listed as "MeshCore-...".

## [1.74.0] - 2026-10-20

### Added

- Channel and direct message history and the Nodes list show a scroll bar while you scroll. Press and hold it to drag through a long history; dragging it to the bottom returns to the latest message.
- MeshCore radios on firmware 1.18.0 or later can be shut down from MeshCore settings. The app reads the firmware's protocol version when it connects and only offers the option where the radio supports it.
- Radio Tuning in MeshCore settings, also for firmware 1.18.0 or later, sets listen-before-transmit, the interference threshold, the receiver gain reset interval and the flood and direct rebroadcast delays. It reads the radio's current values when it opens, sends only what you change, and names any setting the radio refuses along with its reason.

### Changed

- The Display, Mesh Beacon, Traffic Management and Canned Messages settings screens use the same section headers and rows as the rest of Settings.

### Fixed

- After consenting to MQTT map reporting, the app no longer sticks on "Configuring" and refuses every settings change until it is reset. Broker messages were reaching the radio before its configuration had finished, and over Bluetooth that traffic kept the radio from ever finishing. They now wait. Only channels with downlink enabled are subscribed.
- Bluetooth scanning explains an empty result. The scanning banner stays up between scan cycles, and a scan that finds nothing lists the usual causes, including ESP32 radios that turn Bluetooth off while Wi-Fi is on. On Android, a missing permission or Location being off shows a card with a shortcut to settings instead of a raw error.
- On Android 12 and later, Bluetooth scanning no longer depends on Location services being on.
- Long-pressing your own radio in the Nodes list no longer offers "Message", and the circle at the top of that sheet uses each node's own colour rather than the accent colour.
- The circle that replaces the "Node Details" title as you scroll uses your own node's colour, matching the large circle above it.
- The device configuration restore sheet no longer shows its heading twice.
- Rebooting, shutting down or resetting a remote node from Device Management no longer reports success for a command the node ignored. Without an admin session the remote radio drops these commands, so the app now requests a session and asks you to try again. The screen names the node it is acting on, stays open after a remote command, and hides Sync Time, which only ever set your own radio's clock.

## [1.73.0] - 2026-10-12

### Changed

- CarPlay asks for Siri permission the first time it is used, rather than at app launch. Read-back and voice replies from the CarPlay lists need it, and people who never use CarPlay are no longer asked at all.

### Fixed

- First-time setup with a MeshCore radio no longer stops on the Meshtastic region picker. MeshCore radios have no Meshtastic region, so setup waited for one, gave up and showed a picker that could not apply anything to the radio, then sat on "Applying..." with back navigation blocked and no way into the app. They skip it now.
- Choosing a region during first-time setup of a Meshtastic radio with no region set now writes it to the radio, waits for the radio to confirm it, and continues setup. Before, nothing was sent.
- With Meshtastic 2.8 and later, the telemetry a radio replays from its node database after connecting is treated as a cached record rather than a new reception. It no longer counts toward mesh health, replaces a node's signal readings or a more recent reading, appears in history charts at the time the radio last heard the node, or adds a node the app has not seen.

## [1.72.0] - 2026-10-08

### Added

- LoRa settings expose external FEM LNA control separately from SX126x RX boosted gain, with disabled controls when firmware cannot report support or the radio has no controllable FEM.
- The LoRa settings screen shows a notice when a US node runs below 500 kHz bandwidth, whether through a preset such as Long Fast or a custom setting. It explains the FCC Part 15.247 minimum for digital modulation systems and notes that Meshtastic 2.8 and later sets up new US nodes on Long Turbo; it does not call the existing configuration illegal.
- MeshCore radio settings show the same kind of notice when the USA/Canada or USA Arizona preset is active below 500 kHz, and note that radios on different bandwidths cannot hear each other. Custom configurations are not flagged, since MeshCore does not report a region.

### Changed

- Updated cloud_firestore, video_player, sensors_plus, cupertino_icons, share_plus, align_positioned, device_info_plus, package_info_plus, xml and url_launcher. XML 7.1 requires Dart 3.13; the minimum SDK now reflects that requirement.
- Removed 1,577 unused localisation messages and their metadata from all eight locales, regenerated their accessors, and updated tests that referenced retired copy.
- Choosing United States for a radio with no region set now selects Long Turbo (500 kHz) when the radio runs firmware 2.8 or later and lists Long Turbo as available there, matching how the firmware sets up a new US node from its own screen. Older firmware and every other region change keep Long Fast.
- The Radio Regulations and Radio Parameters help pages describe the US 500 kHz rule for digital modulation systems, the Long Turbo default for new US nodes, and that firmware region limits help with, but do not settle, which settings are permitted.

### Fixed

- The iOS widget and notification extensions use the app's generated version and build number in every build configuration.
- Nodes consume the keyboard inset once inside the main shell, avoiding the extra empty space above the keyboard on small screens.
- Narrow battery-voltage charts use 0.1 V tick intervals where the range permits, tolerate protobuf rounding at interval boundaries, and show voltage labels at full opacity.
- The node discovery cooldown timer is cancelled when its provider is disposed.
- The Ukrainian encounter summary no longer contains a duplicate plural branch that the localisation generator discarded.
- The SIP debug counters, the NodeDex Constellation cards, the Live Activity's whole-network destination, the Complete Pack name in the payment sheet and the invalid invite link screen now follow the app language instead of always showing English.
- Presence cards show the encounter count and "first seen" age in the app language, with correct plural forms.

## [1.71.0] - 2026-10-04

### Fixed

- Direct-message timelines include messages sent and received through other radios sharing the current dataset, matching the Contacts preview, without pulling in another radio's direct messages with third nodes (#383).
- Contacts not yet rediscovered after a node list reset show the peer's own name, not the name of the radio that last messaged them (#384).
- Chats stay at the latest message while the keyboard opens or closes, while a reader browsing older messages keeps their place (#382).
- Device Metrics voltage labels use equal intervals in whole tenths of a volt (#381). Chart tooltips are translucent so the selected indicator remains visible beneath them (#380).
- The title-screen background follows the selected accent colour, and a cold start opens in the saved accent colour and light or dark theme instead of flashing the defaults first (#369).
- The iOS viewport accounts for the visible status-bar frame when UIKit drops the top safe-area inset after rotation (#368).
- Queued MeshCore message drains stop when their provider has been disposed.
- Sender names in channel message bubbles are lightened or darkened as needed to stay readable against the bubble in both dark and light themes (#385).
- A battery level from the radio's node database no longer replaces a newer reading already received from that node (#365).
- Device Metrics no longer charts an old telemetry packet that a radio hands over again as fresh traffic. A reading whose uptime implies a reboot while the node was already known to be running is dropped (#365).
- Onboarding pages and the privacy choice sheet scroll instead of overflowing on short screens such as the iPhone SE, and on larger text sizes.
- Retry on a degraded connection reconnects when the radio link has dropped, instead of doing nothing.
- Messages reload when the app switches to a different radio's dataset.
- The World Map node cache is stored in its own file rather than in app preferences, which it had grown to several megabytes.

### Changed

- Updated the ten pending dependency bumps, including migration of file imports, transfers and profile image pickers to the file_picker 13 API.
- Meshtastic protobufs updated to v2.8.1. The app recognises the new T-Connect Pro, Axiometa Genesis Mini, Makerfabs Nomad Terminal and ThinkNode MX models; in-app firmware updates for the last two wait until the firmware project publishes builds for them (#386).

## [1.70.0] - 2026-09-27

### Fixed (White strip under the search field)

- The Find and Search fields on Settings, Nodes, Channels, Contacts and every other screen built on the shared search header no longer show a strip of card colour under the field (#366, thanks markusgritsch). The field was forced to the header's slot height while its painted border kept its own intrinsic height, so at larger text sizes the card-coloured container behind it showed through below the border. The card colour is now the field's own fill, painted only where the border is, and the field sits centred in its slot

### Fixed (Settings could not scroll above the keyboard)

- With the keyboard open, the Settings list now shrinks above it so the entries at the bottom can be reached and tapped (#367, thanks markusgritsch). The screen had keyboard resizing turned off, which left the lower part of the list behind the keyboard. The same switch was off on the other twenty screens that carry a search field above a list (Nodes, Channels, Messages, NodeDex, Presence, Timeline, the telemetry logs, the debug logs and the rest), so it is on everywhere now

### Fixed (Old telemetry readings charted at the reconnect time)

- Device Metrics no longer shows a reading from days ago as a fresh sample taken at the moment the phone connected (#365, thanks markusgritsch). Every telemetry sample is now filed at the time the radio received the packet (its `rxTime`), not at the wall clock when the app decoded it, so a packet the radio buffered while no phone was attached lands on the chart where it belongs. A history row is written only for a record that came from a telemetry packet decoded in the current session; a record that reached the logger any other way, whether a NodeDB replay or a merge from stored data, no longer produces one. The same sample handed over twice is stored once. Environment, air quality and power history follow the same rule

### Fixed (Overlapping x-axis labels on multi-day charts)

- Chart date and time labels on spans over a day no longer run into each other (#365). A one-line "Sep 26, 14:00" at five labels across a phone-width plot overlapped its neighbours; the label now puts the date on one line and the time below it, with the axis reserving room for the second line. The voltage axis on Device Metrics also no longer dips below zero, which printed a wider label that wrapped inside the axis column

### Fixed (MQTT client proxy replayed retained broker messages into the mesh)

- The client proxy no longer forwards retained broker messages to the radio. A retained message is the broker's stored last value for a topic, handed to every new subscriber, which with the proxy means every phone connect; the radio ignores the retained flag on a proxied frame, treats it as a fresh receive, logs its telemetry at the current time and, on a channel with downlink enabled, re-transmits it over the air. Retained messages are dropped at the proxy the way broker stat topics already were

### Fixed (MQTT client proxy refused by Aedes-based brokers)

- The MQTT client proxy now connects to brokers built on Aedes, such as the one in MeshMonitor, which refused it with "identifier rejected" (#364, thanks Poag). The app was speaking MQTT 3.1, the default of the MQTT library it uses, and 3.1 caps the client id at 23 characters while the proxy's id ran to 66; Aedes enforces that cap on 3.1 connections only, which is why the radio's own firmware, connecting as 3.1.1, had no trouble with the same broker. The proxy now connects as MQTT 3.1.1, as the firmware does, with a client id of at most 23 letters and digits, the one form every 3.1.1 broker has to accept. Reproduced and verified against a local Aedes broker in the simulator

### Fixed (MQTT client proxy idle until MQTT settings were opened)

- With Client Proxy turned on, the proxy now connects to the broker as soon as the app connects to the radio. It used to wait until Settings > MQTT was opened. The radio sends the settings of every module during the initial config download, but the app threw them away, so the proxy had no MQTT settings to act on until that screen asked the radio for them again. Those settings are now kept

### Fixed (Each reconnect made the app handle every radio frame once more)

- Reconnecting to a radio no longer adds another copy of every frame the app handles from it. When a reconnect stopped and restarted the connection while the previous start was still tearing down its link to the radio, both starts attached a listener and only one was ever removed, so the copies grew by one with each reconnect. The deduplication store hid most of this for mesh packets. Proxy uplinks had no guard. A single MQTT message reached the broker up to ten times. Found while verifying the proxy fixes above, reproduced over TCP in the simulator, verified there with nine reconnects in a row that each left one copy, and confirmed over Bluetooth on a phone

### Fixed (Web build threw during startup)

- The web build no longer throws while it starts. Several startup checks asked Dart's `Platform` whether the app was running on iOS or Android, and `Platform` throws in a browser tab: the Apple Watch and App Intents setup, the Live Activity support check, and the two Android background service checks. Each now rules out the web first. The background service checks read the platform capability list instead

## [1.69.0] - 2026-09-25

### Fixed (Radio Data kept the previous radio under In Use)

- Settings > Radio Data now follows the connected radio when you switch between two radios that share the same dataset (#336, thanks markusgritsch). MGrT and MGrW both shared MGrX's data. Disconnecting MGrT and connecting MGrW therefore changed nothing about the dataset in use, and the list only refreshed on a dataset change, so a Radio Data screen already opened during the MGrT connect went on saying MGrT until the app was force quit. The list now also refreshes when the connected radio changes. Reproduced and verified against three local Meshtastic radios in the simulator

### Fixed (Web build broken by the canvas frame hash)

- `flutter build web` compiles again. The canvas frame fingerprint used 64-bit FNV-1a literals, which JavaScript cannot represent, and had failed the web build since 24th May. The fingerprint is compared only against itself in memory and is never stored or sent. It now uses 32-bit FNV-1a with a split multiply that stays under 2^53, pinned to the published test vectors on the VM and under Chrome

### Changed (Dependencies)

- Bumped workmanager 0.9.0+3 to 0.10.10 (Android 16 background task fixes; adds macOS registration), firebase_storage 13.5.0 to 13.6.0, firebase_crashlytics 5.3.0 to 5.4.0, cloud_functions 6.4.0 to 6.5.0, protobuf 6.0.0 to 6.1.0, bonsoir 7.1.4 to 7.1.5, lottie 3.5.1 to 3.6.1 and vector_math 2.4.2 to 2.4.3
- Bumped firebase_auth 6.6.1 to 6.7.0 with its platform interface and web packages, and flutter_secure_storage 10.3.1 to 11.2.0, which drops the deprecated Android EncryptedSharedPreferences backend the app had already migrated away from in February 2026

## [1.68.0] - 2026-09-21

### Fixed (Connected radio missing from Radio Data)

- Settings > Radio Data now lists the connected radio under In Use even when it shares another radio's data, with the dataset it stores into listed beside it, instead of showing only that other radio as if it were the one connected (#336, thanks markusgritsch). A radio that shared another's data and then had its own leftover dataset deleted also vanished from the screen entirely: the list was built from the dataset directories on disk, and the sharing arrangement lived only in preferences, so the radio kept resolving to the shared dataset with no row to show it and no way to stop sharing. Sharing radios are now listed whether or not they still hold data of their own, and deleting a sharing radio's leftover data no longer discards its name, Bluetooth id mapping and key along with it. A connect that opened a provisional dataset before the identity arrived also left the radio's name on that leftover, which then read as a radio that never reported its node number; the name now follows the radio

### Fixed (Cancelling auto-reconnect on the Devices screen left it empty)

- Tapping Cancel on the Devices screen while it reads "Auto-reconnecting..." now stops the reconnect it was waiting on and then scans, instead of leaving a screen with no Bluetooth list and nothing to tap (#352, thanks markusgritsch). The screen showed that overlay for the background reconnect already running when it opened, but Cancel only cleared the overlay: the background attempt kept scanning and retrying, held the Bluetooth adapter, and the manual scan that Cancel started was blocked behind it. Cancel now runs the same authoritative stop as the Cancel on the top banner, waits for it, and only then scans; a cancelled attempt of the screen's own can no longer start a second scan of its own

### Fixed (Android microphone denial never offered Settings)

- On Android, denying the microphone permanently now shows the Open Settings action on the voice message snackbar again. permission_handler 13.0.2 stopped reporting a permanent denial from a status read on Android, since the OS cannot distinguish it from a never-asked or "Ask every time" permission; only the result of a request carries it. The voice permission check now branches on the request result instead of reading the status afterwards

### Changed (Dependencies)

- Bumped nordic_dfu 7.1.3 to 8.1.0 (NordicDFU 4.17.0), permission_handler 12.0.3 to 13.0.2 (compiles against Android SDK 37), skeletonizer 2.1.3 to 3.0.0, flutter_foreground_task 9.2.2 to 11.0.3, purchases_flutter 10.7.0 to 10.13.1 (RevenueCat 5.90.1), camera 0.12.0+1 to 0.12.1, flutter_local_notifications 22.3.0 to 22.3.1, emoji_picker_flutter 4.5.3 to 4.5.4, sqflite_common_ffi 2.4.2 to 2.4.3 and clock 1.1.2 to 1.1.3

## [1.67.0] - 2026-09-17

### Fixed (Bluetooth connect paced by the poll delay)

- Connecting over Bluetooth no longer spends around 14 seconds in the "Configuring..." phase on a radio that answers in under 50 milliseconds per read (#298, thanks markusgritsch). The HANDSHAKE_STATS line added in 1.66.0 showed the config phase as 47 reads, each returning one frame and each taking about 47 milliseconds, with no empty reads and no notifications: the firmware hands config frames over one per read and does not notify for them, and the app read one frame, waited 250 milliseconds, then read the next, so the whole phase ran at the wait interval instead of the link speed. A poll now keeps reading until the radio reports nothing pending, and the wait is only paid between bursts, which on that log brings the config phase from about 14 seconds to about 2.5 seconds. The node list phase was already driven by notifications and is unchanged

### Changed (Radio Data resolution in the App Log)

- Settings > Tools > App Log now records how every connect and every identity report resolved to a stored dataset, including when nothing changed (#336, thanks markusgritsch). 1.66.0 only wrote a line when the dataset in use switched, so a radio whose Bluetooth identity was already filed under another radio's dataset connected without leaving a trace, and the exported log could not show it. Each connect now logs the device id, the dataset it resolved to and how (a remembered mapping, the last known node number, or a fresh provisional dataset); each identity report logs the reported node number, the dataset its device id was previously filed under, whether the radio's key was known, and the dataset it resolved to. The active dataset at launch and a failed binding are logged the same way

## [1.66.0] - 2026-09-16

### Added (Channels by typed name and key)

- The Channels menu gains "Enter Name and Key", which adds a channel from a typed name and base64 key for meshes that publish their channel settings as text rather than a QR code. The channel wizard's Shared level now shows the key field as well, so a community channel that uses a one-byte key other than the default can be entered as published instead of being silently replaced by the default key. The QR scanner gains a Paste link button that imports a channel share link from the clipboard when there is no code to scan

### Changed (Bluetooth handshake diagnostics)

- Settings > Tools > App Log now carries one HANDSHAKE_STATS line per handshake phase with the number of reads, empty reads, bytes, notification versus polled reads and the read latency range, on every build (#298, thanks markusgritsch). A connection that spends 15 seconds in the config phase can now be attributed from an exported log to slow link round trips or to the app reading more often than it needs to, and each of those has a different fix

### Fixed (Licences unreadable in the light theme)

- The Open Source Licences screen no longer draws its title and the licence list in white on the light theme, which hid every entry and the title of any licence opened from it (#339, thanks markusgritsch). The screen forced a white foreground that only suited the dark theme; it now follows the active palette

### Fixed (Cluster list short names wrapped at Large text)

- Tapping a map cluster with the Large text size no longer wraps the short names inside the circles of the node list (#338, thanks markusgritsch). The circles now use the same avatar as the Nodes list, which sizes the name to the circle instead of to the text setting, and the circle itself grows with the text size

### Changed (Radio icon during Configuring)

- The radio icon in the top-right corner now turns amber while the radio sheet reads "Configuring..." or "Recovering connection...", and only turns to the accent colour once the radio will accept sends (#335, thanks markusgritsch). Before this it read as connected from the moment the Bluetooth link came up, ahead of the sheet it opens

### Added (Mesh Beacon notification toggle)

- Settings > Notifications gains a "Mesh Beacon announcements" toggle (#341, thanks Nullvoid3771). A beacon's text lands in the channel inbox the way the firmware files it, and because beacons repeat on a schedule, every repeat raised a message notification. With the toggle off the announcement still arrives in the channel and the Mesh Beacon offers still appear, but no notification is raised for it; the channel itself stays unmuted. The setting syncs with the other notification toggles for signed-in users

### Fixed (Direct messages sent through another of your radios showed as incoming)

- When one radio uses another radio's data, direct messages that were sent through the other radio now sit on the right of the thread as your own, and the sending radio no longer appears in the direct message list as if it were a contact (#337, thanks markusgritsch). The thread decided "from me" by comparing the sender with the connected radio only, so every message the rooftop radio had sent read as received once the handheld was connected, and the rooftop radio was listed as a peer whose thread mixed every conversation it had sent into. A message the app sent through any of your radios now counts as your own, unless it was addressed to the connected radio

### Changed (Radio Data decisions in the App Log)

- The lines that record which stored dataset a radio is bound to, when a provisional dataset is promoted, folded or kept, and when a radio is switched to another dataset now always reach Settings > Tools > App Log (#336, thanks markusgritsch). They were only written to the console behind a flag that store builds ship off, so a report of the wrong dataset being in use could not be traced from an exported log

## [1.65.0] - 2026-09-09

### Added (Packet authentication policy on firmware 2.8)

- Security settings gain a Packet Authentication block on radios whose firmware verifies packet signatures, with the same Compatible, Balanced and Strict choices and wording as the official app (thanks p.asproulis). The block only appears when the radio reports the capability, and it follows the remote admin target when one is selected. Saving the security screen also now sends the radio's current policy back with the rest of the security config. Before this it was left out of every save, which quietly reset a 2.8 radio to Compatible each time any other security setting was changed

### Fixed (Radio sheet said Connected while sending was still blocked)

- The radio sheet no longer reads "Connected" while the app is still finishing the Meshtastic handshake or restoring a dropped session, so it no longer contradicts the "Still configuring SocialMesh" message a traceroute gets in that window (thanks markusgritsch). The sheet header and its Status row now read "Configuring..." during the handshake and "Recovering connection..." while a session is being restored, in the same amber the reconnect states use, and switch to "Connected" only once the radio will accept sends

### Fixed (Banner stuck on "Searching for device..." over a live link)

- The top banner no longer stays on "Searching for device..." after a radio has reconnected over Wi-Fi or TCP. At launch several parts of the app ask for a reconnect within a second of each other, and when a later request found the link already up it returned without clearing the searching state the request had just set. That request now settles the state, so the banner slides away once the radio is connected

### Fixed (No way to stop reconnecting to an out-of-range radio)

- When your radio goes out of range and the app keeps searching for it, you can now stop the search and pick another radio (thanks markusgritsch). The radio sheet gains a Cancel reconnect button while the search runs, and the top banner offers Cancel instead of Retry while the link is down. Before this the banner read "Connection is still recovering" with only a Retry, and the radio sheet hid every button while reconnecting, so the search ran until it gave up on its own

### Fixed (Disconnect from the Nodes list reconnected straight away)

- Long-pressing your own radio in the Nodes list and choosing "Disconnect device" now stays disconnected and returns to the scanner, the same as Disconnect from the radio icon (thanks markusgritsch). That menu entry only dropped the Bluetooth link and never recorded that you asked for it, so automatic reconnect treated the drop as a fault and brought the radio straight back. Both Disconnect entries now run the same sequence

## [1.64.0] - 2026-09-08

### Fixed (MeshCore Bluetooth drop reported as an error)

- A MeshCore Bluetooth link dropping while the radio statistics cards are on screen no longer files a "Not connected" error report every second until the app notices the disconnect. The once-a-second statistics poll kept sending after the link went away, and the Bluetooth transport raised a different error type from the TCP transport, so the poll treated a routine link loss as a failure instead of a stale reading. Both transports now report a lost link the same way and the cards simply grey their values

### Fixed (MeshCore over Bluetooth on Android)

- A MeshCore radio now connects over Bluetooth on Android instead of failing with "Device info request timed out" (thanks kraxeln for the reports and screenshots from a T1000-E). The app never asked Android for a larger Bluetooth packet size, so the link stayed at the 23-byte default and the radio's first reply, which is around 60 bytes, arrived as three fragments the app could not reassemble. iOS negotiates that size on its own, which is why the same radio worked on an iPhone. The app now requests the larger size on Android before it starts listening, the same way it already did for Meshtastic radios, and the MeshCore Bluetooth log records the size that was granted so a future report shows it

### Added (Feedback and support on MeshCore Settings)

- MeshCore Settings gains a Feedback section with shake to report, your bug report threads, the Help Center and Help & Support (thanks megskywalker). Those rows only existed on the Meshtastic settings screen, so a MeshCore-only user could file a report by shaking the phone but had no way to read the reply. The bug report row shows the unread reply count, and works with no radio connected

### Added (Account and Premium on MeshCore Settings)

- MeshCore Settings also gains an Account section, with the Profile row that opens sign-in and account management, and a Premium section with the Unlock Features row that opens the purchase screen. Neither existed anywhere in the MeshCore side of the app, so a MeshCore-only user had no way to sign in or buy a pack. The Theme Pack, Ringtone Pack, Widgets, Automations and IFTTT rows in the MeshCore drawer now behave like their Meshtastic counterparts: owned features open, and locked ones open the purchase screen instead of a gated page

## [1.63.0] - 2026-09-07

### Fixed (crash at launch on Pixel 10 and Pixel 11)

- The app no longer crashes within seconds of launch, or while swiping through onboarding, on Pixel 10 and Pixel 11 phones (thanks sparcegamer for the tombstones and the working local build). Their Tensor G5 and G6 chips use a PowerVR GPU whose Vulkan driver runs out of fixed-rate texture compression under a few layered effects, and the renderer in Flutter 3.44 treated that refusal as fatal on the drawing thread instead of retrying without compression. This build moves the app to Flutter 3.47.2, which carries the upstream fix. The same fault could hit any screen that draws a blur, a fade or a gradient mask, so it was never specific to onboarding

### Added (native crash reporting on Android)

- Crashes inside the renderer or other native code on Android now reach Crashlytics with their stack. Until now only Dart and Java exceptions were reported, so the Pixel 11 crash above was invisible in crash reports and could only be diagnosed from tombstones a user pulled by hand

### Fixed (Live Activity disappearing while connected)

- The iOS Live Activity no longer stays gone after the system ends it while the radio is still connected (#320, thanks lnx13). iOS can end a Live Activity on its own, and the app only ever created one on connect, so once it was gone the only way back was to disconnect and reconnect the radio. The app now checks the activity's real state whenever it returns to the foreground and every 30 seconds while it is in front and connected, and recreates the activity if it has ended. The Dynamic Island and Lock Screen switch is still respected, an activity that is merely stale is left alone, and a momentary failure to query the system does not replace a healthy activity. Recovery while the app is suspended is not guaranteed

### Added (Mesh Beacon notice on Channels)

- A compact notice at the top of the Channels screen announces new Mesh Beacon offers as they arrive (#321, thanks Nullvoid3771). Tapping it opens the Mesh Beacon screen and marks the offers it showed as reviewed; the close button does the same without leaving Channels. Only the offers on screen at that moment are acknowledged, so a beacon that arrives later still surfaces, a beacon repeating the same offer on its interval does not, and an offer whose channel, region or preset has changed counts as new. Reviewed offers are remembered per radio across restarts. Channel offers and radio-setting offers both qualify; a beacon carrying only a message does not

## [1.62.0] - 2026-09-06

### Added (Continuous GPS)

- The GPS Update Interval in Position settings gains a "Continuous (5s)" option (#319, thanks lnx13). Meshtastic firmware never powers the GPS down between fixes when the interval is under 10 seconds, so this is the setting for a tracker that needs a live fix at all times. A caution under the chips spells out the battery cost while it is selected. A radio already set below 10 seconds from the CLI used to be shown, and on save silently rewritten, as "Default"; it now shows as continuous and keeps that on save. Meshtastic only; MeshCore has no equivalent setting

### Fixed (own node ignored the map transparency setting)

- The Mesh Map's node transparency setting now applies to your own node marker as well (#311, thanks markusgritsch). 1.61.0 claimed this fix but applied it only to the shared map widget used by the dashboard, geofence and position-history maps; the Mesh Map tab draws its markers itself and kept its own always-opaque rule for the connected node, so the setting still looked ignored where it was reported. Your marker stays easy to find because it is drawn larger than the others

### Fixed (App Log empty on store builds)

- Settings > Tools > App Log no longer shows "0 entries" on App Store and Play builds (#298, thanks markusgritsch). Store builds ship with every console logging flag off, and the in-app log was only fed from those same flags, so the boot timeline, session readiness and handshake retry lines that 1.61.0 added for launch and connection triage could never be exported from a phone. Those lines now always reach the in-app log. Console output is unchanged
### Changed (Mesh Map zoom)

- The Mesh Map now zooms in to level 21 instead of 18 (#315, #316, thanks Lynxie), close enough to place a nearby tracker on a single building or yard. Past each tile source's real limit the last real tiles are enlarged rather than left blank. Dark, Light and Satellite are requested no deeper than level 18, because CARTO and Esri hand back placeholder or empty tiles at their advertised deeper levels outside city centres; MapTiler terrain serves to 20 and OpenTopoMap to 17. Offline region downloads keep their existing detail presets, so this does not change how many tiles a region fetches. The MeshCore map, World Mesh, the geofence picker and the position history map zoom to the same level
- The map's zoom-in button no longer stays greyed out after zooming out again. It read the zoom level only when something else redrew the screen, so hitting the maximum with the button and then pinching out left it disabled. The controls now follow the camera directly

### Fixed (Terrain map when MapTiler refuses the key)

- The Terrain style no longer fills the map with "invalid key" placeholder tiles when MapTiler disables the app's key (#317). MapTiler's free plan pulls the key for the rest of the month once its monthly request cap is hit, which happened in late July and again from 16th August, and every terrain tile came back as the placeholder for the rest of that month. The app now notices the refusal on the first tile and moves Terrain onto OpenTopoMap for the rest of the session, on every map surface, with the credit line updated to match. Each launch tries MapTiler again, so the sharper MapTiler terrain returns on its own once the key is back. Dark, Light and Satellite are not affected

### Changed (offline terrain regions)

- Offline region downloads of the Terrain style now come from OpenTopoMap, never MapTiler. MapTiler Cloud's terms prohibit bulk download of tiles, and since 1.55.0 the downloader had been filling terrain regions from MapTiler whenever its key was configured. The live map still uses the sharper MapTiler terrain while online; the moment the phone loses its connection it reads the OpenTopoMap tiles the downloader wrote, and the credit line follows. The Offline Maps screen always shows the downloaded source, so what you see there is what you have. Terrain regions downloaded between 1.55.0 and 1.61.0 came from MapTiler and need downloading again; Dark and Light regions are unaffected

### Fixed (Builds without backend credentials)

- A simulator or contributor build with no RevenueCat API key no longer crashes shortly after launch (#318, thanks Lynxie). The cloud sync entitlement service asked the RevenueCat SDK for customer info as soon as an anonymous Firebase sign-in completed, and the native SDK aborts when it is used before being configured. Every RevenueCat call in that service is now gated on the SDK reporting itself configured, so a build with an empty key resolves to "no cloud sync" instead of dying. Demo mode (`--dart-define=SOCIALMESH_DEMO=1`) now skips purchases and cloud entitlement entirely, so paywalls show no products and nothing is sold while the app runs on sample data
- Demo mode now actually switches on. Dart reads a `SOCIALMESH_DEMO=1` define as off, because its boolean parser accepts only the literal "true", so the documented flag had never enabled demo mode at all. Both `=1` and `=true` now work
- A fresh clone can now build. The `.env.example` template was caught by the `.env.*` ignore rule and never reached the repository, so the bootstrap script had nothing to copy and the `.env.client` asset the app bundles was never generated, which fails every build before demo mode is reached. The template is tracked, and the bootstrap script now generates `.env.client` after installing dependencies; the README explains the two files
- Demo mode no longer touches the backend at all: it skips the anonymous Firebase sign-in, the remote flag overrides and the online presence write, so a sample-data build leaves nothing in the live project. Log lines added for the demo and no-key paths are plain text
- The auth channel no longer prints the whole Firebase user, refresh token included, when the profile provider rebuilds. It logs the uid and whether the account is anonymous. The channel is off in store builds, but a debug capture or App Log export with it on carried a live credential

### Fixed (Mesh Map distance labels)

- The distance pills drawn between your node and nearby nodes on the Mesh Map no longer read "0 m" for anything under half a kilometre (#313, #314, thanks Lynxie). The 1.61.0 rounding fix reached the measure tool and the Nodes list but missed the label layer, which was still rounding to whole kilometres. The labels also now follow the connection-distance limit picked in the map menu rather than a fixed 15 km, and only show while connection lines are on. The default limit is 10 km, which the menu offers; 15 km never was a preset, so a fresh install showed no ticked option

## [1.61.0] - 2026-09-05

### Changed (Meshtastic protobufs 2.8.0)

- The app now speaks the firmware 2.8.0 protocol definitions (#306). New modem presets Tiny Fast, Tiny Slow and Medium Turbo, and the ITU amateur 70cm and 1.25m regions, appear in the radio configuration and region pickers
- Traffic Management settings work again on firmware 2.8. The module's on/off switches were removed from the protocol in favour of "a non-zero value means enabled" on each numeric field, so the screen read every setting as off and wrote nothing the radio understood. Each feature's switch now maps onto its field, and the position precision and hop management controls, which 2.8 dropped, are gone
- Configuration sliders no longer crash the screen when the radio holds a value outside the slider's range. Firmware 2.8 defaults the position suppression window to 18000 seconds against a slider that stops at 600, which asserted the moment Traffic Management opened; every radio-driven slider now pins at its nearest end while keeping the radio's real value until you move it
- The modem preset picker honours the region-to-preset legality map a 2.8 radio sends when it connects: only presets legal for the selected region are offered, choosing a region where the current preset is illegal moves to the radio's default for that region and says so, and amateur bands carry a licensed-operators-only notice (#308). Radios on older firmware send no map and see no change
- Firmware update targets refreshed against the upstream hardware table: 18 new boards, and the three hardware IDs firmware 2.8 reassigned (Makerfabs Tracker, Makerfabs reserved, MeshPager X2) report "update not supported" until their chipset is confirmed rather than inheriting the previous board's update path

### Added (Mesh Beacon, firmware 2.8)

- New Mesh Beacon module screen under Settings > Modules, shown for radios on firmware 2.8 or newer (#307). Listen and Broadcast switches map onto the module's flag bits, with the beacon message (100 bytes), the broadcast interval in hours (the firmware's one-hour floor is the slider's start), the legacy split option, and the channel, region and modem preset the beacon offers. Broadcast targets the radio already holds are carried across a save untouched
- Beacons received from other nodes are decoded from the MESH_BEACON_APP port. Their text is delivered into the channel conversation like any other message, and the beacon itself, with whatever it offers, is listed on the Mesh Beacon screen with the sender and time. An offered channel can be added to the first free slot with one tap; a channel whose key you already hold says so instead. Offered regions and presets are shown for information and are never applied automatically, matching the firmware's own rule

### Fixed (Dark and Light map watermark)

- The Dark and Light map styles no longer carry CARTO's repeated "API key required" overlay (#303). CARTO, which serves those two basemaps, started watermarking every tile requested without a key in late August, so the overlay appeared on every app version at once. The app now sends a CARTO basemaps key with those tile requests on every map surface, including the offline tile downloader and the flight route map. Satellite and Terrain were never affected. Offline regions downloaded for Dark or Light before this version need downloading again, since the tile addresses changed and the old tiles no longer match

### Added (radios that share one dataset)

- Two or more radios can now share one set of messages, nodes and history (#302). On Settings > Data & Storage > Radio data, each identified radio has a share action: pick another radio and from then on both read and write the same dataset, so switching between a home node and a mobile node on the same network shows one merged conversation history. Nothing is moved or merged on disk: the sharing radio's own data stays listed as a separate entry until you delete it, and Stop sharing returns the radio to it. Radios you do not group keep their separate storage, so a node on a different network stays separate. Sharing into a radio that is itself sharing follows through to the radio that owns the data, and deleting a dataset ends any sharing arrangements on it

### Fixed (Radio data only reachable through search)

- The Radio data screen, which lists what is stored under each radio and lets you switch between radios or delete one radio's data, now has its own tile in Settings > Data & Storage. It was registered for the settings search but missing from the browsable list, so it could only be found by typing its name (#302)

### Changed (faster first screen)

- The main screen appears sooner after a cold launch (#298). Notification setup, the slowest single step on the way to the first screen, now runs once the screen decision has been made instead of before it, and the offline map cache lookup overlaps the other start-up steps instead of adding to them. Nothing users can see changes except the wait: a notification tap that launched the app is still routed once setup completes
- The app log now carries a single BOOT_TIMELINE line per launch that times every step the app waits on before its first screen (environment, bundled data, Firebase, sign-in) and again when the main shell becomes ready, so a slow launch can be attributed from an exported log instead of a video

### Changed (dependencies)

- Firebase libraries, notifications, photo library access and the encrypted database driver updated to their current releases

### Fixed (distances rounded to whole kilometres)

- Distances on the map, in the measurement tool and in the MeshCore contact list are no longer rounded to whole kilometres. The distance library rounds its results to a whole unit unless told otherwise, so anything under 500 m read as "0 m" and everything beyond stepped 1 km, 2 km, 3 km. All geographic distances now go through one unrounded helper, so a node 400 m away reads 400 m and one 1.3 km away reads 1.3 km

### Fixed (radios renumbered by firmware 2.8)

- A radio upgraded to firmware 2.8 keeps its messages, nodes and history in the app. Firmware 2.8 derives the node number from the radio's public key, so an upgraded radio reports a new number, and the app files data per radio under that number: the radio came back looking brand new with everything filed under its old number. The app now records each radio's public key and, when a known key shows up under a new number, moves the old history under the new one. Where the key is not yet known, a Bluetooth identity that belonged to the old number is trusted as the same radio; a TCP endpoint is not, since those are shared between radios (#310)

### Fixed (recovering banner)

- Retry on the "Connection is still recovering" banner now does something. That banner means the link to the radio is up but the configuration handshake failed, typically after the radio rebooted a few times mid-setup. Retry used to hand off to the reconnect path, which declined to act because the device already counted as connected, so the button was inert exactly when it was needed. It now re-runs the handshake on the existing link. Tapping the banner body in that state does the same instead of flashing the Devices screen and bouncing back

### Fixed (region picker after a re-flash)

- A radio that comes back with no region set, after a re-flash or factory reset, now gets the region picker again. Once a region had been applied to a device in the running app, that "applied" state kept suppressing the picker for every later reconnect to the same device, so a wiped radio sat on region UNSET with no way to set it short of restarting the app. The suppression now only covers the three minutes around the apply's own reboot and reconnect

### Fixed (region setup on firmware 2.8)

- Choosing a region on a radio running firmware 2.8.0 or newer no longer ends in "Timed out waiting for device to reconnect after region change" a minute and a half later, with the region silently applied all along. Firmware 2.8 reprograms the radio in place instead of rebooting, so the app was waiting for a disconnect and reconnect that never came. The app now also reads the LoRa configuration back a few seconds after the write and accepts the region the moment the radio reports it, while radios that still reboot are handled exactly as before. Reproduced against the 2.8.0 simulator radio

### Fixed (opening a conversation from a notification)

- Opening Channels or Messages from a notification while the app was showing the Devices screen left you on a screen with no bottom bar and a menu button that did nothing. The screen is pushed above the main shell, whose drawer is not built in that state, so the menu had nothing to open. A screen pushed above the shell now shows a back arrow in place of the menu button, and tapping it returns to the shell with its bottom bar

### Fixed (resending direct messages)

- A direct message that was acknowledged only by a relay node, never by the recipient, can now be resent from the long-press menu. Such a message counted as delivered, so it was excluded from the Resend action and from the unconfirmed timeout, leaving no way to try again short of typing it out afresh

### Fixed (channel chat sender labels)

- A node whose short name is an emoji, or any other non-ASCII text, now shows that short name on its channel messages. The chat label kept only printable ASCII, so such a name came out empty and the message fell back to the node's ID digits

### Fixed (help cards on the light theme)

- The text of an Ico help card after its highlighted words was drawn in white regardless of theme, so on the light theme the tail of every card message vanished into the card. It now follows the theme's text colour like the rest of the card

### Fixed (requests to nodes on secondary channels)

- Long-pressing the traceroute button on a node's page opens a channel picker, with the channel the node was last heard on preselected, for nodes that live behind a bridged secondary channel (#312)
- Traceroute and position requests are now sent on the channel the target node was last heard on, as node info requests already were. A request sent on the primary channel never decrypts for a node that lives on a secondary channel, including nodes reached through an MQTT or UDP bridge, so it could never be relayed or answered (#312)

### Fixed (reconnecting on iOS)

- A radio that went out of range for a few minutes is no longer treated as a lost pairing. Three missed reconnect scans within two minutes used to forget the saved radio outright and show the "pairing needs to be refreshed" guidance, even though the radio still sat in the device list and connected on a single tap; a missing radio is now simply unreachable, and the saved pairing survives. Re-pair guidance is reserved for an actual authentication or bond failure
- Automatic reconnect on iOS now connects straight to the saved radio before scanning for it. iOS can reconnect to a radio it has met before by identity alone, completing the moment it is back in range, whereas the short filtered scan often missed a radio that had just returned. The scan remains as the fallback

### Fixed (traceroute)

- Tapping Traceroute the instant the button re-enabled no longer earns a "can only be sent once every 30 seconds" refusal from the radio and a second full wait. The radio times its window from when it received the request, later than the app's countdown started, so the countdown now runs two seconds longer than the radio's window (#305)

### Fixed (contacts)

- The "All roles" chip on the Contacts tab now counts the same nodes as the "All" chip. It was counting every node including your own radio, which the contacts list rightly excludes, so the two numbers disagreed by one (#304)

### Fixed (map)

- The map's node transparency setting now applies to your own node as well. Your marker was exempt by design, which read as the setting not working; it stays distinguishable by its larger marker (#311)

### Changed (settings)

- Range Test settings are hidden when the connected radio runs firmware 2.8.0 or newer, where the module no longer exists and every write to it was silently dropped (#309)

### Fixed (first connect to a radio)

- Connecting to a radio the app has never seen before no longer wrecks the session seconds after it configures. Storage is filed per radio, and a never-seen radio's identity only arrives once it reports its node number, so the storage layer re-homed its files mid-session - and one of the rebuilt stores dragged the live protocol session down with it, replacing a fully configured session with one that had never spoken to the radio. The app then looked connected but showed an empty channel list, no configuration, and never recovered until a manual disconnect and reconnect. Switching between radios hit the same path, which is how it was reported ("switching between few nodes all channels are lost"). The store now re-homes itself without touching the protocol session

### Fixed (device config backup)

- Backing up the device config no longer sits on a spinner for minutes when the radio does not answer. The backup reads up to nineteen configuration sections and waited out each unanswered request in sequence, so a radio that answered none of them (seen on 2.8.0 alpha firmware) held the spinner for the sum of every timeout; the sections are now requested together, the whole capture is bounded by a single timeout, and the partial-backup notice reports what did not answer

### Fixed (battery optimisation guide)

- Android no longer re-prompts about battery optimisation after the exemption has been granted. The guide sheet only remembered "don't show again"; it never asked the system whether the app was already exempt, so anyone who granted the exemption but dismissed the sheet another way was nagged on every connect

### Fixed (waypoint notifications)

- Repeated broadcasts of an unchanged waypoint no longer alert every time. Some relay tools rebroadcast their waypoints on a schedule, and each repeat raised a fresh notification even though nothing about the waypoint had changed; now only a new waypoint or an actual edit alerts
- Waypoint alerts can be silenced on their own. Settings > Notifications has a Waypoints switch, so schedule-heavy meshes can turn just those off without losing message notifications. The switch syncs across devices with the rest of the notification preferences
- Waypoint alerts now respect the master notification switch, which they previously ignored

## [1.59.0] - 2026-08-26

### Fixed (organisation membership)

- Joining an organisation from an invite link now actually gives you the organisation. The membership row was written correctly when you accepted the invite, but the app's query for "which organisations do I belong to" was refused by the security rules and never returned anything, so the organisation stayed invisible no matter how many times you rejoined. Only people who had *created* an organisation were unaffected, because that case is answered by a different query
- Packs an organisation had bought for you now unlock. Org-owned entitlements require both a seat and a recognised membership, and since membership never resolved, the seat had nothing to match against. Anyone who joined rather than created an organisation had been paying into a pack they could not use
- The failure was silent. The membership query treats an error as "you belong to nothing", which is the right call for deciding what to unlock but meant the refusal looked exactly like a legitimately empty account. It surfaced only once the app started distinguishing "we could not check" from "we checked and there is nothing"

### Changed (NodeDex navigation)

- NodeDex now has its own bottom bar with NodeDex, Map and Groups. The map used to be a sub-item under NodeDex in the drawer and a line in the overflow menu, and node groups were reachable only from a button inside the list; all three are now the same kind of thing in the same place
- Opening NodeDex no longer builds its map. The map is constructed the first time you tap the Map tab and kept alive after that, so switching back and forth holds its position
- If you had hidden or reordered "NodeDex Map" in the drawer, that setting is now discarded rather than leaving an entry you could never restore in the drawer customise sheet

### Changed (switching between radios)

- Each radio now keeps its own data. Messages, nodes, favourites, telemetry, routes, traceroutes, NodeDex entries, waypoints, the mesh feed and the rest of the mesh-observed stores are filed under the radio they were heard through, so connecting a second radio shows that radio's mesh instead of the first one's leftovers. Switching back restores what was there
- Connecting a different radio no longer deletes the previous one's history. The old behaviour wiped the node cache, telemetry and routes on every switch - and left messages, favourites, traceroutes, waypoints and everything else behind - so going A to B to A lost A's data for good while B still showed A's conversations
- The direct-message list no longer invents contacts after a switch. Sent messages were matched against the currently connected radio's node number, so every message you had sent from the previous radio resolved its peer to that radio itself and it appeared in the contact list, alongside conversations with peers the new radio has never heard
- Channel history no longer merges across radios. It was keyed on the channel slot alone, so two radios on different channel sets shared one "Primary" thread
- Existing data is moved to the radio it came from on first launch, and a radio is identified by its own node number, so a rotated Bluetooth address or reaching the same radio over Wi-Fi instead of Bluetooth still lands in the right place
- Settings > Data & Storage > Radio data lists what each radio has stored, with its name, node id and size, and deletes the ones you no longer want. The radio you are connected to is listed but cannot be deleted while it is in use
- A radio's name no longer degrades to its address. Reconnecting to a saved Wi-Fi radio passed the endpoint as the device name, overwriting the name the radio actually advertises, so a radio that showed as "0864_0864" became "tcp:192.168.5.104:4403" after the next launch
- Fixed the store that remembers which radio a device belongs to losing its entries on iOS, which made a known radio start from an empty mesh for a moment on connect before it recovered

### Fixed (profile images)

- A profile banner whose local file has gone missing now falls back to the default banner instead of throwing. The network branch already had a fallback; the local-file branch did not, so a banner picked from the gallery and later deleted from the phone raised an error every time the profile screen was built
- An avatar or banner that fails to download no longer files a crash report. A timed-out or dropped image fetch is the network, not a defect, but it reached reporting because the failure carries the HTTP stack rather than an image one and its message never mentions an image. A genuinely malformed image URL still reports, since that one is a defect

### Fixed (connection errors)

- A connect attempt that fails because the phone tore down the Bluetooth service under it no longer files a crash report. The app already knew that message was a normal lifecycle event, but only when it arrived bare; by the time the connect path had restated it for the error banner it was no longer recognised, and an explicit report from the scanner's error handler filed it anyway. The banner still tells you the connection failed
- Errors reported by hand from a catch block now go through the same "is this actually a defect" check the automatic reporting already used, so the two paths no longer disagree about what is worth recording

### Fixed (background downloads)

- A background download whose connection closes part-way through no longer files a crash report. Which exception a dropped connection raises depends on which end gave up first, and only the client-side half was recognised as transient, so a server or proxy closing the response mid-body was reported as though the app had done something wrong. A response that arrives and is simply an error still reports

### Fixed (databases at launch)

- A database that could not be opened because the phone's keystore was not ready yet is now retried instead of failing outright. The encryption key lives in the iOS Keychain / Android Keystore, and an app launched in the background moments before the keystore becomes readable got one attempt and gave up, leaving the store it was opening in an error state for the rest of that launch
- When a database open still fails, the app now records what it found - whether the file was there, how big it was, whether it was still unencrypted, and whether the key had just been created - so the cause is visible in crash reporting instead of a bare "open failed". No behaviour change beyond the report

### Fixed (incomplete installs)

- An Android install that is missing the app's native code now explains itself instead of disappearing behind "SocialMesh keeps stopping". A copy installed from a bare APK file rather than Google Play, cloned into a container app, or left half-written by an interrupted update has no engine to start, so it died on every launch with nothing to tell the user why. Those launches now land on a screen that names the problem and offers a one-tap route back to the Play listing
- A background wake-up on such an install stays silent. A push message or a scheduled task that hits the same missing library fails on its own rather than throwing a full-screen error over whatever you were doing at the time

### Fixed (device scanning)

- Tapping your saved radio in the Devices list now always starts a connection. The saved-device row was routed through the same protocol guesswork as anonymous scan results, so a radio renamed away from the stock "Name 1234" pattern was treated as an unknown device and the tap was silently ignored - the only workaround was to unpair and pair again. The device's protocol is already known from when it was first paired, so the row now connects directly
- Android's "SCAN_FAILED_APPLICATION_REGISTRATION_FAILED" plugin error is no longer shown raw (and untranslated) in the scan error banner. When Android's Bluetooth service refuses to start a scan - a phone-side state that clears after toggling Bluetooth off and on - the app now shows a plain-language recovery card with a shortcut to Bluetooth settings, and clears it automatically once scanning recovers
- A failing scan no longer retries every 3 seconds. Android limits apps to five scan starts per 30 seconds and slows down offenders, so the fixed retry loop could keep the scanner stuck in the very throttled state it was trying to escape. Failed scans now back off (5, 10, 20, 40, then 60 seconds between retries) until a scan succeeds

### Fixed (message length limit)

- Sending a maximum-length direct message no longer fails with "Message too large" (#270). The composer's byte counter budgeted every message against the plain-text ceiling (228 bytes), but a DM to a node with a known public key is sent encrypted, and the radio reserves 14 extra bytes on those packets: 12 bytes of crypto overhead plus a 2-byte flags field the firmware stamps onto the payload before its size check. The counter now shows the encrypted ceiling (220 bytes) for those conversations and the app blocks an oversized send before the radio has to reject it
- The message input now enforces its limit in UTF-8 bytes rather than characters, so multi-byte text (umlauts, emoji) can no longer be typed past the wire budget

### Fixed (reactions)

- Reactions in busy channels are no longer swallowed by the rapid-fire duplicate filter. The filter keyed on channel + text + a one-second-resolution timestamp, so when several members reacted with the same emoji within the same second (typical of MQTT-fed rooms, where the broker delivers in bursts) every reaction after the first was silently dropped. The filter now also keys on the sender and the reacted-to message, so only true cross-path copies of the same reaction are collapsed
- A reaction is no longer suppressed when the same member posted the same emoji as a normal message moments earlier

### Fixed (telemetry charts)

- Battery % no longer draws a spurious staircase step at every reconnect (#285). The connect handshake replays the radio's cached node records, and the cached battery reading was being logged as a fresh sample at the current time, repeating the pre-disconnect value. Cached records now update the display only; chart history rows are written only from live telemetry packets

### Fixed (notification taps)

- Tapping notification after notification for the same conversation no longer stacks a pile of identical screens. If the thread the notification is about is already the screen you are on, the tap keeps you there instead of pushing another copy, so one back tap returns you to where you started rather than to another copy of the same chat. Applies to Meshtastic channels and direct messages and to MeshCore channels and contacts, whichever way the thread was opened
- The channel list and conversation list a notification falls back to when the thread cannot be resolved no longer stack either. Repeated taps while the radio was still sending its channel config used to pile a channel list on top of whatever you were reading
- Notification taps that previously did nothing at all now open the right screen. Batched message and node summaries open the matching list, a discovered node opens its detail screen, a detection-sensor trigger opens the sensor log for the node that reported it, a shared waypoint opens the map centred on it, a TAK event opens its detail screen, an Aether flight opens its flight screen, NodePet milestone and care alerts open the pet, a firmware notice opens the updater, MeshCore adverts open the contact list, an incoming SIP direct message opens that conversation, a SIP Play turn opens the game thread, and a bug-report reply opens the report

### Fixed (hostile node names)

- A nearby node whose name contains emoji can no longer crash the app. Avatar and marker initials were cut by UTF-16 code unit, which could slice an emoji in half and leave a malformed character that crashes the system text renderer during layout. Names are now cut on character boundaries everywhere they are shortened, so the node list, node detail, messaging, remote admin and background notifications all stay up regardless of what a peer advertises
- Node names arriving from the mesh are now capped in length. The radio firmware limits a long name to 40 bytes, but the over-the-air format does not, so a non-conforming node could advertise a name of any length and have it flow untruncated into every list and map label
- Names read back from the NodeDex database, from NodeDex cloud sync, from the saved node-identity cache and from the World Mesh API are now repaired before display. Previously only the live radio path cleaned them, so a name saved by an older build, or synced from another device, could still reach the screen with characters that crash text layout
- The saved node-identity cache no longer discards every stored name when a single record is unreadable, and a corrupt cache file no longer leaves node names permanently missing for the rest of the session

### Fixed (Bluetooth connection)

- Occasional undecodable data from a radio no longer builds up over a session until the app drops the connection. The counter that watches for a run of unreadable packets was never cleared by a packet that read correctly, so ten bad packets spread across hours of healthy traffic would force a disconnect, and the cycle then repeated every ten packets
- Radios that miss the app's first configuration request no longer hang the connection on "configuring" until Bluetooth drops: the app now re-sends the request once (with a wake-up heartbeat) after 8 seconds if the radio has not started its config dump. Previously only network (TCP) connections retried; Bluetooth and USB waited the full 30 seconds and often disconnected mid-wait, producing a constant connect/drop loop on some radios
- If configuration still times out while the Bluetooth link is up, the app now performs a quick clean reconnect (up to 3 attempts) instead of sitting on "configuring" until the system kills the link
- Bug reports and disconnect logs now record how far the configuration handshake got (phase, config frames received, start time) so stalled connections can be diagnosed from a single report
- Going out of Bluetooth range and back no longer leaves the app permanently stuck on "Configuring SocialMesh" with every send blocked (#249). The second phase of the connect handshake previously gave up silently after three attempts; it now keeps retrying on a widening schedule (about a minute in total) and, if the radio still does not answer while the link is up, performs the same bounded clean reconnect as a configuration timeout - so the session heals itself instead of needing a manual disconnect/reconnect
- The two automatic reconnect paths (in-app scan and system-level Bluetooth reconnect) no longer race each other: both now run the same canonical session restore, closing a gap where a system-level reconnect during scanning could leave the app connected but never re-run the configuration handshake

### Fixed (timestamps)

- NodePet timeline entries (including the hatch date and stage-start dates), the NodePet recent-activity card, and the incident list's created-at label showed times in UTC instead of the phone's time zone - out by the full UTC offset for anyone not on UTC. All three now render in local time; message timestamps were already correct

### Added (automations)

- Automations can now be duplicated: a copy button on each automation card creates a "(Copy)" of the automation with fresh run stats and opens it in the editor. The copy starts disabled so it cannot double-fire the original's trigger before you adjust it

### Added (nodes)

- Remove Node is now available directly in the node long-press quick-actions sheet (with the same confirmation step as the detail screen), instead of only via the detail screen's overflow menu

### Added (messages)

- Message formatting, matching the official Meshtastic iOS app (#250). The composer shows a formatting toolbar while typing: bold, italic, strikethrough, code, and link buttons wrap or toggle the selected text with the same markdown markers the official app uses, and the link button prompts for a URL. Message bubbles render the formatting - styled text, monospaced code, and tappable links (behind the existing confirm-before-open sheet) - while malformed markup falls back to plain text

### Changed (messages)

- The Contacts and Channels tabs now remember their card/compact view style independently. The existing preference carries over to both tabs, and the view toggle in the overflow menu applies to whichever tab is on screen

### Fixed (messaging)

- Messages composed while disconnected from the radio are no longer silently lost if the app restarts before reconnecting: they now show as failed with a retry button instead of appearing queued forever. Queued messages also send more reliably after reconnect (the queue now waits for the radio's config exchange to finish instead of giving up after 10 seconds)
- Messages composed on a disconnected cold start (before the app has spoken to the radio this session) are now attributed to your own node via the last known device identity, instead of rendering as incoming bubbles after a restart
- Messages the radio pulls directly from an MQTT broker are now labelled MQTT: transport classification treats the packet's transport mechanism (TRANSPORT_MQTT) as authoritative alongside the via-MQTT gateway flag, so a broker-sourced message can no longer read as RF (#256)

### Fixed (nodes list accessibility)

- The coloured node avatar circles in the Nodes list (both the expanded card and the compact tile) are now top-aligned with the card text instead of floating vertically centred beside multi-line entries (#227)

### Fixed (notifications)

- The iOS app icon unread badge now updates when a message arrives while the app is in the background, instead of only after opening and closing the app (#248). The badge count now travels inside the notification itself, so iOS applies it the moment the banner is delivered
- Automation notifications (such as "node silent" alerts from a Dead Man's Switch automation) now respect the master notifications toggle, and a new "Automation alerts" switch on Settings > Notifications can silence them without disabling the automation. A still-silent node also alerts once per silent stretch instead of repeating every few minutes, re-arming only after the node is heard from again

## [1.55.0] - 2026-07-10

### Fixed (telemetry charts)

- Chart legends no longer clip when they wrap to a second line: the pinned legend header now measures its labels at the current text size and grows to fit every row instead of using a fixed 40px height (device metrics, environment metrics). The two screens now share one legend widget (#228)
- The topmost axis label on telemetry charts (e.g. "100%") is no longer cut in half: charts reserve headroom above the plot so the label renders whole, scaling with text size (#228)
- Telemetry and node-history graphs now draw straight lines between readings instead of smoothed curves, so the plot follows the actual samples without invented dips or bumps (#225)

### Fixed (nodes list accessibility)

- The coloured node avatar circles in the Nodes list now grow with the text-size setting (up to 1.5x) instead of staying fixed while the text scales (#227)

### Fixed (MeshCore notifications)

- MeshCore channel-message notifications now show who posted: the sender name that MeshCore radios embed at the start of every channel message is parsed into the notification title ("Alice in #general") and stripped from the body, instead of a generic "MeshCore (----) in channel" title (#226)

### Added (distribution)

- Official signed APKs now accompany GitHub releases so devices that Google Play filters out (e.g. GrapheneOS) can sideload, with a published SHA-256 checksum per build (#179). Note: Play installs and GitHub APK installs are signed differently and cannot update each other

### Fixed (notifications)

- Incoming-message notifications work again: versions 1.52 and 1.53 shipped with an internal CarPlay flag mistakenly enabled, which silently suppressed every new-message banner on both iOS and Android while the messages themselves still arrived in-app. Suppression is now additionally gated so it can only engage when a CarPlay communication banner is guaranteed to replace the standard one (explicit opt-in, iOS only), so a stray flag flip can never silence messages again
- Muting a channel no longer silences direct messages: a DM arriving on the Primary Channel slot (index 0) was suppressed when channel 0 was muted; per-channel mute now applies to channel broadcasts only

### Fixed (map)

- Node transparency is now applied consistently after reopening the app. Markers built before the saved "Node transparency" setting finished loading were cached fully opaque and stayed that way, so some nodes rendered faded and others solid with no settings changed. The marker cache now tracks the overlay opacity, so every peer marker follows the setting from the first frame
- Node markers no longer tilt with the map when "Cluster markers" is enabled: the cluster layer now counter-rotates its markers the same way the plain marker layer always did, so icons and cluster count badges stay upright while the map rotates in free-rotate or follow-heading mode
- The map compass mode (north-locked / free-rotate / follow-heading) is now remembered across tab switches and app relaunches instead of silently resetting to north-locked every time the Map tab is reopened. North-locked stays the first-run default
- The map overflow menu toggle is now labelled "Show cluster markers", matching the "Show ..." wording of every sibling toggle (previously just "Cluster markers")

### Added (automations)

- The "Send Message" action can now reply to the sender: a new "Reply to sender" toggle (offered for message, keyword, channel-activity, and detection-sensor triggers) answers whichever node produced the triggering event instead of a fixed target node, so a "reply pong when anyone messages ping" bot no longer needs a pinned node. Available in both the standard action editor and the visual flow builder; a reply-to-sender action that fires from a senderless trigger (scheduled/manual) fails with a clear log message instead of sending anywhere

### Added (messaging)

- Channels can now be reordered: a "Reorder channels" action (long-press any channel, or the Channels screen menu) opens a drag-to-reorder sheet, and the chosen display order is remembered across app launches. Reordering is presentational only - the radio's channel slots and message routing are untouched, and channels added later simply follow the ordered ones
- The Messages screen gains a "Compact View" toggle in its overflow menu, mirroring the Nodes screen option: both the Contacts and Channels lists switch to dense flat rows (smaller avatars and badges, single metadata line), and the choice is remembered across app launches
- The Quick Responses sheet gains a "Send alert bell" action: one tap sends a message whose radio payload is exactly the ASCII bell character, byte-identical to the official clients' quick-message bell, so recipients whose radios have the External Notification module configured get a buzzer ring and official apps show their native bell rendering. Locally the message appears as a bell emoji, since a raw control character can never be shown in chat text
- Message details (long-press a message) and the expanded technical info now show the node that relayed a received message, matching the official Meshtastic iOS app. The radio only sends the last byte of the relayer's ID, so the name is a best-effort match against known nodes and falls back to a hex byte (for example `0xC4`) when it cannot be resolved to a single node (#223)

### Added (map)

- Pasting coordinates ("51.911157, 14.492985") into the map's node search now shows a "Go to coordinates" row that jumps the camera there, with a companion action that opens the waypoint form pre-filled with the pair; the offline map's place search recognises pasted coordinates too and jumps directly without the geocoder (so it works fully offline)

### Added (nodes)

- The node long-press quick-actions sheet gains "Message" (jumps straight into the direct-message chat) and "Show on Map" (centres the map on the node, shown only when it has a position), so neither needs the detail-screen detour. The Contacts list's long-press sheet hides the redundant "Message" entry since tapping the contact already opens the chat

### Fixed (automations)

- Automation message templates no longer render a missing battery level as "?%": `{{battery}}`, `{{location}}`, `{{node.name}}`, and `{{sensor.name}}` now all fall back to a localized lowercase "unknown" when the source value has never been reported, so a welcome message reads "your battery level is unknown" instead of "?%"

### Fixed (firmware update)

- The in-app "Start Update" button no longer does nothing while the app is disconnected from the radio. The button rendered from cached node data even with no live Bluetooth link, and tapping it gave haptic feedback then silently returned. It now disables with a "connect via Bluetooth" hint while disconnected, and shows an error snackbar if the link drops in the instant between render and tap
- A failed firmware release check (no network, GitHub error) now shows the "update check failed" banner instead of quietly looking like "you're up to date"

### Fixed (WiFi/TCP connection)

- The app now notices a dead WiFi/TCP link in under a minute instead of after several minutes. The TCP socket gets tuned OS keepalive (20s idle, 10s probe interval, 3 probes): a powered-off or vanished radio cannot answer the kernel's probes, so the connection resets ~50s after the last exchange and the connection state flips immediately, foreground or background. A quiet-but-alive radio still answers the probes, so silent meshes never trigger a false disconnect

### Added (connection diagnostics)

- Every BLE link teardown is now recorded with its origin (OS-reported disconnect with the platform reason code, notification stream closing, app watchdog, or user action), the session uptime, and the age of the last received packet. The detail is logged as `BLE_DISCONNECT` / `DISCONNECT_CONTEXT` lines and embedded in in-app bug reports, so "the app disconnects after about an hour" reports can be traced to the exact path that ended the link
- While backgrounded the app now allows two reconnect attempts per background session (previously one) before waiting for foreground, improving recovery from mid-session drops during long background use

### Added (messaging filters)

- The Channels and Contacts list filter chips (All / Unread / ...) now remember the last selection across app launches, so unread-first users land on their filter instead of resetting to All every cold start

### Added (telemetry)

- The Air Quality Log now includes gas-resistance readings from BME680/688 VOC sensors, merged in from environment telemetry (historical readings included), with a gas-only card for nodes that share no other air-quality metrics
- Air Quality and Environment Metrics log cards now show which node shared each reading, and tapping a card jumps to the map centred on that node (when it has a position); the back button returns straight to the log

### Changed (messaging)

- The hop count is no longer a separate pill under each received message. The bubble's timestamp line now reads time, hop count, and SNR in one line (for example `2:05 PM - Direct - SNR 6.5 dB`), so reception quality is visible at a glance without expanding the message (#224)

### Changed (nodes)

- Finished removing the accent-colour special treatment for your own node: the node detail hero and the node card tint now follow the same identity-colour and presence rules as every other node, so your node appears in the same colour other users see (#222)

### Fixed (nodes)

- Unfavoriting a node now sticks across reconnects. Previously the un-favourite admin message was fire-and-forget: if the radio missed it (or never saved its node database to flash before powering off), the radio kept reporting the node as a favourite and the app re-favourited it on every reconnect with no way to turn it off. The app now remembers an explicit un-favourite, refuses to let a stale device flag resurrect it, and automatically re-sends the un-favourite (and any lost favourites) to the radio after each reconnect until the radio confirms
- Reset Node Database no longer races the radio: the app waited only half a second before re-requesting the radio's configuration, so a slow reset commit could replay the old node list straight back into the app. The wait now outlasts the firmware's commit window. Note that nodes still legitimately return over time as the radio re-hears them from the mesh, and immediately over MQTT while downlink is enabled

### Added (offline maps)

- On Android, offline map tiles can be stored on a removable SD card instead of internal memory. The storage picker lives in the "Download this area" sheet and in a new Settings > Data & Storage > Offline Map Storage tile (shown only when a card is present or a fallback needs explaining), which also shows the current cache size and offers to delete the old cache after a switch. Portable/removable cards only: cards formatted as internal (adopted) storage are part of internal memory by Android design. If the card goes missing the cache falls back to internal storage with a visible warning

## [1.54.0] - 2026-07-06

### Added (security hardening)

- Sensitive local databases (direct messages, saved routes, waypoints, peer-safety state, and the NodeDex journal) are now encrypted at rest with SQLCipher. The key is generated on-device and held in the iOS Keychain / Android Keystore, so message text, locations, and travel history are no longer readable from the raw database files (for example from a device backup, or on a lost or rooted/jailbroken phone). Existing data is migrated in place on first launch with no loss of history; if the one-time migration is ever interrupted it safely retries on the next launch

## [1.52.0] - 2026-06-26

### Added (security hardening)

- Tightened the Android network security configuration so first-party services and the fixed third-party APIs (socialmesh.app, Firebase/Google) are pinned to HTTPS and can no longer be silently downgraded to plain HTTP, while user-configured private/LAN webhooks continue to work over HTTP as before

## [1.51.0] - 2026-06-15

### Added (offline maps)

- The map is now reachable without pairing a device: a new "Explore the map without a device" action on the scanner opens a lightweight, mesh-free map so a user can browse and pre-download an area before they have a node (for example, prepping for an off-grid trip). It carries no protocol state and offers a clear "Pair a node to unlock mesh features" return path
- The offline map has a place-search bar (type a town/area to jump there) and a center-on-my-location button, so finding the region to pre-download no longer means panning the whole way by hand
- New "Download this area" feature pre-downloads the visible region's tiles for true offline use: pick a detail level, see a live tile-count and storage estimate, and run the download with progress and cancel. Bulk download is allowed for the Terrain, Dark, and Light styles only (Satellite and the optional Mapbox styles are excluded per provider terms); Terrain uses a lower request concurrency and backs off on rate-limit responses
- Map tile caching is now durable: the built-in tile cache is moved off the OS-evictable cache directory into app storage with a long freshness window, so cached and pre-downloaded tiles survive app restarts and stay usable offline for weeks instead of expiring or being purged

### Removed (Nothing Phone Glyph)

- Removed the beta Nothing Phone Glyph Matrix integration (the Glyph test screen, the "Glyph pattern" automation action and its flow node, and the bundled Nothing GlyphMatrix SDK). The SDK declared a minSdk of 34, which made Google Play mark the app incompatible with every device below Android 14; removing it restores installability on older Android devices. Existing automations that used the Glyph action fall back to a push notification.

### Fixed (map state persistence)

- The map now remembers where you left it when you switch tabs. Previously the Map tab was rebuilt from scratch on every visit, so the camera reset to a default view, the zoom level was lost, and the map could show a blank blue background until you pinched to refresh. The camera (center and zoom) is now retained for the session and restored on return
- User-dropped local waypoints (the yellow pins) now survive leaving and returning to the Map tab, matching how shared mesh waypoints already persisted
- Switching the map style (Dark / Satellite / Terrain / Light) now redraws the tiles immediately instead of leaving a blank background until the map is panned or zoomed

### Fixed (map interaction)

- Pinch-zoom no longer "wiggles" the map off north on any map: rotation gestures are disabled by default across every map surface (Meshtastic map, World Mesh, MeshCore map, the new offline map, and all preview/picker maps), so an uneven two-finger zoom can no longer rotate the map. The main Meshtastic map and the offline map additionally get a three-state compass control (north-locked → free-rotate → follow-heading) with a distinct look per state

### Changed (map tiles)

- Zooming past a tile source's native maximum now "over-zooms" (upscales the last real tiles) instead of requesting non-existent tiles. On the Terrain (OpenTopoMap) style this removes the server's "max zoom" placeholder tile beyond zoom 17
- Retina tiles are now requested only for sources that actually serve `@2x` tiles. Terrain no longer uses simulated retina, which lightens its tile-server load and keeps the offline download in sync with what the live map requests

## [1.50.0] - 2026-06-12

### Changed (node visual identity)

- Node and contact list tiles no longer fade with presence: the whole-card opacity ramp (active → unknown) is removed from the Meshtastic Nodes tab (both tile styles) and the Messages Contacts list, since presence is already carried by the status dot and the "Seen … ago" text, and the fade made tappable rows read as disabled while hurting legibility
- Mesh map markers now use the node's identity colour (low three bytes of the node number as RGB, user-set avatar colour wins) with a solid fill and a luminance-contrast label, matching how other Meshtastic clients colour nodes, instead of presence-tier gray/green fills; the age-based marker ghosting (down to 30% opacity after 24h) is removed entirely, and the cached-position "?" badge stays as the staleness signal
- Map range circles and node movement trails are tinted per-node as well, replacing the flat purple fallback

### Fixed (chart tooltips)

- Metric chart tooltips can no longer escape the chart area: the environment metrics charts and the node history chart now fit their touch tooltips inside the plot (the device metrics chart already did), and the multi-series telemetry tooltips show the sample date once on the bottom entry instead of repeating it per series, so the tooltip stays shorter than the chart even at large accessibility text scales

### Added (license compliance)

- The in-app license page (Settings > Open Source) now lists notices for third-party material bundled outside the pub dependency graph: the OFL-1.1 fonts (Inter, JetBrains Mono, Caveat), the vendored Codec2 speech codec (LGPL-2.1+), the vendored vs_node_view package (BSD-3-Clause), and the Meshtastic protobuf attribution (GPL-3.0-only), registered lazily via `LicenseRegistry` with texts bundled under `assets/licenses/`
- `licenses/LGPL-2.1` reference text added beside the existing APACHE-2.0/LGPL-3.0 copies, matching the vendored Codec2 license version; root `NOTICE.md` corrected (flutter_blue_plus license name) and extended with codec2, fonts, sounds, vs_node_view, and GlyphMatrix SDK sections

### Added (test hardening wave)

- ProtocolService-layer regression tests for the SIP v0.2 target_node_id privacy boundary: overheard HS_HELLO/CHALLENGE/RESPONSE/ACCEPT/DECLINE frames driven through the full wire pipeline must mutate no handshake state and queue no consent request (with a correctly-targeted control frame proving the pipeline is live)
- Airtime-budget single-accounting tests at the ProtocolService boundary: the gated send path deducts the wire size exactly once, the pre-accounted path deducts nothing, and an exhausted budget puts zero bytes on the air
- Message identity dedup pins: local messages (NULL packet_id) replace by stable id and never duplicate on re-save; distinct instances with the same packet identity collapse via the unique index; distinct local sends are never falsely deduped

### Changed (cleanup wave)

- The duplicated find-then-upload share core (fingerprint dedup + Firestore upload-or-reuse) for automations and widgets collapsed into one `SharedContentUploader` in `lib/services/share/`, with the fingerprint contract pinned by unit tests; channel sharing keeps its separate crypto-service flow by design
- `MeshNodeBrain` moved from the onboarding feature to `lib/core/widgets/`, fixing four core-imports-feature inversions (help system, what's-new sheet, help content, splash provider) and the help-center cross-feature import in one move
- Signal detail's sign-in action now navigates via the `/account` named route instead of importing the settings feature's screen directly
- Removed three never-referenced core widgets (`SecretGestureDetector`, `TransformableText`, `DraggableTextWidget`) and the stale `petDrawerLabel` localization key across all 8 locales (references re-verified before each removal)

### Changed (UX and accessibility wave)

- All close, clear-search, back, and apply-key icon buttons in the core widget library now carry localized tooltips (VoiceOver/TalkBack labels + long-press hints), cascading to every screen that uses them; new `commonClose` / `commonClear` / `commonClearSearch` / `commonBack` / `channelKeyApply` strings translated across all 8 locales
- Device metrics chart renders a node's first sample as a dot instead of silently hiding the chart until a second sample arrives; the chart x-domain is pinned so a single sample cannot collapse the horizontal span
- NodeDex signal-quality reds now use the theme's semantic `errorRed` alongside `successGreen`/`warningYellow` instead of a one-off hex value
- NodeDex encounter-row node names wrap instead of truncating with an ellipsis
- NodeBoard creation wizard title and Back/Next/Create Board buttons are localized (previously hardcoded English)
- Remote flags admin sheet dismisses the keyboard on outside tap
- Telemetry retention policy (1000 entries per node per metric type) documented with its cadence-dependent time window

### Changed (performance hardening wave)

- Map layers (node markers, range circles, heatmap, trails, connection lines, distance labels) are now cached per build input and rebuilt only when their inputs change, instead of being reconstructed wholesale on every received packet; in cluster mode the stable marker-list identity also lets the cluster layer skip a full re-cluster when nothing changed
- Connection-lines pair loop screens candidates with a conservative haversine prefilter before the iterative Vincenty calculation (the emitted line set is provably identical, pinned by a randomized property test that also accounts for the decision function's whole-kilometer rounding)
- Per-packet node presence updates now recompute only the changed nodes (identity diff) instead of every node; untouched nodes keep presence-object identity so per-node watchers stop rebuilding, and the 30s full refresh tick is unchanged
- Messaging contact summaries (last message, unread count) moved to a memoized provider, so the full message scan reruns only when the message list changes, not on every node or presence tick
- Per-packet node updates coalesce into one state emission per 250ms window behind the remote-flippable `NODE_EMISSION_COALESCING_ENABLED` flag (default on); new-node discovery, own-node updates, and position changes still commit synchronously, and per-event side effects (saves, counters, automations) are unchanged
- Map, messaging, and nodes screens emit build-profile diagnostics behind their existing logging flags for before/after rebuild-efficiency measurement

### Fixed (stability hardening wave)

- NodeDex schema downgrade no longer wipes the local collection: the downgrade handler now retains the on-disk schema (encounters, regions, co-seen edges, presence timeline, and identity history survive opening the database with an older binary), and all v2-v14 migrations are idempotent so the eventual re-upgrade re-runs cleanly instead of routing into corruption recovery
- Messages database now pins an explicit no-op downgrade handler and guards all ALTER-based migrations, so a version down-stamp followed by re-upgrade can never fail the open over existing message history
- MeshCore frame reader `readInt8` consumed two bytes for negative values, corrupting any subsequent reads (latent: no current callsites)
- Protocol service per-connection state (`remote admin sessions`, remote LoRa config cache, replay-log timestamps, telemetry request cooldowns) is now cleared on every `start()`, so caches from a previous radio can never leak into a new session, and expired admin sessions are evicted instead of accumulating for the app lifetime
- Telemetry ingestion now treats non-finite (NaN/Infinity) float samples from peer firmware as absent, keeping the node's prior finite value; device metrics charts also exclude non-finite samples so one bad voltage sample cannot poison the axis range
- On-demand telemetry requests are deduplicated at the protocol layer (30s per node per type), so non-UI callers and double-taps that race the UI countdown cannot put duplicate requests on the air
- Telemetry and traceroute local-history write failures now reach Crashlytics via a site-keyed throttled reporter (one report per 5 minutes per site) instead of being visible only in debug logs
- Saved TCP endpoints normalize their host at storage time (trim + lowercase, RFC 4343) so two casings of one hostname collapse to a single endpoint; legacy raw entries are cleaned on load and out-of-range stored ports fall back to the protocol default
- A device-connection init failure during app startup is now retryable on the next initialize() trigger instead of silently killing auto-reconnect for the entire session; the retry never re-runs one-time service initialization
- MeshCore background reconnect's unfiltered scan is now preceded by the same BLE cleanup (stop scan, drop stale system-device handles, settle delay) the Meshtastic path performs, fixing scans blinded by a stale GATT handle after a failed direct connect
- Overlay secure sessions handle AEAD nonce-counter exhaustion gracefully: the spent session is discarded (in-memory only) and the next outbound renegotiates fresh keys, instead of every subsequent encrypted send throwing forever
- BLE transport disconnect now null-sets each stream subscription before awaiting its cancel, so a concurrent connect can no longer have its fresh subscriptions orphaned by a late bulk null-set
- Orphan protocol data-subscription detection now leaves a Crashlytics breadcrumb so lifecycle violations are visible in crash reports, not only debug logs

### Fixed

- Fatal iOS background crash (`NSInternalInconsistencyException - Sending a message before the FlutterEngine has been run`): the shake-to-report service now cancels its accelerometer subscription whenever the app leaves the foreground and resubscribes on resume, and no longer starts the 50 Hz sensor stream at all when shake-to-report is disabled
- Peer-sent waypoint icons are validated as Unicode scalars at protocol ingestion (a surrogate half or out-of-range code point ingests as "no icon"), closing the last peer-controlled text field that previously relied on render-time guards alone against the fatal `string is not well-formed UTF-16` paragraph-builder crash
- Remote-config watcher no longer disposes itself mid-sync: it read (not watched) the settings service it invalidates to notify watchers, and now also guards its `ref` after awaits, fixing the `Cannot use the Ref of StreamProvider<MeshConfigData?> after it has been disposed` error and the related circular-dependency provider read
- Map tile updates now drop events that carry a non-finite camera snapshot (new `finiteCameraTileUpdateTransformer` applied to every `TileLayer`, enforced by a new `require-tile-update-transformer` lint rule), closing the residual `LatLng is not finite` path where a queued tile-update event computed with a NaN camera before the existing snap-back recovery ran

## [1.49.0] - 2026-06-09

### Fixed

- Google Play "device isn't compatible" on devices whose reported feature profile does not advertise all hardware features (e.g. GrapheneOS with sandboxed Google Play). Bluetooth, BLE, location, GPS, microphone, WiFi (implied required by the WiFi state permissions), touchscreen (implied required for every app by default), and the CameraX-injected `camera.any` features are now soft-declared (`required="false"`) in the Android manifest so the Play Store no longer filters out those installs. None of these are mandatory: the app connects over BLE or USB and runs fully offline.

## [1.39.0] - 2026-05-16

### Fixed

- Chat-bubble body font size unified to **14pt** across all three chat surfaces (MeshCore chat, SIP DM, Meshtastic messaging) for both inbound and outbound bubbles. Pre-D30, MeshCore and Meshtastic used 14pt outbound vs 15pt inbound, and SIP DM used 14pt for both — surfacing as inconsistent text rhythm in mixed-protocol conversations. **Canonical chat-body size is 14pt.** Note: commit `f3ece320`'s message text incorrectly says "15pt"; the diff in that commit is 14pt — the message is stale auto-generated text and the code outcome is what's documented here.

## [1.25.0] - 2026-03-23

### Added

- iOS Live Activity toggle in Background Connection settings — "LIVE ACTIVITY" section with a "Dynamic Island & Lock Screen" switch; toggling off confirms via bottom sheet and ends any running activity immediately
- In-app language selector re-enabled in Appearance & Accessibility settings (was previously hidden behind `LANGUAGE_SELECTOR_ENABLED` feature flag)

### Changed

- `LiveActivityManagerNotifier._startLiveActivity()` now checks the `live_activity_enabled` SharedPreferences key before starting a Live Activity; disabled state is respected across reconnections
- `LiveActivityManagerNotifier` exposes a public `endLiveActivity()` method for use by settings UI

### Dependencies

- `subosito/flutter-action` 2.21.0 → 2.22.0 (CI GitHub Action)
- `ffi` 2.1.5 → 2.2.0
- `build_runner` 2.10.5 → 2.13.0 (up to 4× faster incremental builds)
- `logger` 2.6.2 → 2.7.0
- `purchases_flutter` 9.14.0 → 9.15.0
- `fl_chart` 1.1.1 → 1.2.0
- `json` gem 2.16.0 → 2.17.1.2 (iOS/Bundler — security fix CVE-2026-33210)

## [1.19.0] - 2026-03-05

### Added

- Aether full-screen airport picker with 900+ airports including international airfields

## [1.17.0] - 2026-03-03

### Added

- RF vs MQTT transport indicator on message context menu (cloud icon for MQTT, cell tower icon for RF)
- RF vs MQTT transport chip on node info card with hop count display
- `TransportPath` enum and `classifyTransport()` helper (`lib/core/transport_path.dart`)
- `viaMqtt` field on `Message` model, populated from protobuf `via_mqtt` (tag 14)
- Node-to-node measurement mode: tap node markers on map to measure between named nodes
- Bearing display (degrees + 16-point cardinal direction) on measurement card
- Altitude display per measurement endpoint when node altitude is known
- Elevation delta with trending icon between measurement endpoints
- Line-of-sight analysis engine using earth curvature (4/3 refraction model) and Fresnel zone clearance at 906 MHz (`lib/core/los_analysis.dart`)
- LOS verdict panel (Clear/Marginal/Obstructed/Unknown) toggleable from measurement card actions
- Long-press actions sheet on measurement card: LOS Analysis, Share, Copy Summary, Copy Coordinates, Open Midpoint in Maps, Swap A/B, RF Link Budget (FSPL)
- Free-space path loss (FSPL) estimation at 906 MHz, copyable from measurement actions
- Unit tests for transport path classification (9 tests)
- Unit tests for LOS analysis, bearing calculation, and cardinal formatting (31 tests)
- Engineering documentation (`docs/engineering/TRANSPORT_PATH.md`)

### Changed

- Measurement card upgraded from `StatelessWidget` to `StatefulWidget` to support expandable LOS panel and actions sheet
- Measurement mode indicator now uses `Flexible` text with ellipsis overflow to prevent clipping on narrow screens
- Measurement mode indicator positioning adjusted (removed hardcoded 140px left inset) for better centering
- Share button moved from inline measurement card to long-press actions sheet, reducing visual clutter

### Fixed

- Compass widget now updates in real-time during programmatic "tap-to-north" animation (was frozen until manual gesture)
- Measurement mode indicator text no longer clips on smaller screens

## [1.16.0] - 2026-02-24

### Added

- SQLite-backed message persistence (`MessageDatabase`) replacing SharedPreferences JSON blob
- Per-conversation message retention (500 messages per conversation, up from global 100)
- Full message field serialization (status, packetId, routingError, errorMessage)
- Automatic one-time migration from legacy SharedPreferences storage on first launch
- Indexed queries by conversation key, node number, and packet ID
- Aether airport search by name, IATA/ICAO code, and country with GPS distance sorting
- Aether live flight data sticky header on the schedule screen (frosted-glass overlay with slide/fade/blur animations)
- Aether flight search "En route" indicator when arrival airport is unavailable
- Aether flight conflict detection warning for overlapping schedules
- Aether skeleton loading shimmer for initial flight list
- Aether flight time validation on the scheduling form
- Aether enhanced flight detail screen with airport data and route information
- Aether server-side OpenSky search cache (GET /api/flights/search) -- zero client-side credit cost
- Aether server-side route cache (GET /api/flights/route/:icao24) -- 30-min TTL, zero client-side credit cost
- Aether server-side validate endpoint (GET /api/flights/validate/:callsign) -- search cache first, zero credits
- Cloudflare Worker proxy (opensky-proxy) for OpenSky API routing from Railway
- Telegram bot /opensky_cache command for monitoring search cache freshness

### Fixed

- Chat messages no longer disappear across app restarts (SQLite replaces lossy SharedPreferences blob)
- Channel message deduplication no longer fails when push notification `to` field differs from mesh broadcast address
- Removed dead `MessageStorageService` class (replaced by `MessageDatabase`)
- Aether departure/arrival time handling: lastSeen is no longer used as arrival time for active flights
- Aether skeleton shimmer transitions use AnimatedSwitcher with proper keyed children
- Aether stale partial-match search results no longer overwrite newer results (generation counter)

### Changed

- Aether flight search uses server-side cache instead of direct OpenSky calls (zero credit burn)
- Aether flight validation proxied through Aether API (search cache + server-side fallback)
- Aether route enrichment proxied through Aether API route cache (zero client-side credits)
- Aether flight search changed from auto-search-on-keystroke to explicit submit
- Aether flight status logic prioritizes time-based checks over GPS proximity
- Aether flight lifecycle checks scoped to current user's flights only

## [1.14.1] - 2026-02-11

### Added

- Traceroute help topic with guided tour (8 steps covering sending, cooldowns, results, history, and export)
- Help menu integration on the Traceroute History screen

## [1.13.0] - 2026-02-06

### Added

- Appearance & Accessibility settings screen with live preview
- Font mode selection: Branded (JetBrainsMono), System, or Accessibility (Inter)
- Text size presets: System Default, Default, Large (15%), Extra Large (30%)
- Display density modes: Compact, Comfortable, Large Touch
- High contrast mode for enhanced visibility
- Reduce motion option for minimal animations
- Safe text scaling with layout-safe caps (max 1.5x)
- Accessibility-aware animated widgets (AccessibleAnimatedContainer, AccessibleAnimatedOpacity)
- AccessibleTapTarget widget for minimum tap target enforcement
- Comprehensive unit and widget tests for accessibility layer

### Changed

- MaterialApp now applies accessibility theme preferences via AccessibilityThemeAdapter
- Theme integration includes font family, visual density, and high contrast adjustments
- Animation durations respect reduce motion preference throughout the app

## [1.2.0] - 2026-02-01

### Added

- Open-sourced the SocialMesh mobile client under GPL-3.0
- Architecture documentation (`docs/ARCHITECTURE.md`)
- Backend boundary documentation (`docs/BACKEND.md`)
- GitHub Actions CI pipeline with automated testing
- Issue templates for bugs, features, and new contributors
- Demo mode for running without backend configuration (`--dart-define=SOCIALMESH_DEMO=1`)
- Developer bootstrap script (`tool/dev_bootstrap.sh`)
- SPDX license headers on all source files
- Security policy (`SECURITY.md`)
- Contributing guide (`CONTRIBUTING.md`)
- Third-party notices (`NOTICE.md`)

### Changed

- README updated with contributor-focused documentation
- Firebase initialization made non-blocking for offline-first operation

### Fixed

- CI test stability improvements for timezone-sensitive tests

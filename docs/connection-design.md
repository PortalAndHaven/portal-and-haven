# Design of the connection for phase 2

Status: base for phase 2 since 7 December 2026. Tim chose Noise and told the work to continue. The other proposals of the section "Decisions for Tim" stand until he says something different.
Scope: phase 2. Portal on an iPhone reaches Haven on the Mac over a private network. Portal on the
same Mac keeps the local socket of phase 1. Since 0.7.1, "the local socket" in this document is the
connection that `havend` hands out: see "How a program on the Mac connects" in `haven-design.md`.
The section "A Mac that pairs with a code of 6 numbers" is of phase 4. It is a proposal of
2026-12-14.
The section "The rule for versions" is of phase 6. Tim approved it on 2026-12-19.
The sections "A file for a session" and "A file of a session" are built on 2026-12-22. The last
section, "The haven tool and a Haven on a different Mac", is built on 2026-12-23 for version 0.3.0.

## The job

In phase 2 the connection does four things:

1. It pairs one device with one Haven. The user starts the pairing at the Mac.
2. It proves at each connection that the device and the Haven are the paired ones.
3. It encrypts each byte between the device and the Haven.
4. It carries the same messages as the local socket of phase 1.

Security rules 1, 2, 3, 5 and 7 of the project plan apply. They are fixed. They are no settings.

## The parts

| Part | What it is |
| --- | --- |
| The key of Haven | One key pair for each Haven. Haven makes it at the first start. The public part is in each QR code. |
| The key of a device | One key pair for each pairing. Portal makes it on the device. The private part never leaves the device. |
| The device list | Haven stores the name, the public key and the date of each paired device. |
| The pairing code | A secret that Haven makes for one pairing. It works for 5 minutes and for one device. |
| The listener | The part of the daemon that waits for a device on the addresses that the user chose. |

## The kind of encryption

Three ways were compared. Tim chose the first one on 7 December 2026.

| Way | Good | Not good |
| --- | --- | --- |
| Noise, the protocol that WireGuard uses, with the crypto functions of Apple (chosen) | A key is 32 bytes. It fits in a QR code. No certificate is necessary. The same code runs on the Mac and on the iPhone. It fits the loop of the daemon, which reads plain sockets. The protocol has public test values. A test with them proves that our code is correct. No new package. | We write the handshake ourselves, about 400 lines. The key of the iPhone is in the Keychain and not in the Secure Enclave. |
| TLS of macOS and iOS with one fixed key for each side. A browser uses TLS too. | Apple wrote the protocol code. The key of the iPhone can be in the Secure Enclave. | Each side needs a certificate that we must make ourselves. The daemon must change to the network code of Apple, which works in a different way than its loop. The background program has no simple place for its certificate. |
| SSH, with the Swift package of Apple | A known protocol. A key is a small piece of data. | The package is large and has no version 1.0. Its own text says that it is no finished server. It does not fit the loop of the daemon. |

With Noise, the handshake is the pattern IK. The device knows the key of Haven from the QR code.
Haven knows the key of the device from the device list. Each side proves its key in the handshake.
A key that leaks later cannot open an old connection.

The first connection of a new device uses the pattern IKpsk1. It is the same handshake. The two
sides must also know the pairing code. Without the code, Haven cannot read the first message of
the device. So Haven sees a wrong code at once. It then gives no answer.

The primitives are Curve25519, ChaCha20-Poly1305 and SHA-256, all from CryptoKit. The tests use
the public test values of the Noise project for the two patterns. A person outside the project
reviews the code in phase 6, as the project plan says.

## The messages on the network

1. The device connects to the port of Haven with TCP.
2. Each message has its length before it, in 2 bytes. A message has a maximum of 65535 bytes.
3. The device sends the first message: one byte for the version, one byte for the kind of
   connection and the first message of the handshake. The kind is "a paired device" or "a new
   device". This message always has 98 bytes.
4. Haven answers with the second message of the handshake. It always has 48 bytes. Haven closes
   the connection without an answer when it does not know the device, when the code is wrong or
   when the message has a different form.
5. After that, each message is encrypted. The content is the same stream of messages as on the
   local socket of phase 1. Content that is larger than one message goes in more than one message.
6. The device sends `hello` or `open session` as its first content, as on the local socket. This
   message proves to Haven that the device has its key. A connection without it closes after
   10 seconds.

A connection for the terminal of a session works in the same way. Haven decrypts each byte of the
device and passes it on to the keeper. It encrypts each byte of the keeper for the device.

## Pairing

1. The user clicks "Add a device" in Haven. Haven makes a pairing code and shows the QR code.
2. The QR code holds: the id and the name of the Haven, its public key, its addresses, the port
   and the pairing code. Its text is a link of the form `portal://pair?...`. So the camera of an
   iPhone can open it in Portal. A QR code of Haven Dev has the form `portal-dev://pair?...`.
3. Portal scans the QR code. Portal makes a key pair for this Haven.
4. Portal connects to Haven. The handshake uses the public key of Haven and the pairing code. So
   only a device that saw the QR code can start.
5. Haven gets the public key of the device in the handshake. Portal sends the name and the kind
   of the device in `hello`, through the encrypted connection.
6. Haven shows the device in the step "Confirm", with a number of 8 digits. Portal shows the same
   number. The user compares the two and confirms at the Mac. Until then, the device gets no answer
   to its `hello` and no data. See "The number of a pairing".
7. Haven stores the device and sends `welcome`. Portal stores the Haven. The pairing code is now
   used and does not work again.

A pairing code is 32 random bytes. It works for 5 minutes. After 5 minutes Haven shows a new code,
two times (decision of 2026-12-05). After five wrong tries with the code of 6 numbers that is next to
it, the code stops too. A code is for one
device: while a device waits for the confirmation, a second device with the same code gets no
answer. The code also stops when the user closes "Add a device" or does not confirm the device.

Haven keeps a code only in memory. The Haven app asks the daemon for each code. Only a program on
the Mac with Haven can ask for a code or confirm a device.

A person who makes a photo of the QR code can try to pair in those 5 minutes. The step "Confirm"
at the Mac stops that: the user sees a number that is not on the screen of their device.

### The number of a pairing

Since version 0.6.2, Haven and Portal show the same number of 8 digits while the user confirms a
device, in two groups of four. `CheckNumber` in HavenWire has the code.

- Each side makes the number from the hash of the handshake. That hash is the same on the two ends of
  one encrypted connection and different on each other connection. So the number is the same on the two
  screens only when Haven talks to the device that the user holds. The number is no secret.
- The number comes from PBKDF2 with SHA-256 and 600,000 rounds. This takes about 0.1 second. `havend`
  makes it on its loop, one time for each new device with a correct code.
- The daemon gives the number to the Haven app with the name of the device. An answer of the user
  counts only for the device that the window showed. "Confirm" works 1 second after the window showed
  a device.
- A Portal of before 0.6.2 has no number. It does not tell so in its `hello`, so Haven shows the
  text for an older Portal, and its button is "Confirm anyway".
- A Haven of before 0.6.2 has no number. The QR code and the data of the code of 6 numbers tell Portal
  if the Haven has one. Without it, Portal shows the screen of before.

### The devices that count

Since version 0.6.2, the item in the keychain with the private key of Haven also has the public key of
each device that Haven paired itself. The state file has the names and the dates. A device in the
state file without its key in that item gets no access: Haven removes it and tells the user. The first
start of version 0.6.2 takes over the devices of the state file one time.

The two are in one item on purpose. Without the item, Haven makes a new key and each device must pair
again. A return to an older version has the same result, because an older version does not know the item.

## A connection after the pairing

1. Portal starts the handshake with the public key of Haven and its own key.
2. Haven looks for the key of the device in the device list.
3. A device that is not in the list gets no answer. Haven closes the connection.
4. After the handshake, the messages of phase 1 go through the connection. Each message is
   encrypted.

Portal on an iPhone stops when the user leaves the app. The connection closes then. When the user
comes back, Portal connects again and opens the same session. The session itself continues in
Haven all the time.

## The addresses

- Haven listens only on the addresses that the user chose in the step "Connection": the address
  of the home network, the address of a VPN, or the two.
- The settings have one switch for the home network and one switch for a VPN app on the Mac. The
  two are off until the user does the step "Connection". Until then, Haven listens on no network.
  A device cannot change these two switches.
- The home network is Wi-Fi or a cable (the connections that macOS names `en0`, `en1` and so on).
  A VPN is a connection from one point to one other point (`utun`). A network of a virtual machine
  is left out.
- Haven never listens on each address of the Mac. It refuses an address that is not private:
  10.x, 172.16.x to 172.31.x, 192.168.x and 100.64.x to 100.127.x. The last range is the range of
  Tailscale. Phase 2 uses only IPv4 addresses.
- Haven looks at the addresses of the Mac each 5 seconds. So it follows a VPN that goes on or off.
  When Haven stops to listen on an address, each device on that address loses its connection.
- Haven uses one fixed port: 42836. The QR code holds it. Haven Dev uses 42837.
- Haven tells the Haven app which network connections the Mac has now and on which of them it
  listens. The app shows them in the settings and in the step "Connection". A device does not
  get this list.
- At each connection Haven tells Portal its addresses of that moment. Portal stores them.
- Portal tries the address of the home network first. Then it tries the VPN address (decision of
  2026-12-05). On a different network, a different Mac can have the home address of the Haven. So
  Portal also tries the next address when a Mac answers but is not the Haven.
- A device that Haven does not accept waits 30 seconds before its next try. So it does not reach
  the limit of failed tries of Haven.
- An address can change, for example after a restart of the router, or when the cable of a desk
  comes out and the Mac goes on with Wi-Fi. Since version 0.4.0, Haven also tells Portal the name
  of the Mac on the local network, such as "MacBook.local" (`localName` in `welcome`). macOS itself
  answers for that name, so Haven registers nothing. Portal asks for the name at the start of each
  try (`LocalNameLookup`). An address that comes back goes before the stored addresses that are
  left. Portal waits for the answer only when no stored address is left, for 2 seconds at most. The
  device can remember an old address for some minutes. So after a try that failed, Portal makes the
  system ask the network again.
- Portal finds a lost connection after about 13 seconds of silence. Haven waits about a minute for a
  device, because an iPhone that the user locks for a moment gives no answer (`TCPSocket`).
- This works only when the two are on the same network. The key check of the connection stays the
  same, so a different Mac with that name cannot take the place of the Haven.
- A device learns the name at its next connection. A device that already lost its Haven must pair
  one more time.
- With a VPN the address normally stays the same.

iOS asks the user one time if Portal can find devices on the local network. Portal needs a yes to
reach Haven on the home Wi-Fi. The text of that question is part of the design of step 5.

## A device that the user removes

- "Remove" in Haven deletes the key of the device from the device list. Haven closes each
  connection of that device at once. The device cannot connect again.
- "Remove device" in Portal on a different device asks Haven to do the same, after Face ID or
  Touch ID (decision of 2026-12-03).
- "Remove this Haven from Portal" deletes the keys of that Haven from the device. Haven keeps the
  device in its list until the user removes it there, because Portal cannot always reach Haven.

## What each side stores

| Side | What | Where |
| --- | --- | --- |
| Haven | Its private key, with the public key of each device that it paired | The keychain of the Mac, readable only by Haven. A build without a signature keeps them in a file that only the user can read. A test uses such a build. |
| Haven | The device list: name, kind, public key, date of the pairing and time of the last connection | The state file of the daemon |
| Portal | Its private key for each Haven, and the public key of that Haven | The Keychain of the device, for this device only. It is not in a backup. |
| Portal | The name and the addresses of each Haven, and the settings of the app | The settings of the app |
| Portal | The text of a session | Nowhere. It is only in memory while the session shows (security rule 7). |

## The code

- The new part `HavenNoise` of `HavenKit` holds the handshake and the encryption. It has no
  network code. So the tests run without a network.
- `HavenCore`, `HavenLink`, `HavenWire`, `HavenClient` and the new part build for iOS since
  step 5. On iOS they leave out the local socket of this Mac and the start of a keeper. The
  daemon and the keeper stay only for macOS.
- The daemon gets a second listener next to the local socket. The two give the same messages to
  the same code.
- In `HavenClient`, a connection to a Haven has a route: the local socket, or the network with
  the keys of the device. For the network, a thread does the encryption between the network and a
  socket inside the app. So the rest of the client reads and writes a normal socket, as in phase 1.
- The local socket of phase 1 does not change. It needs no encryption, because nothing leaves the
  Mac.

## The Haven app

- The first run has the steps Permissions, Connection, Devices and Ready. Haven starts to listen
  when the user clicks "Continue" in the step Connection.
- "Add a device" is a window of its own. It asks the daemon for a code and shows the QR code.
  Haven shows a new code by itself two times. After three codes without a device, the window shows
  "No device used the code".
- The same window shows the name of the device that used the code. The user confirms it there.
- The settings have one switch for each kind of network, with the address that the Mac has for it
  now. The tab Devices lists each device with "Remove".
- The menu bar panel lists the devices. It shows "The VPN on this Mac is off" when the user chose
  a VPN app and the Mac has no VPN connection.
- Two parts of the approved designs come later: the code of 6 numbers for Portal on a different
  Mac, and the row "Portal on this Mac" in the lists of devices. The code of 6 numbers has its
  design in the last section.

## Portal for the iPhone

- The first start shows "Connect Portal to your Mac". "Scan QR code" opens "Add a Haven" with the
  camera. The camera app of iOS can also open Portal with the link of the QR code.
- iOS asks about the local network at the first connection. Until the answer, each connection
  fails at once. So a pairing tries for 30 seconds to reach Haven.
- When Haven took the code, Portal shows "Confirm this iPhone on your Mac". "Cancel" closes the
  connection. Haven then sees that the device went away.
- One item of the Keychain holds the two keys of a pairing: the private key of the iPhone and the
  public key of the Haven. iOS gives the item only while the iPhone is unlocked.
- Portal has one connection for each Haven. It closes each connection when the app goes to the
  background. It opens them again when the user comes back.
- A stop of a connection does not wait for a connect that runs, because a connect to one address
  can take 8 seconds. A terminal that leaves its session does not wait for it either.
- A Haven that is offline gets a new try every 30 seconds. "Retry now" tries at once.
- In the first minute after a lost connection, and after the app opens its connections, the wait is
  only 2 seconds (`QuickTries`). A Mac with a new address is then back after about 20 seconds. The
  banner says "Trying again…" in that minute, and "Trying again every 30 seconds." after it. A Haven
  that refuses the iPhone gets no quick tries.
- With two or more Havens, the user can hide the alert of a Haven that is offline: with "Hide" on the
  iPhone and with a cross on the Mac. The name of the Haven in the list still shows that it is
  offline, and its menu has "Retry now". Portal keeps this choice (`hidesOfflineAlert`) until the
  Haven has a connection again. With one Haven, nothing else in the list says "offline", so its alert
  always shows.
- A Haven that does not accept the iPhone has no "Retry now". Haven blocks an address after 10
  tries in one minute that it does not accept. A new pairing from that address then fails. For
  the same reason, a stop and a start of the connection give no new try before the 30 seconds
  are over.
- A Mac that closes the connection without an answer is no proof that somebody removed the
  iPhone. A different Mac at the same address does the same. So the text names the two cases.
- A pairing link can come from outside Portal, for example from a web page. Portal then asks
  "Pair this iPhone with ...?" before it connects. A code that the camera of Portal scanned
  starts the pairing without the question.
- A pairing never replaces the keys of a paired Haven with a different key of the Haven. The
  user must remove that Haven from Portal first. The Mac that answers must also give the id of
  the Haven of the QR code.
- The screen of the iPhone stays on during a pairing, because a locked iPhone breaks the
  connection that waits for the user at the Mac.
- Haven tells a device its id in the list of devices, in the welcome message. Portal keeps it.
  After a new pairing with the same Haven, Portal asks Haven to remove the entry of the old
  pairing. That entry cannot connect anymore, because its key is gone. "Remove this Haven from
  Portal" also removes the entry of the iPhone from Haven when Portal has a connection then.
- A terminal view opens its session again when the sessions of a new connection arrived. So a
  session that ended in that time keeps its last screen. Portal for the Mac does the same.
- Haven sends its name and its addresses at each connection. Portal keeps them in the settings of
  the app. The Haven screen marks the address that the connection uses now.
- The row of keys above the keyboard is a view of Portal. Each key goes through the engine, as a
  key of a keyboard does. The setting "Keys above the keyboard" chooses the keys and their order.
  The user can make keys too. See "The keys above the keyboard of the iPhone" in
  `docs/haven-design.md`.
- The setting "Text size" is in points. The engine draws a size one third larger. So Portal gives
  the engine three quarters of the setting. A pinch changes the size until the user sets it back.
- For a Haven that does not answer, Portal names the most probable reason. It reads the network
  connections of the iPhone for that. The list of Havens and the screen of the Haven show it.
  - The iPhone has no Wi-Fi and no mobile network: it has no network.
  - The iPhone is on a network with the address range of a home address of the Haven: the Mac
    does not answer. A different network can use the same range. So the text also names the VPN.
  - A VPN of the iPhone is on: there is no answer over the VPN. The iPhone cannot tell if it
    is the VPN to the home network. So the text also asks the user to check that.
  - The iPhone has a different Wi-Fi or only the mobile network: the VPN is off.
- A VPN that is on is a connection with the name `utun`, `ipsec` or `ppp` and a private IPv4
  address. A test on an iPhone showed this on 2026-12-11. The mobile network (`pdp_ip`) also
  has a private address and is also a connection from one point to one other point. The rule
  of Haven for the Mac looks only at those two facts. So it does not work on an iPhone.
- Portal reads the network connections again when iOS reports a change and when the user
  comes back to Portal.
- Not in this version: search and the setting for the colors.

## The lock of Portal for the iPhone

- The setting "Lock with Face ID" is on for a new install. Its name follows the iPhone: Face ID,
  Touch ID or passcode. A change of the setting needs a check of the owner first.
- iOS does each check of the owner with Face ID or Touch ID. After a face or a finger that iOS
  does not know, it asks for the passcode of the iPhone. Portal sees only yes or no.
- Portal locks itself at its start and each time it goes to the background. When it comes to
  the front, it asks iOS for the check one time by itself. After a no, the lock screen stays
  with the button "Unlock with Face ID".
- A locked Portal has no connection to a Haven. The connections start after the unlock.
- The lock screen is a window of its own above the window of Portal. So it also covers a sheet
  and a question. It is the key window. So no key reaches a session below it.
- The iPad can show more windows of Portal. Each one gets its own lock screen, also a window that
  opens while Portal is locked. One check of the owner opens all of them. Portal locks itself when
  its last window goes to the background.
- Portal does not lock while it is paired with no Haven. It also does not lock on an iPhone
  without a passcode, because nothing could open the lock there.
- iOS keeps a picture of each app for the app switcher. Portal puts the cover over its screens
  before iOS takes that picture: the lock screen, or only the icon of Portal without the lock.
  So the picture has no text of a session (security rule 7). On the iPad, a window that goes to the
  background alone gets the cover too, while Portal stays open in a different window.
- The screen of a Haven lists the devices of that Haven, with this iPhone first. "Remove" has
  three steps. Portal asks the user. Then iOS checks the owner. Then Portal asks Haven to
  remove the device. It works only with a connection to that Haven. On an iPhone without a
  passcode, Portal removes no device.
- iOS can refuse a check for a reason other than a missing passcode. Portal then stays locked.

## The firewall of macOS

When the firewall of macOS is on, macOS asks the user one time: "Do you want the application
havend to accept incoming network connections?" Until the user clicks "Allow", macOS holds each
connection of a device. The device then sees a Haven that does not answer. A connection from the
Mac itself to its own network address waits in the same way. The step Connection tells the user
to click "Allow". This was found with Haven Dev on 2026-12-08.

## Safety

- A device without a pairing learns nothing from Haven, also not its name.
- A pairing can only start at the Mac. A stolen device cannot add a device (decision of 2026-12-05).
- The private key of a device never leaves that device. Haven stores only public keys.
- Haven limits how often one address can try a handshake: after 10 failed tries in one minute,
  the address must wait. Haven keeps a maximum of 32 connections of devices, and a maximum of 16
  connections that did not send a first message that fits. Four of one address can
  take 10 seconds for that message, and each other one of that address gets 2 seconds.
- Portal connects only to a private address, also when a link or a Haven gives a different one.
- A message that somebody changed, sent again or sent in a different order closes the connection.
- A program in a session runs as the user of the Mac. It can do what the user can do in a
  terminal. This design does not change that.

## Tests

- The handshake and the encryption: the public test values of the Noise project.
- Pairing: a correct code, a wrong code, an old code, a second use of a code and five wrong tries.
- A connection: a paired device, a removed device and a device with a wrong key.
- The daemon: a test client connects over the network part on one Mac.
- The apps: by hand, with the approved designs next to the screen.

## Points to verify

| Point | In which step | What happens when it fails |
| --- | --- | --- |
| The daemon can keep its key in the keychain of the Mac without a question to the user after each build. | Verified in step 3 on 2026-12-07. A new build with the same signature reads the key without a question. A program without that signature cannot read it. | - |
| macOS does not show the firewall question for a release build, because that build has the signature "Developer ID". | At the first install of a release build of phase 2. | The step Connection keeps its line about the question. |
| iOS does not ask for the local network when Portal reaches Haven through a VPN. | Step 7. | The text of the question also names the VPN. |
| Bonjour shows Haven only on the home network and not on the VPN. | Step 4. | Portal asks the user for the new address. |
| The lowest iOS version for Portal. | Decided on 2026-12-27: iOS 27 and iPadOS 27, as macOS 27 for the Mac apps. | - |
| The scan of a QR code with the camera, and the question of iOS about the local network. | The first install on a real iPhone. The simulator has no camera and does not ask. | The pairing through the camera app of iOS stays possible. |

## Not in this design

- The lock of Portal for the Mac: the plan proposes phase 5.
- Portal on a different Mac with the code of 6 numbers: phase 4 since 2026-12-14. See the last
  section.
- A key of the iPhone in the Secure Enclave: a later improvement, after the review of phase 6.
- Notifications: phase 3.

## Decisions for Tim

1. **The kind of encryption.** Decided on 2026-12-07: Noise with the crypto functions of Apple. See the table above.
2. **The start of step 3.** Decided on 2026-12-07: step 3 starts now and goes directly on `main`. Tim does the real tests of each phase at the end.
3. **The Apple account for Portal on the iPhone.** Xcode has the personal account of Tim. An app from it works for 7 days. Proposal: Tim adds the account of Rood Fruit B.V. to Xcode before step 5. An app then works for one year. TestFlight is then possible too.
4. **The VPN for the test away from home.** Proposal: the WireGuard connection "VPN thuis" of this Mac. The iPhone needs it too.
5. **The font on the iPhone.** The test app had the font Inconsolata inside. It worked. Inconsolata has a free license. Proposal: Portal for iPhone has Inconsolata inside. Other fonts come in phase 4.
6. **Portal on a different Mac.** Decided on 2026-12-14: phase 4, with the code of 6 numbers of the drawing "Pair · Mac · Code". The design is the section below.

## A Mac that pairs with a code of 6 numbers

Status: proposal of 2026-12-14 for step 5 of the plan of phase 4. Tim did not approve it yet. The two parts with no screen are built on 2026-12-14 and not committed: the map with the exchange, and the exchange on the network with its limits in the background program. The section "What the build showed" has the facts of that build. Bonjour and the code of 6 numbers in the window "Add a device" of Haven are built on 2026-12-14 too and committed (e762a6d). The screens of Portal for the Mac and the keys on the Mac are built on 2026-12-14 and not committed. The part "The side of Portal for the Mac" of the section "What the build showed" has their facts.

Scope: Portal on one Mac pairs with a Haven on a different Mac. The user types a code of 6 numbers that Haven shows. After the pairing, the Mac is a device as an iPhone is: the sections "A connection after the pairing", "The addresses" and "A device that the user removes" apply with no change.

### What the drawings show

- The drawing "Add a device · Code" of Haven: the QR code and the code of 6 numbers show together. The code has two groups of three numbers. One line says when the code changes. The text is "Scan this QR code with your iPhone or iPad. On a Mac, type the 6-digit code."
- The drawing "Pair · Mac · Code" of Portal: the sheet "Add a Haven" has six boxes for the code and the buttons "Cancel" and "Pair". Its text starts with "This Mac must be on the same network as the other Mac." No drawing asks for an address.
- The drawing "Pair · Mac · Wrong code" of Portal: "That code isn't correct. Check the code in Haven and type it again."
- The drawing "Pair · Mac · Confirm" of Portal and the drawing "Add a device · Confirm" of Haven: the user confirms the Mac in Haven, as for an iPhone. Then "Pair · Mac · Done" shows.

So Haven shows the code before a Mac connects, and Portal must find the Haven by itself.

### What the code of phase 2 has and what is missing

Checked in the code of commit 906dae4.

- An iPhone gets five things from the QR code: the id and the name of the Haven, its public key, its addresses with the port and a pairing code of 32 random bytes. The handshake of a new device needs the public key and the pairing code (`SecureLink`, the pattern IKpsk1).
- A Mac that only has 6 numbers has none of these five things.
- No code looks for a Haven on the network. No code of Portal or Haven uses Bonjour.
- Haven knows the kind "mac" of a device. The list of devices needs no change.
- `NoisePrivateKey.sharedSecret(with:)` gives the X25519 result for each 32 bytes as the other key. It refuses a result of only zeros.

### How Portal finds the Haven

Bonjour, on the home network only.

- While "Add a device" has a code that works, the Haven app registers one Bonjour service: `_haven-pair._tcp` on the port of the listener of the background program. (Changed in the build: the note said the background program. See "What the build showed".) Haven Dev uses `_haven-pair-dev._tcp`. So Portal Dev finds only Haven Dev.
- The name of the service is a random text. It has no name of the Mac or of the Haven and no other data. The service goes away when the code stops.
- Portal looks for that service after the user clicks "Pair". It tries each Haven that it finds, one after the other. It takes only a private IPv4 address, as each other connection does.
- Portal looks for a maximum of 10 seconds.
- A Haven that Portal found and could not reach gets a new try each second until the 10 seconds are over. The reason, seen on two real Macs on 2026-12-15: macOS blocks each connection of Portal to the local network while its question about the local network for Portal is on the screen. The first pairing of a Mac starts that question. Bonjour found the Haven in that time, and the connection failed until the user clicked "Allow".

The reasons:

- The drawing gives the user no field for an address, and it says that the two Macs must be on the same network.
- Bonjour is the way of macOS for this. The first design of this document named it already.
- Bonjour does not work through a VPN. Bonjour sends its questions to each device of a network at one time. A VPN is a connection from one point to one other point and carries no such message. Tailscale says the same for its network (issue 11134 of the Tailscale project).

So a Mac cannot pair through a VPN. After the pairing Haven sends its addresses in `welcome`. The VPN address is one of them. Portal then reaches the Haven through the VPN as an iPhone does.

A scan of each address of the home network was the other way. It loses: it works only on a small network, and a network tool can read it as an attack.

What macOS asks the user, from the technote TN3179 of Apple:

| Side | What needs the permission "Local Network" | What the user sees |
| --- | --- | --- |
| Portal on the Mac | Each connection to an address of the local network, and each Bonjour search. This also holds with no Bonjour. | macOS asks one time for Portal. Portal needs the keys `NSLocalNetworkUsageDescription` and `NSBonjourServices` in its Info.plist. |
| Haven | The Bonjour service. A connection that comes in needs no permission, so Haven has no such question today. | macOS asks one time, at the first "Add a device" with a code for a Mac. The Haven app registers the service, so the question names Haven. Haven needs the same two keys. |

A user who answers "Don't Allow" on the Haven side can still pair an iPhone with the QR code. A Mac then cannot find that Haven. The firewall of macOS does what the section "The firewall of macOS" says.

### How a code of 6 numbers stays safe

A code of 6 numbers has one million values. A program tries one million values in a few seconds. So the code must never go over the network in a form that a program can check by itself.

The attackers:

| Attacker | What they can do | What must hold |
| --- | --- | --- |
| A person on the same network who only listens | Record each byte of the pairing | The record gives no way to check a guess of the code |
| A person on the same network who answers in place of Haven | Register a false Bonjour service, or change bytes on the way | One run gives them one guess. They cannot test more guesses later. Portal stores nothing after a wrong guess. |
| A person who guesses codes at Haven | Connect as a Mac and try codes | Each connection is one guess, and Haven permits a small number of them |

Three ways were compared.

| Way | Good | Not good |
| --- | --- | --- |
| A password-authenticated key exchange: CPace (chosen) | It is made for a short secret that a user types. Each run gives one guess and nothing to check later. The drawings stay as they are, because the code exists before the connection. It has a public specification with public test values. CryptoKit does the X25519 steps, SHA-512, the checks and the encryption. | One part is new code: the Elligator 2 map with the arithmetic modulo 2^255 - 19, about 200 lines. The specification says that this map must run in constant time. The specification is draft 21 of the research group for cryptography of the IRTF, with the consensus of that group. It is with the RFC editor and is no RFC yet. |
| A password-authenticated key exchange: SPAKE2 (RFC 9382) | It is an RFC. | It needs the addition of two points of a curve. CryptoKit has no function for that. So it needs a complete curve in our code or a library. The research group did not select it as its recommended exchange. |
| A key exchange with a short check string (as ZRTP, RFC 6189) | It needs only functions of CryptoKit. | The string comes from the exchange, so Haven cannot show it before a Mac connects. Two approved drawings must change. The protocol would be our own: it needs a commitment step, or an attacker tries keys until the two strings are equal. It has no public test values. |
| The code as the secret of the Noise handshake of phase 2 | No new code. | Not safe. A person who records or answers the first message tries the million codes against it in a few seconds. The Noise specification says that such a secret must have 256 bits of entropy. The Mac also does not know the public key of Haven, which this handshake needs. |

CPace wins because it gives the three properties of the table of attackers and keeps the approved drawings. The check string loses on the drawings and on a protocol of our own. SPAKE2 loses on the amount of new curve code. The plain secret is not safe.

No library of Apple has such an exchange in its public part: CryptoKit has none, and the Swift Crypto project has an open request for one (issue 514).

The parameters:

- The suite `CPACE-X25519-SHA512` of the draft, in the mode with an initiator and a responder. Haven sends its value first.
- The secret is the 6 numbers as text. The channel text holds "Portal and Haven", the version of `SecureLink` and the kind of connection. So a change of the version on the way makes the exchange fail.
- The session id is 16 random bytes of Portal and 16 random bytes of Haven. So an old record cannot be sent again, and no work on guesses is possible before the run.
- Each side names its role as its public data of the exchange: "Haven" and "Mac". So a proof of one side is never a proof of the other side.
- Each side proves that it has the key, with the check that the draft proposes. The check is HMAC with SHA-512 over the message that the side sent, which gives 64 bytes. Portal proves it first.
- The key of the exchange never leaves this code. HKDF with SHA-256 makes two keys from it, with the session id as its salt and one name for each key: one for the data of the Haven and one as the pairing code.
- The data of the Haven is JSON, encrypted with ChaCha20-Poly1305. Its key encrypts this one message only. The session id is a part of its check.

### The exchange

It uses the port of the listener. The first message has the version byte of `SecureLink` and the new kind 3, "a Mac with a code".

1. Portal sends the version, the kind and its 16 random bytes.
2. Haven sends its 16 random bytes and its value of the exchange. It answers only while a code works. Its answer has no name and no key of the Haven.
3. Portal sends its value of the exchange and its proof.
4. Haven checks the proof. A wrong proof counts as a wrong try, and Haven closes the connection with no answer.
5. Haven sends its proof and the data of the Haven, encrypted with the key of the exchange: the id, the name, the public key, the addresses and the port.
6. Portal checks the proof and opens the data. Now it has what a QR code gives an iPhone. The pairing code is the second key of the exchange, 32 bytes.
7. Portal closes this connection and starts the pairing of phase 2 on a new connection, with that pairing code. Each later step is the step of the section "Pairing": the `hello` with the name of the Mac and the kind "mac", the step "Confirm" in Haven and `welcome`.

So the new part ends before the handshake of phase 2 starts, and the code of phase 2 for a new device has no change.

Each message has its length before it, as each message of `SecureLink`. The first message has 18 bytes, the second one 48 and the third one 96. The last message has the 64 bytes of the proof and the encrypted data. Haven reads the length first. It closes a first message that has not 98 or 18 bytes and a third message that has not 96 bytes, before the rest arrives.

### The limits

- The code of 6 numbers lives as long as the QR code next to it: 5 minutes. Haven shows a new code two times by itself, as now.
- After five wrong tries with the code of 6 numbers, this code and the QR code next to it stop at once. A message with a wrong QR code is no wrong try: nobody can guess its 32 random bytes, and each program on the network could stop the pairing that way. A device that waits for the click of the user stays when the code stops. Haven then shows its text of today: "A device tried a wrong code five times. For your safety, Haven stopped showing codes."
- So a person on the home network gets a maximum of 15 guesses while "Add a device" is open. That is 15 in one million, or about 1 in 66000.
- A code is for one Mac. After one exchange that passed, Haven refuses each new exchange for that code. The pairing code from the exchange works for one connection and for 60 seconds.
- Haven does one exchange at a time. An exchange that takes more than 10 seconds closes.
- A third message that Haven cannot accept is one wrong try: a wrong proof, a wrong form or a value of the exchange that proves nothing. An exchange that stops before its third message is no wrong try, because nobody made a guess.
- A new code stops an exchange that started with the code before it. That exchange is no wrong try of the new code.
- The limit for an address stays: 10 connections with no result in one minute. An exchange that passed is a result. An exchange that stopped halfway or that got no answer is none.
- A program on the network can keep the one exchange open for 10 seconds, again and again. A Mac then cannot pair in that time. The program learns nothing from it. The limit for an address does not stop this: only 6 such tries fit in one minute. This is a known limit.
- After a wrong code, Portal shows the text of the drawing "Pair · Mac · Wrong code" and keeps nothing. Portal shows the same text when Haven closed for a different reason, for example an old code. Haven tells a device no reason.
- A false Haven costs the real Haven no try. After three wrong codes in a row, Portal stops and the user must open the sheet again. So a false Haven cannot collect guesses without end. Each Haven that got the third message counts as one of the three, also when the connection breaks after it: that message tells the other side if its own code is the same. Portal stops its search at once after the third. A Mac can have more addresses, for example on Wi-Fi and on a cable. After a wrong code, Portal tries no other address of the same Bonjour service, so one typing error counts one time.
- The user confirms the Mac in Haven, in the step "Confirm" of today: the name of the Mac shows there. Until the click, the Mac gets no answer to its `hello` and no data.

### The messages and the older versions

- The version byte of `SecureLink` stays 1. The kind 3 is new. A Haven of before this design takes only a first message of 98 bytes with the kind 1 or 2. It closes each other first message with no answer.
- A Portal of this design never reaches such a Haven: an older Haven registers no Bonjour service.
- The version of the messages stays 4. No field of `hello` is new. A Mac sends the `hello` of a device with the kind "mac", which exists.
- The answer to `start pairing` gets one optional field, `macCode`: the code of 6 numbers. Only the Haven app on the Mac with Haven gets that answer. An older background program sends no such field, and the app then shows only the QR code.
- The background program stores for a Mac what it stores for an iPhone: the id, the name, the kind, the public key, the date of the pairing and the time of the last connection.
- Haven keeps the code of 6 numbers and each key of the exchange only in memory.

### The keys on the Mac

- Portal for the Mac keeps two keys for each Haven in the keychain of the user: its own private key and the public key of that Haven. Each Haven has one item. This is the way of the background program of Haven for its own key: macOS gives the item only to a program with the same identifier and the same signature.
- macOS has two kinds of keychain (technote TN3137 of Apple). The kind of the iPhone needs entitlements with a signing profile, and Portal for the Mac has none today. So on the Mac the item is in the keychain file of the user, which is the standard of macOS. A backup of the Mac can hold that file. On the iPhone the keys are in no backup.
- The name and the addresses of each Haven go in the settings of the app, as on the iPhone.
- Changed in the build: a build with no signature uses the keychain too. Such a build is only a check that the code compiles, and nobody runs it. A test of the pairing uses the signed dev build.

The code that moves from the iPhone app to the code that the two apps share:

- `PairedHaven` and the stored list of Havens.
- `HavenKeys`, with the part for the Mac.
- The steps of a pairing and their failures, and the run of a pairing with an invitation.
- One connection for each Haven, with a new try after a wait. The iPhone waits 30 seconds. Changed in the build: the Mac waits 2 seconds, because the drawings of the Mac say "Trying again every 2 seconds" for a Haven on a different Mac too.

Portal for the Mac then has the Haven on the same Mac through the local socket, and each paired Haven through the network.

### What is different from the drawings

The four drawings of the pairing and the drawing of Haven need no change. These states have no drawing yet. Each one needs a drawing and the approval of Tim, and each text needs the check with the seven rules.

1. Portal finds no Haven in 10 seconds. The cause can be a different network, a closed "Add a device" or a Haven of an older version.
2. The user did not allow the local network for Portal on the Mac. Portal then cannot connect to a Haven on a different Mac at all.
3. The user did not allow the local network for Haven. Haven then shows this next to the code of 6 numbers, because a Mac cannot find it.
4. The two texts that macOS shows in its question about the local network, one for Portal for the Mac and one for Haven.
5. The Mac got three wrong codes in a row and Portal stopped.

### Tests

Package tests:

- The map and the exchange against the public test values of the draft: the generator, the two values, the key and the points that must give an error.
- A correct code: the two sides have the same pairing code, and Portal has the data of the Haven.
- A wrong code: Haven gives no answer and counts one wrong try. Portal has no data of the Haven.
- The person who only listens: each byte before the proof of Portal is the same kind of random data for each code. The data of the Haven is not readable without the key.
- The person who answers in place of Haven: Portal refuses a false proof and stores nothing. A record of an earlier run does not work again.
- The person who guesses: five wrong tries stop the code. An exchange after one that passed gets no answer. An old code gets no answer.
- The pairing code from the exchange works one time and not after 60 seconds.
- A change of the version or of the kind on the way makes the exchange fail.
- A Haven of before this design closes the new first message with no answer.
- The background program: a test client pairs as a Mac over the network part on one Mac, from the code to `welcome`.

Only two real Macs can show:

- That Portal finds the Haven with Bonjour on one Wi-Fi network, and what happens on a network that blocks Bonjour between its devices.
- The two questions of macOS about the local network, and that the question for the Bonjour service names Haven.
- The firewall question on the Mac with Haven.
- That a new build of Portal with the same signature reads its keys with no question.
- A Mac that an employer manages: its rules can block the local network or the connection.
- The use through the VPN after the pairing.

### Points to verify

| Point | What happens when it fails | State |
| --- | --- | --- |
| The X25519 function of CryptoKit passes each test value of the draft, also the values with the highest bit set. | The exchange needs its own X25519 code, or the design changes. | Checked on 2026-12-14: it passes. See "What the build showed". |
| The Elligator 2 map in Swift runs in constant time. | A person outside the project checks it in the review of phase 6. Until then the short life of a code and the five tries limit the risk. | Written for it and not measured. See "What the build showed". |
| The background program can register a Bonjour service from its own process, and macOS names Haven in its question. | The Haven app registers the service while "Add a device" is open. | Decided on 2026-12-14 with no test: the Haven app registers. Only the program that registers gets the refusal of macOS, and the window must show it. macOS names the app in its question, because the app is the program that asks. Not seen on a screen yet. |
| CPace becomes an RFC with no change to the suite. | The test values of the final text show a change. | Not checked. The tests hold the values of draft 21. |

### What the build showed

The two parts with no screen are built on 2026-12-14: `HavenNoise/Field25519.swift` and `HavenNoise/CPace.swift`, `HavenWire/CodePairing.swift`, `HavenClient/CodePairingRoute.swift`, and the limits in `HavenDaemon` (`Pairing`, `DeviceAccess` and `LinkServer`).

- The X25519 function of CryptoKit gives each value of appendix B.1 of the draft: the two values of the exchange and the shared point. For the seven points of low order of appendix B.1.10 it gives an error and no result of only zeros. That is the same for the exchange: the side stops. For the five values with the highest bit set it gives the results of the draft.
- The map follows the formula of appendix A.5 of the draft: one inverse and one power for the check of a square. It is not the longer form of appendix G.2.1 of RFC 9380. It gives the points of the seven test values of appendix J.4 of RFC 9380 and the start point of appendix B.1.1 of the draft.
- The exchange gives the two values and the key of appendix B.1 of the draft, with the secret numbers of the draft.
- For the constant time of the map: a number of the field has five parts of 51 bits. No function has a branch or an index that depends on a value. A choice between two numbers is a mask. Each loop has a fixed number of turns. The two powers have fixed exponents, and only the bits of those exponents choose the steps.
- Not proven for the constant time: nobody measured the code, and the compiler can change it. The code does not turn on the data independent timing of the processor. Swift gives no way to wipe a secret from the memory after its use. The hash of the code and the X25519 steps are the functions of CryptoKit.
- A Mac that typed a wrong code gets a close with no answer after its third message. It cannot tell this from a Haven that shows no code.
- Portal has one function for the exchange: it takes an address, a port and the code, and it gives what a QR code gives. It has three failures: no Mac answered, the Mac closed with no answer, and the Mac that answered does not have the code.
- Not built in these two parts: the stop of Portal after three wrong codes in a row. It belongs to the sheet "Add a Haven".

Bonjour and the code of 6 numbers in Haven are built on 2026-12-14: `HavenClient/PairingService.swift` (the service, its states and the search of Portal) and `HavenClient/BonjourDirectory.swift` (the functions of `dns_sd`), with the window "Add a device" of Haven.

- The Haven app registers the service, not the background program. Technote TN3179 says that each Bonjour operation needs local network access, also a registration. It also says that a launchd agent, which the background program is, gets no automatic access. With no access, only the program that registers gets the error "policy denied" (`kDNSServiceErr_PolicyDenied`). The window must know that error for the state "No local network access", so the app registers. The window is open while a code works, so the app runs in that time.
- No general function of macOS tells if a program has local network access (TN3179, "Check for local network access"). The error of a Bonjour operation is the sign that the technote names. So Haven shows the warning only after macOS refused the service.
- macOS can refuse the first service at once, while its question is still on the screen, and it gives no news when the user answers the question or changes the setting later (TN3179). So the window tries again each 5 seconds while macOS refuses, and each time the app comes to the front. The warning stays during a new try until macOS answers, so it does not show on and off.
- The search of Portal tries each Haven that it finds, one at a time. A Haven that refuses the code gets 1 second for a second Haven to show up. Then Portal tells the user that the code is wrong. So a wrong code gives its answer fast, and a correct code still works when two Havens show a code.
- Xcode takes `NSBonjourServices` from no build setting, because the value is a list. So Haven has the new file `Config/Haven-Info.plist`, and Portal for the Mac has `Config/PortalMac-Info.plist` in place of the file of the iPhone. Each one lists `$(PAIRING_SERVICE_TYPE)`: `_haven-pair._tcp`, or `_haven-pair-dev._tcp` for a debug build. The iPhone app keeps its text and lists no service.
- Haven shows the code of 6 numbers only from a background program that gives it. An older background program gives none, and the window then shows only the QR code, as before.

The side of Portal for the Mac is built on 2026-12-14: the shared model, the sheet "Add a Haven", the screen "Havens" and the lists with more Havens.

- The shared model. `HavenClient/PairedHaven.swift` has `PairedHaven`, its stored list (`PairedHavenStore`, the setting `pairedHavens` with the same fields as before) and `CodeTries`. `PortalShared/HavenKeys.swift` has the keys, with the same keychain service and account as before. `PortalShared/PairedHavens.swift` has the pairing and one connection for each paired Haven. Portal for the iPhone uses it through `PhoneModel`, with the same names of the settings. So an update of the iPhone app keeps its Havens and its keys.
- On the Mac a key item has no setting for the access of the iPhone kind. The keychain of the user took the item, and a new build of the same signature read it with no question.
- `Portal/MacModel.swift` has the Havens of the Mac: the Haven on this Mac through the local socket, then each paired Haven in the order of the pairing. A paired Haven with the id of the Haven on this Mac shows one time. Each Haven keeps its own chosen session. The window shows the session of one Haven. The arrow keys go through the rows of each Haven (`SidebarRows` in `HavenClient`).
- The terminal of a session uses the route of its Haven: the local socket or the network.
- The sheet "Add a Haven" builds the seven drawn states. After the exchange, the pairing of a new device runs as on the iPhone. A result with no drawing of its own closes the sheet and shows "That didn't work" with a text that Portal has already: the reason of Haven when the user refused the Mac, or else "Something went wrong while pairing. Try again." Three wrong codes in one open sheet stop the pairing. A search that found no Haven neither counts nor starts the count again.
- The notification of Portal for the Mac covers each Haven, with one rule desk for each Haven. A notification of a paired Haven has the key of that Haven in its name and in its data. A notification of this Mac keeps its name of before.
- The text size of the terminals is one setting of this Mac. A Haven whose session the window shows again takes the size that a different Haven stored in the meantime.
- Not built yet: the screen Overview, the search and the groups (step 6 and step 7 of the plan). The menu bar panel shows only the Haven on this Mac: it has no drawing for more Havens.

### Sources

- CPace: `draft-irtf-cfrg-cpace-21` of the IRTF, "CPace, a balanced composable PAKE". Sections 5, 8.2, 10.3, 10.4 and 10.10. The test values are in appendix B.1.
- SPAKE2: RFC 9382.
- The Elligator 2 map: RFC 9380, sections 6.7.1, 8.5 and 10.3.
- The check string and its commitment: RFC 6189 (ZRTP), section 4.4.1.1.
- The secret of a Noise handshake: revision 34 of the Noise specification, section 14.
- The local network on macOS: technote TN3179 of Apple, "Understanding local network privacy".
- The two kinds of keychain on macOS: technote TN3137 of Apple, "On Mac keychain APIs and implementations".
- No exchange of this kind in the libraries of Apple: issue 514 of the Swift Crypto project.
- No multicast through Tailscale: issue 11134 of the Tailscale project.

## The rule for versions

Status: approved by Tim on 2026-12-19, for step 1 of the plan of phase 6. The part "The background program after an update" and the tests are built. The part "When a number must change" has no code: it applies at the first change of a number.

### Why a rule is necessary

- After a release, the parts of Portal and Haven get a new version at different moments. Haven updates through its own update check. Portal for the iPhone updates through the App Store, after a review of Apple.
- A session runs in a process of its own, the keeper. A session can run for days. Its keeper keeps the code of the release that started it, also after an update of Haven.
- So two programs of different releases must work together. The table shows each pair.

| Pair | The side that can be older | For how long |
| --- | --- | --- |
| Portal on a device and Haven | Each of the two | Until the user updated the two |
| The Haven app and the background program of Haven | The background program | Some seconds: the app starts it again |
| A keeper and each program that talks to it: the background program, Portal and the `haven` tool | The keeper | Until its session ends |

### The three version numbers

- `SecureLink.version` is 1. It is the first byte of a connection on the network.
- `LinkProtocol.version` is 4. It is the version of the messages between a client and the background program. `hello` and `open session` have it.
- `WireProtocol.version` is 1. It is the version of the messages between a keeper and its clients. Portal also uses these messages: after `session opened`, the background program passes each byte on.
- Two sides with a different number refuse each other. So a new number stops each Portal and each session of an older release.
- The rule: the three numbers stay. A change of a number needs a decision of Tim.

### How a message gets a new part

1. A new part of a message is an optional field. A program that does not know the field ignores it. A program that gets no such field does what it did before the field.
2. A new message type goes only to a side that knows it. A program closes the connection when it gets a type that it does not know. So a client says in `hello` which new messages it follows, as `followsTemplates` does. A client sends a new request only to a Haven that showed that it knows the request, as the field `groups` of a project does. A keeper does the same for a window: its `welcome` has `clearsTheScreen`, and a window sends `clear screen` only to such a keeper (see "The clear key of a window" in `docs/keeper-design.md`).
3. A new value of a choice needs a rule for an older program. An example is `ColorsAndFont`: it reads a value that it does not know as "from Haven". A choice with no such rule gets no new value. It gets a new optional field.
4. A field never changes its name, its type or its meaning. A field that is not necessary anymore stays in the message.
5. A message type never changes its number. The number of a type that is gone is not used again.

An example is "Keep this Mac awake" of version 0.4.0. The message `awake changed` (222) goes only to a client with `followsAwake` in its `hello`. The settings still have the old switch `keepsMacAwake` next to the new field `awakeTime`, so an older app or an older background program reads the correct value. An older client can only send that switch. "On" then keeps the choice "Always".

### When a number must change

This part has no code yet.

- The messages with the background program (`LinkProtocol.version` and `SecureLink.version`): the Haven of the release that changes a number accepts the new number and the number before it. It accepts the older number for 90 days after that release. A later release removes the older number.
- Haven gets its release first. Portal with the new number follows when the review of Apple is done. A Portal with the new number shows the existing text for an older Haven: "Haven on the Mac and this app use different versions (4 and 5). Update both to the latest version."
- The messages with a keeper (`WireProtocol.version`): a keeper cannot update, so a time limit does not help. Each program that talks to a keeper keeps the older number for a session that started before the update. That code goes away when no such session can exist anymore.

### The background program after an update

- The Haven app has the background program (`havend`) in its bundle. After an update, the `havend` of before the update still runs. Before this change, the app started it again only in three cases: `havend` refused the app, told nothing about Portal on this Mac or made no notes for the devices.
- `havend` now tells its build in `welcome`, in the new optional field `build`. Only a client on the Mac with Haven gets the field. A device gets the same `welcome` as before.
- The build is the UUID that the linker writes into the program file (the load command `LC_UUID`). The linker makes it from the content of the program. So the same code gives the same build, and a change of the code gives a new one. The version of the app cannot do this: the version and the build number are the same for each build of today.
- `havend` reads its build from its own code in memory, not from its file. An update can replace the file while the program still runs.
- The Haven app reads the build of the `havend` file in its own bundle. A file for more than one kind of processor has one build for each kind, and each of them fits.
- The app starts `havend` again through launchd when the build that runs is not in that list, or when `havend` tells no build. It does this one time for each run of the app, so no loop is possible.
- macOS reads the settings of the launchd job, such as its priority, only at the registration. A plain new start of `havend` keeps the old settings until the next login. So when the file of the job in the bundle differs from the file that the app registered last, the app registers the job again in place of the plain new start (Tim, 2026-12-22). The app keeps the registered file in its settings. macOS can then show its notification about items that run in the background.
- Each session continues, because a session lives in its keeper. A session of before the new registration keeps its old priority until its end.
- A known effect: a second copy of the Haven app with a different build starts the `havend` of the first copy again one time. The sessions continue.

### Tests

- `StoredMessageTests`: the three version numbers, and the stored bytes of the messages of the start of a connection as the build of December 2026 sends them. These are `hello`, `welcome`, `refused`, `open session` and `session opened` of the background program, and `hello`, `welcome` and `refused` of a keeper. Each one must still read the same and must still have the same bytes.
- `StoredMessageTests` also reads a message with a part that this build does not know, and a `welcome` with no build.
- `StoredMessageTests` reads the `welcome` of a keeper of before `clear screen`: it does not say that the keeper clears. `ClearScreenTests` shows that a window sends such a keeper no `clear screen`.
- `ProgramBuildTests`: the build in a program file is the build of that program when it runs. A file that is no program has no build. The decision for a new start has its five cases.
- `DaemonBuildTests`: the real `havend` tells a client on the Mac the build of its file. A paired device gets no build. A file for more than one kind of processor gives the build of its part.

### Not in this rule

- The way that Haven and Portal connect on the same Mac. A change of it needs a higher `OldestPortalBuild` and `OldestHavenBuild`: see "An app that is too old for the other one" in `haven-design.md`.
- The state file of Haven has a version of its own. A newer Haven reads the file of an older Haven. An older Haven does not read the file of a newer Haven. So a return to an older release is not possible with the same state file.
- The stored bytes cover the start of a connection. The messages after the start have no stored bytes yet. Some of them have a test for the names in their JSON in `LinkFrameTests`.

### Points to verify

- That a session continues through an update by the update check of the release. Step 4 of the plan of phase 6 tests it.
- That an older Portal from the App Store works with a newer Haven. This needs two real releases.

## A file for a session

Status: released in 0.0.9. The folder for each session and the setting "Remove files" are built on
2026-12-22 and not released. Portal for the Mac and Portal for the iPhone use it.

### Why it is necessary

The user pastes an image or drops a file in a session. A program such as Claude Code gets the path
of the file and reads it. For a session of a Haven on a different Mac, the path on the device with
Portal means nothing. So Portal sends the file to that Haven. Haven writes it to a folder on its Mac
and gives the path there. Portal pastes that path.

For a session on the same Mac, the path of a file is correct, and Portal pastes it. An image of the
clipboard has no path. So Portal also sends such an image to the Haven on the same Mac. Then each
image of a session is in the folder of that session.

### The messages

No version number changes.

- `welcome` has the new optional field `takesFiles`. It is true from a Haven that knows the message
  `store file`. A Haven of before it closes the connection at that message type. So Portal sends a
  file only to a Haven with this field. For an older Haven, Portal shows "This Haven can't take
  images or files yet. Update Haven on the Mac where this session runs."
- The new request `store file` has the type 165. It carries one piece of a file:

| Field | What it is |
| --- | --- |
| `request` | The number of the request, as in each other request |
| `file` | The id of the file, a UUID. It is the same for each piece of one file. |
| `name` | The name of the file on the device with Portal |
| `bytes` | The bytes of the piece, as base64 text. A maximum of 256 KB before the base64. |
| `isLast` | True for the last piece. An empty file has one empty piece. |
| `isStopped` | Optional. True when Portal stops before the last piece. Haven then removes what it has of the file. |
| `session` | Optional, new after 0.0.9. The session that gets the file. Haven reads it from the first piece. |

- Haven answers each piece with `done`. The `done` of the last piece has the new optional field
  `path`: the path of the file on the Mac with Haven.
- Portal sends the next piece after the `done` of the piece before it. So other requests go between
  the pieces, and a slow connection does not fill up.
- Haven refuses a file for a session that does not run: "This session no longer exists."
- After `failed`, Haven has nothing of the file anymore. Portal sends no more pieces of it.
- Each piece of one file goes through the same connection. When that connection is lost, the send
  stops. The rest of the file must not start a new file on the next connection.
- A session has the new optional field `filesFolder`: the path of its folder on the Mac with Haven.
  The field is there only while the folder has a file. Portal for the Mac shows "Show files in
  Finder" in the menu of such a session on the same Mac.
- The settings of Haven have the new optional field `removesFiles`, see "When the files go". Only an
  app on the Mac with Haven can change it. An older app sends no value, and Haven keeps its own.

### The folder on the Mac with Haven

- Each session has a folder of its own: `~/.haven/files/<session id>/`. Haven Dev uses
  `~/.haven-dev/files`. A Haven with a home of its own, as in a test, uses `files` in that home.
  Before, all files were in the temporary folder of the user. macOS empties that folder at a restart
  of the Mac.
- A session that continues an ended session uses the folder of the first session, because the
  conversation has the paths of the files in its text. The stored session has the id of that first
  session in the field `firstSession`.
- Portal 0.0.9 and older do not tell the session of a file. Such a file goes to `files/other`.
- The folders have the permissions 0700 and each file has 0600. So only the user can open them.
- The name of a file is the last part of the given name with 8 random characters before the
  extension, such as `image-1a2b3c4d.png`. Haven removes each "/" with the text before it, the dots
  at the start, the control characters and the characters that change the direction of a text. It
  cuts a long name after 100 bytes. A name with nothing left becomes `file`.
- A file that is not complete has a hidden name that ends with `.part`. It gets its real name with
  the last piece. The part goes away after an error, after a piece with `isStopped` and when the
  connection closes. Haven also removes each part at its start.
- Haven removes only what it made: the folders with the id of a session, and `other`. It leaves each
  other file, folder or link in `files` as it is.

### When the files go

- The files of a session stay while the session runs. Haven cannot know when a program in the
  session is done with a file.
- After the end of the session, they stay for the time of the setting "Remove files" of Haven: right
  away, after 1, 4, 8 or 12 hours, after 1, 3, 7, 14 or 30 days, or never. The standard is 7 days
  (Tim, 2026-12-22). Haven then removes the complete folder.
- Haven forgets most sessions at their end. So the folder itself has the time of the end: the date of
  the hidden file `.ended`. Haven writes it when it finds a folder of a session that does not run. It
  removes the file when the session runs again, for example after "Continue session".
- `havend` looks at the folders at its start, each 10 seconds and after a change of the settings. It
  never removes a folder at the same look that writes `.ended`. So "Right away" takes between 10 and
  20 seconds, and a session that Haven loses for a moment keeps its files.
- A new choice also applies to the folders of the sessions that ended before it.
- For a file in `other`, the time starts at its arrival. It stays for 24 hours or longer, also with
  "Right away", because its session can still run.
- A value of `removesFiles` that Haven does not know counts as "never".

### The limits

- A file has a maximum of 50 MB: 50,000,000 bytes, as macOS counts them. Portal checks this before
  the first piece, and Haven counts the bytes too.
- One connection can have 4 files on their way at the same time. Portal sends one file at a time for
  a terminal.
- There is no limit for all files together. Haven tells the user when the disk is full.

### Safety

- Only a client that can start a session can send a file: a paired device, or an app of the same
  user on the Mac with Haven. The request comes after `hello`, as each other request of Portal.
- A device cannot choose the folder and cannot replace a file. It can fill the disk. A paired device
  can already do that with a command in a session.
- The log of Haven gets no name, no path and no byte of a file. For a file that was not stored, it
  gets only the reason of macOS, such as "No space left on device".

### The code

- `HavenWire`: `StoreFile`, and the new fields of `LinkWelcome` and `LinkDone`.
- `HavenDaemon`: `ReceivedFiles` has the folder and its rules, and `ReceivedFileName` makes the
  names.
- `HavenClient`: `HavenConnection.send` sends files from memory or from the disk. `OutgoingFile` has
  the checks and the texts, and `ShellWord` makes the escape of a path for the shell.
- `HavenClient`, for the iPhone: `ProvidedFile` chooses what goes of an item that iOS gives, and
  `ImageFormat` makes a JPEG of a photo that a program cannot read, such as HEIC.
- `PortalShared`: `FileSender` sends the files for one session and tells the text of the note.
  `SendingNote` is that note.
- `PortalPhone`: `AddImage.swift` has the menu, the three pickers of iOS and the load of an item.

### Tests

- `ReceivedFilesTests`: the names, the permissions, the parts, the limits, the folder of each session,
  each time of the setting and the log.
- `SessionFilesTests`: the folder in the messages to the clients, the removal after the end of a real
  session and at a new start of `havend`, and who can change the setting.
- `SentFileTests`: the complete way through the real `havend`, also over the encrypted connection of
  a device. A program in a session opens the file by the path. An older Haven gets no message.
- `OutgoingFileTests` and `ShellWordTests`: the pieces, the checks, the texts and the escape.
- `ProvidedFileTests` and `ImageFormatTests`: the choice of the type, the names and the JPEG of a
  HEIC photo.
- `StoredMessageTests`: the bytes of a piece and of its answer, and a `welcome` with no
  `takesFiles`.

### Not verified

- Two real Macs with a slow connection between them.
- The camera and a drop on a real iPhone. The simulator has no camera.
- The drop of an image on a session on the same Mac. It uses the same code as the paste.

## A file of a session

Status: released in 0.0.9. Portal for the iPhone and Portal for the Mac use it. The
screens and the rules for the user are in "A file in the text of a session" in `docs/haven-design.md`.

### Why it is necessary

A program in a session shows the path of a file, such as "Update(app/Services/PaymentService.php)".
The user wants to see that file. On a different device the path means nothing. So Portal asks Haven
for the bytes. A path with no "/" at its start is of the folder that the program uses. Only the Mac
with Haven knows that folder, so Portal on the same Mac also asks Haven for the complete path.

### The messages

No version number changes.

- `welcome` has the new optional field `givesFiles`. It is true from a Haven that knows the message
  `read file`. A Haven of before it closes the connection at that message type. So Portal asks only a
  Haven with this field. For an older Haven, Portal shows "This Haven can't open files yet. Update
  Haven on the Mac where this session runs."
- The new request `read file` has the type 166. It asks for one piece of a file:

| Field | What it is |
| --- | --- |
| `request` | The number of the request, as in each other request |
| `session` | The session with the path |
| `path` | The path as the terminal shows it: "/...", "~/..." or a path from the folder of the session |
| `offset` | The number of bytes before the piece |
| `version` | Optional. The version that the first piece gave. The request for the first piece has none. |
| `onlyPath` | Optional. True from Portal on the Mac with Haven, which opens the file itself. The answer then has no bytes. It also comes for a folder and for a file of each size. |

- The new answer `file piece` has the type 216:

| Field | What it is |
| --- | --- |
| `request` | The number of the request |
| `name` | The last part of the path |
| `size` | The number of bytes of the complete file |
| `version` | A text that changes with each change of the file. Portal gives it back and does not read it. |
| `bytes` | The bytes of the piece, as base64 text. A maximum of 256 KB before the base64. |
| `isLast` | True for the last piece. An empty file has one empty piece. |
| `path` | Only in the first piece: the complete path on the Mac with Haven |

- A problem gives `failed` with a text for the user.
- Portal asks for the next piece after the piece before it. So other requests go between the pieces.
- Haven keeps nothing of a file between two requests. It opens the file again for each piece. So
  Portal can stop at each moment, and Haven has nothing to clean up when a client goes away.
- **A file that changes.** The version is the number of the file on its disk, its size and the time of
  its last change. Haven compares the version before and after each read. When it is different, the
  user gets "This file changed while it was opening. Try again." So Portal never shows a mix of two
  versions. A large log that gets a new line all the time can give this text each time.

### How Haven finds the file

- "~/" is the home folder of the user on the Mac with Haven.
- For a path from a folder, Haven tries three folders and takes the first one that has the file:
  1. the folder of the program that reads the keyboard now, such as Claude Code in a shell,
  2. the folder of the program of the session, such as the shell after `cd`,
  3. the folder in which the session started.
- An ended session has only the third one.
- Haven follows a link on the disk to its file. After that, it gives only a regular file: no folder,
  no pipe and no device. The check comes before the open and again after it.

### The read does not stop Haven

- A read can wait for a long time: on a network disk, for a file that is only in iCloud, or while
  macOS asks the user for a permission. So each read runs on a thread of its own (`FileReader`). The
  loop of Haven only gets the answer.
- After 60 seconds, Portal gets "This file takes too long to open. Try again in a moment." The read
  continues, so iCloud can still get the file for the next try.
- One client can have 4 reads at the same time and the complete Haven 16. macOS cannot stop a read of
  a disk that does not answer. Such a read keeps its place until the disk answers.
- The answer for a client that is gone goes nowhere.

### The limits

- A file has a maximum of 50 MB: 50,000,000 bytes. Haven checks this for each piece, and Portal checks
  the pieces too. There is no limit for `onlyPath`.

### Safety

- Only a client that can start a session can ask: a paired device, or an app of the same user on the
  Mac with Haven. Such a client can already read each file with a command in a session. So the request
  gives no new access.
- The log of Haven gets no name, no path and no byte of a file.
- Portal makes a safe name for its copy: a "/" and a control character go away.

### The privacy question of macOS

- macOS protects some folders, such as Desktop, Documents, Downloads, iCloud Drive and an external
  disk. A program needs the permission of the user for each of them. Haven has all of them when the
  user turned on "Open all files on this Mac" (Full Disk Access) in the setup of Haven.
- Without that, macOS shows its question on the Mac with Haven at the first read in such a folder, and
  not on the device with Portal. The read waits for the answer. After 60 seconds Portal shows that the
  file takes too long. When the user clicked "Allow" on the Mac, the next try works.
- After "Don't Allow", macOS does not ask again. Portal then shows "Haven isn't allowed to open this
  file." The user can change this in System Settings on the Mac.
- A program in a session has the same rule, because it runs below Haven.

### The code

- `HavenWire`: `ReadFile` and `LinkFilePiece`, and the new field of `LinkWelcome`.
- `HavenDaemon`: `GivenFile` finds the file and reads one piece. `ProgramFolder` tells the folder of a
  program. `FileReader` has the threads, the limits and the time.
- `HavenClient`: `HavenConnection.open` gets a file and `HavenConnection.fullPath` gets a path.
  `OpenedFiles` has the folder of the copies.

### Tests

- `GivenFileTests`: each form of a path, the kinds of files, the pieces, a file that changes, and the
  complete way through the real `havend`, also over the encrypted connection of a device.
- `FileReaderTests`: a slow read, the time, the limits and a client that is gone.
- `OpenedFilesTests`: the pieces that do not fit, the names and the removal.
- `StoredMessageTests`: the bytes of the request and of its answer, and a `welcome` with no
  `givesFiles`. `SentFileTests`: an older Haven gets no request.

### Not verified

- A file that is only in iCloud, a file on a network disk, and the question of macOS for a protected
  folder. The tests use a read that waits in their place.
- Two real Macs with a slow connection between them.

## The haven tool and a Haven on a different Mac

Built on 2026-12-23 for version 0.3.0.

### Why Portal passes the connection on

The keys of a paired Haven are in the keychain item of Portal, and macOS gives that item only to Portal.
So the `haven` tool cannot open such a connection itself. A pairing of its own for the tool would be one
more device in the list of each Haven. So Portal for the Mac opens the connection for the tool. Portal
must be open, and it must be able to reach that Haven.

### The door of Portal

Portal for the Mac offers the door `portal` to `havend` while it runs (`PortalServer`). `havend` passes each
connection of the `haven` tool on, and macOS checks the programs. See "How a program on the Mac connects"
in `haven-design.md`. Each request is a connection of its own, with no greeting. The messages have the
frame and the types of the daemon messages.

| From | Message | Content |
| --- | --- | --- |
| tool | `havens request` | Portal answers `havens`: the id, the name and the state of each Haven on a different Mac. |
| tool | `open haven` | The id of a Haven. Portal answers `haven opened`, or `refused` with a reason. |
| tool | `portal settings request` | Portal answers `portal settings`. |
| tool | `change portal settings` | Only the settings that change. Portal answers `done`, or `failed` with a reason. |

After `haven opened`, Portal passes each byte on in the two directions. So the tool uses the same
messages as on the Mac of that Haven, for a control connection and for a session. The route is
`HavenRoute.throughPortal`. For that Haven, the tool is a paired device: this Mac. So it can do what a
device can do. It cannot start a pairing there.

A change of the setting "Lock Portal" asks for Touch ID or the password first, as the switch in the
settings window does. Without a yes, the tool gets a reason and nothing changes.

### A locked Portal

Since version 0.6.2, the tool reaches no other Mac while Portal is locked. Portal then answers `havens
request` and `open haven` with `refused` and the reason. At the moment of the lock, Portal ends each
open connection of the tool to another Mac, also one that it is opening. The sessions on those Macs go
on. The Haven on this Mac does not need Portal, so nothing changes for it.

The switch "Let the haven command reach other Macs while locked" in the settings of Portal allows it
again. It is off at the start, and it shows only while the lock is on. Turning it on asks for Touch ID
or the password. The tool cannot read or change this switch.

This choice, and the choice to turn the lock off, only count with a proof in the keychain (`LockProofs`).
The proof uses the private key of Portal for each paired Haven, which only Portal can read. Without a
correct proof at the start, the lock is on and this switch is off. So a value of a version before 0.6.2
does not count: a user who had turned the lock off turns it off one more time. A Mac without a paired
Haven has no key for a proof. There, the first pairing with another Mac turns the lock on again.

### Tests

- `PortalServerTests`: the list, the settings, the commands and the tools of the MCP server on a Haven
  through the socket, a Haven that cannot be reached, a client that Portal refuses, and a locked Portal.
- By hand on 2026-12-23, with Portal Dev and a second test Haven on this Mac: list, start, read, type,
  attach and end, and the same from Claude Code.

### Not verified

- A real second Mac.
- The question of macOS for a change of the lock through the tool.

## Share a session with a different person

Since version 0.7.0, the user can let a different person look at one session. That person has their own
Portal, on a Mac, an iPhone or an iPad. The plan and the reasons are in the notes of the project.

### The rules

- A person gets only the sessions that the user shares: the name, the screen of this moment and what
  comes after it. A person does not get the folder, the command, the state, a file, a template or a
  setting. The name is the one that the user gave. The title of the terminal is not sent, because it can
  hold a command.
- The user decides for each share if the person also gets the lines above the screen: the switch "Include
  earlier output". It is on each time the sheet opens. Without it, the person gets no earlier lines.
- The person sees what the window of the user shows. So earlier lines that come back in that window also
  show for the person, for example after the user makes the window taller. This also happens with the
  switch off.
- A person can only look. They can scroll and change the text size. They cannot type, select, copy, search
  or open a link. Haven does nothing with what their Portal sends to a session.
- A share ends when the user stops it, when its time is over, when the session ends and when Haven
  starts again.
- Only the user at the Mac can share: in the Haven app or in Portal on that Mac. The `haven` tool, an AI
  tool and a paired device cannot. Each device of the user can stop a share.
- The two must be on the same network or VPN. Haven still listens only on private addresses.

### A person is not a device

Haven has a list of people next to its list of devices (`StoredPerson`). The item in the keychain has
the public key of each person in a separate part. What a key can do comes only from that item. So a
program that changes the state file cannot make a device of a person.

`LinkClient.Origin` tells the loop of the daemon who the other side is. A message of a person goes to
`handle(_:fromAPerson:)`. That function is the complete list of what a person can ask: `hello`, `watch`,
`open session`, and `remove device` with their own id. Haven answers each other request with a reason,
and it does nothing. A message that is no request ends the connection. News about sessions goes to a person through one function, which
checks the shares each time.

A person has limits, so nobody can slow down the sessions of the user: 8 connections, 4 windows of one
session, 90 new connections in a minute and 100 messages on a control connection.

A person learns the name of the Haven, its private addresses and when the Mac is online, also while
nothing is shared. The user takes this away with "Remove" in the settings of Haven.

A person who removes the Haven from Portal leaves the list of the user at once, when Portal has a connection
then. Without a connection, Haven cannot know it: the entry stays until the user removes it. So the window
"Share a session" says for each person if they are connected or when they were last seen. A person who is
not connected stays in the list, because Portal on an iPhone has a connection only while it is open.

### The steps

1. The user chooses "Share…" in the menu of a session in Portal on the Mac, a time (1 hour, 4 hours or
   until the user stops it) and if the person gets the earlier output.
2. For a person that Haven knows, Portal sends `share session`. The person can look at once.
3. For somebody new, Portal sends `share with somebody new`. The Haven app opens the window "Share a
   session" with a QR code and a code of 6 numbers. This is the pairing of "Pairing" above, with the same
   check number. The code is for a person, and nothing can turn it into a code for a device:
   - While the window is open, also after its code stopped, Haven refuses a code of the `haven` tool. The
     app never shows a code for a device in that window.
   - A connection belongs to the code that let it in. With the next code, Haven closes it.
   - Haven refuses a person without the check number, and a known person who uses a code for a device.
   - While a session is shared, the `haven` tool gets no code, because the code could show there.
4. The user gives the person a name and confirms them in the Haven app. The name of their Portal is only
   the first value of that field: iOS calls each iPhone "iPhone". Haven stores the person and starts the
   share.

`isForAPerson` in the QR code and in `welcome` tells Portal that the Haven belongs to a different person.
It only changes what Portal shows. Haven itself decides what a key can do.

### The shares

`ShareDesk` holds the shares, only in memory. It uses a clock that also runs while the Mac sleeps, so a
share of 1 hour does not get longer. Each check of a share looks at the time too. When a share ends, Haven
closes the connection of the person to that session and takes the session out of their list.

A share also has the choice about the earlier output (`includesEarlierOutput` in `share session` and in the
share of a pairing). A request without it counts as no. A new share with the same person replaces the time
and this choice. It counts from the next time that the person opens the session: a window that is open keeps
what it has.

Each client of the user that knows sharing gets `sharing changed`: the people, the shares, and who looks
at this moment.

### The session

For a person, Haven itself says hello to the keeper, with the kind `viewer` and the choice about the earlier
output. So a person cannot ask for the earlier output. Haven passes the output on and throws away each byte
that the person sends. A person who sends more than a small amount loses the
connection. The keeper has the second check: it ignores each message of a viewer. See "How a client
attaches" in `docs/keeper-design.md`.

### Portal of the person

There are two kinds of code, and the code decides what Portal can do:

- A code of "Add a device" gives full access to a Haven.
- A code of "Share a session" gives only the shared session. `PairedHaven.onlyShares` is then true.

After the pairing, Portal shows the screen "Done", also for a Haven that it knew already.

- A Haven that only shares cannot change that later. Only a new pairing with a code of "Add a device" can.
- Portal refuses a code that shares a session of a Haven that it can open completely.
- On the Mac, the sheet closes when Portal locks. After the unlock, the new sheet follows the pairing that
  runs, so it shows the step or the result of that moment.

Portal trusts a Haven that only shares less than a Haven of the user:

- It sends no request except the three above, no key, no file and not the size of its window.
- It shows no action for the session except the text size. The text of a session that is wider than the
  window gets smaller, and its size then follows the window of the user who shares.
- The terminal takes no click, no long press and no key for a selection, a copy, a search or a link
  (`onlyLooks` of the terminal views, and `EngineLines.ofASharedSession` for the engine). A person can still
  make a picture of their screen: Portal cannot prevent that.
- `HavenSnapshot` keeps only the shared sessions, at most 100, and nothing else that the Haven sends.
- A program in the session cannot write to the clipboard, cannot show an image and cannot open a link or a
  file.
- The size of the session and the output that waits have a limit.
- Portal keeps at most 16 addresses of the Haven. In a release build it never connects to its own device,
  also when the local name of the Haven leads there.
- A reason of the Haven shows only when it is a text of `ReasonForAPerson`. For each other text, Portal shows
  a text of its own.
- The Haven gives no notification, and the `haven` tool and AI tools on that Mac cannot reach it.

Where a shared session shows (`ListedHavens`, the same rules on each device):

- The lists have one row "Shared by <name>" for each Haven that shares, with its sessions below it. The name
  is the name of the Haven (`Project.sharedSessions(by:)`). There is no row of the Haven itself.
- These rows come after the Havens of the user, and the user cannot drag them.
- The row is only there while the Haven shares a session and has a connection. An offline Haven of a
  different person gives no alert. The counts in Overview only count what the lists show.
- The screen "Havens" always has the Haven. There the user can remove it.
- A user with no Haven of their own and no shared session sees "Nothing is shared with you", with the button
  "Add a Haven". Portal waits with that screen while a Haven still connects for the first time.
- On a Mac, the Haven on that Mac counts after it answered one time. So a Mac without Haven does not show
  itself as offline when Portal only has Havens of different persons.

### The messages and the older versions

The messages of sharing go only to a client or a Haven that said that it knows them (`knowsSharing` in
`hello`, `sharesSessions` in `welcome`). Haven refuses a person with a Portal of before 0.7.0, because
that Portal shows actions that do nothing. A session of before 0.7.0 has a keeper that does not know a
viewer. Haven then says that the session cannot be shared.

### Tests

- `ShareDeskTests`: the time, the end, the earlier output and the replacement of a share.
- `SharingLinkTests`: a person with a real connection to a test Haven, each request that Haven must
  refuse, the earlier output with and without the choice of the user, the end of a share in each way, and
  the removal of a person.
- `KeeperViewerTests` and `ViewerOutputTests`: what a viewer gets, what does not pass, and that nothing of
  a viewer reaches the program.
- `EngineLinesTests`: the clipboard, the links, the images and the keys of a shared session.
- `HavenSnapshotTests` and `PairedHavenTests`: what Portal keeps of a Haven that sends more than it should.
- `ReasonForAPersonTests`: which reasons Portal shows.
- `ListedHavensTests`: which Havens the lists show, and when nothing is shared.

### Not in this version

- A person who types.
- A share that starts on an iPhone or an iPad.
- A connection over the internet.

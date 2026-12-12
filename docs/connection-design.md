# Design of the connection for phase 2

Status: base for phase 2 since 7 December 2026. Tim chose Noise and told the work to continue. The other proposals of the section "Decisions for Tim" stand until he says something different.
Scope: phase 2. Portal on an iPhone reaches Haven on the Mac over a private network. Portal on the
same Mac keeps the local socket of phase 1.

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
6. Haven shows the device in the step "Confirm", as in the approved design. The user confirms at
   the Mac. Until then, the device gets no answer to its `hello` and no data.
7. Haven stores the device and sends `welcome`. Portal stores the Haven. The pairing code is now
   used and does not work again.

A pairing code is 32 random bytes. It works for 5 minutes. After 5 minutes Haven shows a new code,
two times (decision of 2026-12-05). After five wrong tries a code stops at once. A code is for one
device: while a device waits for the confirmation, a second device with the same code gets no
answer. The code also stops when the user closes "Add a device" or does not confirm the device.

Haven keeps a code only in memory. The Haven app asks the daemon for each code. Only a program on
the Mac with Haven can ask for a code or confirm a device.

A person who makes a photo of the QR code can try to pair in those 5 minutes. The step "Confirm"
at the Mac stops that: the user sees the name of a device that is not theirs.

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
- An address can change, for example after a restart of the router. Portal then cannot find Haven
  with the old address. On the home network Portal finds Haven again through Bonjour. Printers use
  the same way. With a VPN the address normally stays the same.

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
| Haven | Its private key | The keychain of the Mac, readable only by Haven. A build without a signature keeps it in a file that only the user can read. A test uses such a build. |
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
  Mac, and the row "Portal on this Mac" in the lists of devices.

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
- Portal does not lock while it is paired with no Haven. It also does not lock on an iPhone
  without a passcode, because nothing could open the lock there.
- iOS keeps a picture of each app for the app switcher. Portal puts the cover over its screens
  before iOS takes that picture: the lock screen, or only the icon of Portal without the lock.
  So the picture has no text of a session (security rule 7).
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
  connections that did not send a first message that fits.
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
| The lowest iOS version for Portal. The iPhone simulators on this Mac have iOS 26. | Portal builds for iOS 26.0 since step 5. Tim did not review this. | Tim chooses between iOS 26 and iOS 27. |
| The scan of a QR code with the camera, and the question of iOS about the local network. | The first install on a real iPhone. The simulator has no camera and does not ask. | The pairing through the camera app of iOS stays possible. |

## Not in this design

- The lock of Portal for the Mac: the plan proposes phase 5.
- Portal on a different Mac with the code of 6 numbers: the plan proposes phase 5.
- A key of the iPhone in the Secure Enclave: a later improvement, after the review of phase 6.
- Notifications: phase 3.

## Decisions for Tim

1. **The kind of encryption.** Decided on 2026-12-07: Noise with the crypto functions of Apple. See the table above.
2. **The start of step 3.** Decided on 2026-12-07: step 3 starts now and goes directly on `main`. Tim does the real tests of each phase at the end.
3. **The Apple account for Portal on the iPhone.** Xcode has the personal account of Tim. An app from it works for 7 days. Proposal: Tim adds the account of Rood Fruit B.V. to Xcode before step 5. An app then works for one year. TestFlight is then possible too.
4. **The VPN for the test away from home.** Proposal: the WireGuard connection "VPN thuis" of this Mac. The iPhone needs it too.
5. **The font on the iPhone.** The test app had the font Inconsolata inside. It worked. Inconsolata has a free license. Proposal: Portal for iPhone has Inconsolata inside. Other fonts come in phase 4.
6. **Portal on a different Mac.** Proposal: phase 5, when the MacBook becomes only a Portal.

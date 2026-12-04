# Decisions

Each line is one decision with its reason. The newest decision is at the bottom.

| Date | Decision | Reason |
| --- | --- | --- |
| 2026-12-03 | The GitHub account `RoodFruit` owns the organization `PortalAndHaven`. | The same account owns `NexusLocal`. |
| 2026-12-03 | The organization uses the Standard terms of GitHub. | `NexusLocal` uses the same terms. A change to the Corporate terms stays possible. |
| 2026-12-03 | The repository is named `portal-and-haven`. | One repository holds the two apps and the code that they share. |
| 2026-12-03 | The organization and the repository use the same settings as `NexusLocal` and `NexusLocal/nexus`. | One way of work for all projects of Rood Fruit B.V. |
| 2026-12-03 | Each member of the organization must use two-factor login. | Same as `NexusLocal`. |
| 2026-12-03 | The security set "Moat baseline" applies to each new repository. | It turns on secret scanning with push protection, Dependabot alerts and security updates, and private reports of vulnerabilities. |
| 2026-12-03 | Each GitHub action must use a full commit hash. | A tag can move to different code. A commit hash cannot. |
| 2026-12-03 | A workflow on a pull request from an outside contributor waits for approval each time. | A workflow of a stranger must not run without a check. |
| 2026-12-03 | The rule "Protect main" applies to the default branch: no delete, no force push, a linear history and signed commits. | Same as `NexusLocal/nexus`. |
| 2026-12-03 | Releases are immutable. | Nobody can change a release after its publication. |
| 2026-12-03 | CI uses the runner label `xcode-27`, which GitHub hosts. | Nexus uses the same runner. It needs no setup. |
| 2026-12-03 | The license is MIT with copyright Rood Fruit B.V. | Same as Nexus. |
| 2026-12-03 | The design of the session keeper in `docs/keeper-design.md` is approved. | It is the base for phase 0. |
| 2026-12-03 | The keeper tracks the screen with libghostty-vt 1.0.2. | It is the same engine as the Ghostty terminal and as Portal. Its C interface is stable. |
| 2026-12-03 | The keeper is written in Swift and calls the library through its C interface. | Same language as Nexus. |
| 2026-12-03 | The names are `haven` for the command-line tool, `haven-keeper` for the process of one session and `HavenKit` for the shared package. | They follow the layout of Nexus. |
| 2026-12-03 | A connected terminal answers the questions of the program. The keeper answers only when no client is connected. | The program gets one answer, and it is the answer of the real terminal when there is one. |
| 2026-12-03 | The session takes the size of the client that typed last. | One session has one size at a time. |
| 2026-12-03 | The Pencil design files are in the folder `designs` of the project. Git ignores that folder. | The designs stay next to the code, but they are not part of the public repository. |
| 2026-12-03 | The sockets and the logs of the sessions are in `~/.haven`. | A socket path has a maximum of 104 bytes on macOS, so the path must be short. |
| 2026-12-03 | A keeper keeps a maximum of 10 MB of scrollback for each session. | It is the limit that Ghostty uses. A keeper with a full scrollback uses about 19 MB of memory. |
| 2026-12-03 | The tests with the real Claude Code only run on request. | They need a Mac with Claude Code and a login, and CI does not have that. |
| 2026-12-03 | `haven attach` gets no guard process that cleans the window after a kill or a crash. The command `reset` repairs such a window. | Portal replaces this tool in phase 1. |
| 2026-12-03 | Phase 0 is done: each item of the acceptance checklist passes. | The results are in `docs/keeper-test-notes.md`. |
| 2026-12-03 | The search in Portal filters sessions by session name, ticket number, project and group. It does not search the terminal text. | Portal keeps no session content on the device. Customers are not a level in Portal (see below). |
| 2026-12-03 | The sidebar shows no number of sessions for each project. | The number gave no useful information. |
| 2026-12-03 | Portal shows no time next to a session. | The state icon is enough. A time made it look like the session ends after that time. |
| 2026-12-03 | Portal sends each key unchanged to the program in the session. | The program decides what a key does, as in a normal terminal. |
| 2026-12-03 | On the Mac, Havens is a row in the sidebar below Overview. | An icon bar is not normal in a Mac app. iPhone and iPad keep their icon bar. |
| 2026-12-03 | Portal on the Mac always uses Mac views, also on a Mac with a touch screen. | Touch on a Mac is no reason to show the iPhone or iPad layout. |
| 2026-12-03 | Each session state has its own mark, without a terminal icon: a spinner for working, a hand for input required, a check mark for done, a cross for ended with an error, an empty ring for ended, and `>_` for a plain terminal. | A terminal icon on each row made the list too busy. |
| 2026-12-03 | "Input required" is one state for every wait on the user: a permission, a question, a plan approval or a login. | It is not verified that Claude Code reports these apart, and the user does the same thing for each: open the session and answer. |
| 2026-12-03 | The six session states are a first version. They will probably change in phase 3, when tests show what Claude Code and other tools can report. The question text in a "needs you" card depends on the same tests. | Tim is not sure what is possible yet. |
| 2026-12-03 | On the Mac, Settings has no row in the sidebar. It opens with `Cmd+,` and from the menu bar. | The same as other Mac apps. |
| 2026-12-03 | A touch on the terminal never sends a click to the program. A tap shows or hides the keyboard, a swipe scrolls, a long press selects text, and a pinch does not zoom. | A touch must not choose an option in Claude Code by accident. |
| 2026-12-03 | A setting controls how long an ended session stays in the sidebar: 1 hour, 6 hours, 12 hours, 1 day, 3 days, 7 days or always. After that time, search still finds the session. | The sidebar stays short, and an old session can still be continued. |
| 2026-12-03 | The plan calls them starters, but Portal calls them templates. | People already know the word. |
| 2026-12-03 | The list of templates opens from step 1 of the new session sheet, with an "Edit" link. Templates has no row in the sidebar and no tab. | The list changes seldom. The "+" button already starts a new session. |
| 2026-12-03 | Portal shows sessions by project, and optionally in a named group inside the project, such as "PR Reviews". Customers are not a level. | The user names projects and groups. A customer name can go in the project name. |
| 2026-12-03 | A session gets a group from the optional "Group" field in the new session sheet, or later from "Move to group" in the "..." menu of the session. | Both ways are useful: before the start and after it. |
| 2026-12-03 | With more than one Haven, each Haven is a level above its projects. With one Haven, the list starts at the projects. Havens, projects and groups can each collapse. | More than one Haven is not common. The extra level is only shown when it is needed. |
| 2026-12-03 | Portal has no Haven switcher at the top of the list. When a Haven is offline, a short message at the top of the list names that Haven. With more than one Haven, the offline Haven also shows an orange offline icon, and its sessions are gray. | The Havens appear in one place only, and an offline Haven must be clear at once. |
| 2026-12-03 | A new session starts from the round "+" button: in the sidebar on iPad and Mac, and next to the title on the iPhone. There is no "+ New session" button at the top right. | One button for one action, in a place that stays visible when a session is open. |
| 2026-12-03 | The overview and the "needs you" cards show where a session is as a path: Haven › project › group. The Haven only shows when there is more than one. | The same levels as the sidebar. |
| 2026-12-03 | On the iPad, Overview is an icon in the bottom bar of the sidebar, left of Havens and Settings. Its badge shows how many sessions need you. | The list in the sidebar then holds only projects and sessions. |
| 2026-12-03 | On the iPhone, a group is a row between the sessions of its project. A tap opens the group on its own screen. iPad and Mac show the full tree in the sidebar. | A group is optional and sits on the same level as sessions without a group. The iPhone is too narrow for more levels on one screen. |
| 2026-12-03 | The Home designs of Portal for iPhone, iPad and Mac are approved. | Tim reviewed them. |
| 2026-12-03 | The Home states designs (first start, search, a Haven that is offline) are approved. | Tim reviewed them. |
| 2026-12-03 | The Templates designs of Portal for iPhone, iPad and Mac are approved. | Tim reviewed them. |
| 2026-12-03 | The New session designs of Portal for iPhone, iPad and Mac are approved. | Tim reviewed them. |
| 2026-12-03 | The Session designs of Portal for iPhone, iPad and Mac are approved. | Tim reviewed them. |
| 2026-12-03 | The Session states designs are approved for now. The items of the "..." menu of a session are not final and will change when that menu is built. | Tim is not sure yet which items the menu needs. |
| 2026-12-03 | Portal can take access away, and only the Mac with Haven can give access. Portal can remove a paired device, after a check with Face ID or Touch ID. The pairing of a new device and a new project folder are only possible at the Mac. | The plan already works this way (security rules 2, 3 and 8). A stolen device can then never add a device or open more folders. |
| 2026-12-03 | When a Haven is offline, Portal tries again every 30 seconds by itself. A "Retry now" button starts a try at once. | The user does not have to act, but can when they want. |
| 2026-12-03 | The name of a session is the title that the program sets for its terminal, as a tab title in MacTerm. Portal updates it live, and search finds the session by that name. A name that the user types in Portal wins over the title from the program. A switch "Allow the session to change its name" brings the title from the program back. Verify in phase 1 that the keeper picks up the title. | A skill that picks up a ticket can rename its session, and Portal must show that name. |
| 2026-12-03 | An open session shows its path below its name on every device: Haven › project › group. The Haven only shows when there is more than one. | The same path as in the overview. It also helps when the sidebar is hidden. |
| 2026-12-03 | When a path does not fit, Portal removes whole levels from the left and shows "…" in their place. The deepest level always stays. A name that is still too long is cut at its end. | The deepest level tells the most about where the session is. |
| 2026-12-03 | The designs include an upright iPad and a landscape iPhone for Home, Session and New session. A narrow iPad window uses the iPhone layout. | Portal supports both orientations, and each has its own layout problem. |
| 2026-12-03 | The settings of Portal get an option to lock the screen orientation for each device: automatic (the default), portrait only or landscape only. Verify in phase 2 that iPadOS allows a lock when Portal runs in a window next to other apps. | A user can prevent a turn of the screen that is not wanted. |
| 2026-12-03 | On a landscape iPhone, the title bar of a session hides while the keyboard is open. A swipe down shows it again. A setting can turn this off; it is on by default. | The terminal then shows about 9 lines instead of 6. |
| 2026-12-03 | On an upright iPad, the on-screen keyboard stays open when the sidebar opens, as in the standard behavior of UIKit. Test this on a real iPad in phase 2, and close the keyboard when the sidebar opens if that works better. | Apple gives no clear rule for this case. Only a test shows which one is pleasant to use. |
| 2026-12-03 | The iPhone key row ends with a key that hides the keyboard. A tap on the terminal also shows or hides it. | A swipe down scrolls back in a terminal, so it cannot close the keyboard. A visible key is easy to find. |
| 2026-12-03 | The two-Haven versions are drawn only in the normal orientation. | Only the sidebar and the path change with two Havens, so more versions add nothing. |
| 2026-12-03 | The key row keeps shift+tab. A later setting lets the user choose the keys of the key row. | Claude Code uses shift+tab to switch its mode, and a phone keyboard cannot type it. Other tools need other keys. |
| 2026-12-03 | The iPad key row has no key to hide the keyboard. | The iPad keyboard has its own hide key. A tap on the terminal brings the keyboard back. |
| 2026-12-03 | A template has a name, a program (Claude Code or Terminal) and a text that Portal sends at the start. The text can hold variables {1}, {2} and so on. Each variable has a question and a type: number, text or a choice from a list. The new session sheet asks for each value and shows the final text before the start. | Tim's model. One template can then start any repeated task, such as "/jira-auto FCT-{1}". |
| 2026-12-03 | The Terminal template and the Claude Code template are fixed. They cannot be changed or deleted. Claude Code starts without a first message. | Terminal always works, also when another tool fails. A template is about the text that Portal types into the program after the start, not about arguments on the command line such as `claude "..."`. |
| 2026-12-03 | The template list and the template editor are designed before the rest of the new session sheet. | The template decides what the sheet asks. |
| 2026-12-03 | Templates belong to Portal and sync through the user's own iCloud. Each device with the same Apple account has the same templates. At the start of a session, Portal sends the final text to Haven, and Haven types it into the session. Haven can read the same templates from iCloud for the later command-line tool and MCP server. | A template made on one device must work on every device, also away from home and when a Haven is offline. iCloud needs no server of our own. |
| 2026-12-03 | All text in Portal and Haven follows ASD-STE100 Simplified Technical English: short sentences, simple words, the active voice, and one word for one meaning. | Tim's rule. Clear text is part of the design. |
| 2026-12-03 | Template lists show the fixed templates first (Terminal, then Claude Code), and then the user's templates in alphabetical order. The user can change the order of their own templates with a sort menu: by name, or in an order that they set by hand. Every list of templates uses the same order. | The fixed templates are always in the same place. The user decides the rest. |
| 2026-12-04 | The design file has a page `Brand`. It holds the app icons, the menu bar icons, the GitHub avatar, the GitHub social preview and the disk image of Haven. | Nexus has the same items for its release. |
| 2026-12-04 | The app icon of Portal is a stone gate with a spiral of light. The app icon of Haven is a stone lighthouse with a ring of light around its lamp. | Portal is the way in. Haven is the safe place behind it. The Dutch word "haven" means harbor, and a lighthouse marks a harbor. |
| 2026-12-04 | The two app icons have the style of a fantasy game and the purple colors of Nexus. | Tim chose this style. The two apps and Nexus then look like one family. |
| 2026-12-04 | The menu bar icon of Haven is a lighthouse with a ring, in one color. | macOS can then show the icon in a light menu bar and in a dark menu bar. |
| 2026-12-04 | The GitHub avatar of the organization shows the gate of Portal with the lighthouse of Haven behind it. A path goes from the gate to the lighthouse. | One image shows the two apps and how they belong together. |
| 2026-12-04 | The Brand designs are approved. | Tim reviewed them. |
| 2026-12-04 | Portal on the Mac gets an item in the menu bar. The design of the Mac screens will decide what the item shows. | Tim's choice. The menu bar icon of Portal is on the `Brand` page. |
| 2026-12-04 | The lock screen, the first start screen and the notifications of Portal show the app icon of Portal. | The user sees at once which app it is. |
| 2026-12-04 | The Lock and notifications designs of Portal are approved. The Havens designs for the iPhone are approved. | Tim reviewed them. |
| 2026-12-04 | On the Mac, a button in the main view is at the right side. | Tim's choice. A button is then always in the same place. |
| 2026-12-04 | Portal on a Mac pairs with a code of 6 numbers that Haven shows. The user types the code in six fields, one for each number. | A Mac cannot scan a QR code on another Mac easily. Users know the six fields from the codes of other logins. |
| 2026-12-04 | Portal cannot remove a device while it cannot reach the Haven. "Remove" is gray then. A line of text gives the reason. | Haven keeps the list of devices. So only Haven can remove a device from it. |
| 2026-12-04 | A QR code or a pairing code of Haven works for 5 minutes. | Tim's choice. A code that works for a short time is safer. |
| 2026-12-04 | The menu bar panel of Haven lists each session. The list can be long, so the panel must scroll. | The plan wants the memory use of each session in the panel. |
| 2026-12-04 | The first-run setup of Haven is one window with its steps in a sidebar at the left, as in Nexus. | Tim likes the first-run setup of Nexus. The two apps then work in the same way. |
| 2026-12-04 | The Haven app has no button to start a session. A session starts in Portal or with the `haven` command-line tool. | Haven stays small. Portal also runs on the Mac with Haven. |
| 2026-12-04 | A click on a session in the menu bar panel of Haven opens that session in Portal on the same Mac. This works only when Portal is installed on that Mac and connected to this Haven. | Tim's choice. Portal is not always on the Mac with Haven. It can also be connected to a different Haven. |
| 2026-12-04 | The device list of Haven shows each Portal that is paired with it: a device that is online, a device that is offline, and Portal on the Mac with Haven. | Tim's choice. The user sees each device that can open a session. |
| 2026-12-04 | When the VPN is off, Haven and Portal on the Mac show the button "Open VPN Settings". It opens the VPN page of System Settings. Portal on iPhone and iPad shows only the text, without a button. Verify in phase 2 that macOS lets an app open that page. | An app cannot know which VPN app the user has. iOS gives an app no approved way to open the VPN page. |
| 2026-12-04 | "Add a device" in Haven opens a window of its own. It is not a part of the menu bar panel. | The panel closes when the user clicks somewhere else. A window stays open while the user holds the other device. |

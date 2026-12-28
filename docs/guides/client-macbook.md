# A client's MacBook

The client's MacBook does the work, with their VPN and their AI provider. You work on your own Mac, iPhone or iPad.

![Portal on your own Mac, with the sessions of two Macs in one window](images/two-macs.png)

**Ask your client first if this is allowed.** You see the text of the sessions on your own devices, and your devices can type
in a terminal on the client's MacBook.

## Set it up

1. [Download Haven](https://github.com/PortalAndHaven/portal-and-haven/releases/latest/download/Haven.dmg) on the client's
   MacBook and open it. You don't need Portal there.
2. In the step "Connection", choose "Through my router's VPN" or "I only use Portal at home". Haven then doesn't use the
   client's VPN.
3. In the last step, turn on "Always awake". Connect the MacBook to power, and you can close it.
4. Click Haven in the menu bar and choose "Add a device".
5. On your own Mac, open Havens in Portal and choose "Add a Haven". Type the 6-digit code. Both Macs must be on the same
   network.
6. Both Macs show a number of 8 digits. If the numbers are the same, confirm it in Haven.

Is the MacBook managed by a company? Then their IT department may need to allow Haven.

## Good to know

- **Keep their VPN on** if Claude Code needs it, for example to reach Amazon Bedrock through the client's gateway. Your own
  devices don't need that VPN. They reach the MacBook over your home network.
- **Some company VPNs block your home network.** Portal then can't reach Haven while that VPN is on. Ask their IT department
  if they can allow access to the local network.
- **Notifications on your own Mac** work while Portal is open.
- **Notifications on your iPhone** need the same iCloud account on both. A client's MacBook often has a different one.
- **At the end of the project**, remove your devices in Haven's settings, under Devices. Then remove Haven from the MacBook.

Something doesn't work? See [When a device can't connect](cannot-connect.md).

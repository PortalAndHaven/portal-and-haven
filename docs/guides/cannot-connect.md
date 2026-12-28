# When a device can't connect

<img src="images/vpn-off.png" width="360" align="right" alt="The Havens tab in Portal on an iPhone. The Mac mini is not reachable, because the VPN is off.">

## Check this first

1. Is the Mac on, and is someone logged in?
2. Is Haven in the menu bar of that Mac?
3. Is your device on the same network, or is its VPN on?

Portal often tells you the reason. Open Havens in Portal to see it.

<br clear="right">

## What you see, and what to do

| In Portal | What to do |
| --- | --- |
| Your VPN is off | Turn on the VPN on your device. |
| No answer over VPN | Check that the Mac is on. Check that this VPN goes to your home network, or that the Mac uses the same VPN app. |
| Mac doesn't answer | The Mac may be asleep. Turn on "Always awake" in Haven. Away from home, turn on your VPN. |
| No network | Turn on Wi-Fi or mobile data. |
| The Mac didn't accept this device | Someone may have removed it in Haven. Remove this Haven from Portal and add it again. |
| This QR code no longer works | Scan the new code that Haven shows. |
| Couldn't find a Haven on this network | Put both Macs on the same network. Keep "Add a device" open in Haven. |

| In Haven | What to do |
| --- | --- |
| The VPN on this Mac is off | Turn on the VPN app on this Mac. |
| Haven can't use this address | Another app may be using the same port. Quit that app. |

## Still no connection?

- **The firewall of the Mac.** Open System Settings > Network > Firewall. If it's on, allow incoming connections for `havend`.
  That's Haven's background program.
- **Local Network on an iPhone or iPad.** Open Settings > Privacy & Security > Local Network and turn on Portal.
- **Local Network on a Mac.** Open System Settings > Privacy & Security > Local Network. Turn on Portal, and Haven on the Mac
  with your projects.
- **Wi-Fi in a hotel, an office or a guest network.** Devices often can't reach each other there. Use a VPN, also when both
  are in the same building.

Does it still not work? [Report a bug](https://github.com/PortalAndHaven/portal-and-haven/issues/new?template=bug_report.yml)
and tell which text Portal shows.

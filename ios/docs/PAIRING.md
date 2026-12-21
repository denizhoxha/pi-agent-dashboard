# Pair PiGo Mobile with your pi-dashboard

PiGo Mobile connects to the [pi-dashboard](https://github.com/BlackBeltTechnology/pi-agent-dashboard) that runs on your computer or server. You pair them once; it takes about a minute.

**You need:**
- pi-dashboard running on your computer ([download the latest desktop version](https://github.com/BlackBeltTechnology/pi-agent-dashboard/releases/latest)).
- An **HTTPS** address for it that your phone can reach. The pairing QR code only carries HTTPS addresses. Ways to get one:
  - a public address from the dashboard's **Gateway** (zrok or ngrok, under *Settings ▸ Gateway ▸ Providers*);
  - your own reverse proxy or tunnel (*Settings ▸ Gateway ▸ Gateway URLs ▸ Add gateway URL*);
  - **Built-in HTTPS** for use on your home network (*Settings ▸ Gateway ▸ Built-in HTTPS*).

Just want to look around first? Tap **Try the demo** on PiGo Mobile's first screen. No server needed.

---

## 1. Open the Gateway settings on your computer

In pi-dashboard, open **Settings** (the gear at the top) and choose **Gateway** in the list on the left.

<img src="pairing/dash-1-gateway.png" width="720" alt="pi-dashboard Settings with Gateway selected">

## 2. Show the pairing QR code

Scroll down to **Connect a device**.

1. Pick the address your phone will use. **PUBLIC** (HTTPS) works from anywhere; the address is shown next to it.
2. A QR code appears. It works **once** and expires after **5 minutes**. If it runs out, press **Regenerate** further down.

<img src="pairing/dash-2-connect.png" width="720" alt="Connect a device: address list and the one-time QR code (blurred here)">

> Pairing from the same computer? Copy the long pairing link under the QR code instead (copy button on its right), and paste it into PiGo Mobile in the next step.

## 3. Scan it with PiGo Mobile

Open PiGo Mobile (the **PiGo** icon on your Home Screen) and tap **Scan QR code** (3), then point the camera at the QR code. Or tap **Paste** if you copied the pairing link.

<img src="pairing/phone-1-scan.png" width="300" alt="PiGo Mobile first screen with the Scan QR code button">

## 4. Approve the phone on your computer

PiGo Mobile now shows an **8-digit code** (4) and waits.

<img src="pairing/phone-2-code.png" width="300" alt="PiGo Mobile showing the 8-digit approval code">

On your computer, type that code into **Type the confirmation code shown on the device** (4) and press **Approve**. This check makes sure it's really your phone that is connecting.

<img src="pairing/dash-3-approve.png" width="720" alt="The confirmation code field and Approve button">

## 5. Done

PiGo Mobile connects and shows your sessions, grouped by folder. From now on it reconnects by itself.

<img src="pairing/phone-3-done.png" width="300" alt="PiGo Mobile session list after pairing (demo data)">

---

## Troubleshooting

| What you see | What to do |
|---|---|
| "Code expired" or the QR stops working | Press **Regenerate** under *Connect a device* and scan the new code. |
| The QR code shows only LOCAL / LAN addresses, or PiGo Mobile can't reach the server | The phone needs an HTTPS address. Set one up in the Gateway (see **You need** above), then show the QR again. |
| The code was typed but nothing happens | Check you typed all 8 digits, within 5 minutes, on the same dashboard the QR came from. |
| Pairing a second computer | PiGo Mobile ▸ **Settings ▸ Pair another server**, then repeat these steps. |
| Remove a phone | On the dashboard: **Settings ▸ Security ▸ Paired Devices ▸ Revoke**. In PiGo Mobile: **Settings ▸ Forget this server**. |

PiGo Mobile talks only to the servers you pair, over encrypted connections, and checks the server's identity on every connection. See the [privacy policy](../AppStore/PRIVACY.md).

# PiGo Mobile — Privacy Policy

_Last updated: 21 December 2026_

PiGo Mobile is a free companion app for [pi-dashboard](https://pi-dashboard.dev), the open-source dashboard for pi coding-agent sessions. This policy explains what happens to your data when you use it.

## Summary

PiGo Mobile does not collect, sell or share any data with the developer or with third parties. It has no accounts, no analytics, no advertising and no tracking.

## What the app talks to

PiGo Mobile connects only to the pi-dashboard servers that **you** pair it with. These are servers you run yourself or have access to. All traffic goes directly between your device and that server over encrypted HTTPS / WSS connections. Nothing is routed through the developer.

The content you see in the app comes from your own server. This includes session transcripts, tool output, file paths and images. It is held in memory while the app runs and is not stored by the developer.

## What is stored on your device

- **Pairing credentials**: the server address, its pinned identity key, and this device's key. They are stored in the iOS Keychain on your device, and **Forget this server** removes them.
- **App preferences**: for example, whether thinking and tool calls are shown. They are stored in the app's local settings.

Deleting the app removes all of this from your device.

## Camera and photos

- **Camera**: used only to scan the pairing QR code shown by your pi-dashboard. Images are not saved or sent anywhere.
- **Photos**: an image you choose to attach to a message is sent only to your own paired server.

## Children

PiGo Mobile is a developer tool and is not directed at children.

## Changes

If this policy changes, the updated version will be published at this address with a new date.

## Contact

Questions or problems: open an issue at <https://github.com/denizhoxha/pi-agent-dashboard/issues>.

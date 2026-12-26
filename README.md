# Health Sync

An iPhone app that uploads all your Apple Health data to your own server, where
Claude can read it through MCP.

```
iPhone (ios/) --> your Docker server (PulsHealth v0.4.0) --MCP--> Claude
```

The screens are this project's own. Reading HealthKit and uploading is done by
`PulsHealthSync` from [PulsHealth](https://github.com/PulsHealth/pulshealth)
v0.4.0 (Apache-2.0), copied unmodified into `ios/Vendor` with its license and
notice. This is an independent project, not affiliated with PulsHealth.

You run your own server; the app sends your data nowhere else. Each person
builds the app with their own Apple Developer account. It was built and run
with Xcode 27.2 and a paid account, for iOS 17 or later.

## 1. Server

On the Docker server (needs git, openssl, curl and Docker Compose v2). First
check that ports 8080, 8081, 8082, 3000, 3001 and 5432 are free:

```bash
ss -ltn | grep -E ':(8080|8081|8082|3000|3001|5432)\b' || echo "all free"
```

Then install, with your own time zone:

```bash
git clone --branch v0.4.0 https://github.com/PulsHealth/pulshealth.git
cd pulshealth
scripts/bootstrap.sh --time-zone Europe/London
```

Everything listens on 127.0.0.1 only. Give the phone a way in, one of:

- **HTTPS (recommended):** point your reverse proxy or tunnel at
  `http://127.0.0.1:8080`, then `scripts/bootstrap.sh --url https://health.example.com`
- **Home Wi-Fi only, unencrypted:** `scripts/bootstrap.sh --lan`.
  Never on a server with a public IP address.

Both print the pairing QR code. It contains the upload token: keep it private.
Passwords and tokens are in `server/.env`. Backups are off until you turn them on:
see `docs/setup.md`, section 6, in the clone.

## 2. App

On the Mac, with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
brew install xcodegen
cd ios
cp Config/Local.xcconfig.example Config/Local.xcconfig   # set team ID and bundle ID
xcodegen
open HealthSync.xcodeproj
```

`DEVELOPMENT_TEAM` is your 10-character Team ID from
[developer.apple.com/account](https://developer.apple.com/account), and
`APP_BUNDLE_ID` any identifier of your own, such as `com.yourname.healthsync`.
Add your Apple account in Xcode's settings first, so that Xcode can register
the ID with HealthKit.

Choose your iPhone and press Run. In the app, scan the pairing code and choose
**Turn On All** when iOS asks. Keep the app open for the first upload.

## 3. Claude

Claude Code or Desktop: `docs/ai.md` in the server clone. Claude on the web or
phone also needs the web viewer and MCP on public HTTPS addresses with OAuth
(same file, "Hosted connectors").

## What is not synced

Medications, clinical records and audiograms are not read by the sync package.
The server stores ECGs, workout routes and heartbeat series, but its MCP tools
do not return them. Background sync runs when iOS allows it, and only while the
iPhone is unlocked. Swiping the app away in the app switcher stops it until you
open it again.

## Moving the server to another address

Tap Disconnect in the app and scan the new pairing code. The history uploads
from the start again; the server skips what it already has.

# Releasing Handsfree

The app ships as a signed, notarized DMG (Developer ID, not the App Store).

## One-time setup (manual)

1. Join the Apple Developer Program.
2. In Xcode → Settings → Accounts → Manage Certificates, add a **Developer ID Application** certificate.
3. Create an app-specific password at appleid.apple.com, then run once:

   ```
   xcrun notarytool store-credentials "AC_NOTARY" --apple-id <your Apple ID> --team-id MXPWZQSK3D
   ```

## Each release

1. Bump **Version** (`MARKETING_VERSION`) on the handsfree target in Xcode.
2. Run:

   ```
   scripts/release.sh
   ```

   It archives, exports with Developer ID, verifies the signature, builds `build/release/Handsfree-<version>.dmg`,
   signs it, notarizes, staples and runs a Gatekeeper check. It stops at the first error.

## Test DMG without Developer ID

```
scripts/release.sh --test
```

Signs with your development certificate and skips notarization. Fine on your own Mac; other Macs will show a
Gatekeeper warning.

## Target settings it relies on

- Hardened Runtime on, App Sandbox off (pasting needs Accessibility).
- Audio Input resource access (`com.apple.security.device.audio-input`).
- Microphone and speech usage strings in the target's Info settings.
- Meeting notes will add a screen and system audio capture usage string when that feature lands.

## Next

Sparkle auto-update is not in v1.

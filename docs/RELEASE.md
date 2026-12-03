# Releasing Handsfree

The app ships as a signed, notarized DMG (Developer ID, not the App Store).

## One-time setup (manual)

1. Join the Apple Developer Program.
2. In Xcode → Settings → Accounts → Manage Certificates, add a **Developer ID Application** certificate.
3. Create an app-specific password at appleid.apple.com, then run once:

   ```
   scripts/release.sh setup
   ```

   It saves the notarization login in your keychain as `AC_NOTARY`.

Check everything is ready with `scripts/release.sh check`.

## Each release

```
scripts/release.sh --bump patch --tag
```

One command: checks the setup and a clean git tree, bumps the version (1.0.3 → 1.0.4) and build number,
archives, exports with Developer ID, verifies the signature, builds `build/release/Handsfree-<version>.dmg`,
signs it, notarizes (printing Apple's log if it is rejected), staples, runs a Gatekeeper check, commits the
version change, tags `v<version>`, writes a `.sha256` next to the DMG and shows it in Finder.
It stops at the first error. Push the tag with `git push --follow-tags`.

Other forms:

| Command | What it does |
|---|---|
| `scripts/release.sh` | release the current version, no bump, no tag |
| `scripts/release.sh --bump minor` | 1.0.4 → 1.1.0 |
| `scripts/release.sh --version 2.0.0` | set an exact version |
| `scripts/release.sh --test` | development signing, no notarization: fine on your Mac, other Macs warn |

## Target settings it relies on

- Hardened Runtime on, App Sandbox off (pasting needs Accessibility).
- Audio Input resource access (`com.apple.security.device.audio-input`).
- Microphone and speech usage strings in the target's Info settings.
- Screen and system audio capture usage string (meeting notes), calendar usage string.

## Next

Sparkle auto-update is not in v1.

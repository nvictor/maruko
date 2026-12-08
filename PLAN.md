# Plan

- [ ] Remove the "Install Provisioning Profile" step from `.github/workflows/macos-release.yml`.
- [ ] Remove the `provisioningProfiles` dictionary from `Maruko/Maruko/ExportOptions.plist` while keeping `signingStyle` set to `manual`.
- [ ] Tag a release and verify that archiving, export, and notarization succeed without a provisioning profile.
- [ ] Verify that the app launches from the release DMG.
- [ ] Verify that Sparkle updates the previous version.
- [ ] Delete the `MARUKO_PROVISIONING_PROFILE` GitHub secret after the release checks pass.
- [ ] Optionally delete the Maruko provisioning profile in the Apple Developer portal.
- [ ] Optionally migrate to the shared `macos-releases/templates/release.yml` with secrets synced from `macos-secrets`.

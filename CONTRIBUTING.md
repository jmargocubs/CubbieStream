# CubbieStream Development

Open `CubbieStreamPlayerLab.xcodeproj` in Xcode. The reproducible release build is:

```sh
./scripts/build-ipa.sh
```

It builds a generic physical-iOS Release product and writes the unsigned IPA to
`~/Downloads/CubbieStream.ipa`. This Mac does not require Simulator testing.

Never commit credentials, provider data, signing files, IPAs, archives, or build
outputs. Keep authentication in Keychain/runtime configuration and use synthetic
fixtures in tests. Use feature branches for larger changes, commit tested
milestones, and preserve the existing movie/TV, IPTV, AetherEngine, PiP, and
renderer ownership behavior.

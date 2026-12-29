# ASMR Client

A new Android-first listening client, built from independent Flutter code using the analyzed apps as behavior references.

Development is local-first. APK analyses and other reference materials remain outside this repository.

## Version Management

The app version is maintained in `pubspec.yaml` using
`major.minor.patch-channel+build`, for example `1.0.5-a+5`.

- Increase `patch` by `0.0.1` for a backward-compatible fix or small feature.
- Increase `minor` for a backward-compatible feature set, and `major` for an
  incompatible release.
- Keep the prerelease channel (`-a` for alpha) until the release is ready; remove
  it for a stable release.
- Increase the build number after every packaged build, including prereleases.
- When building with Flutter CLI overrides, keep `--build-name` and
  `--build-number` aligned with the version documented in `pubspec.yaml`.

Current version: `0.5.0-b+13`.

Android displays the beta channel without the separator, so this build is
shown as `0.5.0b` in Android package metadata.

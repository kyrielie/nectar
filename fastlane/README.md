fastlane documentation
----

# Installation

Make sure you have the latest version of the Xcode command line tools installed:

```sh
xcode-select --install
```

For _fastlane_ installation instructions, see [Installing _fastlane_](https://docs.fastlane.tools/#installing-fastlane)

# Available Actions

## iOS

### ios screenshots

```sh
[bundle exec] fastlane ios screenshots
```

Generate new localized screenshots (Main, Timeline, Article) for every style variant. Option: text_size:L (XS, S, M, L, XL, XXL), the Dynamic Type category of the app chrome

### ios settings_screenshots

```sh
[bundle exec] fastlane ios settings_screenshots
```

Generate Settings screen screenshots (light and dark). Option: text_size:L

### ios appstore_screenshots

```sh
[bundle exec] fastlane ios appstore_screenshots
```

Copy the screenshots named in appstore/screenshot-manifest.json to appstore/screenshots/N.png (real copies, never symlinks)

----

This README.md is auto-generated and will be re-generated every time [_fastlane_](https://fastlane.tools) is run.

More information about _fastlane_ can be found on [fastlane.tools](https://fastlane.tools).

The documentation of _fastlane_ can be found on [docs.fastlane.tools](https://docs.fastlane.tools).

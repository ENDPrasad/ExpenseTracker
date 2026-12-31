# Expense Tracker

A Flutter app for Android and iOS. Expenses and settings are stored on the device, and logging, insights, and reminders work offline.

## Run locally

Use Flutter 3.38 or later with Dart 3.10.8 or later. Set up the Android SDK or Xcode and connect a device or start a simulator.

```sh
flutter pub get
flutter run
```

Use `flutter build apk --release --split-per-abi --split-debug-info=build/release-symbols` to make smaller Android APKs. Install the APK for the device's architecture, typically `app-arm64-v8a-release.apk`. The local build uses the debug signing key to support upgrades from previous local builds.

Run `flutter build ipa` on macOS with Xcode and configure signing in the Runner target for the intended distribution method.

## Using the app

- **Expenses** records rupee amounts, categories, payment modes, notes, and dates. Tap an entry to edit or delete it. Backdated expenses appear under the chosen date.
- **Insights** shows monthly totals in list or pie chart view. Select a primary category to see its secondary category breakdown.
- **Settings** lets you add or rename primary categories, optional secondary categories, and payment modes. Expand a primary category to manage its secondary categories. Renaming updates existing expenses. Each category supports a single emoji.
- **Appearance** offers six primary colors for the dark theme.
- **Daily reminders** start at 9:00 AM, 2:00 PM, and 9:00 PM local time. Use **Settings → Daily reminders** to grant notification permission, send a test, and manage reminder times. On Android, **Enable precise timing** opens the system’s Alarms & reminders setting. Reminders can arrive later when precise timing is disabled.
- **Data** exports a full JSON backup or a CSV expense report. Restoring a JSON backup shows a preview and asks before replacing the local ledger. Earlier backups import their categories as primary categories.

```sh
flutter analyze
flutter test
```

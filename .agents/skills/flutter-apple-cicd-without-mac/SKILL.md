---
name: flutter-apple-cicd-without-mac
description: Manually build unsigned Flutter iOS (.ipa) and macOS (.app/.dmg) apps on-demand in GitHub Actions from a Windows PC without a paid Apple Developer account, and install them on physical iPhones and MacBooks.
---

# Flutter On-Demand iOS & macOS CI/CD Workflow (Without a Mac or Paid Developer Account)

## Overview
This skill defines how to develop a Flutter application on **Windows**, compile unsigned **iOS (`.ipa`)** and **macOS (`.app` / `.dmg`)** artifacts **strictly on-demand** via **GitHub Actions** (`macos-latest` runners) using **Swift Package Manager (SwiftPM)**, and install those builds onto physical devices without a paid Apple Developer account.

---

## 1. Windows Development Best Practices (Before Triggering a Build)
Because Xcode is unavailable on Windows, follow these rules before running a manual workflow:

1. **Use `--profile` or `--release` for standalone device testing.**
   - On iOS 14+, launching a `--debug` build directly from the home screen without an attached debugger can crash due to iOS JIT restrictions.
   - Always compile standalone test builds with `--profile --no-codesign` or `--release --no-codesign`.
2. **Manually maintain `Info.plist` permissions.**
   - Add required `NS*UsageDescription` keys (e.g., `NSCameraUsageDescription`, `NSLocationWhenInUseUsageDescription`) directly into `ios/Runner/Info.plist` and `macos/Runner/Info.plist` before building.
3. **Commit `ios/` and `macos/` project files.**
   - Ensure `.xcodeproj`, `.xcworkspace`, and SwiftPM files (`Package.swift`) are tracked in Git.
4. **Never trigger macOS runners automatically.**
   - GitHub bills `macos-latest` runners at a **10x minute multiplier** (~200 effective minutes/month on a free tier). Keep `workflow_dispatch` as the **only** event trigger so zero minutes are spent on regular `git push` commits.

---

## 2. GitHub Actions Workflow: Manual On-Demand Build Only
Save this file at `.github/workflows/build-apple-unsigned.yml`. It will **never** run on push or pull request—only when you manually click **Run workflow** in the GitHub Actions tab and select your target platform (`ios`, `macos`, or `both`).

```yaml
name: Build Unsigned Flutter Apple Apps (Manual Only)

# Strictly manual trigger: will NEVER run automatically on push or PR
on:
  workflow_dispatch:
    inputs:
      target_platform:
        description: 'Which platform to build'
        required: true
        default: 'ios'
        type: choice
        options:
          - ios
          - macos
          - both
      build_mode:
        description: 'Flutter build mode'
        required: true
        default: 'profile'
        type: choice
        options:
          - profile
          - release

jobs:
  build-ios:
    name: Build Unsigned iOS IPA
    if: ${{ github.event.inputs.target_platform == 'ios' || github.event.inputs.target_platform == 'both' }}
    runs-on: macos-latest
    steps:
      - name: Checkout repository
        uses: actions/checkout@v4

      - name: Set up Flutter
        uses: subosito/flutter-action@v2
        with:
          channel: 'stable'
          cache: true

      - name: Enable Swift Package Manager & fetch packages
        run: |
          flutter config --enable-swift-package-manager
          flutter pub get

      - name: Build unsigned iOS app
        run: flutter build ios --${{ github.event.inputs.build_mode }} --no-codesign

      - name: Package Runner.app into unsigned IPA
        run: |
          mkdir -p Payload
          cp -r build/ios/iphoneos/Runner.app Payload/
          zip -r -9 flutter-ios-${{ github.event.inputs.build_mode }}.ipa Payload

      - name: Upload iOS IPA artifact
        uses: actions/upload-artifact@v4
        with:
          name: flutter-ios-ipa
          path: flutter-ios-${{ github.event.inputs.build_mode }}.ipa

  build-macos:
    name: Build Unsigned macOS App & DMG
    if: ${{ github.event.inputs.target_platform == 'macos' || github.event.inputs.target_platform == 'both' }}
    runs-on: macos-latest
    steps:
      - name: Checkout repository
        uses: actions/checkout@v4

      - name: Set up Flutter
        uses: subosito/flutter-action@v2
        with:
          channel: 'stable'
          cache: true

      - name: Enable Swift Package Manager & macOS desktop
        run: |
          flutter config --enable-swift-package-manager
          flutter config --enable-macos-desktop
          flutter pub get

      - name: Build unsigned macOS app
        run: flutter build macos --${{ github.event.inputs.build_mode }}

      - name: Package .app into a DMG installer
        run: |
          mkdir -p dmg_staging
          cp -R build/macos/Build/Products/${{ github.event.inputs.build_mode == 'release' && 'Release' || 'Profile' }}/*.app dmg_staging/
          ln -s /Applications dmg_staging/Applications
          hdiutil create -volname "FlutterApp" -srcfolder dmg_staging -ov -format UDZO flutter-macos-${{ github.event.inputs.build_mode }}.dmg

      - name: Upload macOS DMG artifact
        uses: actions/upload-artifact@v4
        with:
          name: flutter-macos-dmg
          path: flutter-macos-${{ github.event.inputs.build_mode }}.dmg
```

### How to Trigger a Build Manually
1. Push your normal code changes from Windows (`git push`)—GitHub Actions will stay idle and consume **0 minutes**.
2. When ready to test on Apple hardware, go to your GitHub repo -> **Actions** tab -> **Build Unsigned Flutter Apple Apps (Manual Only)**.
3. Click **Run workflow**, choose `ios`, `macos`, or `both`, pick `profile` or `release`, and click **Run workflow**.

---

## 3. Installing the Unsigned `.ipa` on a Physical iPhone (Free Apple ID)
iOS strictly enforces code signing. You must sign the `.ipa` with a free Apple ID ("Personal Team") before installation.

### Steps (Using Sideloadly on Windows)
1. **Install Apple dependencies on Windows:** Install the **web versions** of iTunes and iCloud from Apple's website (do not use Microsoft Store versions).
2. **Download & extract artifact:** Download `flutter-ios-ipa` from the GitHub Actions run and unzip it to get the `.ipa`.
3. **Sideload via Sideloadly:**
   - Connect the iPhone to Windows via USB and tap **Trust** on the iPhone.
   - Open **Sideloadly**, drag in the `.ipa`, enter your **free Apple ID**, and click **Start**.
4. **Trust & enable Developer Mode on iPhone:**
   - **Settings > Privacy & Security > Developer Mode** -> Turn **On** (reboot if prompted).
   - **Settings > General > VPN & Device Management** -> Tap your Apple ID -> Tap **Trust**.

### Free Apple ID Constraints
- **7-Day Expiration:** Apps expire every 7 days and must be re-signed (use **SideStore** for Wi-Fi on-device refreshing without a PC).
- **3-App Limit:** Maximum of 3 active sideloaded apps per device.

---

## 4. Installing Unsigned macOS Apps (`.app` / `.dmg`) on a MacBook
Unlike iOS, **macOS does not require a paid Apple Developer account or 7-day re-signing** to run unsigned apps on a MacBook. However, macOS **Gatekeeper** blocks apps downloaded from the internet that lack Apple Notarization, showing *"App is damaged and can't be opened"* or *"Apple could not verify..."*.

### Step 1: Extract the App
1. Download `flutter-macos-dmg` from GitHub Actions, unzip it, and double-click the `.dmg` file.
2. Drag your `.app` bundle into the **Applications** folder.

### Step 2: Bypass Gatekeeper (Choose One Method)

#### Method A: System Settings GUI (No Terminal Required)
1. Double-click the app in **Applications** (it will show a Gatekeeper warning; click **Done** or **Cancel**).
2. Open **System Settings > Privacy & Security**.
3. Scroll down to the **Security** section where it says *"[App Name] was blocked to protect your Mac"*.
4. Click **Open Anyway**, enter your MacBook password, and click **Open**.

#### Method B: Terminal Quarantine Removal (Fastest)
When files are downloaded via a browser, macOS attaches a `com.apple.quarantine` extended attribute. Remove it via Terminal:
```bash
xattr -cr /Applications/YourAppName.app
```
*(Replace `YourAppName.app` with your actual `.app` bundle name.)*

#### Method C: Ad-Hoc Local Signing (Optional)
If macOS Apple Silicon (M1/M2/M3/M4) requires a local signature for specific entitlements:
```bash
codesign --force --deep --sign - /Applications/YourAppName.app
```
*(The `-` flag applies a free, permanent local ad-hoc signature with no Apple ID required and no 7-day expiration.)*

---

## 5. Summary Comparison: iOS vs. macOS Unsigned Distribution

| Feature | iOS (`.ipa`) | macOS (`.app` / `.dmg`) |
| :--- | :--- | :--- |
| **Paid Apple Dev Account Needed?** | No (for personal testing) | No (for personal & direct sharing) |
| **Signing Requirement** | Mandatory (Free Apple ID via Sideloadly/AltStore) | Optional (Ad-hoc `codesign -` or Gatekeeper bypass) |
| **Expiration Limit** | **7 days** (must refresh) | **Never expires** |
| **Device App Limit** | Max **3 apps** per device | **Unlimited** |
| **App Store / TestFlight** | Requires $99/yr Apple Developer Program | Requires $99/yr Apple Developer Program |

# Multitab for iPhone

The iPhone version of Multitab PC. Plan: `PLAN-iOS.md`. Handoff notes: `HANDOFF-iOS.md`.

## Build

On every push to `main`, GitHub Actions (macOS runner):
1. generates the Xcode project from `project.yml` with XcodeGen;
2. runs the unit tests on an iPhone simulator;
3. takes a screenshot of the app on the simulator (`screenshots/home.png`);
4. builds an unsigned iPhone build and packages it as `Multitab.ipa`;
5. publishes it under the repo's **Releases**.

The version number is `MARKETING_VERSION` in `project.yml`. The build number and build date are filled in automatically and shown in the app under **Settings**.

## Install on iPhone with Sideloadly (Windows)

1. Open the repo's **Releases** and download `Multitab.ipa` from the latest release.
2. Plug in your iPhone, open Sideloadly and drag `Multitab.ipa` into it.
3. Pick your iPhone, enter your Apple ID in Sideloadly and press **Start**.
4. First time only: on the iPhone go to **Settings → General → VPN & Device Management** and trust your Apple ID.
   iOS 16 and later also need **Developer Mode** turned on (Settings → Privacy & Security).

With a free Apple ID the app expires after 7 days. Re-sign it with Sideloadly (your data in the app is kept).

## Third-party

- Face recognition uses **SFace** from [OpenCV Zoo](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface)
  (Apache License 2.0), converted to Core ML with `.github/scripts/convert_face_model.py`.
  License text: `App/Resources/Models/SFace-LICENSE.txt`. Recognition runs on the device only.

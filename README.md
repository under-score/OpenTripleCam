# OpenTripleCam

Turns an iPhone or iPad into up to three network cameras. The front camera, the rear camera and, on an iPad, a USB camera are sent at the same time as separate NDI streams, for example to [OpenCineMix](https://github.com/under-score/OpenCineMix), OBS Studio with the DistroAV plugin, or any other NDI receiver.

* Each stream is switched on and off by itself.
* The picture is always landscape, also when the phone is held upright.
* A lock dims the screen and blocks all buttons while the streams go on.
* Picture only so far: no sound and no recording.

**A license for sending NDI HX has been applied for.** Until it is granted, sending HX is limited by NDI to 5 minutes on iOS. Full NDI works without this limit.

The project therefore has two schemes:

| Scheme | Needs on the Mac | Sends |
| --- | --- | --- |
| OpenTripleCam Full | NDI SDK for Apple (standard SDK) in `/Library/NDI SDK for Apple` | full NDI, no time limit, several times the bandwidth of HX |
| OpenTripleCam HX | NDI Advanced SDK in `/Library/NDI Advanced SDK for Apple` | NDI HX, H.264 or HEVC, 4 to 25 Mbit/s per stream, 5 minutes without a vendor ID |

Who has a vendor ID of their own can enter it in the settings of the HX version. Both schemes use the same app identifier, so one replaces the other on the device and keeps the settings.

## Cameras

| | iPhone | iPad with USB-C |
| --- | --- | --- |
| Rear, front | yes | yes |
| UVC window | stays empty | USB camera |

iOS offers USB cameras (UVC) only on iPads with USB-C. The device must be able to run several cameras at once; the app says so if it cannot.

## Install

1. On the Mac, install the NDI SDK for the scheme you want, from https://ndi.video/for-developers/ndi-sdk/
2. Open `OpenTripleCam.xcodeproj` in Xcode 15 or later and choose the scheme at the top.
3. Click the project OpenTripleCam, then the target with the name of the scheme, then **Signing & Capabilities**, and choose your team. If Xcode rejects the identifier, change it to any other name.
4. Connect the device by cable, select it at the top, press Run. It needs iOS or iPadOS 17 or later and Developer Mode (Settings, Privacy & Security).
5. When the app starts, allow the camera and the **local network**. Without the local network no receiver finds the streams.

With a free Apple ID the app runs for 7 days, then press Run again. If Xcode reports that the SDK was not found, correct the build setting `NDI_SDK` of the target.

## Usage

| Action | Result |
| --- | --- |
| Tap the circle in a window | starts or stops this stream, red means transmitting |
| Gear | size, frame rate, names in the network, start behavior; with HX also codec, data rate and vendor ID |
| Lock | dims the screen to 10 percent and blocks the buttons, the streams go on |
| Tap the locked screen | unlocks with Face ID, Touch ID or the passcode |

* The line below a window shows the number of receivers and the frame rate, with HX also the data rate. Pictures are only processed while someone receives.
* Held upright, the phone sends the middle of the picture in 16:9: about a third of the height and less detail. The preview shows the transmitted part.
* When all cameras at 1080p are too much for a device, the app reduces to 720p, then to fewer cameras, and says so.
* Connecting or removing a USB camera, or changing picture settings, interrupts all pictures for a moment.

## Limits

* No app can block the Home gesture or the side button. Leaving the app stops the streams, because iOS switches the cameras off. To keep the app in front, use Guided Access: Settings, Accessibility, Guided Access.
* Several cameras, and full NDI in particular, heat the device and drain the battery. Use a charger. If the device gets too hot, choose 720p or 25 pictures per second, or send fewer streams.

## Donation

If OpenTripleCam is useful to you, please consider a donation to the Andi Fürch Houses. They are homes for the staff of the hospital in Matema on Lake Nyasa, Tanzania. Donations to the project have also paid for a children's ward and an intensive care unit there.

These pages explain how to donate:

* [Zachäuskirche Gröbenzell](https://www.zachaeuskirche.de/hilfe-finden-und-helfen/freundeskreis-matema)
* [Hochschulseelsorge Hof](https://hochschulseelsorge-hof.de/page-00002/andy-fuerch-projekt/page/)
* [Berliner Missionswerk](https://www.berliner-missionswerk.de/projekte-spenden/afrika/tansania-hospital-matema) (for the hospital)

The same links are in the app under Settings, Donation.

## License

Copyright (c) 2026-2027 under-score. The source code is licensed under the PolyForm Noncommercial License 1.0.0, see [LICENSE.txt](LICENSE.txt). Commercial use needs permission.

The license does not cover the NDI SDK, which is not included here and has its own license agreement.

NDI® is a registered trademark of Vizrt NDI AB, see [ndi.video](https://ndi.video). OpenTripleCam is not connected with Vizrt or the OBS Project.

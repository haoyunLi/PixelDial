# PixelDial

**English** · [简体中文](README.zh-CN.md)

A menu bar app for Apple Silicon Macs. Adjust each display’s brightness and HiDPI scaling, match two monitors with an iPhone, and line up the pointer where their edges meet.

在 Mac 菜单栏调节外接屏亮度和 HiDPI，用 iPhone 比较双屏颜色、对齐鼠标接缝。[阅读中文介绍](README.zh-CN.md)

## Brightness and HiDPI

<p><img src="docs/screenshots/menu-en.png" width="410" alt="PixelDial menu showing the selected display, its DDC/CI brightness slider, HiDPI mode, render size and matching controls"></p>

Choose a display at the top of the panel. Under **Color matching**, check the reference and target before starting a measurement. The brightness slider identifies the active control as system backlight, DDC/CI hardware brightness, or software dimming. Some external monitors require DDC/CI to be enabled in their on-screen menu.

Display scaling lists the resolutions and refresh rates macOS offers and shows the actual render size. External displays can also try a custom 2× HiDPI mirror. A mode change gives you 15 seconds to keep it before it reverts. Custom mirroring uses private macOS interfaces. Available modes depend on the monitor and system version.

## Match two displays

| Visual comparison | iPhone measurement |
| --- | --- |
| <img src="docs/screenshots/compare-en.png" width="405" alt="Target display showing white patches, a gray ramp, color swatches, brightness and white balance controls"> | <img src="docs/screenshots/iphone-en.png" width="440" alt="iPhone matching window showing a pair of marked validation charts and progress through the Yellow ICC workflow"> |

- **Compare by eye.** Select the target and reference displays, then choose **Compare cards**. Both screens show identical patches. Adjust brightness or white balance on the target while watching both.
- **Measure nine colors.** Frame both cards with the iPhone rear camera. PixelDial repeats the baseline to estimate camera variation, then tries and verifies up to three curve adjustments. It retains an adjustment only when the average error improves and the other colors and gray brightness stay within tolerance.
- **Create a Yellow ICC profile.** PixelDial fits a local transform from 12 yellow swatches. It checks a separate set of 12 colors, including magentas and grays, in two different layouts. Marker tracking follows small handheld movements and changes in distance. A successful profile applies only to the target display. You can restore its original profile.
- **Match a single gray.** Import a photo showing both screens and sample the two gray cards for an overall RGB adjustment.

Automatic color matching preserves hardware backlight and software brightness settings. The reported error is a difference in camera RGB channel shares, useful for comparing the two displays. Absolute luminance, color temperature and standard ΔE measurements require a colorimeter. The ICC workflow supports compatible RGB matrix/tone-curve display profiles and depends on the application’s display color management.

<p><img src="docs/screenshots/report-en.png" width="440" alt="Example ICC validation report with original and candidate errors and signed changes for yellows, magentas, grays and control colors"></p>

The validation window shows the profile decision first. Read **Change** across each row to see which colors moved closer to the reference. For example, −1.74 means the measured error fell by 1.74 percentage points. Expand **Show captured frame** to review the final image.

## Align the pointer at the seam

<p><img src="docs/screenshots/seam-en.png" width="400" alt="iPhone seam alignment window with upper and lower markers on two example displays and an option to match interface size"></p>

Different scaling or mounting heights can make the pointer emerge at a different physical height on the next monitor. Choose **Measure seam…** and frame the upper and lower marker pairs on two side-by-side displays. PixelDial uses a stable reading to adjust the macOS display arrangement. Interface size matching is optional, and the arrangement can be undone.

Screenshots use example display names, settings and verification readings. The iPhone preview shows generated charts.

## Interface language

Open the **…** menu and choose **语言 / Language**. Select **English**, **简体中文**, or the system language, then click **Relaunch** in the panel. PixelDial remembers the selection. The first launch uses Simplified Chinese.

## Build and run

Requires Apple Silicon, macOS 14 or later, and Xcode Command Line Tools with Swift 5.9 or later. Run these commands from the repository root.

```sh
./script/build_and_run.sh --build
open dist/PixelDial.app
```

You can move the built app to Applications. Click its display icon in the menu bar to open the panel. **Open at Login** is in the **…** menu. Live capture requires an iPhone available to Continuity Camera and camera permission for PixelDial. Images are processed locally on the Mac.

Run `swift test` to check curve fitting, marker recognition, ICC transforms, and display geometry. From a logged-in desktop, run `dist/PixelDial.app/Contents/MacOS/PixelDial --read-displays` for a local readout of display modes and brightness routes.

## Third-party components

PixelDial builds the DDC/CI backend from the bundled m1ddc source and includes its MIT license in the app. [m1ddc source](https://github.com/waydabber/m1ddc/tree/13d3c78010cf0d6e04cbfd5875cf55c2eaa2d5c7) · [Upstream license](Vendor/m1ddc/LICENSE)

Custom HiDPI mode validation draws on Crisp’s implementation. [Crisp mode-validation source](https://github.com/didriksg/Crisp/blob/6ee198eaa02862f2485c97d94160ff9c87ae0991/scripts/mirror-hidpi-probe.swift)

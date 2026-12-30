# Windows feasibility research for AccessVocaster

Date: 2026-12-24. Author: Tad. Read-only research. Scope: ADR 001, the Windows parts of the architecture and security review, and public web sources.

## Bottom line

A Windows build is not yet shown to be feasible, and the first question cannot be answered from documents. I found no primary source that says which driver owns interface 3 on Windows. The only way to know is a short test on a real Windows PC. Recommendation: run the gate test in section 6 on a physical PC first. Do not use UTM Windows 11 ARM for the coexistence decision. It cannot install Vocaster Hub (Hub is not available for Windows on Arm), and I found no evidence that Vocaster USB passthrough works there. Until the gate passes, label the product Mac only.

Note: `docs/protocol-facts.md` does not exist in the repository yet (no file found), so I could not check the Mac findings against it.

## 1. Driver ownership and user-mode access

Verified:

- Focusrite ships its own Windows driver, which includes ASIO and WDM, for all its products. Source: [Focusrite support, ASIO and WDM explained](https://support.focusrite.com/hc/articles/360013509640) (seen only through search summaries; the page itself returned an access error to me).
- Vocaster One and Two support arrived in Focusrite driver 4.102.4, June 2022. Source: [Focusrite driver release notes, June 2022 (PDF)](https://fael-downloads-prod.focusrite.com/customer/prod/downloads/Focusrite%20driver%20release%20notes%20-%20June%202022.pdf), via search summary.
- Microsoft's generic parent driver for composite devices, Usbccgp.sys, normally exposes each interface as its own device node, unless a vendor driver takes the whole device. Source: [Microsoft, USB generic parent driver](https://learn.microsoft.com/en-us/windows-hardware/drivers/usbcon/usb-common-class-generic-parent-driver).
- libusb on Windows talks through the WinUSB driver and needs the target interface bound to WinUSB (or a similar libusb-compatible driver). Source: [libusb Windows FAQ](https://github.com/libusb/libusb/wiki/FAQ). libusb maintainers say claiming one interface of a composite device works while other interfaces keep their own drivers. Source: [libusb-devel thread, 2023](https://sourceforge.net/p/libusb/mailman/message/37874376). This is informal and was not tested on Vocaster.

Not verified (no source found):

- Whether the Focusrite driver binds the whole Vocaster device or only some interfaces under Usbccgp.
- Whether interface 3 has a driver at all on Windows, appears as its own device node, or is hidden by the Focusrite driver.
- Whether Vocaster Hub reaches interface 3 through the Focusrite driver or directly.

What this means. If interface 3 appears as its own device node with no driver, a user-mode app still cannot open it through libusb until some driver such as WinUSB is bound to that node. That is a driver install, and the security review (item 21) already requires Tim's recorded approval for it. If the Focusrite driver owns interface 3, there is no supported user-mode path. I am not recommending any driver replacement, detach, or Zadig use.

## 2. Official APIs, SDKs and terms

- I found no official Focusrite SDK or public API for Vocaster state. Hub is the control app. Evidence is an absence of results, so it is a weak negative.
- Focusrite Control Server is part of Focusrite Control (Scarlett and Clarett families). Focusrite Control 2 lists Scarlett and Clarett models; I did not find Vocaster on that list. Source: [Focusrite, More interfaces now compatible with Focusrite Control 2](https://us.focusrite.com/articles/more-interfaces-now-compatible-with-focusrite-control-2/).
- A community npm library, [Focusrite Control API](https://gh.r-mj.com/Mathieu2301/Focusrite-Control-API), speaks the Control Server protocol. It is unofficial and not shown to work with Vocaster.
- Focusrite Control 2 has official MIDI control, but I did not find that it covers Vocaster. Source: [Focusrite Control 2 updates](https://us.focusrite.com/articles/focusrite-control-2-updates-midi-control-auto-gain-improvements-and-more/).
- Terms: downloads are under Focusrite's End-User Licence Agreement. I could not read the text, so whether it restricts reverse engineering is unknown. Tim or Jed should read it before any Windows release.
- ASIO carries audio, not device state.

Untested idea, unverified: the Windows audio endpoint for the Vocaster may report a mute state through the standard Windows audio API (Core Audio endpoint volume). If the Focusrite driver mirrors the hardware mute button there, a no-USB fallback might exist. Add it to the gate test as an observation only.

## 3. Windows on Arm and UTM

Verified:

- Focusrite released Arm64 drivers for all its USB interfaces in August 2025. Sources: [Focusrite announcement](https://us.focusrite.com/articles/all-focusrite-usb-interfaces-are-now-compatible-with-windows-on-arm/) (read in full; it does not name Vocaster) and [Magnetic Magazine report](https://magneticmag.com/2025/08/focusrite-adds-full-windows-on-arm-support-for-all-usb-interfaces/).
- Focusrite's support compatibility entry says Vocaster Hub is not currently compatible with Windows on Arm, but audio is unaffected through the standalone driver. Source: [Focusrite support, Windows on Arm compatibility](https://support.focusrite.com/hc/en-gb/articles/21643588192146) (seen through search summaries only; page access was refused).

Weaker or unverified:

- A third-party database lists Vocaster Two driver 4.143.0.261 (August 2025) for x64 and arm64, and a newer 4.144.0.362 (April 2026) as x64 only. Source: [Driver Fusion database](https://treexy.com/products/driver-fusion/database/sound-video-and-game-controllers/focusrite/vocaster-two/). Unconfirmed; check Focusrite's own downloads page.
- UTM USB passthrough of audio interfaces: one 2022 forum thread reports a flash drive worked but an audio interface was not recognised in Windows 11 ARM. Source: [AppleVis thread](https://www.applevis.com/comment/140319). I found no UTM documentation or reports for the Vocaster. Whether the Focusrite driver would install in the guest is unverified.

Consequences:

- Hub cannot run on an Arm guest, so a test in the Arm VM cannot cover "driver and Hub both installed", which is the real user setup.
- A UTM x64 guest on Apple silicon would run the x64 driver and Hub, but only by slow emulation. Timing results would be unreliable.
- Evidence strength: VM results are weak and can show a failure but not a pass. A pass in a VM proves little because the virtual USB layer changes timing, resets and power. Only a physical PC is decisive. This matches architecture.md section 10.

## 4. Screen reader options on Windows

Verified:

- UI Automation has a notification event, `UiaRaiseNotificationEvent`, from Windows 10 version 1709. Source: [Microsoft, UiaRaiseNotificationEvent](https://learn.microsoft.com/windows/win32/api/uiautomationcoreapi/nf-uiautomationcoreapi-uiaraisenotificationevent). A [Microsoft blog post](https://learn.microsoft.com/cs-cz/archive/blogs/winuiautomation/can-your-desktop-app-leverage-the-new-uia-notification-event-in-order-to-have-narrator-say-exactly-what-your-customers-need) shows Narrator use. Narrator may drop an event if a focus change arrives at the same time.
- NVDA has a Controller Client DLL that lets an app make NVDA speak (LGPL 2.1; version 2.0 arrived with NVDA 2024.1). Source: [NVDA controller client readme](https://github.com/nvaccess/nvda/blob/master/extras/controllerClient/readme.md).
- JAWS has a COM API (reported ProgID FreedomSci.JawsApi) with a Say method. Sources: [SayIt project](https://github.com/JamalMazrui/SayIt) and an [NFB mailing list thread](https://nfbnet.org/pipermail/nfbcs_nfbnet.org/2022-April/016406.html). I did not find Freedom Scientific's own documentation for it. Verify against the installed JAWS version.
- JAWS 2021 added a Settings Center option for UIA notifications, per an [NVDA issue thread](https://github.com/nvaccess/nvda/issues/10956). Secondary source. Reader behaviour on notifications varies and is not confirmed for current versions.
- Windows speech via SAPI is described in a [Microsoft blog post](https://learn.microsoft.com/id-id/archive/blogs/matthew_van_eerde/implementing-a-say-command-using-ispvoice-from-the-microsoft-speech-api). It uses its own voice, outside the screen reader.

Recommendation for a JAWS user (reasoned, not tested):

1. Front end: a native Win32 or WinUI window with standard controls, so JAWS reads it through UI Automation. Settings use standard controls only.
2. Time-critical alerts: pre-rendered tones and own-voice speech, as in the architecture, because screen reader speech latency, queueing and verbosity cannot be controlled by the app.
3. Optional spoken status through the JAWS API when JAWS is running (NVDA controller client for NVDA), as a user setting, so it uses the user's own voice and rate. Fall back to UIA notification, then to SAPI.
4. Tray icon: a standard notification-area icon with a tooltip and a context menu, reachable by keyboard. I did not source specifics; Carol should test it with JAWS.
5. Hotkeys: `RegisterHotKey` only, as the security review says.

## 5. Terms and licence points that matter

- Focusrite EULA: unread. Needed before release.
- NVDA controller client is LGPL 2.1, like libusb, so the same dynamic-linking rules apply.
- Any driver install or elevation needs Tim's recorded approval (security review item 21).

## 6. Recommended coexistence gate test

Run on a physical Windows 11 PC (x64) with the Focusrite driver and Vocaster Hub installed from Focusrite, and the Mac app closed. Tim or a helper does the steps; no driver is replaced or removed.

1. In Device Manager, with Hub running and audio playing, open the Vocaster entries. Record each entry's name, driver provider, and hardware IDs, and whether any entry ends in MI_03 or similar. A USB tree viewer such as Microsoft's USBView gives the same facts.
2. Record whether interface 3 has its own device node, and which driver it shows. Write down only the driver name and file, not serial numbers.
3. Check whether Windows shows a mute change in the sound settings when the hardware mute button is pressed (the fallback idea in section 2).
4. Do not install anything else. If step 2 shows no driver on interface 3, stop and ask Tim, because binding WinUSB is a new driver install.
5. If step 2 shows a libusb-compatible driver already present (unlikely), run a read-only open, one allow-listed read, close, with audio and Hub running. Then 100 open and close cycles.
6. Repeat step 5 after unplug and replug, and after sleep and resume.

Decision rule:

- Go: interface 3 opens from a normal user account, with no elevation, no change to the Focusrite driver, audio and Hub unaffected through 100 cycles and replug and sleep. Then confirm on a second PC.
- No-go for Windows USB: interface 3 is owned by the Focusrite driver, or opening it needs a driver install or replacement. Record the finding and ship Mac only.
- Mac only with a possible follow-up: if the audio-endpoint mute fallback works, raise a separate scoped requirement for a mute-only Windows feature, not full parity.
- Inconclusive (VM only, or one PC): keep "experimental, not shipped".

## Open questions for Tim

- Does a physical Windows 11 PC exist for the test, and may a helper run it?
- Is reading the Focusrite EULA acceptable as a prerequisite, with Jed's review?

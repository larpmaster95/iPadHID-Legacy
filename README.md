# V2.2 experimental touch repair

- Uses corrected ARM64 HID declarations, nonzero synthetic sender, contact identity transitions, radius metadata and explicit append options.
- Input diagnostics reports events submitted to the HID API, not whether iOS delivered them.
- Includes the replacement dual-build GitHub workflow that avoids the outdated Swift action. On iPad Air 1 with `iphoneos-arm`, use only rootful.
- Test Desktop/Portrait: approve the session, click a home screen icon, then type in a non-sensitive Terminal or Notes field. Physical input is not intercepted. Do not enter passwords during testing.
- PojavLauncher iOS 12 cannot use newer iOS 13.4/14 external input APIs. Gaming mode is touch mapping only; no actual virtual hardware registration or Pojav-specific native bridge is included.
- Private APIs are untested on physical hardware; keep a backup and remove the package if SpringBoard becomes unstable.

# iPadHID Legacy V2.1 (0.2.1)

Experimental iPad Air 1 / iOS 12 dual-package jailbreak tweak and Windows PC input client. No screen streaming or native gamepad enumeration. Uses keyboard HID event injection and simulated touch contacts. The original local approval and encrypted SSH transport are retained. Private HID dispatch may vary across jailbreaks; this has not been tested on device.

## Build the DEB using GitHub Actions

1. Create an empty GitHub repository (private is fine). Extract the archive and upload the contents of this directory, including `.github/workflows/build.yml`, at the repository root. If using GitHub's web upload, create the workflow separately if the hidden directory is omitted.
2. Open **Actions → Build iPadHID Legacy → Run workflow**. The workflow also runs on pushes to main/master. It uses an Ubuntu runner, a third-party Theos setup action, the Theos iOS 12.4 SDK, and a 12.0 minimum deployment target. The matrix runs two separate jobs: rootful (`iphoneos-arm`, standard root paths) and rootless (`iphoneos-arm64`, `/var/jb`). Both binaries target arm64 and iOS 12.0.
3. Once green, open the run and download the artifact `iPadHID-Legacy-iOS12-rootful` or `iPadHID-Legacy-iOS12-rootless`. Extract it to find the `.deb` under `dist/` and the PC files under `pc/`.
4. Review the source before installing a jailbreak tweak. If a prior version is installed, this package upgrades it. Open the `.deb` in Filza and install, then respring. Back up your device; if SpringBoard enters safe mode, remove `com.ipadhid.legacy` using your package manager and respring.

## Connect

Install OpenSSH from your jailbreak's trusted repository, and change any default SSH password before use. Keep SSH on a trusted local network, never expose the port on the internet. Obtain the iPad IP from Settings > Wi-Fi. From Windows PowerShell:

```powershell
ssh -N -o ExitOnForwardFailure=yes -L 127.0.0.1:49321:127.0.0.1:49321 mobile@192.168.1.50
```

Replace the example IP. Verify the SSH host key when connecting. Keep the tunnel open. Install Python 3 with Tk, then double-click `pc/start.cmd` or run `py -3 client.py` from `pc`. Select Connect and approve on the unlocked iPad. The listener binds only to loopback, permits one active connection, requires on-device confirmation, ends on lock, disconnect or 30-minute timeout, and releases input on session termination. F12 disconnects, F10 releases capture, and the on-device Stop button ends the session. Do not approve an unfamiliar connection.

## First test: Terminal

Use Desktop mode, Portrait. Click the pad, then type in an already-open text editor or Terminal. Check letters, Shift, arrows and Ctrl using harmless text. Mouse clicks are touch emulation, not a real registered mouse. Try the pointer and dragging in a harmless app before launching a game.

## Gaming

1. Open an already-compatible game on your iPad and rotate it. Select Gaming and the correct orientation (Home right/left), then choose a profile. Profile coordinates are illustrative starting points and are not measured from the game. Use only where the game's rules permit manual input remapping.
2. Click the pad once to capture the pointer. Mouse motion is converted to camera-region swipes (Tk pointer recentering, not Windows Raw Input). WASD controls a virtual joystick, Space maps to jump, and other mappings depend on the profile. Game touches have separate slots for movement, camera and buttons. F10 releases capture; click again to resume. Focus loss releases all inputs. F12 disconnects. The camera touch ends after a short idle interval.
3. If axes look wrong, choose the other orientation. To navigate menus, switch back to Desktop. Select Desktop/Portrait when returning to Terminal. The iPad display orientation must match the selected orientation; auto-detection is not implemented.

## Calibrate

Edit `pc/profiles.json` with normalized landscape screen coordinates (top-left [0,0], bottom-right [1,1]). Each profile has `joystick: [centerX,centerY,radiusX,radiusY]`, `camera: [x,y]` (choose the right half clear of game buttons), and `buttons: {"space":[x,y], "mouse1":[x,y], ...}`. Up to six mapped buttons plus the movement and camera contacts are supported. Restart client after editing. Use Tk keysyms in lowercase (`shift_l`, `e`, etc.). A tap mapping holds the touch while the key is held. Some Minecraft control layouts use a D-pad rather than a floating joystick, so the included joystick mapping may not fit those versions. No graphical calibration editor or automatic foreground detection yet.

## Limits and test status

The five PC-side unit tests validate coordinate calculation, opposing keys, touch slots and release behavior; they do not validate actual iOS event routing, native orientation, pointer recentering or physical game responsiveness. The actual `.deb` must be built in Actions. Private API symbols resolve at runtime; if the needed symbols are unavailable the tweak logs and does not open its listener. A native virtual USB/Bluetooth HID device, raw hardware mouse registration, and virtual MFi controller are not implemented. Current Minecraft and Roblox do not support iOS 12; the tweak cannot restore app compatibility or online services. No anti-cheat bypass or automated gameplay is included.

## Local developer tests

```sh
python -m unittest discover -s pc -p 'test_*.py'
```

Build with a configured current Theos installation (run from `tweak/`):

```sh
make clean
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=
make clean THEOS_PACKAGE_SCHEME=rootless
make package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless
```

## Pick the correct package

Run `dpkg --print-architecture` in your iPad terminal. `iphoneos-arm` normally indicates rootful packaging; `iphoneos-arm64` indicates modern rootless packaging. Check `ls -ld /var/jb /var/containers/Bundle/tweaksupport` as well. Do not install both packages; they share a package identifier. Do not force the architecture or change permissions to bypass installation errors. The rootless build uses the modern `/var/jb` scheme, which does not necessarily work on older iOS 12 rootlessJB variants using `/var/containers/Bundle/tweaksupport`. Those require jailbreak-specific packaging or their own installer; this release does not implement that. Dependency `mobilesubstrate` must be provided by a compatible tweak injector. If installation fails, record the exact error and jailbreak name. No iOS build or device testing was performed for this release; the CI checks the package architecture and payload locations when it runs. Input behavior is unchanged from V2.
